#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <objc/runtime.h>
#include <notify.h>
#import "MS12Internal.h"
#import "MS12Prefs.h"
#import "MS12Sched.h"

@interface CBPeripheral (MS12Private)
- (BOOL)isLinkEncrypted;
@end

@interface ConnectionParameters : NSObject
- (float)minInterval;
- (void)setMinInterval:(float)v;
- (float)preferredInterval;
- (void)setPreferredInterval:(float)v;
- (float)maxInterval;
- (void)setMaxInterval:(float)v;
- (int)preferredSlaveLatency;
- (void)setPreferredSlaveLatency:(int)v;
- (int)maxSlaveLatency;
- (void)setMaxSlaveLatency:(int)v;
- (void)setPairs:(int)v;
- (void)setTimeout:(int)v;
@end

@interface HIDDevice : NSObject
- (id)service;
- (CBPeripheral *)peripheral;
- (ConnectionParameters *)desiredConnectionParameters;
@end

@interface HIDGenericDevice : HIDDevice
- (dispatch_queue_t)queue;
- (void)setQueue:(dispatch_queue_t)queue;
- (void)start;
- (void)stop;
@end

@interface PolicyManager : NSObject
+ (instancetype)instance;
- (void)activateHIDPolicy;
- (void)deactivateHIDPolicy;
@end

@interface ConnectionManager : NSObject
+ (instancetype)instance;
- (CBCentralManager *)centralManager;
- (NSArray *)peripherals;
- (NSMutableSet *)blacklistedIdentifiers;
- (NSMutableDictionary *)connectAlwaysIdentifiersMap;
- (BOOL)isAlwaysConnecting:(CBPeripheral *)peripheral;
- (void)connectPeripheral:(CBPeripheral *)peripheral;
- (void)refreshPeripherals;
- (void)setCentralManagerConnectionTargetQueue:(dispatch_queue_t)queue;
- (void)analyzeConnectionError:(NSError *)error peripheral:(CBPeripheral *)peripheral info:(id)info;
@end

@interface HIDService : NSObject
@property (retain, nonatomic) CBCharacteristic *reportMapCharacteristic;
@property (retain, nonatomic) CBCharacteristic *hidControlPointCharacteristic;
@property (retain, nonatomic) CBCharacteristic *hidInformationCharacteristic;
@property (retain, nonatomic) id hidDevice;
@property (nonatomic) BOOL pmIsSuspended;
- (CBPeripheral *)peripheral;
- (BOOL)allInputReportsReady;
- (void)createHIDDeviceIfEverythingReady;
- (void)start;
- (void)stop;
- (void)writeControlPointCommand:(unsigned char)command;
- (void)hidDeviceDesiredConnectionParametersDidChange;
@end

static __thread BOOL gForceEncryptedPass = NO;
static NSHashTable<HIDService *> *gActiveHIDServices = nil;
static uint64_t gAudioCoexFlags = 0;
static int gAudioCoexNotifyToken = -1;
static const void *kMS12CachedReportMapKey = &kMS12CachedReportMapKey;
static const void *kMS12CachedIsPointerKey = &kMS12CachedIsPointerKey;
static BOOL gHIDRefreshScheduled = NO;
static __weak HIDService *gHIDRefreshExclude = nil;
static BOOL gHasHIDRefreshExclude = NO;

static NSUInteger MS12ConnectedHIDCount(void) {
    if (!gActiveHIDServices) return 0;
    NSArray<HIDService *> *snapshot = nil;
    @synchronized (gActiveHIDServices) {
        snapshot = [gActiveHIDServices allObjects];
    }
    NSUInteger count = 0;
    for (HIDService *hid in snapshot) {
        CBPeripheral *p = [hid respondsToSelector:@selector(peripheral)] ? [hid peripheral] : nil;
        id dev = [hid respondsToSelector:@selector(hidDevice)] ? [hid hidDevice] : nil;
        if (p && p.state == CBPeripheralStateConnected && dev != nil) {
            count++;
        }
    }
    return count;
}

