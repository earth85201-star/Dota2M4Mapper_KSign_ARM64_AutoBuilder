// DylibEntry.m
// Automatic constructor hook when injected into Dota 2 Mobile .ipa via KSign ("Add Library / Inject Dylib")

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

__attribute__((constructor))
static void Dota2M4KeyMapperBootstrap(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSLog(@"[Dota2M4Mapper] Dylib loaded via KSign inside target game process.");
        Class runtimeClass = NSClassFromString(@"Dota2M4DylibRuntime");
        if (!runtimeClass) {
            runtimeClass = NSClassFromString(@"Dota2M4KeyMapper.Dota2M4DylibRuntime");
        }
        SEL startSel = NSSelectorFromString(@"start");
        if (runtimeClass && [runtimeClass respondsToSelector:startSel]) {
            ((void (*)(id, SEL))objc_msgSend)(runtimeClass, startSel);
        } else {
            NSLog(@"[Dota2M4Mapper] Failed to locate Dota2M4DylibRuntime.");
        }
    });
}
