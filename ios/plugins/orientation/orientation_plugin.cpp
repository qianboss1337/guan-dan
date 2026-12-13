#include "orientation_plugin.h"
#include "orientation_ios.h"
#include "core/config/engine.h"

Orientation *Orientation::instance = nullptr;

void Orientation::_bind_methods() {
	ClassDB::bind_method(D_METHOD("force_landscape_right"), &Orientation::force_landscape_right);
}

Orientation *Orientation::get_singleton() {
	return instance;
}

void Orientation::force_landscape_right() {
	orientation_force_landscape_right();
}

Orientation::Orientation() {
	instance = this;
}

Orientation::~Orientation() {
	if (instance == this) {
		instance = nullptr;
	}
}

static Orientation *orientation_singleton = nullptr;

void init_orientation() {
	orientation_singleton = memnew(Orientation);
	Engine::get_singleton()->add_singleton(Engine::Singleton("Orientation", Orientation::get_singleton()));
	// 插件初始化即请求左横屏，不等 GDScript _ready
	orientation_force_landscape_right();
}

void deinit_orientation() {
	if (orientation_singleton) {
		memdelete(orientation_singleton);
		orientation_singleton = nullptr;
	}
}
