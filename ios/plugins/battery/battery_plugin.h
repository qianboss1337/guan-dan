#pragma once
#include "core/object/class_db.h"
#include "core/object/object.h"

class Battery : public Object {
	GDCLASS(Battery, Object);

	static Battery *instance;

protected:
	static void _bind_methods();

public:
	static Battery *get_singleton();
	int get_level();
	bool is_charging();

	Battery();
	~Battery();
};

void init_battery();
void deinit_battery();
