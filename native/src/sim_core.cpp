#include "sim_core.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

static const int FOREST = 1;         // Defs.T_FOREST
static const int VOID_TILE = 4;      // Defs.T_VOID
static const int BLOCK = 4;          // Kantenlänge der groben Blöcke
static const double SCAN_SECS = 0.3; // so oft sucht eine Einheit ohne Ziel
static const double ALARM_SECS = 10.0;

static inline Entity *as_entity(const Variant &v) {
	return Object::cast_to<Entity>((Object *)v);
}

// ---------------------------------------------------------------- Karte

void SimCore::setup(Object *game_state, Object *hex_grid, const Dictionary &consts, const PackedVector2Array &slots_inf,
		const PackedVector2Array &slots_veh) {
	ERR_FAIL_NULL(game_state);
	ERR_FAIL_NULL(hex_grid);
	game = game_state;
	grid = hex_grid;
	inf_slots = slots_inf;
	veh_slots = slots_veh;
	hex_w = consts["hex_w"];
	fly_height = consts["fly_height"];
	capacity = consts["capacity"];
	cap_base = consts["cap_base"];
	cap_per_power = consts["cap_per_power"];
	cap_max = consts["cap_max"];
	w = grid->get("w");
	h = grid->get("h");
	n = w * h;
	const PackedInt32Array q = grid->get("cq");
	const PackedInt32Array r = grid->get("cr");
	const Array nb = grid->get("nbs");
	cq.assign(q.ptr(), q.ptr() + n);
	cr.assign(r.ptr(), r.ptr() + n);
	nbs.assign(n, {});
	block.assign(n, 0);
	const int block_w = (w + BLOCK - 1) / BLOCK;
	block_n = block_w * ((h + BLOCK - 1) / BLOCK);
	for (int i = 0; i < n; i++) {
		const PackedInt32Array l = nb[i];
		nbs[i].assign(l.ptr(), l.ptr() + l.size());
		block[i] = (i / w) / BLOCK * block_w + (i % w) / BLOCK;
	}
	hex_units.assign(n, {});
	hex_teams.assign(n, 0);
	block_teams.assign(block_n, 0);
}

void SimCore::open() {
	a_terrain = grid->get("terrain");
	a_height = grid->get("height");
	a_resource = grid->get("resource");
	a_px = grid->get("px");
	a_pz = grid->get("pz");
	a_tops = grid->get("_tops");
	a_speeds = grid->get("_speeds");
	a_control = grid->get("control");
	a_owner = grid->get("tile_owner");
	a_capturer = grid->get("capturer");
	a_building = grid->get("building");
	a_occ = grid->get("occ");
	terrain = a_terrain.ptr();
	height = a_height.ptr();
	resource = a_resource.ptr();
	px = a_px.ptr();
	pz = a_pz.ptr();
	tops = a_tops.ptr();
	speeds = a_speeds.ptr();
	control = a_control.ptrw();
	tile_owner = a_owner.ptrw();
	capturer = a_capturer.ptrw();
	building = a_building.ptrw();
	occ = a_occ.ptrw();
	events = game->get("events");
	time = game->get("time");
	open_players();
}

void SimCore::open_players() {
	const Array ps = game->get("players");
	players.resize(ps.size());
	for (int k = 0; k < ps.size(); k++) {
		Object *p = ps[k];
		Player &q = players[k];
		q.team = p->get("team");
		q.is_ai = p->get("is_ai");
		q.stats = p->get("stats");
		q.visible = p->get("visible");
		q.explored = p->get("explored");
	}
}

void SimCore::close() {
	grid->set("control", a_control);
	grid->set("tile_owner", a_owner);
	grid->set("capturer", a_capturer);
	grid->set("building", a_building);
	grid->set("occ", a_occ);
	// eigene Verweise lösen, sonst müsste GDScript die Felder vor der nächsten Änderung kopieren
	a_control = PackedFloat32Array();
	a_owner = PackedInt32Array();
	a_capturer = PackedInt32Array();
	a_building = PackedInt32Array();
	a_occ = PackedInt32Array();
	control = nullptr;
	tile_owner = capturer = building = occ = nullptr;
	events = Array();
	players.clear();
}

int SimCore::from_cube(int q, int r) const {
	const int col = q + ((r - (r & 1)) >> 1);
	return col < 0 || r < 0 || col >= w || r >= h ? -1 : r * w + col;
}

// wie HexGrid.pick()
int SimCore::pick(double x, double z) const {
	const double q = std::sqrt(3.0) / 3.0 * x - z / 3.0;
	const double r = 2.0 / 3.0 * z;
	const double s = -q - r;
	double rq = std::round(q), rr = std::round(r);
	const double rs = std::round(s);
	const double dq = std::abs(rq - q), dr = std::abs(rr - r), ds = std::abs(rs - s);
	if (dq > dr && dq > ds) {
		rq = -rr - rs;
	} else if (dr > ds) {
		rr = -rq - rs;
	}
	const int i = from_cube((int)rq, (int)rr);
	return i >= 0 && terrain[i] == VOID_TILE ? -1 : i;
}

int SimCore::dist(int a, int b) const {
	const int dq = cq[a] - cq[b];
	const int dr = cr[a] - cr[b];
	return (std::abs(dq) + std::abs(dr) + std::abs(dq + dr)) / 2;
}

// Felder im Umkreis, nach Abstand sortiert (bei gleichem Abstand in der Reihenfolge von HexGrid.in_radius)
const std::vector<int> &SimCore::near(int i, int radius) {
	if ((int)near_cache.size() <= radius) {
		near_cache.resize(radius + 1);
	}
	if (near_cache[radius].empty()) {
		near_cache[radius].resize(n);
	}
	std::vector<int> &out = near_cache[radius][i];
	if (out.empty()) {
		for (int dq = -radius; dq <= radius; dq++) {
			for (int dr = std::max(-radius, -dq - radius); dr <= std::min(radius, -dq + radius); dr++) {
				const int j = from_cube(cq[i] + dq, cr[i] + dr);
				if (j >= 0) {
					out.push_back(j);
				}
			}
		}
		std::stable_sort(out.begin(), out.end(), [&](int a, int b) { return dist(i, a) < dist(i, b); });
	}
	return out;
}

// Grobe Blöcke, die der Umkreis berührt: damit lässt sich schnell ausschließen, dass dort jemand steht
const std::vector<int> &SimCore::near_blocks(int i, int radius) {
	if ((int)blocks_cache.size() <= radius) {
		blocks_cache.resize(radius + 1);
	}
	if (blocks_cache[radius].empty()) {
		blocks_cache[radius].resize(n);
	}
	std::vector<int> &out = blocks_cache[radius][i];
	if (out.empty()) {
		for (int j : near(i, radius)) {
			if (std::find(out.begin(), out.end(), block[j]) == out.end()) {
				out.push_back(block[j]);
			}
		}
	}
	return out;
}

