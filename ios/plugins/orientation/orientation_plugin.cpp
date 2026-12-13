#include "orientation_plugin.h"
#include "orientation_ios.h"
#include "core/config/engine.h"

OrientationPlugin *OrientationPlugin::instance = nullptr;

void OrientationPlugin::_bind_methods() {
	ClassDB::bind_method(D_METHOD("force_landscape_right"), &OrientationPlugin::force_landscape_right);
	ClassDB::bind_method(D_METHOD("lock_landscape_right"), &OrientationPlugin::lock_landscape_right);
	ClassDB::bind_method(D_METHOD("unlock_orientation"), &OrientationPlugin::unlock_orientation);
}

OrientationPlugin *OrientationPlugin::get_singleton() {
	return instance;
}

void OrientationPlugin::force_landscape_right() {
	orientation_force_landscape_right();
}

void OrientationPlugin::lock_landscape_right() {
	orientation_lock_landscape_right();
}

void OrientationPlugin::unlock_orientation() {
	orientation_unlock();
}

OrientationPlugin::OrientationPlugin() {
	instance = this;
}

OrientationPlugin::~OrientationPlugin() {
	if (instance == this) {
		instance = nullptr;
	}
}

static OrientationPlugin *orientation_singleton = nullptr;

void init_orientation() {
	orientation_singleton = memnew(OrientationPlugin);
	Engine::get_singleton()->add_singleton(Engine::Singleton("Orientation", OrientationPlugin::get_singleton()));
	// 插件初始化即锁定左横屏（周期请求），不等 GDScript _ready；
	// GDScript 用户持续右姿态确认后调 unlock_orientation 放开
	orientation_lock_landscape_right();
}

void deinit_orientation() {
	if (orientation_singleton) {
		memdelete(orientation_singleton);
		orientation_singleton = nullptr;
	}
}
