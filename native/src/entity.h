#pragma once
// Einheit oder Gebäude in der Simulation (reine Daten, keine Grafik). In GDScript als Klasse
// "Entity" mit denselben Feldern zu benutzen.

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

// Feld mit Lese- und Schreibfunktion für GDScript
#define ENTITY_FIELD(m_type, m_name, m_default) \
	m_type m_name = m_default;                  \
	m_type get_##m_name() const { return m_name; } \
	void set_##m_name(m_type v) { m_name = v; }

class Entity : public RefCounted {
	GDCLASS(Entity, RefCounted)

protected:
	static void _bind_methods();

public:
	enum Cmd { CMD_NONE, CMD_MOVE, CMD_AMOVE, CMD_ATTACK, CMD_DEPLOY };
	enum Armor { ARMOR_INF, ARMOR_VEH, ARMOR_BLD, ARMOR_AIR, ARMOR_N };

	ENTITY_FIELD(int, id, 0)
	ENTITY_FIELD(bool, is_bld, false)
	ENTITY_FIELD(String, type, String())
	ENTITY_FIELD(int, owner_id, 0)
	ENTITY_FIELD(double, hp, 1.0)
	ENTITY_FIELD(double, max_hp, 1.0)
	ENTITY_FIELD(int, hex, -1)              // aktuelles Feld
	ENTITY_FIELD(int, next_hex, -1)         // reserviertes Nachbarfeld während der Bewegung
	ENTITY_FIELD(Vector3, to_pos, Vector3()) // wohin sie gerade läuft: Mitte von next_hex oder ihr Platz im Feld
	ENTITY_FIELD(double, to_speed, 0.0)     // Tempo auf dem Weg dorthin
	ENTITY_FIELD(int, goal, -1)
	ENTITY_FIELD(Array, path, Array())      // Felder bis zum Ziel
	ENTITY_FIELD(Vector3, pos, Vector3())
	ENTITY_FIELD(Vector2, slot, Vector2())  // Position innerhalb des Feldes
	ENTITY_FIELD(bool, settled, false)
	ENTITY_FIELD(bool, at_rest, false)      // steht genau auf seinem Platz, muss nicht bewegt werden
	ENTITY_FIELD(double, facing, 0.0)
	ENTITY_FIELD(double, aim, 0.0)
	ENTITY_FIELD(double, cooldown, 0.0)
	ENTITY_FIELD(double, scan_t, 0.0)
	ENTITY_FIELD(double, repath_t, 0.0)
	ENTITY_FIELD(double, wait_t, 0.0)
	ENTITY_FIELD(int, target_id, 0)
	ENTITY_FIELD(int, auto_mode, 0)         // 0 aus, 1 defensiv, 2 offensiv, 3 aggressiv, 4 Front-Offensive, 5 Front halten, 6 Basis schützen, 7 Ressourcenjäger
	ENTITY_FIELD(int, auto_anchor, -1)      // Mittelpunkt des Einsatzgebiets
	ENTITY_FIELD(int, auto_group, 0)
	ENTITY_FIELD(int, squad, 0)             // Verband 1-9, 0 = keiner
	ENTITY_FIELD(bool, dead, false)

	// Werte aus Defs: set_def() legt die oft gebrauchten in eigenen Feldern ab
	Dictionary def;
	int slots = 0;
	double speed = 0.0;
	double power = 0.0;
	int reach = 0;
	int min_reach = 0;
	bool armed = false;
	bool air = false;
	bool aa = false;
	bool infantry = false;
	int sight = 3;
	double dmg = 0.0;
	double rof = 0.0;
	double vs[ARMOR_N] = { 1.0, 1.0, 1.0, 1.0 }; // Schadensfaktor je Rüstungsklasse
	int armor = ARMOR_VEH;
	Variant weapon;

	// {"type": "move"/"amove"/"attack"/"deploy", ...}, leer = kein Befehl. Immer ganz ersetzen,
	// nicht einzelne Einträge ändern: cmd und order_target sind daraus abgeleitet.
	Dictionary order;
	int cmd = CMD_NONE;
	int order_target = 0;

	// zuletzt geprüftes Ziel: von held_from aus ist es auf held_at in Reichweite (spart die
	// Prüfung, solange sich beide nicht bewegen)
	int held_id = 0;
	int held_from = -1;
	int held_at = -1;

	String get_kind() const { return is_bld ? "building" : "unit"; }
	void set_kind(const String &v) { is_bld = v == "building"; }
	Dictionary get_def() const { return def; }
	void set_def(const Dictionary &v);
	Dictionary get_order() const { return order; }
	void set_order(const Dictionary &v);
	void clear_order();
	int get_cmd() const { return cmd; }
	int get_slots() const { return slots; }
	double get_speed() const { return speed; }
	double get_power() const { return power; }
	int get_reach() const { return reach; }
	int get_min_reach() const { return min_reach; }
	bool is_armed() const { return armed; }
	bool is_air() const { return air; }
	bool is_aa() const { return aa; }
	bool is_infantry() const { return infantry; }
	bool is_unit() const { return !is_bld; }
};

} // namespace godot
