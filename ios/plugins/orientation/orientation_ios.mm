#import "orientation_ios.h"
#import <UIKit/UIKit.h>

// 强制界面转到 LandscapeRight（手机顶部向左倒、灵动岛在左）。
// Godot 的 supportedInterfaceOrientations 在 sensor_landscape 下返回双向掩码，
// iOS 从竖屏启动时自行选边（实测总选 LandscapeLeft 往右翻），plist 初始方向
// 不决定最终方向。用 UIWindowScene 几何更新显式请求 LandscapeRight 兜底；
// 请求是一次性的，之后双向掩码仍允许左右自由翻转。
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
    dispatch_async(dispatch_get_main_queue(), ^{
        request_once();
        // 启动早期 scene 可能还没连上/窗口未就绪，延迟重试几次
        for (NSNumber *d in @[@0.3, @0.8, @1.5]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ request_once(); });
        }
    });
}
