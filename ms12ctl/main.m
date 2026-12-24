#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <math.h>
#include <sqlite3.h>
#import "MS12Protocol.h"
#import "MS12IOHID.h"

typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient     *IOHIDServiceClientRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef key);
extern CFTypeRef IOHIDServiceClientGetRegistryID(IOHIDServiceClientRef service);
extern Boolean IOHIDServiceClientConformsTo(IOHIDServiceClientRef service, uint32_t usagePage, uint32_t usage);

/* Standard 4-byte HID Mouse Report Descriptor:
 * Byte 0: Buttons 1..5 (5 bits) + 3-bit pad
 * Byte 1: Relative X (-127..127)
 * Byte 2: Relative Y (-127..127)
 * Byte 3: Relative Wheel (-127..127)
 */
static const uint8_t kVirtualMouseReportDescriptor[] = {
    0x05, 0x01, /* Usage Page (Generic Desktop) */
    0x09, 0x02, /* Usage (Mouse) */
    0xA1, 0x01, /* Collection (Application) */
    0x09, 0x01, /*   Usage (Pointer) */
    0xA1, 0x00, /*   Collection (Physical) */
    0x05, 0x09, /*     Usage Page (Button) */
    0x19, 0x01, /*     Usage Minimum (Button 1) */
    0x29, 0x05, /*     Usage Maximum (Button 5) */
    0x15, 0x00, /*     Logical Minimum (0) */
    0x25, 0x01, /*     Logical Maximum (1) */
    0x95, 0x05, /*     Report Count (5) */
    0x75, 0x01, /*     Report Size (1) */
    0x81, 0x02, /*     Input (Data,Var,Abs) */
    0x95, 0x01, /*     Report Count (1) */
    0x75, 0x03, /*     Report Size (3) */
    0x81, 0x01, /*     Input (Const) */
    0x05, 0x01, /*     Usage Page (Generic Desktop) */
    0x09, 0x30, /*     Usage (X) */
    0x09, 0x31, /*     Usage (Y) */
    0x09, 0x38, /*     Usage (Wheel) */
    0x15, 0x81, /*     Logical Minimum (-127) */
    0x25, 0x7F, /*     Logical Maximum (127) */
    0x75, 0x08, /*     Report Size (8) */
    0x95, 0x03, /*     Report Count (3) */
    0x81, 0x06, /*     Input (Data,Var,Rel) */
    0xC0,       /*   End Collection */
    0xC0        /* End Collection */
};

static void SendDirectPacket(uint32_t flags, float dx, float dy, float wy, float wx, uint32_t buttons) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return;
    struct sockaddr_in dst;
    memset(&dst, 0, sizeof(dst));
    dst.sin_family = AF_INET;
    dst.sin_port = htons(MS12_UDP_PORT);
    dst.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    MS12Packet pkt = { MS12_MAGIC, flags, dx, dy, wy, wx, buttons };
    (void)sendto(fd, &pkt, sizeof(pkt), 0, (struct sockaddr *)&dst, sizeof(dst));
    close(fd);
}

