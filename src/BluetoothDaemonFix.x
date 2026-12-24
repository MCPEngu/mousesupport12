#import <Foundation/Foundation.h>
#include <mach/mach_time.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <dispatch/dispatch.h>
#include <os/lock.h>
#include <notify.h>
#include <substrate.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#import "MS12Internal.h"
#import "MS12Prefs.h"
#import "MS12Sched.h"
#import "MS12BTResolver.h"

/*
 * Verified iOS 12.5.7 (16H81) arm64 /usr/sbin/bluetoothd offsets (base 0x100000000):
 * - 0x2b0d94: HidService::isDeviceSupported(void *this, void *device, bool *outSupported)
 *             prologue: 0xd10583ff (sub sp, sp, #0x160)
 * - 0x232290: BtDevice::getClassOfDevice(void *device, uint32_t *outCoD)
 * - 0x231bc4: BtDevice::getDeviceType(void *device) -> uint32_t (24=KB, 25=Mouse, 26=Gamepad)
 * - 0x2ae924: HidService::onConnectedSetProtocol(void *this, void *device, uint16_t handle)
 *             prologue: 0xd10203ff (sub sp, sp, #0x80)
 * - 0x372644: LeServer::hasPairingAgentForDevice(void *this, NSUUID *uuid, bool *outIsProg)
 *             prologue: 0xa9bd57f6 (stp x22, x21, [sp, #-0x30]!)
 * - 0x3726f4: LeServer::dispatchPairingRequest(void *this, NSUUID *uuid, uint32_t type, NSNumber *passkey)
 *             prologue: 0xd10503ff (sub sp, sp, #0x140)
 * - 0x36f3fc: LeServer::findPairingSession(void *this, NSUUID *uuid, uint32_t mode) -> void *node
 * - 0x1daae0: UIAlertManager::sharedInstance(void) -> void *
 * - 0x35b64c: LePairingManager::respondToPairingRequest(void *this, NSUUID *uuid, uint32_t accept, uint32_t passkey)
 * - 0x352a0c: LeScanRequest::canDeliverWhilePaused(void *this) -> bool
 *             prologue: 0xa9be4ff4 (stp x20, x19, [sp, #-0x20]!)
 * - 0x4786c0: LePairingManager *gLePairingManager
 * - 0x4786c8: dispatch_once_t gLePairingManagerOnce
 * - 0x46b210: dispatch_block_t gLePairingManagerInitBlock
 * - 0x0cfa38: OI_DevMgr_IsValidLEHandle(void *leHandle) -> bool
 * - 0x0d0dc4: OI_DevMgr_NumAclConnections(void) -> uint32_t
 * - 0x0d0e40: OI_DevMgr_IterAclConnections(void **cursor) -> bool
 *             prologue: 0xa9be4ff4 (stp x20, x19, [sp, #-0x20]!)
 * - 0x0d0f2c: OI_DevMgr_NumLEConnections(void) -> uint32_t
 * - 0x0d0fa8: OI_DevMgr_IterLEConnections(void **cursor) -> bool
 * - 0x0d109c: OI_DevMgr_NumSCOConnections(void) -> uint32_t
 * - 0x0baec0: OI_DevMgr_ExitSniffMode(const void *bdAddr) -> uint32_t
 *             prologue: 0xd100c3ff (sub sp, sp, #0x30)
 * - 0x0b9efc: HCI_ModeChange_Handler(u32 status, void *acl, u8 mode, u16 interval) -> void
 *             prologue: 0xd10203ff (sub sp, sp, #0x80)
 * - 0x1d9bec: BTDriver::sharedInstance(void) -> void * (vtable[0x208] = setOlympicMaxTxRxPairs)
 * - 0x1aa000: BTDriver::setA2dpAclSimultaneous(void *driver, bool enable, bool wait) -> int
 *             prologue: 0xd10183ff (sub sp, sp, #0x60)
 * - 0x1ac3c4: BTDriver::writeHiPrioConn(void *driver, u64 bdAddrPacked, u32 devType, u32 requesterID, u32 high, u32 enableEPA, u32 wait) -> int
 *             prologue: 0xd10383ff (sub sp, sp, #0xe0)
 * - 0x125780: OI_LE_Connect(const void *addrStruct, u16 scanInt, u16 scanWin, u16 connIntMs, u16 latency, u16 maxCE) -> uint32_t
 *             prologue: 0xd10443ff (sub sp, sp, #0x110)
 * - 0x125e68: OI_LE_AutoConnect(u16 scanInt, u16 scanWin, u16 connIntMs, u16 latency, u16 maxCE) -> uint32_t
 *             prologue: 0xd103c3ff (sub sp, sp, #0xf0)
 * - 0x126954: ClassicSynchronousConfigChanged(void) -> void
 *             prologue: 0xd101c3ff (sub sp, sp, #0x70)
 * - 0x1275ac: LE_MasterUpdateConnectionParams(void *leHandle, u16 minInt, u16 maxInt, u16 latency, u16 timeout, u16 minCE, u16 maxCE) -> uint32_t
 *             prologue: 0xd10303ff (sub sp, sp, #0xc0)
 * - 0x481eb6: gLeConnecting (uint8_t: 1 while LE_Create_Connection is pending in controller)
 * - 0x24a824: init_coreBluetooth_queue(void) -> void (populates gBTBase + 0x484e70)
 *             prologue: 0xa9be4ff4 (stp x20, x19, [sp, #-0x20]!)
 * - 0x0152a4: AttSession::AttSession(void *this, u64 sessionId, void *xpcConn, void *clientQueue)
 *             prologue: 0xd100c3ff (sub sp, sp, #0x30)
 * - 0x33b9e4: LeConnectionManager::getAutoConnectScanParams(void *this, u16 *outInterval, u16 *outWindow)
 *             prologue: 0xd10103ff (sub sp, sp, #0x40)
 * - 0x34e2d0: LeObserver::getScanParameters(void *this, MS12LeScanParams *outParams) -> uint8_t
 *             prologue: 0xa9ba6ffc (stp x28, x27, [sp, #-0x60]!)
 */

static uintptr_t gBTBase = 0;
static MS12BTResolvedOffsets gBT;

typedef bool (*FnGetClassOfDevice)(void *device, uint32_t *outCoD);
typedef uint32_t (*FnGetDeviceType)(void *device);
typedef void *(*FnFindPairingSession)(void *leServer, id uuid, uint32_t mode);
typedef void *(*FnGetUIAlertManager)(void);
typedef void (*FnRespondToPairing)(void *lePairingMgr, id uuid, uint32_t accept, uint32_t passkey);
typedef bool (*FnIsValidLEHandle)(void *leHandle);
typedef uint32_t (*FnNumConnections)(void);
typedef bool (*FnIterLEConnections)(void **cursor);
typedef bool (*FnIterAclConnections)(void **cursor);
typedef uint32_t (*FnExitSniffMode)(const void *bdAddr);
typedef void *(*FnGetBTDriver)(void);

static FnGetClassOfDevice    fn_getClassOfDevice   = NULL;
static FnGetDeviceType       fn_getDeviceType      = NULL;
static FnFindPairingSession  fn_findPairingSession = NULL;
static FnGetUIAlertManager   fn_getUIAlertManager  = NULL;
static FnRespondToPairing    fn_respondToPairing   = NULL;
static FnIsValidLEHandle     fn_isValidLEHandle    = NULL;
static FnNumConnections      fn_numAcl             = NULL;
static FnNumConnections      fn_numLE              = NULL;
static FnIterLEConnections   fn_iterLE             = NULL;
static FnIterAclConnections  fn_iterAcl            = NULL;
static FnNumConnections      fn_numSCO             = NULL;
static FnExitSniffMode       fn_exitSniffMode      = NULL;
static FnGetBTDriver         fn_getBTDriver        = NULL;

static void (*orig_HidService_isDeviceSupported)(void *thisPtr, void *device, bool *outSupported) = NULL;
static int  (*orig_HidService_onConnectedSetProtocol)(void *thisPtr, void *device, uint16_t handle) = NULL;
static bool (*orig_LeServer_hasPairingAgent)(void *thisPtr, id uuid, bool *outIsProg) = NULL;
static void (*orig_LeServer_dispatchPairingRequest)(void *thisPtr, id uuid, uint32_t pairingType, uint32_t passkey) = NULL;
static bool (*orig_LeScanRequest_canDeliverWhilePaused)(void *thisPtr) = NULL;
static int  (*orig_BTDriver_setA2dpAclSimultaneous)(void *driver, bool enable, bool wait) = NULL;
static void (*orig_Adp_setStreaming)(void *thisPtr, uint8_t streaming, void *device) = NULL;
static int  (*orig_BTDriver_writeHiPrioConn)(void *driver, uint64_t bdAddrPacked, uint32_t devType, uint32_t requesterID, uint32_t high, uint32_t enableEPA, uint32_t wait) = NULL;
static void (*orig_HCI_ModeChange_Handler)(uint32_t status, void *acl, uint8_t mode, uint16_t interval) = NULL;
static void (*orig_ClassicSynchronousConfigChanged)(void) = NULL;
static uint32_t (*orig_OI_LE_Connect)(const void *addrStruct, uint16_t scanInt, uint16_t scanWin, uint16_t connIntMs, uint16_t latency, uint16_t maxCE) = NULL;
static uint32_t (*orig_OI_LE_AutoConnect)(uint16_t scanInt, uint16_t scanWin, uint16_t connIntMs, uint16_t latency, uint16_t maxCE) = NULL;
static uint32_t (*orig_LE_MasterUpdateConnectionParams)(void *leHandle, uint16_t minInt, uint16_t maxInt, uint16_t latency, uint16_t timeout, uint16_t minCE, uint16_t maxCE) = NULL;
typedef struct __attribute__((packed)) {
    uint8_t  scanType;        /* +0x00: 0 = active, 1 = passive */
    uint8_t  ownAddrType;     /* +0x01 */
    uint8_t  filterPolicy;    /* +0x02 */
    uint8_t  duplicateFilter; /* +0x03: 1 = filter duplicates */
    uint16_t interval;        /* +0x04: 0.625ms units */
    uint16_t window;          /* +0x06: 0.625ms units */
    uint8_t  flags8;          /* +0x08 */
    uint8_t  pad9;            /* +0x09 */
} MS12LeScanParams;

