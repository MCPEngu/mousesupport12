#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <objc/runtime.h>
#include <substrate.h>
#import "MS12Internal.h"

@class UITableView;

@interface CBPeripheral (MS12PrefsPrivate)
- (BOOL)isConnectedToSystem;
@end

@interface CBPairingAgent : NSObject
- (NSArray *)retrievePairedPeers;
- (BOOL)isPeerPaired:(id)peer;
- (void)unpairPeer:(id)peer;
@end

@interface CBCentralManager (MS12Private)
- (CBPairingAgent *)sharedPairingAgent;
- (NSArray<CBPeripheral *> *)retrievePeripheralsWithIdentifiers:(NSArray<NSUUID *> *)identifiers;
- (NSArray<CBPeripheral *> *)retrieveConnectedPeripheralsWithServices:(NSArray *)services allowAll:(BOOL)allowAll;
- (BOOL)isScanning;
- (void)cancelPeripheralConnection:(CBPeripheral *)peripheral;
@end

@interface PSSpecifier : NSObject
- (id)userInfo;
- (NSString *)identifier;
@end

@interface BluetoothDevice : NSObject
- (NSString *)name;
- (unsigned int)majorClass;
- (BOOL)isServiceSupported:(unsigned int)service;
@end

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (NSArray *)pairedDevices;
- (NSArray *)connectedDevices;
@end

@interface BTSDevice : NSObject
- (NSString *)identifier;
- (NSString *)name;
- (BOOL)connected;
- (BOOL)paired;
- (BOOL)connect;
- (void)disconnect;
- (void)unpair;
- (id)classicDevice;
@end

@interface BTSDeviceLE : BTSDevice
- (NSString *)name;
@end

@interface BTSDevicesController : NSObject
- (id)_knownDevicesSpecifiers;
- (id)_getDeviceForPeripheral:(CBPeripheral *)peripheral;
- (void)_addDevice:(id)device;
- (void)_removeDevice:(id)device;
- (void)_updateDevicePosition:(id)device;
- (void)setBluetoothIsBusy:(BOOL)busy;
- (void)allowBluetoothScans:(BOOL)scans;
- (void)_peripheralDidCompletePairing:(id)device;
- (void)peripheralConnectionTimeout:(NSTimer *)timer;
- (PSSpecifier *)specifierAtIndex:(NSInteger)index;
- (NSInteger)indexForIndexPath:(NSIndexPath *)indexPath;
- (NSInteger)indexOfSpecifierID:(NSString *)identifier;
- (PSSpecifier *)specifierForID:(NSString *)identifier;
- (void)reloadSpecifierID:(NSString *)identifier;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
- (void)_setupCentralScanning;
- (void)deviceDiscoveredHandler:(NSNotification *)note;
@end

@interface MS12HistoryRepairState : NSObject
@property (nonatomic, strong) NSUUID *oldUUID;
@property (nonatomic, strong) CBPeripheral *oldPeripheral;
@property (nonatomic, strong) BTSDeviceLE *oldDevice;
@property (nonatomic, copy)   NSString *normName;
@property (nonatomic, assign) BOOL triedBondReset;
@property (nonatomic, assign) BOOL switchedToLive;
@property (nonatomic, assign) BOOL tempScanActive;
@property (nonatomic, assign) double startedAtSec;
@end

@implementation MS12HistoryRepairState
@end

static __thread BOOL gInBTSScanSetup = NO;
static BOOL gBTSHooksInitialized = NO;
static id gBundleLoadObserver = nil;
static const char kMS12AdvNameKey = 0;
static NSMutableDictionary<NSUUID *, NSString *> *gForwardedPeripherals = nil;
static NSMutableSet<NSUUID *> *gBlockedNonHIDUUIDs = nil;
static NSMutableDictionary<NSString *, NSDictionary *> *gLiveUnpairedByNormName = nil;
static NSMutableSet<NSUUID *> *gSuppressedOtherUUIDs = nil;
static MS12HistoryRepairState *gHistoryRepair = nil;

static NSString *MS12NormalizeBTName(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) {
        return nil;
    }
    NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return nil;
    }
    NSString *lower = [trimmed lowercaseString];
    if ([lower isEqualToString:@"(hid)"] ||
        [lower isEqualToString:@"unknown"] ||
        [lower isEqualToString:@"bluetooth"] ||
        [lower isEqualToString:@"accessory"]) {
        return nil;
    }
    if (trimmed.length == 36 && [[NSUUID alloc] initWithUUIDString:trimmed] != nil) {
        return nil;
    }
    return lower;
}

