#import <Foundation/Foundation.h>
#include <mach/mach_time.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <math.h>
#include <sys/resource.h>
#include <pthread.h>
#include <pthread/qos.h>
#import "MS12Protocol.h"
#import "MS12IOHID.h"
#import "MS12Sched.h"

#define MS12_ELEM_CACHE_SIZE 128

typedef struct {
    IOHIDDeviceRef  device;
    IOHIDElementRef elem;
    uint32_t        page;
    uint32_t        usage;
    CFIndex         lmin;
    CFIndex         lmax;
    uint8_t         isRelative;
} MS12CachedElem;

static int gSock = -1;
static int gUnixSock = -1;
static struct sockaddr_un gUnixAddr;
static socklen_t gUnixAddrLen = 0;

static uint32_t gButtonsMask     = 0;
static float    gAccumDX         = 0.0f;
static float    gAccumDY         = 0.0f;
static float    gAccumWheelY     = 0.0f;
static float    gAccumWheelX     = 0.0f;
static float    gLastNormX       = 0.5f;
static float    gLastNormY       = 0.5f;
static BOOL     gDirty           = NO;
static CFRunLoopObserverRef gFlushObserver = NULL;
static NSMutableDictionary<NSValue *, NSNumber *> *gDeviceToEntryID = nil;
static NSMutableSet<NSNumber *> *gActiveEntryIDs = nil;
static NSMutableSet<NSValue *> *gSeizedDevices = nil;
static NSArray *gElemMatching = nil;
static MS12CachedElem gElemCache[MS12_ELEM_CACHE_SIZE];
static int gElemCacheCount = 0;

static void DaemonLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    fprintf(stdout, "[mousedaemon] %s\n", [msg UTF8String]);
    fflush(stdout);
}

static inline void SendPacketImmediate(uint32_t flags, float dx, float dy, float wy, float wx, uint32_t buttons) {
    if (gUnixSock < 0 && gSock < 0) return;
    MS12Packet pkt;
    pkt.magic   = MS12_MAGIC;
    pkt.flags   = flags;
    pkt.dx      = dx;
    pkt.dy      = dy;
    pkt.wheelY  = wy;
    pkt.wheelX  = wx;
    pkt.buttons = buttons;

    if (gUnixSock >= 0) {
        ssize_t usent = sendto(gUnixSock, &pkt, sizeof(pkt), 0,
                               (const struct sockaddr *)&gUnixAddr, gUnixAddrLen);
        if (__builtin_expect(usent == (ssize_t)sizeof(pkt), 1)) {
            return;
        }
    }

    if (gSock < 0) return;
    ssize_t sent = send(gSock, &pkt, sizeof(pkt), 0);
    if (__builtin_expect(sent < 0 && errno == ECONNREFUSED, 0)) {
        /* Retry once after SpringBoard sbreload clears stale ICMP port-unreachable */
        (void)send(gSock, &pkt, sizeof(pkt), 0);
    }
}

static void FlushAccumulatedIfNeeded(void) {
    if (!gDirty) return;
    gDirty = NO;
    float dx = gAccumDX;
    float dy = gAccumDY;
    float wy = gAccumWheelY;
    float wx = gAccumWheelX;
    gAccumDX = gAccumDY = gAccumWheelY = gAccumWheelX = 0.0f;
    SendPacketImmediate(MS12PacketFlagRelative, dx, dy, wy, wx, gButtonsMask);
}

static void RunLoopFlushCallback(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
    FlushAccumulatedIfNeeded();
}

static inline CFIndex NormalizeSignedRelative(CFIndex lmin, CFIndex lmax, CFIndex rawVal) {
    if (lmin >= 0 && lmax > 0) {
        if (lmax == 255 && rawVal > 127) {
            rawVal -= 256;
        } else if (lmax == 4095 && rawVal > 2047) {
            rawVal -= 4096;
        } else if (lmax == 65535 && rawVal > 32767) {
            rawVal -= 65536;
        }
    }
    if (rawVal > 2000) rawVal = 2000;
    if (rawVal < -2000) rawVal = -2000;
    return rawVal;
}

