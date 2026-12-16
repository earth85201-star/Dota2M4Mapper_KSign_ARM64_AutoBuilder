// RealTouchBridge.m
// Genuine In-Process UIKit UITouch + UIEvent Synthesizer for KSign Injected Dylib
// Routes real multi-touch events directly into Dota 2 Mobile's normal-level UIWindow / Unity / Metal view!

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

static const NSInteger kDota2M4OverlayTag = 994200;

@interface Dota2M4RealTouchBridge : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UITouch *> *activeTouches;
+ (instancetype)shared;
- (void)beginTouch:(NSInteger)fingerId x:(double)x y:(double)y;
- (void)moveTouch:(NSInteger)fingerId x:(double)x y:(double)y;
- (void)endTouch:(NSInteger)fingerId;
- (void)cancelTouch:(NSInteger)fingerId;
@end

@implementation Dota2M4RealTouchBridge

+ (instancetype)shared {
    static Dota2M4RealTouchBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[Dota2M4RealTouchBridge alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _activeTouches = [NSMutableDictionary dictionary];
    }
    return self;
}

- (UIWindow *)activeKeyWindow {
    UIWindow *bestWindow = nil;
    CGFloat bestArea = -1.0;

    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.isHidden || w.alpha < 0.01) continue;
            if (w.windowLevel != UIWindowLevelNormal) continue;
            CGFloat area = w.bounds.size.width * w.bounds.size.height;
            if (area > bestArea || (area == bestArea && w.isKeyWindow)) {
                bestArea = area;
                bestWindow = w;
            }
        }
    }
    if (bestWindow) return bestWindow;

    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) return w;
            }
            if (ws.windows.firstObject) return ws.windows.firstObject;
        }
    }
    return nil;
}

- (UIView *)gameHitViewInWindow:(UIWindow *)window atPoint:(CGPoint)pt {
    NSMutableArray<UIView *> *pausedOverlays = [NSMutableArray array];
    for (UIView *sub in window.subviews) {
        if (sub.tag == kDota2M4OverlayTag && sub.userInteractionEnabled) {
            sub.userInteractionEnabled = NO;
            [pausedOverlays addObject:sub];
        }
    }
    UIView *hitView = [window hitTest:pt withEvent:nil] ?: window;
    for (UIView *sub in pausedOverlays) {
        sub.userInteractionEnabled = YES;
    }
    return hitView;
}

- (void)runOnMain:(dispatch_block_t)block {
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_async(dispatch_get_main_queue(), block);
    }
}

- (void)markOtherTouchesStationaryExcept:(NSInteger)fingerId timestamp:(NSTimeInterval)now {
    SEL setPhase = sel_registerName("setPhase:");
    SEL setTime = sel_registerName("setTimestamp:");
    for (NSNumber *key in self.activeTouches) {
        if (key.integerValue == fingerId) continue;
        UITouch *other = self.activeTouches[key];
        if ([other respondsToSelector:setPhase]) {
            ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(other, setPhase, UITouchPhaseStationary);
        }
        if ([other respondsToSelector:setTime]) {
            ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(other, setTime, now);
        }
    }
}

- (void)dispatchTouchesEvent {
    UIApplication *app = UIApplication.sharedApplication;
    SEL touchesEventSel = sel_registerName("_touchesEvent");
    if (![app respondsToSelector:touchesEventSel]) return;

    UIEvent *event = ((id (*)(id, SEL))objc_msgSend)(app, touchesEventSel);
    if (!event) return;

    SEL clearSel = sel_registerName("_clearTouches");
    if ([event respondsToSelector:clearSel]) {
        ((void (*)(id, SEL))objc_msgSend)(event, clearSel);
    }

    SEL addTouchSel = sel_registerName("_addTouch:forDelayedDelivery:");
    if ([event respondsToSelector:addTouchSel]) {
        for (UITouch *touch in self.activeTouches.allValues) {
            ((void (*)(id, SEL, id, BOOL))objc_msgSend)(event, addTouchSel, touch, NO);
        }
    }

    [app sendEvent:event];
}