static void MS12RefreshAllHIDConnectionParameters(HIDService *excludeService) {
    if (!gActiveHIDServices) return;
    NSArray<HIDService *> *snapshot = nil;
    @synchronized (gActiveHIDServices) {
        snapshot = [gActiveHIDServices allObjects];
    }
    for (HIDService *hid in snapshot) {
        if (hid == excludeService) continue;
        CBPeripheral *p = [hid respondsToSelector:@selector(peripheral)] ? [hid peripheral] : nil;
        id dev = [hid respondsToSelector:@selector(hidDevice)] ? [hid hidDevice] : nil;
        if (p && p.state == CBPeripheralStateConnected && dev != nil &&
            [hid respondsToSelector:@selector(hidDeviceDesiredConnectionParametersDidChange)]) {
            [hid hidDeviceDesiredConnectionParametersDidChange];
        }
    }
}

static void MS12ScheduleRefreshAllHIDConnectionParametersWithDelay(HIDService *excludeService, uint32_t delayMs) {
    dispatch_block_t scheduleBlock = ^{
        if (!gHIDRefreshScheduled) {
            gHIDRefreshExclude = excludeService;
            gHasHIDRefreshExclude = (excludeService != nil);
            gHIDRefreshScheduled = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delayMs * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                HIDService *ex = gHasHIDRefreshExclude ? gHIDRefreshExclude : nil;
                gHIDRefreshScheduled = NO;
                gHIDRefreshExclude = nil;
                gHasHIDRefreshExclude = NO;
                MS12RefreshAllHIDConnectionParameters(ex);
            });
        } else if (excludeService == nil || (gHasHIDRefreshExclude && gHIDRefreshExclude != excludeService)) {
            gHIDRefreshExclude = nil;
            gHasHIDRefreshExclude = NO;
        }
    };
    if ([NSThread isMainThread]) {
        scheduleBlock();
    } else {
        dispatch_async(dispatch_get_main_queue(), scheduleBlock);
    }
}

static void MS12ScheduleRefreshAllHIDConnectionParameters(HIDService *excludeService) {
    MS12ScheduleRefreshAllHIDConnectionParametersWithDelay(excludeService, 120U);
}

static BOOL MS12IsPointerHIDDescriptor(NSData *descriptor) {
    if (!descriptor || descriptor.length < 2) {
        return YES;
    }

    const uint8_t *bytes = (const uint8_t *)descriptor.bytes;
    NSUInteger len = descriptor.length;

    uint32_t usagePage = 0;
    uint32_t pendingUsage = 0;
    BOOL hasPendingUsage = NO;
    int collectionDepth = 0;

    uint32_t primaryPage = 0;
    uint32_t primaryUsage = 0;
    BOOL sawPrimaryApp = NO;
    BOOL anyPointerApp = NO;

    for (NSUInteger i = 0; i < len; ) {
        uint8_t b = bytes[i];
        if (b == 0xFE) {
            if (i + 2 > len) break;
            uint8_t dataLen = bytes[i + 1];
            if (i + 3 + (NSUInteger)dataLen > len) break;
            i += 3 + (NSUInteger)dataLen;
            continue;
        }

        uint8_t sizeCode = b & 0x03;
        NSUInteger dataSize = (sizeCode == 3) ? 4 : sizeCode;
        uint8_t type = (b >> 2) & 0x03;
        uint8_t tag = (b >> 4) & 0x0F;

        if (i + 1 + dataSize > len) break;

        uint32_t val = 0;
        for (NSUInteger k = 0; k < dataSize; k++) {
            val |= ((uint32_t)bytes[i + 1 + k]) << (8 * k);
        }

        if (type == 1 && tag == 0) {
            usagePage = val;
        } else if (type == 2 && tag == 0) {
            pendingUsage = val;
            hasPendingUsage = YES;
        } else if (type == 0 && tag == 0x0A) {
            if (collectionDepth == 0 && val == 0x01 && hasPendingUsage) {
                if (!sawPrimaryApp) {
                    primaryPage = usagePage;
                    primaryUsage = pendingUsage;
                    sawPrimaryApp = YES;
                }
                if (usagePage == 0x01 && (pendingUsage == 0x02 || pendingUsage == 0x01)) {
                    anyPointerApp = YES;
                }
            }
            collectionDepth++;
            hasPendingUsage = NO;
        } else if (type == 0 && tag == 0x0C) {
            if (collectionDepth > 0) collectionDepth--;
            hasPendingUsage = NO;
        } else if (type == 0) {
            hasPendingUsage = NO;
        }

        i += 1 + dataSize;
    }

    if (sawPrimaryApp && primaryPage == 0x01 && (primaryUsage == 0x02 || primaryUsage == 0x01)) {
        return YES;
    }
    if (sawPrimaryApp && primaryPage == 0x01 && (primaryUsage == 0x06 || primaryUsage == 0x07)) {
        return NO;
    }
    if (anyPointerApp) {
        return YES;
    }
    return sawPrimaryApp ? NO : YES;
}