static BOOL MS12UUIDListContainsHID(NSArray *uuids) {
    if (!uuids || uuids.count == 0) {
        return NO;
    }
    static CBUUID *kHIDUUID = nil;
    static CBUUID *kHRUUID = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kHIDUUID = [CBUUID UUIDWithString:@"1812"];
        kHRUUID = [CBUUID UUIDWithString:@"180D"];
    });
    for (id u in uuids) {
        if ([u isKindOfClass:[CBUUID class]]) {
            if ([u isEqual:kHIDUUID] || [u isEqual:kHRUUID]) {
                return YES;
            }
            NSString *us = [(CBUUID *)u UUIDString];
            if ([us caseInsensitiveCompare:@"1812"] == NSOrderedSame ||
                [us caseInsensitiveCompare:@"180D"] == NSOrderedSame ||
                [us rangeOfString:@"Human Interface" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL MS12UUIDListContainsKnownNonHIDBeacons(NSArray *uuids) {
    if (!uuids || uuids.count == 0) {
        return NO;
    }
    static NSSet<NSString *> *kKnownNonHIDSet = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kKnownNonHIDSet = [NSSet setWithObjects:
            @"FEAA", @"FE9F", @"FE2C", @"FD6F", @"FE95",
            @"FDDF", @"FEF5", @"1802", @"1803", @"181A",
            @"FD5A", @"FE07", @"FDE2", @"FEE7", nil];
    });
    for (id u in uuids) {
        if (![u isKindOfClass:[CBUUID class]]) {
            return NO;
        }
        NSString *us = [[(CBUUID *)u UUIDString] uppercaseString];
        if (!us.length || ![kKnownNonHIDSet containsObject:us]) {
            return NO;
        }
    }
    return YES;
}

static BOOL MS12NamesMatchAudioDevice(NSString *a, NSString *b) {
    if (a.length == 0 || b.length == 0) {
        return NO;
    }
    NSString *la = [a lowercaseString];
    NSString *lb = [b lowercaseString];
    if ([la isEqualToString:lb]) {
        return YES;
    }
    if (la.length >= 4 && lb.length >= 4 && ([la containsString:lb] || [lb containsString:la])) {
        return YES;
    }
    return NO;
}

static BOOL MS12IsBlockedManufacturerID(NSData *mfgData) {
    if (!mfgData || mfgData.length < 2) {
        return NO;
    }
    const uint8_t *b = (const uint8_t *)mfgData.bytes;
    uint16_t companyID = (uint16_t)b[0] | ((uint16_t)b[1] << 8);
    switch (companyID) {
        case 0x0075: /* Samsung Electronics (Galaxy Buds / TVs) */
        case 0x004C: /* Apple (AirPods / FindMy / iOS) */
        case 0x012D: /* Sony (WF / WH / WI audio) */
        case 0x009E: /* Bose */
        case 0x0057: /* Harman / JBL */
        case 0x00C4: /* LG Electronics */
            return YES;
        default:
            return NO;
    }
}

static BOOL MS12IsClassicAudioDevice(BluetoothDevice *dev) {
    if (!dev) {
        return NO;
    }
    if ([dev respondsToSelector:@selector(majorClass)] && ([dev majorClass] == 0x0400U)) {
        return YES;
    }
    if ([dev respondsToSelector:@selector(isServiceSupported:)] &&
        ([dev isServiceSupported:0x08U] || [dev isServiceSupported:0x01U])) {
        return YES;
    }
    return NO;
}

static BOOL MS12NameMatchesClassicAudio(NSString *bleName, NSDictionary *devicesDict) {
    if (bleName.length == 0) {
        return NO;
    }

    Class bmCls = objc_getClass("BluetoothManager");
    if (bmCls && [bmCls respondsToSelector:@selector(sharedInstance)]) {
        BluetoothManager *bm = [bmCls sharedInstance];
        if (bm) {
            NSArray *paired = [bm respondsToSelector:@selector(pairedDevices)] ? [bm pairedDevices] : nil;
            for (BluetoothDevice *d in paired) {
                if (MS12IsClassicAudioDevice(d) && [d respondsToSelector:@selector(name)] &&
                    MS12NamesMatchAudioDevice(bleName, [d name])) {
                    return YES;
                }
            }
            NSArray *connected = [bm respondsToSelector:@selector(connectedDevices)] ? [bm connectedDevices] : nil;
            for (BluetoothDevice *d in connected) {
                if (MS12IsClassicAudioDevice(d) && [d respondsToSelector:@selector(name)] &&
                    MS12NamesMatchAudioDevice(bleName, [d name])) {
                    return YES;
                }
            }
        }
    }

    Class classicCls = objc_getClass("BTSDeviceClassic");
    if (classicCls && [devicesDict isKindOfClass:[NSDictionary class]]) {
        NSArray *entries = [devicesDict allValues];
        for (BTSDevice *entry in entries) {
            if ([entry isKindOfClass:classicCls] && [entry respondsToSelector:@selector(classicDevice)]) {
                BluetoothDevice *cdev = [entry classicDevice];
                if (MS12IsClassicAudioDevice(cdev) && [cdev respondsToSelector:@selector(name)] &&
                    MS12NamesMatchAudioDevice(bleName, [cdev name])) {
                    return YES;
                }
            }
        }
    }

    return NO;
}

static BOOL MS12NameLooksLikeNonHIDAudioOrIoT(NSString *name) {
    if (name.length == 0) {
        return NO;
    }
    NSString *lower = [name lowercaseString];
    static NSArray<NSString *> *kTokens = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        kTokens = @[
            @"buds", @"airpods", @"earbud", @"headset", @"headphone",
            @"speaker", @"soundbar", @"[tv]", @"qled", @"samsung",
            @"galaxy", @"lywsd", @"wf-", @"wi-", @"space travel",
            @"edifier", @"mp85", @"jbl", @"sony", @"bose", @"beats", @"rac_"
        ];
    });
    for (NSString *tok in kTokens) {
        if ([lower containsString:tok]) {
            return YES;
        }
    }
    return NO;
}

static void MS12StopTempHistoryScanIfNeeded(BTSDevicesController *ctrl) {
    if (!gHistoryRepair || !gHistoryRepair.tempScanActive) {
        return;
    }
    gHistoryRepair.tempScanActive = NO;
    CBCentralManager *cm = MSHookIvar<CBCentralManager *>(ctrl, "_centralManager");
    BOOL allowScanning = MSHookIvar<BOOL>(ctrl, "_allowScanning");
    if (cm && !allowScanning && [cm respondsToSelector:@selector(stopScan)]) {
        [cm stopScan];
    }
}

static void MS12ClearHistoryRepair(BTSDevicesController *ctrl, BOOL stopTempScan) {
    if (stopTempScan && ctrl) {
        MS12StopTempHistoryScanIfNeeded(ctrl);
    }
    gHistoryRepair = nil;
}

static BOOL MS12IsPeripheralSystemConnected(CBPeripheral *p, NSSet<NSUUID *> *sysConnectedUUIDs) {
    if (!p) return NO;
    if (p.state == CBPeripheralStateConnected) return YES;
    if ([p respondsToSelector:@selector(isConnectedToSystem)] && [p isConnectedToSystem]) return YES;
    if (sysConnectedUUIDs && p.identifier && [sysConnectedUUIDs containsObject:p.identifier]) return YES;
    return NO;
}

static void MS12RecordActiveLEUUID(NSString *normName, NSUUID *uuid) {
    if (!normName.length || !uuid) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *existing = [ud dictionaryForKey:@"MS12LastActiveLEUUIDs"];
    NSString *uuidStr = uuid.UUIDString;
    if (!uuidStr.length) return;
    if (existing && [existing[normName] isEqualToString:uuidStr]) return;
    NSMutableDictionary *mut = existing ? [existing mutableCopy] : [NSMutableDictionary dictionary];
    mut[normName] = uuidStr;
    [ud setObject:mut forKey:@"MS12LastActiveLEUUIDs"];
}

static NSUUID *MS12LastActiveLEUUIDForNormName(NSString *normName) {
    if (!normName.length) return nil;
    NSDictionary *map = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"MS12LastActiveLEUUIDs"];
    NSString *s = [map isKindOfClass:[NSDictionary class]] ? map[normName] : nil;
    return [s isKindOfClass:[NSString class]] ? [[NSUUID alloc] initWithUUIDString:s] : nil;
}

static void MS12RemoveActiveLEUUID(NSUUID *uuid, NSString *normName) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *existing = [ud dictionaryForKey:@"MS12LastActiveLEUUIDs"];
    if (![existing isKindOfClass:[NSDictionary class]] || existing.count == 0) {
        return;
    }
    NSString *uuidStr = uuid.UUIDString;
    NSMutableDictionary *mut = [existing mutableCopy];
    BOOL changed = NO;
    for (NSString *key in [mut allKeys]) {
        NSString *val = mut[key];
        BOOL matchName = (normName.length > 0 && [key isEqualToString:normName] &&
                          (!uuidStr.length || ([val isKindOfClass:[NSString class]] && [val isEqualToString:uuidStr])));
        BOOL matchUUID = (uuidStr.length > 0 && [val isKindOfClass:[NSString class]] && [val isEqualToString:uuidStr]);
        if (matchName || matchUUID) {
            [mut removeObjectForKey:key];
            changed = YES;
        }
    }
    if (changed) {
        if (mut.count > 0) {
            [ud setObject:mut forKey:@"MS12LastActiveLEUUIDs"];
        } else {
            [ud removeObjectForKey:@"MS12LastActiveLEUUIDs"];
        }
    }
}