- (void)beginTouch:(NSInteger)fingerId x:(double)x y:(double)y {
    [self runOnMain:^{
        UIWindow *window = [self activeKeyWindow];
        if (!window) return;

        CGFloat w = MAX(1.0, window.bounds.size.width);
        CGFloat h = MAX(1.0, window.bounds.size.height);
        CGFloat cx = MIN(MAX(0.0, (CGFloat)x), w);
        CGFloat cy = MIN(MAX(0.0, (CGFloat)y), h);
        CGPoint pt = CGPointMake(cx, cy);
        UIView *hitView = [self gameHitViewInWindow:window atPoint:pt];

        UITouch *touch = [[UITouch alloc] init];
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;

        [self markOtherTouchesStationaryExcept:fingerId timestamp:now];

        SEL setWin = sel_registerName("setWindow:");
        SEL setView = sel_registerName("setView:");
        SEL setTap = sel_registerName("setTapCount:");
        SEL setIsTap = sel_registerName("setIsTap:");
        SEL setPhase = sel_registerName("setPhase:");
        SEL setTime = sel_registerName("setTimestamp:");
        SEL setLoc = sel_registerName("_setLocationInWindow:resetPrevious:");
        SEL setFirst = sel_registerName("_setIsFirstTouchForView:");
        SEL setRadius = sel_registerName("setMajorRadius:");

        CGFloat adaptiveRadius = MIN(12.0, MAX(6.0, MIN(w, h) * 0.015));
        if ([touch respondsToSelector:setWin]) ((void (*)(id, SEL, id))objc_msgSend)(touch, setWin, window);
        if ([touch respondsToSelector:setView]) ((void (*)(id, SEL, id))objc_msgSend)(touch, setView, hitView);
        if ([touch respondsToSelector:setTap]) ((void (*)(id, SEL, NSUInteger))objc_msgSend)(touch, setTap, 1);
        if ([touch respondsToSelector:setIsTap]) ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, setIsTap, YES);
        if ([touch respondsToSelector:setPhase]) ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, setPhase, UITouchPhaseBegan);
        if ([touch respondsToSelector:setTime]) ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, setTime, now);
        if ([touch respondsToSelector:setLoc]) ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, setLoc, pt, YES);
        if ([touch respondsToSelector:setFirst]) ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, setFirst, YES);
        if ([touch respondsToSelector:setRadius]) ((void (*)(id, SEL, CGFloat))objc_msgSend)(touch, setRadius, adaptiveRadius);

        self.activeTouches[@(fingerId)] = touch;
        [self dispatchTouchesEvent];
    }];
}

- (void)moveTouch:(NSInteger)fingerId x:(double)x y:(double)y {
    [self runOnMain:^{
        UITouch *touch = self.activeTouches[@(fingerId)];
        if (!touch) {
            [self beginTouch:fingerId x:x y:y];
            return;
        }
        UIWindow *window = touch.window ?: [self activeKeyWindow];
        CGFloat w = window ? MAX(1.0, window.bounds.size.width) : 2000.0;
        CGFloat h = window ? MAX(1.0, window.bounds.size.height) : 2000.0;
        CGPoint pt = CGPointMake(MIN(MAX(0.0, (CGFloat)x), w), MIN(MAX(0.0, (CGFloat)y), h));
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;

        [self markOtherTouchesStationaryExcept:fingerId timestamp:now];

        SEL setPhase = sel_registerName("setPhase:");
        SEL setTime = sel_registerName("setTimestamp:");
        SEL setLoc = sel_registerName("_setLocationInWindow:resetPrevious:");

        if ([touch respondsToSelector:setPhase]) ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, setPhase, UITouchPhaseMoved);
        if ([touch respondsToSelector:setTime]) ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, setTime, now);
        if ([touch respondsToSelector:setLoc]) ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, setLoc, pt, NO);

        [self dispatchTouchesEvent];
    }];
}

- (void)endTouch:(NSInteger)fingerId {
    [self runOnMain:^{
        UITouch *touch = self.activeTouches[@(fingerId)];
        if (!touch) return;

        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        [self markOtherTouchesStationaryExcept:fingerId timestamp:now];

        SEL setPhase = sel_registerName("setPhase:");
        SEL setTime = sel_registerName("setTimestamp:");

        if ([touch respondsToSelector:setPhase]) ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, setPhase, UITouchPhaseEnded);
        if ([touch respondsToSelector:setTime]) ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, setTime, now);

        [self dispatchTouchesEvent];
        [self.activeTouches removeObjectForKey:@(fingerId)];
    }];
}

- (void)cancelTouch:(NSInteger)fingerId {
    [self runOnMain:^{
        UITouch *touch = self.activeTouches[@(fingerId)];
        if (!touch) return;

        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        [self markOtherTouchesStationaryExcept:fingerId timestamp:now];

        SEL setPhase = sel_registerName("setPhase:");
        SEL setTime = sel_registerName("setTimestamp:");
        SEL setLoc = sel_registerName("_setLocationInWindow:resetPrevious:");

        // Move touch off-screen BEFORE sending UITouchPhaseCancelled so Unity's StandaloneInputModule
        // sees currentOverGo == nil and can NEVER fire OnPointerClick (e.g., stray Minimap Attack Ping!).
        if ([touch respondsToSelector:setLoc]) {
            ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, setLoc, CGPointMake(-999.0, -999.0), YES);
        }
        if ([touch respondsToSelector:setPhase]) ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, setPhase, UITouchPhaseCancelled);
        if ([touch respondsToSelector:setTime]) ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, setTime, now);

        [self dispatchTouchesEvent];
        [self.activeTouches removeObjectForKey:@(fingerId)];
    }];
}

@end

// Plain C exports invoked directly by Swift via @_silgen_name
void dota2m4_touch_begin(NSInteger fingerId, double x, double y) {
    [[Dota2M4RealTouchBridge shared] beginTouch:fingerId x:x y:y];
}

void dota2m4_touch_move(NSInteger fingerId, double x, double y) {
    [[Dota2M4RealTouchBridge shared] moveTouch:fingerId x:x y:y];
}

void dota2m4_touch_end(NSInteger fingerId) {
    [[Dota2M4RealTouchBridge shared] endTouch:fingerId];
}

void dota2m4_touch_cancel(NSInteger fingerId) {
    [[Dota2M4RealTouchBridge shared] cancelTouch:fingerId];
}
