# Orientation iOS 插件

正式版方向代码搬入（YiQiLaiGuanDanNativeApp.swift）：
动态 orientationLock mask 唯一权威 + 根控制器
supportedInterfaceOrientations 返回该 mask + 动画结束
lockLandscape 请求双向横屏。Godot 根控制器无法子类替换，
插件 init 时 method swizzling 给 GodotViewController 加上
supportedInterfaceOrientations / shouldAutorotate /
preferredInterfaceOrientationForPresentation。
启动动画期 mask=竖屏+横屏，动画播完 GDScript 单次调用
request_landscape()：mask 改双向横屏（左右自由翻），
延到下一轮 runloop setNeedsUpdate + requestGeometryUpdate。
无周期请求、无重力判定、无状态机。

工程 orientation=sensor，plist 支持竖屏+左右横屏、
初始 LandscapeRight（灵动岛在左）。
force_landscape_right() / lock_landscape_right() 兼容旧调用，
等同 request_landscape()；unlock_orientation() 空实现。

liborientation.a 不进仓库，CI 打包时现场编译（arm64），方法同 Battery 插件：
编译 orientation_plugin.cpp + orientation_ios.mm 后 ar rcs 成
ios/plugins/orientation/liborientation.a，必须在导出 Xcode 工程之前完成。
export_presets.cfg iOS 预设已加 plugins/Orientation=true。