static inline const MS12CachedElem *LookupOrCacheElement(IOHIDDeviceRef dev, IOHIDElementRef elem) {
    for (int i = 0; i < gElemCacheCount; i++) {
        if (gElemCache[i].device == dev && gElemCache[i].elem == elem) {
            if (i > 0) {
                MS12CachedElem tmp = gElemCache[i];
                gElemCache[i] = gElemCache[i - 1];
                gElemCache[i - 1] = tmp;
                return &gElemCache[i - 1];
            }
            return &gElemCache[i];
        }
    }
    MS12CachedElem entry;
    entry.device     = dev;
    entry.elem       = elem;
    entry.page       = IOHIDElementGetUsagePage(elem);
    entry.usage      = IOHIDElementGetUsage(elem);
    entry.lmin       = IOHIDElementGetLogicalMin(elem);
    entry.lmax       = IOHIDElementGetLogicalMax(elem);
    entry.isRelative = IOHIDElementIsRelative(elem) ? 1 : 0;

    if (gElemCacheCount < MS12_ELEM_CACHE_SIZE) {
        gElemCache[gElemCacheCount] = entry;
        return &gElemCache[gElemCacheCount++];
    }
    static MS12CachedElem overflowEntry;
    overflowEntry = entry;
    return &overflowEntry;
}

static void OnInputValue(void *context, IOReturn result, void *sender, IOHIDValueRef value);

static uint64_t GetDeviceRegistryEntryID(IOHIDDeviceRef device) {
    if (!device) return 0;
    io_service_t svc = IOHIDDeviceGetService(device);
    if (!svc) return (uint64_t)(uintptr_t)device;
    uint64_t entryID = 0;
    if (IORegistryEntryGetRegistryEntryID(svc, &entryID) == kIOReturnSuccess && entryID != 0) {
        return entryID;
    }
    return (uint64_t)(uintptr_t)device;
}

static void OnDeviceMatched(void *context, IOReturn result, void *sender, IOHIDDeviceRef device) {
    @autoreleasepool {
        uint64_t entryID = GetDeviceRegistryEntryID(device);
        NSNumber *entryKey = @(entryID);
        NSValue *ptrKey = [NSValue valueWithPointer:device];

        /*
         * CRITICAL DEDUPLICATION FIX (proven in /var/log/mousedaemon.log):
         * IOHIDManagerSetDeviceMatchingMultiple({Mouse, Pointer}) creates two IOHIDDeviceRef
         * user-clients for the same kernel IOHIDUserDevice on composite mice,
         * causing interleaved out-of-order reports, phantom double-clicks, and 2x burst stutter!
         * Close and ignore any secondary IOHIDDeviceRef pointing to an already-active entryID.
         */
        if ([gActiveEntryIDs containsObject:entryKey]) {
            IOHIDDeviceClose(device, kIOHIDOptionsTypeNone);
            return;
        }

        [gActiveEntryIDs addObject:entryKey];
        gDeviceToEntryID[ptrKey] = entryKey;

        NSNumber *primPage  = (__bridge NSNumber *)IOHIDDeviceGetProperty(device, CFSTR("PrimaryUsagePage"));
        NSNumber *primUsage = (__bridge NSNumber *)IOHIDDeviceGetProperty(device, CFSTR("PrimaryUsage"));
        uint32_t pPage  = [primPage isKindOfClass:[NSNumber class]] ? [primPage unsignedIntValue] : 0;
        uint32_t pUsage = [primUsage isKindOfClass:[NSNumber class]] ? [primUsage unsignedIntValue] : 0;
        BOOL isPrimaryKeyboard = (pPage == kHIDPage_GenericDesktop && pUsage == kHIDUsage_GD_Keyboard);

        BOOL seized = NO;
        if (!isPrimaryKeyboard) {
            [gSeizedDevices addObject:ptrKey];
            IOHIDDeviceClose(device, kIOHIDOptionsTypeNone);
            IOReturn skr = IOHIDDeviceOpen(device, kIOHIDOptionsTypeSeizeDevice);
            if (skr == kIOReturnSuccess) {
                seized = YES;
            } else {
                DaemonLog(@"WARN: Seize failed (0x%x) for entry=0x%llx, falling back to shared open",
                          skr, (unsigned long long)entryID);
                (void)IOHIDDeviceOpen(device, kIOHIDOptionsTypeNone);
            }
            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), kCFRunLoopCommonModes);
        }

        IOHIDDeviceSetInputValueMatchingMultiple(device, (__bridge CFArrayRef)gElemMatching);
        IOHIDDeviceRegisterInputValueCallback(device, OnInputValue, NULL);

        NSString *prod = (__bridge NSString *)IOHIDDeviceGetProperty(device, CFSTR("Product"));
        NSString *xport = (__bridge NSString *)IOHIDDeviceGetProperty(device, CFSTR("Transport"));
        NSNumber *vid = (__bridge NSNumber *)IOHIDDeviceGetProperty(device, CFSTR("VendorID"));
        NSNumber *pid = (__bridge NSNumber *)IOHIDDeviceGetProperty(device, CFSTR("ProductID"));
        DaemonLog(@"Mouse device connected: \"%@\" transport=%@ vid=0x%04x pid=0x%04x entry=0x%llx primary=%u/%u seized=%d",
                  prod ?: @"Unknown", xport ?: @"Unknown", [vid unsignedIntValue], [pid unsignedIntValue],
                  (unsigned long long)entryID, pPage, pUsage, seized);
        if (!isPrimaryKeyboard) {
            SendPacketImmediate(MS12PacketFlagDeviceAdded | MS12PacketFlagPing, 0, 0, 0, 0, gButtonsMask);
        }
    }
}

