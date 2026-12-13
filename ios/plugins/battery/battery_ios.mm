#import <UIKit/UIKit.h>
#include "battery_ios.h"
#include <cmath>

void battery_ios_enable_monitoring(void) {
	[UIDevice currentDevice].batteryMonitoringEnabled = YES;
}

int battery_ios_level_percent(void) {
	UIDevice *device = [UIDevice currentDevice];
	if (!device.batteryMonitoringEnabled) {
		device.batteryMonitoringEnabled = YES;
	}
	float level = device.batteryLevel; // 0.0-1.0，未知为 -1.0
	if (level < 0.0f) {
		return -1;
	}
	int percent = (int)lroundf(level * 100.0f);
	if (percent < 0) {
		percent = 0;
	}
	if (percent > 100) {
		percent = 100;
	}
	return percent;
}

int battery_ios_is_charging(void) {
	UIDeviceBatteryState state = [UIDevice currentDevice].batteryState;
	return (state == UIDeviceBatteryStateCharging ||
			state == UIDeviceBatteryStateFull)
			? 1
			: 0;
}
