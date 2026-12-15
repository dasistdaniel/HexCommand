#include "entity.h"

#include <godot_cpp/core/class_db.hpp>

using namespace godot;

static const char *ARMOR_KEYS[Entity::ARMOR_N] = { "inf", "veh", "bld", "air" };

void Entity::set_def(const Dictionary &v) {
	def = v;
	slots = v.get("slots", 0);
	speed = v.get("speed", 0.0);
	power = v.get("power", 0.0);
	reach = v.get("range", 0);
	min_reach = v.get("min_range", 0);
	dmg = v.get("dmg", 0.0);
	rof = v.get("rof", 0.0);
	weapon = v.get("weapon", Variant());
	armed = dmg > 0.0;
	air = v.get("air", false);
	aa = v.get("aa", false);
	sight = v.get("sight", 3);
	const String a = v.get("armor", "");
	infantry = a == "inf";
	armor = ARMOR_VEH;
	const Dictionary table = v.get("vs", Dictionary());
	for (int k = 0; k < ARMOR_N; k++) {
		vs[k] = table.get(ARMOR_KEYS[k], 1.0);
		if (a == ARMOR_KEYS[k]) {
			armor = k;
		}
	}
}

void Entity::set_order(const Dictionary &v) {
	order = v;
	cmd = CMD_NONE;
	order_target = 0;
	if (v.is_empty()) {
		return;
	}
	const String t = v.get("type", "");
	if (t == "move") {
		cmd = CMD_MOVE;
	} else if (t == "amove") {
		cmd = CMD_AMOVE;
	} else if (t == "attack") {
		cmd = CMD_ATTACK;
		order_target = v.get("target", 0);
	} else if (t == "deploy") {
		cmd = CMD_DEPLOY;
	}
}

void Entity::clear_order() {
	set_order(Dictionary());
}

#define BIND_FIELD(m_variant, m_name)                                                     \
	ClassDB::bind_method(D_METHOD("get_" #m_name), &Entity::get_##m_name);                \
	ClassDB::bind_method(D_METHOD("set_" #m_name, "value"), &Entity::set_##m_name);       \
	ADD_PROPERTY(PropertyInfo(Variant::m_variant, #m_name), "set_" #m_name, "get_" #m_name)

#define BIND_READ(m_variant, m_name, m_getter)                                \
	ClassDB::bind_method(D_METHOD(#m_getter), &Entity::m_getter);             \
	ADD_PROPERTY(PropertyInfo(Variant::m_variant, #m_name), "", #m_getter)

void Entity::_bind_methods() {
	BIND_FIELD(INT, id);
	BIND_FIELD(STRING, kind);
	BIND_FIELD(BOOL, is_bld);
	BIND_FIELD(STRING, type);
	BIND_FIELD(DICTIONARY, def);
	BIND_FIELD(INT, owner_id);
	BIND_FIELD(FLOAT, hp);
	BIND_FIELD(FLOAT, max_hp);
	BIND_FIELD(INT, hex);
	BIND_FIELD(INT, next_hex);
	BIND_FIELD(VECTOR3, to_pos);
	BIND_FIELD(FLOAT, to_speed);
	BIND_FIELD(INT, goal);
	BIND_FIELD(ARRAY, path);
	BIND_FIELD(VECTOR3, pos);
	BIND_FIELD(VECTOR2, slot);
	BIND_FIELD(BOOL, settled);
	BIND_FIELD(BOOL, at_rest);
	BIND_FIELD(FLOAT, facing);
	BIND_FIELD(FLOAT, aim);
	BIND_FIELD(FLOAT, cooldown);
	BIND_FIELD(FLOAT, scan_t);
	BIND_FIELD(FLOAT, repath_t);
	BIND_FIELD(FLOAT, wait_t);
	BIND_FIELD(INT, target_id);
	BIND_FIELD(DICTIONARY, order);
	BIND_FIELD(INT, auto_mode);
	BIND_FIELD(INT, auto_anchor);
	BIND_FIELD(INT, auto_group);
	BIND_FIELD(INT, squad);
	BIND_FIELD(BOOL, dead);
	BIND_READ(INT, cmd, get_cmd);
	BIND_READ(INT, slots, get_slots);
	BIND_READ(FLOAT, speed, get_speed);
	BIND_READ(FLOAT, power, get_power);
	BIND_READ(INT, reach, get_reach);
	BIND_READ(INT, min_reach, get_min_reach);
	BIND_READ(BOOL, armed, is_armed);
	BIND_READ(BOOL, air, is_air);
	BIND_READ(BOOL, aa, is_aa);
	BIND_READ(BOOL, infantry, is_infantry);
	ClassDB::bind_method(D_METHOD("is_unit"), &Entity::is_unit);
	ClassDB::bind_integer_constant(get_class_static(), "", "CMD_NONE", CMD_NONE);
	ClassDB::bind_integer_constant(get_class_static(), "", "CMD_MOVE", CMD_MOVE);
	ClassDB::bind_integer_constant(get_class_static(), "", "CMD_AMOVE", CMD_AMOVE);
	ClassDB::bind_integer_constant(get_class_static(), "", "CMD_ATTACK", CMD_ATTACK);
	ClassDB::bind_integer_constant(get_class_static(), "", "CMD_DEPLOY", CMD_DEPLOY);
}
