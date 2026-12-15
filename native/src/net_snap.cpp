#include "net_snap.h"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

// Was zu einem Objekt folgt
enum { F_NEW = 1, F_POS = 2, F_ROT = 4, F_HP = 8, F_MARK = 16 };

static const double POS_OFF = 4.0;    // Orte von -4 bis 124
static const double POS_STEP = 512.0; // auf 2 mm genau
static const double Y_STEP = 100.0;
static const double HP_STEP = 16.0;   // bis 4095
static const double TURN = 6.283185307179586;

static uint16_t pack16(double v) {
	return (uint16_t)std::clamp(std::lround(v), 0L, 65535L);
}

static uint8_t pack8(double v) {
	return (uint8_t)std::clamp(std::lround(v), 0L, 255L);
}

static uint8_t pack_angle(double a) {
	return (uint8_t)(std::lround(a / TURN * 256.0) & 255);
}

namespace {

struct Out {
	std::vector<uint8_t> b;

	void u8(int v) { b.push_back((uint8_t)v); }
	void u16(int v) {
		u8(v & 255);
		u8(v >> 8);
	}
	// kleine Zahlen brauchen weniger Platz
	void num(uint32_t v) {
		while (v >= 128) {
			u8((v & 127) | 128);
			v >>= 7;
		}
		u8(v);
	}
	void point(const Vector3 &p) {
		u16(pack16((p.x + POS_OFF) * POS_STEP));
		u8(pack8(p.y * Y_STEP));
		u16(pack16((p.z + POS_OFF) * POS_STEP));
	}
};

// Liest nie über das Ende hinaus: danach kommen Nullen, und ok ist false
struct In {
	const uint8_t *p;
	int64_t left;
	bool ok = true;

	int u8() {
		if (left <= 0) {
			ok = false;
			return 0;
		}
		left--;
		return *p++;
	}
	int u16() {
		const int lo = u8();
		return lo | (u8() << 8);
	}
	uint32_t num() {
		uint32_t v = 0;
		for (int shift = 0; shift < 35; shift += 7) {
			const int c = u8();
			v |= uint32_t(c & 127) << shift;
			if (!(c & 128)) {
				return v;
			}
		}
		ok = false;
		return 0;
	}
	Vector3 point() {
		const double x = u16() / POS_STEP - POS_OFF;
		const double y = u8() / Y_STEP;
		const double z = u16() / POS_STEP - POS_OFF;
		return Vector3(x, y, z);
	}
};

} // namespace

void NetSnap::setup(const PackedStringArray &type_names, const Array &type_defs, const PackedStringArray &weapon_names) {
	types = type_names;
	defs = type_defs;
	weapons = weapon_names;
	reset();
}

void NetSnap::reset() {
	known.clear();
	known_tiles.clear();
	full = true;
}