Array SimCore::find_path(int from, int to, int avoid) {
	return grid->call("find_path", from, to, avoid);
}

static double snap(double v, double step) {
	return std::floor(v / step + 0.5) * step;
}

// Nachbarfelder, die zur Kartenmitte hin zuerst. Von gleich nahen kommt das im Uhrzeigersinn zuerst:
// so ist die Reihenfolge an allen gedrehten Startplätzen dieselbe.
std::vector<int> SimCore::nbs_inward(int i) const {
	Vector2 mid = Vector2(px[0] + px[n - 1], pz[0] + pz[n - 1]) * 0.5f;
	if (terrain[0] == VOID_TILE) { // Sechseck-Karte
		const int m = (h >> 1) * w + (w >> 1);
		mid = Vector2(px[m], pz[m]);
	}
	const Vector2 here(px[i], pz[i]);
	const Vector2 to_mid = mid - here;
	std::vector<std::pair<double, int>> keyed;
	for (int j : nbs[i]) {
		const Vector2 at(px[j], pz[j]);
		const double side = snap(to_mid.cross(at - here), 0.01);
		keyed.push_back({ snap(at.distance_to(mid), 0.01) - (side > 0 ? 0.001 : (side < 0 ? -0.001 : 0.0)), j });
	}
	std::sort(keyed.begin(), keyed.end());
	std::vector<int> out;
	for (const auto &k : keyed) {
		out.push_back(k.second);
	}
	return out;
}

int SimCore::free_hex(int center_hex, int slots) {
	std::vector<int> queue = { center_hex };
	std::vector<bool> seen(n, false);
	seen[center_hex] = true;
	for (size_t head = 0; head < queue.size() && head < 200; head++) {
		const int c = queue[head];
		if (walkable(c) && occ[c] + slots <= capacity) {
			return c;
		}
		// zuerst zur Kartenmitte hin: eine feste Himmelsrichtung wäre für manche Startplätze die
		// Front und für andere der Kartenrand
		for (int nb : c == center_hex ? nbs_inward(c) : nbs[c]) {
			if (!seen[nb] && terrain_ok(nb)) {
				seen[nb] = true;
				queue.push_back(nb);
			}
		}
	}
	return -1;
}

int SimCore::free_hex_near(int center_hex, int slots) {
	ERR_FAIL_INDEX_V(center_hex, n, -1);
	open();
	const int out = free_hex(center_hex, slots);
	close();
	return out;
}

// ---------------------------------------------------------------- Stand des Schritts

void SimCore::rebuild(const Dictionary &ents, bool full) {
	for (int hx : used_hexes) {
		hex_units[hx].clear();
	}
	used_hexes.clear();
	std::fill(hex_teams.begin(), hex_teams.end(), 0);
	std::fill(block_teams.begin(), block_teams.end(), 0);
	teams = game->get("teams");
	if ((int)alarm_t.size() < teams.size()) {
		alarm_t.resize(teams.size(), -100.0);
		derrick_alarm_t.resize(teams.size(), -100.0);
	}
	if (!full) {
		size_t to = 0;
		for (size_t k = 0; k < list.size(); k++) {
			if (list[k]->dead) {
				// die Nummer kann schon wieder vergeben sein (voller Spielstand vom Server)
				auto it = by_id.find(list[k]->id);
				if (it != by_id.end() && it->second == list[k].ptr()) {
					by_id.erase(it);
				}
			} else {
				if (to != k) {
					list[to] = std::move(list[k]);
				}
				to++;
			}
		}
		list.resize(to);
		full = (int64_t)list.size() != ents.size();
	}
	if (full) {
		by_id.clear();
		list.clear();
		const Array all = ents.values();
		for (int k = 0; k < all.size(); k++) {
			Entity *e = as_entity(all[k]);
			ERR_CONTINUE(e == nullptr);
			list.push_back(Ref<Entity>(e));
			by_id[e->id] = e;
		}
	}
	for (const Ref<Entity> &e : list) {
		ERR_CONTINUE(e->hex < 0 || e->hex >= n);
		const int64_t bit = int64_t(1) << teams[e->owner_id];
		hex_teams[e->hex] |= bit;
		block_teams[block[e->hex]] |= bit;
		if (!e->is_bld) {
			if (hex_units[e->hex].empty()) {
				used_hexes.push_back(e->hex);
			}
			hex_units[e->hex].push_back(e.ptr());
		}
	}
	work_n = work_i = 0;
}

void SimCore::add(const Ref<Entity> &e) {
	ERR_FAIL_COND(e.is_null());
	list.push_back(e);
	by_id[e->id] = e.ptr();
}

Entity *SimCore::alive(int id) const {
	auto it = by_id.find(id);
	return it == by_id.end() || it->second->dead ? nullptr : it->second;
}

Array SimCore::building_counts(int player_n) const {
	Array out;
	for (int k = 0; k < player_n; k++) {
		out.push_back(Dictionary());
	}
	for (const Ref<Entity> &e : list) {
		if (e->is_bld && !e->dead && e->owner_id >= 0 && e->owner_id < player_n) {
			Dictionary c = out[e->owner_id];
			c[e->type] = (int)c.get(e->type, 0) + 1;
		}
	}
	return out;
}

int SimCore::begin_work() {
	work_n = (int)list.size();
	work_i = 0;
	return work_n;
}

bool SimCore::work(double dt, int upto) {
	const int last = std::min(upto, work_n);
	if (work_i < last) {
		open();
		while (work_i < last) {
			const Ref<Entity> e = list[work_i++]; // als Ref: _deploy kann list vergrößern
			if (e->dead) {
				continue;
			}
			if (e->is_bld) {
				update_building(e.ptr(), dt);
			} else {
				update_unit(e.ptr(), dt);
			}
		}
		close();
	}
	return work_i >= work_n;
}

// ---------------------------------------------------------------- Bewegung

