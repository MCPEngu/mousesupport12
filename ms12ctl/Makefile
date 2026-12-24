ARCHS = arm64
TARGET := iphone:clang:12.4:12.0

include $(THEOS)/makefiles/common.mk

TOOL_NAME = ms12ctl

ms12ctl_FILES = main.m
ms12ctl_CFLAGS = -fobjc-arc -I../include -Os -mcpu=cyclone -Wno-deprecated-declarations
ms12ctl_LDFLAGS = -Wl,-dead_strip
ms12ctl_LIBRARIES = sqlite3
ms12ctl_FRAMEWORKS = Foundation CoreFoundation IOKit CoreBluetooth
ms12ctl_CODESIGN_FLAGS = -Sentitlements.plist
ms12ctl_INSTALL_PATH = /usr/local/bin

include $(THEOS_MAKE_PATH)/tool.mk
