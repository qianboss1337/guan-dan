#pragma once
#include "core/object/class_db.h"
#include "core/object/object.h"

class OrientationPlugin : public Object {
	GDCLASS(OrientationPlugin, Object);

	static OrientationPlugin *instance;

protected:
	static void _bind_methods();

public:
	static OrientationPlugin *get_singleton();
	void request_landscape();
	void force_landscape_right();
	void lock_landscape_right();
	void unlock_orientation();

	OrientationPlugin();
	~OrientationPlugin();
};

void init_orientation();
void deinit_orientation();
