# Orientation iOS 插件

启动锁定左横屏（LandscapeRight，灵动岛在左）：UIWindowScene
requestGeometryUpdateWithPreferences 显式请求。插件 init 时即锁定，
锁定期间每 0.25 秒周期请求，被传感器/系统切走立即拉回；
GDScript 用户持续右横屏姿态确认后调 unlock_orientation() 放开，再切
SCREEN_SENSOR_LANDSCAPE 左右自由翻转。

时序根因（Hayden 实测先左转、再右转、又左转）：插件请求生效转左，
但启动动画播完立即切 sensor_landscape，手机姿态未稳定时系统按
传感器切到 LandscapeLeft（往右）。所以启动动画+进首页稳定前
必须保持锁定、不切 sensor，稳定后一次性放开。

GDScript 接口：lock_landscape_right() / unlock_orientation()，
force_landscape_right() 兼容旧调用（等同锁定）。
无插件时 GDScript 降级只靠 DisplayServer SCREEN_REVERSE_LANDSCAPE
周期重申 + 延迟切 sensor。

liborientation.a 不进仓库，CI 打包时现场编译（arm64），方法同 Battery 插件：
编译 orientation_plugin.cpp + orientation_ios.mm 后 ar rcs 成
ios/plugins/orientation/liborientation.a，必须在导出 Xcode 工程之前完成。
export_presets.cfg iOS 预设已加 plugins/Orientation=true。