static BOOL MS12IsPointerHIDService(HIDService *svc) {
    NSData *reportMap = (svc && [svc respondsToSelector:@selector(reportMapCharacteristic)])
                        ? svc.reportMapCharacteristic.value
                        : nil;
    if (!svc || !reportMap || reportMap.length < 2) {
        return MS12IsPointerHIDDescriptor(reportMap);
    }

    NSData *cachedMap = objc_getAssociatedObject(svc, kMS12CachedReportMapKey);
    NSNumber *cachedVal = objc_getAssociatedObject(svc, kMS12CachedIsPointerKey);
    if (cachedVal != nil && cachedMap != nil &&
        cachedMap.length == reportMap.length &&
        [cachedMap isEqualToData:reportMap]) {
        return [cachedVal boolValue];
    }

    BOOL isPtr = MS12IsPointerHIDDescriptor(reportMap);
    objc_setAssociatedObject(svc, kMS12CachedReportMapKey, [reportMap copy], OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(svc, kMS12CachedIsPointerKey, @(isPtr), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return isPtr;
}

static void MS12PerformBTLEScreenWakeRecovery(BOOL kickConnected) {
    Class cmCls = objc_getClass("ConnectionManager");
    ConnectionManager *cm = (cmCls && [cmCls respondsToSelector:@selector(instance)]) ? [cmCls instance] : nil;
    CBCentralManager *central = (cm && [cm respondsToSelector:@selector(centralManager)]) ? [cm centralManager] : nil;

    NSArray<HIDService *> *services = nil;
    if (gActiveHIDServices) {
        @synchronized (gActiveHIDServices) {
            services = [gActiveHIDServices allObjects];
        }
    }

    if (kickConnected && services) {
        for (HIDService *hid in services) {
            CBPeripheral *p = [hid respondsToSelector:@selector(peripheral)] ? [hid peripheral] : nil;
            if (!p || p.state != CBPeripheralStateConnected) continue;

            if ([hid respondsToSelector:@selector(hidControlPointCharacteristic)] && [hid hidControlPointCharacteristic]) {
                if ([hid respondsToSelector:@selector(setPmIsSuspended:)]) {
                    [hid setPmIsSuspended:NO];
                }
                if ([hid respondsToSelector:@selector(writeControlPointCommand:)]) {
                    [hid writeControlPointCommand:1];
                }
            }
            if ([hid respondsToSelector:@selector(hidDevice)] && [hid hidDevice] &&
                [hid respondsToSelector:@selector(hidDeviceDesiredConnectionParametersDidChange)]) {
                [hid hidDeviceDesiredConnectionParametersDidChange];
            }
        }
    }

    NSArray *peripherals = nil;
    if (cm && central && central.state == CBManagerStatePoweredOn) {
        if ([cm respondsToSelector:@selector(refreshPeripherals)]) {
            [cm refreshPeripherals];
        }
        if ([cm respondsToSelector:@selector(peripherals)] &&
            [cm respondsToSelector:@selector(isAlwaysConnecting:)] &&
            [cm respondsToSelector:@selector(connectPeripheral:)]) {
            peripherals = [[cm peripherals] copy];
            for (CBPeripheral *p in peripherals) {
                if (![p isKindOfClass:[CBPeripheral class]]) continue;
                if (p.state == CBPeripheralStateDisconnected && [cm isAlwaysConnecting:p]) {
                    MS12Log("BTLEServer", @"Screen wake: reconnecting BLE peripheral %@ (%@)",
                            p.name ?: @"Unknown", p.identifier);
                    [cm connectPeripheral:p];
                }
            }
        }
    } else if (cm && [cm respondsToSelector:@selector(peripherals)]) {
        peripherals = [[cm peripherals] copy];
    }

    if (kickConnected) {
        MS12Log("BTLEServer", @"Screen wake recovery: centralState=%ld peripherals=%lu activeHID=%lu",
                (long)(central ? central.state : -1),
                (unsigned long)(peripherals ? peripherals.count : 0),
                (unsigned long)(services ? services.count : 0));
    }
}

static void MS12BTLEScreenWakeCallback(CFNotificationCenterRef center,
                                       void *observer,
                                       CFStringRef name,
                                       const void *object,
                                       CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        MS12PerformBTLEScreenWakeRecovery(YES);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MS12PerformBTLEScreenWakeRecovery(YES);
        });
    });
}