static void (*orig_init_coreBluetooth_queue)(void) = NULL;
static void *(*orig_AttSession_ctor)(void *thisPtr, uint64_t sessionId, void *xpcConn, void *clientQueueRaw) = NULL;
static void (*orig_LeConnMgr_getAutoConnectScanParams)(void *thisPtr, uint16_t *outInterval, uint16_t *outWindow) = NULL;
static uint8_t (*orig_LeObserver_getScanParameters)(void *thisPtr, MS12LeScanParams *outParams) = NULL;

static dispatch_queue_t gHighPrioRootQueue58R = NULL;
static dispatch_queue_t gCoexQueue = NULL;
static dispatch_source_t gA2dpOffDebounceTimer = NULL;
static int gAudioCoexToken = -1;
static volatile bool gA2dpActive = false;
static volatile bool gScoActive = false;
static os_unfair_lock gCoexSyncLock = OS_UNFAIR_LOCK_INIT;
static bool gLastSyncValid = false;
static bool gLastSyncA2dp = false;
static bool gLastSyncSco = false;
static uint32_t gLastSyncConnsBucket = 0;
static bool gAppliedCoexValid = false;
static bool gAppliedCoexA2dp = false;
static bool gAppliedCoexSco = false;
static uint32_t gAppliedCoexBucket = 0;
static uint64_t gLastPostedFlags = UINT64_MAX;
static uint8_t gLastMaxTxRxPairs = 7;

static os_unfair_lock gClassicCoexLock = OS_UNFAIR_LOCK_INIT;
static double gLastLEConnectAttemptSec = 0.0;
static double gLastExitSniffSec = 0.0;
static double gLastTightSniffSec = 0.0;
static uint16_t gLastTightSniffSlots = 0;
static double gLastLECreateLogSec = 0.0;
static double gLastTightSniffLogSec = 0.0;

#define MS12_MAX_HIPRIO_SLOTS 8
typedef struct {
    uint64_t bdAddr;
    uint32_t devType;
    uint32_t requesterID;
    bool     wantsHiPrio;
    bool     activeInChip;
} MS12HiPrioSlot;

static os_unfair_lock gHiPrioLock = OS_UNFAIR_LOCK_INIT;
static MS12HiPrioSlot gHiPrioSlots[MS12_MAX_HIPRIO_SLOTS];

enum {
    MS12_ROLE_UNKNOWN  = 0,
    MS12_ROLE_POINTER  = 1,
    MS12_ROLE_KEYBOARD = 2,
};

#define MS12_MAX_LE_HANDLES 16
typedef struct {
    void    *handle;
    uint8_t  role;
    double   lastForcedUpdateSec;
    double   lastCoexAdjustSec;
    double   lastRejectLogSec;
    bool     active;
} MS12LEHandleSlot;

static os_unfair_lock gPtrHandleLock = OS_UNFAIR_LOCK_INIT;
static MS12LEHandleSlot gHandleSlots[MS12_MAX_LE_HANDLES];

static double MS12BTNowSeconds(void) {
    static double gTicksToSec = 0.0;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mach_timebase_info_data_t tb = {0, 0};
        mach_timebase_info(&tb);
        gTicksToSec = ((double)tb.numer / (double)tb.denom) * 1e-9;
    });
    return (double)mach_absolute_time() * gTicksToSec;
}

static uint8_t MS12UpdateLEHandleRole(void *leHandle,
                                      uint16_t origMinInt,
                                      uint16_t origMaxInt,
                                      uint16_t origLatency,
                                      uint16_t origTimeout,
                                      uint16_t origMinCE,
                                      uint16_t origMaxCE,
                                      double *outLastForcedSec) {
    double lastForced = 0.0;
    uint8_t resolvedRole = MS12_ROLE_UNKNOWN;

    os_unfair_lock_lock(&gPtrHandleLock);
    int foundIdx = -1;
    int freeIdx = -1;
    for (int i = 0; i < MS12_MAX_LE_HANDLES; i++) {
        if (gHandleSlots[i].active) {
            if (!fn_isValidLEHandle || !fn_isValidLEHandle(gHandleSlots[i].handle)) {
                memset(&gHandleSlots[i], 0, sizeof(gHandleSlots[i]));
                if (freeIdx < 0) freeIdx = i;
                continue;
            }
            if (gHandleSlots[i].handle == leHandle) {
                foundIdx = i;
            }
        } else if (freeIdx < 0) {
            freeIdx = i;
        }
    }

    if (origTimeout == 502U) {
        resolvedRole = MS12_ROLE_POINTER;
    } else if (origTimeout == 504U) {
        resolvedRole = MS12_ROLE_KEYBOARD;
    } else if (foundIdx >= 0 && gHandleSlots[foundIdx].role != MS12_ROLE_UNKNOWN) {
        resolvedRole = gHandleSlots[foundIdx].role;
    } else if (origTimeout == 500U && (origMinInt >= 6U && origMinInt <= 9U) &&
               origMaxInt == origMinInt && origLatency == 0U &&
               (origMinCE >= 1U && origMaxCE >= 2U && origMaxCE <= 6U)) {
        /* Fallback only for exact BTLEServerFix pointer profile before 5020ms marker arrives */
        resolvedRole = MS12_ROLE_POINTER;
    }

    int targetIdx = (foundIdx >= 0) ? foundIdx : freeIdx;
    if (targetIdx >= 0) {
        if (foundIdx < 0) {
            memset(&gHandleSlots[targetIdx], 0, sizeof(gHandleSlots[targetIdx]));
            gHandleSlots[targetIdx].handle = leHandle;
            gHandleSlots[targetIdx].active = true;
        }
        if (resolvedRole != MS12_ROLE_UNKNOWN) {
            gHandleSlots[targetIdx].role = resolvedRole;
        }
        lastForced = gHandleSlots[targetIdx].lastForcedUpdateSec;
        resolvedRole = gHandleSlots[targetIdx].role;
    }
    os_unfair_lock_unlock(&gPtrHandleLock);

    if (outLastForcedSec) {
        *outLastForcedSec = lastForced;
    }
    return resolvedRole;
}

static bool MS12HasActivePointer(void) {
    bool found = false;
    os_unfair_lock_lock(&gPtrHandleLock);
    for (int i = 0; i < MS12_MAX_LE_HANDLES; i++) {
        if (!gHandleSlots[i].active) continue;
        if (!fn_isValidLEHandle || !fn_isValidLEHandle(gHandleSlots[i].handle)) {
            memset(&gHandleSlots[i], 0, sizeof(gHandleSlots[i]));
            continue;
        }
        if (gHandleSlots[i].role == MS12_ROLE_POINTER) {
            found = true;
        }
    }
    os_unfair_lock_unlock(&gPtrHandleLock);
    return found;
}

static uint8_t MS12GetLEHandleRole(void *leHandle) {
    uint8_t role = MS12_ROLE_UNKNOWN;
    os_unfair_lock_lock(&gPtrHandleLock);
    for (int i = 0; i < MS12_MAX_LE_HANDLES; i++) {
        if (gHandleSlots[i].active && gHandleSlots[i].handle == leHandle) {
            role = gHandleSlots[i].role;
            break;
        }
    }
    os_unfair_lock_unlock(&gPtrHandleLock);
    return role;
}

static double MS12GetLastCoexAdjust(void *leHandle) {
    double lastSec = 0.0;
    os_unfair_lock_lock(&gPtrHandleLock);
    for (int i = 0; i < MS12_MAX_LE_HANDLES; i++) {
        if (gHandleSlots[i].active && gHandleSlots[i].handle == leHandle) {
            lastSec = gHandleSlots[i].lastCoexAdjustSec;
            break;
        }
    }
    os_unfair_lock_unlock(&gPtrHandleLock);
    return lastSec;
}

static void MS12RecordCoexAdjust(void *leHandle, double nowSec) {
    os_unfair_lock_lock(&gPtrHandleLock);
    int foundIdx = -1;
    int freeIdx = -1;
    for (int i = 0; i < MS12_MAX_LE_HANDLES; i++) {
        if (gHandleSlots[i].active) {
            if (gHandleSlots[i].handle == leHandle) {
                foundIdx = i;
                break;
            }
        } else if (freeIdx < 0) {
            freeIdx = i;
        }
    }
    int idx = (foundIdx >= 0) ? foundIdx : freeIdx;
    if (idx >= 0) {
        if (foundIdx < 0) {
            memset(&gHandleSlots[idx], 0, sizeof(gHandleSlots[idx]));
            gHandleSlots[idx].handle = leHandle;
            gHandleSlots[idx].role = MS12_ROLE_UNKNOWN;
            gHandleSlots[idx].active = true;
        }
        gHandleSlots[idx].lastCoexAdjustSec = nowSec;
    }
    os_unfair_lock_unlock(&gPtrHandleLock);
}

static void MS12RecordHandleForcedUpdate(void *leHandle, double nowSec) {
    os_unfair_lock_lock(&gPtrHandleLock);
    int foundIdx = -1;
    int freeIdx = -1;
    for (int i = 0; i < MS12_MAX_LE_HANDLES; i++) {
        if (gHandleSlots[i].active) {
            if (gHandleSlots[i].handle == leHandle) {
                foundIdx = i;
                break;
            }
        } else if (freeIdx < 0) {
            freeIdx = i;
        }
    }
    int idx = (foundIdx >= 0) ? foundIdx : freeIdx;
    if (idx >= 0) {
        if (foundIdx < 0) {
            memset(&gHandleSlots[idx], 0, sizeof(gHandleSlots[idx]));
            gHandleSlots[idx].handle = leHandle;
            gHandleSlots[idx].role = MS12_ROLE_UNKNOWN;
            gHandleSlots[idx].active = true;
        }
        gHandleSlots[idx].lastForcedUpdateSec = nowSec;
    }
    os_unfair_lock_unlock(&gPtrHandleLock);
}

