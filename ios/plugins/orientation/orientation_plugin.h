#pragma once
#include "core/object/class_db.h"
#include "core/object/object.h"

class Orientation : public Object {
	GDCLASS(Orientation, Object);

	static Orientation *instance;

protected:
	static void _bind_methods();

public:
	static Orientation *get_singleton();
	void force_landscape_right();

	Orientation();
	~Orientation();
};

void init_orientation();
void deinit_orientation();