static dispatch_queue_t MS12BTLEServerRootQueue58R(void) {
    static dispatch_queue_t gBTLERootQ58R = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gBTLERootQ58R = MS12CreateFixedPriorityRootQueue("com.mcpengu.ms12.btle58r", 58);
    });
    return gBTLERootQ58R;
}

static void MS12ApplyBTLEServerFixedPriority58R(BOOL forceTargetQueue) {
    dispatch_queue_t rootQ = MS12BTLEServerRootQueue58R();

    int curPol = 0;
    struct sched_param curSp;
    memset(&curSp, 0, sizeof(curSp));
    BOOL already58R = (pthread_getschedparam(pthread_self(), &curPol, &curSp) == 0 &&
                       curPol == SCHED_RR && curSp.sched_priority == 58);
    if (already58R && !forceTargetQueue) {
        return;
    }

    int effPrio = already58R ? 58 : MS12PromoteCurrentThreadFixedPriority(58);
    Class cmCls = objc_getClass("ConnectionManager");
    ConnectionManager *cm = (cmCls && [cmCls respondsToSelector:@selector(instance)]) ? [cmCls instance] : nil;
    if (cm && rootQ && [cm respondsToSelector:@selector(setCentralManagerConnectionTargetQueue:)]) {
        [cm setCentralManagerConnectionTargetQueue:rootQ];
    }
    MS12Log("BTLEServer", @"Activated fixed-priority 58R HID policy (mainPrio=%d rootQ=%p)", effPrio, rootQ);
}

static const void *kMS12HIDGenericStoppedKey = &kMS12HIDGenericStoppedKey;

%group BTLEServerHooks

%hook CBPeripheral

- (BOOL)isLinkEncrypted {
    if (gForceEncryptedPass) {
        return YES;
    }
    return %orig;
}

%end

%hook PolicyManager

- (void)activateHIDPolicy {
    %orig;
    MS12ApplyBTLEServerFixedPriority58R(YES);
}

- (void)deactivateHIDPolicy {
    NSUInteger activeCount = MS12ConnectedHIDCount();
    if (activeCount > 0) {
        MS12Log("BTLEServer", @"Keeping 58R HID policy active during deactivateHIDPolicy (activeHID=%lu)",
                (unsigned long)activeCount);
        return;
    }
    %orig;
}

%end

%hook HIDGenericDevice