static void MS12PurgeTransientStateForUnpairedPeer(BTSDevicesController *ctrl,
                                                   NSUUID *uuid,
                                                   NSString *name) {
    NSString *norm = MS12NormalizeBTName(name);
    if (gHistoryRepair &&
        ((uuid && gHistoryRepair.oldUUID && [gHistoryRepair.oldUUID isEqual:uuid]) ||
         (norm.length > 0 && gHistoryRepair.normName && [gHistoryRepair.normName isEqualToString:norm]))) {
        MS12ClearHistoryRepair(ctrl, YES);
    }

    if (uuid) {
        if (gForwardedPeripherals) [gForwardedPeripherals removeObjectForKey:uuid];
        if (gBlockedNonHIDUUIDs)   [gBlockedNonHIDUUIDs removeObject:uuid];
        if (gSuppressedOtherUUIDs) [gSuppressedOtherUUIDs removeObject:uuid];
    }

    if (norm.length > 0) {
        if (gLiveUnpairedByNormName) {
            [gLiveUnpairedByNormName removeObjectForKey:norm];
        }
        if (gForwardedPeripherals) {
            for (NSUUID *key in [gForwardedPeripherals allKeys]) {
                NSString *cachedNorm = MS12NormalizeBTName(gForwardedPeripherals[key]);
                if (cachedNorm && [cachedNorm isEqualToString:norm]) {
                    [gForwardedPeripherals removeObjectForKey:key];
                }
            }
        }
    }

    if (gSuppressedOtherUUIDs && gSuppressedOtherUUIDs.count > 0) {
        if (gForwardedPeripherals) {
            for (NSUUID *supUUID in [gSuppressedOtherUUIDs allObjects]) {
                [gForwardedPeripherals removeObjectForKey:supUUID];
            }
        }
        [gSuppressedOtherUUIDs removeAllObjects];
    }

    MS12RemoveActiveLEUUID(uuid, norm);
}

static NSSet<NSString *> *MS12DeduplicatePairedLEPeers(BTSDevicesController *ctrl,
                                                       NSUUID *preferredUUID,
                                                       BOOL removeFromUI) {
    NSMutableSet<NSString *> *removedIDs = [NSMutableSet set];
    if (!ctrl) return removedIDs;

    CBCentralManager *cm = MSHookIvar<CBCentralManager *>(ctrl, "_centralManager");
    if (!cm || ![cm respondsToSelector:@selector(sharedPairingAgent)]) {
        return removedIDs;
    }
    CBPairingAgent *agent = [cm sharedPairingAgent];
    if (!agent || ![agent respondsToSelector:@selector(retrievePairedPeers)] ||
        ![agent respondsToSelector:@selector(unpairPeer:)]) {
        return removedIDs;
    }

    NSMutableSet<NSUUID *> *sysConnectedUUIDs = [NSMutableSet set];
    if ([cm respondsToSelector:@selector(retrieveConnectedPeripheralsWithServices:allowAll:)]) {
        NSArray *sysConn = [cm retrieveConnectedPeripheralsWithServices:nil allowAll:YES];
        if ([sysConn isKindOfClass:[NSArray class]]) {
            for (id obj in sysConn) {
                if ([obj isKindOfClass:[CBPeripheral class]] && [(CBPeripheral *)obj identifier]) {
                    [sysConnectedUUIDs addObject:[(CBPeripheral *)obj identifier]];
                }
            }
        }
    }

    NSArray *paired = [agent retrievePairedPeers];
    if (![paired isKindOfClass:[NSArray class]]) {
        return removedIDs;
    }

    NSMutableDictionary<NSString *, NSMutableArray<CBPeripheral *> *> *byNorm = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSUUID *, NSString *> *uuidNameMap = [NSMutableDictionary dictionary];
    for (id obj in paired) {
        if (![obj isKindOfClass:[CBPeripheral class]]) continue;
        CBPeripheral *p = (CBPeripheral *)obj;
        if (!p.identifier) continue;
        NSString *pName = p.name;
        if (pName.length == 0) {
            pName = objc_getAssociatedObject(p, &kMS12AdvNameKey);
        }
        NSString *norm = MS12NormalizeBTName(pName);
        if (!norm) continue;
        if (MS12IsPeripheralSystemConnected(p, sysConnectedUUIDs)) {
            MS12RecordActiveLEUUID(norm, p.identifier);
        }
        NSMutableArray *list = byNorm[norm];
        if (!list) {
            list = [NSMutableArray array];
            byNorm[norm] = list;
        }
        [list addObject:p];
        uuidNameMap[p.identifier] = pName ?: norm;
    }

    if (paired.count < 2) {
        return removedIDs;
    }

    NSMutableDictionary *devicesDict = MSHookIvar<NSMutableDictionary *>(ctrl, "_devicesDict");

    for (NSString *norm in byNorm) {
        NSMutableArray<CBPeripheral *> *group = byNorm[norm];
        if (group.count < 2) continue;

        CBPeripheral *winner = nil;
        if (preferredUUID) {
            for (CBPeripheral *p in group) {
                if ([p.identifier isEqual:preferredUUID]) {
                    winner = p;
                    break;
                }
            }
        }
        if (!winner) {
            for (CBPeripheral *p in group) {
                if (MS12IsPeripheralSystemConnected(p, sysConnectedUUIDs)) {
                    winner = p;
                    break;
                }
            }
        }
        if (!winner) {
            for (CBPeripheral *p in group) {
                if (p.state == CBPeripheralStateConnecting) {
                    winner = p;
                    break;
                }
            }
        }
        if (!winner) {
            NSUUID *recUUID = MS12LastActiveLEUUIDForNormName(norm);
            if (recUUID) {
                for (CBPeripheral *p in group) {
                    if ([p.identifier isEqual:recUUID]) {
                        winner = p;
                        break;
                    }
                }
            }
        }
        if (!winner) {
            winner = [group lastObject];
        }

        for (CBPeripheral *loser in group) {
            if (loser == winner || [loser.identifier isEqual:winner.identifier]) continue;
            if (MS12IsPeripheralSystemConnected(loser, sysConnectedUUIDs)) continue;

            if (loser.state == CBPeripheralStateConnecting) {
                [cm cancelPeripheralConnection:loser];
            }
            [agent unpairPeer:loser];
            if (gForwardedPeripherals) {
                [gForwardedPeripherals removeObjectForKey:loser.identifier];
            }
            NSString *loserID = loser.identifier.UUIDString;
            if (loserID) {
                [removedIDs addObject:loserID];
                if (removeFromUI && [devicesDict isKindOfClass:[NSMutableDictionary class]]) {
                    id devObj = devicesDict[loserID];
                    if (devObj && [ctrl respondsToSelector:@selector(_removeDevice:)]) {
                        [ctrl _removeDevice:devObj];
                    }
                }
            }
            MS12Log("Preferences", @"Deduplicated stale History LE peer \"%@\" uuid=%@ (kept %@, sysConn=%d)",
                    uuidNameMap[loser.identifier] ?: norm,
                    loserID ?: @"?",
                    winner.identifier.UUIDString,
                    (int)MS12IsPeripheralSystemConnected(winner, sysConnectedUUIDs));
        }
    }

    return removedIDs;
}