PackedByteArray NetSnap::write(const Ref<SimCore> &core_ref, int pid, bool with_grid, const Array &events) {
	PackedByteArray bytes;
	ERR_FAIL_COND_V(core_ref.is_null(), bytes);
	SimCore &c = *core_ref.ptr();
	c.open();
	if (pid < 0 || pid >= (int)c.players.size()) {
		c.close();
		ERR_FAIL_V(bytes);
	}
	const SimCore::Player &me = c.players[pid];

	// Objekte: beide Listen sind nach ID sortiert und werden nebeneinander durchlaufen
	Out objs;
	std::vector<int> gone;
	std::vector<Rec> now;
	now.reserve(c.list.size());
	size_t old = 0;
	int changed = 0, last = 0;
	for (const Ref<Entity> &e : c.list) {
		if (e->dead || !c.is_visible_to(e.ptr(), pid)) {
			continue;
		}
		Rec r;
		r.id = e->id;
		r.hex = e->hex;
		r.x = pack16((e->pos.x + POS_OFF) * POS_STEP);
		r.y = pack8(e->pos.y * Y_STEP);
		r.z = pack16((e->pos.z + POS_OFF) * POS_STEP);
		r.facing = pack_angle(e->facing);
		r.aim = pack_angle(e->aim);
		r.hp = e->hp > 0.0 ? std::max<uint16_t>(1, pack16(e->hp * HP_STEP)) : 0;
		r.mark = e->owner_id == pid ? e->auto_mode + 8 * e->squad : 0;
		while (old < known.size() && known[old].id < r.id) {
			gone.push_back(known[old++].id);
		}
		int f = F_NEW | F_POS | F_ROT | F_HP | F_MARK;
		if (old < known.size() && known[old].id == r.id) {
			const Rec &k = known[old++];
			f = (k.hex != r.hex || k.x != r.x || k.y != r.y || k.z != r.z ? F_POS : 0) |
					(k.facing != r.facing || k.aim != r.aim ? F_ROT : 0) | (k.hp != r.hp ? F_HP : 0) |
					(k.mark != r.mark ? F_MARK : 0);
		}
		now.push_back(r);
		if (!f) {
			continue;
		}
		changed++;
		objs.num(r.id - last);
		last = r.id;
		objs.u8(f);
		if (f & F_NEW) {
			objs.u8(types.find(e->type));
			objs.u8(e->owner_id);
		}
		if (f & F_POS) {
			objs.u16(r.hex);
			objs.u16(r.x);
			objs.u8(r.y);
			objs.u16(r.z);
		}
		if (f & F_ROT) {
			objs.u8(r.facing);
			objs.u8(r.aim);
		}
		if (f & F_HP) {
			objs.u16(r.hp);
		}
		if (f & F_MARK) {
			objs.u8(r.mark);
		}
	}
	while (old < known.size()) {
		gone.push_back(known[old++].id);
	}
	known.swap(now);

	Out out;
	out.u8(full ? 1 : 0);
	out.num(gone.size());
	last = 0;
	for (int id : gone) {
		out.num(id - last);
		last = id;
	}
	out.num(changed);
	out.b.insert(out.b.end(), objs.b.begin(), objs.b.end());

	// Felder: Besitzer, Eroberer, Kontrolle, Belegung, Sicht
	Out tiles;
	int tile_n = 0;
	if (with_grid || full) {
		const bool all = (int)known_tiles.size() != c.n;
		known_tiles.resize(c.n);
		last = 0;
		for (int i = 0; i < c.n; i++) {
			const uint32_t v = uint32_t(c.tile_owner[i] + 1) | uint32_t(c.capturer[i] + 1) << 4 |
					uint32_t(c.control[i]) << 8 | uint32_t(std::clamp(c.occ[i], 0, 255)) << 16 |
					uint32_t(me.visible[i]) << 24 | uint32_t(me.explored[i]) << 26;
			if (all || known_tiles[i] != v) {
				known_tiles[i] = v;
				tile_n++;
				tiles.num(i - last);
				last = i;
				tiles.u16(v & 0xffff);
				tiles.u16(v >> 16);
			}
		}
	}
	out.num(tile_n);
	out.b.insert(out.b.end(), tiles.b.begin(), tiles.b.end());

	// Ereignisse für die Grafik: Schüsse und Explosionen in Sichtweite
	Out evs;
	int ev_n = 0;
	for (int k = 0; k < events.size(); k++) {
		const Dictionary ev = events[k];
		const int h = ev["h"];
		if (ev["t"] == Variant("shot")) {
			const int h0 = ev["h0"];
			if (me.visible[h] == 0 && me.visible[h0] == 0) {
				continue;
			}
			evs.u8(weapons.find(ev["w"]));
			evs.point(ev["a"]);
			evs.point(ev["b"]);
			evs.u16(h);
			evs.u16(h0);
		} else {
			if (me.visible[h] == 0) {
				continue;
			}
			evs.u8(255);
			evs.point(ev["p"]);
			evs.u8(pack8((double)ev["s"] * 100.0));
			evs.u16(h);
		}
		ev_n++;
	}
	out.num(ev_n);
	out.b.insert(out.b.end(), evs.b.begin(), evs.b.end());
	c.close();
	full = false;
	bytes.resize(out.b.size());
	std::copy(out.b.begin(), out.b.end(), bytes.ptrw());
	return bytes;
}