void SimCore::update_unit(Entity *u, double dt) {
	if (u->cooldown > 0.0) {
		u->cooldown -= dt;
	}
	int cmd = u->cmd;
	bool hold = false;

	if (cmd == Entity::CMD_ATTACK) {
		Entity *t = alive(u->order_target);
		if (!t) {
			u->clear_order();
			u->path.clear();
			cmd = Entity::CMD_NONE;
		} else if (reaches(u, t)) {
			hold = true;
			fire(u, t);
		} else {
			u->repath_t -= dt;
			if (u->repath_t <= 0.0) {
				u->repath_t = 1.0;
				move_to(u, t->hex);
			}
		}
	}

	if (u->armed && cmd != Entity::CMD_ATTACK) {
		if (u->target_id == 0 && u->scan_t > dt) {
			u->scan_t -= dt; // kein Ziel, nächste Suche noch nicht dran
		} else {
			Entity *t = current_target(u, dt);
			if (t) {
				fire(u, t);
				hold = cmd == Entity::CMD_NONE || cmd == Entity::CMD_AMOVE;
			}
		}
	}

	if (cmd == Entity::CMD_DEPLOY && u->next_hex < 0 && u->path.is_empty()) {
		close();
		game->call("_deploy", Ref<Entity>(u));
		open();
		return;
	}

	if (u->air) {
		advance_air(u, dt, !hold);
	} else if (!u->at_rest || !(hold || u->path.is_empty())) {
		advance(u, dt, !hold);
	}

	if ((cmd == Entity::CMD_MOVE || cmd == Entity::CMD_AMOVE) && u->next_hex < 0 && u->path.is_empty()) {
		u->clear_order();
	}
}

// Wie GameState._move_to()
void SimCore::move_to(Entity *u, int dest) {
	u->goal = dest;
	if (u->air) {
		u->path = Array::make(dest); // Luftlinie; wird bei Ankunft geleert
		return;
	}
	u->path = find_path(u->next_hex >= 0 ? u->next_hex : u->hex, dest);
	u->wait_t = 0.0;
}

// Flieger: Luftlinie zum Ziel über jedes Gelände, ohne Platz auf den Feldern zu belegen
void SimCore::advance_air(Entity *u, double dt, bool allow_step) {
	if (allow_step && !u->path.is_empty()) {
		const Vector3 c = center(u->goal);
		const Vector3 to((double)c.x + u->slot.x - u->pos.x, 0.0, (double)c.z + u->slot.y - u->pos.z);
		const double d = to.length();
		const double st = u->speed * hex_w * dt;
		if (d <= st) {
			u->pos.x += to.x;
			u->pos.z += to.z;
			u->path.clear();
		} else {
			u->pos += to / (real_t)d * (real_t)st;
			u->facing = std::atan2((double)to.x, (double)to.z);
		}
		const int hx = pick(u->pos.x, u->pos.z);
		if (hx >= 0) {
			u->hex = hx;
		}
	}
	const double y = u->pos.y;
	u->pos.y = y + ((double)tops[u->hex] + fly_height - y) * 0.12;
}

void SimCore::advance(Entity *u, double dt, bool allow_step) {
	if (u->at_rest) {
		if (!allow_step || u->path.is_empty()) {
			return;
		}
		u->at_rest = false;
	}
	const int slots = u->slots;
	if (u->next_hex < 0 && allow_step && !u->path.is_empty()) {
		const int nh = u->path[0];
		if (!walkable(nh)) {
			u->path = find_path(u->hex, u->goal);
			return;
		}
		if (occ[nh] + slots <= capacity) {
			occ[nh] += slots;
			u->next_hex = nh;
			u->to_pos = center(nh);
			u->to_speed = u->speed * hex_w * (double)speeds[nh];
			u->path.pop_front();
			u->wait_t = 0.0;
			u->settled = false;
		} else {
			u->wait_t += dt;
			if (u->wait_t > 0.8) {
				u->wait_t = 0.0;
				if (u->path.size() == 1) {
					const int alt = free_hex(nh, slots);
					if (alt >= 0 && alt != u->hex) {
						u->goal = alt;
						u->path = find_path(u->hex, alt);
					} else {
						u->path.clear();
					}
				} else {
					u->path = find_path(u->hex, u->goal, nh);
				}
			}
		}
	}

	Vector3 pos = u->pos;
	Vector3 tp = u->to_pos;
	if (u->next_hex >= 0) {
		const Vector3 to(tp.x - pos.x, 0.0, tp.z - pos.z);
		const double d = to.length();
		const double st = u->to_speed * dt;
		if (d <= st) {
			u->pos = tp;
			occ[u->hex] -= slots;
			u->hex = u->next_hex;
			u->next_hex = -1;
		} else {
			pos += to / (real_t)d * (real_t)st;
			const double tx = to.x, tz = to.z;
			u->facing = std::atan2(tx, tz);
			// Höhe des Felds, über dem die Einheit gerade ist (das nähere der beiden)
			const double dx = (double)pos.x - px[u->hex];
			const double dz = (double)pos.z - pz[u->hex];
			const double y = pos.y;
			const double want = dx * dx + dz * dz < tx * tx + tz * tz ? tops[u->hex] : tp.y;
			pos.y = y + (want - y) * 0.3;
			u->pos = pos;
		}
		return;
	}
	if (!u->settled) {
		u->slot = pick_slot(u);
		u->settled = true;
		const Vector3 c = center(u->hex);
		tp = Vector3(c.x + u->slot.x, c.y, c.z + u->slot.y);
		u->to_pos = tp;
		u->to_speed = u->speed * hex_w * 0.6;
	}
	const Vector3 to(tp.x - pos.x, 0.0, tp.z - pos.z);
	const double d = to.length();
	if (d > 0.01) {
		const double st = u->to_speed * dt;
		if (d <= st) {
			pos = tp;
		} else {
			pos += to / (real_t)d * (real_t)st;
			u->facing = std::atan2((double)to.x, (double)to.z);
		}
	}
	const double y = pos.y;
	pos.y = y + ((double)tp.y - y) * 0.3;
	u->pos = pos;
	if (d <= 0.01 && std::abs((double)pos.y - (double)tp.y) < 0.001) {
		u->at_rest = true;
	}
}

// Platz im Feld, der am weitesten von den anderen entfernt ist
Vector2 SimCore::pick_slot(const Entity *u) const {
	const PackedVector2Array &cands = u->infantry ? inf_slots : veh_slots;
	const Vector2 *c = cands.ptr();
	const std::vector<Entity *> &there = hex_units[u->hex];
	Vector2 best = c[0];
	double best_d = -1.0;
	for (int k = 0; k < cands.size(); k++) {
		double md = 10.0;
		for (const Entity *o : there) {
			if (o != u && !o->dead && o->settled && o->hex == u->hex && o->next_hex < 0) {
				md = std::min(md, (double)c[k].distance_to(o->slot));
			}
		}
		if (md > best_d + 0.001) {
			best_d = md;
			best = c[k];
		}
	}
	return best;
}

// ---------------------------------------------------------------- Kampf

bool SimCore::allied(int a, int b) const {
	return a == b || (a >= 0 && b >= 0 && players[a].team == players[b].team);
}

// Wie GameState.is_visible_to(), ohne Zuschauer
bool SimCore::is_visible_to(const Entity *e, int pid) const {
	if (allied(e->owner_id, pid)) {
		return true;
	}
	const Player &p = players[pid];
	if (p.is_ai) {
		return true;
	}
	if (e->is_bld) {
		return p.explored[e->hex] == 1;
	}
	const int v = p.visible[e->hex];
	return v > 0 && (v > 1 || e->air || terrain[e->hex] != FOREST);
}