static BOOL MS12SwitchHistoryTapToLivePeripheral(BTSDevicesController *ctrl,
                                                 CBPeripheral *liveP,
                                                 NSString *displayName) {
    if (!ctrl || !liveP || !liveP.identifier || !gHistoryRepair) {
        return NO;
    }

    CBCentralManager *cm = MSHookIvar<CBCentralManager *>(ctrl, "_centralManager");
    CBPairingAgent *agent = (cm && [cm respondsToSelector:@selector(sharedPairingAgent)])
                            ? [cm sharedPairingAgent]
                            : nil;
    if (!cm) {
        return NO;
    }

    CBPeripheral *oldP = gHistoryRepair.oldPeripheral;
    BTSDeviceLE *oldDev = gHistoryRepair.oldDevice;
    NSString *normName = gHistoryRepair.normName;
    NSUUID *oldUUID = gHistoryRepair.oldUUID;

    NSTimer *curTimer = MSHookIvar<NSTimer *>(ctrl, "_currentDeviceConnectionTimer");
    if (curTimer) {
        [curTimer invalidate];
        MSHookIvar<NSTimer *>(ctrl, "_currentDeviceConnectionTimer") = nil;
    }

    if (oldP && (![oldP.identifier isEqual:liveP.identifier])) {
        [cm cancelPeripheralConnection:oldP];
        if (agent && [agent respondsToSelector:@selector(unpairPeer:)]) {
            [agent unpairPeer:oldP];
        }
        if (oldP.identifier && gForwardedPeripherals) {
            [gForwardedPeripherals removeObjectForKey:oldP.identifier];
        }
    }

    if (oldDev && (![[oldDev identifier] isEqualToString:liveP.identifier.UUIDString]) &&
        [ctrl respondsToSelector:@selector(_removeDevice:)]) {
        [ctrl _removeDevice:oldDev];
    }

    if (normName && gLiveUnpairedByNormName) {
        [gLiveUnpairedByNormName removeObjectForKey:normName];
    }
    if (gSuppressedOtherUUIDs) {
        [gSuppressedOtherUUIDs removeObject:liveP.identifier];
    }
    if (!gForwardedPeripherals) {
        gForwardedPeripherals = [[NSMutableDictionary alloc] init];
    }
    gForwardedPeripherals[liveP.identifier] = displayName.length > 0 ? displayName : (liveP.name ?: @"(HID)");

    liveP.delegate = (id)ctrl;
    BTSDeviceLE *liveDev = [ctrl respondsToSelector:@selector(_getDeviceForPeripheral:)]
                           ? (BTSDeviceLE *)[ctrl _getDeviceForPeripheral:liveP]
                           : nil;
    NSMutableDictionary *devicesDict = MSHookIvar<NSMutableDictionary *>(ctrl, "_devicesDict");
    if (liveDev && (!devicesDict || !devicesDict[[liveDev identifier]]) &&
        [ctrl respondsToSelector:@selector(_addDevice:)]) {
        [ctrl _addDevice:liveDev];
    }

    gHistoryRepair.switchedToLive = YES;
    gHistoryRepair.oldUUID = liveP.identifier;
    gHistoryRepair.oldPeripheral = liveP;
    gHistoryRepair.oldDevice = liveDev;
    gHistoryRepair.startedAtSec = CFAbsoluteTimeGetCurrent();
    MS12StopTempHistoryScanIfNeeded(ctrl);

    if (liveDev) {
        PSSpecifier *spec = [ctrl respondsToSelector:@selector(specifierForID:)]
                            ? [ctrl specifierForID:[liveDev identifier]]
                            : nil;
        if (spec) {
            MSHookIvar<PSSpecifier *>(ctrl, "_currentDeviceSpecifier") = spec;
        }
        MSHookIvar<NSTimer *>(ctrl, "_currentDeviceConnectionTimer") =
            [NSTimer scheduledTimerWithTimeInterval:10.0
                                             target:ctrl
                                           selector:@selector(peripheralConnectionTimeout:)
                                           userInfo:liveDev
                                            repeats:NO];
    }

    [ctrl setBluetoothIsBusy:YES];
    if (!MSHookIvar<BOOL>(ctrl, "_allowScanning") &&
        [ctrl respondsToSelector:@selector(allowBluetoothScans:)]) {
        [ctrl allowBluetoothScans:NO];
    }
    [cm connectPeripheral:liveP options:nil];

    if (liveDev && [ctrl respondsToSelector:@selector(reloadSpecifierID:)]) {
        [ctrl reloadSpecifierID:[liveDev identifier]];
    }

    MS12Log("Preferences", @"Re-pairing from History \"%@\": replaced stale uuid=%@ with live uuid=%@",
            displayName ?: (normName ?: @"Unknown"),
            oldUUID.UUIDString ?: @"?",
            liveP.identifier.UUIDString);
    return YES;
}

static void MS12ScheduleHistoryCleanBondRetry(BTSDevicesController *ctrl,
                                            CBPairingAgent *agent,
                                            CBPeripheral *peripheral,
                                            NSString *logReason) {
    if (!ctrl || !peripheral || !peripheral.identifier || !gHistoryRepair) {
        return;
    }
    gHistoryRepair.triedBondReset = YES;
    MS12Log("Preferences", @"%@ for %@; resetting stale bond and re-pairing",
            logReason, peripheral.name ?: peripheral.identifier);
    CBCentralManager *cm = MSHookIvar<CBCentralManager *>(ctrl, "_centralManager");
    if (cm && peripheral.state != CBPeripheralStateDisconnected) {
        [cm cancelPeripheralConnection:peripheral];
    }
    if (agent && [agent respondsToSelector:@selector(unpairPeer:)]) {
        [agent unpairPeer:peripheral];
    }
    __weak BTSDevicesController *weakSelf = ctrl;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        BTSDevicesController *strongSelf = weakSelf;
        if (!strongSelf || !gHistoryRepair ||
            !gHistoryRepair.oldUUID || ![gHistoryRepair.oldUUID isEqual:peripheral.identifier]) {
            return;
        }
        CBCentralManager *curCM = MSHookIvar<CBCentralManager *>(strongSelf, "_centralManager");
        if (curCM && !MS12IsPeripheralSystemConnected(peripheral, nil)) {
            [curCM connectPeripheral:peripheral options:nil];
        }
    });
}

