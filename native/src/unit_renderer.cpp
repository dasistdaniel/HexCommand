#include "unit_renderer.h"

#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>

#include <algorithm>

using namespace godot;

static const int STRIDE = 12;        // Zahlen je Platz im MultiMesh-Puffer (3×4-Matrix)
static const float MARGIN = 2.0f;    // so weit außerhalb des Bildes wird noch gezeichnet
static const float ROTOR_SPEED = 28.0f;

void UnitRenderer::setup(const PackedByteArray &forest_tiles, float unit_scale, const RID &ring_small, const RID &ring_big) {
	forest = forest_tiles;
	scale = unit_scale;
	rings[0].rid = ring_small;
	rings[1].rid = ring_big;
}

int UnitRenderer::add_group(const RID &body, const RID &part, const Vector3 &part_pos, bool rotor) {
	Group g;
	g.body.rid = body;
	g.part.rid = part;
	g.part_pos = part_pos;
	g.rotor = rotor;
	groups.push_back(g);
	return (int)groups.size() - 1;
}

void UnitRenderer::add_unit(int id, int group, int owner, int ring, bool air, int hex, const Vector3 &pos, float facing, float aim) {
	ERR_FAIL_INDEX(group, (int)groups.size());
	ERR_FAIL_INDEX(hex, forest.size());
	ERR_FAIL_COND(index.count(id) > 0);
	Unit u;
	u.id = id;
	u.group = group;
	u.owner = owner;
	u.ring = ring ? 1 : 0;
	u.air = air;
	u.hex = hex;
	u.target = u.pos = pos;
	u.facing = u.rot = facing;
	u.aim = aim;
	u.stamp = stamp;
	index[id] = (int)units.size();
	units.push_back(u);
	groups[group].total++;
}

PackedInt32Array UnitRenderer::sync(const PackedInt32Array &ids, const PackedInt32Array &hexes, const PackedVector3Array &pos,
		const PackedFloat32Array &vals) {
	PackedInt32Array unknown;
	const int n = ids.size();
	ERR_FAIL_COND_V(hexes.size() != n || pos.size() != n || vals.size() != n * 3, unknown);
	const int32_t *id = ids.ptr();
	const int32_t *hx = hexes.ptr();
	const Vector3 *ps = pos.ptr();
	const float *vl = vals.ptr();
	stamp++;
	for (int k = 0; k < n; k++) {
		auto it = index.find(id[k]);
		if (it == index.end()) {
			unknown.push_back(id[k]);
			continue;
		}
		Unit &u = units[it->second];
		u.hex = hx[k];
		u.target = ps[k];
		u.hp = vl[k * 3];
		u.facing = vl[k * 3 + 1];
		u.aim = vl[k * 3 + 2];
		u.stamp = stamp;
	}
	for (int i = (int)units.size() - 1; i >= 0; i--) {
		if (units[i].stamp == stamp) {
			continue;
		}
		groups[units[i].group].total--;
		index.erase(units[i].id);
		if (i != (int)units.size() - 1) {
			units[i] = units.back();
			index[units[i].id] = i;
		}
		units.pop_back();
	}
	return unknown;
}

void UnitRenderer::reserve(Mesh &m, int count) {
	m.used = 0;
	if (!m.rid.is_valid()) {
		return;
	}
	if (count > m.capacity) {
		m.capacity = std::max(16, count * 2);
		RenderingServer::get_singleton()->multimesh_allocate_data(m.rid, m.capacity, RenderingServer::MULTIMESH_TRANSFORM_3D);
		m.buffer.resize(m.capacity * STRIDE);
		m.buffer.fill(0.0f);
	}
	m.w = m.capacity > 0 ? m.buffer.ptrw() : nullptr;
}

// Drehung um die Hochachse (c = cos, s = sin) mal Größe, dazu der Ort; zeilenweise
void UnitRenderer::write(Mesh &m, float c, float s, float scale, const Vector3 &o) {
	float *w = m.w + m.used * STRIDE;
	w[0] = c * scale;
	w[1] = 0;
	w[2] = s * scale;
	w[3] = o.x;
	w[4] = 0;
	w[5] = scale;
	w[6] = 0;
	w[7] = o.y;
	w[8] = -s * scale;
	w[9] = 0;
	w[10] = c * scale;
	w[11] = o.z;
	m.used++;
}

