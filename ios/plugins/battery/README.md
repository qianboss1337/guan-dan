# Battery iOS 插件

状态栏真实电量：UIDevice batteryMonitoringEnabled / batteryLevel /
batteryState，GDScript 通过 Engine.get_singleton("Battery") 调用
get_level()（0-100，未知 -1）和 is_charging()。无插件时 GDScript
降级只画电池外框。

结构：
- battery.gdip：插件声明（binary=libbattery.a，init/deinit 入口）
- battery_plugin.h/.cpp：Godot Object 单例注册（需 Godot 源码头文件）
- battery_ios.h/.mm：纯 UIKit 电量读取

export_presets.cfg iOS 预设已加 plugins/Battery=true。
libbattery.a 不进仓库，CI 打包时现场编译（arm64）。

## CI workflow 需要新增的步骤（放在「导入资源并导出 iOS Xcode 工程」之前）

```yaml
      - name: 编译 Battery 电量插件（arm64 静态库）
        run: |
          set -e
          curl -L -o godot-src.tar.gz "https://github.com/godotengine/godot/archive/refs/tags/4.4.1-stable.tar.gz"
          tar xzf godot-src.tar.gz
          SRC="godot-4.4.1-stable"
          # 生成插件编译需要的两个头文件（其余用源码自带头文件）
          mkdir -p gen/core/object
          touch gen/core/disabled_classes.gen.h
          python3 -c "import sys; sys.path.insert(0, '$SRC/core/object'); import make_virtuals; make_virtuals.run(['gen/core/object/gdvirtual.gen.inc'], [], {})"
          SDK=$(xcrun --sdk iphoneos --show-sdk-path)
          PLUGIN="ios/plugins/battery"
          CXX="clang++ -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0 -std=c++17 -O2 -Igen -I$SRC -I$SRC/platform/ios -I$PLUGIN"
          $CXX -c "$PLUGIN/battery_plugin.cpp" -o /tmp/battery_plugin.o
          $CXX -fobjc-arc -c "$PLUGIN/battery_ios.mm" -o /tmp/battery_ios.o
          ar rcs "$PLUGIN/libbattery.a" /tmp/battery_plugin.o /tmp/battery_ios.o
          ls -lh "$PLUGIN/libbattery.a"
          rm -rf "$SRC" gen godot-src.tar.gz
```

注意：插件目录在仓库根的 ios/plugins/battery/（Godot 导出时自动扫描
res://ios/plugins 下的 .gdip）。编译必须在导出 Xcode 工程之前完成，
否则导出会因缺 libbattery.a 报错或跳过插件。