static bool MS12ShouldLogHandleReject(void *leHandle, double nowSec) {
    bool shouldLog = false;
    os_unfair_lock_lock(&gPtrHandleLock);
    for (int i = 0; i < MS12_MAX_LE_HANDLES; i++) {
        if (gHandleSlots[i].active && gHandleSlots[i].handle == leHandle) {
            if (gHandleSlots[i].lastRejectLogSec == 0.0 || (nowSec - gHandleSlots[i].lastRejectLogSec) >= 15.0) {
                gHandleSlots[i].lastRejectLogSec = nowSec;
                shouldLog = true;
            }
            break;
        }
    }
    os_unfair_lock_unlock(&gPtrHandleLock);
    return shouldLog;
}

static bool hook_LeScanRequest_canDeliverWhilePaused(void *thisPtr) {
    bool allowed = orig_LeScanRequest_canDeliverWhilePaused(thisPtr);
    if (!allowed && thisPtr != NULL) {
        /*
         * CRITICAL iOS 12 BCM43342 COEX FIX:
         * When Settings -> Bluetooth runs continuous Classic BT inquiry (4 x 1.28s periods),
         * bluetoothd places BLE LeScanRequests into state 0x20 (paused for Classic inquiry).
         * Stock sub_100352a0c drops ALL nil-UUID BLE advertisements during state 0x20 unless
         * kCBScanOptionAllowedWhenPaused / AppleFilter is set, hiding BLE mice
         * that omit 0x1812 or AD flags from primary advertisements.
         */
        uint32_t scanState = *(const uint32_t *)((uintptr_t)thisPtr + 0x14);
        if (scanState == 0x20U) {
            return true;
        }
    }
    return allowed;
}

static void hook_HidService_isDeviceSupported(void *thisPtr, void *device, bool *outSupported) {
    orig_HidService_isDeviceSupported(thisPtr, device, outSupported);
    if (!outSupported || *outSupported || !device) {
        return;
    }

    uint32_t cod = 0;
    if (fn_getClassOfDevice && fn_getClassOfDevice(device, &cod) && cod != 0) {
        /* Major Device Class 0x0500 = Peripheral (Mouse 0x0580, Keyboard 0x0540, Combo 0x05C0, Gamepad 0x0508) */
        if ((cod & 0x1F00U) == 0x0500U) {
            *outSupported = true;
            MS12Log("bluetoothd", @"Enabled Classic HID support for peripheral CoD=0x%06x", cod);
            return;
        }
    }

    if (fn_getDeviceType) {
        uint32_t devType = fn_getDeviceType(device);
        /* 24 = Keyboard, 25 = Mouse/Pointing, 26 = Gamepad/Joystick */
        if (devType == 24 || devType == 25 || devType == 26) {
            *outSupported = true;
            MS12Log("bluetoothd", @"Enabled Classic HID support for deviceType=%u (CoD=0x%06x)", devType, cod);
            return;
        }
    }
}

static int hook_HidService_onConnectedSetProtocol(void *thisPtr, void *device, uint16_t handle) {
    int rc = orig_HidService_onConnectedSetProtocol(thisPtr, device, handle);
    if (rc == 0 || !thisPtr) {
        return rc;
    }

    /*
     * Composite Classic BT 3.0 keyboards/mice (such as AULA-F75 3.0 KB) already boot in
     * Report Protocol per Bluetooth HID spec and may reject SET_PROTOCOL. Look up the
     * connection node in std::map at thisPtr + 0x158 and invoke vtable[2] ready callback
     * just like the non-BootDevice path at 0x1002aea94.
     */
    MS12Log("bluetoothd", @"SET_PROTOCOL returned %d on handle 0x%04x; continuing in default Report Protocol", rc, handle);
    uintptr_t endNode = (uintptr_t)thisPtr + 0x158;
    uintptr_t cur = *(uintptr_t *)endNode;
    uintptr_t found = endNode;
    while (cur != 0) {
        uint16_t nodeHandle = *(uint16_t *)(cur + 0x20);
        if (nodeHandle >= handle) {
            found = cur;
            cur = *(uintptr_t *)cur;
        } else {
            cur = *(uintptr_t *)(cur + 0x8);
        }
    }
    if (found != endNode && *(uint16_t *)(found + 0x20) == handle) {
        void *connEntry = *(void **)(found + 0x28);
        if (connEntry) {
            uintptr_t vtbl = *(uintptr_t *)connEntry;
            void (*readyFn)(void *) = (void (*)(void *))(*(uintptr_t *)(vtbl + 0x10));
            if (readyFn) {
                readyFn(connEntry);
                return 0;
            }
        }
    }
    return 0;
}

static bool hook_LeServer_hasPairingAgent(void *thisPtr, id uuid, bool *outIsProg) {
    bool found = orig_LeServer_hasPairingAgent(thisPtr, uuid, outIsProg);
    if (!found && uuid != nil) {
        if (outIsProg) {
            *outIsProg = false;
        }
        MS12Log("bluetoothd", @"Allowing orphan BLE pairing agent check for peripheral %@", uuid);
        return true;
    }
    return found;
}

static void hook_LeServer_dispatchPairingRequest(void *thisPtr, id uuid, uint32_t pairingType, uint32_t passkey) {
    if (!thisPtr || !uuid || !fn_findPairingSession || pairingType == 5) {
        orig_LeServer_dispatchPairingRequest(thisPtr, uuid, pairingType, passkey);
        return;
    }

    /*
     * Auto-accept Just Works BLE pairing (pairingType == 0, passkey == 0) immediately
     * so BLE mice pair in <50ms without blocking on a 30s modal alert!
     * Keyboards use pairingType == 1/2/3 with a 6-digit passkey and still display the PIN UI.
     */
    if (pairingType == 0 && passkey == 0 && fn_respondToPairing && gBTBase != 0 &&
        gBT.gLePairingManager != 0 && gBT.gLePairingManagerOnce != 0 &&
        gBT.gLePairingManagerInitBlock != 0) {
        dispatch_once_t *onceToken = (dispatch_once_t *)(gBTBase + gBT.gLePairingManagerOnce);
        void **lePairingMgrPtr = (void **)(gBTBase + gBT.gLePairingManager);
        if (*onceToken != -1) {
            dispatch_block_t initBlock = (__bridge dispatch_block_t)(void *)(gBTBase + gBT.gLePairingManagerInitBlock);
            dispatch_once(onceToken, initBlock);
        }
        void *lePairingMgr = *lePairingMgrPtr;
        if (lePairingMgr) {
            MS12Log("bluetoothd", @"Auto-accepting Just-Works (type=0) BLE pairing for %@", uuid);
            fn_respondToPairing(lePairingMgr, uuid, 1, 0);
            return;
        }
    }

    void *node = fn_findPairingSession(thisPtr, uuid, 0);
    void *endNode = (void *)((uintptr_t)thisPtr + 0xa0);
    if (node != endNode) {
        orig_LeServer_dispatchPairingRequest(thisPtr, uuid, pairingType, passkey);
        return;
    }

    MS12Log("bluetoothd", @"Routing orphan BLE pairing request (type=%u, passkey=%u) for %@", pairingType, passkey, uuid);

    if (fn_getUIAlertManager) {
        void *alertMgr = fn_getUIAlertManager();
        if (alertMgr) {
            uintptr_t vtbl = *(uintptr_t *)alertMgr;
            void (*showPairingAlert)(void *, id, uint32_t, uint32_t) =
                (void (*)(void *, id, uint32_t, uint32_t))(*(uintptr_t *)(vtbl + 0x68));
            if (showPairingAlert) {
                showPairingAlert(alertMgr, uuid, pairingType, passkey);
            }
        }
    }

    if (pairingType == 1 && fn_respondToPairing && gBTBase != 0 &&
        gBT.gLePairingManager != 0 && gBT.gLePairingManagerOnce != 0 &&
        gBT.gLePairingManagerInitBlock != 0) {
        dispatch_once_t *onceToken = (dispatch_once_t *)(gBTBase + gBT.gLePairingManagerOnce);
        void **lePairingMgrPtr = (void **)(gBTBase + gBT.gLePairingManager);
        if (*onceToken != -1) {
            dispatch_block_t initBlock = (__bridge dispatch_block_t)(void *)(gBTBase + gBT.gLePairingManagerInitBlock);
            dispatch_once(onceToken, initBlock);
        }
        void *lePairingMgr = *lePairingMgrPtr;
        if (lePairingMgr) {
            MS12Log("bluetoothd", @"Auto-accepting PasskeyDisplay (type=1) BLE pairing for %@", uuid);
            fn_respondToPairing(lePairingMgr, uuid, 1, passkey);
        }
    }
}

static bool MS12IsLEConnectInProgress(void) {
    if (gBTBase != 0 && gBT.gLeConnecting != 0) {
        return (*(const volatile uint8_t *)(gBTBase + gBT.gLeConnecting) == 1U);
    }
    double now = MS12BTNowSeconds();
    os_unfair_lock_lock(&gClassicCoexLock);
    bool inProgress = (gLastLEConnectAttemptSec > 0.0 && (now - gLastLEConnectAttemptSec) < 5.0);
    os_unfair_lock_unlock(&gClassicCoexLock);
    return inProgress;
}

typedef struct {
    MS12HiPrioSlot slots[MS12_MAX_HIPRIO_SLOTS];
    int count;
} MS12HiPrioDropBatch;

static void MS12EnsureFairPriorityForLE(uint32_t numLE) {
    if (numLE == 0 || !orig_BTDriver_writeHiPrioConn || !fn_getBTDriver || !gCoexQueue) {
        return;
    }

    MS12HiPrioDropBatch batch;
    memset(&batch, 0, sizeof(batch));

    os_unfair_lock_lock(&gHiPrioLock);
    for (int i = 0; i < MS12_MAX_HIPRIO_SLOTS; i++) {
        if (gHiPrioSlots[i].wantsHiPrio && gHiPrioSlots[i].activeInChip) {
            gHiPrioSlots[i].activeInChip = false;
            if (batch.count < MS12_MAX_HIPRIO_SLOTS) {
                batch.slots[batch.count++] = gHiPrioSlots[i];
            }
        }
    }
    os_unfair_lock_unlock(&gHiPrioLock);

    if (batch.count > 0) {
        dispatch_async(gCoexQueue, ^{
            void *driver = fn_getBTDriver ? fn_getBTDriver() : NULL;
            if (!driver || !orig_BTDriver_writeHiPrioConn) {
                return;
            }
            for (int i = 0; i < batch.count; i++) {
                MS12HiPrioSlot s = batch.slots[i];
                orig_BTDriver_writeHiPrioConn(driver, s.bdAddr, s.devType, s.requesterID, 0, 0, 0);
                MS12Log("bluetoothd",
                        @"Balancing BCM43342 Classic/BLE priority: lowered req=0x%x bd=0x%llx high=0 for %u LE link(s)",
                        s.requesterID, (unsigned long long)s.bdAddr, numLE);
            }
        });
    }
}

