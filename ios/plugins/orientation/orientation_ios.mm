#import "orientation_ios.h"
#import <UIKit/UIKit.h>

// 学正式版：只在启动时单次请求初始左横屏（LandscapeRight，
// 手机顶部向左倒、灵动岛在左），之后完全交给系统。
// 工程 orientation=sensor_landscape 双向支持，左右自由翻转。
// 无周期请求、无重力判定、无状态机——二次处理正是双翻根源。
static BOOL g_requested = NO;

static void request_once(void) {
    if (@available(iOS 16.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.interfaceOrientation == UIInterfaceOrientationLandscapeRight) continue;
            UIWindowSceneGeometryPreferencesIOS *pref =
                [[UIWindowSceneGeometryPreferencesIOS alloc]
                    initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscapeRight];
            [ws requestGeometryUpdateWithPreferences:pref errorHandler:nil];
            for (UIWindow *w in ws.windows) {
                [w.rootViewController setNeedsUpdateOfSupportedInterfaceOrientations];
            }
        }
    }
}

void orientation_force_landscape_right(void) {
    // 全程只发一次：启动初始左，之后自由翻转不再干预
    if (g_requested) return;
    g_requested = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ request_once(); });
}

void orientation_lock_landscape_right(void) {
    orientation_force_landscape_right();
}

void orientation_unlock(void) {
    // 无锁定可解，保留兼容空实现
}
