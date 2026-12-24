#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#include <mach/mach_time.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <errno.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <unistd.h>
#include <math.h>
#include <stdbool.h>
#include <stdatomic.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <pthread.h>
#include <pthread/qos.h>
#import "MS12Protocol.h"
#import "MS12Prefs.h"
#import "MS12Internal.h"
#import "MS12Sched.h"

/* ==========================================================================
 * Verified iOS 12.5.7 ARM64 IOKit HID Event & Service Declarations
 * ========================================================================== */

typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient     *IOHIDServiceClientRef;
typedef struct __IOHIDEvent             *IOHIDEventRef;
typedef double IOHIDFloat;

enum {
    kMS12HIDEventSystemClientTypeMonitor = 1,

    kMS12HIDEventTypeDigitizer = 11,
    kMS12HIDDigitizerTransducerTypeHand = 3,

    kMS12HIDDigitizerEventRange       = (1U << 0),
    kMS12HIDDigitizerEventTouch       = (1U << 1),
    kMS12HIDDigitizerEventPosition    = (1U << 2),
    kMS12HIDDigitizerEventIdentity    = (1U << 5),
    kMS12HIDDigitizerEventAttribute   = (1U << 6),
    kMS12HIDDigitizerEventFromEdgeTip = (1U << 11), /* 0x0800 — verified in backboardd BKDigitizer.mm */

    kMS12HIDEventFieldIsBuiltIn                    = 0x00000,
    kMS12HIDEventFieldDigitizerEventMask           = 0xB0007,
    kMS12HIDEventFieldDigitizerRange               = 0xB0008,
    kMS12HIDEventFieldDigitizerTouch               = 0xB0009,
    kMS12HIDEventFieldDigitizerIsDisplayIntegrated = 0xB0019,
};

#define MS12_SYNTH_TOUCH_TS_RING_SIZE 128

typedef void (*MS12HIDEventCallback)(void *target, void *refcon, IOHIDServiceClientRef sender, IOHIDEventRef event);

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreateWithType(CFAllocatorRef allocator, int type, CFDictionaryRef attributes);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern void IOHIDEventSystemClientSetMatchingMultiple(IOHIDEventSystemClientRef client, CFArrayRef multiple);
extern void IOHIDEventSystemClientRegisterEventCallback(IOHIDEventSystemClientRef client, MS12HIDEventCallback callback, void *target, void *refcon);
extern void IOHIDEventSystemClientUnregisterEventCallback(IOHIDEventSystemClientRef client, MS12HIDEventCallback callback, void *target, void *refcon);
extern void IOHIDEventSystemClientScheduleWithDispatchQueue(IOHIDEventSystemClientRef client, dispatch_queue_t queue);
extern void IOHIDEventSystemClientUnscheduleFromDispatchQueue(IOHIDEventSystemClientRef client, dispatch_queue_t queue);
extern void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef client, IOHIDEventRef event);

extern uint32_t   IOHIDEventGetType(IOHIDEventRef event);
extern uint64_t   IOHIDEventGetTimeStamp(IOHIDEventRef event);
extern CFIndex    IOHIDEventGetIntegerValue(IOHIDEventRef event, uint32_t field);
extern CFArrayRef IOHIDEventGetChildren(IOHIDEventRef event);

extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef key);
extern CFTypeRef IOHIDServiceClientGetRegistryID(IOHIDServiceClientRef service);
extern Boolean IOHIDServiceClientConformsTo(IOHIDServiceClientRef service, uint32_t usagePage, uint32_t usage);

extern IOHIDEventRef IOHIDEventCreateDigitizerEvent(
    CFAllocatorRef allocator,
    uint64_t timeStamp,
    uint32_t transducerType,
    uint32_t index,
    uint32_t identity,
    uint32_t eventMask,
    uint32_t buttonMask,
    IOHIDFloat x,
    IOHIDFloat y,
    IOHIDFloat z,
    IOHIDFloat tipPressure,
    IOHIDFloat barrelPressure,
    uint32_t range,
    uint32_t touch,
    uint32_t options
);

extern IOHIDEventRef IOHIDEventCreateDigitizerFingerEventWithQuality(
    CFAllocatorRef allocator,
    uint64_t timeStamp,
    uint32_t index,
    uint32_t identity,
    uint32_t eventMask,
    IOHIDFloat x,
    IOHIDFloat y,
    IOHIDFloat z,
    IOHIDFloat tipPressure,
    IOHIDFloat twist,
    IOHIDFloat minorRadius,
    IOHIDFloat majorRadius,
    IOHIDFloat quality,
    IOHIDFloat density,
    IOHIDFloat irregularity,
    uint32_t range,
    uint32_t touch,
    uint32_t options
);

extern IOHIDEventRef IOHIDEventCreateKeyboardEvent(
    CFAllocatorRef allocator,
    uint64_t timeStamp,
    uint32_t usagePage,
    uint32_t usage,
    uint32_t down,
    uint32_t flags
);

extern void IOHIDEventAppendEvent(IOHIDEventRef parent, IOHIDEventRef child, uint32_t options);
extern void IOHIDEventSetIntegerValue(IOHIDEventRef event, uint32_t field, CFIndex value);
extern void IOHIDEventSetSenderID(IOHIDEventRef event, uint64_t senderID);
extern UIImage *_UICreateScreenUIImageWithRotation(BOOL rotate);

/* ==========================================================================
 * SpringBoard Private Interfaces (iOS 12.5.7 verified)
 * ========================================================================== */

@interface UIScreen (MS12Private)
- (CGRect)_referenceBounds;
@end

@interface SpringBoard : UIApplication
- (long long)activeInterfaceOrientation;
- (void)_simulateHomeButtonPress;
- (void)_simulateLockButtonPress;
@end

@interface SBMainSwitcherViewController : NSObject
+ (instancetype)sharedInstance;
- (BOOL)toggleSwitcherNoninteractivelyWithSource:(long long)source;
@end

@interface SBControlCenterController : NSObject
+ (instancetype)sharedInstanceIfExists;
@property (readonly, nonatomic, getter=isVisible) BOOL visible;
- (void)presentAnimated:(BOOL)animated;
- (void)dismissAnimated:(BOOL)animated;
@end

@interface SBCoverSheetPresentationManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isVisible;
- (void)setCoverSheetPresented:(BOOL)presented animated:(BOOL)animated withCompletion:(id)completion;
@end

@interface SBFloatingDockController : NSObject
+ (instancetype)sharedInstance;
+ (instancetype)sharedInstanceIfExists;
@property (readonly, nonatomic, getter=isFloatingDockPresented) BOOL floatingDockPresented;
- (void)presentFloatingDockIfDismissedAnimated:(BOOL)animated completionHandler:(id)completion;
- (void)dismissFloatingDockIfPresentedAnimated:(BOOL)animated completionHandler:(id)completion;
@end

@interface SBBacklightController : NSObject
+ (instancetype)sharedInstanceIfExists;
@property (readonly, nonatomic) BOOL screenIsOn;
@property (readonly, nonatomic) BOOL isPendingScreenUnblankAfterCACommit;
@end

@interface SBIdleTimerGlobalCoordinator : NSObject
+ (instancetype)sharedInstanceIfExists;
- (void)resetIdleTimerForReason:(NSString *)reason;
@end

@interface CAContext : NSObject
@property unsigned int commitPriority;
@end

@interface CALayer (MS12Private)
- (CAContext *)context;
@end

@interface CATransaction (MS12Private)
+ (void)setLowLatency:(BOOL)flag;
@end

/* ==========================================================================
 * Passthrough Cursor Window & Pre-Rendered Retina Sprite Pointer View
 * ========================================================================== */

@interface MS12CursorWindow : UIWindow
@end

@implementation MS12CursorWindow

+ (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
- (BOOL)_ignoresHitTest { return YES; }
- (BOOL)_canBecomeKeyWindow { return NO; }
- (BOOL)_shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation { return NO; }
- (void)_updateToInterfaceOrientation:(long long)orientation duration:(double)duration force:(BOOL)force {}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event { return NO; }

@end

static UIImage *MS12RenderCursorSprite(MS12CursorStyle style, BOOL pressed, CGFloat cursorScale, CGFloat screenScale) {
    CGFloat sizePt = ceil(64.0 * cursorScale);
    if (((int)sizePt & 1) != 0) sizePt += 1.0;

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(sizePt, sizePt), NO, screenScale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) {
        UIGraphicsEndImageContext();
        return nil;
    }

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, sizePt * 0.5, sizePt * 0.5);
    CGContextScaleCTM(ctx, cursorScale, cursorScale);
    CGContextTranslateCTM(ctx, -32.0, -32.0);

    if (style == MS12CursorStyleCircle) {
        UIBezierPath *circlePath = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(32.0 - 11.0, 32.0 - 11.0, 22.0, 22.0)];
        circlePath.lineWidth = 1.6;

        CGContextSaveGState(ctx);
        CGColorRef shadowColor = [UIColor colorWithWhite:0.0 alpha:0.42].CGColor;
        CGContextSetShadowWithColor(ctx, CGSizeMake(0.0, 1.0), 2.4, shadowColor);
        CGContextBeginTransparencyLayer(ctx, NULL);

        if (pressed) {
            [[UIColor colorWithRed:0.20 green:0.62 blue:1.0 alpha:0.65] setFill];
        } else {
            [[UIColor colorWithWhite:0.50 alpha:0.52] setFill];
        }
        [circlePath fill];

        [[UIColor colorWithWhite:1.0 alpha:0.90] setStroke];
        [circlePath stroke];

        CGContextEndTransparencyLayer(ctx);
        CGContextRestoreGState(ctx);
    } else {
        if (pressed) {
            UIBezierPath *haloPath = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(32.0 - 13.0, 32.0 - 13.0, 26.0, 26.0)];
            haloPath.lineWidth = 1.3;
            [[UIColor colorWithRed:0.15 green:0.60 blue:1.0 alpha:0.28] setFill];
            [haloPath fill];
            [[UIColor colorWithRed:0.25 green:0.70 blue:1.0 alpha:0.65] setStroke];
            [haloPath stroke];
        }

        UIBezierPath *arrow = [UIBezierPath bezierPath];
        const CGFloat ox = 32.0;
        const CGFloat oy = 32.0;
        [arrow moveToPoint:CGPointMake(ox + 0.0,  oy + 0.0)];
        [arrow addLineToPoint:CGPointMake(ox + 0.0,  oy + 23.5)];
        [arrow addLineToPoint:CGPointMake(ox + 5.3,  oy + 18.3)];
        [arrow addLineToPoint:CGPointMake(ox + 9.2,  oy + 26.6)];
        [arrow addLineToPoint:CGPointMake(ox + 12.4, oy + 25.0)];
        [arrow addLineToPoint:CGPointMake(ox + 8.6,  oy + 16.8)];
        [arrow addLineToPoint:CGPointMake(ox + 16.0, oy + 16.8)];
        [arrow closePath];
        arrow.lineWidth = 1.6;
        arrow.lineJoinStyle = kCGLineJoinRound;

        CGContextSaveGState(ctx);
        CGColorRef shadowColor = [UIColor colorWithWhite:0.0 alpha:0.50].CGColor;
        CGContextSetShadowWithColor(ctx, CGSizeMake(0.5, 1.5), 2.6, shadowColor);
        CGContextBeginTransparencyLayer(ctx, NULL);

        if (pressed) {
            [[UIColor colorWithRed:0.86 green:0.94 blue:1.0 alpha:1.0] setFill];
        } else {
            [[UIColor whiteColor] setFill];
        }
        [arrow fill];

        [[UIColor colorWithWhite:0.08 alpha:0.96] setStroke];
        [arrow stroke];

        CGContextEndTransparencyLayer(ctx);
        CGContextRestoreGState(ctx);
    }

    CGContextRestoreGState(ctx);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

@interface MS12CursorSpritePack : NSObject
@property (nonatomic, assign) MS12CursorStyle style;
@property (nonatomic, strong) UIImage *normalImage;
@property (nonatomic, strong) UIImage *pressedImage;
@property (nonatomic, assign) CGFloat sizePt;
@property (nonatomic, assign) CGFloat screenScale;
@property (nonatomic, assign) CGFloat cursorScale;
+ (instancetype)packWithStyle:(MS12CursorStyle)style cursorScale:(CGFloat)cursorScale screenScale:(CGFloat)screenScale;
@end

@implementation MS12CursorSpritePack

+ (instancetype)packWithStyle:(MS12CursorStyle)style cursorScale:(CGFloat)cursorScale screenScale:(CGFloat)screenScale {
    CGFloat sizePt = ceil(64.0 * cursorScale);
    if (((int)sizePt & 1) != 0) sizePt += 1.0;

    MS12CursorSpritePack *pack = [[MS12CursorSpritePack alloc] init];
    pack.style        = style;
    pack.cursorScale  = cursorScale;
    pack.screenScale  = screenScale;
    pack.sizePt       = sizePt;
    pack.normalImage  = MS12RenderCursorSprite(style, NO, cursorScale, screenScale);
    pack.pressedImage = MS12RenderCursorSprite(style, YES, cursorScale, screenScale);
    return pack;
}

@end

/* ==========================================================================
 * Ultra-Low-Latency Off-Main-Thread Render + Input Controller (v1.2.3)
 * ========================================================================== */

static inline double MS12GetTicksToSec(void) {
    static double gTicksToSec = 0.0;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mach_timebase_info_data_t tb = {0, 0};
        mach_timebase_info(&tb);
        gTicksToSec = ((double)tb.numer / (double)tb.denom) * 1e-9;
    });
    return gTicksToSec;
}

static inline double MS12NowSeconds(void) {
    return (double)mach_absolute_time() * MS12GetTicksToSec();
}

static inline double MS12TicksToSeconds(uint64_t ticks) {
    return (double)ticks * MS12GetTicksToSec();
}

static inline void MS12GetUserPoint(CGFloat cursorX, CGFloat cursorY,
                                    CGFloat screenW, CGFloat screenH,
                                    long long o,
                                    CGFloat *outUX, CGFloat *outUY,
                                    CGFloat *outUW, CGFloat *outUH) {
    switch (o) {
        case UIInterfaceOrientationPortraitUpsideDown:
            *outUX = screenW - cursorX;
            *outUY = screenH - cursorY;
            *outUW = screenW;
            *outUH = screenH;
            break;
        case UIInterfaceOrientationLandscapeRight:
            *outUX = cursorY;
            *outUY = screenW - cursorX;
            *outUW = screenH;
            *outUH = screenW;
            break;
        case UIInterfaceOrientationLandscapeLeft:
            *outUX = screenH - cursorY;
            *outUY = cursorX;
            *outUW = screenH;
            *outUH = screenW;
            break;
        case UIInterfaceOrientationPortrait:
        default:
            *outUX = cursorX;
            *outUY = cursorY;
            *outUW = screenW;
            *outUH = screenH;
            break;
    }
}

