#include "entity.h"
#include "net_snap.h"
#include "sim_core.h"
#include "unit_renderer.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

static void init(ModuleInitializationLevel level) {
	if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		GDREGISTER_CLASS(Entity);
		GDREGISTER_CLASS(SimCore);
		GDREGISTER_CLASS(NetSnap);
		GDREGISTER_CLASS(UnitRenderer);
	}
}

static void deinit(ModuleInitializationLevel level) {}

extern "C" {
GDExtensionBool GDE_EXPORT hexcore_init(GDExtensionInterfaceGetProcAddress get_proc_address,
		GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
	GDExtensionBinding::InitObject obj(get_proc_address, library, initialization);
	obj.register_initializer(init);
	obj.register_terminator(deinit);
	obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return obj.init();
}
}
