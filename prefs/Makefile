ARCHS = arm64
TARGET := iphone:clang:12.4:12.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = MouseSupport12Prefs

MouseSupport12Prefs_FILES = MS12RootListController.m
MouseSupport12Prefs_FRAMEWORKS = UIKit Foundation CoreGraphics
MouseSupport12Prefs_PRIVATE_FRAMEWORKS = Preferences
MouseSupport12Prefs_INSTALL_PATH = /Library/PreferenceBundles
MouseSupport12Prefs_CFLAGS = -fobjc-arc -I../include -Os -mcpu=cyclone -Wno-deprecated-declarations
MouseSupport12Prefs_LDFLAGS = -Wl,-dead_strip

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/MouseSupport12.plist$(ECHO_END)