static inline void MS12MapUserDelta(CGFloat ux, CGFloat uy, long long o, CGFloat *outDX, CGFloat *outDY) {
    switch (o) {
        case UIInterfaceOrientationPortraitUpsideDown:
            *outDX = -ux;
            *outDY = -uy;
            break;
        case UIInterfaceOrientationLandscapeRight:
            *outDX = -uy;
            *outDY =  ux;
            break;
        case UIInterfaceOrientationLandscapeLeft:
            *outDX =  uy;
            *outDY = -ux;
            break;
        case UIInterfaceOrientationPortrait:
        default:
            *outDX = ux;
            *outDY = uy;
            break;
    }
}

@interface MS12SpringBoardMouseController : NSObject {
    BOOL _started;
    dispatch_queue_t _inputQueue;
    dispatch_queue_t _touchMonitorQueue;

    MS12CursorWindow     *_window;
    CALayer              *_cursorLayer;
    os_unfair_lock        _layerLock;
    MS12CursorSpritePack *_spritePack;

    CGFloat _screenW;     /* Hardware portrait width  (768 on iPad Air) */
    CGFloat _screenH;     /* Hardware portrait height (1024 on iPad Air) */
    CGFloat _screenScale; /* Native display scale (2.0 on iPad Air) */

    /* Shared atomics read by dedicated cursor render thread (and OpenParsecMS12Bridge) */
    _Atomic double    _sharedCursorX;
    _Atomic double    _sharedCursorY;
    _Atomic uint32_t  _sharedButtons;
    _Atomic long long _cachedOrientation;
    _Atomic NSInteger _sharedCursorStyle;
    _Atomic bool      _targetIdleHidden;
    _Atomic bool      _cursorAllowedVisible;
    _Atomic bool      _needsLayerStyleSync;
    _Atomic bool      _needsDisplayLinkRecreate;
    _Atomic double    _lastActivitySec;
    _Atomic bool      _controllerStarted;

    /* Owned exclusively by _inputQueue */
    CGFloat  _cursorX;
    CGFloat  _cursorY;
    uint32_t _buttons;

    /* Primary Touch + Click Stabilizer (Drag Hysteresis + VSync-Spanning Tap) */
    BOOL     _leftTouchActive;
    BOOL     _dragUnlocked;
    BOOL     _leftStartedFromEdge;
    BOOL     _pendingTapUp;
    CGFloat  _pendingTapUpX;
    CGFloat  _pendingTapUpY;
    uint64_t _tapGeneration;
    double   _downTimeSec;
    CGFloat  _downOriginX;
    CGFloat  _downOriginY;
    CGFloat  _touchLastSentX;
    CGFloat  _touchLastSentY;
    double   _lastDragDispatchSec;
    BOOL     _trailingDragScheduled;
    dispatch_source_t _dragTimer;
    int      _pendingCoalescedCount;

    /* Screen-Edge System Gesture Tracking (_inputQueue) */
    NSInteger _edgeSwipeMode; /* 0=none, 1=bottom, 2=topRight, 3=topCenter */
    BOOL      _edgeSwipeTriggered;
    CGFloat   _edgeStartUX;
    CGFloat   _edgeStartUY;
    CGFloat   _edgeCurUX;
    CGFloat   _edgeCurUY;
    double    _edgeLastMoveSec;
    dispatch_source_t _edgeHoldTimer;

    /* Inertial-Preserving 60Hz Scroll Wheel Synthesizer (_inputQueue) */
    BOOL              _scrollTouchActive;
    CGFloat           _scrollCurX;
    CGFloat           _scrollCurY;
    CGFloat           _scrollTargetX;
    CGFloat           _scrollTargetY;
    dispatch_source_t _scrollTimer;

    /* Dedicated Off-Main-Thread Cursor Renderer + Main-Thread Housekeeping */
    NSThread            *_renderThread;
    CFRunLoopRef         _renderRunLoop;
    CFRunLoopSourceRef   _renderWakeSource;
    _Atomic bool         _renderThreadReady;
    CADisplayLink       *_cursorDisplayLink;
    _Atomic bool         _cursorFrameDirty;
    _Atomic bool         _screenIsOff;
    _Atomic bool         _displayLinkRunning;
    _Atomic double       _lastDisplayLinkTickSec;
    _Atomic double       _lastCommitSec;
    BOOL                 _hasLowLatencyTx;
    int                  _idleVSyncFrames;
    BOOL                 _layerCurrentlyHidden;
    long long            _lastRenderOrientation;
    MS12CursorStyle      _lastRenderStyle;
    BOOL                 _lastRenderPressed;
    MS12CursorSpritePack *_lastAppliedPack;
    uintptr_t            _lastAppliedLayerPtr;
    CGFloat              _lastRenderedX;
    CGFloat              _lastRenderedY;
    uint32_t             _lastRenderedBtns;

    BOOL                 _pendingPostWakeRefresh;
    long long            _lastAppliedOrientation;
    double               _lastIdleResetSec;
    double               _lastWakeEventSec;
    double               _lastOffEventSec;
    double               _lastSenderResolveSec;
    Class                _backlightClass;
    Class                _idleCoordinatorClass;
    Class                _switcherClass;
    Class                _controlCenterClass;
    Class                _coverSheetClass;
    Class                _floatingDockClass;
    NSTimer             *_housekeepingTimer;

    /* Live User Preferences */
    BOOL              _prefEnabled;
    CGFloat           _prefPointerSpeed;
    CGFloat           _prefPointerAccel;
    BOOL              _prefSmoothMovement;
    BOOL              _prefClickStabilizer;
    CGFloat           _prefCursorScale;
    MS12CursorStyle   _prefCursorStyle;
    CGFloat           _prefScrollSpeed;
    BOOL              _prefNaturalScroll;
    BOOL              _prefEdgeGestures;
    BOOL              _prefAutoHideOnIdle;
    CGFloat           _prefAutoHideSeconds;
    BOOL              _prefHideOnScreenTouch;
    MS12ButtonAction  _prefRightAction;
    MS12ButtonAction  _prefMiddleAction;
    MS12ButtonAction  _prefSideBackAction;
    MS12ButtonAction  _prefSideForwardAction;

    /* IOHIDEvent Dispatch & Touch Monitor (_inputQueue / _touchMonitorQueue) */
    IOHIDEventSystemClientRef _hidClient;
    uint64_t _multitouchSenderID;
    IOHIDEventSystemClientRef _touchMonitorClient;
    _Atomic bool _realFingerCurrentlyDown;
    _Atomic bool _synthInteractionActive;
    _Atomic bool _monitorShouldHideOnTouch;
    _Atomic uint64_t _synthTouchTS[MS12_SYNTH_TOUCH_TS_RING_SIZE];
    _Atomic uint32_t _synthTouchTSHead;

    /* Loopback UDP Receiver (_inputQueue) */
    int _udpSock;
    dispatch_source_t _udpSource;

    /* AF_UNIX Primary IPC & VSync Pacing */
    int _unixSock;
    dispatch_source_t _unixSource;
    _Atomic uint64_t _localVsyncMachTime;
    _Atomic double   _localVsyncPeriodSec;
    double   _lastMotionSec;
    uint32_t _scrollFingerId;
    BOOL     _scrollRunwayResetPending;
}
+ (instancetype)sharedInstance;
- (void)start;
- (void)ensureStartedAfterLaunch;
- (void)resetWindowAfterLaunch;
- (void)reloadPreferences;
- (void)centerCursor;
- (void)applyOrientationChange:(long long)orientation;
- (void)refreshOrientationFromMainThreadForced:(BOOL)forced;
- (void)onScreenWillTurnOff;
- (void)onScreenWillTurnOn;
- (void)onScreenDidTurnOn;
- (void)onDeferredScreenUnblankDone;
- (BOOL)commitCursorLayerIfDirtyOnRenderThreadNow:(double)nowSec;
- (void)onRenderThreadWakeSignal;
- (BOOL)getVsyncClockNowSec:(double)nowSec outLastVsyncSec:(double *)outSec outPeriodSec:(double *)outPeriod;
- (int64_t)nextScrollDelayNsOnInputQueue;
- (void)scheduleNextScrollTickOnInputQueue;
- (void)drainPacketsFromSocketOnInputQueue:(int)fd;
- (void)handlePacketOnInputQueue:(const MS12Packet *)pkt;
- (void)handleMonitoredHIDEventOnMonitorQueue:(IOHIDEventRef)event;
- (void)scheduleCursorUIUpdate;
@end

static void MS12DarwinPrefsCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[MS12SpringBoardMouseController sharedInstance] reloadPreferences];
}

static void MS12DarwinCenterCallback(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    [[MS12SpringBoardMouseController sharedInstance] centerCursor];
}

static void MS12RenderWakePerform(void *info) {
    [(__bridge MS12SpringBoardMouseController *)info onRenderThreadWakeSignal];
}

static void MS12TouchMonitorCallback(void *target, void *refcon, IOHIDServiceClientRef sender, IOHIDEventRef event) {
    @autoreleasepool {
        MS12SpringBoardMouseController *ctrl = (__bridge MS12SpringBoardMouseController *)target;
        if (ctrl && event) {
            [ctrl handleMonitoredHIDEventOnMonitorQueue:event];
        }
    }
}

@implementation MS12SpringBoardMouseController

+ (instancetype)sharedInstance {
    static MS12SpringBoardMouseController *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[MS12SpringBoardMouseController alloc] init];
    });
    return inst;
}

- (void)ensureHousekeepingTimerOnMainThread {
    if (!_housekeepingTimer) {
        _housekeepingTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                              target:self
                                                            selector:@selector(onHousekeepingTimer:)
                                                            userInfo:nil
                                                             repeats:YES];
        _housekeepingTimer.tolerance = 0.25;
    }
}

- (void)stopHousekeepingTimerOnMainThread {
    if (_housekeepingTimer) {
        [_housekeepingTimer invalidate];
        _housekeepingTimer = nil;
    }
}

- (void)reloadPreferences {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:MS12_PREFS_PLIST_PATH] ?: @{};

    BOOL enabled             = prefs[@"enabled"]          ? [prefs[@"enabled"] boolValue]          : YES;
    CGFloat pointerSpeed     = prefs[@"pointerSpeed"]     ? [prefs[@"pointerSpeed"] doubleValue]   : 2.0;
    CGFloat pointerAccel     = prefs[@"pointerAccel"]     ? [prefs[@"pointerAccel"] doubleValue]   : 0.85;
    BOOL smoothMovement      = prefs[@"smoothMovement"]   ? [prefs[@"smoothMovement"] boolValue]   : YES;
    BOOL clickStabilizer     = prefs[@"clickStabilizer"]  ? [prefs[@"clickStabilizer"] boolValue]  : YES;
    CGFloat cursorScale      = prefs[@"cursorScale"]      ? [prefs[@"cursorScale"] doubleValue]    : 1.0;
    MS12CursorStyle style    = prefs[@"cursorStyle"]      ? (MS12CursorStyle)[prefs[@"cursorStyle"] integerValue] : MS12CursorStyleArrow;
    CGFloat scrollSpeed      = prefs[@"scrollSpeed"]      ? [prefs[@"scrollSpeed"] doubleValue]    : 1.35;
    BOOL naturalScroll       = prefs[@"naturalScroll"]     ? [prefs[@"naturalScroll"] boolValue]     : NO;
    BOOL edgeGestures        = prefs[@"edgeGestures"]      ? [prefs[@"edgeGestures"] boolValue]      : YES;
    BOOL autoHideOnIdle      = prefs[MS12_PREF_KEY_AUTO_HIDE_ON_IDLE]    ? [prefs[MS12_PREF_KEY_AUTO_HIDE_ON_IDLE] boolValue]    : YES;
    CGFloat autoHideSeconds  = prefs[MS12_PREF_KEY_AUTO_HIDE_SECONDS]    ? [prefs[MS12_PREF_KEY_AUTO_HIDE_SECONDS] doubleValue]  : 12.0;
    BOOL hideOnScreenTouch   = prefs[MS12_PREF_KEY_HIDE_ON_SCREEN_TOUCH] ? [prefs[MS12_PREF_KEY_HIDE_ON_SCREEN_TOUCH] boolValue] : YES;

    MS12ButtonAction rightAct = prefs[@"rightClickAction"]  ? (MS12ButtonAction)[prefs[@"rightClickAction"] integerValue]  : MS12ButtonActionHome;
    MS12ButtonAction midAct   = prefs[@"middleClickAction"] ? (MS12ButtonAction)[prefs[@"middleClickAction"] integerValue] : MS12ButtonActionAppSwitcher;
    MS12ButtonAction backAct  = prefs[@"sideBackAction"]    ? (MS12ButtonAction)[prefs[@"sideBackAction"] integerValue]    : MS12ButtonActionBackSwipe;
    MS12ButtonAction fwdAct   = prefs[@"sideForwardAction"] ? (MS12ButtonAction)[prefs[@"sideForwardAction"] integerValue] : MS12ButtonActionControlCenter;

    if (pointerSpeed < 0.25) pointerSpeed = 0.25;
    if (pointerSpeed > 5.0)  pointerSpeed = 5.0;
    if (cursorScale < 0.6)   cursorScale  = 0.6;
    if (cursorScale > 2.5)   cursorScale  = 2.5;
    if (scrollSpeed < 0.3)   scrollSpeed  = 0.3;
    if (scrollSpeed > 4.0)   scrollSpeed  = 4.0;
    if (autoHideSeconds < 3.0) autoHideSeconds = 3.0;

    dispatch_async(_inputQueue, ^{
        self->_prefEnabled           = enabled;
        self->_prefPointerSpeed      = pointerSpeed;
        self->_prefPointerAccel      = pointerAccel;
        self->_prefSmoothMovement    = smoothMovement;
        self->_prefClickStabilizer   = clickStabilizer;
        self->_prefScrollSpeed       = scrollSpeed;
        self->_prefNaturalScroll     = naturalScroll;
        self->_prefEdgeGestures      = edgeGestures;
        self->_prefHideOnScreenTouch = hideOnScreenTouch;
        self->_prefRightAction       = rightAct;
        self->_prefMiddleAction      = midAct;
        self->_prefSideBackAction    = backAct;
        self->_prefSideForwardAction = fwdAct;
        atomic_store_explicit(&self->_monitorShouldHideOnTouch, (enabled && hideOnScreenTouch), memory_order_release);
        [self updateTouchMonitorOnInputQueue];
    });

    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL wasAutoHideOnIdle = self->_prefAutoHideOnIdle;
        self->_prefCursorScale     = cursorScale;
        self->_prefCursorStyle     = style;
        self->_prefAutoHideOnIdle  = autoHideOnIdle;
        self->_prefAutoHideSeconds = autoHideSeconds;
        if (autoHideOnIdle && !wasAutoHideOnIdle) {
            atomic_store_explicit(&self->_lastActivitySec, MS12NowSeconds(), memory_order_release);
        }
        atomic_store_explicit(&self->_sharedCursorStyle, (NSInteger)style, memory_order_release);

        CGFloat sScale = (self->_screenScale > 0.0) ? self->_screenScale : 2.0;

        os_unfair_lock_lock(&self->_layerLock);
        MS12CursorSpritePack *curPack = self->_spritePack;
        os_unfair_lock_unlock(&self->_layerLock);

        if (!curPack ||
            curPack.style != style ||
            curPack.cursorScale != cursorScale ||
            curPack.screenScale != sScale) {
            MS12CursorSpritePack *newPack = [MS12CursorSpritePack packWithStyle:style cursorScale:cursorScale screenScale:sScale];
            os_unfair_lock_lock(&self->_layerLock);
            self->_spritePack = newPack;
            os_unfair_lock_unlock(&self->_layerLock);
        }

        if (!enabled) {
            atomic_store_explicit(&self->_cursorAllowedVisible, false, memory_order_release);
            atomic_store_explicit(&self->_targetIdleHidden, true, memory_order_release);
            [self stopHousekeepingTimerOnMainThread];
        }
        atomic_store_explicit(&self->_needsLayerStyleSync, true, memory_order_release);
        [self refreshOrientationFromMainThreadForced:YES];
        [self wakeRenderThread];
    });

    MS12Log("SpringBoard", @"Loaded v1.0.0 prefs: enabled=%d speed=%.2f accel=%.2f smooth=%d clickStab=%d style=%ld scale=%.2f autoHideIdle=%d(%.0fs) hideOnTouch=%d",
            enabled, pointerSpeed, pointerAccel, smoothMovement, clickStabilizer, (long)style, cursorScale, autoHideOnIdle, autoHideSeconds, hideOnScreenTouch);
}