static void OnDeviceRemoved(void *context, IOReturn result, void *sender, IOHIDDeviceRef device) {
    @autoreleasepool {
        NSValue *ptrKey = [NSValue valueWithPointer:device];
        NSNumber *entryKey = gDeviceToEntryID[ptrKey];
        if (!entryKey) {
            /* Ignored duplicate handle */
            return;
        }
        BOOL wasPointer = [gSeizedDevices containsObject:ptrKey];
        [gSeizedDevices removeObject:ptrKey];
        [gDeviceToEntryID removeObjectForKey:ptrKey];
        [gActiveEntryIDs removeObject:entryKey];

        int writeIdx = 0;
        for (int i = 0; i < gElemCacheCount; i++) {
            if (gElemCache[i].device != device) {
                if (writeIdx != i) {
                    gElemCache[writeIdx] = gElemCache[i];
                }
                writeIdx++;
            }
        }
        gElemCacheCount = writeIdx;

        NSString *prod = (__bridge NSString *)IOHIDDeviceGetProperty(device, CFSTR("Product"));
        DaemonLog(@"Mouse device disconnected: \"%@\" entry=0x%llx",
                  prod ?: @"Unknown", [entryKey unsignedLongLongValue]);
        if (wasPointer && [gSeizedDevices count] == 0) {
            gButtonsMask = 0;
            SendPacketImmediate(MS12PacketFlagDeviceRemoved, 0, 0, 0, 0, 0);
        }
    }
}

