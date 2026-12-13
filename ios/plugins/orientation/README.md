# Orientation iOS 插件

启动强制左横屏（LandscapeRight，灵动岛在左）：UIWindowScene
requestGeometryUpdateWithPreferences 显式请求，启动早期延迟重试。
GDScript 通过 Engine.get_singleton("Orientation").force_landscape_right() 调用，
插件 init 时也会自动请求一次。无插件时 GDScript 降级只靠
DisplayServer SCREEN_REVERSE_LANDSCAPE。

liborientation.a 不进仓库，CI 打包时现场编译（arm64），方法同 Battery 插件：
编译 orientation_plugin.cpp + orientation_ios.mm 后 ar rcs 成
ios/plugins/orientation/liborientation.a，必须在导出 Xcode 工程之前完成。
export_presets.cfg iOS 预设已加 plugins/Orientation=true。