- (void)centerCursor {
    dispatch_async(_inputQueue, ^{
        self->_cursorX = self->_screenW * 0.5;
        self->_cursorY = self->_screenH * 0.5;
        atomic_store_explicit(&self->_sharedCursorX, (double)self->_cursorX, memory_order_relaxed);
        atomic_store_explicit(&self->_sharedCursorY, (double)self->_cursorY, memory_order_relaxed);
        atomic_store_explicit(&self->_lastActivitySec, MS12NowSeconds(), memory_order_release);
        atomic_store_explicit(&self->_cursorAllowedVisible, true, memory_order_release);
        [self scheduleCursorUIUpdate];
    });
}

- (void)resolveMultitouchSenderID {
    if (_multitouchSenderID != 0) return;
    if (!_hidClient) {
        _hidClient = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    }
    if (!_hidClient) return;

    CFArrayRef services = IOHIDEventSystemClientCopyServices(_hidClient);
    if (!services) return;

    CFIndex count = CFArrayGetCount(services);
    for (CFIndex i = 0; i < count; i++) {
        IOHIDServiceClientRef svc = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        if (!svc) continue;
        if (IOHIDServiceClientConformsTo(svc, 0x0D, 0x04)) {
            CFTypeRef regIDObj = IOHIDServiceClientGetRegistryID(svc);
            if (regIDObj && CFGetTypeID(regIDObj) == CFNumberGetTypeID()) {
                uint64_t sid = 0;
                CFNumberGetValue((CFNumberRef)regIDObj, kCFNumberSInt64Type, &sid);
                if (sid != 0) {
                    _multitouchSenderID = sid;
                    MS12Log("SpringBoard", @"Resolved built-in Touchscreen SenderID = 0x%llx",
                            (unsigned long long)_multitouchSenderID);
                    break;
                }
            }
        }
    }
    CFRelease(services);
}

/* ==========================================================================
 * Main-Thread Passthrough Window & Dedicated Off-Main-Thread CALayer Renderer
 * ========================================================================== */

- (void)setupWindowIfNeededOnMainThread {
    if (_window != nil) return;
    if ([UIApplication sharedApplication] == nil) return;

    UIScreen *screen = [UIScreen mainScreen];
    if (!screen) return;

    CGRect refBounds = [screen respondsToSelector:@selector(_referenceBounds)]
        ? [screen _referenceBounds]
        : screen.bounds;
    if (refBounds.size.width > refBounds.size.height) {
        CGFloat tmp = refBounds.size.width;
        refBounds.size.width = refBounds.size.height;
        refBounds.size.height = tmp;
    }
    CGFloat sw = (refBounds.size.width > 0) ? refBounds.size.width : 768.0;
    CGFloat sh = (refBounds.size.height > 0) ? refBounds.size.height : 1024.0;
    _screenW = sw;
    _screenH = sh;
    _screenScale = (screen.scale > 0.0) ? screen.scale : 2.0;

    MS12CursorWindow *win = [[MS12CursorWindow alloc] initWithFrame:CGRectMake(0, 0, sw, sh)];
    win.windowLevel = 10000000.0;
    win.backgroundColor = nil;
    win.layer.allowsGroupOpacity = NO;
    win.layer.contentsScale = _screenScale;
    win.layer.rasterizationScale = _screenScale;
    win.opaque = NO;
    win.userInteractionEnabled = NO;
    win.transform = CGAffineTransformIdentity;
    win.frame = CGRectMake(0, 0, sw, sh);

    double cx = atomic_load_explicit(&_sharedCursorX, memory_order_relaxed);
    double cy = atomic_load_explicit(&_sharedCursorY, memory_order_relaxed);
    CGFloat px = round((CGFloat)cx * _screenScale) / _screenScale;
    CGFloat py = round((CGFloat)cy * _screenScale) / _screenScale;

    os_unfair_lock_lock(&_layerLock);
    MS12CursorSpritePack *pack = _spritePack;
    os_unfair_lock_unlock(&_layerLock);
    if (!pack ||
        pack.style != _prefCursorStyle ||
        pack.cursorScale != _prefCursorScale ||
        pack.screenScale != _screenScale) {
        pack = [MS12CursorSpritePack packWithStyle:_prefCursorStyle cursorScale:_prefCursorScale screenScale:_screenScale];
    }
    CALayer *layer = [CALayer layer];
    layer.allowsGroupOpacity = NO;
    layer.edgeAntialiasingMask = 0;
    layer.contentsGravity = kCAGravityResize;
    layer.shadowOpacity = 0.0f;
    layer.opacity = 0.0f;
    layer.bounds = CGRectMake(0.0, 0.0, pack.sizePt, pack.sizePt);
    layer.contentsScale = _screenScale;
    layer.position = CGPointMake(px, py);
    layer.actions = @{
        @"contents":  [NSNull null],
        @"position":  [NSNull null],
        @"bounds":    [NSNull null],
        @"hidden":    [NSNull null],
        @"opacity":   [NSNull null],
        @"transform": [NSNull null],
    };
    layer.contents = (__bridge id)pack.normalImage.CGImage;
    [win.layer addSublayer:layer];
    win.hidden = NO;

    unsigned int appliedCommitPrio = 0;
    if ([win.layer respondsToSelector:@selector(context)]) {
        CAContext *caCtx = [win.layer context];
        if (caCtx && [caCtx respondsToSelector:@selector(setCommitPriority:)]) {
            caCtx.commitPriority = 1000;
            appliedCommitPrio = 1000;
        }
    }

    os_unfair_lock_lock(&_layerLock);
    _window = win;
    _spritePack = pack;
    _cursorLayer = layer;
    os_unfair_lock_unlock(&_layerLock);

    atomic_store_explicit(&_sharedCursorStyle, (NSInteger)_prefCursorStyle, memory_order_release);
    atomic_store_explicit(&_cursorAllowedVisible, false, memory_order_release);
    atomic_store_explicit(&_targetIdleHidden, true, memory_order_release);
    [self refreshOrientationFromMainThreadForced:YES];
    atomic_store_explicit(&_needsLayerStyleSync, true, memory_order_release);
    [self wakeRenderThread];

    MS12Log("SpringBoard", @"Initialized MS12CursorWindow (%.0fx%.0f @%.0fx, 59R off-main-thread CALayer, commitPriority=%u)",
            sw, sh, _screenScale, appliedCommitPrio);
}

- (void)applyOrientationChange:(long long)orientation {
    if (orientation >= 1 && orientation <= 4) {
        long long prev = atomic_exchange_explicit(&_cachedOrientation, orientation, memory_order_acq_rel);
        if (prev != orientation) {
            _lastAppliedOrientation = orientation;
            atomic_store_explicit(&_needsLayerStyleSync, true, memory_order_release);
            [self wakeRenderThread];
        }
    }
}

- (void)refreshOrientationFromMainThreadForced:(BOOL)forced {
    UIApplication *app = [UIApplication sharedApplication];
    long long o = UIInterfaceOrientationPortrait;
    if ([app respondsToSelector:@selector(activeInterfaceOrientation)]) {
        long long cur = [(SpringBoard *)app activeInterfaceOrientation];
        if (cur >= 1 && cur <= 4) o = cur;
    }
    atomic_store_explicit(&_cachedOrientation, o, memory_order_relaxed);

    os_unfair_lock_lock(&_layerLock);
    MS12CursorWindow *win = _window;
    os_unfair_lock_unlock(&_layerLock);
    if (win) {
        if (win.layer.contentsScale != _screenScale) {
            win.layer.contentsScale = _screenScale;
        }
        if (win.layer.rasterizationScale != _screenScale) {
            win.layer.rasterizationScale = _screenScale;
        }
        CGRect expectedFrame = CGRectMake(0.0, 0.0, _screenW, _screenH);
        if (!CGAffineTransformIsIdentity(win.transform) || !CGRectEqualToRect(win.frame, expectedFrame)) {
            win.transform = CGAffineTransformIdentity;
            win.frame = expectedFrame;
        }
    }

    if (!forced && o == _lastAppliedOrientation) return;
    _lastAppliedOrientation = o;
    atomic_store_explicit(&_needsLayerStyleSync, true, memory_order_release);
    [self wakeRenderThread];
}

- (void)startRenderThreadIfNeeded {
    if (_renderThread) return;
    _renderThread = [[NSThread alloc] initWithTarget:self selector:@selector(renderThreadMain) object:nil];
    _renderThread.name = @"com.mcpengu.mousesupport12.render";
    _renderThread.qualityOfService = NSQualityOfServiceUserInteractive;
    [_renderThread start];
}

- (void)renderThreadMain {
    @autoreleasepool {
        MS12PromoteCurrentThreadFixedPriority(59);

        CFRunLoopRef rl = CFRunLoopGetCurrent();
        _renderRunLoop = (CFRunLoopRef)CFRetain(rl);

        CFRunLoopSourceContext ctx = {0};
        ctx.info = (__bridge void *)self;
        ctx.perform = MS12RenderWakePerform;
        _renderWakeSource = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx);
        if (_renderWakeSource) {
            CFRunLoopAddSource(_renderRunLoop, _renderWakeSource, kCFRunLoopCommonModes);
        }

        [self recreateCursorDisplayLinkOnRenderThread];
        atomic_store_explicit(&_renderThreadReady, true, memory_order_release);

        if (atomic_load_explicit(&_cursorFrameDirty, memory_order_seq_cst) ||
            atomic_load_explicit(&_needsLayerStyleSync, memory_order_acquire)) {
            [self onRenderThreadWakeSignal];
        }

        CFRunLoopRun();
    }
}

- (void)wakeRenderThread {
    if (atomic_load_explicit(&_renderThreadReady, memory_order_acquire) &&
        _renderWakeSource && _renderRunLoop) {
        CFRunLoopSourceSignal(_renderWakeSource);
        CFRunLoopWakeUp(_renderRunLoop);
    }
}

- (void)recreateCursorDisplayLinkOnRenderThread {
    if (_cursorDisplayLink) {
        _cursorDisplayLink.paused = YES;
        [_cursorDisplayLink invalidate];
        _cursorDisplayLink = nil;
    }
    atomic_store_explicit(&_displayLinkRunning, false, memory_order_seq_cst);
    atomic_store_explicit(&_lastDisplayLinkTickSec, 0.0, memory_order_release);
    _idleVSyncFrames = 0;

    _cursorDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onCursorDisplayLinkOnRenderThread:)];
    _cursorDisplayLink.paused = YES;
    [_cursorDisplayLink addToRunLoop:[NSRunLoop currentRunLoop] forMode:NSRunLoopCommonModes];
}

- (BOOL)isCursorTargetHidden {
    return atomic_load_explicit(&_targetIdleHidden, memory_order_acquire) ||
           !atomic_load_explicit(&_cursorAllowedVisible, memory_order_acquire);
}

- (BOOL)commitCursorLayerIfDirtyOnRenderThreadNow:(double)nowSec {
    bool wasDirty   = atomic_exchange_explicit(&_cursorFrameDirty, false, memory_order_seq_cst);
    bool styleDirty = atomic_exchange_explicit(&_needsLayerStyleSync, false, memory_order_acq_rel);
    bool wantHidden = [self isCursorTargetHidden];
    if (wantHidden) {
        atomic_store_explicit(&_targetIdleHidden, true, memory_order_release);
    }

    if (!wasDirty && !styleDirty && (wantHidden == _layerCurrentlyHidden)) {
        return NO;
    }

    /* Snapshot pointers under lock then release BEFORE [CATransaction commit] to prevent deadlocks */
    os_unfair_lock_lock(&_layerLock);
    CALayer *layer = _cursorLayer;
    MS12CursorSpritePack *pack = _spritePack;
    os_unfair_lock_unlock(&_layerLock);
    if (!layer || !pack) {
        return YES;
    }

    if (_lastAppliedLayerPtr != (uintptr_t)layer) {
        _lastAppliedLayerPtr   = (uintptr_t)layer;
        _lastAppliedPack       = nil;
        _lastRenderStyle       = (MS12CursorStyle)-1;
        _lastRenderPressed     = NO;
        _lastRenderOrientation = -1;
        _lastRenderedX         = -1.0;
        _lastRenderedY         = -1.0;
        _lastRenderedBtns      = UINT32_MAX;
        _layerCurrentlyHidden  = YES;
    }

    double cx            = atomic_load_explicit(&_sharedCursorX, memory_order_relaxed);
    double cy            = atomic_load_explicit(&_sharedCursorY, memory_order_relaxed);
    uint32_t btns        = atomic_load_explicit(&_sharedButtons, memory_order_relaxed);
    long long orient     = atomic_load_explicit(&_cachedOrientation, memory_order_relaxed);
    MS12CursorStyle packStyle = pack.style;
    BOOL pressed         = (btns != 0);

    CGFloat scale = (pack.screenScale > 0.0) ? pack.screenScale : 2.0;
    CGFloat px = round((CGFloat)cx * scale) / scale;
    CGFloat py = round((CGFloat)cy * scale) / scale;

    BOOL needPack    = (_lastAppliedPack != pack);
    BOOL needSprite  = (needPack || packStyle != _lastRenderStyle || pressed != _lastRenderPressed);
    BOOL needOrient  = (orient != _lastRenderOrientation);
    BOOL needPos     = (px != _lastRenderedX || py != _lastRenderedY);
    BOOL needOpacity = (wantHidden != _layerCurrentlyHidden);

    if (needPack || needSprite || needOrient || needPos || needOpacity) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (_hasLowLatencyTx) {
            [CATransaction setLowLatency:YES];
        }
        if (needPack) {
            layer.bounds = CGRectMake(0.0, 0.0, pack.sizePt, pack.sizePt);
            layer.contentsScale = pack.screenScale;
            _lastAppliedPack = pack;
            _lastRenderStyle = (MS12CursorStyle)-1;
        }
        if (needSprite) {
            UIImage *img = pressed ? pack.pressedImage : pack.normalImage;
            layer.contents = (__bridge id)img.CGImage;
            _lastRenderStyle = packStyle;
            _lastRenderPressed = pressed;
        }
        if (needOrient) {
            CGFloat angle = 0.0;
            switch (orient) {
                case UIInterfaceOrientationPortraitUpsideDown: angle = (CGFloat)M_PI; break;
                case UIInterfaceOrientationLandscapeRight:     angle = (CGFloat)M_PI_2; break;
                case UIInterfaceOrientationLandscapeLeft:      angle = -(CGFloat)M_PI_2; break;
                default: angle = 0.0; break;
            }
            layer.transform = CATransform3DMakeRotation(angle, 0.0, 0.0, 1.0);
            _lastRenderOrientation = orient;
        }
        if (needPos) {
            layer.position = CGPointMake(px, py);
            _lastRenderedX = px;
            _lastRenderedY = py;
        }
        if (needOpacity) {
            layer.opacity = wantHidden ? 0.0f : 1.0f;
            _layerCurrentlyHidden = wantHidden;
        }
        [CATransaction commit];
        [CATransaction flush];
        atomic_store_explicit(&_lastCommitSec, nowSec, memory_order_relaxed);
    }
    _lastRenderedBtns = btns;
    return YES;
}

