#ifndef MS12_IOHID_H
#define MS12_IOHID_H

#import <CoreFoundation/CoreFoundation.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef int32_t  IOReturn;
typedef uint32_t IOOptionBits;
typedef uint32_t mach_port_t;
typedef mach_port_t io_object_t;
typedef io_object_t io_registry_entry_t;
typedef io_registry_entry_t io_service_t;

#define kIOReturnSuccess 0
#define kIOHIDOptionsTypeNone 0
#define kIOHIDOptionsTypeSeizeDevice 1

enum {
    kHIDPage_GenericDesktop = 0x01,
    kHIDPage_Button         = 0x09,
    kHIDPage_Consumer       = 0x0C,
    kHIDPage_Digitizer      = 0x0D,

    kHIDUsage_GD_Pointer    = 0x01,
    kHIDUsage_GD_Mouse      = 0x02,
    kHIDUsage_GD_Joystick   = 0x04,
    kHIDUsage_GD_GamePad    = 0x05,
    kHIDUsage_GD_Keyboard   = 0x06,
    kHIDUsage_GD_X          = 0x30,
    kHIDUsage_GD_Y          = 0x31,
    kHIDUsage_GD_Wheel      = 0x38,

    kHIDUsage_Csmr_ACPan    = 0x0238,
};

typedef struct __IOHIDManager    *IOHIDManagerRef;
typedef struct __IOHIDDevice     *IOHIDDeviceRef;
typedef struct __IOHIDElement    *IOHIDElementRef;
typedef struct __IOHIDValue      *IOHIDValueRef;
typedef struct __IOHIDUserDevice *IOHIDUserDeviceRef;

typedef void (*IOHIDDeviceCallback)(void *context, IOReturn result, void *sender, IOHIDDeviceRef device);
typedef void (*IOHIDValueCallback)(void *context, IOReturn result, void *sender, IOHIDValueRef value);

IOHIDManagerRef IOHIDManagerCreate(CFAllocatorRef allocator, IOOptionBits options);
IOReturn IOHIDManagerOpen(IOHIDManagerRef manager, IOOptionBits options);
IOReturn IOHIDManagerClose(IOHIDManagerRef manager, IOOptionBits options);
void IOHIDManagerSetDeviceMatchingMultiple(IOHIDManagerRef manager, CFArrayRef multiple);
void IOHIDManagerSetInputValueMatchingMultiple(IOHIDManagerRef manager, CFArrayRef multiple);
void IOHIDManagerRegisterDeviceMatchingCallback(IOHIDManagerRef manager, IOHIDDeviceCallback callback, void *context);
void IOHIDManagerRegisterDeviceRemovalCallback(IOHIDManagerRef manager, IOHIDDeviceCallback callback, void *context);
void IOHIDManagerRegisterInputValueCallback(IOHIDManagerRef manager, IOHIDValueCallback callback, void *context);
void IOHIDManagerScheduleWithRunLoop(IOHIDManagerRef manager, CFRunLoopRef runLoop, CFStringRef runLoopMode);
CFSetRef IOHIDManagerCopyDevices(IOHIDManagerRef manager);

CFTypeRef    IOHIDDeviceGetProperty(IOHIDDeviceRef device, CFStringRef key);
io_service_t IOHIDDeviceGetService(IOHIDDeviceRef device);
IOReturn     IOHIDDeviceOpen(IOHIDDeviceRef device, IOOptionBits options);
IOReturn     IOHIDDeviceClose(IOHIDDeviceRef device, IOOptionBits options);
void         IOHIDDeviceSetInputValueMatchingMultiple(IOHIDDeviceRef device, CFArrayRef multiple);
void         IOHIDDeviceRegisterInputValueCallback(IOHIDDeviceRef device, IOHIDValueCallback callback, void *context);
void         IOHIDDeviceScheduleWithRunLoop(IOHIDDeviceRef device, CFRunLoopRef runLoop, CFStringRef runLoopMode);
IOReturn     IORegistryEntryGetRegistryEntryID(io_registry_entry_t entry, uint64_t *entryID);

IOHIDElementRef IOHIDValueGetElement(IOHIDValueRef value);
CFIndex IOHIDValueGetIntegerValue(IOHIDValueRef value);
CFIndex IOHIDValueGetLength(IOHIDValueRef value);
uint64_t IOHIDValueGetTimeStamp(IOHIDValueRef value);

uint32_t IOHIDElementGetUsagePage(IOHIDElementRef element);
uint32_t IOHIDElementGetUsage(IOHIDElementRef element);
Boolean  IOHIDElementIsRelative(IOHIDElementRef element);
CFIndex  IOHIDElementGetLogicalMin(IOHIDElementRef element);
CFIndex  IOHIDElementGetLogicalMax(IOHIDElementRef element);

IOHIDUserDeviceRef IOHIDUserDeviceCreate(CFAllocatorRef allocator, CFDictionaryRef properties);
void IOHIDUserDeviceScheduleWithDispatchQueue(IOHIDUserDeviceRef device, dispatch_queue_t queue);
void IOHIDUserDeviceUnscheduleFromDispatchQueue(IOHIDUserDeviceRef device, dispatch_queue_t queue);
IOReturn IOHIDUserDeviceHandleReport(IOHIDUserDeviceRef device, const uint8_t *report, CFIndex reportLength);

#ifdef __cplusplus
}
#endif

#endif /* MS12_IOHID_H */