%group BTSBundleHooks

%hook CBCentralManager

- (void)scanForPeripheralsWithServices:(NSArray<CBUUID *> *)serviceUUIDs options:(NSDictionary<NSString *, id> *)options {
    if (gInBTSScanSetup) {
        /*
         * Strip SolicitedServiceUUIDsKey so bluetoothd does not filter out 0x1812 HID mice,
         * and enable AllowDuplicatesKey=@YES ONLY at the CoreBluetooth layer so split
         * ADV_IND + SCAN_RSP packets deliver LocalName — we strictly deduplicate in
         * didDiscoverPeripheral: below so BTSDevicesController never reloads UITableView
         * on duplicate advertisements (preventing 100Hz main-thread UI freezes).
         */
        NSDictionary *cleanOpts = @{
            CBCentralManagerScanOptionAllowDuplicatesKey: @YES,
        };
        MS12Log("Preferences", @"Broadening BTSDevicesController BLE scan (was %lu UUIDs) -> deduplicated active scan",
                (unsigned long)[serviceUUIDs count]);
        %orig(nil, cleanOpts);
        return;
    }
    %orig;
}

%end

%hook BTSDeviceLE

- (NSString *)name {
    CBPeripheral *p = MSHookIvar<CBPeripheral *>(self, "_peripheral");
    if (p) {
        if (p.name.length > 0) {
            return p.name;
        }
        NSString *advName = objc_getAssociatedObject(p, &kMS12AdvNameKey);
        if (advName.length > 0) {
            return advName;
        }
    }
    return %orig;
}

- (void)unpair {
    CBPeripheral *p = MSHookIvar<CBPeripheral *>(self, "_peripheral");
    CBCentralManager *cm = MSHookIvar<CBCentralManager *>(self, "_centralManager");
    if (cm && p && p.state != CBPeripheralStateDisconnected) {
        [cm cancelPeripheralConnection:p];
    }
    NSString *devName = [self name];
    MS12PurgeTransientStateForUnpairedPeer(nil, p.identifier, devName);
    MS12Log("Preferences", @"Forgetting BLE device \"%@\" uuid=%@",
            devName ?: @"?", p.identifier.UUIDString ?: @"?");
    %orig;
}

%end

%hook BTSDevicesController

- (void)_setupCentralScanning {
    if (!gForwardedPeripherals) {
        gForwardedPeripherals = [[NSMutableDictionary alloc] init];
    } else {
        [gForwardedPeripherals removeAllObjects];
    }
    if (gBlockedNonHIDUUIDs) {
        [gBlockedNonHIDUUIDs removeAllObjects];
    }
    if (gLiveUnpairedByNormName) {
        [gLiveUnpairedByNormName removeAllObjects];
    }
    if (gSuppressedOtherUUIDs) {
        [gSuppressedOtherUUIDs removeAllObjects];
    }
    gInBTSScanSetup = YES;
    %orig;
    gInBTSScanSetup = NO;
}

- (id)_knownDevicesSpecifiers {
    NSSet<NSString *> *removedIDs = MS12DeduplicatePairedLEPeers(self, nil, NO);
    id rawSpecs = %orig;
    if (![rawSpecs isKindOfClass:[NSArray class]]) {
        return rawSpecs;
    }

    Class leCls = objc_getClass("BTSDeviceLE");
    NSMutableDictionary *devicesDict = MSHookIvar<NSMutableDictionary *>(self, "_devicesDict");
    NSMutableDictionary<NSString *, BTSDeviceLE *> *chosenByNorm = [NSMutableDictionary dictionary];

    for (PSSpecifier *spec in (NSArray *)rawSpecs) {
        id dev = [spec respondsToSelector:@selector(userInfo)] ? [spec userInfo][@"bt-device"] : nil;
        if (!leCls || ![dev isKindOfClass:leCls]) continue;
        BTSDeviceLE *leDev = (BTSDeviceLE *)dev;
        NSString *ident = [leDev identifier];
        if (ident && [removedIDs containsObject:ident]) continue;
        NSString *norm = MS12NormalizeBTName([leDev name]);
        if (!norm) continue;
        BTSDeviceLE *existing = chosenByNorm[norm];
        if (!existing || ([leDev connected] && ![existing connected])) {
            chosenByNorm[norm] = leDev;
        }
    }

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:[(NSArray *)rawSpecs count]];
    NSMutableSet<NSString *> *emittedNorms = [NSMutableSet set];
    for (PSSpecifier *spec in (NSArray *)rawSpecs) {
        id dev = [spec respondsToSelector:@selector(userInfo)] ? [spec userInfo][@"bt-device"] : nil;
        if (leCls && [dev isKindOfClass:leCls]) {
            BTSDeviceLE *leDev = (BTSDeviceLE *)dev;
            NSString *ident = [leDev identifier];
            if (ident && [removedIDs containsObject:ident]) {
                if ([devicesDict isKindOfClass:[NSMutableDictionary class]]) {
                    [devicesDict removeObjectForKey:ident];
                }
                continue;
            }
            NSString *norm = MS12NormalizeBTName([leDev name]);
            if (norm) {
                BTSDeviceLE *chosen = chosenByNorm[norm];
                if ((chosen && chosen != leDev && ![leDev connected]) ||
                    (![leDev connected] && [emittedNorms containsObject:norm])) {
                    if (ident && [devicesDict isKindOfClass:[NSMutableDictionary class]]) {
                        [devicesDict removeObjectForKey:ident];
                    }
                    continue;
                }
                [emittedNorms addObject:norm];
            }
        }
        [filtered addObject:spec];
    }

    return filtered;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    BOOL busy = MSHookIvar<BOOL>(self, "_bluetoothIsBusy");
    PSSpecifier *spec = nil;
    id dev = nil;
    if (!busy &&
        [self respondsToSelector:@selector(indexForIndexPath:)] &&
        [self respondsToSelector:@selector(specifierAtIndex:)]) {
        NSInteger specIdx = [self indexForIndexPath:indexPath];
        if (specIdx != NSNotFound) {
            spec = [self specifierAtIndex:specIdx];
            dev = [spec respondsToSelector:@selector(userInfo)] ? [spec userInfo][@"bt-device"] : nil;
        }
    }

    Class leCls = objc_getClass("BTSDeviceLE");
    if (!busy && leCls && [dev isKindOfClass:leCls] && [dev paired] && ![dev connected]) {
        BTSDeviceLE *leDev = (BTSDeviceLE *)dev;
        CBPeripheral *oldP = MSHookIvar<CBPeripheral *>(leDev, "_peripheral");
        NSString *devName = [leDev name];
        NSString *normName = MS12NormalizeBTName(devName);
        double nowSec = CFAbsoluteTimeGetCurrent();

        MS12HistoryRepairState *state = [[MS12HistoryRepairState alloc] init];
        state.oldUUID = oldP.identifier;
        state.oldPeripheral = oldP;
        state.oldDevice = leDev;
        state.normName = normName;
        state.startedAtSec = nowSec;
        gHistoryRepair = state;

        if (normName && gLiveUnpairedByNormName) {
            NSDictionary *liveInfo = gLiveUnpairedByNormName[normName];
            CBPeripheral *liveP = liveInfo[@"peripheral"];
            double seenAt = [liveInfo[@"seenAt"] doubleValue];
            if (liveP && liveP.identifier && oldP.identifier &&
                ![liveP.identifier isEqual:oldP.identifier] &&
                (nowSec - seenAt) < 15.0) {
                [tableView deselectRowAtIndexPath:indexPath animated:YES];
                if (MS12SwitchHistoryTapToLivePeripheral(self, liveP, devName ?: liveInfo[@"name"])) {
                    return;
                }
            }
        }

        %orig;

        if (![leDev connected]) {
            CBCentralManager *cm = MSHookIvar<CBCentralManager *>(self, "_centralManager");
            if (cm) {
                gHistoryRepair.tempScanActive = YES;
                [cm scanForPeripheralsWithServices:nil
                                           options:@{ CBCentralManagerScanOptionAllowDuplicatesKey: @YES }];
            }
        }
        return;
    }

    %orig;
}

