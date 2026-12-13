# Orientation iOS 插件

与正式版完全一致：启动动画期不干预方向，动画播完（约 2.3s）由
GDScript 单次调用 request_landscape()，插件请求双向横屏
（UIInterfaceOrientationMaskLandscape），系统按物理姿态选边，
之后左右自由翻转。无周期请求、无重力判定、无状态机。

工程 orientation=sensor_landscape 双向支持，plist 初始
LandscapeRight（灵动岛在左）+ 左右双向支持。
force_landscape_right() / lock_landscape_right() 兼容旧调用，
等同 request_landscape()；unlock_orientation() 空实现。

liborientation.a 不进仓库，CI 打包时现场编译（arm64），方法同 Battery 插件：
编译 orientation_plugin.cpp + orientation_ios.mm 后 ar rcs 成
ios/plugins/orientation/liborientation.a，必须在导出 Xcode 工程之前完成。
export_presets.cfg iOS 预设已加 plugins/Orientation=true。
