#include "orientation_plugin.h"
#include "orientation_ios.h"
#include "core/config/engine.h"

OrientationPlugin *OrientationPlugin::instance = nullptr;

void OrientationPlugin::_bind_methods() {
	ClassDB::bind_method(D_METHOD("request_landscape"), &OrientationPlugin::request_landscape);
	ClassDB::bind_method(D_METHOD("force_landscape_right"), &OrientationPlugin::force_landscape_right);
	ClassDB::bind_method(D_METHOD("lock_landscape_right"), &OrientationPlugin::lock_landscape_right);
	ClassDB::bind_method(D_METHOD("unlock_orientation"), &OrientationPlugin::unlock_orientation);
}

OrientationPlugin *OrientationPlugin::get_singleton() {
	return instance;
}

void OrientationPlugin::request_landscape() {
	orientation_request_landscape();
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
	// 与正式版一致：初始化不干预方向，启动动画结束由 GDScript 单次请求双向横屏
}

void deinit_orientation() {
	if (orientation_singleton) {
		memdelete(orientation_singleton);
		orientation_singleton = nullptr;
	}
}
