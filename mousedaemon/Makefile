ARCHS = arm64
TARGET := iphone:clang:12.4:12.0

include $(THEOS)/makefiles/common.mk

TOOL_NAME = mousedaemon

mousedaemon_FILES = main.m
mousedaemon_CFLAGS = -fobjc-arc -I../include -O2 -mcpu=cyclone -Wno-deprecated-declarations
mousedaemon_LDFLAGS = -Wl,-dead_strip
mousedaemon_FRAMEWORKS = Foundation CoreFoundation IOKit
mousedaemon_CODESIGN_FLAGS = -Sentitlements.plist
mousedaemon_INSTALL_PATH = /usr/local/bin

include $(THEOS_MAKE_PATH)/tool.mk