bool SimCore::reaches(const Entity *src, const Entity *t) const {
	if (t->air && !src->aa) {
		return false; // fliegende Ziele trifft nur, wer Luftabwehr hat
	}
	const int d = dist(src->hex, t->hex);
	// von oben nach unten ein Feld weiter
	return d >= src->min_reach && (d <= src->reach || (d == src->reach + 1 && height[src->hex] > height[t->hex]));
}

bool SimCore::in_range(const Ref<Entity> &src, const Ref<Entity> &t) {
	ERR_FAIL_COND_V(src.is_null() || t.is_null(), false);
	open();
	const bool out = reaches(src.ptr(), t.ptr());
	close();
	return out;
}

Entity *SimCore::current_target(Entity *src, double dt) {
	src->scan_t -= dt;
	if (src->target_id != 0) {
		Entity *cur = alive(src->target_id);
		if (cur) {
			bool ok = src->held_from == src->hex && src->held_at == cur->hex && src->held_id == cur->id;
			if (!ok && reaches(src, cur)) {
				ok = true;
				src->held_id = cur->id;
				src->held_from = src->hex;
				src->held_at = cur->hex;
			}
			if (ok && is_visible_to(cur, src->owner_id)) {
				return cur;
			}
		}
		src->target_id = 0;
	}
	if (src->scan_t > 0.0) {
		return nullptr;
	}
	src->scan_t = SCAN_SECS;
	Entity *found = find_target(src);
	if (found) {
		src->target_id = found->id;
	}
	return found;
}

// Nächster Gegner, bei gleichem Abstand der schwächste; Gebäude zählen wie 2 Felder weiter weg
Entity *SimCore::find_target(Entity *src) {
	const int r = src->reach + 1;
	const int64_t others = ~(int64_t(1) << players[src->owner_id].team);
	const int here = src->hex;
	int64_t any = 0;
	for (int k : near_blocks(here, r)) {
		any |= block_teams[k];
	}
	if ((any & others) == 0) {
		return nullptr;
	}
	Entity *best = nullptr;
	double best_s = INFINITY;
	for (int j : near(here, r)) {
		if ((hex_teams[j] & others) == 0) {
			continue; // niemand oder nur eigene Leute
		}
		const int d = dist(here, j);
		if (d >= best_s) {
			break; // weiter draußen kann niemand mehr besser sein
		}
		for (Entity *t : hex_units[j]) {
			if (t->dead || allied(t->owner_id, src->owner_id) || !reaches(src, t) || !is_visible_to(t, src->owner_id)) {
				continue;
			}
			const double s = d + t->hp / t->max_hp * 0.5;
			if (s < best_s) {
				best_s = s;
				best = t;
			}
		}
		Entity *b = building[j] != 0 ? alive(building[j]) : nullptr;
		if (b && !allied(b->owner_id, src->owner_id) && reaches(src, b) && d + 2.0 < best_s) {
			best_s = d + 2.0;
			best = b;
		}
	}
	return best;
}

void SimCore::fire(Entity *src, Entity *t) {
	const Vector3 to = t->pos - src->pos;
	src->aim = std::atan2((double)to.x, (double)to.z);
	if (src->infantry || src->air) {
		src->facing = src->aim;
	}
	if (src->cooldown > 0.0) {
		return;
	}
	src->cooldown = src->rof;
	const int armor = t->is_bld ? Entity::ARMOR_BLD : t->armor;
	double dmg = src->dmg * src->vs[armor];
	if (armor == Entity::ARMOR_INF && terrain[t->hex] == FOREST) {
		dmg *= 0.7;
	}
	Dictionary ev;
	ev["t"] = "shot";
	ev["a"] = src->pos + Vector3(0, src->is_bld ? 0.6 : 0.2, 0);
	ev["b"] = t->pos + Vector3(0, 0.2, 0);
	ev["w"] = src->weapon;
	ev["h"] = t->hex;
	ev["h0"] = src->hex;
	events.push_back(ev);
	damage(t, dmg, src);
}

void SimCore::damage(Entity *t, double dmg, Entity *src) {
	t->hp -= dmg;
	if (t->is_bld) {
		const bool derrick = resource[t->hex] == 1; // auf Rohstofffeldern stehen nur Fördertürme
		if (derrick) {
			if (time - derrick_alarm_t[t->owner_id] > ALARM_SECS) {
				derrick_alarm_t[t->owner_id] = time;
				game->emit_signal("message", t->owner_id, String::utf8("Ein Förderturm wird angegriffen!"));
				game->emit_signal("announce", t->owner_id, "derrick_attack", t->hex);
			}
		} else if (time - alarm_t[t->owner_id] > ALARM_SECS) {
			alarm_t[t->owner_id] = time;
			game->emit_signal("message", t->owner_id, String::utf8("Unsere Basis wird angegriffen!"));
			game->emit_signal("announce", t->owner_id, "base_attack", t->hex);
		}
	} else if (t->cmd == Entity::CMD_NONE && t->armed && !src->is_bld && (!src->air || t->aa) && !reaches(t, src) &&
			dist(t->hex, src->hex) >= t->min_reach) {
		// ohne Befehl: wehrt sich gegen Angreifer, die weiter schießen
		Dictionary o;
		o["type"] = "attack";
		o["target"] = src->id;
		t->set_order(o);
		t->repath_t = 0.0;
	}
	if (t->hp <= 0.0 && !t->dead) {
		if (!allied(src->owner_id, t->owner_id)) {
			count_stat(src->owner_id, t->is_bld ? "bld_kills" : "kills");
		}
		kill(t);
	}
}

void SimCore::count_stat(int pid, const char *key) {
	Dictionary &s = players[pid].stats;
	s[key] = (int64_t)s[key] + 1;
}

void SimCore::kill(Entity *e) {
	e->dead = true;
	count_stat(e->owner_id, e->is_bld ? "bld_lost" : "units_lost");
	if (e->is_bld) {
		building[e->hex] = 0;
		// die Wegfindung liegt in HexGrid und muss es sofort wissen
		grid->set("building", a_building);
		building = a_building.ptrw();
		grid->call("set_blocked", e->hex, false);
	} else {
		occ[e->hex] -= e->slots;
		if (e->next_hex >= 0) {
			occ[e->next_hex] -= e->slots;
		}
	}
	Dictionary ents = game->get("ents");
	ents.erase(e->id);
	Dictionary ev;
	ev["t"] = "boom";
	ev["p"] = e->pos;
	ev["s"] = e->is_bld ? 1.6 : (e->infantry ? 0.35 : 0.8);
	ev["h"] = e->hex;
	events.push_back(ev);
}