- (void)onRenderThreadWakeSignal {
    @autoreleasepool {
        if (atomic_load_explicit(&_screenIsOff, memory_order_acquire)) {
            if (_cursorDisplayLink) {
                _cursorDisplayLink.paused = YES;
            }
            atomic_store_explicit(&_displayLinkRunning, false, memory_order_seq_cst);
            _idleVSyncFrames = 0;
            return;
        }

        double nowSec = MS12NowSeconds();
        double lastTick = atomic_load_explicit(&_lastDisplayLinkTickSec, memory_order_acquire);
        BOOL running = atomic_load_explicit(&_displayLinkRunning, memory_order_acquire);
        BOOL recreated = NO;
        if (atomic_exchange_explicit(&_needsDisplayLinkRecreate, false, memory_order_acq_rel) ||
            !_cursorDisplayLink ||
            (running && lastTick > 0.0 && (nowSec - lastTick) >= 0.5)) {
            [self recreateCursorDisplayLinkOnRenderThread];
            recreated = YES;
        }

        bool styleDirty = atomic_load_explicit(&_needsLayerStyleSync, memory_order_acquire) ||
                          ([self isCursorTargetHidden] != _layerCurrentlyHidden);
        bool needWork = atomic_load_explicit(&_cursorFrameDirty, memory_order_seq_cst) || styleDirty;
        if (needWork) {
            if (_cursorDisplayLink.paused) {
                _idleVSyncFrames = 0;
                atomic_store_explicit(&_lastDisplayLinkTickSec, nowSec, memory_order_release);
                atomic_store_explicit(&_displayLinkRunning, true, memory_order_seq_cst);
                _cursorDisplayLink.paused = NO;
                [self commitCursorLayerIfDirtyOnRenderThreadNow:nowSec];
            } else if (styleDirty) {
                _idleVSyncFrames = 0;
                [self commitCursorLayerIfDirtyOnRenderThreadNow:nowSec];
            } else {
                double lastCommit = atomic_load_explicit(&_lastCommitSec, memory_order_relaxed);
                if ((nowSec - lastCommit) >= 0.0060) {
                    _idleVSyncFrames = 0;
                    [self commitCursorLayerIfDirtyOnRenderThreadNow:nowSec];
                }
            }
        }
        (void)recreated;
    }
}

- (void)onCursorDisplayLinkOnRenderThread:(CADisplayLink *)link {
    @autoreleasepool {
        double nowSec = MS12NowSeconds();
        atomic_store_explicit(&_lastDisplayLinkTickSec, nowSec, memory_order_release);
        atomic_store_explicit(&_localVsyncMachTime, mach_absolute_time(), memory_order_release);
        if (link) {
            CFTimeInterval dur = link.duration;
            if (dur >= 0.004 && dur <= 0.05) {
                atomic_store_explicit(&_localVsyncPeriodSec, (double)dur, memory_order_relaxed);
            }
        }

        if (atomic_load_explicit(&_screenIsOff, memory_order_acquire)) {
            link.paused = YES;
            _idleVSyncFrames = 0;
            atomic_store_explicit(&_displayLinkRunning, false, memory_order_seq_cst);
            return;
        }

        if (![self commitCursorLayerIfDirtyOnRenderThreadNow:nowSec]) {
            _idleVSyncFrames++;
            if (_idleVSyncFrames >= 8) {
                /* Zero-thrash pause after ~133ms (8 VSyncs) of true stillness */
                link.paused = YES;
                _idleVSyncFrames = 0;
                atomic_store_explicit(&_displayLinkRunning, false, memory_order_seq_cst);
                if (!atomic_load_explicit(&_screenIsOff, memory_order_acquire) &&
                    (atomic_load_explicit(&_cursorFrameDirty, memory_order_seq_cst) ||
                     atomic_load_explicit(&_needsLayerStyleSync, memory_order_acquire) ||
                     ([self isCursorTargetHidden] != _layerCurrentlyHidden))) {
                    atomic_store_explicit(&_lastDisplayLinkTickSec, nowSec, memory_order_release);
                    atomic_store_explicit(&_displayLinkRunning, true, memory_order_seq_cst);
                    link.paused = NO;
                }
            }
            return;
        }
        _idleVSyncFrames = 0;
    }
}

- (void)scheduleCursorUIUpdate {
    if (!atomic_load_explicit(&_cursorAllowedVisible, memory_order_acquire)) {
        atomic_store_explicit(&_targetIdleHidden, true, memory_order_release);
        return;
    }
    bool wasHidden = atomic_exchange_explicit(&_targetIdleHidden, false, memory_order_acq_rel);
    atomic_store_explicit(&_cursorFrameDirty, true, memory_order_seq_cst);
    if (atomic_load_explicit(&_screenIsOff, memory_order_acquire)) {
        return;
    }

    if (wasHidden) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!atomic_load_explicit(&self->_screenIsOff, memory_order_acquire) &&
                ![self isCursorTargetHidden]) {
                [self ensureHousekeepingTimerOnMainThread];
            }
            [self refreshOrientationFromMainThreadForced:NO];
        });
    }

    /* Fast path: DisplayLink is ticking and last CA commit was <6.0ms ago — skip wake syscall */
    double nowSec = MS12NowSeconds();
    double lastTick = atomic_load_explicit(&_lastDisplayLinkTickSec, memory_order_acquire);
    double lastCommit = atomic_load_explicit(&_lastCommitSec, memory_order_relaxed);
    if (!wasHidden &&
        !atomic_load_explicit(&_needsLayerStyleSync, memory_order_acquire) &&
        atomic_load_explicit(&_displayLinkRunning, memory_order_seq_cst) &&
        lastTick > 0.0 && (nowSec - lastTick) < 0.25 &&
        (nowSec - lastCommit) < 0.0060) {
        return;
    }

    if (atomic_load_explicit(&_renderThreadReady, memory_order_acquire) &&
        _renderWakeSource && _renderRunLoop) {
        CFRunLoopSourceSignal(_renderWakeSource);
        CFRunLoopWakeUp(_renderRunLoop);
    }
}

/* ==========================================================================
 * Hardware Digitizer Touch Dispatch & Screen-Touch Monitor (_inputQueue / _touchMonitorQueue)
 * ========================================================================== */

- (void)recordSyntheticTouchTimestampOnInputQueue:(uint64_t)ts {
    if (ts == 0) return;
    uint32_t idx = atomic_fetch_add_explicit(&_synthTouchTSHead, 1, memory_order_relaxed) & (MS12_SYNTH_TOUCH_TS_RING_SIZE - 1);
    atomic_store_explicit(&_synthTouchTS[idx], ts, memory_order_release);
}

- (BOOL)isSyntheticTouchTimestamp:(uint64_t)ts {
    if (ts == 0) return NO;
    uint32_t head = atomic_load_explicit(&_synthTouchTSHead, memory_order_acquire);
    for (uint32_t offset = 1; offset <= MS12_SYNTH_TOUCH_TS_RING_SIZE; offset++) {
        uint32_t idx = (head - offset) & (MS12_SYNTH_TOUCH_TS_RING_SIZE - 1);
        uint64_t entry = atomic_load_explicit(&_synthTouchTS[idx], memory_order_relaxed);
        if (entry == ts) {
            return YES;
        }
        if (entry == 0) {
            break;
        }
    }
    return NO;
}

- (void)stopTouchMonitorOnInputQueue {
    atomic_store_explicit(&_realFingerCurrentlyDown, false, memory_order_release);
    if (_touchMonitorClient != NULL) {
        IOHIDEventSystemClientUnregisterEventCallback(_touchMonitorClient, MS12TouchMonitorCallback, (__bridge void *)self, NULL);
        IOHIDEventSystemClientUnscheduleFromDispatchQueue(_touchMonitorClient, _touchMonitorQueue);
        CFRelease(_touchMonitorClient);
        _touchMonitorClient = NULL;
        MS12Log("SpringBoard", @"Stopped touchscreen touch-to-hide monitor");
    }
}

- (void)updateTouchMonitorOnInputQueue {
    BOOL shouldRun = atomic_load_explicit(&_controllerStarted, memory_order_acquire) &&
                     _prefEnabled &&
                     _prefHideOnScreenTouch;
    if (!shouldRun) {
        [self stopTouchMonitorOnInputQueue];
        return;
    }
    if (_touchMonitorClient != NULL) {
        return;
    }

    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, kMS12HIDEventSystemClientTypeMonitor, NULL);
    if (!client) {
        client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    }
    if (!client) {
        MS12Log("SpringBoard", @"WARN: Failed to create touchscreen monitor IOHIDEventSystemClient");
        return;
    }

    NSArray *matching = @[
        @{ @"DeviceUsagePage": @(0x0D), @"DeviceUsage": @(0x04) },
        @{ @"DeviceUsagePage": @(0x0D), @"DeviceUsage": @(0x02) },
    ];
    IOHIDEventSystemClientSetMatchingMultiple(client, (__bridge CFArrayRef)matching);
    IOHIDEventSystemClientRegisterEventCallback(client, MS12TouchMonitorCallback, (__bridge void *)self, NULL);
    IOHIDEventSystemClientScheduleWithDispatchQueue(client, _touchMonitorQueue);

    _touchMonitorClient = client;
    atomic_store_explicit(&_realFingerCurrentlyDown, false, memory_order_release);

    CFIndex svcCount = 0;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    if (services) {
        svcCount = CFArrayGetCount(services);
        CFRelease(services);
    }
    MS12Log("SpringBoard", @"Started touchscreen touch-to-hide monitor on _touchMonitorQueue (matchedServices=%ld)", (long)svcCount);
}

- (void)handleMonitoredHIDEventOnMonitorQueue:(IOHIDEventRef)event {
    if (!event) return;
    if (IOHIDEventGetType(event) != kMS12HIDEventTypeDigitizer) return;
    if (atomic_load_explicit(&_screenIsOff, memory_order_acquire)) return;
    if (atomic_load_explicit(&_synthInteractionActive, memory_order_acquire)) return;
    if (!atomic_load_explicit(&_monitorShouldHideOnTouch, memory_order_acquire)) return;

    uint64_t ts = IOHIDEventGetTimeStamp(event);
    if (ts != 0 && [self isSyntheticTouchTimestamp:ts]) {
        return;
    }

    CFIndex touch = IOHIDEventGetIntegerValue(event, kMS12HIDEventFieldDigitizerTouch);
    CFIndex mask  = IOHIDEventGetIntegerValue(event, kMS12HIDEventFieldDigitizerEventMask);
    if (touch == 0) {
        CFArrayRef children = IOHIDEventGetChildren(event);
        if (children) {
            CFIndex childCount = CFArrayGetCount(children);
            for (CFIndex i = 0; i < childCount; i++) {
                IOHIDEventRef child = (IOHIDEventRef)CFArrayGetValueAtIndex(children, i);
                if (!child || IOHIDEventGetType(child) != kMS12HIDEventTypeDigitizer) continue;
                CFIndex childTouch = IOHIDEventGetIntegerValue(child, kMS12HIDEventFieldDigitizerTouch);
                if (childTouch != 0) {
                    touch = childTouch;
                    mask |= IOHIDEventGetIntegerValue(child, kMS12HIDEventFieldDigitizerEventMask);
                    break;
                }
            }
        }
    }

    bool isTouchNow = (touch != 0);
    bool wasDown = atomic_exchange_explicit(&_realFingerCurrentlyDown, isTouchNow, memory_order_acq_rel);
    BOOL isNewTouchDown = isTouchNow && (!wasDown || ((mask & kMS12HIDDigitizerEventTouch) != 0));

    if (!isNewTouchDown) return;
    if (atomic_load_explicit(&_synthInteractionActive, memory_order_acquire)) return;

    atomic_store_explicit(&_cursorAllowedVisible, false, memory_order_release);
    bool wasHidden = atomic_exchange_explicit(&_targetIdleHidden, true, memory_order_acq_rel);
    if (!wasHidden) {
        [self wakeRenderThread];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (atomic_load_explicit(&self->_targetIdleHidden, memory_order_acquire)) {
                [self stopHousekeepingTimerOnMainThread];
            }
        });
    }
}

