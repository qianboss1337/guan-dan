#pragma once
// iOS 电量读取（纯 UIKit，不依赖 Godot 头文件，可单独语法检查）
#ifdef __cplusplus
extern "C" {
#endif
void battery_ios_enable_monitoring(void);
// 返回 0-100 整数百分比，未知返回 -1
int battery_ios_level_percent(void);
// 充电中或已充满返回 1，否则 0
int battery_ios_is_charging(void);
#ifdef __cplusplus
}
#endif