static int CmdStatus(void) {
    printf("=== MouseSupport12 Status ===\n");
    SendDirectPacket(MS12PacketFlagPing, 0, 0, 0, 0, 0);

    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) {
        printf("ERROR: IOHIDEventSystemClientCreate failed\n");
        return 1;
    }

    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    if (services) {
        CFIndex n = CFArrayGetCount(services);
        printf("Active HID Input Services (%ld total, filtering Mice/Keyboards/Digitizers):\n", (long)n);
        for (CFIndex i = 0; i < n; i++) {
            IOHIDServiceClientRef svc = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
            BOOL isMouse = IOHIDServiceClientConformsTo(svc, 0x01, 0x02) || IOHIDServiceClientConformsTo(svc, 0x01, 0x01);
            BOOL isKB    = IOHIDServiceClientConformsTo(svc, 0x01, 0x06);
            BOOL isTouch = IOHIDServiceClientConformsTo(svc, 0x0D, 0x04);
            if (!isMouse && !isKB && !isTouch) continue;

            NSString *prod  = CFBridgingRelease(IOHIDServiceClientCopyProperty(svc, CFSTR("Product")));
            NSString *xport = CFBridgingRelease(IOHIDServiceClientCopyProperty(svc, CFSTR("Transport")));
            NSNumber *regID = (__bridge NSNumber *)IOHIDServiceClientGetRegistryID(svc);
            const char *kind = isMouse ? "MOUSE" : (isKB ? "KEYBOARD" : "TOUCHSCREEN");
            printf("  [%s] id=0x%llx name=\"%s\" transport=\"%s\"\n",
                   kind,
                   [regID unsignedLongLongValue],
                   [prod ?: @"(unnamed)" UTF8String],
                   [xport ?: @"BuiltIn" UTF8String]);
        }
        CFRelease(services);
    }
    CFRelease(client);

    NSDictionary *btPlist = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.apple.MobileBluetooth.devices.plist"];
    if (btPlist.count > 0) {
        printf("\nClassic Bluetooth Known Devices (%lu):\n", (unsigned long)btPlist.count);
        for (NSString *mac in btPlist) {
            NSDictionary *info = btPlist[mac];
            printf("  %s -> name=\"%s\" ServiceHID=%s LinkKey=%s\n",
                   [mac UTF8String],
                   [info[@"Name"] ?: info[@"DefaultName"] ?: @"?" UTF8String],
                   [info[@"ServiceHID"] ?: @"-" UTF8String],
                   [info[@"LinkKey"] description].UTF8String ?: "none");
        }
    }

    NSString *leDbPath = nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *sysGroupRoot = @"/var/containers/Shared/SystemGroup";
    NSArray<NSString *> *groups = [fm contentsOfDirectoryAtPath:sysGroupRoot error:nil];
    for (NSString *grp in groups) {
        NSString *candidate = [[sysGroupRoot stringByAppendingPathComponent:grp]
                               stringByAppendingPathComponent:@"Library/Database/com.apple.MobileBluetooth.ledevices.paired.db"];
        if ([fm fileExistsAtPath:candidate]) {
            leDbPath = candidate;
            break;
        }
    }
    if (!leDbPath) {
        for (NSString *fallback in @[
            @"/var/mobile/Library/MobileBluetooth/com.apple.MobileBluetooth.ledevices.paired.db",
            @"/var/mobile/Library/Preferences/com.apple.MobileBluetooth.ledevices.paired.db"
        ]) {
            if ([fm fileExistsAtPath:fallback]) {
                leDbPath = fallback;
                break;
            }
        }
    }
    sqlite3 *db = NULL;
    if (leDbPath && sqlite3_open_v2([leDbPath fileSystemRepresentation], &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK && db != NULL) {
        sqlite3_stmt *stmt = NULL;
        const char *sql = "SELECT Uuid, Name, Address, ResolvedAddress, Tags FROM PairedDevices;";
        if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK && stmt != NULL) {
            NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
            NSMutableDictionary<NSString *, NSNumber *> *nameCounts = [NSMutableDictionary dictionary];
            while (sqlite3_step(stmt) == SQLITE_ROW) {
                const char *u = (const char *)sqlite3_column_text(stmt, 0);
                const char *n = (const char *)sqlite3_column_text(stmt, 1);
                const char *a = (const char *)sqlite3_column_text(stmt, 2);
                const char *r = (const char *)sqlite3_column_text(stmt, 3);
                const char *t = (const char *)sqlite3_column_text(stmt, 4);
                NSString *uuidS = u ? @(u) : @"?";
                NSString *nameS = n ? @(n) : @"";
                NSString *addrS = a ? @(a) : @"-";
                NSString *resS  = r ? @(r) : @"-";
                NSString *tagS  = t ? @(t) : @"-";
                NSString *norm = [[nameS stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
                if (norm.length > 0) {
                    nameCounts[norm] = @([nameCounts[norm] unsignedIntegerValue] + 1);
                }
                [rows addObject:@{
                    @"uuid": uuidS,
                    @"name": nameS.length > 0 ? nameS : @"(unnamed)",
                    @"norm": norm ?: @"",
                    @"addr": addrS,
                    @"res":  resS,
                    @"tags": tagS,
                }];
            }
            sqlite3_finalize(stmt);

            printf("\nLE Paired Devices (%lu):\n", (unsigned long)rows.count);
            for (NSDictionary *row in rows) {
                NSString *norm = row[@"norm"];
                BOOL isDup = (norm.length > 0 && [nameCounts[norm] unsignedIntegerValue] > 1);
                printf("  %s%s -> name=\"%s\" addr=%s res=%s tags=%s\n",
                       [row[@"uuid"] UTF8String],
                       isDup ? " [DUPLICATE]" : "",
                       [row[@"name"] UTF8String],
                       [row[@"addr"] UTF8String],
                       [row[@"res"] UTF8String],
                       [row[@"tags"] UTF8String]);
            }
        }
        sqlite3_close(db);
    }
    return 0;
}

static int CmdTestHID(void) {
    printf("Creating virtual BLE HID Mouse via IOHIDUserDeviceCreate...\n");
    NSData *desc = [NSData dataWithBytes:kVirtualMouseReportDescriptor length:sizeof(kVirtualMouseReportDescriptor)];
    NSDictionary *props = @{
        @"ReportDescriptor": desc,
        @"Product": @"MS12 Virtual BLE Mouse",
        @"Transport": @"BluetoothLowEnergy",
        @"VendorID": @(0x05AC),
        @"ProductID": @(0x030D),
        @"PrimaryUsagePage": @(0x01),
        @"PrimaryUsage": @(0x02),
    };

    IOHIDUserDeviceRef dev = IOHIDUserDeviceCreate(kCFAllocatorDefault, (__bridge CFDictionaryRef)props);
    if (!dev) {
        printf("ERROR: IOHIDUserDeviceCreate returned NULL (check entitlements)\n");
        return 1;
    }

    dispatch_queue_t q = dispatch_queue_create("com.mcpengu.ms12ctl.hid", DISPATCH_QUEUE_SERIAL);
    IOHIDUserDeviceScheduleWithDispatchQueue(dev, q);
    usleep(350000);

    printf("Moving virtual BLE mouse in a smooth circle...\n");
    for (int i = 0; i < 48; i++) {
        double theta = (2.0 * M_PI * i) / 48.0;
        int8_t dx = (int8_t)lrint(8.0 * cos(theta));
        int8_t dy = (int8_t)lrint(8.0 * sin(theta));
        uint8_t rep[4] = { 0, (uint8_t)dx, (uint8_t)dy, 0 };
        IOHIDUserDeviceHandleReport(dev, rep, sizeof(rep));
        usleep(16000);
    }

    printf("Sending wheel scroll ticks...\n");
    for (int i = 0; i < 4; i++) {
        uint8_t rep[4] = { 0, 0, 0, (uint8_t)(int8_t)-2 };
        IOHIDUserDeviceHandleReport(dev, rep, sizeof(rep));
        usleep(30000);
    }
    usleep(250000);

    IOHIDUserDeviceUnscheduleFromDispatchQueue(dev, q);
    CFRelease(dev);
    printf("Virtual BLE HID Mouse test completed cleanly.\n");
    return 0;
}

@interface MS12BLEScanner : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property (nonatomic, strong) CBCentralManager *cm;
@property (nonatomic, strong) NSMutableDictionary<NSUUID *, NSString *> *seen;
@property (nonatomic, assign) BOOL showAll;
@property (nonatomic, strong) CBPeripheral *targetPeripheral;
@property (nonatomic, assign) BOOL connectedDone;
@end

@implementation MS12BLEScanner
- (instancetype)initWithShowAll:(BOOL)showAll {
    if ((self = [super init])) {
        _showAll = showAll;
        _seen = [NSMutableDictionary dictionary];
        _cm = [[CBCentralManager alloc] initWithDelegate:self queue:dispatch_get_main_queue()];
    }
    return self;
}
- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    printf("CoreBluetooth Central state = %ld\n", (long)central.state);
    if (central.state == CBManagerStatePoweredOn && !_targetPeripheral) {
        [central scanForPeripheralsWithServices:nil
                                        options:@{ CBCentralManagerScanOptionAllowDuplicatesKey: @YES }];
    }
}
- (void)centralManager:(CBCentralManager *)central
 didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary<NSString *,id> *)advertisementData
                  RSSI:(NSNumber *)RSSI {
    NSString *name = peripheral.name.length > 0 ? peripheral.name : advertisementData[CBAdvertisementDataLocalNameKey];
    NSArray *uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey];
    NSNumber *connectable = advertisementData[CBAdvertisementDataIsConnectable];
    if (!_showAll && name.length == 0 && uuids.count == 0) return;

    NSString *label = name.length > 0 ? name : @"(unnamed)";
    NSString *prev = _seen[peripheral.identifier];
    if (prev && ([prev isEqualToString:label] || [label isEqualToString:@"(unnamed)"])) {
        return;
    }
    _seen[peripheral.identifier] = label;
    printf("  [BLE] %s  RSSI=%4d  conn=%d  name=\"%s\"  services=%s\n",
           peripheral.identifier.UUIDString.UTF8String,
           RSSI.intValue,
           connectable ? connectable.intValue : -1,
           label.UTF8String,
           uuids ? [[uuids componentsJoinedByString:@","] UTF8String] : "-");
    fflush(stdout);
}
- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
    printf("Connected to BLE peripheral: %s (\"%s\")! Discovering 0x1812 HID service...\n",
           peripheral.identifier.UUIDString.UTF8String,
           (peripheral.name ?: @"?").UTF8String);
    fflush(stdout);
    peripheral.delegate = self;
    [peripheral discoverServices:@[[CBUUID UUIDWithString:@"1812"], [CBUUID UUIDWithString:@"180A"], [CBUUID UUIDWithString:@"180F"]]];
}
- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)peripheral error:(NSError *)error {
    printf("Failed to connect to %s: %s\n",
           peripheral.identifier.UUIDString.UTF8String,
           error.localizedDescription.UTF8String);
    _connectedDone = YES;
}
- (void)peripheral:(CBPeripheral *)peripheral didDiscoverServices:(NSError *)error {
    printf("Discovered %lu services on \"%s\" (err=%s)\n",
           (unsigned long)peripheral.services.count,
           (peripheral.name ?: @"?").UTF8String,
           error ? error.localizedDescription.UTF8String : "none");
    for (CBService *svc in peripheral.services) {
        printf("  service %s\n", svc.UUID.UUIDString.UTF8String);
        [peripheral discoverCharacteristics:nil forService:svc];
    }
    fflush(stdout);
}
- (void)peripheral:(CBPeripheral *)peripheral didDiscoverCharacteristicsForService:(CBService *)service error:(NSError *)error {
    printf("  service %s has %lu characteristics\n",
           service.UUID.UUIDString.UTF8String,
           (unsigned long)service.characteristics.count);
    for (CBCharacteristic *ch in service.characteristics) {
        if ([ch.UUID.UUIDString caseInsensitiveCompare:@"2A4B"] == NSOrderedSame) {
            printf("  reading Report Map (2A4B) to trigger SMP link encryption / HOGP...\n");
            [peripheral readValueForCharacteristic:ch];
        }
    }
    fflush(stdout);
}
- (void)peripheral:(CBPeripheral *)peripheral didUpdateValueForCharacteristic:(CBCharacteristic *)characteristic error:(NSError *)error {
    printf("  read %s (%lu bytes, err=%s)\n",
           characteristic.UUID.UUIDString.UTF8String,
           (unsigned long)characteristic.value.length,
           error ? error.localizedDescription.UTF8String : "none");
    fflush(stdout);
    if (!error && [characteristic.UUID.UUIDString caseInsensitiveCompare:@"2A4B"] == NSOrderedSame) {
        _connectedDone = YES;
    }
}
@end