- (void)dispatchFingerEventWithIndex:(uint32_t)index
                            identity:(uint32_t)identity
                           portraitX:(CGFloat)px
                           portraitY:(CGFloat)py
                            touching:(BOOL)touching
                              isMove:(BOOL)isMove
                         fromEdgeTip:(BOOL)fromEdgeTip {
    if (__builtin_expect(_multitouchSenderID == 0, 0)) {
        [self resolveMultitouchSenderID];
    }
    if (!_hidClient) return;

    IOHIDFloat normX = (IOHIDFloat)(px / _screenW);
    IOHIDFloat normY = (IOHIDFloat)(py / _screenH);
    if (normX < 0.0) normX = 0.0;
    if (normX > 1.0) normX = 1.0;
    if (normY < 0.0) normY = 0.0;
    if (normY > 1.0) normY = 1.0;

    uint64_t now = mach_absolute_time();
    uint32_t childMask = isMove
        ? (uint32_t)(kMS12HIDDigitizerEventPosition | kMS12HIDDigitizerEventAttribute)
        : (uint32_t)(kMS12HIDDigitizerEventRange | kMS12HIDDigitizerEventTouch | kMS12HIDDigitizerEventIdentity);
    if (fromEdgeTip && !isMove && touching) {
        childMask |= (uint32_t)kMS12HIDDigitizerEventFromEdgeTip;
    }
    uint32_t parentMask = childMask;

    uint32_t rangeBit = touching ? 1U : 0U;
    uint32_t touchBit = touching ? 1U : 0U;
    IOHIDFloat pressure = touching ? 1.0 : 0.0;
    IOHIDFloat radius   = touching ? 7.2 : 0.0;

    IOHIDEventRef parent = IOHIDEventCreateDigitizerEvent(
        kCFAllocatorDefault,
        now,
        kMS12HIDDigitizerTransducerTypeHand,
        0,
        0,
        parentMask,
        0,
        normX,
        normY,
        0.0,
        pressure,
        0.0,
        rangeBit,
        touchBit,
        0x00020000U
    );
    if (!parent) return;

    IOHIDEventSetIntegerValue(parent, kMS12HIDEventFieldIsBuiltIn, 1);
    IOHIDEventSetIntegerValue(parent, kMS12HIDEventFieldDigitizerIsDisplayIntegrated, 1);
    if (_multitouchSenderID != 0) {
        IOHIDEventSetSenderID(parent, _multitouchSenderID);
    }

    IOHIDEventRef child = IOHIDEventCreateDigitizerFingerEventWithQuality(
        kCFAllocatorDefault,
        now,
        index,
        identity,
        childMask,
        normX,
        normY,
        0.0,
        pressure,
        0.0,
        radius,
        radius,
        touching ? 1.0 : 0.0,
        touching ? 1.0 : 0.0,
        touching ? 1.0 : 0.0,
        rangeBit,
        touchBit,
        0
    );
    if (child) {
        IOHIDEventSetIntegerValue(child, kMS12HIDEventFieldIsBuiltIn, 1);
        IOHIDEventSetIntegerValue(child, kMS12HIDEventFieldDigitizerIsDisplayIntegrated, 1);
        IOHIDEventAppendEvent(parent, child, 0);
        CFRelease(child);
    }

    [self recordSyntheticTouchTimestampOnInputQueue:now];
    IOHIDEventSystemClientDispatchEvent(_hidClient, parent);
    CFRelease(parent);
}

/* ==========================================================================
 * Inertial-Preserving 60Hz On-Demand Scroll Wheel Synthesizer (_inputQueue)
 * ========================================================================== */

- (BOOL)getVsyncClockNowSec:(double)nowSec outLastVsyncSec:(double *)outSec outPeriodSec:(double *)outPeriod {
    uint64_t ts = 0;
    double period = 1.0 / 60.0;
    uint64_t lts = atomic_load_explicit(&_localVsyncMachTime, memory_order_acquire);
    if (lts > 0) {
        double lSec = MS12TicksToSeconds(lts);
        if ((nowSec - lSec) >= 0.0 && (nowSec - lSec) < 0.25) {
            ts = lts;
            double lp = atomic_load_explicit(&_localVsyncPeriodSec, memory_order_relaxed);
            if (lp >= 0.004 && lp <= 0.05) period = lp;
        }
    }
    if (ts == 0) return NO;
    if (outSec) *outSec = MS12TicksToSeconds(ts);
    if (outPeriod) *outPeriod = period;
    return YES;
}

- (void)stopScrollTimerOnInputQueue {
    if (_scrollTimer) {
        dispatch_source_cancel(_scrollTimer);
        _scrollTimer = nil;
    }
}

- (int64_t)nextScrollDelayNsOnInputQueue {
    double nowSec = MS12NowSeconds();
    double lastVsyncSec = 0.0, period = 1.0 / 60.0;
    double remSec = 0.016667;
    if ([self getVsyncClockNowSec:nowSec outLastVsyncSec:&lastVsyncSec outPeriodSec:&period]) {
        double k = floor((nowSec - lastVsyncSec - 0.0110) / period) + 1.0;
        double tTarget = lastVsyncSec + k * period + 0.0110;
        remSec = tTarget - nowSec;
        if (remSec < 0.004) {
            tTarget += period;
            remSec = tTarget - nowSec;
        }
        if (remSec > 0.030) remSec = 0.016667;
    }
    return (int64_t)(remSec * (double)NSEC_PER_SEC);
}

- (void)scheduleNextScrollTickOnInputQueue {
    int64_t delayNs = [self nextScrollDelayNsOnInputQueue];
    if (!_scrollTimer) {
        _scrollTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _inputQueue);
        __weak MS12SpringBoardMouseController *weakSelf = self;
        dispatch_source_set_event_handler(_scrollTimer, ^{
            [weakSelf onScrollTickOnInputQueue];
        });
        dispatch_source_set_timer(_scrollTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, delayNs),
                                  DISPATCH_TIME_FOREVER,
                                  500 * NSEC_PER_USEC);
        dispatch_resume(_scrollTimer);
    } else {
        dispatch_source_set_timer(_scrollTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, delayNs),
                                  DISPATCH_TIME_FOREVER,
                                  500 * NSEC_PER_USEC);
    }
}

- (void)ensureScrollTimerRunningOnInputQueue {
    if (!_scrollTimer) {
        [self scheduleNextScrollTickOnInputQueue];
    }
}

- (void)onScrollTickOnInputQueue {
    if (!_scrollTouchActive) {
        _scrollRunwayResetPending = NO;
        [self stopScrollTimerOnInputQueue];
        return;
    }

    if (_scrollRunwayResetPending) {
        _scrollRunwayResetPending = NO;
        [self dispatchFingerEventWithIndex:_scrollFingerId identity:_scrollFingerId portraitX:_scrollCurX portraitY:_scrollCurY touching:YES isMove:NO fromEdgeTip:NO];
        [self scheduleNextScrollTickOnInputQueue];
        return;
    }

    CGFloat remX = _scrollTargetX - _scrollCurX;
    CGFloat remY = _scrollTargetY - _scrollCurY;
    CGFloat dist = sqrt((double)remX * remX + (double)remY * remY);

    /*
     * Lift virtual scroll finger IMMEDIATELY while still moving (>= 3.5pt threshold,
     * zero dead-hold wait!) so UIScrollView inherits live release velocity and glides
     * smoothly with native iOS 60fps inertial deceleration!
     */
    if (dist < 3.5) {
        [self dispatchFingerEventWithIndex:_scrollFingerId identity:_scrollFingerId portraitX:_scrollCurX portraitY:_scrollCurY touching:NO isMove:NO fromEdgeTip:NO];
        _scrollTouchActive = NO;
        _scrollRunwayResetPending = NO;
        atomic_store_explicit(&_synthInteractionActive, (_buttons != 0 || _leftTouchActive), memory_order_release);
        [self stopScrollTimerOnInputQueue];
        return;
    }

    /* Tuned 60Hz step factor so velocity stays crisp and never crawls before lift */
    CGFloat stepMag = fmax(dist * 0.56, fmin(dist, 10.5));
    CGFloat stepX = (remX / dist) * stepMag;
    CGFloat stepY = (remY / dist) * stepMag;

    CGFloat nextX = _scrollCurX + stepX;
    CGFloat nextY = _scrollCurY + stepY;
    CGFloat edgePad = 28.0;

    if (nextX < edgePad || nextX > (_screenW - edgePad) ||
        nextY < edgePad || nextY > (_screenH - edgePad)) {
        /* Release old finger cleanly, then touch down alternate finger at recentered runway on next VSync */
        [self dispatchFingerEventWithIndex:_scrollFingerId identity:_scrollFingerId portraitX:_scrollCurX portraitY:_scrollCurY touching:NO isMove:NO fromEdgeTip:NO];
        _scrollFingerId = (_scrollFingerId == 2) ? 4 : 2;
        long long o = atomic_load_explicit(&_cachedOrientation, memory_order_relaxed);
        CGFloat resetX = _cursorX;
        CGFloat resetY = _cursorY;
        if (o == UIInterfaceOrientationLandscapeRight || o == UIInterfaceOrientationLandscapeLeft) {
            resetX = _screenW * 0.5;
            resetY = fmin(fmax(_cursorY, 64.0), _screenH - 64.0);
        } else {
            resetX = fmin(fmax(_cursorX, 64.0), _screenW - 64.0);
            resetY = _screenH * 0.5;
        }
        CGFloat leftoverX = _scrollTargetX - _scrollCurX;
        CGFloat leftoverY = _scrollTargetY - _scrollCurY;
        _scrollCurX = resetX;
        _scrollCurY = resetY;
        _scrollTargetX = resetX + leftoverX;
        _scrollTargetY = resetY + leftoverY;
        _scrollRunwayResetPending = YES;
        [self scheduleNextScrollTickOnInputQueue];
    } else {
        _scrollCurX = nextX;
        _scrollCurY = nextY;
        [self dispatchFingerEventWithIndex:_scrollFingerId identity:_scrollFingerId portraitX:_scrollCurX portraitY:_scrollCurY touching:YES isMove:YES fromEdgeTip:NO];
        [self scheduleNextScrollTickOnInputQueue];
    }
}

- (void)handleScrollWheelOnInputQueueY:(CGFloat)wheelY wheelX:(CGFloat)wheelX orientation:(long long)o {
    if (_leftTouchActive || !_prefEnabled) return;

    CGFloat dir = _prefNaturalScroll ? -1.0 : 1.0;
    CGFloat userPanX = wheelX * 34.0 * _prefScrollSpeed * dir;
    CGFloat userPanY = wheelY * 44.0 * _prefScrollSpeed * dir;
    CGFloat pdx = 0, pdy = 0;
    MS12MapUserDelta(userPanX, userPanY, o, &pdx, &pdy);

    if (!_scrollTouchActive) {
        /* Keep hovered pane coordinate intact while clamping scroll-axis start away from edges for long runway */
        CGFloat startX = _cursorX;
        CGFloat startY = _cursorY;
        if (o == UIInterfaceOrientationLandscapeRight || o == UIInterfaceOrientationLandscapeLeft) {
            startX = fmin(fmax(_cursorX, 140.0), _screenW - 140.0);
            startY = fmin(fmax(_cursorY, 48.0),  _screenH - 48.0);
        } else {
            startX = fmin(fmax(_cursorX, 48.0),  _screenW - 48.0);
            startY = fmin(fmax(_cursorY, 160.0), _screenH - 160.0);
        }
        _scrollCurX = startX;
        _scrollCurY = startY;
        _scrollTargetX = startX;
        _scrollTargetY = startY;
        _scrollTouchActive = YES;
        _scrollRunwayResetPending = NO;
        atomic_store_explicit(&_synthInteractionActive, true, memory_order_release);

        [self dispatchFingerEventWithIndex:_scrollFingerId identity:_scrollFingerId portraitX:_scrollCurX portraitY:_scrollCurY touching:YES isMove:NO fromEdgeTip:NO];
        [self ensureScrollTimerRunningOnInputQueue];
    }

    _scrollTargetX += pdx;
    _scrollTargetY += pdy;
}

/* ==========================================================================
 * System Actions (Dispatched safely on Main Queue / Input Queue)
 * ========================================================================== */

- (void)presentFloatingDockOrSwitcherOnMainQueue {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_coverSheetClass) {
            self->_coverSheetClass = objc_getClass("SBCoverSheetPresentationManager");
        }
        if (self->_coverSheetClass && [self->_coverSheetClass respondsToSelector:@selector(sharedInstance)]) {
            SBCoverSheetPresentationManager *cs = [self->_coverSheetClass sharedInstance];
            if (cs && [cs respondsToSelector:@selector(isVisible)] && [cs isVisible]) {
                if ([cs respondsToSelector:@selector(setCoverSheetPresented:animated:withCompletion:)]) {
                    [cs setCoverSheetPresented:NO animated:YES withCompletion:nil];
                }
                [self performButtonAction:MS12ButtonActionHome];
                return;
            }
        }

        if (!self->_floatingDockClass) {
            self->_floatingDockClass = objc_getClass("SBFloatingDockController");
        }
        if (self->_floatingDockClass && [self->_floatingDockClass respondsToSelector:@selector(sharedInstance)]) {
            SBFloatingDockController *dock = [self->_floatingDockClass sharedInstance];
            if (dock && [dock respondsToSelector:@selector(presentFloatingDockIfDismissedAnimated:completionHandler:)]) {
                BOOL alreadyOpen = [dock respondsToSelector:@selector(isFloatingDockPresented)] && [dock isFloatingDockPresented];
                if (!alreadyOpen) {
                    [dock presentFloatingDockIfDismissedAnimated:YES completionHandler:nil];
                    if ([dock respondsToSelector:@selector(isFloatingDockPresented)] && [dock isFloatingDockPresented]) {
                        return;
                    }
                }
            }
        }
        [self performButtonAction:MS12ButtonActionAppSwitcher];
    });
}