- (void)setQueue:(dispatch_queue_t)queue {
    if (queue) {
        dispatch_queue_t rootQ = MS12BTLEServerRootQueue58R();
        if (rootQ) {
            dispatch_set_target_queue(queue, rootQ);
        }
    }
    %orig;
}

- (void)start {
    objc_setAssociatedObject(self, kMS12HIDGenericStoppedKey, nil, OBJC_ASSOCIATION_ASSIGN);
    %orig;
}

- (void)stop {
    if (objc_getAssociatedObject(self, kMS12HIDGenericStoppedKey) != nil) {
        return;
    }
    objc_setAssociatedObject(self, kMS12HIDGenericStoppedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (![self respondsToSelector:@selector(queue)] || [self queue] == nil) {
        MS12Log("BTLEServer", @"Skipping HIDGenericDevice stop with nil queue on %@", self);
        return;
    }
    %orig;
}

%end

%hook HIDDevice

- (ConnectionParameters *)desiredConnectionParameters {
    /*
     * 1:2 harmonically-aligned, role-tagged BLE HID parameters for BCM4324:
     * - Always keep minInterval = 7.5ms so LeConnectionManager::validateRemoteParams
     *   accepts peripheral L2CAP update requests.
     * - Timeout role markers: 5020ms = Pointer (Mouse), 5040ms = Keyboard/non-pointer
     *   (bluetoothd strips marker to 5000ms after recording the authoritative handle role).
     * - Even under A2DP or 3+ total devices (multi3), Mouse stays locked to 7.50ms
     *   (pref=7.50ms, lat=0, pairs=6) so bursts drain in one event without queueing, and
     *   Keyboard locks to exact 1:2 harmonic 15.0ms, lat=5, pairs=2 (matching AULA-S75Pro-1
     *   to eliminate L2CAP param update storms).
     */
    ConnectionParameters *params = %orig;
    if (params) {
        HIDService *svc = ([self respondsToSelector:@selector(service)] ? (HIDService *)[self service] : nil);
        BOOL isPointer = MS12IsPointerHIDService(svc);
        NSUInteger activeCount = MS12ConnectedHIDCount();
        BOOL scoActive = (gAudioCoexFlags & MS12_AUDIO_COEX_SCO) != 0;
        BOOL a2dpActive = (gAudioCoexFlags & MS12_AUDIO_COEX_A2DP) != 0;
        BOOL multi3Active = ((gAudioCoexFlags & MS12_AUDIO_COEX_MULTI3) != 0) || (activeCount >= 3);

        float minInt = 7.5f;
        float prefInt = 7.5f;
        float maxInt = 15.0f;
        int pairs = 6;
        int prefLat = 0;
        int maxLat = 0;
        int timeout = isPointer ? 5020 : 5040;

        if (isPointer) {
            if (scoActive) {
                minInt = 15.0f;
                prefInt = 15.0f;
                maxInt = 15.0f;
                prefLat = 0;
                maxLat = 1;
                pairs = 2;
            } else if (a2dpActive || activeCount >= 2 || multi3Active) {
                minInt = 7.5f;
                prefInt = 7.5f;
                maxInt = 7.5f;
                prefLat = 0;
                maxLat = 0;
                pairs = 3;
            } else {
                minInt = 7.5f;
                prefInt = 7.5f;
                maxInt = 15.0f;
                prefLat = 0;
                maxLat = 0;
                pairs = 6;
            }
        } else {
            if (scoActive) {
                minInt = 15.0f;
                prefInt = 22.5f;
                maxInt = 30.0f;
                prefLat = 2;
                maxLat = 4;
                pairs = 2;
            } else {
                minInt = 7.5f;
                prefInt = 15.0f;
                maxInt = 15.0f;
                prefLat = 0;
                maxLat = 0;
                pairs = 3;
            }
        }

        [params setMinInterval:minInt];
        [params setPreferredInterval:prefInt];
        [params setMaxInterval:maxInt];
        [params setPreferredSlaveLatency:prefLat];
        [params setMaxSlaveLatency:maxLat];
        if ([params respondsToSelector:@selector(setPairs:)]) [params setPairs:pairs];
        if ([params respondsToSelector:@selector(setTimeout:)]) [params setTimeout:timeout];

        const char *audioTag = (a2dpActive && scoActive) ? "a2dp+sco"
                             : (scoActive ? "sco" : (a2dpActive ? "a2dp" : "none"));
        MS12Log("BTLEServer",
                @"Configured BLE params for %@: role=%s activeHID=%lu multi3=%d audio=%s pref=%.2fms pairs=%d lat=%d to=%d",
                self.peripheral.name ?: self,
                isPointer ? "mouse" : "keyboard",
                (unsigned long)activeCount,
                (int)multi3Active,
                audioTag,
                prefInt,
                pairs,
                prefLat,
                timeout);
    }
    return params;
}

%end

%hook ConnectionManager

- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
    %orig;
    MS12ApplyBTLEServerFixedPriority58R(NO);
    if (peripheral) {
        MS12Log("BTLEServer", @"Connected BLE peripheral %@", peripheral.name ?: peripheral.identifier);
    }
}