static int CmdBTScan(int seconds, BOOL showAll) {
    printf("Scanning for nearby BLE devices for %d seconds (showAll=%s)...\n",
           seconds, showAll ? "YES" : "NO");
    MS12BLEScanner *scanner = [[MS12BLEScanner alloc] initWithShowAll:showAll];
    (void)scanner;
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
    [scanner.cm stopScan];
    printf("Scan finished (%lu BLE peripherals matched).\n", (unsigned long)scanner.seen.count);
    return 0;
}

static int CmdBTConnect(const char *uuidStr, int seconds) {
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:@(uuidStr)];
    if (!uuid) {
        printf("ERROR: Invalid UUID \"%s\"\n", uuidStr);
        return 1;
    }
    MS12BLEScanner *scanner = [[MS12BLEScanner alloc] initWithShowAll:NO];
    /* Wait for PoweredOn */
    NSDate *powerDeadline = [NSDate dateWithTimeIntervalSinceNow:3.0];
    while (scanner.cm.state != CBManagerStatePoweredOn && [powerDeadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    if (scanner.cm.state != CBManagerStatePoweredOn) {
        printf("ERROR: Bluetooth is not powered on (state=%ld)\n", (long)scanner.cm.state);
        return 1;
    }
    NSArray<CBPeripheral *> *peripherals = [scanner.cm retrievePeripheralsWithIdentifiers:@[uuid]];
    if (peripherals.count == 0) {
        printf("ERROR: UUID %s not in CoreBluetooth cache; run bt-scan first.\n", uuidStr);
        return 1;
    }
    CBPeripheral *p = peripherals.firstObject;
    scanner.targetPeripheral = p;
    printf("Initiating pending BLE connection to %s (name=\"%s\", state=%ld) for up to %ds...\n",
           uuid.UUIDString.UTF8String, (p.name ?: @"?").UTF8String, (long)p.state, seconds);
    printf("(Move or click the mouse, or hold its BT pairing button if needed)\n");
    fflush(stdout);

    [scanner.cm connectPeripheral:p options:@{ CBConnectPeripheralOptionNotifyOnConnectionKey: @YES }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!scanner.connectedDone && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
    if (p.state == CBPeripheralStateConnected) {
        printf("SUCCESS: Peripheral \"%s\" is connected! Waiting 2s for BTLEServer HID handoff...\n",
               (p.name ?: @"?").UTF8String);
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.0]];
        return 0;
    }
    [scanner.cm cancelPeripheralConnection:p];
    printf("Timed out waiting for peripheral %s to advertise/connect.\n", uuidStr);
    return 1;
}