- (void)performButtonAction:(MS12ButtonAction)action {
    switch (action) {
        case MS12ButtonActionNone:
            break;

        case MS12ButtonActionHome: {
            dispatch_async(_inputQueue, ^{
                if (__builtin_expect(self->_multitouchSenderID == 0, 0)) {
                    [self resolveMultitouchSenderID];
                }
                if (self->_hidClient) {
                    IOHIDEventRef downEv = IOHIDEventCreateKeyboardEvent(kCFAllocatorDefault, mach_absolute_time(), 0x0C, 0x40, 1, 0);
                    if (downEv) {
                        IOHIDEventSetIntegerValue(downEv, kMS12HIDEventFieldIsBuiltIn, 1);
                        IOHIDEventSystemClientDispatchEvent(self->_hidClient, downEv);
                        CFRelease(downEv);
                    }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_MSEC)), self->_inputQueue, ^{
                        IOHIDEventRef upEv = IOHIDEventCreateKeyboardEvent(kCFAllocatorDefault, mach_absolute_time(), 0x0C, 0x40, 0, 0);
                        if (upEv) {
                            IOHIDEventSetIntegerValue(upEv, kMS12HIDEventFieldIsBuiltIn, 1);
                            IOHIDEventSystemClientDispatchEvent(self->_hidClient, upEv);
                            CFRelease(upEv);
                        }
                    });
                }
            });
            break;
        }

        case MS12ButtonActionAppSwitcher: {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->_switcherClass) {
                    self->_switcherClass = objc_getClass("SBMainSwitcherViewController");
                }
                if (self->_switcherClass && [self->_switcherClass respondsToSelector:@selector(sharedInstance)]) {
                    SBMainSwitcherViewController *sw = [self->_switcherClass sharedInstance];
                    if (sw && [sw respondsToSelector:@selector(toggleSwitcherNoninteractivelyWithSource:)]) {
                        [sw toggleSwitcherNoninteractivelyWithSource:1];
                    }
                }
            });
            break;
        }

        case MS12ButtonActionBackSwipe: {
            dispatch_async(_inputQueue, ^{
                [self triggerBackSwipeOnInputQueue];
            });
            break;
        }

        case MS12ButtonActionControlCenter: {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->_controlCenterClass) {
                    self->_controlCenterClass = objc_getClass("SBControlCenterController");
                }
                if (self->_controlCenterClass && [self->_controlCenterClass respondsToSelector:@selector(sharedInstanceIfExists)]) {
                    SBControlCenterController *cc = [self->_controlCenterClass sharedInstanceIfExists];
                    if (cc) {
                        if ([cc respondsToSelector:@selector(isVisible)] && [cc isVisible]) {
                            if ([cc respondsToSelector:@selector(dismissAnimated:)]) [cc dismissAnimated:YES];
                        } else if ([cc respondsToSelector:@selector(presentAnimated:)]) {
                            [cc presentAnimated:YES];
                        }
                    }
                }
            });
            break;
        }

        case MS12ButtonActionNotificationCenter: {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->_coverSheetClass) {
                    self->_coverSheetClass = objc_getClass("SBCoverSheetPresentationManager");
                }
                if (self->_coverSheetClass && [self->_coverSheetClass respondsToSelector:@selector(sharedInstance)]) {
                    SBCoverSheetPresentationManager *cs = [self->_coverSheetClass sharedInstance];
                    if (cs && [cs respondsToSelector:@selector(setCoverSheetPresented:animated:withCompletion:)]) {
                        BOOL vis = [cs respondsToSelector:@selector(isVisible)] ? [cs isVisible] : NO;
                        [cs setCoverSheetPresented:!vis animated:YES withCompletion:nil];
                    }
                }
            });
            break;
        }

        case MS12ButtonActionLockScreen: {
            dispatch_async(dispatch_get_main_queue(), ^{
                UIApplication *app = [UIApplication sharedApplication];
                if ([app respondsToSelector:@selector(_simulateLockButtonPress)]) {
                    [(SpringBoard *)app _simulateLockButtonPress];
                }
            });
            break;
        }
    }
}

- (void)triggerBackSwipeOnInputQueue {
    long long o = atomic_load_explicit(&_cachedOrientation, memory_order_relaxed);
    CGFloat startPX = 0.0, startPY = _screenH * 0.5;
    CGFloat stepDX = 44.0, stepDY = 0.0;
    switch (o) {
        case UIInterfaceOrientationPortraitUpsideDown:
            startPX = _screenW; startPY = _screenH * 0.5;
            stepDX = -44.0; stepDY = 0.0;
            break;
        case UIInterfaceOrientationLandscapeRight:
            startPX = _screenW * 0.5; startPY = 0.0;
            stepDX = 0.0; stepDY = 44.0;
            break;
        case UIInterfaceOrientationLandscapeLeft:
            startPX = _screenW * 0.5; startPY = _screenH;
            stepDX = 0.0; stepDY = -44.0;
            break;
        default:
            break;
    }

    [self dispatchFingerEventWithIndex:3 identity:3 portraitX:startPX portraitY:startPY touching:YES isMove:NO fromEdgeTip:YES];
    for (int i = 1; i <= 6; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 12 * NSEC_PER_MSEC)), _inputQueue, ^{
            CGFloat px = startPX + stepDX * i;
            CGFloat py = startPY + stepDY * i;
            [self dispatchFingerEventWithIndex:3 identity:3 portraitX:px portraitY:py touching:YES isMove:YES fromEdgeTip:YES];
            if (i == 6) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_MSEC)), self->_inputQueue, ^{
                    [self dispatchFingerEventWithIndex:3 identity:3 portraitX:px portraitY:py touching:NO isMove:NO fromEdgeTip:NO];
                });
            }
        });
    }
}

/* ==========================================================================
 * Real-Time Packet Processing on _inputQueue (Fixed-Priority 62R)
 * ========================================================================== */

- (void)stopDragTimerOnInputQueue {
    if (_dragTimer) {
        dispatch_source_cancel(_dragTimer);
        _dragTimer = nil;
    }
    _trailingDragScheduled = NO;
}

- (void)flushDragMoveOnInputQueueImmediate:(BOOL)immediate {
    if (!_leftTouchActive || !_dragUnlocked) return;
    CGFloat eps = immediate ? 0.05 : 0.5;
    if (fabs(_cursorX - _touchLastSentX) < eps && fabs(_cursorY - _touchLastSentY) < eps) return;

    double nowSec = MS12NowSeconds();
    double remSec = -1.0;
    double lastVsyncSec = 0.0, period = 1.0 / 60.0;
    if (!immediate && (nowSec - _lastDragDispatchSec) < 0.018) {
        if ([self getVsyncClockNowSec:nowSec outLastVsyncSec:&lastVsyncSec outPeriodSec:&period]) {
            double phaseOffset = 0.0110;
            double minNext = _lastDragDispatchSec + 0.012;
            double ref = fmax(nowSec, minNext);
            double k = ceil((ref - lastVsyncSec - phaseOffset) / period - 1e-6);
            if (k < 0.0) k = 0.0;
            double tTarget = lastVsyncSec + k * period + phaseOffset;
            if (tTarget < minNext) {
                tTarget += period;
            }
            if (nowSec < tTarget) {
                remSec = tTarget - nowSec;
            }
        } else {
            const double kFallbackDragInterval = 0.0155;
            double elapsed = nowSec - _lastDragDispatchSec;
            if (elapsed < kFallbackDragInterval) {
                remSec = kFallbackDragInterval - elapsed;
            }
        }
    }

    if (remSec > 0.0) {
        if (!_trailingDragScheduled) {
            _trailingDragScheduled = YES;
            int64_t remNs = (int64_t)(remSec * (double)NSEC_PER_SEC);
            if (remNs < 1 * NSEC_PER_MSEC) remNs = 1 * NSEC_PER_MSEC;
            if (!_dragTimer) {
                _dragTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _inputQueue);
                __weak MS12SpringBoardMouseController *weakSelf = self;
                dispatch_source_set_event_handler(_dragTimer, ^{
                    MS12SpringBoardMouseController *strongSelf = weakSelf;
                    if (!strongSelf) return;
                    strongSelf->_trailingDragScheduled = NO;
                    [strongSelf flushDragMoveOnInputQueueImmediate:YES];
                });
                dispatch_source_set_timer(_dragTimer,
                                          dispatch_time(DISPATCH_TIME_NOW, remNs),
                                          DISPATCH_TIME_FOREVER,
                                          500 * NSEC_PER_USEC);
                dispatch_resume(_dragTimer);
            } else {
                dispatch_source_set_timer(_dragTimer,
                                          dispatch_time(DISPATCH_TIME_NOW, remNs),
                                          DISPATCH_TIME_FOREVER,
                                          500 * NSEC_PER_USEC);
            }
        }
        return;
    }

    if (_dragTimer && _trailingDragScheduled) {
        dispatch_source_set_timer(_dragTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        _trailingDragScheduled = NO;
    }
    _lastDragDispatchSec = nowSec;
    _touchLastSentX = _cursorX;
    _touchLastSentY = _cursorY;
    [self dispatchFingerEventWithIndex:1
                              identity:1
                             portraitX:_cursorX
                             portraitY:_cursorY
                              touching:YES
                                isMove:YES
                           fromEdgeTip:_leftStartedFromEdge];
}

- (void)stopEdgeHoldTimerOnInputQueue {
    if (_edgeHoldTimer) {
        dispatch_source_cancel(_edgeHoldTimer);
        _edgeHoldTimer = nil;
    }
}

- (void)scheduleEdgeHoldCheckOnInputQueue {
    if (!_edgeHoldTimer) {
        _edgeHoldTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _inputQueue);
        __weak MS12SpringBoardMouseController *weakSelf = self;
        dispatch_source_set_event_handler(_edgeHoldTimer, ^{
            MS12SpringBoardMouseController *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (strongSelf->_edgeSwipeMode == 1 && !strongSelf->_edgeSwipeTriggered) {
                CGFloat upDist = strongSelf->_edgeStartUY - strongSelf->_edgeCurUY;
                if (upDist >= 75.0 && (MS12NowSeconds() - strongSelf->_edgeLastMoveSec) >= 0.17) {
                    strongSelf->_edgeSwipeTriggered = YES;
                    [strongSelf presentFloatingDockOrSwitcherOnMainQueue];
                }
            }
            [strongSelf stopEdgeHoldTimerOnInputQueue];
        });
        dispatch_source_set_timer(_edgeHoldTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 190 * NSEC_PER_MSEC),
                                  DISPATCH_TIME_FOREVER,
                                  10 * NSEC_PER_MSEC);
        dispatch_resume(_edgeHoldTimer);
    } else {
        dispatch_source_set_timer(_edgeHoldTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 190 * NSEC_PER_MSEC),
                                  DISPATCH_TIME_FOREVER,
                                  10 * NSEC_PER_MSEC);
    }
}