- (void)centralManager:(CBCentralManager *)central
 didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary<NSString *, id> *)advertisementData
                  RSSI:(NSNumber *)RSSI {
    if (!peripheral || !peripheral.identifier) {
        return;
    }

    NSNumber *connectable = advertisementData[CBAdvertisementDataIsConnectable];
    if (connectable != nil && ![connectable boolValue]) {
        return;
    }

    NSString *pName = peripheral.name;
    NSString *advName = advertisementData[CBAdvertisementDataLocalNameKey];
    NSString *effectiveName = (pName.length > 0) ? pName : ((advName.length > 0) ? advName : nil);

    if (advName.length > 0) {
        objc_setAssociatedObject(peripheral, &kMS12AdvNameKey, advName, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }

    NSUUID *uuid = peripheral.identifier;
    NSString *normName = MS12NormalizeBTName(effectiveName);
    CBPairingAgent *agent = (central && [central respondsToSelector:@selector(sharedPairingAgent)])
                            ? [central sharedPairingAgent]
                            : nil;
    BOOL isPaired = (agent && [agent respondsToSelector:@selector(isPeerPaired:)])
                    ? [agent isPeerPaired:peripheral]
                    : NO;

    /*
     * Fast path: if the user tapped a saved History entry whose mouse entered pairing mode
     * with a rotated Static Random MAC, immediately switch the pending History connect to
     * this live peripheral — even if this UUID was seen earlier in gForwardedPeripherals.
     */
    if (!isPaired && normName && gHistoryRepair && !gHistoryRepair.switchedToLive &&
        gHistoryRepair.normName && [normName isEqualToString:gHistoryRepair.normName] &&
        gHistoryRepair.oldUUID && ![uuid isEqual:gHistoryRepair.oldUUID]) {
        NSArray *uuidsCheck = advertisementData[CBAdvertisementDataServiceUUIDsKey];
        NSData *mfgCheck = advertisementData[CBAdvertisementDataManufacturerDataKey];
        BOOL blockedQuick = ((uuidsCheck.count > 0 && MS12UUIDListContainsKnownNonHIDBeacons(uuidsCheck)) ||
                             MS12IsBlockedManufacturerID(mfgCheck) ||
                             MS12NameLooksLikeNonHIDAudioOrIoT(effectiveName));
        if (!blockedQuick && MS12SwitchHistoryTapToLivePeripheral(self, peripheral, effectiveName)) {
            return;
        }
    }

    /*
     * CRITICAL UI ANTI-FREEZE DEDUPLICATION:
     * High-duty BLE mice broadcast 100+ packets/sec.
     * Early-exit before CBUUID/string allocations when we already processed this peripheral
     * with a resolved name (unless the UI row was removed/forgotten).
     */
    NSMutableDictionary *devicesDict = MSHookIvar<NSMutableDictionary *>(self, "_devicesDict");
    NSString *prevName = gForwardedPeripherals ? gForwardedPeripherals[uuid] : nil;
    if (prevName != nil) {
        BOOL inUI = ([devicesDict isKindOfClass:[NSDictionary class]] && devicesDict[uuid.UUIDString] != nil);
        BOOL suppressed = (gSuppressedOtherUUIDs && [gSuppressedOtherUUIDs containsObject:uuid]);
        if (!inUI && !suppressed) {
            [gForwardedPeripherals removeObjectForKey:uuid];
            prevName = nil;
        }
    }
    if (prevName != nil && ![prevName isEqualToString:@"(HID)"]) {
        if (effectiveName == nil || [prevName isEqualToString:effectiveName]) {
            return;
        }
    }

    NSArray *uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey];
    NSDictionary *serviceData = advertisementData[CBAdvertisementDataServiceDataKey];
    NSData *mfgData = advertisementData[CBAdvertisementDataManufacturerDataKey];
    NSNumber *appearance = advertisementData[@"kCBAdvDataAppearance"];

    BOOL hasName = (effectiveName != nil);
    BOOL hasHIDUUID = MS12UUIDListContainsHID(uuids) ||
                      ([serviceData isKindOfClass:[NSDictionary class]] && MS12UUIDListContainsHID([serviceData allKeys]));
    int appVal = appearance ? [appearance intValue] : 0;
    BOOL isHIDAppearance = (appVal >= 960 && appVal <= 975);
    BOOL isExplicitHID = (hasHIDUUID || isHIDAppearance);

    if (!isExplicitHID) {
        if (gBlockedNonHIDUUIDs && [gBlockedNonHIDUUIDs containsObject:uuid]) {
            return;
        }
        BOOL shouldBlock = MS12IsBlockedManufacturerID(mfgData) ||
                           MS12NameLooksLikeNonHIDAudioOrIoT(effectiveName) ||
                           MS12NameMatchesClassicAudio(effectiveName, devicesDict) ||
                           (hasName && uuids.count > 0 && MS12UUIDListContainsKnownNonHIDBeacons(uuids));
        if (shouldBlock) {
            if (!gBlockedNonHIDUUIDs) {
                gBlockedNonHIDUUIDs = [[NSMutableSet alloc] init];
            }
            [gBlockedNonHIDUUIDs addObject:uuid];
            return;
        }
    }

    if (!hasName && !isExplicitHID) {
        return;
    }

    NSString *finalName = effectiveName ?: @"(HID)";
    if (!gForwardedPeripherals) {
        gForwardedPeripherals = [[NSMutableDictionary alloc] init];
    }
    if (prevName != nil) {
        if ([prevName isEqualToString:finalName] || [finalName isEqualToString:@"(HID)"]) {
            return;
        }
    }

    if (!isPaired && normName) {
        if (!gLiveUnpairedByNormName) {
            gLiveUnpairedByNormName = [[NSMutableDictionary alloc] init];
        }
        gLiveUnpairedByNormName[normName] = @{
            @"peripheral": peripheral,
            @"name": finalName,
            @"seenAt": @(CFAbsoluteTimeGetCurrent()),
            @"explicitHID": @(isExplicitHID),
        };

        /* If already in MY DEVICES (History) with same normalized name, keep a single History row! */
        BOOL activelySwitchingThis = (gHistoryRepair && gHistoryRepair.switchedToLive &&
                                      gHistoryRepair.oldUUID && [gHistoryRepair.oldUUID isEqual:uuid]);
        if (!activelySwitchingThis) {
            Class leCls = objc_getClass("BTSDeviceLE");
            BOOL existsPairedInHistory = NO;
            if (leCls && [devicesDict isKindOfClass:[NSDictionary class]]) {
                for (id entry in [devicesDict allValues]) {
                    if (![entry isKindOfClass:leCls] || ![entry paired]) continue;
                    CBPeripheral *entryP = MSHookIvar<CBPeripheral *>(entry, "_peripheral");
                    if (agent && [agent respondsToSelector:@selector(isPeerPaired:)] &&
                        (!entryP || ![agent isPeerPaired:entryP])) {
                        continue;
                    }
                    NSString *histNorm = MS12NormalizeBTName([entry name]);
                    if (histNorm && [histNorm isEqualToString:normName] &&
                        ![[entry identifier] isEqualToString:uuid.UUIDString]) {
                        existsPairedInHistory = YES;
                        break;
                    }
                }
            }
            if (existsPairedInHistory) {
                gForwardedPeripherals[uuid] = finalName;
                id stalePlaceholder = ([devicesDict isKindOfClass:[NSDictionary class]]) ? devicesDict[uuid.UUIDString] : nil;
                if (stalePlaceholder && [self respondsToSelector:@selector(_removeDevice:)]) {
                    [self _removeDevice:stalePlaceholder];
                }
                if (!gSuppressedOtherUUIDs) {
                    gSuppressedOtherUUIDs = [[NSMutableSet alloc] init];
                }
                if (![gSuppressedOtherUUIDs containsObject:uuid]) {
                    [gSuppressedOtherUUIDs addObject:uuid];
                    MS12Log("Preferences", @"Mapped live unpaired BLE \"%@\" (%@) to existing History row (suppressed OTHER DEVICES duplicate)",
                            finalName, uuid.UUIDString);
                }
                return;
            }
        }
    }

    gForwardedPeripherals[uuid] = finalName;
    MS12Log("Preferences", @"BLE peripheral added/updated in Settings: name=\"%@\" uuid=%@ rssi=%@ uuidCount=%lu",
            finalName, uuid.UUIDString, RSSI, (unsigned long)[uuids count]);

    %orig;
}

