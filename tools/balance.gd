extends SceneTree
## Balance messen. Drei Messungen, wählbar über das erste Argument:
##   godot --headless --path . --script res://tools/balance.gd -- duel
##       Jede Einheit gegen jede andere, beide Seiten für dasselbe Geld.
##   godot --headless --path . --script res://tools/balance.gd -- assault
##       Gruppen für festes Geld gegen eine Stellung aus Türmen (und Besatzung).
##   godot --headless --path . --script res://tools/balance.gd -- games ban=heli n=8
##       Ganze KI-Spiele: eine KI baut die Einheit nicht, die andere schon.
## Zahlen sind "Restwert": Kosten der überlebenden Einheiten, gewichtet mit ihrem Leben.

const FIGHTERS := ["schuetze", "raketen", "scharf", "buggy", "panzer", "flak", "artillerie", "heli"]
const BUDGET := 5600.0
const GAP := 7           # Abstand der beiden Startpunkte in Feldern
const SEEDS := [3, 11, 29]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var mode: String = args[0] if args.size() > 0 else "duel"
	match mode:
		"duel": _duels()
		"assault": _assaults()
		"games": _games(args)
		_: print("Unbekannt: ", mode)
	quit()


# ---------------------------------------------------------------- Aufbau

func _new_game(sd: int, ai := false) -> GameState:
	var g := GameState.new()
	root.add_child(g)
	g.setup({
		"w": 32, "h": 24, "seed": sd, "win": 60.0 if ai else 99.0,
		"players": [
			{"name": "A", "color": Color.BLUE, "faction": 0, "ai": ai, "difficulty": 1},
			{"name": "B", "color": Color.RED, "faction": 1, "ai": ai, "difficulty": 1},
		],
	})
	g.running = true
	return g


func _free(g: GameState) -> void:
	root.remove_child(g)
	g.free()


## Zwei Startpunkte auf offener Ebene, GAP Felder auseinander, weit weg von den Basen
func _arena(g: GameState) -> Array:
	var grid: HexGrid = g.grid
	var bases: Array = []
	for e in g.ents.values():
		if e.type == "bauhof":
			bases.append(e.hex)
	var best: Array = []
	var best_s := -1.0
	for a in grid.n:
		if _openness(grid, a) < 0.9:
			continue
		for b in grid.in_radius(a, GAP):
			if b <= a or grid.dist(a, b) != GAP or _openness(grid, b) < 0.9:
				continue
			if grid.find_path(a, b).size() > GAP + 1:
				continue
			var far := 99
			for bs in bases:
				far = mini(far, mini(grid.dist(a, bs), grid.dist(b, bs)))
			var s := float(mini(far, 7)) + _openness(grid, a) + _openness(grid, b)
			if s > best_s:
				best_s = s
				best = [a, b]
	return best


## Anteil flacher, offener Felder im Umkreis 2
func _openness(grid: HexGrid, i: int) -> float:
	if not grid.terrain_ok(i) or grid.terrain[i] != Defs.T_PLAIN or grid.height[i] != 0:
		return 0.0
	var ok := 0
	var all := 0
	for j in grid.in_radius(i, 2):
		all += 1
		if grid.terrain[j] == Defs.T_PLAIN and grid.height[j] == 0:
			ok += 1
	return float(ok) / all if all >= 19 else 0.0


func _clear_units(g: GameState) -> void:
	for e in g.ents.values():
		if e.kind == "unit":
			g._remove(e)


func _count_for(type: String, budget: float) -> int:
	return maxi(1, int(budget / float(Defs.UNITS[type]["cost"])))


func _spawn_group(g: GameState, pid: int, type: String, n: int, center: int) -> float:
	var d: Dictionary = Defs.UNITS[type]
	for k in n:
		var hx := g._free_hex_near(center, int(d["slots"]))
		if hx < 0:
			hx = center
		var u := g.spawn_unit(pid, type, hx, g.grid.center(hx))
		u.auto_mode = 0
		u.pos.y = g.grid.top_y(hx)
	return float(d["cost"]) * n


func _value(g: GameState, pid: int, units_only := true) -> float:
	var v := 0.0
	for e in g.ents.values():
		if e.owner_id == pid and not e.dead and (e.kind == "unit" or not units_only) and e.type != "bauhof":
			v += float(e.def["cost"]) * e.hp / e.max_hp
	return v


func _units(g: GameState, pid: int) -> Array:
	var out: Array = []
	for e in g.ents.values():
		if e.owner_id == pid and e.kind == "unit" and not e.dead:
			out.append(e)
	return out