static int hook_BTDriver_writeHiPrioConn(void *driver,
                                         uint64_t bdAddrPacked,
                                         uint32_t devType,
                                         uint32_t requesterID,
                                         uint32_t high,
                                         uint32_t enableEPA,
                                         uint32_t wait) {
    /*
     * BCM4324B5/BCM43342 does NOT support BD_VSC_WRITE_HI_PRIO_LE_CONN or
     * BD_VSC_OLYMPIC_COEX_MULTI_HID_LE_CONFIG. Setting ANY Classic link
     * (requesterID 1=Voice/HFP, 2=A2DP, 4=ACL stream, 8=Magnet) to high=1
     * via HCI 0xFC57 strictly preempts all BLE HID traffic; suppress high=1
     * whenever BLE links are active or connecting/pairing so mouse/keyboard
     * packets keep fair airtime (while enableEPA=1 and setA2dpAclSimultaneous
     * remain active for A2DP).
     */
    bool isClassicHiPrioReq = (requesterID == 1U || requesterID == 2U || requesterID == 4U || requesterID == 8U);
    if (isClassicHiPrioReq) {
        if (high != 0) {
            uint32_t numLE = fn_numLE ? fn_numLE() : 0;
            bool leConnecting = MS12IsLEConnectInProgress();
            os_unfair_lock_lock(&gHiPrioLock);
            int idx = -1;
            int freeIdx = -1;
            for (int i = 0; i < MS12_MAX_HIPRIO_SLOTS; i++) {
                if ((gHiPrioSlots[i].wantsHiPrio || gHiPrioSlots[i].activeInChip) &&
                    gHiPrioSlots[i].bdAddr == bdAddrPacked &&
                    gHiPrioSlots[i].requesterID == requesterID) {
                    idx = i;
                    break;
                }
                if (!gHiPrioSlots[i].wantsHiPrio && !gHiPrioSlots[i].activeInChip && freeIdx < 0) {
                    freeIdx = i;
                }
            }
            if (idx < 0) {
                idx = (freeIdx >= 0) ? freeIdx : 0;
            }
            bool prevSuppressed = (gHiPrioSlots[idx].wantsHiPrio && !gHiPrioSlots[idx].activeInChip &&
                                   gHiPrioSlots[idx].bdAddr == bdAddrPacked &&
                                   gHiPrioSlots[idx].requesterID == requesterID);
            gHiPrioSlots[idx].bdAddr = bdAddrPacked;
            gHiPrioSlots[idx].devType = devType;
            gHiPrioSlots[idx].requesterID = requesterID;
            gHiPrioSlots[idx].wantsHiPrio = true;
            if (numLE > 0 || leConnecting) {
                high = 0;
                gHiPrioSlots[idx].activeInChip = false;
                os_unfair_lock_unlock(&gHiPrioLock);
                if (!prevSuppressed) {
                    MS12Log("bluetoothd",
                            @"Balancing BCM43342 Classic/BLE priority: suppressed req=0x%x bd=0x%llx high=1 (LE=%u connecting=%d)",
                            requesterID, (unsigned long long)bdAddrPacked, numLE, (int)leConnecting);
                }
            } else {
                gHiPrioSlots[idx].activeInChip = true;
                os_unfair_lock_unlock(&gHiPrioLock);
            }
        } else {
            os_unfair_lock_lock(&gHiPrioLock);
            for (int i = 0; i < MS12_MAX_HIPRIO_SLOTS; i++) {
                if (gHiPrioSlots[i].bdAddr == bdAddrPacked &&
                    gHiPrioSlots[i].requesterID == requesterID) {
                    gHiPrioSlots[i].wantsHiPrio = false;
                    gHiPrioSlots[i].activeInChip = false;
                }
            }
            os_unfair_lock_unlock(&gHiPrioLock);
        }
    }
    return orig_BTDriver_writeHiPrioConn(driver, bdAddrPacked, devType, requesterID, high, enableEPA, wait);
}

static bool MS12PrepareClassicLinksForLEConnect(void) {
    MS12EnsureFairPriorityForLE(1U);

    double now = MS12BTNowSeconds();
    if (!fn_iterAcl || !fn_exitSniffMode) {
        os_unfair_lock_lock(&gClassicCoexLock);
        bool recent = (gLastTightSniffSec > 0.0 && (now - gLastTightSniffSec) < 10.0);
        os_unfair_lock_unlock(&gClassicCoexLock);
        return recent;
    }

    bool foundTightSniff = false;
    void *cursor = NULL;
    while (fn_iterAcl(&cursor)) {
        if (*(const int8_t *)((uintptr_t)cursor + 0x2e) != 0) {
            continue;
        }
        uint8_t modeByte = *(const uint8_t *)((uintptr_t)cursor + 0x90);
        uint16_t sniffSlots = *(const uint16_t *)((uintptr_t)cursor + 0x80);
        if ((modeByte & 0x7fU) == 2U && sniffSlots > 0U && sniffSlots <= 160U) {
            foundTightSniff = true;
            os_unfair_lock_lock(&gClassicCoexLock);
            gLastTightSniffSlots = sniffSlots;
            gLastTightSniffSec = now;
            os_unfair_lock_unlock(&gClassicCoexLock);

            if ((modeByte & 0x80U) == 0U) {
                bool canExit = false;
                os_unfair_lock_lock(&gClassicCoexLock);
                if (gLastExitSniffSec == 0.0 || (now - gLastExitSniffSec) >= 1.0) {
                    gLastExitSniffSec = now;
                    canExit = true;
                }
                os_unfair_lock_unlock(&gClassicCoexLock);
                if (canExit) {
                    uint16_t handle = *(const uint16_t *)((uintptr_t)cursor + 0x00);
                    uint32_t rc = fn_exitSniffMode((const uint8_t *)cursor + 0x28);
                    MS12Log("bluetoothd",
                            @"Exiting tight Classic ACL 0x%02x sniff (%u slots = %.2fms) before LE connect (rc=0x%x)",
                            handle, sniffSlots, (double)sniffSlots * 0.625, rc);
                }
            }
        }
    }

    if (foundTightSniff) {
        return true;
    }
    os_unfair_lock_lock(&gClassicCoexLock);
    bool recent = (gLastTightSniffSec > 0.0 && (now - gLastTightSniffSec) < 10.0);
    os_unfair_lock_unlock(&gClassicCoexLock);
    return recent;
}

static void hook_HCI_ModeChange_Handler(uint32_t status, void *acl, uint8_t mode, uint16_t interval) {
    orig_HCI_ModeChange_Handler(status, acl, mode, interval);

    if (status != 0 || acl == NULL || mode != 2U || interval == 0U || interval > 160U) {
        return;
    }

    bool validAcl = false;
    if (fn_iterAcl) {
        void *cursor = NULL;
        while (fn_iterAcl(&cursor)) {
            if (cursor == acl) {
                validAcl = true;
                break;
            }
        }
    }
    if (!validAcl) {
        return;
    }

    double now = MS12BTNowSeconds();
    uint16_t handle = *(const uint16_t *)((uintptr_t)acl + 0x00);
    bool shouldLogSniff = false;

    os_unfair_lock_lock(&gClassicCoexLock);
    gLastTightSniffSlots = interval;
    gLastTightSniffSec = now;
    if (gLastTightSniffLogSec == 0.0 || (now - gLastTightSniffLogSec) >= 5.0) {
        gLastTightSniffLogSec = now;
        shouldLogSniff = true;
    }
    os_unfair_lock_unlock(&gClassicCoexLock);

    if (shouldLogSniff) {
        MS12Log("bluetoothd",
                @"Observed tight Classic ACL 0x%02x sniff (%u slots = %.2fms)",
                handle, interval, (double)interval * 0.625);
    }

    if (MS12IsLEConnectInProgress() && fn_exitSniffMode != NULL) {
        uint8_t modeByte = *(const uint8_t *)((uintptr_t)acl + 0x90);
        if ((modeByte & 0x80U) == 0U) {
            bool canExit = false;
            os_unfair_lock_lock(&gClassicCoexLock);
            if (gLastExitSniffSec == 0.0 || (now - gLastExitSniffSec) >= 1.0) {
                gLastExitSniffSec = now;
                canExit = true;
            }
            os_unfair_lock_unlock(&gClassicCoexLock);
            if (canExit) {
                uint32_t rc = fn_exitSniffMode((const uint8_t *)acl + 0x28);
                MS12Log("bluetoothd",
                        @"Keeping Classic ACL 0x%02x active during LE connect/pairing (exited %u-slot sniff, rc=0x%x)",
                        handle, interval, rc);
            }
        }
    }
}

static void MS12TuneLECreateParams(uint16_t *connIntMs, uint16_t *maxCE) {
    if (!connIntMs || !maxCE) {
        return;
    }

    double now = MS12BTNowSeconds();
    os_unfair_lock_lock(&gClassicCoexLock);
    gLastLEConnectAttemptSec = now;
    os_unfair_lock_unlock(&gClassicCoexLock);

    uint32_t numAcl = fn_numAcl ? fn_numAcl() : 0;
    if (numAcl == 0) {
        return;
    }

    bool tightClassicSniff = MS12PrepareClassicLinksForLEConnect();
    uint16_t origIntMs = *connIntMs;
    uint16_t origMaxCE = *maxCE;

    if (*maxCE > 4U) {
        *maxCE = 4U;
    }
    if (tightClassicSniff && *connIntMs < 30U) {
        *connIntMs = 30U;
    }

    if (*connIntMs != origIntMs || *maxCE != origMaxCE) {
        bool shouldLog = false;
        os_unfair_lock_lock(&gClassicCoexLock);
        if (gLastLECreateLogSec == 0.0 || (now - gLastLECreateLogSec) >= 2.0) {
            gLastLECreateLogSec = now;
            shouldLog = true;
        }
        os_unfair_lock_unlock(&gClassicCoexLock);
        if (shouldLog) {
            MS12Log("bluetoothd",
                    @"Coex LE create params (ACL=%u tightSniff=%d): intMs %u->%u maxCE %u->%u",
                    numAcl, (int)tightClassicSniff, origIntMs, *connIntMs, origMaxCE, *maxCE);
        }
    }
}

