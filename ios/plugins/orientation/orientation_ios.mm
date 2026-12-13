#import "orientation_ios.h"
#import <UIKit/UIKit.h>
#import <stdatomic.h>
#import <stdint.h>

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
// generation 令牌防双翻竞态：lock 请求/周期循环排队时捕获当前令牌，
// unlock 同步递增令牌使所有已排队未执行的 lock 请求立即失效——
// 否则解锁切 sensor 翻右后，旧 lock 请求才执行把界面拉回左，
// sensor 再翻右，每转一次翻两次（Hayden 实测）。
static atomic_bool g_locked = false;
static atomic_uint_fast64_t g_generation = 0;
static uint64_t g_loop_generation = 0; // 仅主队列访问
static BOOL g_lock_loop_running = NO; // 仅主队列访问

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

static void lock_loop(uint64_t generation) {
    // 执行前校验令牌：unlock 后令牌已变，旧循环直接退出不发请求
    if (generation != atomic_load(&g_generation) || !atomic_load(&g_locked)) {
        if (g_loop_generation == generation) g_lock_loop_running = NO;
        return;
    }
    request_once();
    // 锁定期间每 0.25 秒周期请求，被传感器/系统切走立即拉回左横屏
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ lock_loop(generation); });
}

void orientation_lock_landscape_right(void) {
    // 调用时同步捕获令牌：若随后 unlock 递增令牌，本次排队请求作废
    uint64_t generation = atomic_load(&g_generation);
    atomic_store(&g_locked, true);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (generation != atomic_load(&g_generation) || !atomic_load(&g_locked)) return;
        request_once();
        if (!g_lock_loop_running || g_loop_generation != generation) {
            g_lock_loop_running = YES;
            g_loop_generation = generation;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ lock_loop(generation); });
        }
    });
}

void orientation_unlock(void) {
    // 同步失效：先递增令牌再清锁定，所有已排队 lock 请求/循环
    // 执行时校验令牌不符直接跳过，绝不把界面拉回左
    atomic_fetch_add(&g_generation, 1);
    atomic_store(&g_locked, false);
}

void orientation_force_landscape_right(void) {
    // 兼容旧调用：等同锁定（启动期调用），放开由 GDScript 意图确认后 unlock
    orientation_lock_landscape_right();
}
