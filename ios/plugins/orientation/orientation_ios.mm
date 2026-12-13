#import "orientation_ios.h"
#import <UIKit/UIKit.h>

// 与正式版完全一致：启动动画期不干预方向，动画播完（约 2.3s）
// 由 GDScript 单次调用，请求双向横屏（MaskLandscape），系统按
// 物理姿态选边，之后左右自由翻转。无周期请求、无重力判定、
// 无状态机——二次处理正是双翻根源。
static BOOL g_requested = NO;

static void request_landscape_once(void) {
    if (@available(iOS 16.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            UIWindowSceneGeometryPreferencesIOS *pref =
                [[UIWindowSceneGeometryPreferencesIOS alloc]
                    initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscape];
            [ws requestGeometryUpdateWithPreferences:pref errorHandler:nil];
            for (UIWindow *w in ws.windows) {
                [w.rootViewController setNeedsUpdateOfSupportedInterfaceOrientations];
            }
        }
    }
}

void orientation_request_landscape(void) {
    // 全程只发一次：启动动画结束请求双向横屏，延到下一轮 runloop
    // 避开动画淡出竞态（正式版同做法），之后自由翻转不再干预
    if (g_requested) return;
    g_requested = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ request_landscape_once(); });
}

void orientation_force_landscape_right(void) {
    // 兼容旧调用：等同双向横屏请求，不再指定单边
    orientation_request_landscape();
}

void orientation_lock_landscape_right(void) {
    orientation_request_landscape();
}

void orientation_unlock(void) {
    // 无锁定可解，保留兼容空实现
}