static int CmdBTCleanBrokenClassic(void) {
    NSString *path = @"/var/mobile/Library/Preferences/com.apple.MobileBluetooth.devices.plist";
    NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithContentsOfFile:path];
    if (!dict) {
        printf("No Classic BT plist found.\n");
        return 0;
    }
    NSMutableArray *toRemove = [NSMutableArray array];
    for (NSString *mac in dict) {
        NSDictionary *entry = dict[mac];
        id lk = entry[@"LinkKey"];
        /* Remove broken entries where LinkKey is explicitly boolean NO (failed pairing cache) */
        if ([lk isKindOfClass:[NSNumber class]] && ![lk boolValue]) {
            printf("Removing stale unbonded Classic BT entry: %s (%s)\n",
                   mac.UTF8String, [entry[@"Name"] ?: @"?" UTF8String]);
            [toRemove addObject:mac];
        }
    }
    if (toRemove.count > 0) {
        [dict removeObjectsForKeys:toRemove];
        [dict writeToFile:path atomically:YES];
        chown(path.UTF8String, 501, 501);
        chmod(path.UTF8String, 0600);
        printf("Cleaned %lu broken Classic BT entry/entries (preserved mobile:mobile 0600).\n", (unsigned long)toRemove.count);
    } else {
        printf("No broken Classic BT entries found.\n");
    }
    return 0;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (argc < 2 || strcmp(argv[1], "status") == 0) {
            return CmdStatus();
        }
        if (strcmp(argv[1], "test-hid") == 0) {
            return CmdTestHID();
        }
        if (strcmp(argv[1], "bt-scan") == 0) {
            int secs = (argc >= 3 && argv[2][0] != '-') ? atoi(argv[2]) : 5;
            if (secs < 1) secs = 5;
            BOOL showAll = NO;
            for (int i = 2; i < argc; i++) {
                if (strcmp(argv[i], "--all") == 0 || strcmp(argv[i], "-a") == 0) showAll = YES;
            }
            return CmdBTScan(secs, showAll);
        }
        if (strcmp(argv[1], "bt-connect") == 0 && argc >= 3) {
            int secs = (argc >= 4) ? atoi(argv[3]) : 15;
            if (secs < 1) secs = 15;
            return CmdBTConnect(argv[2], secs);
        }
        if (strcmp(argv[1], "bt-clean") == 0) {
            return CmdBTCleanBrokenClassic();
        }
        if (strcmp(argv[1], "move") == 0 && argc >= 4) {
            SendDirectPacket(MS12PacketFlagRelative, atof(argv[2]), atof(argv[3]), 0, 0, 0);
            return 0;
        }
        if (strcmp(argv[1], "abs") == 0 && argc >= 4) {
            SendDirectPacket(MS12PacketFlagAbsolute, atof(argv[2]), atof(argv[3]), 0, 0, 0);
            return 0;
        }
        if (strcmp(argv[1], "click") == 0) {
            uint32_t btn = (1U << 0);
            if (argc >= 3) {
                if (strcmp(argv[2], "right") == 0) btn = (1U << 1);
                else if (strcmp(argv[2], "middle") == 0) btn = (1U << 2);
                else if (strcmp(argv[2], "back") == 0) btn = (1U << 3);
            }
            SendDirectPacket(MS12PacketFlagRelative, 0, 0, 0, 0, btn);
            usleep(45000);
            SendDirectPacket(MS12PacketFlagRelative, 0, 0, 0, 0, 0);
            return 0;
        }
        if (strcmp(argv[1], "scroll") == 0 && argc >= 3) {
            SendDirectPacket(MS12PacketFlagRelative, 0, 0, atof(argv[2]), 0, 0);
            return 0;
        }
        if (strcmp(argv[1], "screenshot") == 0) {
            const char *outPath = (argc >= 3) ? argv[2] : "/var/tmp/ms12_screen.png";
            unlink("/var/tmp/ms12_screen.png");
            SendDirectPacket(MS12PacketFlagScreenshot, 0, 0, 0, 0, 0);
            for (int i = 0; i < 30; i++) {
                usleep(100000);
                if (access("/var/tmp/ms12_screen.png", R_OK) == 0) {
                    if (strcmp(outPath, "/var/tmp/ms12_screen.png") != 0) {
                        [[NSFileManager defaultManager] removeItemAtPath:@(outPath) error:nil];
                        [[NSFileManager defaultManager] copyItemAtPath:@"/var/tmp/ms12_screen.png" toPath:@(outPath) error:nil];
                    }
                    printf("Saved composited screenshot to %s\n", outPath);
                    return 0;
                }
            }
            printf("Timed out waiting for screenshot\n");
            return 1;
        }

        printf("Usage: ms12ctl [status | test-hid | bt-scan [sec] [--all] | bt-connect <uuid> [sec] | bt-clean | move <dx> <dy> | abs <0..1> <0..1> | click [left|right|middle|back] | scroll <ticks> | screenshot [path]]\n");
        return 1;
    }
}