static uint32_t hook_OI_LE_Connect(const void *addrStruct,
                                   uint16_t scanInt,
                                   uint16_t scanWin,
                                   uint16_t connIntMs,
                                   uint16_t latency,
                                   uint16_t maxCE) {
    MS12TuneLECreateParams(&connIntMs, &maxCE);
    return orig_OI_LE_Connect(addrStruct, scanInt, scanWin, connIntMs, latency, maxCE);
}

static uint32_t hook_OI_LE_AutoConnect(uint16_t scanInt,
                                       uint16_t scanWin,
                                       uint16_t connIntMs,
                                       uint16_t latency,
                                       uint16_t maxCE) {
    MS12TuneLECreateParams(&connIntMs, &maxCE);
    return orig_OI_LE_AutoConnect(scanInt, scanWin, connIntMs, latency, maxCE);
}

static void MS12ApplyCoexStateOnQueue(bool a2dp, bool sco, uint32_t totalConns, uint32_t bucket) {
    if (gAppliedCoexValid &&
        gAppliedCoexA2dp == a2dp &&
        gAppliedCoexSco == sco &&
        gAppliedCoexBucket == bucket) {
        return;
    }
    gAppliedCoexValid = true;
    gAppliedCoexA2dp = a2dp;
    gAppliedCoexSco = sco;
    gAppliedCoexBucket = bucket;

    uint64_t flags = (a2dp ? MS12_AUDIO_COEX_A2DP : 0ULL) |
                     (sco  ? MS12_AUDIO_COEX_SCO  : 0ULL) |
                     (totalConns >= 3U ? MS12_AUDIO_COEX_MULTI3 : 0ULL);
    if (flags != gLastPostedFlags) {
        gLastPostedFlags = flags;
        if (gAudioCoexToken != -1) {
            notify_set_state(gAudioCoexToken, flags);
        }
        notify_post(MS12_AUDIO_COEX_NOTIFY);
        MS12Log("bluetoothd", @"Coex sync -> a2dp=%d sco=%d conns=%u (flags=0x%llx)",
                (int)a2dp, (int)sco, totalConns, flags);
    }

    uint8_t desiredPairs = sco ? 2U : (a2dp ? 3U : (totalConns >= 3U ? 4U : (totalConns == 2U ? 5U : 7U)));
    if (desiredPairs != gLastMaxTxRxPairs && fn_getBTDriver) {
        void *driver = fn_getBTDriver();
        if (driver) {
            uintptr_t vtbl = *(const uintptr_t *)driver;
            int (*setMaxTxRxPairs)(void *, uint8_t, bool) =
                (int (*)(void *, uint8_t, bool))(*(const uintptr_t *)(vtbl + 0x208));
            if (setMaxTxRxPairs) {
                setMaxTxRxPairs(driver, desiredPairs, false);
                gLastMaxTxRxPairs = desiredPairs;
                MS12Log("bluetoothd", @"Set BCM4324 OLYMPIC_SET_MAX_TXRX_PAIRS=%u (conns=%u a2dp=%d sco=%d)",
                        desiredPairs, totalConns, (int)a2dp, (int)sco);
            }
        }
    }
}

static void MS12ScheduleCoexSync(bool a2dp, bool sco, uint32_t totalConns) {
    if (!gCoexQueue) {
        return;
    }
    uint32_t bucket = (totalConns >= 3U) ? 3U : ((totalConns >= 2U) ? 2U : 1U);
    os_unfair_lock_lock(&gCoexSyncLock);
    bool prevA2dp = gLastSyncValid ? gLastSyncA2dp : false;
    bool unchanged = (gLastSyncValid &&
                      gLastSyncA2dp == a2dp &&
                      gLastSyncSco == sco &&
                      gLastSyncConnsBucket == bucket);
    if (!unchanged) {
        gLastSyncValid = true;
        gLastSyncA2dp = a2dp;
        gLastSyncSco = sco;
        gLastSyncConnsBucket = bucket;
    }
    os_unfair_lock_unlock(&gCoexSyncLock);
    if (unchanged) {
        return;
    }

    bool a2dpTurningOff = (prevA2dp && !a2dp && !sco);
    dispatch_async(gCoexQueue, ^{
        if (a2dpTurningOff) {
            if (gA2dpOffDebounceTimer) {
                dispatch_source_cancel(gA2dpOffDebounceTimer);
                gA2dpOffDebounceTimer = nil;
            }
            dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gCoexQueue);
            gA2dpOffDebounceTimer = timer;
            dispatch_source_set_timer(timer,
                                      dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1800ULL * NSEC_PER_MSEC)),
                                      DISPATCH_TIME_FOREVER,
                                      100ULL * NSEC_PER_MSEC);
            dispatch_source_set_event_handler(timer, ^{
                if (gA2dpOffDebounceTimer == timer) {
                    gA2dpOffDebounceTimer = nil;
                }
                dispatch_source_cancel(timer);
                uint32_t curConns = (fn_numLE ? fn_numLE() : 0) + (fn_numAcl ? fn_numAcl() : 0);
                uint32_t curBucket = (curConns >= 3U) ? 3U : ((curConns >= 2U) ? 2U : 1U);
                bool curSco = (fn_numSCO ? (fn_numSCO() > 0) : false) || gScoActive;
                bool curA2dp = gA2dpActive && (fn_numAcl ? (fn_numAcl() > 0) : false);
                MS12ApplyCoexStateOnQueue(curA2dp, curSco, curConns, curBucket);
            });
            dispatch_resume(timer);
            return;
        }

        if (a2dp && gA2dpOffDebounceTimer) {
            dispatch_source_cancel(gA2dpOffDebounceTimer);
            gA2dpOffDebounceTimer = nil;
        }
        MS12ApplyCoexStateOnQueue(a2dp, sco, totalConns, bucket);
    });
}

static void hook_A2dp_setStreaming(void *thisPtr, uint8_t streaming, void *device) {
    orig_Adp_setStreaming(thisPtr, streaming, device);
    bool enable = (streaming != 0);
    bool prev = gA2dpActive;
    gA2dpActive = enable;
    if (prev != enable) {
        uint32_t totalConns = (fn_numLE ? fn_numLE() : 0) + (fn_numAcl ? fn_numAcl() : 0);
        MS12ScheduleCoexSync(gA2dpActive, gScoActive, totalConns);
    }
}

static int hook_BTDriver_setA2dpAclSimultaneous(void *driver, bool enable, bool wait) {
    int rc = orig_BTDriver_setA2dpAclSimultaneous(driver, enable, wait);
    if (!enable) {
        os_unfair_lock_lock(&gHiPrioLock);
        for (int i = 0; i < MS12_MAX_HIPRIO_SLOTS; i++) {
            if (gHiPrioSlots[i].requesterID == 2U) {
                gHiPrioSlots[i].wantsHiPrio = false;
                gHiPrioSlots[i].activeInChip = false;
            }
        }
        os_unfair_lock_unlock(&gHiPrioLock);
    }
    bool prev = gA2dpActive;
    gA2dpActive = enable;
    if (prev != enable) {
        uint32_t totalConns = (fn_numLE ? fn_numLE() : 0) + (fn_numAcl ? fn_numAcl() : 0);
        MS12ScheduleCoexSync(gA2dpActive, gScoActive, totalConns);
    }
    return rc;
}

static void hook_ClassicSynchronousConfigChanged(void) {
    orig_ClassicSynchronousConfigChanged();

    uint32_t scoCount = fn_numSCO ? fn_numSCO() : 0;
    bool scoNow = (scoCount > 0);
    bool prevSco = gScoActive;
    gScoActive = scoNow;

    if (scoNow && fn_iterLE && orig_LE_MasterUpdateConnectionParams) {
        void *cursor = NULL;
        while (fn_iterLE(&cursor)) {
            uint8_t roleByte = *(const uint8_t *)((uintptr_t)cursor + 0x3e);
            if (roleByte != 0) {
                continue;
            }
            uint16_t curConnInt = *(const uint16_t *)((uintptr_t)cursor + 0x48);
            uint16_t curLat     = *(const uint16_t *)((uintptr_t)cursor + 0x4a);
            uint16_t curTo      = *(const uint16_t *)((uintptr_t)cursor + 0x4c);
            uint16_t curMaxCE   = *(const uint16_t *)((uintptr_t)cursor + 0x4e);
            uint16_t curMinCE   = *(const uint16_t *)((uintptr_t)cursor + 0x50);
            uint16_t curMinInt  = *(const uint16_t *)((uintptr_t)cursor + 0x52);
            uint16_t curMaxInt  = *(const uint16_t *)((uintptr_t)cursor + 0x54);

            if (curMinInt < 12 || curMaxInt < 12 || curConnInt < 12 || curMaxCE > 2 || curMinCE > 2 || curTo < 500) {
                uint16_t newMin = (curMinInt < 12) ? 12 : curMinInt;
                uint16_t newMax = (curMaxInt < 12) ? 12 : curMaxInt;
                if (newMax < newMin) newMax = newMin;
                uint16_t newTo = (curTo < 500) ? 500 : curTo;
                uint32_t minSafeTo = ((uint32_t)(1U + curLat) * (uint32_t)newMax * 25U + 99U) / 100U + 1U;
                if (newTo < minSafeTo) newTo = (uint16_t)minSafeTo;
                if ((uint32_t)newTo * 10U < (uint32_t)newMax) {
                    newTo = (uint16_t)((newMax + 9U) / 10U);
                }

                MS12Log("bluetoothd",
                        @"SCO active (%u): relaxing LE link %p int %u..%u (cur=%u)->%u..%u lat=%u to=%u->%u CE=%u..%u->2..2",
                        scoCount, cursor, curMinInt, curMaxInt, curConnInt, newMin, newMax, curLat, curTo, newTo, curMinCE, curMaxCE);
                orig_LE_MasterUpdateConnectionParams(cursor, newMin, newMax, curLat, newTo, 2, 2);
            }
        }
    }

    if (prevSco != scoNow) {
        uint32_t totalConns = (fn_numLE ? fn_numLE() : 0) + (fn_numAcl ? fn_numAcl() : 0);
        MS12ScheduleCoexSync(gA2dpActive, scoNow, totalConns);
    }
}