- (void)peripheralPairingDidFail:(NSNotification *)note {
    CBPeripheral *peripheral = [note object];
    MS12Log("BTLEServer", @"Intercepted peripheralPairingDidFail for %@ (%@) — preventing blacklist/disconnect",
            peripheral.name, peripheral.identifier);
    NSMutableSet *bl = [self blacklistedIdentifiers];
    if (bl && peripheral.identifier) {
        [bl removeObject:peripheral.identifier];
    }
    /* Intentionally do NOT call %orig so transient SMP hiccups never blacklist or drop the link */
}

- (void)authDidFail:(NSNotification *)note {
    CBPeripheral *peripheral = [note object];
    MS12Log("BTLEServer", @"authDidFail for %@ (%@) — clearing blacklist",
            peripheral.name, peripheral.identifier);
    %orig;
    NSMutableSet *bl = [self blacklistedIdentifiers];
    if (bl) {
        [bl removeAllObjects];
    }
}

- (NSMutableSet *)blacklistedIdentifiers {
    NSMutableSet *set = %orig;
    if ([set count] > 0) {
        [set removeAllObjects];
    }
    return set;
}

- (void)analyzeConnectionError:(NSError *)error peripheral:(CBPeripheral *)peripheral info:(id)info {
    /*
     * Verified via BTLEServer 0x1000154bc: stock implementation posts
     * PeerIsNotUsingBuiltinServiceNotification after 5 disconnect strikes,
     * causing bluetoothd to strip HasBuiltinServices and permanently break
     * BLE mouse auto-reconnect after sleep/wake! Suppress to keep connectAlways intact.
     */
    MS12Log("BTLEServer", @"Suppressing analyzeConnectionError strike counter for %@ (err=%@)",
            peripheral.name ?: peripheral.identifier, error);
}

%end

%hook HIDService

- (void)start {
    %orig;
    if (gActiveHIDServices) {
        @synchronized (gActiveHIDServices) {
            [gActiveHIDServices addObject:self];
        }
    }
}

- (void)stop {
    if (gActiveHIDServices) {
        @synchronized (gActiveHIDServices) {
            [gActiveHIDServices removeObject:self];
        }
    }
    %orig;
    MS12ScheduleRefreshAllHIDConnectionParameters(nil);
}

- (void)writeControlPointCommand:(unsigned char)command {
    if (command == 0) {
        MS12Log("BTLEServer", @"Suppressing HID Control Point Suspend (0x00) for %@",
                self.peripheral.name ?: self.peripheral.identifier);
        return;
    }
    %orig;
}

