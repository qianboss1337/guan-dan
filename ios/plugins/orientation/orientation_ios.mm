#import "orientation_ios.h"
#import <UIKit/UIKit.h>

// 强制界面转到 LandscapeRight（手机顶部向左倒、灵动岛在左）。
// Godot 视图控制器 supportedInterfaceOrientations 跟随
// DisplayServer orientation：SCREEN_REVERSE_LANDSCAPE 时 iPhone 返回
// MaskLandscapeRight（单向锁定），SCREEN_SENSOR_LANDSCAPE 时返回
// MaskLandscape（双向，系统按传感器选边）。
// Hayden 实测时序「先左转、再右转、又左转」根因：插件请求生效转左，
// 但启动动画播完 GDScript 立即切 sensor_landscape，此时手机姿态
// 还没稳定在左横屏，系统按传感器切到 LandscapeLeft（往右），
// 用户再把手机转左才回来。修法：启动动画+进首页稳定前保持锁定
// （本插件周期请求 + GDScript 不切 sensor），用户持续右姿态才 unlock。
static BOOL g_locked = NO;
static BOOL g_lock_loop_running = NO;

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

static void lock_loop(void) {
    if (!g_locked) {
        g_lock_loop_running = NO;
        return;
    }
    request_once();
    // 锁定期间每 0.25 秒周期请求，被传感器/系统切走立即拉回左横屏
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ lock_loop(); });
}

void orientation_lock_landscape_right(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        g_locked = YES;
        request_once();
        if (!g_lock_loop_running) {
            g_lock_loop_running = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ lock_loop(); });
        }
    });
}

void orientation_unlock(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        g_locked = NO;
    });
}

void orientation_force_landscape_right(void) {
    // 兼容旧调用：等同锁定（启动期调用），放开由 GDScript 意图确认后 unlock
    orientation_lock_landscape_right();
}