- (void)handlePacketOnInputQueue:(const MS12Packet *)pkt {
    if (pkt->magic != MS12_MAGIC) return;

    if (pkt->flags & MS12PacketFlagScreenshot) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setupWindowIfNeededOnMainThread];
            UIImage *shot = _UICreateScreenUIImageWithRotation(NO);
            if (shot) {
                NSData *png = UIImagePNGRepresentation(shot);
                [png writeToFile:@"/var/tmp/ms12_screen.png" atomically:YES];
                chmod("/var/tmp/ms12_screen.png", 0666);
            }
        });
        return;
    }

    if (pkt->flags & MS12PacketFlagDeviceRemoved) {
        [self cancelAllActiveInteractionsOnInputQueue];
        atomic_store_explicit(&_cursorAllowedVisible, false, memory_order_release);
        bool wasHidden = atomic_exchange_explicit(&_targetIdleHidden, true, memory_order_acq_rel);
        if (!wasHidden) {
            [self wakeRenderThread];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (atomic_load_explicit(&self->_targetIdleHidden, memory_order_acquire)) {
                    [self stopHousekeepingTimerOnMainThread];
                }
            });
        }
        return;
    }

    if (!_prefEnabled) return;
    if (atomic_load_explicit(&_screenIsOff, memory_order_acquire)) return;

    double nowSec = MS12NowSeconds();
    atomic_store_explicit(&_lastActivitySec, nowSec, memory_order_release);

    if (pkt->flags & MS12PacketFlagPing) {
        atomic_store_explicit(&_cursorAllowedVisible, true, memory_order_release);
        [self scheduleCursorUIUpdate];
        return;
    }

    long long o = atomic_load_explicit(&_cachedOrientation, memory_order_relaxed);
    BOOL moved = NO;
    BOOL needsUIUpdate = NO;

    _pendingCoalescedCount = 1;

    if (pkt->flags & MS12PacketFlagAbsolute) {
        _cursorX = fmin(fmax(pkt->dx, 0.0f), 1.0f) * _screenW;
        _cursorY = fmin(fmax(pkt->dy, 0.0f), 1.0f) * _screenH;
        moved = YES;
    } else if ((pkt->flags & MS12PacketFlagRelative) && (pkt->dx != 0.0f || pkt->dy != 0.0f)) {
        double speed = sqrt((double)pkt->dx * pkt->dx + (double)pkt->dy * pkt->dy);
        double dt = (_lastMotionSec > 0.0) ? (nowSec - _lastMotionSec) : 0.008;
        _lastMotionSec = nowSec;
        if (dt > 0.080) {
            dt = 0.008;
        } else {
            if (dt < 0.004) dt = 0.004;
            if (dt > 0.020) dt = 0.020;
        }
        double speedRate = (speed / dt) * 0.008;
        double gain  = _prefPointerSpeed * (1.0 + _prefPointerAccel * fmin(speedRate * 0.085, 1.8));
        if (_prefSmoothMovement && speedRate < 1.5) {
            gain *= (0.85 + 0.15 * (speedRate / 1.5));
        }
        CGFloat pdx = 0, pdy = 0;
        MS12MapUserDelta((CGFloat)(pkt->dx * gain), (CGFloat)(pkt->dy * gain), o, &pdx, &pdy);

        /* Direct 1:1 lossless cursor integration (no IIR attenuation or stale carry-over) */
        _cursorX = fmin(fmax(_cursorX + pdx, 0.0), _screenW);
        _cursorY = fmin(fmax(_cursorY + pdy, 0.0), _screenH);
        moved = YES;
    }

    if (moved) {
        atomic_store_explicit(&_sharedCursorX, (double)_cursorX, memory_order_relaxed);
        atomic_store_explicit(&_sharedCursorY, (double)_cursorY, memory_order_relaxed);
        needsUIUpdate = YES;

        if (_edgeSwipeMode != 0 && !_edgeSwipeTriggered) {
            CGFloat ux = 0, uy = 0, uw = 0, uh = 0;
            MS12GetUserPoint(_cursorX, _cursorY, _screenW, _screenH, o, &ux, &uy, &uw, &uh);
            _edgeCurUX = ux;
            _edgeCurUY = uy;
            _edgeLastMoveSec = nowSec;
            if (_edgeSwipeMode == 1 && (_edgeStartUY - _edgeCurUY) >= 75.0) {
                [self scheduleEdgeHoldCheckOnInputQueue];
            } else if (_edgeSwipeMode == 2 && (_edgeCurUY - _edgeStartUY) >= 48.0) {
                _edgeSwipeTriggered = YES;
                [self performButtonAction:MS12ButtonActionControlCenter];
            } else if (_edgeSwipeMode == 3 && (_edgeCurUY - _edgeStartUY) >= 58.0) {
                _edgeSwipeTriggered = YES;
                [self performButtonAction:MS12ButtonActionNotificationCenter];
            }
        } else if (_leftTouchActive) {
            BOOL isLeftReleasePacket = ((_buttons & (1U << 0)) != 0) && ((pkt->buttons & (1U << 0)) == 0);
            if (!_dragUnlocked) {
                if (!isLeftReleasePacket) {
                    CGFloat deadzone = _prefClickStabilizer ? 6.5 : 0.0;
                    CGFloat ddx = _cursorX - _downOriginX;
                    CGFloat ddy = _cursorY - _downOriginY;
                    if ((ddx * ddx + ddy * ddy) >= (deadzone * deadzone)) {
                        _dragUnlocked = YES;
                        [self flushDragMoveOnInputQueueImmediate:YES];
                    }
                }
            } else {
                [self flushDragMoveOnInputQueueImmediate:NO];
            }
        }
    }

    uint32_t prevBtns = _buttons;
    uint32_t curBtns  = pkt->buttons;
    if (curBtns != prevBtns) {
        _buttons = curBtns;
        atomic_store_explicit(&_sharedButtons, curBtns, memory_order_relaxed);
        needsUIUpdate = YES;

        BOOL leftWasDown = (prevBtns & (1U << 0)) != 0;
        BOOL leftIsDown  = (curBtns  & (1U << 0)) != 0;

        if (leftIsDown && !leftWasDown) {
            if (_pendingTapUp) {
                /* Rapid double-click: flush previous tap's touchUp immediately before new touchDown! */
                _pendingTapUp = NO;
                _tapGeneration++;
                [self dispatchFingerEventWithIndex:1 identity:1 portraitX:_pendingTapUpX portraitY:_pendingTapUpY touching:NO isMove:NO fromEdgeTip:NO];
            }
            if (_scrollTouchActive) {
                if (!_scrollRunwayResetPending) {
                    [self dispatchFingerEventWithIndex:_scrollFingerId identity:_scrollFingerId portraitX:_scrollCurX portraitY:_scrollCurY touching:NO isMove:NO fromEdgeTip:NO];
                }
                _scrollTouchActive = NO;
                _scrollRunwayResetPending = NO;
                [self stopScrollTimerOnInputQueue];
            }

            CGFloat ux = 0, uy = 0, uw = 0, uh = 0;
            MS12GetUserPoint(_cursorX, _cursorY, _screenW, _screenH, o, &ux, &uy, &uw, &uh);

            _edgeSwipeMode = 0;
            _edgeSwipeTriggered = NO;
            [self stopEdgeHoldTimerOnInputQueue];
            if (_prefEdgeGestures) {
                const CGFloat kBottomBezel = 24.0;
                const CGFloat kTopBezel    = 18.0;
                if (uy >= (uh - kBottomBezel)) {
                    _edgeSwipeMode = 1;
                } else if (uy <= kTopBezel) {
                    _edgeSwipeMode = (ux >= uw * 0.70) ? 2 : 3;
                }
            }

            if (_edgeSwipeMode != 0) {
                _edgeStartUX = _edgeCurUX = ux;
                _edgeStartUY = _edgeCurUY = uy;
                _edgeLastMoveSec = nowSec;
                _leftTouchActive = NO;
            } else {
                CGFloat downX = _cursorX;
                CGFloat downY = _cursorY;
                BOOL isEdge = NO;
                if (_prefEdgeGestures) {
                    const CGFloat kSideSnap = 10.0;
                    if (downX <= kSideSnap) { downX = 0.0; isEdge = YES; }
                    else if (downX >= _screenW - kSideSnap) { downX = _screenW; isEdge = YES; }
                    if (downY <= kSideSnap) { downY = 0.0; isEdge = YES; }
                    else if (downY >= _screenH - kSideSnap) { downY = _screenH; isEdge = YES; }
                }

                _leftTouchActive = YES;
                _dragUnlocked = isEdge || !_prefClickStabilizer;
                _leftStartedFromEdge = isEdge;
                _downTimeSec = nowSec;
                _downOriginX = downX;
                _downOriginY = downY;
                _touchLastSentX = downX;
                _touchLastSentY = downY;
                _lastDragDispatchSec = nowSec;
                [self dispatchFingerEventWithIndex:1 identity:1 portraitX:downX portraitY:downY touching:YES isMove:NO fromEdgeTip:isEdge];
            }
        } else if (!leftIsDown && leftWasDown) {
            if (_edgeSwipeMode != 0) {
                [self stopEdgeHoldTimerOnInputQueue];
                CGFloat ux = 0, uy = 0, uw = 0, uh = 0;
                MS12GetUserPoint(_cursorX, _cursorY, _screenW, _screenH, o, &ux, &uy, &uw, &uh);
                CGFloat upDist = _edgeStartUY - uy;
                if (!_edgeSwipeTriggered && _edgeSwipeMode == 1) {
                    if (upDist >= 130.0) {
                        [self performButtonAction:MS12ButtonActionHome];
                    } else if (upDist >= 32.0) {
                        [self presentFloatingDockOrSwitcherOnMainQueue];
                    } else {
                        CGFloat tx = _cursorX, ty = _cursorY;
                        [self dispatchFingerEventWithIndex:1 identity:1 portraitX:tx portraitY:ty touching:YES isMove:NO fromEdgeTip:NO];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 24 * NSEC_PER_MSEC), _inputQueue, ^{
                            [self dispatchFingerEventWithIndex:1 identity:1 portraitX:tx portraitY:ty touching:NO isMove:NO fromEdgeTip:NO];
                        });
                    }
                } else if (!_edgeSwipeTriggered) {
                    CGFloat edx = ux - _edgeStartUX;
                    CGFloat edy = uy - _edgeStartUY;
                    if ((edx * edx + edy * edy) < 100.0) {
                        CGFloat tx = _cursorX, ty = _cursorY;
                        [self dispatchFingerEventWithIndex:1 identity:1 portraitX:tx portraitY:ty touching:YES isMove:NO fromEdgeTip:NO];
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 24 * NSEC_PER_MSEC), _inputQueue, ^{
                            [self dispatchFingerEventWithIndex:1 identity:1 portraitX:tx portraitY:ty touching:NO isMove:NO fromEdgeTip:NO];
                        });
                    }
                }
                _edgeSwipeMode = 0;
                _edgeSwipeTriggered = NO;
            } else if (_leftTouchActive) {
                BOOL wasDrag = _dragUnlocked;
                if (wasDrag) {
                    [self flushDragMoveOnInputQueueImmediate:YES];
                }
                /* If click never left the 6.5pt stabilizer zone, lift at exact _downOrigin so UIScrollView sees 0.0pt tap! */
                CGFloat upX = wasDrag ? _cursorX : _downOriginX;
                CGFloat upY = wasDrag ? _cursorY : _downOriginY;
                _leftTouchActive = NO;
                _dragUnlocked = NO;
                _leftStartedFromEdge = NO;
                _trailingDragScheduled = NO;
                if (_dragTimer) {
                    dispatch_source_set_timer(_dragTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
                }

                double elapsed = nowSec - _downTimeSec;
                if (!wasDrag && elapsed < 0.022) {
                    /* Ensure ultra-fast BLE microswitch bursts span >= 1 VSync (22ms) so UIControls never miss highlight/tap */
                    int64_t remNs = (int64_t)((0.022 - elapsed) * (double)NSEC_PER_SEC);
                    _pendingTapUp = YES;
                    _pendingTapUpX = upX;
                    _pendingTapUpY = upY;
                    uint64_t gen = ++_tapGeneration;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, remNs), _inputQueue, ^{
                        if (self->_pendingTapUp && self->_tapGeneration == gen) {
                            self->_pendingTapUp = NO;
                            [self dispatchFingerEventWithIndex:1 identity:1 portraitX:upX portraitY:upY touching:NO isMove:NO fromEdgeTip:NO];
                        }
                    });
                } else {
                    [self dispatchFingerEventWithIndex:1 identity:1 portraitX:upX portraitY:upY touching:NO isMove:NO fromEdgeTip:NO];
                }
            }
        }

        if ((curBtns & (1U << 1)) && !(prevBtns & (1U << 1))) {
            [self performButtonAction:_prefRightAction];
        }
        if ((curBtns & (1U << 2)) && !(prevBtns & (1U << 2))) {
            [self performButtonAction:_prefMiddleAction];
        }
        if ((curBtns & (1U << 3)) && !(prevBtns & (1U << 3))) {
            [self performButtonAction:_prefSideBackAction];
        }
        if ((curBtns & (1U << 4)) && !(prevBtns & (1U << 4))) {
            [self performButtonAction:_prefSideForwardAction];
        }
        atomic_store_explicit(&_synthInteractionActive, (_buttons != 0 || _leftTouchActive || _scrollTouchActive), memory_order_release);
    }

    BOOL hasWheel = (pkt->wheelY != 0.0f || pkt->wheelX != 0.0f);
    if (needsUIUpdate || hasWheel) {
        atomic_store_explicit(&_cursorAllowedVisible, true, memory_order_release);
        [self scheduleCursorUIUpdate];
    }

    if (hasWheel) {
        [self handleScrollWheelOnInputQueueY:pkt->wheelY wheelX:pkt->wheelX orientation:o];
    }
}

/* ==========================================================================
 * Screen Power Off / Wake Recovery
 * ========================================================================== */

- (void)cancelAllActiveInteractionsOnInputQueue {
    if (_pendingTapUp) {
        _pendingTapUp = NO;
        _tapGeneration++;
        [self dispatchFingerEventWithIndex:1 identity:1 portraitX:_pendingTapUpX portraitY:_pendingTapUpY touching:NO isMove:NO fromEdgeTip:NO];
    }
    if (_leftTouchActive) {
        [self dispatchFingerEventWithIndex:1 identity:1 portraitX:_touchLastSentX portraitY:_touchLastSentY touching:NO isMove:NO fromEdgeTip:NO];
        _leftTouchActive = NO;
        _dragUnlocked = NO;
        _leftStartedFromEdge = NO;
        _trailingDragScheduled = NO;
    }
    if (_scrollTouchActive) {
        if (!_scrollRunwayResetPending) {
            [self dispatchFingerEventWithIndex:_scrollFingerId identity:_scrollFingerId portraitX:_scrollCurX portraitY:_scrollCurY touching:NO isMove:NO fromEdgeTip:NO];
        }
        _scrollTouchActive = NO;
        _scrollRunwayResetPending = NO;
    }
    [self stopDragTimerOnInputQueue];
    [self stopScrollTimerOnInputQueue];
    [self stopEdgeHoldTimerOnInputQueue];
    _edgeSwipeMode = 0;
    _edgeSwipeTriggered = NO;
    atomic_store_explicit(&_realFingerCurrentlyDown, false, memory_order_release);
    _buttons = 0;
    atomic_store_explicit(&_sharedButtons, 0, memory_order_relaxed);
    atomic_store_explicit(&_synthInteractionActive, false, memory_order_release);
}

- (void)onScreenWillTurnOff {
    bool wasOff = atomic_exchange_explicit(&_screenIsOff, true, memory_order_acq_rel);
    _lastOffEventSec = MS12NowSeconds();
    _pendingPostWakeRefresh = YES;
    atomic_store_explicit(&_displayLinkRunning, false, memory_order_seq_cst);
    [self wakeRenderThread];
    if ([NSThread isMainThread]) {
        [self stopHousekeepingTimerOnMainThread];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self stopHousekeepingTimerOnMainThread];
        });
    }
    dispatch_async(_inputQueue, ^{
        [self cancelAllActiveInteractionsOnInputQueue];
    });
    if (!wasOff) {
        MS12Log("SpringBoard", @"Screen turning off — paused off-main-thread DisplayLink and cleared active touches");
    }
}

- (void)recoverAfterScreenWakeOnMainThread {
    [self startRenderThreadIfNeeded];
    [self setupWindowIfNeededOnMainThread];
    MS12CursorWindow *win = nil;
    os_unfair_lock_lock(&_layerLock);
    win = _window;
    os_unfair_lock_unlock(&_layerLock);

    CALayer *winLayer = nil;
    if (win) {
        win.windowLevel = 10000000.0;
        if (win.hidden) {
            win.hidden = NO;
        }
        if (win.layer.contentsScale != _screenScale) {
            win.layer.contentsScale = _screenScale;
        }
        if (win.layer.rasterizationScale != _screenScale) {
            win.layer.rasterizationScale = _screenScale;
        }
        CGRect expectedFrame = CGRectMake(0.0, 0.0, _screenW, _screenH);
        if (!CGAffineTransformIsIdentity(win.transform) || !CGRectEqualToRect(win.frame, expectedFrame)) {
            win.transform = CGAffineTransformIdentity;
            win.frame = expectedFrame;
        }
        winLayer = win.layer;
    }

    if (winLayer && [winLayer respondsToSelector:@selector(context)]) {
        CAContext *caCtx = [winLayer context];
        if (caCtx && [caCtx respondsToSelector:@selector(setCommitPriority:)]) {
            caCtx.commitPriority = 1000;
        }
    }

    [self refreshOrientationFromMainThreadForced:YES];
    double nowSec = MS12NowSeconds();
    atomic_store_explicit(&_lastActivitySec, nowSec, memory_order_release);
    atomic_store_explicit(&_needsDisplayLinkRecreate, true, memory_order_release);
    atomic_store_explicit(&_needsLayerStyleSync, true, memory_order_release);

    if (!atomic_load_explicit(&_targetIdleHidden, memory_order_acquire)) {
        [self ensureHousekeepingTimerOnMainThread];
    }

    if ((nowSec - _lastSenderResolveSec) > 1.0) {
        _lastSenderResolveSec = nowSec;
        dispatch_async(_inputQueue, ^{
            self->_multitouchSenderID = 0;
            [self resolveMultitouchSenderID];
        });
    }

    [self wakeRenderThread];

    __weak MS12SpringBoardMouseController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MS12SpringBoardMouseController *strongSelf = weakSelf;
        if (!strongSelf || atomic_load_explicit(&strongSelf->_screenIsOff, memory_order_acquire)) return;
        atomic_store_explicit(&strongSelf->_needsDisplayLinkRecreate, true, memory_order_release);
        atomic_store_explicit(&strongSelf->_needsLayerStyleSync, true, memory_order_release);
        [strongSelf wakeRenderThread];
    });
}

- (void)onScreenWillTurnOn {
    bool wasOff = atomic_exchange_explicit(&_screenIsOff, false, memory_order_acq_rel);
    _lastWakeEventSec = MS12NowSeconds();
    if (wasOff) {
        _pendingPostWakeRefresh = YES;
        MS12Log("SpringBoard", @"Screen waking up — recovering DisplayLink & notifying BTLEServer");
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFSTR(MS12_SCREEN_WAKE_NOTIFY),
                                             NULL,
                                             NULL,
                                             true);
        [self recoverAfterScreenWakeOnMainThread];
    }
}

- (void)onScreenDidTurnOn {
    bool wasOff = atomic_exchange_explicit(&_screenIsOff, false, memory_order_acq_rel);
    if (wasOff) {
        _lastWakeEventSec = MS12NowSeconds();
    }
    if (wasOff || _pendingPostWakeRefresh) {
        _pendingPostWakeRefresh = NO;
        if (wasOff) {
            MS12Log("SpringBoard", @"Screen woke (didTurnOn) — recovering DisplayLink & notifying BTLEServer");
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFSTR(MS12_SCREEN_WAKE_NOTIFY),
                                                 NULL,
                                                 NULL,
                                                 true);
        }
        [self recoverAfterScreenWakeOnMainThread];
    }
}

- (void)onDeferredScreenUnblankDone {
    if (!atomic_load_explicit(&_screenIsOff, memory_order_acquire) && _pendingPostWakeRefresh) {
        _pendingPostWakeRefresh = NO;
        [self recoverAfterScreenWakeOnMainThread];
    }
}

