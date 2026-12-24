ARCHS = arm64
TARGET := iphone:clang:12.4:12.0
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = MouseSupport12 MouseSupport12BT MouseSupport12BTLE MouseSupport12PrefsBT

MouseSupport12_FILES = src/SpringBoardCursor.x
MouseSupport12_CFLAGS = -fobjc-arc -Iinclude -O2 -mcpu=cyclone -Wno-deprecated-declarations -Wno-unused-function
MouseSupport12_LDFLAGS = -Wl,-dead_strip
MouseSupport12_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore IOKit

MouseSupport12BT_FILES = src/BluetoothDaemonFix.x
MouseSupport12BT_CFLAGS = -fobjc-arc -Iinclude -Os -mcpu=cyclone -Wno-deprecated-declarations -Wno-unused-function
MouseSupport12BT_LDFLAGS = -Wl,-dead_strip
MouseSupport12BT_FRAMEWORKS = Foundation

MouseSupport12BTLE_FILES = src/BTLEServerFix.x
MouseSupport12BTLE_CFLAGS = -fobjc-arc -Iinclude -Os -mcpu=cyclone -Wno-deprecated-declarations -Wno-unused-function
MouseSupport12BTLE_LDFLAGS = -Wl,-dead_strip
MouseSupport12BTLE_FRAMEWORKS = Foundation CoreBluetooth

MouseSupport12PrefsBT_FILES = src/PreferencesBTFix.xm
MouseSupport12PrefsBT_CFLAGS = -fobjc-arc -Iinclude -Os -mcpu=cyclone -Wno-deprecated-declarations -Wno-unused-function
MouseSupport12PrefsBT_LDFLAGS = -Wl,-dead_strip
MouseSupport12PrefsBT_FRAMEWORKS = Foundation CoreBluetooth

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += mousedaemon ms12ctl prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