static uint32_t hook_LE_MasterUpdateConnectionParams(void *leHandle,
                                                     uint16_t minInt,
                                                     uint16_t maxInt,
                                                     uint16_t latency,
                                                     uint16_t timeout,
                                                     uint16_t minCE,
                                                     uint16_t maxCE) {
    if (leHandle != NULL &&
        fn_isValidLEHandle &&
        fn_isValidLEHandle(leHandle) &&
        *(const uint8_t *)((uintptr_t)leHandle + 0x3e) == 0) {
        uint32_t numLE = fn_numLE ? fn_numLE() : 0;
        uint32_t numAcl = fn_numAcl ? fn_numAcl() : 0;
        uint32_t numSCO = fn_numSCO ? fn_numSCO() : 0;
        uint32_t totalConns = numLE + numAcl;

        if (numAcl == 0) {
            if (gA2dpActive) {
                gA2dpActive = false;
            }
            os_unfair_lock_lock(&gHiPrioLock);
            memset(gHiPrioSlots, 0, sizeof(gHiPrioSlots));
            os_unfair_lock_unlock(&gHiPrioLock);
        }
        if (numLE > 0) {
            MS12EnsureFairPriorityForLE(numLE);
        }

        bool scoNow = (numSCO > 0) || gScoActive;
        bool a2dpNow = gA2dpActive && (numAcl > 0);
        MS12ScheduleCoexSync(a2dpNow, scoNow, totalConns);

        uint16_t origMinInt  = minInt;
        uint16_t origMaxInt  = maxInt;
        uint16_t origLatency = latency;
        uint16_t origTimeout = timeout;
        uint16_t origMinCE   = minCE;
        uint16_t origMaxCE   = maxCE;

        uint16_t curConnInt = *(const uint16_t *)((uintptr_t)leHandle + 0x48);
        uint16_t curLat     = *(const uint16_t *)((uintptr_t)leHandle + 0x4a);
        uint16_t curTo      = *(const uint16_t *)((uintptr_t)leHandle + 0x4c);
        uint16_t curMaxCE   = *(const uint16_t *)((uintptr_t)leHandle + 0x4e);
        uint16_t curMinCE   = *(const uint16_t *)((uintptr_t)leHandle + 0x50);
        uint16_t curMinInt  = *(const uint16_t *)((uintptr_t)leHandle + 0x52);
        uint16_t curMaxInt  = *(const uint16_t *)((uintptr_t)leHandle + 0x54);

        double lastForcedSec = 0.0;
        uint8_t handleRole = MS12UpdateLEHandleRole(leHandle, origMinInt, origMaxInt, origLatency,
                                                    origTimeout, origMinCE, origMaxCE, &lastForcedSec);
        bool isPointerLink = (handleRole == MS12_ROLE_POINTER);
        bool isProfileCall = (origTimeout == 502U || origTimeout == 504U);

        /* Strip BTLEServer role-marker timeout (502=pointer, 504=keyboard -> 500 = 5.0s) */
        if (timeout == 502U || timeout == 504U) {
            timeout = 500U;
        }

        uint16_t ceCap = 2;
        if (handleRole == MS12_ROLE_POINTER) {
            if (scoNow) {
                minInt = 12;
                maxInt = 12;
                if (latency > 1) latency = 1;
                minCE = 2;
                maxCE = 3;
                ceCap = 3;
            } else if (a2dpNow || totalConns >= 2U) {
                minInt = 6;
                maxInt = 6;
                latency = 0;
                minCE = 2;
                maxCE = 3;
                ceCap = 3;
            } else {
                minInt = 6;
                maxInt = 6;
                latency = 0;
                minCE = 2;
                maxCE = 6;
                ceCap = 6;
            }
        } else if (handleRole == MS12_ROLE_KEYBOARD) {
            if (scoNow) {
                minInt = 12;
                maxInt = 18;
                if (latency > 2) latency = 2;
                minCE = 1;
                maxCE = 2;
                ceCap = 2;
            } else {
                minInt = 12;
                maxInt = 12;
                latency = 0;
                minCE = 1;
                maxCE = 3;
                ceCap = 3;
            }
        } else {
            uint16_t maxLat = scoNow ? 8 : 6;
            if (latency > maxLat) {
                latency = maxLat;
            }
            if (scoNow || a2dpNow) {
                if (minInt < 24) minInt = 24;
                if (maxInt < 36) maxInt = 36;
            } else if (MS12HasActivePointer() && (totalConns >= 3U || numLE >= 2U)) {
                if (minInt < 24) minInt = 24;
                if (maxInt < 36) maxInt = 36;
            } else if (numLE >= 2U) {
                if (latency > 0 && minInt < 12 && maxInt >= 12) {
                    minInt = 12;
                }
            }
            ceCap = (scoNow || a2dpNow || totalConns >= 2U) ? 2 : 3;
            if (maxCE > ceCap) maxCE = ceCap;
            minCE = (ceCap >= 2) ? 1 : maxCE;
            if (minCE > maxCE) minCE = maxCE;
        }

        uint16_t timeoutFloor = 500;
        if (timeout < timeoutFloor) {
            timeout = timeoutFloor;
        }
        if (timeout > 600) {
            timeout = 600;
        }

        if (maxInt < minInt) maxInt = minInt;
        uint32_t minSafeTo = ((uint32_t)(1U + latency) * (uint32_t)maxInt * 25U + 99U) / 100U + 1U;
        if (timeout < minSafeTo) {
            timeout = (uint16_t)minSafeTo;
        }
        if ((uint32_t)timeout * 10U < (uint32_t)maxInt) {
            timeout = (uint16_t)((maxInt + 9U) / 10U);
        }

        /* Proactively relax non-HID 3rd+ LE links when pointer is active under 3+ connections */
        if ((isPointerLink || MS12HasActivePointer()) && totalConns >= 3U && fn_iterLE && orig_LE_MasterUpdateConnectionParams) {
            double nowSec = MS12BTNowSeconds();
            void *cursor = NULL;
            while (fn_iterLE(&cursor)) {
                if (cursor == leHandle || !fn_isValidLEHandle(cursor)) continue;
                if (*(const uint8_t *)((uintptr_t)cursor + 0x3e) != 0) continue;
                if (MS12GetLEHandleRole(cursor) != MS12_ROLE_UNKNOWN) continue;

                uint16_t uConnInt = *(const uint16_t *)((uintptr_t)cursor + 0x48);
                uint16_t uLat     = *(const uint16_t *)((uintptr_t)cursor + 0x4a);
                uint16_t uTo      = *(const uint16_t *)((uintptr_t)cursor + 0x4c);
                uint16_t uMaxCE   = *(const uint16_t *)((uintptr_t)cursor + 0x4e);
                uint16_t uMinCE   = *(const uint16_t *)((uintptr_t)cursor + 0x50);
                uint16_t uMinInt  = *(const uint16_t *)((uintptr_t)cursor + 0x52);
                uint16_t uMaxInt  = *(const uint16_t *)((uintptr_t)cursor + 0x54);

                if (uConnInt < 24 || uMinInt < 24 || uMaxCE > 2 || uMinCE > 1) {
                    double lastAdj = MS12GetLastCoexAdjust(cursor);
                    if (lastAdj == 0.0 || (nowSec - lastAdj) >= 5.0) {
                        uint16_t newMin = 24;
                        uint16_t newMax = (uMaxInt < 36) ? 36 : uMaxInt;
                        uint16_t maxULat = scoNow ? 8 : 6;
                        uint16_t newLat = (uLat > maxULat) ? maxULat : uLat;
                        uint16_t newTo = (uTo < 500) ? 500 : ((uTo > 600) ? 600 : uTo);
                        uint32_t uSafeTo = ((uint32_t)(1U + newLat) * (uint32_t)newMax * 25U + 99U) / 100U + 1U;
                        if (newTo < uSafeTo) newTo = (uint16_t)uSafeTo;
                        if ((uint32_t)newTo * 10U < (uint32_t)newMax) {
                            newTo = (uint16_t)((newMax + 9U) / 10U);
                        }
                        MS12RecordCoexAdjust(cursor, nowSec);
                        MS12Log("bluetoothd",
                                @"Multi3 coex relaxing non-HID LE link %p: int %u..%u (cur=%u)->%u..%u lat=%u->%u CE->1..2",
                                cursor, uMinInt, uMaxInt, uConnInt, newMin, newMax, uLat, newLat);
                        orig_LE_MasterUpdateConnectionParams(cursor, newMin, newMax, newLat, newTo, 1, 2);
                    }
                }
            }
        }

        bool curToValid = (curTo >= timeoutFloor && curTo <= 600U && curTo >= minSafeTo);
        bool curAlreadyExact = (curMinInt == minInt && curMaxInt == maxInt && curLat == latency &&
                                curToValid && curMinCE == minCE && curMaxCE == maxCE &&
                                curConnInt >= minInt && curConnInt <= maxInt);
        bool curPointerHealthy = (isPointerLink &&
                                  curConnInt >= minInt && curConnInt <= maxInt &&
                                  curLat == latency &&
                                  curMinCE >= minCE && curMinCE <= maxCE &&
                                  curMaxCE == ceCap &&
                                  curToValid);
        if (curAlreadyExact || curPointerHealthy) {
            if (!isProfileCall) {
                double nowSec = MS12BTNowSeconds();
                double cooldown = isPointerLink ? 3.0 : 15.0;
                if (lastForcedSec == 0.0 || (nowSec - lastForcedSec) >= cooldown) {
                    timeout = (curTo == 600U) ? 590U : 600U;
                    if ((uint32_t)timeout < minSafeTo) {
                        timeout = (uint16_t)minSafeTo;
                    }
                    if ((uint32_t)timeout * 10U < (uint32_t)maxInt) {
                        timeout = (uint16_t)((maxInt + 9U) / 10U);
                    }
                    MS12RecordHandleForcedUpdate(leHandle, nowSec);
                    MS12Log("bluetoothd",
                            @"Sending spec LL update for peripheral L2CAP req (role=%u) on %p: int %u..%u->%u..%u lat=%u->%u to=%u->%u CE=%u..%u",
                            (unsigned)handleRole, leHandle, origMinInt, origMaxInt, minInt, maxInt,
                            origLatency, latency, curTo, timeout, minCE, maxCE);
                    return orig_LE_MasterUpdateConnectionParams(leHandle, minInt, maxInt, latency, timeout, minCE, maxCE);
                }
                if (MS12ShouldLogHandleReject(leHandle, nowSec)) {
                    MS12Log("bluetoothd",
                            @"Rejecting repeated peripheral L2CAP req during cooldown (role=%u) on %p (cur int=%u lat=%u to=%u)",
                            (unsigned)handleRole, leHandle, curConnInt, curLat, curTo);
                }
                return 0x65U;
            }
            return 0;
        }

        if (minInt != origMinInt || maxInt != origMaxInt || latency != origLatency ||
            timeout != origTimeout || minCE != origMinCE || maxCE != origMaxCE) {
            MS12Log("bluetoothd",
                    @"Coex clamp LE params (LE=%u ACL=%u SCO=%u a2dp=%d role=%u cur=%u): int %u..%u->%u..%u lat=%u->%u to=%u->%u CE=%u..%u->%u..%u",
                    numLE, numAcl, numSCO, (int)a2dpNow, (unsigned)handleRole, curConnInt,
                    origMinInt, origMaxInt, minInt, maxInt,
                    origLatency, latency,
                    origTimeout, timeout,
                    origMinCE, origMaxCE, minCE, maxCE);
        }
    }

    return orig_LE_MasterUpdateConnectionParams(leHandle, minInt, maxInt, latency, timeout, minCE, maxCE);
}

