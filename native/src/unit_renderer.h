#pragma once
// Bereitet alle Einheiten fürs Zeichnen vor: geglättete Bewegung, Sichtbarkeit, Bildausschnitt.
// WorldView (scripts/world_view.gd) liefert die Stände der Simulation und die Modelle, gezeichnet
// wird in Gruppen (MultiMesh), je Einheitentyp und Spieler eine.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/plane.hpp>
#include <godot_cpp/variant/rid.hpp>

#include <unordered_map>
#include <vector>

namespace godot {

class UnitRenderer : public RefCounted {
	GDCLASS(UnitRenderer, RefCounted)

	struct Unit {
		int id = 0;
		int group = 0;
		int owner = 0;
		int ring = 0;       // 0 = Infanterie, 1 = Fahrzeug (Größe des Auswahlrings)
		bool air = false;
		int hex = 0;
		Vector3 target;     // Stand der Simulation
		float facing = 0;
		float aim = 0;
		float hp = 0;
		Vector3 pos;        // geglättet, so wird gezeichnet
		float rot = 0;
		float turret = 0;   // relativ zum Rumpf
		float spin = 0;     // Rotor
		bool seen = false;  // nicht im Nebel
		bool shown = false; // nicht im Nebel und im Bild
		bool selected = false;
		unsigned stamp = 0; // letzter Stand, in dem sie vorkam
	};

	struct Mesh {
		RID rid;
		int capacity = 0;
		int used = 0;
		PackedFloat32Array buffer;
		float *w = nullptr; // nur während update()
	};

	struct Group {
		Mesh body;
		Mesh part;          // Turm oder Rotor, rid leer = keiner
		Vector3 part_pos;
		bool rotor = false;
		int total = 0;
	};

	std::vector<Unit> units;
	std::unordered_map<int, int> index; // ID -> Platz in units
	std::vector<Group> groups;
	Mesh rings[2];
	PackedByteArray forest; // je Feld: 1 = Wald
	float scale = 1.0f;
	unsigned stamp = 0;

	const Unit *find(int id) const;
	static void reserve(Mesh &m, int count);
	static void write(Mesh &m, float c, float s, float scale, const Vector3 &origin);
	static void flush(Mesh &m);

protected:
	static void _bind_methods();

public:
	void setup(const PackedByteArray &forest_tiles, float unit_scale, const RID &ring_small, const RID &ring_big);
	int add_group(const RID &body, const RID &part, const Vector3 &part_pos, bool rotor);
	void add_unit(int id, int group, int owner, int ring, bool air, int hex, const Vector3 &pos, float facing, float aim);
	// Neuen Stand übernehmen. Gibt die Nummern zurück, die hier noch unbekannt sind (neue Einheiten
	// und Gebäude); was in ids fehlt, wird entfernt. vals: je Objekt hp, Blickrichtung, Zielrichtung.
	PackedInt32Array sync(const PackedInt32Array &ids, const PackedInt32Array &hexes, const PackedVector3Array &pos,
			const PackedFloat32Array &vals);
	// Ein Bild vorbereiten. open: je Spieler 1 = immer zu sehen; sight: Sichtstufe je Feld
	void update(float delta, const Array &edges, const PackedByteArray &open, const PackedByteArray &sight,
			const PackedInt32Array &selected);
	bool has(int id) const;
	bool is_seen(int id) const;
	bool is_shown(int id) const;
	Vector3 get_pos(int id) const;
	float get_rot(int id) const;
	int count() const;
};

} // namespace godot
