#pragma once
// Spielstände fürs Netz packen und einspielen. Der Server hat je Empfänger ein NetSnap: es merkt
// sich, was dieser schon weiß, und schickt nur Änderungen. Das setzt voraus, dass die Pakete
// zuverlässig und in der richtigen Reihenfolge ankommen. Nach reset() folgt wieder ein voller Stand.

#include "sim_core.h"

namespace godot {

class NetSnap : public RefCounted {
	GDCLASS(NetSnap, RefCounted)

	// Was der Empfänger über ein Objekt weiß, in Übertragungsgenauigkeit
	struct Rec {
		int id = 0;
		uint16_t hex = 0, x = 0, z = 0, hp = 0;
		uint8_t y = 0, facing = 0, aim = 0, mark = 0;
	};

	PackedStringArray types;   // auf Server und Client gleich, siehe NetProto
	Array defs;                // Werte aus Defs, passend zu types
	PackedStringArray weapons;
	std::vector<Rec> known;    // nach ID sortiert
	std::vector<uint32_t> known_tiles;
	bool full = true;          // nächster Stand ist ein voller

protected:
	static void _bind_methods();

public:
	void setup(const PackedStringArray &type_names, const Array &type_defs, const PackedStringArray &weapon_names);
	void reset();
	bool is_full() const { return full; }
	// Was sich für Spieler pid geändert hat; nur, was sein Team sieht
	PackedByteArray write(const Ref<SimCore> &core, int pid, bool with_grid, const Array &events);
	// Stand einspielen, false = Daten kaputt
	bool apply(const Ref<SimCore> &core, int pid, const PackedByteArray &data);
};

} // namespace godot