- (void)_removeDevice:(id)device {
    Class leCls = objc_getClass("BTSDeviceLE");
    if (leCls && [device isKindOfClass:leCls]) {
        CBPeripheral *p = MSHookIvar<CBPeripheral *>(device, "_peripheral");
        if (p.identifier && gForwardedPeripherals &&
            (!gSuppressedOtherUUIDs || ![gSuppressedOtherUUIDs containsObject:p.identifier])) {
            [gForwardedPeripherals removeObjectForKey:p.identifier];
        }
    }
    %orig;
}

- (void)deviceDiscoveredHandler:(NSNotification *)note {
    %orig;
    BluetoothDevice *btDev = [note object];
    if (!MS12IsClassicAudioDevice(btDev) || ![btDev respondsToSelector:@selector(name)]) {
        return;
    }
    NSString *classicName = [btDev name];
    if (classicName.length < 4) {
        return;
    }

    Class leCls = objc_getClass("BTSDeviceLE");
    NSMutableDictionary *devicesDict = MSHookIvar<NSMutableDictionary *>(self, "_devicesDict");
    if (!leCls || ![devicesDict isKindOfClass:[NSDictionary class]]) {
        return;
    }

    NSArray *entries = [devicesDict allValues];
    for (id entry in entries) {
        if (![entry isKindOfClass:leCls]) {
            continue;
        }
        BTSDeviceLE *leDev = (BTSDeviceLE *)entry;
        if ([leDev respondsToSelector:@selector(paired)] && [leDev paired]) {
            continue;
        }
        NSString *leName = [leDev respondsToSelector:@selector(name)] ? [leDev name] : nil;
        if (MS12NamesMatchAudioDevice(leName, classicName)) {
            CBPeripheral *p = MSHookIvar<CBPeripheral *>(leDev, "_peripheral");
            if (p && p.identifier) {
                if (!gBlockedNonHIDUUIDs) {
                    gBlockedNonHIDUUIDs = [[NSMutableSet alloc] init];
                }
                [gBlockedNonHIDUUIDs addObject:p.identifier];
            }
            if ([self respondsToSelector:@selector(_removeDevice:)]) {
                [self _removeDevice:leDev];
            }
            MS12Log("Preferences", @"Removed duplicate BLE audio beacon \"%@\" after Classic A2DP/HFP discovery",
                    leName ?: classicName);
        }
    }
}

- (void)centralManager:(CBCentralManager *)central didUpdatePeripheralConnectionState:(CBPeripheral *)peripheral {
    if (peripheral && MS12IsPeripheralSystemConnected(peripheral, nil)) {
        NSString *pName = peripheral.name ?: objc_getAssociatedObject(peripheral, &kMS12AdvNameKey);
        MS12RecordActiveLEUUID(MS12NormalizeBTName(pName), peripheral.identifier);
        if (gHistoryRepair && gHistoryRepair.oldUUID &&
            [peripheral.identifier isEqual:gHistoryRepair.oldUUID]) {
            MS12StopTempHistoryScanIfNeeded(self);
        }
        %orig;
        return;
    }

    if (peripheral && !MS12IsPeripheralSystemConnected(peripheral, nil) &&
        peripheral.state == CBPeripheralStateDisconnected) {
        CBPairingAgent *agent = (central && [central respondsToSelector:@selector(sharedPairingAgent)])
                                ? [central sharedPairingAgent]
                                : nil;
        BOOL isPaired = (agent && [agent respondsToSelector:@selector(isPeerPaired:)])
                        ? [agent isPeerPaired:peripheral]
                        : NO;
        if (!isPaired && peripheral.identifier && gForwardedPeripherals &&
            (!gSuppressedOtherUUIDs || ![gSuppressedOtherUUIDs containsObject:peripheral.identifier])) {
            [gForwardedPeripherals removeObjectForKey:peripheral.identifier];
        }

        double nowSec = CFAbsoluteTimeGetCurrent();
        if (isPaired && gHistoryRepair && !gHistoryRepair.switchedToLive && !gHistoryRepair.triedBondReset &&
            gHistoryRepair.oldUUID && [peripheral.identifier isEqual:gHistoryRepair.oldUUID] &&
            (nowSec - gHistoryRepair.startedAtSec) < 5.0) {
            MS12ScheduleHistoryCleanBondRetry(self, agent, peripheral, @"History link dropped early");
            %orig;
            return;
        }
    }
    %orig;
}

- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)peripheral error:(NSError *)error {
    if (peripheral.identifier && gForwardedPeripherals) {
        [gForwardedPeripherals removeObjectForKey:peripheral.identifier];
    }

    if (peripheral && gHistoryRepair && !gHistoryRepair.switchedToLive && !gHistoryRepair.triedBondReset &&
        gHistoryRepair.oldUUID && [peripheral.identifier isEqual:gHistoryRepair.oldUUID]) {
        CBPairingAgent *agent = (central && [central respondsToSelector:@selector(sharedPairingAgent)])
                                ? [central sharedPairingAgent]
                                : nil;
        MS12ScheduleHistoryCleanBondRetry(self, agent, peripheral,
                                          [NSString stringWithFormat:@"History connect failed (err=%@)", error]);
        return;
    }

    if (gHistoryRepair && peripheral.identifier && [peripheral.identifier isEqual:gHistoryRepair.oldUUID]) {
        MS12ClearHistoryRepair(self, YES);
    }
    %orig;
}

- (void)pairingAgent:(id)agent peerDidUnpair:(CBPeripheral *)peer {
    NSString *pName = peer ? (peer.name ?: objc_getAssociatedObject(peer, &kMS12AdvNameKey)) : nil;
    MS12PurgeTransientStateForUnpairedPeer(self, peer.identifier, pName);
    MS12Log("Preferences", @"peerDidUnpair: \"%@\" uuid=%@ — cleared cached discovery/history state",
            pName ?: @"?", peer.identifier.UUIDString ?: @"?");
    %orig;
}

- (void)pairingAgent:(id)agent peerDidCompletePairing:(CBPeripheral *)peer {
    MS12ClearHistoryRepair(self, YES);
    if (peer) {
        NSString *pName = peer.name ?: objc_getAssociatedObject(peer, &kMS12AdvNameKey);
        NSString *norm = MS12NormalizeBTName(pName);
        if (norm) {
            MS12RecordActiveLEUUID(norm, peer.identifier);
        }
        if (norm && gLiveUnpairedByNormName) {
            [gLiveUnpairedByNormName removeObjectForKey:norm];
        }
        if (peer.identifier && gSuppressedOtherUUIDs) {
            [gSuppressedOtherUUIDs removeObject:peer.identifier];
        }
    }
    %orig;
    if (peer.identifier) {
        MS12DeduplicatePairedLEPeers(self, peer.identifier, YES);
    }
}

- (void)_peripheralDidCompletePairing:(BTSDevice *)device {
    Class leCls = objc_getClass("BTSDeviceLE");
    NSUUID *prefUUID = nil;
    if (leCls && [device isKindOfClass:leCls]) {
        CBPeripheral *p = MSHookIvar<CBPeripheral *>(device, "_peripheral");
        prefUUID = p.identifier;
        NSString *pName = p.name ?: objc_getAssociatedObject(p, &kMS12AdvNameKey);
        MS12RecordActiveLEUUID(MS12NormalizeBTName(pName), prefUUID);
    }
    MS12ClearHistoryRepair(self, YES);
    %orig;
    if (prefUUID) {
        MS12DeduplicatePairedLEPeers(self, prefUUID, YES);
    }
}

- (void)pairingAgent:(id)agent peerDidFailToCompletePairing:(CBPeripheral *)peer error:(NSError *)error {
    MS12Log("Preferences", @"peerDidFailToCompletePairing: %@ (%@) error=%@", peer.name, peer.identifier, error);
    BOOL isBlockedBeacon = (gBlockedNonHIDUUIDs && peer.identifier && [gBlockedNonHIDUUIDs containsObject:peer.identifier]) ||
                           MS12NameLooksLikeNonHIDAudioOrIoT(peer.name);

    if (peer && MS12IsPeripheralSystemConnected(peer, nil) && !isBlockedBeacon) {
        MS12Log("Preferences", @"Keeping peripheral %@ connected for BTLEServer HOGP recovery & resetting spinner", peer.name);
        MS12ClearHistoryRepair(self, YES);
        BTSDevice *dev = [self respondsToSelector:@selector(_getDeviceForPeripheral:)]
                         ? [self _getDeviceForPeripheral:peer]
                         : nil;
        PSSpecifier *curSpec = MSHookIvar<PSSpecifier *>(self, "_currentDeviceSpecifier");
        if (dev && curSpec && [[dev identifier] isEqualToString:[curSpec identifier]]) {
            [self setBluetoothIsBusy:NO];
        }
        if (dev) {
            if ([self respondsToSelector:@selector(_updateDevicePosition:)]) {
                [self _updateDevicePosition:dev];
            }
            if ([self respondsToSelector:@selector(reloadSpecifierID:)]) {
                [self reloadSpecifierID:[dev identifier]];
            }
        }
        return;
    }

    if (peer && gHistoryRepair && !gHistoryRepair.triedBondReset &&
        gHistoryRepair.oldUUID && [peer.identifier isEqual:gHistoryRepair.oldUUID]) {
        MS12ScheduleHistoryCleanBondRetry(self, agent, peer, @"Retrying clean bond for History peripheral after pairing error");
        return;
    }

    MS12ClearHistoryRepair(self, YES);
    %orig;
}

- (void)peripheralConnectionTimeout:(NSTimer *)timer {
    MS12ClearHistoryRepair(self, YES);
    %orig;
}

%end

%end /* group BTSBundleHooks */

static void MS12TryActivateBTSHooks(void) {
    if (gBTSHooksInitialized) return;
    Class cls = objc_getClass("BTSDevicesController");
    if (cls != Nil) {
        gBTSHooksInitialized = YES;
        %init(BTSBundleHooks);
        if (gBundleLoadObserver) {
            [[NSNotificationCenter defaultCenter] removeObserver:gBundleLoadObserver];
            gBundleLoadObserver = nil;
        }
        MS12Log("Preferences", @"Activated v1.0.0 BTSDevicesController hooks (Unpair cleanup + History dedup + Tap-History re-pair + Anti-freeze BLE discovery)");
    }
}

%ctor {
    @autoreleasepool {
        MS12Log("ctor", @"Loaded into Preferences");
        MS12TryActivateBTSHooks();
        if (!gBTSHooksInitialized) {
            gBundleLoadObserver = [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification
                                                                                    object:nil
                                                                                     queue:[NSOperationQueue mainQueue]
                                                                                usingBlock:^(NSNotification * _Nonnull note) {
                MS12TryActivateBTSHooks();
            }];
        }
    }
}