void SimCore::update_building(Entity *b, double dt) {
	if (!b->armed) {
		return;
	}
	if (b->cooldown > 0.0) {
		b->cooldown -= dt;
	}
	Entity *t = current_target(b, dt);
	if (t) {
		fire(b, t);
	}
}

// ---------------------------------------------------------------- Eroberung

void SimCore::capture(double dt) {
	open();
	std::vector<double> power(players.size());
	std::vector<double> tpow(64);
	std::vector<int> pids;
	std::vector<int64_t> tms;
	for (int hx : used_hexes) {
		const int own = tile_owner[hx];
		if (own >= 0 && control[hx] >= 100.0f && hex_teams[hx] == int64_t(1) << players[own].team) {
			continue; // voll im Besitz und niemand sonst da: nichts zu tun
		}
		if (building[hx] != 0 || !terrain_ok(hx)) {
			continue;
		}
		pids.clear();
		for (const Entity *u : hex_units[hx]) {
			if (u->dead || u->hex != hx) {
				continue;
			}
			if (std::find(pids.begin(), pids.end(), u->owner_id) == pids.end()) {
				pids.push_back(u->owner_id);
				power[u->owner_id] = 0.0;
			}
			power[u->owner_id] += u->power * u->hp / u->max_hp;
		}
		// Verbündete addieren ihre Kraft; das Feld geht an den Stärksten im führenden Team
		tms.clear();
		for (int pid : pids) {
			const int64_t tm = players[pid].team;
			if (std::find(tms.begin(), tms.end(), tm) == tms.end()) {
				tms.push_back(tm);
				tpow[tm & 63] = 0.0;
			}
			tpow[tm & 63] += power[pid];
		}
		int64_t top_team = -1;
		double top_v = 0.0, second_v = 0.0;
		for (int64_t tm : tms) {
			const double v = tpow[tm & 63];
			if (v > top_v) {
				second_v = top_v;
				top_v = v;
				top_team = tm;
			} else if (v > second_v) {
				second_v = v;
			}
		}
		if (top_team < 0 || top_v - second_v <= 0.001) {
			continue;
		}
		int top = -1;
		double best_p = 0.0;
		for (int pid : pids) {
			if (players[pid].team == top_team && power[pid] > best_p) {
				best_p = power[pid];
				top = pid;
			}
		}
		const double rate = std::min(cap_max, cap_base + cap_per_power * (top_v - second_v)) * dt;
		const bool res = resource[hx] == 1;
		if (own >= 0 && players[own].team == top_team) {
			control[hx] = std::min(100.0, (double)control[hx] + rate);
		} else if (own >= 0) {
			control[hx] = (double)control[hx] - rate;
			if (control[hx] <= 0.0f) {
				tile_owner[hx] = -1;
				control[hx] = 0.0f;
				capturer[hx] = -1;
				count_stat(own, "tiles_lost");
				game->emit_signal("announce", own, res ? "resource_lost" : "tile_lost", hx);
			}
		} else if (capturer[hx] >= 0 && players[capturer[hx]].team == top_team) {
			control[hx] = (double)control[hx] + rate;
			if (control[hx] >= 100.0f) {
				tile_owner[hx] = top;
				control[hx] = 100.0f;
				capturer[hx] = -1;
				count_stat(top, "captured");
				game->emit_signal("announce", top, res ? "resource_captured" : "tile_captured", hx);
			}
		} else {
			control[hx] = (double)control[hx] - rate;
			if (control[hx] <= 0.0f) {
				control[hx] = 0.0f;
				capturer[hx] = top;
			}
		}
	}
	close();
}

// ---------------------------------------------------------------- Sicht

void SimCore::update_visibility() {
	open();
	const Array ps = game->get("players");
	std::vector<bool> done(players.size(), false);
	std::vector<int> sight(n); // größte Sichtweite je Feld: oft stehen dort viele Einheiten
	for (size_t k = 0; k < players.size(); k++) {
		if (done[k] || players[k].is_ai) {
			continue;
		}
		std::fill(sight.begin(), sight.end(), -1);
		for (const Ref<Entity> &e : list) {
			if (!e->dead && allied(e->owner_id, k)) {
				sight[e->hex] = std::max(sight[e->hex], e->sight);
			}
		}
		PackedByteArray visible;
		visible.resize(n);
		visible.fill(0);
		PackedByteArray explored = players[k].explored;
		uint8_t *vis = visible.ptrw();
		uint8_t *expl = explored.ptrw();
		for (int hx = 0; hx < n; hx++) {
			if (sight[hx] < 0) {
				continue;
			}
			for (int j : near(hx, sight[hx] + height[hx])) {
				vis[j] = std::max<uint8_t>(vis[j], 1);
				expl[j] = 1;
			}
			for (int j : near(hx, 1)) {
				vis[j] = 2;
				expl[j] = 1;
			}
		}
		for (size_t m = k; m < players.size(); m++) {
			if (players[m].is_ai || players[m].team != players[k].team) {
				continue;
			}
			done[m] = true;
			Object *p = ps[m];
			p->set("visible", visible);
			p->set("explored", explored);
		}
	}
	close();
}

// ---------------------------------------------------------------- Abfragen für KI und Auto-Modus

// Steht dort ein Gegner, den pid sehen kann?
bool SimCore::enemy_on(int hx, int pid) const {
	for (const Entity *e : hex_units[hx]) {
		if (!e->dead && !allied(e->owner_id, pid) && is_visible_to(e, pid)) {
			return true;
		}
	}
	return false;
}

bool SimCore::enemy_derrick(int hx, int pid) const {
	if (resource[hx] != 1 || building[hx] == 0) {
		return false;
	}
	const Entity *b = alive(building[hx]);
	return b && !allied(b->owner_id, pid) && is_visible_to(b, pid);
}

bool SimCore::enemy_near(int hx, int pid) {
	ERR_FAIL_INDEX_V(hx, n, false);
	open();
	bool found = enemy_on(hx, pid);
	for (int j : nbs[hx]) {
		found = found || enemy_on(j, pid);
	}
	close();
	return found;
}