## Wie ein aufmerksamer Spieler: wer nichts zu tun hat, rückt gegen den nächsten Gegner vor
func _push(g: GameState, pid: int, foes: Array) -> void:
	if foes.is_empty():
		return
	for u in _units(g, pid):
		if not u.order.is_empty():
			continue
		var best: Entity = null
		for f in foes:
			if f.dead or not g._can_hit(u, f):
				continue
			if best == null or g.grid.dist(u.hex, f.hex) < g.grid.dist(u.hex, best.hex):
				best = f
		if best == null:
			continue
		if best.kind == "building":
			g.submit_command({"type": "attack", "player": pid, "units": [u.id], "target": best.id})
		else:
			g.submit_command({"type": "move", "player": pid, "units": [u.id], "hex": best.hex, "amove": true})


# ---------------------------------------------------------------- Duelle

## Liefert [Restwert A in %, Restwert B in %, Dauer]
func _duel(sd: int, ta: String, tb: String) -> Array:
	var g := _new_game(sd)
	var ar := _arena(g)
	if ar.is_empty():
		_free(g)
		return []
	_clear_units(g)
	var spend_a := _spawn_group(g, 0, ta, _count_for(ta, BUDGET), ar[0])
	var spend_b := _spawn_group(g, 1, tb, _count_for(tb, BUDGET), ar[1])
	g._rebuild_hex_units()
	var t := 0.0
	var next_push := 0.0
	while t < 150.0:
		if t >= next_push:
			next_push = t + 4.0
			_push(g, 0, _units(g, 1))
			_push(g, 1, _units(g, 0))
		g.step(Defs.TICK)
		g.events.clear()
		t += Defs.TICK
		if _units(g, 0).is_empty() or _units(g, 1).is_empty():
			break
	var res := [_value(g, 0) / spend_a * 100.0, _value(g, 1) / spend_b * 100.0, t]
	_free(g)
	return res


func _duels() -> void:
	print("DUELLE  je Seite %d $ (%s), Abstand %d Felder, %d Karten" % [int(BUDGET), _counts_text(), GAP, SEEDS.size()])
	print("Zahl = Vorsprung der Zeilen-Einheit in Prozentpunkten Restwert (+100: gewinnt ohne Verlust, -100: wird ohne Wirkung vernichtet)")
	var n := FIGHTERS.size()
	var m: Array = []
	for i in n:
		var row: Array = []
		row.resize(n)
		row.fill(0.0)
		m.append(row)
	for i in n:
		for j in range(i, n):
			var sum := 0.0
			var cnt := 0
			for sd in SEEDS:
				# beide Seiten einmal links, einmal rechts
				for flip in [false, true]:
					var r := _duel(sd, FIGHTERS[j] if flip else FIGHTERS[i], FIGHTERS[i] if flip else FIGHTERS[j])
					if r.is_empty():
						continue
					sum += (r[1] - r[0]) if flip else (r[0] - r[1])
					cnt += 1
			var v := sum / maxi(cnt, 1)
			m[i][j] = v
			m[j][i] = -v
		print("  … ", FIGHTERS[i], " fertig")
	var head := "%-12s" % ""
	for t in FIGHTERS:
		head += "%7s" % String(t).left(6)
	print(head + "   Schnitt")
	for i in n:
		var line := "%-12s" % FIGHTERS[i]
		var avg := 0.0
		for j in n:
			line += "%7s" % ("·" if i == j else "%+d" % roundi(m[i][j]))
			if i != j:
				avg += m[i][j]
		print(line + "   %+6.1f" % (avg / (n - 1)))


func _counts_text() -> String:
	var parts: Array = []
	for t in FIGHTERS:
		parts.append("%d %s" % [_count_for(t, BUDGET), t])
	return ", ".join(parts)


# ---------------------------------------------------------------- Angriff auf eine Stellung

const DEFENSES := {
	"3 Türme": {"turm": 3},
	"2 Türme + 8 Schützen + 4 Raketen": {"turm": 2, "schuetze": 8, "raketen": 4},
	"2 Türme + 3 Flak + 6 Raketen": {"turm": 2, "flak": 3, "raketen": 6},
}
const ATTACKS := {
	"Schützen": {"schuetze": 1.0},
	"Raketentrupps": {"raketen": 1.0},
	"Buggys": {"buggy": 1.0},
	"Panzer": {"panzer": 1.0},
	"Artillerie": {"artillerie": 1.0},
	"Hubschrauber": {"heli": 1.0},
	"Panzer + Artillerie": {"panzer": 0.55, "artillerie": 0.45},
	"Schützen + Raketen": {"schuetze": 0.4, "raketen": 0.6},
	"Artillerie + Scharfschützen": {"artillerie": 0.75, "scharf": 0.25},
	"Panzer + Hubschrauber": {"panzer": 0.5, "heli": 0.5},
}
const ATTACK_BUDGET := 6000.0