static void hook_LeConnMgr_getAutoConnectScanParams(void *thisPtr, uint16_t *outInterval, uint16_t *outWindow) {
    orig_LeConnMgr_getAutoConnectScanParams(thisPtr, outInterval, outWindow);
    uint32_t numLE = fn_numLE ? fn_numLE() : 0;
    uint32_t numAcl = fn_numAcl ? fn_numAcl() : 0;
    uint32_t numSCO = fn_numSCO ? fn_numSCO() : 0;
    uint32_t totalConns = numLE + numAcl;
    bool audioActive = (gA2dpActive || gScoActive || numSCO > 0);
    if (!outInterval || !outWindow || (!MS12HasActivePointer() && !audioActive && !(numLE > 0 && totalConns >= 3U))) {
        return;
    }

    uint16_t origInt = *outInterval;
    uint16_t origWin = *outWindow;

    if (audioActive || MS12HasActivePointer() || totalConns >= 2U) {
        if (*outWindow > 0x06U) *outWindow = 0x06U;
        if (*outInterval < 0xa00U) *outInterval = 0xa00U;
    }

    if (*outWindow != origWin || *outInterval != origInt) {
        static uint16_t gLastLoggedWin = 0;
        static uint16_t gLastLoggedInt = 0;
        if (*outWindow != gLastLoggedWin || *outInterval != gLastLoggedInt) {
            gLastLoggedWin = *outWindow;
            gLastLoggedInt = *outInterval;
            MS12Log("bluetoothd",
                    @"Capped background auto-connect scan (conns=%u a2dp=%d sco=%d): win 0x%x->0x%x int 0x%x->0x%x",
                    totalConns, (int)gA2dpActive, (int)(gScoActive || numSCO > 0),
                    origWin, *outWindow, origInt, *outInterval);
        }
    }
}

static uint8_t hook_LeObserver_getScanParameters(void *thisPtr, MS12LeScanParams *outParams) {
    uint8_t ret = orig_LeObserver_getScanParameters(thisPtr, outParams);
    if (!ret || !outParams) {
        return ret;
    }

    uint32_t numLE = fn_numLE ? fn_numLE() : 0;
    uint32_t numAcl = fn_numAcl ? fn_numAcl() : 0;
    uint32_t numSCO = fn_numSCO ? fn_numSCO() : 0;
    uint32_t totalConns = numLE + numAcl;
    bool scoNow = (numSCO > 0) || gScoActive;
    bool a2dpNow = gA2dpActive && (numAcl > 0);
    bool audioActive = a2dpNow || scoNow;
    bool hasPtr = MS12HasActivePointer();
    bool heavyCoex = (totalConns >= 3U) || audioActive;

    if (numLE == 0 && !audioActive) {
        return ret;
    }
    if (!hasPtr && !heavyCoex) {
        return ret;
    }

    uint16_t origWin = outParams->window;
    uint16_t origInt = outParams->interval;
    uint8_t  origDup = outParams->duplicateFilter;

    if (outParams->scanType != 0) {
        /* Passive background scan (e.g., wirelessproxd 30ms/300ms) */
        if (audioActive) {
            if (outParams->window > 0x06U) outParams->window = 0x06U;      /* 3.75ms */
            if (outParams->interval < 0xC00U) outParams->interval = 0xC00U; /* 1920ms (0.20% duty) */
        } else if (heavyCoex) {
            if (outParams->window > 0x08U) outParams->window = 0x08U;      /* 5.0ms */
            if (outParams->interval < 0x800U) outParams->interval = 0x800U; /* 1280ms (0.39% duty) */
        } else {
            if (outParams->window > 0x10U) outParams->window = 0x10U;      /* 10.0ms */
            if (outParams->interval < 0x480U) outParams->interval = 0x480U; /* 720ms (1.39% duty) */
        }
        outParams->duplicateFilter = 1;
    } else if (audioActive) {
        /* Active discovery scan during A2DP/SCO: tight window + longer interval without forcing dup=1 */
        if (outParams->window > 0x0cU) outParams->window = 0x0cU;          /* 7.5ms */
        if (outParams->interval < 0xc0U) outParams->interval = 0xc0U;      /* 120.0ms (6.25% duty) */
    } else if (heavyCoex) {
        /* Active user discovery scan (Settings -> Bluetooth): keep pairing fast while preventing 75% radio starvation */
        if (outParams->window > 0x14U) outParams->window = 0x14U;          /* 12.5ms */
        if (outParams->interval < 0x60U) outParams->interval = 0x60U;      /* 60.0ms (~20.8% duty) */
    }

    if (outParams->window > outParams->interval) {
        outParams->window = outParams->interval;
    }

    if (outParams->window != origWin || outParams->interval != origInt || outParams->duplicateFilter != origDup) {
        static uint16_t gLastObsWin = 0, gLastObsInt = 0;
        static uint8_t  gLastObsType = 0xFF;
        static double   gLastObsLogSec = 0.0;
        double nowSec = MS12BTNowSeconds();
        if (outParams->scanType != gLastObsType ||
            ((outParams->window != gLastObsWin || outParams->interval != gLastObsInt) &&
             (gLastObsLogSec == 0.0 || (nowSec - gLastObsLogSec) >= 5.0))) {
            gLastObsWin = outParams->window;
            gLastObsInt = outParams->interval;
            gLastObsType = outParams->scanType;
            gLastObsLogSec = nowSec;
            MS12Log("bluetoothd",
                    @"Throttled LeObserver %s scan (conns=%u a2dp=%d sco=%d): win 0x%x->0x%x int 0x%x->0x%x dup=%u->%u",
                    outParams->scanType ? "passive" : "active",
                    totalConns, (int)a2dpNow, (int)scoNow,
                    origWin, outParams->window, origInt, outParams->interval,
                    origDup, outParams->duplicateFilter);
        }
    }
    return ret;
}

static void hook_init_coreBluetooth_queue(void) {
    orig_init_coreBluetooth_queue();
    if (gBTBase != 0 && gBT.gCBQueueObj != 0 && gHighPrioRootQueue58R != NULL) {
        void *cbObj = *(void *const *)(gBTBase + gBT.gCBQueueObj);
        if (cbObj != NULL) {
            void *rawQ = *(void *const *)((uintptr_t)cbObj + 8);
            if (rawQ != NULL) {
                dispatch_set_target_queue((__bridge dispatch_queue_t)rawQ, gHighPrioRootQueue58R);
                MS12Log("bluetoothd", @"Elevated com.apple.bluetooth.coreBluetooth queue to fixed-priority 58R");
            }
        }
    }
}

static void *hook_AttSession_ctor(void *thisPtr, uint64_t sessionId, void *xpcConn, void *clientQueueRaw) {
    if (clientQueueRaw != NULL && gHighPrioRootQueue58R != NULL) {
        dispatch_queue_t cq = (__bridge dispatch_queue_t)clientQueueRaw;
        const char *lbl = dispatch_queue_get_label(cq);
        if (lbl && strstr(lbl, "BTLEServer") != NULL) {
            dispatch_set_target_queue(cq, gHighPrioRootQueue58R);
            MS12Log("bluetoothd", @"Elevated le.att.xpc session queue (%s) to fixed-priority 58R", lbl);
        }
    }
    return orig_AttSession_ctor(thisPtr, sessionId, xpcConn, clientQueueRaw);
}

static uintptr_t MS12FindBluetoothdBase(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "bluetoothd") != NULL) {
            const struct mach_header *hdr = _dyld_get_image_header(i);
            if (hdr && hdr->filetype == MH_EXECUTE) {
                return (uintptr_t)hdr;
            }
        }
    }
    return 0;
}