static void OnInputValue(void *context, IOReturn result, void *sender, IOHIDValueRef value) {
    if (!value) return;
    CFIndex byteLen = IOHIDValueGetLength(value);
    if (byteLen <= 0 || byteLen > 8) return;

    IOHIDElementRef elem = IOHIDValueGetElement(value);
    if (!elem) return;

    /* Let RunLoopFlushCallback flush accumulated X/Y/wheel once per RunLoop turn;
     * button transitions still flush immediately below for 0ms click response. */

    const MS12CachedElem *ce = LookupOrCacheElement((IOHIDDeviceRef)sender, elem);
    uint32_t page  = ce->page;
    uint32_t usage = ce->usage;
    CFIndex  ival  = IOHIDValueGetIntegerValue(value);

    if (page == kHIDPage_GenericDesktop) {
        if (usage == kHIDUsage_GD_X) {
            if (ce->isRelative) {
                CFIndex d = NormalizeSignedRelative(ce->lmin, ce->lmax, ival);
                if (d != 0) {
                    gAccumDX += (float)d;
                    gDirty = YES;
                }
            } else {
                CFIndex lmin = ce->lmin;
                CFIndex lmax = ce->lmax;
                if (lmax > lmin) {
                    gLastNormX = (float)(ival - lmin) / (float)(lmax - lmin);
                    SendPacketImmediate(MS12PacketFlagAbsolute, gLastNormX, gLastNormY, 0, 0, gButtonsMask);
                }
            }
        } else if (usage == kHIDUsage_GD_Y) {
            if (ce->isRelative) {
                CFIndex d = NormalizeSignedRelative(ce->lmin, ce->lmax, ival);
                if (d != 0) {
                    gAccumDY += (float)d;
                    gDirty = YES;
                }
            } else {
                CFIndex lmin = ce->lmin;
                CFIndex lmax = ce->lmax;
                if (lmax > lmin) {
                    gLastNormY = (float)(ival - lmin) / (float)(lmax - lmin);
                    SendPacketImmediate(MS12PacketFlagAbsolute, gLastNormX, gLastNormY, 0, 0, gButtonsMask);
                }
            }
        } else if (usage == kHIDUsage_GD_Wheel) {
            CFIndex d = NormalizeSignedRelative(ce->lmin, ce->lmax, ival);
            if (d != 0) {
                gAccumWheelY += (float)d;
                gDirty = YES;
            }
        }
    } else if (page == kHIDPage_Consumer && usage == kHIDUsage_Csmr_ACPan) {
        CFIndex d = NormalizeSignedRelative(ce->lmin, ce->lmax, ival);
        if (d != 0) {
            gAccumWheelX += (float)d;
            gDirty = YES;
        }
    } else if (page == kHIDPage_Button && usage >= 1 && usage <= 8) {
        uint32_t bit = (1U << (usage - 1));
        uint32_t newMask = (ival != 0) ? (gButtonsMask | bit) : (gButtonsMask & ~bit);
        if (newMask != gButtonsMask) {
            if (gDirty && (gAccumDX != 0.0f || gAccumDY != 0.0f || gAccumWheelY != 0.0f || gAccumWheelX != 0.0f)) {
                FlushAccumulatedIfNeeded();
            }
            gDirty = NO;
            gButtonsMask = newMask;
            SendPacketImmediate(MS12PacketFlagRelative, 0.0f, 0.0f, 0.0f, 0.0f, gButtonsMask);
        }
    }
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        /* Clear any Darwin background policy and elevate to fixed-priority 58R */
        setpriority(PRIO_DARWIN_PROCESS, 0, 0);
        setpriority(PRIO_PROCESS, 0, 0);

        int effectiveSchedPrio = MS12PromoteCurrentThreadFixedPriority(58);

        gUnixSock = socket(AF_UNIX, SOCK_DGRAM, 0);
        if (gUnixSock >= 0) {
            int usndbuf = 32768;
            setsockopt(gUnixSock, SOL_SOCKET, SO_SNDBUF, &usndbuf, sizeof(usndbuf));
            int uflags = fcntl(gUnixSock, F_GETFL, 0);
            fcntl(gUnixSock, F_SETFL, uflags | O_NONBLOCK);
            memset(&gUnixAddr, 0, sizeof(gUnixAddr));
            gUnixAddr.sun_family = AF_UNIX;
            strlcpy(gUnixAddr.sun_path, MS12_INPUT_SOCK_PATH, sizeof(gUnixAddr.sun_path));
            gUnixAddrLen = (socklen_t)sizeof(gUnixAddr);
        }

        gSock = socket(AF_INET, SOCK_DGRAM, 0);
        if (gSock < 0) {
            DaemonLog(@"FATAL: socket() failed");
            return 1;
        }
        int sndbuf = 32768;
        setsockopt(gSock, SOL_SOCKET, SO_SNDBUF, &sndbuf, sizeof(sndbuf));
        int flags = fcntl(gSock, F_GETFL, 0);
        fcntl(gSock, F_SETFL, flags | O_NONBLOCK);

        struct sockaddr_in destAddr;
        memset(&destAddr, 0, sizeof(destAddr));
        destAddr.sin_family = AF_INET;
        destAddr.sin_port = htons(MS12_UDP_PORT);
        destAddr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (connect(gSock, (struct sockaddr *)&destAddr, sizeof(destAddr)) < 0) {
            DaemonLog(@"FATAL: connect() failed (errno=%d)", errno);
            close(gSock);
            return 1;
        }

        IOHIDManagerRef mgr = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
        if (!mgr) {
            DaemonLog(@"FATAL: IOHIDManagerCreate failed");
            return 1;
        }

        NSArray *matching = @[
            @{ @"DeviceUsagePage": @(kHIDPage_GenericDesktop), @"DeviceUsage": @(kHIDUsage_GD_Mouse) },
            @{ @"DeviceUsagePage": @(kHIDPage_GenericDesktop), @"DeviceUsage": @(kHIDUsage_GD_Pointer) },
        ];
        IOHIDManagerSetDeviceMatchingMultiple(mgr, (__bridge CFArrayRef)matching);

        gDeviceToEntryID = [NSMutableDictionary dictionary];
        gActiveEntryIDs  = [NSMutableSet set];
        gSeizedDevices   = [NSMutableSet set];

        /*
         * CRITICAL PERFORMANCE FIX:
         * Composite BLE gaming mice expose 1,300+ Consumer/Keyboard
         * HID elements alongside the Mouse report. Filter IOHIDValue callbacks strictly
         * to X, Y, Wheel, ACPan, and Buttons 1..8 so IOKit skips 99% of elements!
         */
        gElemMatching = @[
            @{ @"ElementUsagePage": @(kHIDPage_GenericDesktop), @"ElementUsage": @(kHIDUsage_GD_X) },
            @{ @"ElementUsagePage": @(kHIDPage_GenericDesktop), @"ElementUsage": @(kHIDUsage_GD_Y) },
            @{ @"ElementUsagePage": @(kHIDPage_GenericDesktop), @"ElementUsage": @(kHIDUsage_GD_Wheel) },
            @{ @"ElementUsagePage": @(kHIDPage_Consumer),       @"ElementUsage": @(kHIDUsage_Csmr_ACPan) },
            @{ @"ElementUsagePage": @(kHIDPage_Button),         @"ElementUsageMin": @1, @"ElementUsageMax": @8 },
        ];
        IOHIDManagerSetInputValueMatchingMultiple(mgr, (__bridge CFArrayRef)gElemMatching);

        IOHIDManagerRegisterDeviceMatchingCallback(mgr, OnDeviceMatched, NULL);
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, OnDeviceRemoved, NULL);

        CFRunLoopRef rl = CFRunLoopGetCurrent();
        gFlushObserver = CFRunLoopObserverCreate(kCFAllocatorDefault,
                                                 kCFRunLoopBeforeWaiting | kCFRunLoopExit,
                                                 true,
                                                 0,
                                                 RunLoopFlushCallback,
                                                 NULL);
        if (gFlushObserver) {
            CFRunLoopAddObserver(rl, gFlushObserver, kCFRunLoopCommonModes);
        }

        IOHIDManagerScheduleWithRunLoop(mgr, rl, kCFRunLoopCommonModes);
        IOReturn kr = IOHIDManagerOpen(mgr, kIOHIDOptionsTypeNone);
        if (kr != kIOReturnSuccess) {
            DaemonLog(@"FATAL: IOHIDManagerOpen failed with 0x%x", kr);
            return 1;
        }

        signal(SIGTERM, SIG_IGN);
        signal(SIGINT, SIG_IGN);
        dispatch_queue_t sigQ = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
        void (^shutdownHandler)(void) = ^{
            _exit(0);
        };
        dispatch_source_t sigTermSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, sigQ);
        dispatch_source_set_event_handler(sigTermSrc, shutdownHandler);
        dispatch_resume(sigTermSrc);
        dispatch_source_t sigIntSrc = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, sigQ);
        dispatch_source_set_event_handler(sigIntSrc, shutdownHandler);
        dispatch_resume(sigIntSrc);

        DaemonLog(@"mousedaemon v1.0.0 started (58R HID sched_priority=%d nice 0 + AF_UNIX %s + UDP 127.0.0.1:%d fallback + 128-slot MTF elem cache + seize + deduplicated IORegistryEntryID)",
                  effectiveSchedPrio,
                  MS12_INPUT_SOCK_PATH,
                  MS12_UDP_PORT);
        CFRunLoopRun();
    }
    return 0;
}