void UnitRenderer::flush(Mesh &m) {
	if (!m.rid.is_valid() || m.capacity == 0) {
		return;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	if (m.used > 0) {
		rs->multimesh_set_buffer(m.rid, m.buffer);
	}
	rs->multimesh_set_visible_instances(m.rid, m.used);
	m.w = nullptr;
}

void UnitRenderer::update(float delta, const Array &edges, const PackedByteArray &open, const PackedByteArray &sight,
		const PackedInt32Array &selected) {
	const float k = Math::clamp(delta * 12.0f, 0.0f, 1.0f);
	std::vector<Plane> planes;
	for (int i = 0; i < edges.size(); i++) {
		planes.push_back(edges[i]);
	}
	for (Unit &u : units) {
		u.selected = false;
	}
	int ring_count = 0;
	for (int i = 0; i < selected.size(); i++) {
		auto it = index.find(selected[i]);
		if (it != index.end()) {
			units[it->second].selected = true;
			ring_count++;
		}
	}
	for (Group &g : groups) {
		reserve(g.body, g.total);
		reserve(g.part, g.total);
	}
	reserve(rings[0], ring_count);
	reserve(rings[1], ring_count);

	const uint8_t *op = open.ptr();
	const uint8_t *si = sight.ptr();
	const uint8_t *fo = forest.ptr();
	const int open_n = open.size();
	const int tiles = std::min(sight.size(), forest.size());
	for (Unit &u : units) {
		// Sicht wie GameState.is_visible_to
		bool seen = u.owner < open_n && op[u.owner];
		if (!seen && u.hex >= 0 && u.hex < tiles) {
			const int lvl = si[u.hex];
			seen = lvl > 0 && (lvl > 1 || u.air || !fo[u.hex]);
		}
		bool off = !seen;
		for (const Plane &p : planes) {
			if (p.distance_to(u.target) > MARGIN) {
				off = true;
				break;
			}
		}
		u.seen = seen;
		u.shown = !off;
		if (off) {
			u.pos = u.target;
			u.rot = u.facing;
			continue;
		}
		u.pos = u.pos.lerp(u.target, k);
		u.rot = Math::lerp_angle(u.rot, u.facing, k);
		const float c = Math::cos(u.rot);
		const float s = Math::sin(u.rot);
		Group &g = groups[u.group];
		write(g.body, c, s, scale, u.pos);
		if (g.part.w) {
			float a = u.rot;
			if (g.rotor) {
				u.spin = Math::fmod(u.spin + delta * ROTOR_SPEED, 6.28318530718f);
				a += u.spin;
			} else {
				u.turret = Math::lerp_angle(u.turret, u.aim - u.rot, k);
				a += u.turret;
			}
			const Vector3 &pp = g.part_pos;
			const Vector3 at = u.pos + Vector3(c * pp.x + s * pp.z, pp.y, -s * pp.x + c * pp.z) * scale;
			write(g.part, Math::cos(a), Math::sin(a), scale, at);
		}
		if (u.selected) {
			write(rings[u.ring], c, s, scale, u.pos + Vector3(0, 0.03f * scale, 0));
		}
	}
	for (Group &g : groups) {
		flush(g.body);
		flush(g.part);
	}
	flush(rings[0]);
	flush(rings[1]);
}

const UnitRenderer::Unit *UnitRenderer::find(int id) const {
	auto it = index.find(id);
	return it == index.end() ? nullptr : &units[it->second];
}

bool UnitRenderer::has(int id) const {
	return find(id) != nullptr;
}

bool UnitRenderer::is_seen(int id) const {
	const Unit *u = find(id);
	return u && u->seen;
}

bool UnitRenderer::is_shown(int id) const {
	const Unit *u = find(id);
	return u && u->shown;
}

Vector3 UnitRenderer::get_pos(int id) const {
	const Unit *u = find(id);
	return u ? u->pos : Vector3();
}

float UnitRenderer::get_rot(int id) const {
	const Unit *u = find(id);
	return u ? u->rot : 0.0f;
}

int UnitRenderer::count() const {
	return (int)units.size();
}

void UnitRenderer::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "forest", "unit_scale", "ring_small", "ring_big"), &UnitRenderer::setup);
	ClassDB::bind_method(D_METHOD("add_group", "body", "part", "part_pos", "rotor"), &UnitRenderer::add_group);
	ClassDB::bind_method(D_METHOD("add_unit", "id", "group", "owner", "ring", "air", "hex", "pos", "facing", "aim"), &UnitRenderer::add_unit);
	ClassDB::bind_method(D_METHOD("sync", "ids", "hexes", "pos", "vals"), &UnitRenderer::sync);
	ClassDB::bind_method(D_METHOD("update", "delta", "edges", "open", "sight", "selected"), &UnitRenderer::update);
	ClassDB::bind_method(D_METHOD("has", "id"), &UnitRenderer::has);
	ClassDB::bind_method(D_METHOD("is_seen", "id"), &UnitRenderer::is_seen);
	ClassDB::bind_method(D_METHOD("is_shown", "id"), &UnitRenderer::is_shown);
	ClassDB::bind_method(D_METHOD("get_pos", "id"), &UnitRenderer::get_pos);
	ClassDB::bind_method(D_METHOD("get_rot", "id"), &UnitRenderer::get_rot);
	ClassDB::bind_method(D_METHOD("count"), &UnitRenderer::count);
}
