// RealTouchBridge.m
// Genuine In-Process UIKit UITouch + UIEvent Synthesizer for KSign Injected Dylib
// Routes real multi-touch events directly into Dota 2 Mobile's UIWindow / Unity / Metal view!

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

@interface Dota2M4RealTouchBridge : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UITouch *> *activeTouches;
+ (instancetype)shared;
- (void)beginTouch:(NSInteger)fingerId x:(double)x y:(double)y;
- (void)moveTouch:(NSInteger)fingerId x:(double)x y:(double)y;
- (void)endTouch:(NSInteger)fingerId;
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
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [self activeKeyWindow];
        if (!window) return;

        CGPoint pt = CGPointMake((CGFloat)x, (CGFloat)y);
        UIView *hitView = [window hitTest:pt withEvent:nil] ?: window;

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

        if ([touch respondsToSelector:setWin]) ((void (*)(id, SEL, id))objc_msgSend)(touch, setWin, window);
        if ([touch respondsToSelector:setView]) ((void (*)(id, SEL, id))objc_msgSend)(touch, setView, hitView);
        if ([touch respondsToSelector:setTap]) ((void (*)(id, SEL, NSUInteger))objc_msgSend)(touch, setTap, 1);
        if ([touch respondsToSelector:setIsTap]) ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, setIsTap, YES);
        if ([touch respondsToSelector:setPhase]) ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, setPhase, UITouchPhaseBegan);
        if ([touch respondsToSelector:setTime]) ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, setTime, now);
        if ([touch respondsToSelector:setLoc]) ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, setLoc, pt, YES);
        if ([touch respondsToSelector:setFirst]) ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, setFirst, YES);

        self.activeTouches[@(fingerId)] = touch;
        [self dispatchTouchesEvent];
    });
}

- (void)moveTouch:(NSInteger)fingerId x:(double)x y:(double)y {
    dispatch_async(dispatch_get_main_queue(), ^{
        UITouch *touch = self.activeTouches[@(fingerId)];
        if (!touch) {
            [self beginTouch:fingerId x:x y:y];
            return;
        }
        CGPoint pt = CGPointMake((CGFloat)x, (CGFloat)y);
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;

        [self markOtherTouchesStationaryExcept:fingerId timestamp:now];

        SEL setPhase = sel_registerName("setPhase:");
        SEL setTime = sel_registerName("setTimestamp:");
        SEL setLoc = sel_registerName("_setLocationInWindow:resetPrevious:");

        if ([touch respondsToSelector:setPhase]) ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, setPhase, UITouchPhaseMoved);
        if ([touch respondsToSelector:setTime]) ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, setTime, now);
        if ([touch respondsToSelector:setLoc]) ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, setLoc, pt, NO);

        [self dispatchTouchesEvent];
    });
}

- (void)endTouch:(NSInteger)fingerId {
    dispatch_async(dispatch_get_main_queue(), ^{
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
    });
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