int SimCore::auto_target(int pid, int from, int anchor, int level, const Dictionary &claims) {
	ERR_FAIL_INDEX_V(from, n, -1);
	ERR_FAIL_INDEX_V(anchor, n, -1);
	ERR_FAIL_COND_V(level < 1 || level > 3, -1);
	static const int RADIUS[4] = { 0, 3, 6, 10 };
	const int passes = level == 1 ? 1 : 3; // ab "offensiv" weitet sich das Gebiet, wenn alles erobert ist
	int best = -1;
	open();
	for (int pass = 1; pass <= passes && best < 0; pass++) {
		const int r = RADIUS[level] * pass;
		double best_s = INFINITY;
		for (int dq = -r; dq <= r; dq++) {
			for (int dr = std::max(-r, -dq - r); dr <= std::min(r, -dq + r); dr++) {
				const int i = from_cube(cq[anchor] + dq, cr[anchor] + dr);
				if (i < 0) {
					continue;
				}
				const int own = tile_owner[i];
				const bool friendly = own >= 0 && allied(own, pid);
				if ((friendly && control[i] >= 100.0f) || !(walkable(i) || (level == 3 && enemy_derrick(i, pid))) || (level == 1 && own >= 0 && !friendly)) {
					continue;
				}
				// kleine feste Streuung, damit nicht alle dieselbe Richtung nehmen
				double s = (double)dist(from, i) + (double)((int64_t(i) * 7919) % 100) * 0.003;
				if (resource[i] == 1) {
					s -= 4.0;
				}
				if (own >= 0 && !friendly) {
					s -= 0.5;
				}
				if (s < best_s && !claims.has(i) && (level == 3 || !enemy_on(i, pid))) {
					best_s = s;
					best = i;
				}
			}
		}
	}
	close();
	return best;
}

// Eigenes (oder verbündetes) Feld, an das begehbares fremdes Land grenzt?
int SimCore::front_kind(int i, int pid) const {
	if (tile_owner[i] < 0 || !allied(tile_owner[i], pid) || !walkable(i)) {
		return 0;
	}
	int kind = 0;
	for (int j : nbs[i]) {
		if (!terrain_ok(j) || (tile_owner[j] >= 0 && allied(tile_owner[j], pid))) {
			continue;
		}
		if (tile_owner[j] >= 0) {
			return 2;
		}
		kind = 1;
	}
	return kind;
}

int SimCore::crowd(int i, int pid) const {
	int c = 0;
	auto count = [&](int hx) {
		for (const Entity *e : hex_units[hx]) {
			if (!e->dead && !e->is_bld && !e->air && e->owner_id == pid) {
				c++;
			}
		}
	};
	count(i);
	for (int j : nbs[i]) {
		count(j);
	}
	return c;
}

// Nächstes fremdes Feld an der Grenze. Es muss an mindestens zwei eigene Felder stoßen, und Lücken
// gehen vor: so rückt die Front als Ganzes vor statt in einer Linie. In einem Engpass, der nur ein
// Feld breit ist, reicht eins; ebenso, wenn es sonst nirgends mehr weitergeht.
int SimCore::front_push(int pid, int from, const Dictionary &claims) const {
	int best = -1, thin = -1;
	double best_s = INFINITY, thin_s = INFINITY;
	bool any = false; // gibt es Felder, die die Regel erfüllen (auch schon vergebene)?
	for (int i = 0; i < n; i++) {
		const int own = tile_owner[i];
		const bool friendly = own >= 0 && allied(own, pid);
		if (!(walkable(i) || enemy_derrick(i, pid)) || (friendly && control[i] >= 100.0f)) {
			continue;
		}
		int held = 0, ground = 0;
		for (int j : nbs[i]) {
			if (terrain_ok(j)) {
				ground++;
				held += tile_owner[j] >= 0 && allied(tile_owner[j], pid);
			}
		}
		if (held == 0 && !friendly) {
			continue;
		}
		const bool solid = friendly || held >= std::min(2, ground - 1);
		any = any || solid;
		if (claims.has(i)) {
			continue;
		}
		double s = (double)dist(from, i) + (double)((int64_t(i) * 7919) % 100) * 0.003 - 1.5 * held;
		if (resource[i] == 1) {
			s -= 2.0;
		}
		if (own >= 0 && !friendly) {
			s -= 0.5;
		}
		if (solid && s < best_s) {
			best_s = s;
			best = i;
		} else if (!solid && s < thin_s) {
			thin_s = s;
			thin = i;
		}
	}
	return any ? best : thin;
}

static const int POST_FULL = 12;     // so viele auf einem Posten und daneben sind genug
static const int POST_ALARM = 8;     // so weit laufen Trupps zu einem Einbruch
static const int GUARD_NEAR = 5;     // Ring um den Bauhof, knapp außerhalb des Bauradius
static const int GUARD_FAR = 6;

int SimCore::front_hold(const Entity *lead, const Dictionary &claims) const {
	const int pid = lead->owner_id;
	const int from = lead->hex;
	// Einbruch in der Nähe: Gegner auf eigenem Gebiet
	const Entity *foe = nullptr;
	int foe_d = POST_ALARM + 1;
	for (int hx : used_hexes) {
		if (tile_owner[hx] < 0 || !allied(tile_owner[hx], pid) || dist(from, hx) >= foe_d) {
			continue;
		}
		for (const Entity *e : hex_units[hx]) {
			if (!e->dead && !e->is_bld && !allied(e->owner_id, pid) && (!e->air || lead->aa) && terrain_ok(hx) &&
					is_visible_to(e, pid)) {
				foe = e;
				foe_d = dist(from, hx);
				break;
			}
		}
	}
	if (foe) {
		return reaches(lead, foe) ? -1 : foe->hex;
	}
	// Steht der Trupp schon an der Grenze (oder direkt dahinter)?
	int here = front_kind(from, pid);
	for (int j : nbs[from]) {
		here = std::max(here, front_kind(j, pid));
	}
	const int load = crowd(from, pid);
	if (here == 2 && load <= POST_FULL) {
		return -1;
	}
	int best = -1;
	double best_s = INFINITY;
	for (int i = 0; i < n; i++) {
		if (tile_owner[i] < 0) {
			continue;
		}
		const double d = dist(from, i);
		if (d >= best_s || claims.has(i)) {
			continue;
		}
		const int kind = front_kind(i, pid);
		if (kind == 0) {
			continue;
		}
		const int c = crowd(i, pid);
		if (here > 0 && load > POST_FULL ? c + 5 >= load : here == 1 && (kind == 1 || d > 12 || c + 5 > POST_FULL)) {
			continue; // von einem brauchbaren Posten nur weg, wenn es woanders klar besser ist
		}
		// Grenze zum Gegner geht vor, volle Abschnitte kommen zuletzt
		const double s = d + (kind == 1 ? 12.0 : 0.0) + 1.5 * std::max(0, c - 5);
		if (s < best_s) {
			best_s = s;
			best = i;
		}
	}
	return best;
}

