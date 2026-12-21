#pragma once
// Der rechenintensive Teil der Spiellogik: Einheiten bewegen, Ziele suchen, schießen, Felder
// erobern. Gehört zu einem GameState (scripts/game_state.gd), der Befehle, Produktion und Regeln
// rechnet und diese Klasse in jedem Schritt aufruft.
//
// Die Karte gehört dem GDScript-Teil (HexGrid). open() holt ihre Felder für die Dauer einer
// Rechnung, close() gibt die geänderten zurück; dazwischen darf GDScript sie nicht anfassen.

#include "entity.h"

#include <godot_cpp/classes/random_number_generator.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <unordered_map>
#include <vector>

namespace godot {

class SimCore : public RefCounted {
	GDCLASS(SimCore, RefCounted)
	friend class NetSnap;

	struct Player {
		int64_t team = 0;
		bool is_ai = false;
		Dictionary stats;
		PackedByteArray visible;
		PackedByteArray explored;
	};

	// fest, sobald die Karte steht
	int w = 0, h = 0, n = 0;
	std::vector<int> cq, cr;
	std::vector<std::vector<int>> nbs;
	std::vector<int> block;
	int block_n = 0;
	std::vector<std::vector<std::vector<int>>> near_cache;   // Radius -> Feld -> Felder, nah zuerst
	std::vector<std::vector<std::vector<int>>> blocks_cache; // Radius -> Feld -> berührte Blöcke
	PackedVector2Array inf_slots, veh_slots;
	double hex_w = 0, fly_height = 0, cap_base = 0, cap_per_power = 0, cap_max = 0;
	int capacity = 0;

	Object *game = nullptr; // GameState, besitzt uns
	Object *grid = nullptr; // HexGrid des GameState

	// von open() bis close()
	PackedByteArray a_terrain, a_height, a_resource;
	PackedFloat32Array a_px, a_pz, a_tops, a_speeds, a_control;
	PackedInt32Array a_owner, a_capturer, a_building, a_occ;
	const uint8_t *terrain = nullptr, *height = nullptr, *resource = nullptr;
	const float *px = nullptr, *pz = nullptr, *tops = nullptr, *speeds = nullptr;
	float *control = nullptr;
	int32_t *tile_owner = nullptr, *capturer = nullptr, *building = nullptr, *occ = nullptr;
	std::vector<Player> players;
	Array events;
	double time = 0;

	// Stand zu Beginn des Schritts, siehe rebuild()
	std::vector<Ref<Entity>> list;           // alle Objekte in der Reihenfolge ihrer Entstehung
	std::unordered_map<int, Entity *> by_id;
	std::vector<std::vector<Entity *>> hex_units;
	std::vector<int> used_hexes;             // Felder mit Einheiten
	std::vector<int64_t> hex_teams, block_teams; // wer dort etwas stehen hat, ein Bit je Team
	PackedInt32Array teams;                  // Spieler -> Team
	std::vector<double> alarm_t;             // Spieler -> wann zuletzt "Basis wird angegriffen"
	std::vector<double> derrick_alarm_t;     // dasselbe für Fördertürme
	int work_n = 0;
	int work_i = 0;

	void open();
	void close();
	void open_players();
	const std::vector<int> &near(int i, int radius);
	const std::vector<int> &near_blocks(int i, int radius);
	int from_cube(int q, int r) const;
	int pick(double x, double z) const;
	int dist(int a, int b) const;
	bool terrain_ok(int i) const { return terrain[i] <= 1; } // Ebene oder Wald
	bool walkable(int i) const { return terrain_ok(i) && building[i] == 0; }
	Vector3 center(int i) const { return Vector3(px[i], tops[i], pz[i]); }
	bool allied(int a, int b) const;
	bool enemy_on(int hx, int pid) const;
	bool enemy_derrick(int hx, int pid) const; // gegnerischer Förderturm, den pid kennt
	bool is_visible_to(const Entity *e, int pid) const;
	Entity *alive(int id) const;
	int front_kind(int i, int pid) const;    // 0 keine Grenze, 1 zu neutralem, 2 zu gegnerischem Gebiet
	int crowd(int i, int pid) const;         // eigene Einheiten auf dem Feld und direkt daneben
	int front_push(int pid, int from, const Dictionary &claims) const;
	int front_hold(const Entity *lead, const Dictionary &claims) const;
	int base_guard(const Entity *lead, const Dictionary &claims) const;
	int free_hex(int center_hex, int slots);
	std::vector<int> nbs_inward(int i) const;
	Array find_path(int from, int to, int avoid = -1);

