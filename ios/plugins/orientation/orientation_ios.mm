#import "orientation_ios.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// 正式版方向代码搬进插件（YiQiLaiGuanDanNativeApp.swift）：
// - AppDelegate.orientationLock 动态 mask 是唯一权威；
// - OrientationHostingController 重写 supportedInterfaceOrientations
//   返回该 mask（根控制器优先级高于 AppDelegate）；
// - 动画结束 lockLandscape：mask=.landscape（左右双向）+
//   setNeedsUpdateOfSupportedInterfaceOrientations +
//   requestGeometryUpdate 双向横屏，延到下一轮 runloop。
// Godot 根控制器类无法子类替换，用 method swizzling 给它加上
// 同样的 supportedInterfaceOrientations / shouldAutorotate /
// preferredInterfaceOrientationForPresentation。
// 启动动画期 mask=竖屏+横屏，动画结束锁双向横屏自由翻。
// 无周期请求、无重力判定、无状态机。
static UIInterfaceOrientationMask g_orientation_lock =
    UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscape;
static BOOL g_landscape_locked = NO;
static BOOL g_swizzled = NO;

static UIInterfaceOrientationMask swizzled_supported(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return g_orientation_lock;
}
static BOOL swizzled_autorotate(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return YES;
}
static UIInterfaceOrientation swizzled_preferred(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return g_orientation_lock == UIInterfaceOrientationMaskLandscape
        ? UIInterfaceOrientationLandscapeRight
        : UIInterfaceOrientationPortrait;
}

static void swizzle_method(Class cls, SEL sel, IMP imp, const char *types) {
    Method m = class_getInstanceMethod(cls, sel);
    if (m) {
        method_setImplementation(m, imp);
    } else {
        class_addMethod(cls, sel, imp, types);
    }
}

static Class godot_root_vc_class(void) {
    // Godot 4 iOS 根控制器；找不到则退回当前窗口根控制器类
    Class cls = NSClassFromString(@"GodotViewController");
    if (cls) return cls;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.rootViewController) return [w.rootViewController class];
        }
    }
    return nil;
}

void orientation_install(void) {
    if (g_swizzled) return;
    Class cls = godot_root_vc_class();
    if (!cls) return;
    swizzle_method(cls, @selector(supportedInterfaceOrientations),
                   (IMP)swizzled_supported, "Q@:");
    swizzle_method(cls, @selector(shouldAutorotate),
                   (IMP)swizzled_autorotate, "B@:");
    swizzle_method(cls, @selector(preferredInterfaceOrientationForPresentation),
                   (IMP)swizzled_preferred, "q@:");
    g_swizzled = YES;
}

static void notify_orientation_change(BOOL requesting) {
    // 正式版 notifyOrientationChange：延到下一轮 runloop，
    // 避开启动动画淡出同一帧抢方向过渡
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                [w.rootViewController
                    setNeedsUpdateOfSupportedInterfaceOrientations];
            }
            if (requesting && @available(iOS 16.0, *)) {
                UIWindowSceneGeometryPreferencesIOS *pref =
                    [[UIWindowSceneGeometryPreferencesIOS alloc]
                        initWithInterfaceOrientations:
                            UIInterfaceOrientationMaskLandscape];
                [ws requestGeometryUpdateWithPreferences:pref
                                            errorHandler:nil];
            }
        }
    });
}

void orientation_request_landscape(void) {
    // 正式版 lockLandscape：只锁一次，mask 改双向横屏并请求
    orientation_install();
    if (g_landscape_locked) return;
    g_landscape_locked = YES;
    g_orientation_lock = UIInterfaceOrientationMaskLandscape;
    notify_orientation_change(YES);
}

void orientation_force_landscape_right(void) {
    orientation_request_landscape();
}

void orientation_lock_landscape_right(void) {
    orientation_request_landscape();
}

void orientation_unlock(void) {
    // 正式版无解锁，保留兼容空实现
}