- (void)onHousekeepingTimer:(NSTimer *)timer {
    double nowSec = MS12NowSeconds();
    if (!_backlightClass) {
        _backlightClass = objc_getClass("SBBacklightController");
    }
    if (_backlightClass && [_backlightClass respondsToSelector:@selector(sharedInstanceIfExists)]) {
        SBBacklightController *bl = [_backlightClass sharedInstanceIfExists];
        if (bl && [bl respondsToSelector:@selector(screenIsOn)]) {
            BOOL isOn = [bl screenIsOn];
            BOOL pendingUnblank = ([bl respondsToSelector:@selector(isPendingScreenUnblankAfterCACommit)] &&
                                   [bl isPendingScreenUnblankAfterCACommit]);
            bool trackedOff = atomic_load_explicit(&_screenIsOff, memory_order_acquire);
            if (isOn && trackedOff && (nowSec - _lastOffEventSec) > 1.5) {
                [self onScreenDidTurnOn];
            } else if (!isOn && !trackedOff && !pendingUnblank &&
                       (nowSec - _lastWakeEventSec) > 0.8) {
                [self onScreenWillTurnOff];
            }
        }
    }

    if (atomic_load_explicit(&_screenIsOff, memory_order_acquire)) {
        [self stopHousekeepingTimerOnMainThread];
        return;
    }

    [self refreshOrientationFromMainThreadForced:NO];

    double lastSec = atomic_load_explicit(&_lastActivitySec, memory_order_acquire);
    if ((nowSec - lastSec) < 1.5 && (nowSec - _lastIdleResetSec) >= 4.0) {
        _lastIdleResetSec = nowSec;
        if (!_idleCoordinatorClass) {
            _idleCoordinatorClass = objc_getClass("SBIdleTimerGlobalCoordinator");
        }
        if (_idleCoordinatorClass && [_idleCoordinatorClass respondsToSelector:@selector(sharedInstanceIfExists)]) {
            SBIdleTimerGlobalCoordinator *idle = [_idleCoordinatorClass sharedInstanceIfExists];
            if (idle && [idle respondsToSelector:@selector(resetIdleTimerForReason:)]) {
                [idle resetIdleTimerForReason:@"MS12MouseActivity"];
            }
        }
    }

    uint32_t btns = atomic_load_explicit(&_sharedButtons, memory_order_relaxed);
    if (_prefAutoHideOnIdle && btns == 0 && (nowSec - lastSec) > _prefAutoHideSeconds) {
        /* Re-verify _lastActivitySec right before hiding to avoid racing concurrent input */
        if (atomic_load_explicit(&_lastActivitySec, memory_order_acquire) == lastSec) {
            atomic_store_explicit(&_cursorAllowedVisible, false, memory_order_release);
            atomic_store_explicit(&_targetIdleHidden, true, memory_order_release);
            [self wakeRenderThread];
            [self stopHousekeepingTimerOnMainThread];
        }
    }
}

- (void)drainPacketsFromSocketOnInputQueue:(int)fd {
    uint8_t buf[256];
    /* Coalesce back-to-back relative motion packets within a single kernel wakeup */
    MS12Packet merged = {0};
    BOOL hasMergedMove = NO;
    int mergedCount = 0;
    while (true) {
        ssize_t n = recv(fd, buf, sizeof(buf), 0);
        if (n < (ssize_t)sizeof(MS12Packet)) break;
        const MS12Packet *p = (const MS12Packet *)buf;
        if (p->magic != MS12_MAGIC) continue;

        uint32_t expectedBtns = hasMergedMove ? merged.buttons : self->_buttons;
        BOOL isPureMove = ((p->flags == MS12PacketFlagRelative) &&
                           p->wheelY == 0.0f && p->wheelX == 0.0f &&
                           p->buttons == expectedBtns);
        if (isPureMove) {
            if (!hasMergedMove) {
                merged = *p;
                hasMergedMove = YES;
                mergedCount = 1;
            } else {
                merged.dx += p->dx;
                merged.dy += p->dy;
                mergedCount++;
            }
        } else {
            if (hasMergedMove) {
                self->_pendingCoalescedCount = mergedCount;
                [self handlePacketOnInputQueue:&merged];
                hasMergedMove = NO;
                mergedCount = 0;
            }
            self->_pendingCoalescedCount = 1;
            [self handlePacketOnInputQueue:p];
        }
    }
    if (hasMergedMove) {
        self->_pendingCoalescedCount = mergedCount;
        [self handlePacketOnInputQueue:&merged];
    }
}

- (void)startUDPListener {
    dispatch_async(_inputQueue, ^{
        if (self->_unixSock < 0) {
            unlink(MS12_INPUT_SOCK_PATH);
            int ufd = socket(AF_UNIX, SOCK_DGRAM, 0);
            if (ufd >= 0) {
                int urcvbuf = 32768;
                setsockopt(ufd, SOL_SOCKET, SO_RCVBUF, &urcvbuf, sizeof(urcvbuf));
                int uflags = fcntl(ufd, F_GETFL, 0);
                fcntl(ufd, F_SETFL, uflags | O_NONBLOCK);

                struct sockaddr_un uaddr;
                memset(&uaddr, 0, sizeof(uaddr));
                uaddr.sun_family = AF_UNIX;
                strlcpy(uaddr.sun_path, MS12_INPUT_SOCK_PATH, sizeof(uaddr.sun_path));

                if (bind(ufd, (struct sockaddr *)&uaddr, sizeof(uaddr)) == 0) {
                    chmod(MS12_INPUT_SOCK_PATH, 0666);
                    self->_unixSock = ufd;
                    self->_unixSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)ufd, 0, self->_inputQueue);
                    dispatch_source_set_event_handler(self->_unixSource, ^{
                        [self drainPacketsFromSocketOnInputQueue:ufd];
                    });
                    dispatch_resume(self->_unixSource);
                    MS12Log("SpringBoard", @"Listening for mouse HID packets on AF_UNIX %s (fixed-priority 58R queue)", MS12_INPUT_SOCK_PATH);
                } else {
                    MS12Log("SpringBoard", @"WARN: bind(%s) failed (errno=%d)", MS12_INPUT_SOCK_PATH, errno);
                    close(ufd);
                }
            }
        }

        if (self->_udpSock >= 0) return;

        int fd = socket(AF_INET, SOCK_DGRAM, 0);
        if (fd < 0) {
            MS12Log("SpringBoard", @"ERROR: socket(AF_INET, SOCK_DGRAM) failed");
            return;
        }

        int yes = 1;
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, sizeof(yes));
        int rcvbuf = 32768;
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvbuf, sizeof(rcvbuf));
        int flags = fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);

        struct sockaddr_in addr;
        memset(&addr, 0, sizeof(addr));
        addr.sin_family = AF_INET;
        addr.sin_port = htons(MS12_UDP_PORT);
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

        if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
            MS12Log("SpringBoard", @"ERROR: bind(127.0.0.1:%d) failed", MS12_UDP_PORT);
            close(fd);
            return;
        }

        self->_udpSock = fd;
        self->_udpSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, self->_inputQueue);
        dispatch_source_set_event_handler(self->_udpSource, ^{
            [self drainPacketsFromSocketOnInputQueue:fd];
        });
        dispatch_resume(self->_udpSource);
        MS12Log("SpringBoard", @"Listening for mouse HID packets on fixed-priority 58R queue (127.0.0.1:%d)", MS12_UDP_PORT);
    });
}

- (instancetype)init {
    if ((self = [super init])) {
        _udpSock = -1;
        _unixSock = -1;
        _scrollFingerId = 2;
        _scrollRunwayResetPending = NO;
        _lastMotionSec = 0.0;
        _layerLock = OS_UNFAIR_LOCK_INIT;
        _screenW = 768.0;
        _screenH = 1024.0;
        _screenScale = 2.0;
        _cursorX = 384.0;
        _cursorY = 512.0;
        _lastAppliedOrientation = -1;
        _lastRenderOrientation = -1;
        _lastRenderStyle = (MS12CursorStyle)-1;
        _layerCurrentlyHidden = YES;
        _lastRenderedX = -1.0;
        _lastRenderedY = -1.0;
        _lastRenderedBtns = UINT32_MAX;
        atomic_init(&_sharedCursorX, 384.0);
        atomic_init(&_sharedCursorY, 512.0);
        atomic_init(&_sharedButtons, 0);
        atomic_init(&_cachedOrientation, UIInterfaceOrientationPortrait);
        atomic_init(&_sharedCursorStyle, (NSInteger)MS12CursorStyleArrow);
        atomic_init(&_localVsyncMachTime, 0ULL);
        atomic_init(&_localVsyncPeriodSec, 1.0 / 60.0);
        atomic_init(&_targetIdleHidden, true);
        atomic_init(&_cursorAllowedVisible, false);
        atomic_init(&_needsLayerStyleSync, true);
        atomic_init(&_needsDisplayLinkRecreate, false);
        atomic_init(&_renderThreadReady, false);
        atomic_init(&_cursorFrameDirty, false);
        atomic_init(&_screenIsOff, false);
        atomic_init(&_displayLinkRunning, false);
        atomic_init(&_lastDisplayLinkTickSec, 0.0);
        atomic_init(&_lastCommitSec, 0.0);
        atomic_init(&_lastActivitySec, MS12NowSeconds());
        atomic_init(&_controllerStarted, false);
        atomic_init(&_realFingerCurrentlyDown, false);
        atomic_init(&_synthInteractionActive, false);
        atomic_init(&_monitorShouldHideOnTouch, true);
        atomic_init(&_synthTouchTSHead, 0);
        for (uint32_t i = 0; i < MS12_SYNTH_TOUCH_TS_RING_SIZE; i++) {
            atomic_init(&_synthTouchTS[i], 0ULL);
        }
        _pendingCoalescedCount = 1;
        _hasLowLatencyTx = [CATransaction respondsToSelector:@selector(setLowLatency:)];
        _prefAutoHideOnIdle = YES;
        _prefAutoHideSeconds = 12.0;
        _prefHideOnScreenTouch = YES;

        _inputQueue = MS12CreateFixedPrioritySerialQueue("com.mcpengu.mousesupport12.input", 58);
        dispatch_queue_attr_t monAttr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        _touchMonitorQueue = dispatch_queue_create("com.mcpengu.mousesupport12.touchmon", monAttr);

        [self reloadPreferences];

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        MS12DarwinPrefsCallback,
                                        CFSTR(MS12_PREFS_NOTIFY_NAME),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)self,
                                        MS12DarwinCenterCallback,
                                        CFSTR(MS12_CENTER_NOTIFY),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)resetWindowAfterLaunch {
    os_unfair_lock_lock(&_layerLock);
    CALayer *oldLayer = _cursorLayer;
    MS12CursorWindow *oldWindow = _window;
    _cursorLayer = nil;
    _window = nil;
    _lastAppliedLayerPtr = 0;
    _lastAppliedPack = nil;
    _spritePack = nil;
    os_unfair_lock_unlock(&_layerLock);

    if (oldLayer) {
        [oldLayer removeFromSuperlayer];
    }
    if (oldWindow) {
        oldWindow.hidden = YES;
    }
    _lastAppliedOrientation = -1;
    [self setupWindowIfNeededOnMainThread];
    [self refreshOrientationFromMainThreadForced:YES];
    dispatch_async(_inputQueue, ^{
        [self resolveMultitouchSenderID];
        [self updateTouchMonitorOnInputQueue];
    });
    [self startUDPListener];
}

- (void)ensureStartedAfterLaunch {
    if (!_started) {
        [self start];
    } else {
        [self resetWindowAfterLaunch];
    }
}

- (void)start {
    if (_started) {
        [self startRenderThreadIfNeeded];
        [self setupWindowIfNeededOnMainThread];
        return;
    }
    _started = YES;
    atomic_store_explicit(&_controllerStarted, true, memory_order_release);
    if (!_backlightClass) {
        _backlightClass = objc_getClass("SBBacklightController");
    }
    if (_backlightClass && [_backlightClass respondsToSelector:@selector(sharedInstanceIfExists)]) {
        SBBacklightController *bl = [_backlightClass sharedInstanceIfExists];
        if (bl && [bl respondsToSelector:@selector(screenIsOn)]) {
            atomic_store_explicit(&_screenIsOff, ![bl screenIsOn], memory_order_release);
        }
    }
    [self startRenderThreadIfNeeded];
    [self setupWindowIfNeededOnMainThread];
    [self refreshOrientationFromMainThreadForced:YES];
    dispatch_async(_inputQueue, ^{
        [self resolveMultitouchSenderID];
        [self updateTouchMonitorOnInputQueue];
    });
    [self startUDPListener];
}

@end

/* ==========================================================================
 * SpringBoard Lifecycle Hook
 * ========================================================================== */

%group SpringBoardCursorHooks

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[MS12SpringBoardMouseController sharedInstance] ensureStartedAfterLaunch];
    });
}

- (void)noteInterfaceOrientationChanged:(long long)orientation duration:(double)duration updateMirroredDisplays:(BOOL)displays force:(BOOL)force logMessage:(id)msg {
    %orig;
    MS12SpringBoardMouseController *ctrl = [MS12SpringBoardMouseController sharedInstance];
    [ctrl applyOrientationChange:orientation];
    dispatch_async(dispatch_get_main_queue(), ^{
        [ctrl refreshOrientationFromMainThreadForced:NO];
    });
}

- (void)noteInterfaceOrientationChanged:(long long)orientation force:(BOOL)force logMessage:(id)msg {
    %orig;
    MS12SpringBoardMouseController *ctrl = [MS12SpringBoardMouseController sharedInstance];
    [ctrl applyOrientationChange:orientation];
    dispatch_async(dispatch_get_main_queue(), ^{
        [ctrl refreshOrientationFromMainThreadForced:NO];
    });
}

%end

%hook SBBacklightController

- (void)_notifyObserversWillAnimateToFactor:(float)factor source:(long long)source {
    %orig;
    if (factor <= 0.0f) {
        [[MS12SpringBoardMouseController sharedInstance] onScreenWillTurnOff];
    } else {
        [[MS12SpringBoardMouseController sharedInstance] onScreenWillTurnOn];
    }
}

- (void)_notifyObserversDidAnimateToFactor:(float)factor source:(long long)source {
    %orig;
    if (factor <= 0.0f) {
        [[MS12SpringBoardMouseController sharedInstance] onScreenWillTurnOff];
    } else {
        [[MS12SpringBoardMouseController sharedInstance] onScreenDidTurnOn];
    }
}

- (void)_deferredScreenUnblankDone {
    %orig;
    [[MS12SpringBoardMouseController sharedInstance] onDeferredScreenUnblankDone];
}

%end

%end /* group SpringBoardCursorHooks */

%ctor {
    @autoreleasepool {
        MS12Log("ctor", @"Loaded into SpringBoard (v1.0.0)");
        %init(SpringBoardCursorHooks);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if ([UIApplication sharedApplication] != nil) {
                [[MS12SpringBoardMouseController sharedInstance] start];
            }
        });
    }
}