- (void)createHIDDeviceIfEverythingReady {
    BOOL hadDevice = (self.hidDevice != nil);
    %orig;

    if (self.hidDevice != nil) {
        if (gActiveHIDServices) {
            @synchronized (gActiveHIDServices) {
                [gActiveHIDServices addObject:self];
            }
        }
        if (!hadDevice) {
            MS12Log("BTLEServer", @"Created BLE HIDDevice %@ for peripheral %@",
                    self.hidDevice, self.peripheral.name);
            HIDService *createdService = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                MS12ApplyBTLEServerFixedPriority58R(NO);
                MS12ScheduleRefreshAllHIDConnectionParameters(createdService);
            });
        }
        return;
    }

    CBCharacteristic *rm = self.reportMapCharacteristic;
    CBCharacteristic *hi = self.hidInformationCharacteristic;
    CBPeripheral *p = [self peripheral];
    if (!rm.value || !hi.value || ![self allInputReportsReady] || !p) {
        return;
    }

    if (![p isLinkEncrypted]) {
        MS12Log("BTLEServer", @"HOGP reports ready for %@ (%@) while link unencrypted; scheduling 1.2s encryption grace retry",
                p.name, p.identifier);
        __weak HIDService *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            HIDService *strongSelf = weakSelf;
            if (!strongSelf || strongSelf.hidDevice != nil) return;
            CBPeripheral *curP = [strongSelf peripheral];
            if (!curP || curP.state != CBPeripheralStateConnected) return;

            if ([curP isLinkEncrypted]) {
                MS12Log("BTLEServer", @"Link encrypted after grace period for %@; creating HIDDevice", curP.name);
                [strongSelf createHIDDeviceIfEverythingReady];
            } else {
                MS12Log("BTLEServer", @"Creating unencrypted BLE HIDDevice fallback for %@ (%@)", curP.name, curP.identifier);
                gForceEncryptedPass = YES;
                [strongSelf createHIDDeviceIfEverythingReady];
                gForceEncryptedPass = NO;
            }
        });
    }
}

%end

%end /* group BTLEServerHooks */

%ctor {
    @autoreleasepool {
        MS12Log("ctor", @"Loaded into BTLEServer");
        gActiveHIDServices = [NSHashTable weakObjectsHashTable];
        %init(BTLEServerHooks);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        MS12BTLEScreenWakeCallback,
                                        CFSTR(MS12_SCREEN_WAKE_NOTIFY),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        notify_register_dispatch(MS12_AUDIO_COEX_NOTIFY,
                                 &gAudioCoexNotifyToken,
                                 dispatch_get_main_queue(),
                                 ^(int token) {
            uint64_t state = 0;
            if (notify_get_state(token, &state) == NOTIFY_STATUS_OK && state != gAudioCoexFlags) {
                uint64_t prevFlags = gAudioCoexFlags;
                gAudioCoexFlags = state;
                BOOL enteringAudio = ((prevFlags & (MS12_AUDIO_COEX_A2DP | MS12_AUDIO_COEX_SCO)) == 0) &&
                                     ((state & (MS12_AUDIO_COEX_A2DP | MS12_AUDIO_COEX_SCO)) != 0);
                MS12Log("BTLEServer", @"Coex state changed: flags=0x%llx (a2dp=%d sco=%d multi3=%d)",
                        state,
                        (int)((state & MS12_AUDIO_COEX_A2DP) != 0),
                        (int)((state & MS12_AUDIO_COEX_SCO) != 0),
                        (int)((state & MS12_AUDIO_COEX_MULTI3) != 0));
                MS12ScheduleRefreshAllHIDConnectionParametersWithDelay(nil, enteringAudio ? 20U : 120U);
            }
        });
        if (gAudioCoexNotifyToken != -1) {
            uint64_t initialState = 0;
            if (notify_get_state(gAudioCoexNotifyToken, &initialState) == NOTIFY_STATUS_OK) {
                gAudioCoexFlags = initialState;
            }
        }

        MS12Log("BTLEServer", @"Installed BTLEServer v1.0.0 hooks (Harmonic A2DP/SCO Coex + CachedDescriptor + FixedPrio 58R HIDPolicy + ScreenWakeRecovery)");
    }
}
