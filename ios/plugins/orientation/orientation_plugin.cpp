#include "orientation_plugin.h"
#include "orientation_ios.h"
#include "core/config/engine.h"

OrientationPlugin *OrientationPlugin::instance = nullptr;

void OrientationPlugin::_bind_methods() {
	ClassDB::bind_method(D_METHOD("force_landscape_right"), &OrientationPlugin::force_landscape_right);
}

OrientationPlugin *OrientationPlugin::get_singleton() {
	return instance;
}

void OrientationPlugin::force_landscape_right() {
	orientation_force_landscape_right();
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
	// 插件初始化即请求左横屏，不等 GDScript _ready
	orientation_force_landscape_right();
}

void deinit_orientation() {
	if (orientation_singleton) {
		memdelete(orientation_singleton);
		orientation_singleton = nullptr;
	}
}