int SimCore::base_guard(const Entity *lead, const Dictionary &claims) const {
	const int pid = lead->owner_id;
	const int from = lead->hex;
	// nächster Bauhof; ohne Bauhof das nächste andere Gebäude
	const Entity *base = nullptr;
	int base_d = 0;
	for (const Ref<Entity> &b : list) {
		if (!b->is_bld || b->dead || b->owner_id != pid) {
			continue;
		}
		const int d = dist(from, b->hex) + (b->type == String("bauhof") ? 0 : 10000);
		if (!base || d < base_d) {
			base = b.ptr();
			base_d = d;
		}
	}
	if (!base) {
		return -1;
	}
	// Gegner nahe der Basis: hin, aber nie weiter hinaus
	const Entity *foe = nullptr;
	int foe_d = 0;
	for (int hx : used_hexes) {
		if (!terrain_ok(hx) || dist(base->hex, hx) > GUARD_FAR + 3) {
			continue;
		}
		const int d = dist(from, hx);
		if (foe && d >= foe_d) {
			continue;
		}
		for (const Entity *e : hex_units[hx]) {
			if (!e->dead && !e->is_bld && !allied(e->owner_id, pid) && (!e->air || lead->aa) && is_visible_to(e, pid)) {
				foe = e;
				foe_d = d;
				break;
			}
		}
	}
	if (foe) {
		return reaches(lead, foe) ? -1 : foe->hex;
	}
	const int here = dist(base->hex, from);
	const bool posted = here >= GUARD_NEAR && here <= GUARD_FAR;
	const int load = crowd(from, pid);
	if (posted && load <= POST_FULL) {
		return -1;
	}
	int best = -1;
	double best_s = INFINITY;
	for (int i = 0; i < n; i++) {
		const int r = dist(base->hex, i);
		if (r < GUARD_NEAR || r > GUARD_FAR || !walkable(i) || claims.has(i)) {
			continue;
		}
		const int c = crowd(i, pid);
		if (posted && c + 5 >= load) {
			continue;
		}
		const double s = (double)dist(from, i) + 1.5 * c;
		if (s < best_s) {
			best_s = s;
			best = i;
		}
	}
	return best;
}

int SimCore::post_target(const Ref<Entity> &lead, int level, const Dictionary &claims) {
	ERR_FAIL_COND_V(lead.is_null() || level < 4 || level > 6, -1);
	ERR_FAIL_INDEX_V(lead->hex, n, -1);
	open();
	int out = -1;
	if (level == 4) {
		out = front_push(lead->owner_id, lead->hex, claims);
	} else if (level == 5) {
		out = front_hold(lead.ptr(), claims);
	} else {
		out = base_guard(lead.ptr(), claims);
	}
	close();
	return out;
}

// ---------------------------------------------------------------- Suchen für die KI

Array SimCore::units(int pid) const {
	Array out;
	for (const Ref<Entity> &e : list) {
		if (!e->dead && !e->is_bld && e->owner_id == pid) {
			out.push_back(e);
		}
	}
	return out;
}

Array SimCore::armed_units(int pid) const {
	Array out;
	for (const Ref<Entity> &e : list) {
		if (!e->dead && !e->is_bld && e->armed && e->owner_id == pid) {
			out.push_back(e);
		}
	}
	return out;
}

// Dieselbe Bedingung wie AIPlayer._is_idle()
Array SimCore::idle_units(int pid) {
	Array out;
	open();
	for (const Ref<Entity> &e : list) {
		if (e->dead || e->is_bld || !e->armed || e->owner_id != pid || !e->order.is_empty() || e->next_hex >= 0 ||
				!e->path.is_empty()) {
			continue;
		}
		if (e->air || (allied(tile_owner[e->hex], pid) && control[e->hex] >= 100.0f)) {
			out.push_back(e);
		}
	}
	close();
	return out;
}

Array SimCore::idle_hunters(int pid) {
	Array out;
	open();
	for (const Ref<Entity> &e : list) {
		if (!e->dead && !e->is_bld && !e->armed && e->auto_mode == 7 && e->owner_id == pid && e->order.is_empty() &&
				e->next_hex < 0 && e->path.is_empty() && allied(tile_owner[e->hex], pid) && control[e->hex] >= 100.0f) {
			out.push_back(e);
		}
	}
	close();
	return out;
}

Array SimCore::buildings(int pid, const String &type) const {
	Array out;
	const bool any = type.is_empty();
	for (const Ref<Entity> &e : list) {
		if (e->is_bld && !e->dead && (pid < 0 || e->owner_id == pid) && (any || e->type == type)) {
			out.push_back(e);
		}
	}
	return out;
}

int SimCore::count_units(int pid, const String &type) const {
	int out = 0;
	const bool any = type.is_empty();
	for (const Ref<Entity> &e : list) {
		out += !e->dead && !e->is_bld && e->owner_id == pid && (any || e->type == type);
	}
	return out;
}

int SimCore::enemy_air(int pid) const {
	int out = 0;
	for (const Ref<Entity> &e : list) {
		out += !e->dead && e->air && teams[e->owner_id] != teams[pid];
	}
	return out;
}

int SimCore::threat(int pid, int radius) {
	const int64_t others = ~(int64_t(1) << teams[pid]);
	const Entity *first = nullptr;
	for (const Ref<Entity> &b : list) {
		if (!b->is_bld || b->dead || b->owner_id != pid || b->type == String("foerderturm")) {
			continue; // für entfernte Fördertürme soll nicht jedes Mal die Armee umkehren
		}
		for (int j : near(b->hex, radius)) {
			if ((hex_teams[j] & others) == 0) {
				continue;
			}
			for (const Entity *e : hex_units[j]) {
				if (!e->dead && teams[e->owner_id] != teams[pid] && (!first || e->id < first->id)) {
					first = e;
				}
			}
		}
	}
	return first ? first->hex : -1;
}

// Nächste gegnerische Einheit; mit Luftabwehr zählt sie wie 8 Felder weiter weg
int SimCore::air_prey(int pid, int from) const {
	ERR_FAIL_INDEX_V(from, n, -1);
	int best = -1;
	int best_s = INT32_MAX;
	for (const Ref<Entity> &e : list) {
		if (e->dead || e->is_bld || teams[e->owner_id] == teams[pid]) {
			continue;
		}
		const int s = dist(from, e->hex) + (e->aa ? 8 : 0);
		if (s < best_s) {
			best_s = s;
			best = e->hex;
		}
	}
	return best;
}