func _assault(sd: int, defense: Dictionary, attack: Dictionary) -> Array:
	var g := _new_game(sd)
	var ar := _arena(g)
	if ar.is_empty():
		_free(g)
		return []
	_clear_units(g)
	var grid: HexGrid = g.grid
	# Türme um den Mittelpunkt der Stellung, mit je einem Feld Abstand
	var spots: Array = [ar[1]]
	for j in grid.in_radius(ar[1], 2):
		if grid.dist(ar[1], j) == 2 and grid.walkable(j) and grid.dist(j, ar[0]) >= GAP - 1:
			var ok := true
			for s in spots:
				if grid.dist(s, j) < 2:
					ok = false
			if ok:
				spots.append(j)
	var def_spend := 0.0
	for k in int(defense.get("turm", 0)):
		g.spawn_building(1, "turm", spots[k % spots.size()])
		def_spend += float(Defs.BUILDINGS["turm"]["cost"])
	for t in defense.keys():
		if t != "turm":
			def_spend += _spawn_group(g, 1, t, int(defense[t]), ar[1])
	var atk_spend := 0.0
	for t in attack.keys():
		atk_spend += _spawn_group(g, 0, t, _count_for(t, ATTACK_BUDGET * float(attack[t])), ar[0])
	g._rebuild_hex_units()
	var t := 0.0
	var next_push := 0.0
	var done := false
	while t < 240.0 and not done:
		if t >= next_push:
			next_push = t + 4.0
			var foes: Array = []
			for e in g.ents.values():
				if e.owner_id == 1 and not e.dead and e.type != "bauhof":
					foes.append(e)
			_push(g, 0, foes)
			done = foes.is_empty()
		g.step(Defs.TICK)
		g.events.clear()
		t += Defs.TICK
		if _units(g, 0).is_empty():
			break
	var res := [_value(g, 0) / atk_spend * 100.0, _value(g, 1, false) / def_spend * 100.0, t, def_spend, atk_spend]
	_free(g)
	return res


func _assaults() -> void:
	print("ANGRIFF AUF EINE STELLUNG  Angreifer %d $, %d Karten. Restwert in Prozent, Zeit bis zur Entscheidung." % [int(ATTACK_BUDGET), SEEDS.size()])
	for dn in DEFENSES.keys():
		var cost := 0.0
		for t in DEFENSES[dn].keys():
			cost += float(Defs.get_def(t)["cost"]) * int(DEFENSES[dn][t])
		print("\nStellung: %s  (%d $)" % [dn, int(cost)])
		print("  %-30s %10s %12s %8s   %s" % ["Angreifer", "Rest Angr.", "Rest Stell.", "Zeit", "Urteil"])
		for an in ATTACKS.keys():
			var a := 0.0
			var d := 0.0
			var tm := 0.0
			var cnt := 0
			var cracked := 0
			for sd in SEEDS:
				var r := _assault(sd, DEFENSES[dn], ATTACKS[an])
				if r.is_empty():
					continue
				a += r[0]
				d += r[1]
				tm += r[2]
				cnt += 1
				if r[1] < 1.0:
					cracked += 1
			cnt = maxi(cnt, 1)
			a /= cnt
			d /= cnt
			tm /= cnt
			var verdict := "%d von %d geknackt" % [cracked, cnt]
			print("  %-30s %9d%% %11d%% %7ds   %s" % [an, roundi(a), roundi(d), roundi(tm), verdict])


# ---------------------------------------------------------------- Ganze KI-Spiele

func _games(args: PackedStringArray) -> void:
	var ban: Array = []
	var n := 6
	for a in args:
		if a.begins_with("ban="):
			ban = Array(a.substr(4).split(",", false))
		elif a.begins_with("n="):
			n = int(a.substr(2))
	var wins_ban := 0
	var wins_full := 0
	var draws := 0
	var pct_ban := 0.0
	var pct_full := 0.0
	var built: Dictionary = {}
	for k in n:
		var g := _new_game(1000 + k * 17, true)
		var side := k % 2   # wer ohne die Einheit spielt, wechselt
		g.ais[side].ban = ban
		var t := 0.0
		while g.running and t < 1500.0:
			g.step(Defs.TICK)
			g.events.clear()
			t += Defs.TICK
		var res := "unentschieden"
		if g.winner == g.players[side].team:
			wins_ban += 1
			res = "ohne gewinnt"
		elif g.winner >= 0:
			wins_full += 1
			res = "mit gewinnt"
		else:
			draws += 1
		pct_ban += g.players[side].percent
		pct_full += g.players[1 - side].percent
		print("  Spiel %d: %s nach %ds  (ohne %.0f %% · mit %.0f %%)" % [k + 1, res, int(t), g.players[side].percent, g.players[1 - side].percent])
		_free(g)
	print("SPIELE ohne %s: %d Siege ohne, %d Siege mit, %d unentschieden · Kartenanteil im Schnitt ohne %.1f %%, mit %.1f %%" % [
		",".join(ban) if not ban.is_empty() else "(nichts gesperrt)", wins_ban, wins_full, draws, pct_ban / n, pct_full / n])
