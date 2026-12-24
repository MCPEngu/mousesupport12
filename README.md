# MouseSupport12

[![CI](https://github.com/MCPEngu/mousesupport12/actions/workflows/ci.yml/badge.svg)](https://github.com/MCPEngu/mousesupport12/actions/workflows/ci.yml)
[![Release](https://github.com/MCPEngu/mousesupport12/actions/workflows/release.yml/badge.svg)](https://github.com/MCPEngu/mousesupport12/releases/latest)
[![Repo](https://img.shields.io/badge/Sileo%20%2F%20Cydia-mcpengu1.bond%2Frepo-2563eb)](https://mcpengu1.bond/repo/)
[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/F0F62BEUFD)

Bluetooth LE, Classic Bluetooth, and Mouse support for jailbroken iOS 12 devices, with a touch and drag synthesis, inertial wheel scrolling, screen-edge gestures, and Bluetooth audio coexistence.

iOS 12 shipped before Apple's iPadOS 13.4 pointer stack. Stock `bluetoothd` rejects Classic Bluetooth mice, aborts BLE 5.x HOGP (`0x1812`) pairing when `BTLEServer` has no XPC pairing agent, and preempts BLE HID packets during Classic audio or multi-device load on Broadcom `BCM43342`. MouseSupport12 patches those daemons and adds a low-latency input and rendering pipeline.

Package: `com.mcpengu.mousesupport12` (`v1.0.0`, `arm64`, iOS `12.0` to `12.5.9`). Tested on iPad Air 1st Gen (`iPad4,1`, iOS `12.5.7` `16H81`, Chimera + Procursus + `libhooker`).

## What it does

- **Fixes BLE and Classic HID pairing**: Hooks `bluetoothd`, `BTLEServer`, and `Preferences` so Classic mice and composite keyboards stay connected, BLE Just Works mice pair in under `50ms`, keyboards still show PIN/passkey alerts, and Settings repairs History entries when a BLE mouse rotates its Static Random MAC.
- **Maintains Bluetooth audio coexistence**: Suppresses Classic high-priority preemption on `BCM43342`, enforces 1:2 harmonic BLE connection intervals (`7.5ms` pointer, `15.0ms` keyboard, `30ms` to `45ms` for 3rd+ non-HID links), throttles background BLE scans, and elevates HID and CoreBluetooth queues to fixed-priority `SCHED_RR 58`.
- **Captures multi-transport mice**: Runs `mousedaemon` (`Nice -20`, `SCHED_RR 58`) over `IOKit` `IOHIDManager` to read BLE, Classic BT, and mice, deduplicating composite devices by `IORegistryEntryID` and filtering out 1,300+ unused consumer/keyboard elements.
- **Renders an orientation-aware cursor**: Draws a Classic Arrow or iPadOS Touch Circle sprite on a dedicated `SCHED_RR 59` `SpringBoard` render thread using a demand-driven `CADisplayLink` that pauses after 8 idle frames (`~133ms`), plus auto-hide on idle or physical screen touch.
- **Synthesizes native touch and gestures**: Converts pointer input into hardware-normalized `IOHIDEvent` digitizer streams with a `6.5pt` Click Stabilizer, `22ms` minimum tap hold, VSync-phased 60Hz inertial wheel scrolling, screen-edge swipes, and live-reloading Settings (`Settings -> MouseSupport12`).

## Requirements and limitations

- **Target device**: Jailbroken `arm64` iOS `12.0` to `12.5.9` with `mobilesubstrate` (or `libhooker`) and `preferenceloader`. Verified on `iPad4,1` running iOS `12.5.7` (`16H81`) with Chimera and Procursus.
- **Build toolchain**: Theos (`$THEOS`), `iPhoneOS12.4.sdk`, and an `arm64` iOS `clang` toolchain (configured in [Makefile](Makefile)).
- **Cross-version `bluetoothd` resolution**: [src/BluetoothDaemonFix.x](src/BluetoothDaemonFix.x) uses a verified `LC_UUID` fast path for iOS `12.5.7` (`16H81`) with exact `MS12VerifyInsn` checks, and falls back to the dynamic ARM64 string-xref and call-graph resolver in [include/MS12BTResolver.h](include/MS12BTResolver.h) for other iOS `12.0` to `12.5.9` (`arm64`) builds, safely skipping any hook that fails prologue validation.
- **Digitizer synthesis only**: Clicks, drags, and wheel scrolls emit touchscreen digitizer `IOHIDEvent` packets rather than iPadOS 13.4+ `UIPointerInteraction` events. Apps do not receive hover states or desktop-style right-click context menus.
- **Unsupported environments**: Stock (non-jailbroken) iOS, `arm64e` / iOS 13+, and rootless jailbreaks without path repackaging.

## Build and install

### Option 1: Install from Sileo, Cydia, or Zebra (Recommended)

Add the APT repository to your package manager (or open [mcpengu1.bond/repo](https://mcpengu1.bond/repo/) on your device for one-tap add buttons):

```text
https://mcpengu1.bond/repo
```

1. Open **Sileo**, **Cydia**, or **Zebra** and add `https://mcpengu1.bond/repo` as a source.
2. Search for **MouseSupport12** (`com.mcpengu.mousesupport12`) and install it.
3. Restart `SpringBoard` (`sbreload`) when prompted, and wait at least 8 seconds for `MS12CursorWindow` to initialize.

### Option 2: Install from GitHub Releases

Download the latest `.deb` from [GitHub Releases](https://github.com/MCPEngu/mousesupport12/releases/latest) then copying into the device and install it using dpkg or file manager.

### Option 3: Build from source

Clone the repository and build the Debian package on Linux or macOS with Theos:

```bash
git clone https://github.com/MCPEngu/mousesupport12.git
cd mousesupport12
export THEOS="${THEOS:-$HOME/theos}"
export PATH="$THEOS/bin:$HOME/.local/bin:$PATH"
make clean && make package FINALPACKAGE=1
```

This outputs `packages/com.mcpengu.mousesupport12_1.0.0_iphoneos-arm.deb`.

Copy the `.deb` to the device, install it using dpkg or file manager, and reload `SpringBoard`

Wait at least 8 seconds after `sbreload` for `SpringBoard` to finish launching and attach `MS12CursorWindow`.

On upgrades, [layout/DEBIAN/postinst](layout/DEBIAN/postinst) intentionally leaves `bluetoothd` and `BTLEServer` running so active Bluetooth connections stay up. If your upgrade changes [src/BluetoothDaemonFix.x](src/BluetoothDaemonFix.x) or [src/BTLEServerFix.x](src/BTLEServerFix.x), restart those daemons manually:

```bash
killall -9 BTLEServer bluetoothd
```

Verify the install from the device (wait >=8s after `sbreload`):

```bash
/usr/local/bin/ms12ctl status && /usr/local/bin/ms12ctl test-hid
```

Expected output looks like:

```text
=== MouseSupport12 Status ===
Active HID Input Services (3 total, filtering Mice/Keyboards/Digitizers):
  [TOUCHSCREEN] id=0x1000003a2 name="AppleEmbeddedTouchscreen" transport="BuiltIn"
...
Creating virtual BLE HID Mouse via IOHIDUserDeviceCreate...
Moving virtual BLE mouse in a smooth circle...
Sending wheel scroll ticks...
Virtual BLE HID Mouse test completed cleanly.
```

Runtime logs go to `/var/tmp/ms12.log` and `/var/log/mousedaemon.log`, and crash reports (expected empty) land in `/var/mobile/Library/Logs/CrashReporter/`.

## Usage and configuration

### Default mouse controls and edge gestures

| Input | Default behavior | Notes |
| --- | --- | --- |
| Left Click | Tap, hold, text selection, drag | `6.5pt` Click Stabilizer deadzone + `22ms` min tap hold |
| Right Click | Home Button | Emits Consumer `0x0C/0x40` HID event |
| Middle (Wheel) Click | App Switcher | Toggles `SBMainSwitcherViewController` |
| Side Button 4 (Back) | Back Swipe | Left-edge `fromEdgeTip` navigation swipe |
| Side Button 5 (Forward) | Control Center | Toggles `SBControlCenterController` |
| Scroll Wheel / AC Pan | Vertical & horizontal inertial scroll | VSync-phased 60Hz pan, lifts at `<3.5pt` for native glide |
| Bottom-edge Left drag up | Dock, App Switcher, or Home | Start within `24pt` bezel (`>=32pt` or hold `>=75pt` Dock/Switcher, `>=130pt` Home) |
| Top-right Left drag down | Control Center | Start within `18pt` top bezel, `>=70%` width, drag `>=48pt` |
| Top-center Left drag down | Notification Center | Start within `18pt` top bezel, `<70%` width, drag `>=58pt` |

### Settings (`Settings -> MouseSupport12`)

Preferences are stored in `/var/mobile/Library/Preferences/com.mcpengu.mousesupport12.plist` and apply immediately without a respring via Darwin notification `com.mcpengu.mousesupport12/ReloadPrefs`.

| Key | Default | Range / Options | Effect |
| --- | --- | --- | --- |
| `enabled` | `true` | `true` / `false` | Master toggle for cursor and touch synthesis |
| `pointerSpeed` | `2.0` | `0.5` to `4.5` | Base cursor speed multiplier |
| `pointerAccel` | `0.85` | `0.0` to `2.0` | Velocity-based pointer acceleration |
| `smoothMovement` | `true` | `true` / `false` | Low-speed micro-jitter attenuation |
| `clickStabilizer` | `true` | `true` / `false` | `6.5pt` drag deadzone and `22ms` tap hold |
| `cursorStyle` | `0` | `0` (Arrow), `1` (Circle) | Classic Pointer Arrow or iPadOS Touch Circle |
| `cursorScale` | `1.0` | `0.7` to `2.2` | Cursor sprite scale multiplier |
| `autoHideOnIdle` | `true` | `true` / `false` | Hide cursor after idle timeout |
| `autoHideSeconds` | `12.0` | `3.0` to `60.0` | Idle timeout in seconds |
| `hideOnScreenTouch` | `true` | `true` / `false` | Hide cursor when a physical finger touches the screen |
| `scrollSpeed` | `1.35` | `0.5` to `3.0` | Wheel scroll distance multiplier |
| `naturalScroll` | `false` | `true` / `false` | Invert vertical and horizontal scroll direction |
| `edgeGestures` | `true` | `true` / `false` | Enable bottom and top screen-edge mouse swipes |
| `rightClickAction` | `1` | `0..6` | Remappable button action (default: Home Button) |
| `middleClickAction` | `2` | `0..6` | Remappable button action (default: App Switcher) |
| `sideBackAction` | `3` | `0..6` | Remappable button action (default: Back Swipe) |
| `sideForwardAction` | `4` | `0..6` | Remappable button action (default: Control Center) |

Button action values (`0..6` in [include/MS12Prefs.h](include/MS12Prefs.h)): `0` None, `1` Home Button, `2` App Switcher, `3` Back Swipe, `4` Control Center, `5` Notification Center, `6` Lock Screen.

### CLI tool (`/usr/local/bin/ms12ctl`)

```bash
# Diagnostics and virtual HID verification
/usr/local/bin/ms12ctl status                  # List HID services, Classic cache, and LE paired DB
/usr/local/bin/ms12ctl test-hid                # Run virtual BLE mouse circle + wheel test

# Bluetooth scanning, pairing, and cache cleanup
/usr/local/bin/ms12ctl bt-scan 6               # Scan named/HID BLE peripherals for 6s (add --all for unnamed)
/usr/local/bin/ms12ctl bt-connect <uuid> 15    # Initiate pending BLE connection and read 2A4B Report Map
/usr/local/bin/ms12ctl bt-clean                # Remove broken LinkKey=0 Classic BT entries

# Direct pointer injection and UI capture 
/usr/local/bin/ms12ctl move 40 -20             # Relative cursor move
/usr/local/bin/ms12ctl abs 0.5 0.5             # Normalized portrait move (0..1)
/usr/local/bin/ms12ctl click left              # Click: left | right | middle | back
/usr/local/bin/ms12ctl scroll -3               # Scroll wheel (+up / -down)
/usr/local/bin/ms12ctl screenshot /var/tmp/ms12_screen.png
```

## Architecture

MouseSupport12 splits Bluetooth fixes, HID capture, touch synthesis, cursor rendering, and preferences across five processes so `SpringBoard` stays responsive and Bluetooth links survive UI reloads.

```mermaid
flowchart LR
    HW["BLE / Classic / USB Mice & Audio"] -->|"HCI / GATT / L2CAP"| BT["bluetoothd (MouseSupport12BT, 58R)"]
    BT <-->|"XPC + AudioCoexChanged"| BTLE["BTLEServer (MouseSupport12BTLE, 58R)"]
    PREFS["Preferences (MouseSupport12PrefsBT + Bundle)"] -->|"Scan / History Repair"| BT
    PREFS -->|"ReloadPrefs / CenterCursor"| SB

    HW -->|"IOKit HID Reports"| MD["mousedaemon (Nice -20, 58R)"]
    MD -->|"AF_UNIX /var/tmp/ms12_input.sock (UDP 41212 fallback)"| SB_IN["SpringBoard _inputQueue (58R)"]
    CTL["ms12ctl CLI"] -->|"UDP 127.0.0.1:41212"| SB_IN

    SB_IN -->|"IOHIDEvent (Built-in SenderID)"| BK["backboardd & Apps"]
    SB_IN -->|"Atomic Cursor State + Wake"| SB_REN["SpringBoard Render Thread (59R, CADisplayLink)"]
    SB_REN -->|"CATransaction LowLatency"| WIN["MS12CursorWindow"]
    TOUCH["Built-in Touchscreen"] -->|"Monitor Queue"| SB["SpringBoard (MouseSupport12)"]
    SB -->|"ScreenDidWake"| BTLE
```

### Component map

| Binary / Bundle | Target Process | Source | Responsibility |
| --- | --- | --- | --- |
| `MouseSupport12BT.dylib` | `bluetoothd` | [src/BluetoothDaemonFix.x](src/BluetoothDaemonFix.x) | 17 arm64 hooks: Classic HID, orphan BLE pairing, inquiry coex, A2DP/SCO & 3+ device airtime scheduling, 58R CB/XPC queues |
| `MouseSupport12BTLE.dylib` | `BTLEServer` | [src/BTLEServerFix.x](src/BTLEServerFix.x) | Report Map role parsing, 1:2 harmonic connection params, blacklist/strike suppression, unencrypted HOGP fallback, wake recovery |
| `MouseSupport12PrefsBT.dylib` | `Preferences` | [src/PreferencesBTFix.xm](src/PreferencesBTFix.xm) | Active BLE scan broadening, per-UUID dedup (prevents 100+ adv/s UI freeze), beacon filtering, History MAC-rotation repair |
| `mousedaemon` | `LaunchDaemon` | [mousedaemon/main.m](mousedaemon/main.m) | `IOHIDManager` capture, `IORegistryEntryID` dedup, device seize, 128-slot element cache, runloop coalescing, `AF_UNIX` / UDP send |
| `MouseSupport12.dylib` | `SpringBoard` | [src/SpringBoardCursor.x](src/SpringBoardCursor.x) | Packet ingest, Click Stabilizer, 60Hz inertial scroll, edge gestures, `59R` `CADisplayLink` cursor renderer, touch monitor |
| `MouseSupport12Prefs.bundle` | `Preferences` | [prefs/MS12RootListController.m](prefs/MS12RootListController.m) | Settings UI ([prefs/Resources/Root.plist](prefs/Resources/Root.plist)) with 120ms slider debounce and live Darwin notifications |
| `ms12ctl` | CLI | [ms12ctl/main.m](ms12ctl/main.m) | Status inspector, virtual HID mouse test, BLE scan/connect, Classic cache cleaner, UDP packet injector, screenshot capture |

### Data flow and real-time threading

1. **Pairing and Settings discovery**: [src/PreferencesBTFix.xm](src/PreferencesBTFix.xm) widens `BTSDevicesController` BLE scans to `nil` service UUIDs with `AllowDuplicatesKey`, deduplicating per-UUID advertisements before `UITableView` updates so high-rate pairing beacons do not lock the A7 main thread. In `bluetoothd`, `LeScanRequest::canDeliverWhilePaused` lets BLE ads through during `0x20` Classic inquiry pauses, `LeServer::hasPairingAgentForDevice` and `dispatchPairingRequest` auto-accept Just Works (`pairingType == 0, passkey == 0`) mice while routing keyboard passkeys to `UIAlertManager`, and `HidService` accepts all `0x0500` peripherals and tolerates `SET_PROTOCOL` rejections.
2. **Broadcom `BCM43342` coexistence**: `BTLEServer` parses the HID Report Map once and tags `desiredConnectionParameters` with a timeout marker (`5020ms` pointer, `5040ms` keyboard). `bluetoothd` strips the marker back to `5000ms`, records the handle role, and enforces 1:2 harmonic connection parameters (`7.5ms` pointer, `15.0ms` keyboard, `30ms` to `45ms` for 3rd+ non-HID LE links, or `15.0ms` pointer during active SCO). `bluetoothd` also suppresses Classic `BTDriver::writeHiPrioConn` `high=1` preemption when LE links are active, exits tight Classic ACL sniff (`<=160` slots) during LE connect, adjusts `OLYMPIC_SET_MAX_TXRX_PAIRS`, throttles background/observer scans, and broadcasts `com.mcpengu.mousesupport12/AudioCoexChanged` (`A2DP`, `SCO`, `MULTI3`) to `BTLEServer`.
3. **HID capture to IPC**: `mousedaemon` ([layout/Library/LaunchDaemons/com.mcpengu.mousedaemon.plist](layout/Library/LaunchDaemons/com.mcpengu.mousedaemon.plist)) clears Darwin background throttling, promotes itself to `SCHED_RR 58` via [include/MS12Sched.h](include/MS12Sched.h), deduplicates `IOHIDDeviceRef` matches by `IORegistryEntryID`, seizes non-keyboard pointing devices, filters callbacks to `X`, `Y`, `Wheel`, `ACPan`, and `Buttons 1..8`, coalesces motion per `CFRunLoop` turn (while flushing button transitions immediately), and sends 28-byte `MS12Packet` frames ([include/MS12Protocol.h](include/MS12Protocol.h)) over `/var/tmp/ms12_input.sock` (`AF_UNIX`), falling back to `127.0.0.1:41212`.
4. **Touch synthesis and rendering**: Inside `SpringBoard`, `_inputQueue` (`SCHED_RR 58`) drains packets, integrates relative motion for the current interface orientation, enforces the `6.5pt` / `22ms` Click Stabilizer, drives an on-demand VSync-phased 60Hz scroll timer with alternating-finger (`fingerId 2 <-> 4`) runway resets, and dispatches `IOHIDEvent` digitizer events stamped with the built-in touchscreen `SenderID`. Cursor drawing runs on a separate `NSThread` (`SCHED_RR 59`) with `CADisplayLink`, `CATransaction setLowLatency:YES`, and `CAContext.commitPriority = 1000`, pausing after 8 idle frames. A separate `_touchMonitorQueue` watches physical digitizer events, ignores synthetic timestamps via a 128-slot ring buffer, and hides the cursor when a finger touches the glass.

<details>
<summary>Verified iOS 12.5.7 (16H81) arm64 bluetoothd hook table (17 hooks in src/BluetoothDaemonFix.x)</summary>

| Offset (`+`) | Symbol / Function | Role |
| --- | --- | --- |
| `0x2b0d94` | `HidService::isDeviceSupported` | Enable Classic BT mice (`0x0580`), combos (`0x05C0`), gamepads (`26`) |
| `0x2ae924` | `HidService::onConnectedSetProtocol` | Fall back cleanly to Report Protocol on `SET_PROTOCOL` error |
| `0x372644` | `LeServer::hasPairingAgentForDevice` | Allow orphan `BTLEServer` SMP pairing requests |
| `0x3726f4` | `LeServer::dispatchPairingRequest` | Auto-accept Just Works (`type=0`), route PIN/Passkey to `UIAlertManager` |
| `0x352a0c` | `LeScanRequest::canDeliverWhilePaused` | Deliver nil-UUID BLE ads during `0x20` Classic inquiry pause |
| `0x1aa000` | `BTDriver::setA2dpAclSimultaneous` | Track A2DP state and sync `AudioCoexChanged` |
| `0x010654` | `Adp::setStreaming` | Track A2DP streaming transitions with 1.8s off-debounce |
| `0x1ac3c4` | `BTDriver::writeHiPrioConn` | Suppress Classic `high=1` preemption when BLE links are active |
| `0x0b9efc` | `HCI_ModeChange_Handler` | Exit tight Classic ACL sniff (`<=160` slots) during LE connect |
| `0x125780` | `OI_LE_Connect` | Tune LE create params (`maxCE <= 4`, `intMs >= 30`) under ACL/sniff |
| `0x125e68` | `OI_LE_AutoConnect` | Apply coex LE create tuning to background auto-connect |
| `0x126954` | `ClassicSynchronousConfigChanged` | Relax LE links when SCO voice/mic audio starts |
| `0x1275ac` | `LE_MasterUpdateConnectionParams` | Enforce role-tagged harmonic intervals and reject redundant L2CAP storms |
| `0x33b9e4` | `LeConnectionManager::getAutoConnectScanParams` | Cap background auto-connect scan duty during pointer/audio coex |
| `0x34e2d0` | `LeObserver::getScanParameters` | Throttle passive and active BLE observer scan windows |
| `0x24a824` | `init_coreBluetooth_queue` | Elevate `com.apple.bluetooth.coreBluetooth` queue to `SCHED_RR 58` |
| `0x0152a4` | `AttSession::AttSession` | Elevate `BTLEServer` `le.att.xpc` session queues to `SCHED_RR 58` |

</details>

## Troubleshooting

- **Bluetooth fixes did not apply after upgrading**: `postinst` skips restarting `bluetoothd` and `BTLEServer` during upgrades (`$2` non-empty). Run `killall -9 BTLEServer bluetoothd` over SSH and reconnect your device.
- **No cursor right after `sbreload`**: `SpringBoard` takes 6 to 7 seconds to finish `applicationDidFinishLaunching:` and initialize `MS12CursorWindow`. Wait at least 8 seconds, then check `/usr/local/bin/ms12ctl status`, `/var/tmp/ms12.log`, and `/var/log/mousedaemon.log`.
- **Classic BT mouse or keyboard stays stuck in History**: Run `/usr/local/bin/ms12ctl bt-clean` to remove broken `LinkKey=0` entries from `com.apple.MobileBluetooth.devices.plist`.
- **Duplicate BLE entries or History tap fails after MAC rotation**: Run `/usr/local/bin/ms12ctl status` to check for `[DUPLICATE]` rows in the LE paired database, or tap the saved entry in Settings -> Bluetooth while the mouse is in pairing mode so `PreferencesBTFix` switches to the live peripheral.
- **`bluetoothd` log shows `Skipping ... insn ... != expected ...`**: The device is not running iOS `12.5.7` (`16H81`) `arm64`. `MS12VerifyInsn` skipped mismatched offsets to keep `bluetoothd` from crashing.

## Repository layout

- [src/](src): Substrate/libhooker tweaks for `SpringBoard`, `bluetoothd`, `BTLEServer`, and `Preferences`
- [include/](include): Shared headers for IPC packets (`MS12Protocol.h`), preferences (`MS12Prefs.h`), scheduling (`MS12Sched.h`), IOKit (`MS12IOHID.h`), and logging (`MS12Internal.h`)
- [mousedaemon/](mousedaemon): Root `LaunchDaemon` HID reader
- [ms12ctl/](ms12ctl): Diagnostics and packet injection CLI
- [prefs/](prefs): `PreferenceLoader` bundle (`MouseSupport12Prefs`)
- [layout/](layout): Debian packaging scripts (`postinst`, `prerm`) and `LaunchDaemon` plist

When filing an issue, follow [.github/ISSUE_TEMPLATE/bug_report.md](.github/ISSUE_TEMPLATE/bug_report.md).

## Support

If MouseSupport12 is useful to you, you can support development on [Ko-fi](https://ko-fi.com/F0F62BEUFD).

## License

MouseSupport12 is licensed under the [GNU General Public License v3.0](LICENSE).