	void update_unit(Entity *u, double dt);
	void update_building(Entity *b, double dt);
	void advance(Entity *u, double dt, bool allow_step);
	void advance_air(Entity *u, double dt, bool allow_step);
	void move_to(Entity *u, int dest);
	Vector2 pick_slot(const Entity *u) const;
	bool reaches(const Entity *src, const Entity *t) const;
	Entity *current_target(Entity *src, double dt);
	Entity *find_target(Entity *src);
	void fire(Entity *src, Entity *t);
	void damage(Entity *t, double dmg, Entity *src);
	void kill(Entity *e);
	void count_stat(int pid, const char *key);

protected:
	static void _bind_methods();

public:
	// consts: Werte aus Defs
	void setup(Object *game_state, Object *hex_grid, const Dictionary &consts, const PackedVector2Array &slots_inf,
			const PackedVector2Array &slots_veh);
	// Zu Beginn des Schritts: wer steht wo. full = false übernimmt die Liste vom letzten Mal, wenn
	// sie noch zu ents passt (neue Objekte kamen über add(), verschwundene sind als dead markiert)
	void rebuild(const Dictionary &ents, bool full);
	void add(const Ref<Entity> &e); // seit rebuild() entstandenes Objekt
	Array building_counts(int player_n) const;
	// Objekte abarbeiten: begin_work() legt fest, welche dran sind, work() rechnet bis zum
	// upto-ten und sagt, ob alle fertig sind
	int begin_work();
	bool work(double dt, int upto);
	void capture(double dt);
	// Sicht neu berechnen, pro Team: Verbündete sehen, was die anderen sehen. Nur für Menschen
	void update_visibility();

	bool in_range(const Ref<Entity> &src, const Ref<Entity> &t);
	int free_hex_near(int center_hex, int slots);
	// Auto-Modus: bestes Feld zum Erobern im Einsatzgebiet um anchor, -1 = keins. claims wie bei capture_target
	int auto_target(int pid, int from, int anchor, int level, const Dictionary &claims);
	// Dasselbe für Front-Offensive (4), Front halten (5) und Basis schützen (6), ohne festes
	// Einsatzgebiet. -1 = stehen bleiben
	int post_target(const Ref<Entity> &lead, int level, const Dictionary &claims);

	// Suchen für die KI. Alle liefern die Objekte in der Reihenfolge ihrer Entstehung
	Array units(int pid) const;
	Array armed_units(int pid) const;
	Array idle_units(int pid);                           // bewaffnet, ohne Befehl, Feld gesichert
	Array idle_hunters(int pid);                         // dasselbe für Pioniere als Ressourcenjäger
	bool enemy_near(int hx, int pid);                    // sichtbarer Gegner auf dem Feld oder daneben
	Array buildings(int pid, const String &type) const;  // pid -1 = alle Spieler, type "" = alle
	int count_units(int pid, const String &type) const;  // type "" = alle
	int enemy_air(int pid) const;
	int threat(int pid, int radius); // Feld des ältesten Gegners nahe den Gebäuden von pid, -1 = keiner
	int air_prey(int pid, int from) const; // Feld der nächsten Einheit für Flieger, -1 = keine
	int capture_target(int pid, int from, const PackedInt32Array &resources, const Dictionary &claims,
			const Ref<RandomNumberGenerator> &rng);

	// Stand aller Objekte zum Anzeigen: {"id", "hex", "pos", "val": je Objekt hp, Blickrichtung,
	// Zielrichtung, "mark": Auto-Modus + 8 * Verband, "fresh": [[ID, Typ, Besitzer, Gebäude?], ...]
	// für alle mit höherer Nummer als last_id}
	static Dictionary snapshot(const Dictionary &ents, int last_id);
	// Werte der Objekte from bis from + count aus einem solchen Stand übernehmen
	static void apply(const Dictionary &ents, const Dictionary &frame, int from, int count);
};

} // namespace godot