static bool MS12VerifyInsn(uintptr_t addr, uint32_t expected, const char *label) {
    uint32_t actual = *(const uint32_t *)addr;
    if (actual != expected) {
        MS12Log("bluetoothd", @"Skipping %s at 0x%lx: insn 0x%08x != expected 0x%08x",
                label, (unsigned long)addr, actual, expected);
        return false;
    }
    return true;
}

static bool MS12VerifyHookTarget(uintptr_t rva, uint32_t expected16H81, const char *label) {
    if (rva == 0) {
        MS12Log("bluetoothd", @"Skipping %s: unresolved", label);
        return false;
    }
    uintptr_t addr = gBTBase + rva;
    if (gBT.usedStaticTable) {
        return MS12VerifyInsn(addr, expected16H81, label);
    }
    if (!MS12VerifyARM64Prologue(addr, label)) {
        uint32_t actual = *(const uint32_t *)addr;
        MS12Log("bluetoothd", @"Skipping %s at 0x%lx: unexpected dynamic prologue 0x%08x",
                label, (unsigned long)addr, actual);
        return false;
    }
    return true;
}

%ctor {
    @autoreleasepool {
        MS12Log("ctor", @"Loaded into bluetoothd");

        gBTBase = MS12FindBluetoothdBase();
        if (gBTBase == 0) {
            MS12Log("bluetoothd", @"ERROR: Could not locate bluetoothd image base");
            return;
        }

        if (!MS12ResolveBluetoothd(gBTBase, &gBT)) {
            MS12Log("bluetoothd", @"ERROR: Failed to resolve bluetoothd symbols");
            return;
        }

        MS12Log("bluetoothd",
                @"Resolver mode=%s uuid=%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
                gBT.usedStaticTable ? "static-16H81" : "dynamic",
                gBT.uuid[0], gBT.uuid[1], gBT.uuid[2], gBT.uuid[3],
                gBT.uuid[4], gBT.uuid[5], gBT.uuid[6], gBT.uuid[7],
                gBT.uuid[8], gBT.uuid[9], gBT.uuid[10], gBT.uuid[11],
                gBT.uuid[12], gBT.uuid[13], gBT.uuid[14], gBT.uuid[15]);

        if (gBT.getClassOfDevice)   fn_getClassOfDevice   = (FnGetClassOfDevice)(gBTBase + gBT.getClassOfDevice);
        if (gBT.getDeviceType)      fn_getDeviceType      = (FnGetDeviceType)(gBTBase + gBT.getDeviceType);
        if (gBT.findPairingSession) fn_findPairingSession = (FnFindPairingSession)(gBTBase + gBT.findPairingSession);
        if (gBT.getUIAlertManager)  fn_getUIAlertManager  = (FnGetUIAlertManager)(gBTBase + gBT.getUIAlertManager);
        if (gBT.respondToPairing)   fn_respondToPairing   = (FnRespondToPairing)(gBTBase + gBT.respondToPairing);
        if (gBT.isValidLEHandle)    fn_isValidLEHandle    = (FnIsValidLEHandle)(gBTBase + gBT.isValidLEHandle);
        if (gBT.numAcl)             fn_numAcl             = (FnNumConnections)(gBTBase + gBT.numAcl);
        if (gBT.numLE)              fn_numLE              = (FnNumConnections)(gBTBase + gBT.numLE);
        if (gBT.iterLE)             fn_iterLE             = (FnIterLEConnections)(gBTBase + gBT.iterLE);
        if (MS12VerifyHookTarget(gBT.iterAcl, 0xa9be4ff4U, "OI_DevMgr_IterAclConnections")) {
            fn_iterAcl = (FnIterAclConnections)(gBTBase + gBT.iterAcl);
        }
        if (gBT.numSCO)             fn_numSCO             = (FnNumConnections)(gBTBase + gBT.numSCO);
        if (MS12VerifyHookTarget(gBT.exitSniffMode, 0xd100c3ffU, "OI_DevMgr_ExitSniffMode")) {
            fn_exitSniffMode = (FnExitSniffMode)(gBTBase + gBT.exitSniffMode);
        }
        if (gBT.getBTDriver)        fn_getBTDriver        = (FnGetBTDriver)(gBTBase + gBT.getBTDriver);

        gHighPrioRootQueue58R = MS12CreateFixedPriorityRootQueue("com.mcpengu.ms12.bt58r", 58);
        gCoexQueue = dispatch_queue_create("com.mcpengu.ms12.btcoex", DISPATCH_QUEUE_SERIAL);
        notify_register_check(MS12_AUDIO_COEX_NOTIFY, &gAudioCoexToken);
        if (gAudioCoexToken != -1) {
            notify_set_state(gAudioCoexToken, 0);
        }

        int hooked = 0;

        if (MS12VerifyHookTarget(gBT.isDeviceSupported, 0xd10583ffU, "HidService::isDeviceSupported")) {
            MSHookFunction((void *)(gBTBase + gBT.isDeviceSupported),
                           (void *)&hook_HidService_isDeviceSupported,
                           (void **)&orig_HidService_isDeviceSupported);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.onConnectedSetProtocol, 0xd10203ffU, "HidService::onConnectedSetProtocol")) {
            MSHookFunction((void *)(gBTBase + gBT.onConnectedSetProtocol),
                           (void *)&hook_HidService_onConnectedSetProtocol,
                           (void **)&orig_HidService_onConnectedSetProtocol);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.hasPairingAgent, 0xa9bd57f6U, "LeServer::hasPairingAgentForDevice")) {
            MSHookFunction((void *)(gBTBase + gBT.hasPairingAgent),
                           (void *)&hook_LeServer_hasPairingAgent,
                           (void **)&orig_LeServer_hasPairingAgent);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.dispatchPairingRequest, 0xd10503ffU, "LeServer::dispatchPairingRequest")) {
            MSHookFunction((void *)(gBTBase + gBT.dispatchPairingRequest),
                           (void *)&hook_LeServer_dispatchPairingRequest,
                           (void **)&orig_LeServer_dispatchPairingRequest);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.canDeliverWhilePaused, 0xa9be4ff4U, "LeScanRequest::canDeliverWhilePaused")) {
            MSHookFunction((void *)(gBTBase + gBT.canDeliverWhilePaused),
                           (void *)&hook_LeScanRequest_canDeliverWhilePaused,
                           (void **)&orig_LeScanRequest_canDeliverWhilePaused);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.setA2dpAclSimultaneous, 0xd10183ffU, "BTDriver::setA2dpAclSimultaneous")) {
            MSHookFunction((void *)(gBTBase + gBT.setA2dpAclSimultaneous),
                           (void *)&hook_BTDriver_setA2dpAclSimultaneous,
                           (void **)&orig_BTDriver_setA2dpAclSimultaneous);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.writeHiPrioConn, 0xd10383ffU, "BTDriver::writeHiPrioConn")) {
            MSHookFunction((void *)(gBTBase + gBT.writeHiPrioConn),
                           (void *)&hook_BTDriver_writeHiPrioConn,
                           (void **)&orig_BTDriver_writeHiPrioConn);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.hciModeChange, 0xd10203ffU, "HCI_ModeChange_Handler")) {
            MSHookFunction((void *)(gBTBase + gBT.hciModeChange),
                           (void *)&hook_HCI_ModeChange_Handler,
                           (void **)&orig_HCI_ModeChange_Handler);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.oiLeConnect, 0xd10443ffU, "OI_LE_Connect")) {
            MSHookFunction((void *)(gBTBase + gBT.oiLeConnect),
                           (void *)&hook_OI_LE_Connect,
                           (void **)&orig_OI_LE_Connect);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.oiLeAutoConnect, 0xd103c3ffU, "OI_LE_AutoConnect")) {
            MSHookFunction((void *)(gBTBase + gBT.oiLeAutoConnect),
                           (void *)&hook_OI_LE_AutoConnect,
                           (void **)&orig_OI_LE_AutoConnect);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.classicSyncCfg, 0xd101c3ffU, "ClassicSynchronousConfigChanged")) {
            MSHookFunction((void *)(gBTBase + gBT.classicSyncCfg),
                           (void *)&hook_ClassicSynchronousConfigChanged,
                           (void **)&orig_ClassicSynchronousConfigChanged);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.leMasterUpdateParams, 0xd10303ffU, "LE_MasterUpdateConnectionParams")) {
            MSHookFunction((void *)(gBTBase + gBT.leMasterUpdateParams),
                           (void *)&hook_LE_MasterUpdateConnectionParams,
                           (void **)&orig_LE_MasterUpdateConnectionParams);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.initCBQueue, 0xa9be4ff4U, "init_coreBluetooth_queue")) {
            MSHookFunction((void *)(gBTBase + gBT.initCBQueue),
                           (void *)&hook_init_coreBluetooth_queue,
                           (void **)&orig_init_coreBluetooth_queue);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.attSessionCtor, 0xd100c3ffU, "AttSession::AttSession")) {
            MSHookFunction((void *)(gBTBase + gBT.attSessionCtor),
                           (void *)&hook_AttSession_ctor,
                           (void **)&orig_AttSession_ctor);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.getAutoConnScan, 0xd10103ffU, "LeConnectionManager::getAutoConnectScanParams")) {
            MSHookFunction((void *)(gBTBase + gBT.getAutoConnScan),
                           (void *)&hook_LeConnMgr_getAutoConnectScanParams,
                           (void **)&orig_LeConnMgr_getAutoConnectScanParams);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.getObsScan, 0xa9ba6ffcU, "LeObserver::getScanParameters")) {
            MSHookFunction((void *)(gBTBase + gBT.getObsScan),
                           (void *)&hook_LeObserver_getScanParameters,
                           (void **)&orig_LeObserver_getScanParameters);
            hooked++;
        }

        if (MS12VerifyHookTarget(gBT.a2dpSetStreaming, 0xd102c3ffU, "Adp::setStreaming")) {
            MSHookFunction((void *)(gBTBase + gBT.a2dpSetStreaming),
                           (void *)&hook_A2dp_setStreaming,
                           (void **)&orig_Adp_setStreaming);
            hooked++;
        }

        MS12Log("bluetoothd", @"Installed %d/17 hooks (%s) at base 0x%lx",
                hooked, gBT.usedStaticTable ? "static-16H81" : "dynamic", (unsigned long)gBTBase);
    }
}
