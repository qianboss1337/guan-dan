#include "battery_plugin.h"
#include "battery_ios.h"
#include "core/config/engine.h"
#include "core/object/class_db.h"

Battery *Battery::instance = nullptr;

Battery *Battery::get_singleton() {
	return instance;
}

void Battery::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_level"), &Battery::get_level);
	ClassDB::bind_method(D_METHOD("is_charging"), &Battery::is_charging);
}

int Battery::get_level() {
	return battery_ios_level_percent();
}

bool Battery::is_charging() {
	return battery_ios_is_charging() != 0;
}

Battery::Battery() {
	instance = this;
	battery_ios_enable_monitoring();
}

Battery::~Battery() {
	if (instance == this) {
		instance = nullptr;
	}
}

void init_battery() {
	Battery *battery = memnew(Battery);
	Engine::get_singleton()->add_singleton(
			Engine::Singleton("Battery", battery));
}

void deinit_battery() {
	Battery *battery = Battery::get_singleton();
	if (battery != nullptr) {
		Engine::get_singleton()->remove_singleton("Battery");
		memdelete(battery);
	}
}