bool NetSnap::apply(const Ref<SimCore> &core_ref, int pid, const PackedByteArray &data) {
	ERR_FAIL_COND_V(core_ref.is_null(), false);
	SimCore &c = *core_ref.ptr();
	In in{ data.ptr(), data.size() };
	Dictionary ents = c.game->get("ents");
	c.open();
	const int player_n = c.players.size();
	if (pid < 0 || pid >= player_n) {
		c.close();
		ERR_FAIL_V(false);
	}

	auto remove = [&](Entity *e) {
		if (e->is_bld && c.building[e->hex] == e->id) {
			c.building[e->hex] = 0;
		}
		e->dead = true;
		ents.erase(e->id);
	};
	if (in.u8() == 1) {
		for (const Ref<Entity> &e : c.list) {
			if (!e->dead) {
				remove(e.ptr());
			}
		}
	}
	int id = 0;
	for (uint32_t k = in.num(); k > 0 && in.ok; k--) {
		id += in.num();
		Entity *e = c.alive(id);
		if (e) {
			remove(e);
		}
	}
	id = 0;
	for (uint32_t k = in.num(); k > 0 && in.ok; k--) {
		id += in.num();
		const int f = in.u8();
		Entity *e = c.alive(id);
		if (f & F_NEW) {
			const int type = in.u8();
			const int owner = in.u8();
			if (type >= types.size() || owner >= player_n || !(f & F_POS) || e) {
				in.ok = false;
				break;
			}
			Ref<Entity> fresh;
			fresh.instantiate();
			fresh->id = id;
			fresh->type = types[type];
			fresh->owner_id = owner;
			fresh->set_def(defs[type]);
			fresh->is_bld = fresh->def.get("cat", "") == Variant("bld");
			fresh->max_hp = fresh->def["hp"];
			e = fresh.ptr();
			ents[id] = fresh;
			c.add(fresh);
		}
		if (!e) {
			in.ok = false;
			break;
		}
		if (f & F_POS) {
			const int hex = in.u16();
			if (hex >= c.n) {
				in.ok = false;
				e->hex = std::max(e->hex, 0); // nie ohne gültiges Feld stehen lassen
				break;
			}
			e->hex = hex;
			e->pos = in.point();
			if (e->is_bld) {
				c.building[hex] = id;
			}
		}
		if (f & F_ROT) {
			e->facing = in.u8() / 256.0 * TURN;
			e->aim = in.u8() / 256.0 * TURN;
		}
		if (f & F_HP) {
			e->hp = in.u16() / HP_STEP;
		}
		if (f & F_MARK) {
			const int m = in.u8();
			e->auto_mode = m % 8;
			e->squad = m / 8;
		}
	}
	const uint32_t tile_n = in.num();
	if (tile_n > 0 && in.ok) {
		PackedByteArray visible = c.players[pid].visible;
		PackedByteArray explored = c.players[pid].explored;
		uint8_t *vis = visible.ptrw();
		uint8_t *expl = explored.ptrw();
		int64_t i = 0;
		for (uint32_t k = tile_n; k > 0 && in.ok; k--) {
			i += in.num();
			const uint32_t lo = in.u16();
			const uint32_t v = lo | uint32_t(in.u16()) << 16;
			const int own = int(v & 15) - 1, cap = int(v >> 4 & 15) - 1;
			if (i >= c.n || own >= player_n || cap >= player_n) {
				in.ok = false;
				break;
			}
			c.tile_owner[i] = own;
			c.capturer[i] = cap;
			c.control[i] = v >> 8 & 255;
			c.occ[i] = v >> 16 & 255;
			vis[i] = v >> 24 & 3;
			expl[i] = v >> 26 & 1;
		}
		Object *me = Array(c.game->get("players"))[pid];
		me->set("visible", visible);
		me->set("explored", explored);
	}
	for (uint32_t k = in.num(); k > 0 && in.ok; k--) {
		const int w = in.u8();
		Dictionary ev;
		if (w == 255) {
			ev["t"] = "boom";
			ev["p"] = in.point();
			ev["s"] = in.u8() / 100.0;
			ev["h"] = std::min(in.u16(), c.n - 1);
		} else {
			ev["t"] = "shot";
			ev["a"] = in.point();
			ev["b"] = in.point();
			ev["w"] = w < weapons.size() ? weapons[w] : String();
			ev["h"] = std::min(in.u16(), c.n - 1);
			ev["h0"] = std::min(in.u16(), c.n - 1);
		}
		c.events.push_back(ev);
	}
	c.close();
	return in.ok && in.left == 0;
}

void NetSnap::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "types", "defs", "weapons"), &NetSnap::setup);
	ClassDB::bind_method(D_METHOD("reset"), &NetSnap::reset);
	ClassDB::bind_method(D_METHOD("is_full"), &NetSnap::is_full);
	ClassDB::bind_method(D_METHOD("write", "core", "pid", "with_grid", "events"), &NetSnap::write);
	ClassDB::bind_method(D_METHOD("apply", "core", "pid", "data"), &NetSnap::apply);
}