// Bestes Feld zum Erobern: nah, gern Rohstoffe, lieber gegnerisch als neutral, mit etwas Zufall.
// Rohstofffelder werden alle geprüft, die übrigen ringweise von innen nach außen, bis kein weiter
// entferntes mehr gewinnen kann. claims: Felder, zu denen schon ein Trupp unterwegs ist.
int SimCore::capture_target(int pid, int from, const PackedInt32Array &resources, const Dictionary &claims,
		const Ref<RandomNumberGenerator> &rng) {
	ERR_FAIL_INDEX_V(from, n, -1);
	ERR_FAIL_COND_V(rng.is_null(), -1);
	static const double ENEMY_BONUS = 1.5, RESOURCE_BONUS = 6.0, LUCK = 1.5;
	static const int DIRS[6][2] = { { 1, 0 }, { 1, -1 }, { 0, -1 }, { -1, 0 }, { -1, 1 }, { 0, 1 } };
	open();
	int best = -1;
	double best_s = INFINITY;
	// Feld i im Abstand d prüfen
	auto consider = [&](int i, int d, double bonus) {
		const int own = tile_owner[i];
		const bool friendly = own >= 0 && allied(own, pid);
		if ((friendly && control[i] >= 100.0f) || !(walkable(i) || enemy_derrick(i, pid)) || claims.has(i)) {
			return;
		}
		double s = d + rng->randf() * LUCK - bonus;
		if (own >= 0 && !friendly) {
			s -= ENEMY_BONUS;
		}
		if (s < best_s) {
			best_s = s;
			best = i;
		}
	};
	for (int i : resources) {
		consider(i, dist(from, i), RESOURCE_BONUS);
	}
	for (int d = 0; d - ENEMY_BONUS < best_s; d++) {
		bool on_map = false;
		int q = cq[from] - d, r = cr[from] + d;
		for (int k = 0; k < std::max(1, 6 * d); k++) {
			const int i = from_cube(q, r);
			if (i >= 0) {
				on_map = true;
				if (resource[i] != 1) {
					consider(i, d, 0.0);
				}
			}
			if (d > 0) {
				q += DIRS[k / d][0];
				r += DIRS[k / d][1];
			}
		}
		if (!on_map) {
			break;
		}
	}
	close();
	return best;
}

// ---------------------------------------------------------------- Anzeige

Dictionary SimCore::snapshot(const Dictionary &ents, int last_id) {
	const Array all = ents.values();
	const int count = all.size();
	PackedInt32Array ids, hexes;
	PackedVector3Array pos;
	PackedFloat32Array vals;
	PackedByteArray marks;
	Array fresh;
	ids.resize(count);
	hexes.resize(count);
	pos.resize(count);
	vals.resize(count * 3);
	marks.resize(count);
	int32_t *w_id = ids.ptrw();
	int32_t *w_hex = hexes.ptrw();
	Vector3 *w_pos = pos.ptrw();
	float *w_val = vals.ptrw();
	uint8_t *w_mark = marks.ptrw();
	for (int k = 0; k < count; k++) {
		const Entity *e = as_entity(all[k]);
		ERR_FAIL_NULL_V(e, Dictionary());
		w_id[k] = e->id;
		w_hex[k] = e->hex;
		w_pos[k] = e->pos;
		w_val[k * 3] = e->hp;
		w_val[k * 3 + 1] = e->facing;
		w_val[k * 3 + 2] = e->aim;
		w_mark[k] = e->auto_mode + 8 * e->squad;
		if (e->id > last_id) {
			fresh.push_back(Array::make(e->id, e->type, e->owner_id, e->is_bld));
		}
	}
	Dictionary out;
	out["id"] = ids;
	out["hex"] = hexes;
	out["pos"] = pos;
	out["val"] = vals;
	out["mark"] = marks;
	out["fresh"] = fresh;
	return out;
}

void SimCore::apply(const Dictionary &ents, const Dictionary &frame, int from, int count) {
	const PackedInt32Array ids = frame["id"];
	const PackedInt32Array hexes = frame["hex"];
	const PackedVector3Array pos = frame["pos"];
	const PackedFloat32Array vals = frame["val"];
	const PackedByteArray marks = frame["mark"];
	const int64_t upto = std::min<int64_t>(ids.size(), (int64_t)from + count);
	for (int64_t k = from; k < upto; k++) {
		Entity *e = as_entity(ents.get(ids[k], Variant()));
		ERR_CONTINUE(e == nullptr);
		e->hex = hexes[k];
		e->pos = pos[k];
		e->hp = vals[k * 3];
		e->facing = vals[k * 3 + 1];
		e->aim = vals[k * 3 + 2];
		e->auto_mode = marks[k] % 8;
		e->squad = marks[k] / 8;
	}
}

void SimCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("setup", "game", "grid", "consts", "slots_inf", "slots_veh"), &SimCore::setup);
	ClassDB::bind_method(D_METHOD("rebuild", "ents", "full"), &SimCore::rebuild);
	ClassDB::bind_method(D_METHOD("add", "entity"), &SimCore::add);
	ClassDB::bind_method(D_METHOD("building_counts", "player_n"), &SimCore::building_counts);
	ClassDB::bind_method(D_METHOD("begin_work"), &SimCore::begin_work);
	ClassDB::bind_method(D_METHOD("work", "dt", "upto"), &SimCore::work);
	ClassDB::bind_method(D_METHOD("capture", "dt"), &SimCore::capture);
	ClassDB::bind_method(D_METHOD("update_visibility"), &SimCore::update_visibility);
	ClassDB::bind_method(D_METHOD("in_range", "src", "target"), &SimCore::in_range);
	ClassDB::bind_method(D_METHOD("free_hex_near", "center_hex", "slots"), &SimCore::free_hex_near);
	ClassDB::bind_method(D_METHOD("auto_target", "pid", "from", "anchor", "level", "claims"), &SimCore::auto_target);
	ClassDB::bind_method(D_METHOD("units", "pid"), &SimCore::units);
	ClassDB::bind_method(D_METHOD("armed_units", "pid"), &SimCore::armed_units);
	ClassDB::bind_method(D_METHOD("post_target", "lead", "level", "claims"), &SimCore::post_target);
	ClassDB::bind_method(D_METHOD("idle_units", "pid"), &SimCore::idle_units);
	ClassDB::bind_method(D_METHOD("idle_hunters", "pid"), &SimCore::idle_hunters);
	ClassDB::bind_method(D_METHOD("enemy_near", "hx", "pid"), &SimCore::enemy_near);
	ClassDB::bind_method(D_METHOD("buildings", "pid", "type"), &SimCore::buildings);
	ClassDB::bind_method(D_METHOD("count_units", "pid", "type"), &SimCore::count_units);
	ClassDB::bind_method(D_METHOD("enemy_air", "pid"), &SimCore::enemy_air);
	ClassDB::bind_method(D_METHOD("threat", "pid", "radius"), &SimCore::threat);
	ClassDB::bind_method(D_METHOD("air_prey", "pid", "from"), &SimCore::air_prey);
	ClassDB::bind_method(D_METHOD("capture_target", "pid", "from", "resources", "claims", "rng"), &SimCore::capture_target);
	ClassDB::bind_static_method("SimCore", D_METHOD("snapshot", "ents", "last_id"), &SimCore::snapshot);
	ClassDB::bind_static_method("SimCore", D_METHOD("apply", "ents", "frame", "from", "count"), &SimCore::apply);
}
