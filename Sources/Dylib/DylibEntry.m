// DylibEntry.m
// Automatic constructor hook when injected into Dota 2 Mobile .ipa via KSign ("Add Library / Inject Dylib")

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

__attribute__((constructor))
static void Dota2M4KeyMapperBootstrap(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSLog(@"[Dota2M4Mapper] Dylib loaded via KSign inside target game process.");
        Class edgeClass = NSClassFromString(@"Dota2M4KeyMapper.EdgePanController");
        Class keyClass = NSClassFromString(@"Dota2M4KeyMapper.KeymapEngine");
        Class bridgeClass = NSClassFromString(@"Dota2M4KeyMapper.Dota2M4TouchBridge");

        if (edgeClass && keyClass && bridgeClass) {
            static id sharedBridge = nil;
            static id sharedEdge = nil;
            static id sharedKeymap = nil;

            sharedBridge = [[bridgeClass alloc] init];
            sharedEdge = [[edgeClass alloc] init];
            sharedKeymap = [[keyClass alloc] init];

            [sharedEdge setValue:sharedBridge forKey:@"touchBridge"];
            [sharedKeymap setValue:sharedBridge forKey:@"touchBridge"];

            SEL startEdgeSel = NSSelectorFromString(@"startListening");
            SEL startKeySel = NSSelectorFromString(@"startKeyboardCapture");

            if ([sharedEdge respondsToSelector:startEdgeSel]) {
                ((void (*)(id, SEL))[sharedEdge methodForSelector:startEdgeSel])(sharedEdge, startEdgeSel);
            }
            if ([sharedKeymap respondsToSelector:startKeySel]) {
                ((void (*)(id, SEL))[sharedKeymap methodForSelector:startKeySel])(sharedKeymap, startKeySel);
            }
        }
    });
}
