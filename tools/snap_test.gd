extends SceneTree
## Prüft die Spielstände fürs Netz (NetSnap) ohne Verbindung: Ein Client, der nur Änderungen bekommt,
## muss immer genau das wissen, was sein Team auf dem Server sieht. Dazu ausgelassene und volle
## Stände und beschädigte Daten.
##   godot --headless --path . --script res://tools/snap_test.gd

var bad := 0
var map_size := 1


func _initialize() -> void:
	for s in [1, NetProto.SIZES.size() - 1]:
		map_size = s
		print("Karte ", NetProto.SIZE_NAMES[s])
		_follow()
		_damaged()
	print("ERGEBNIS: ", "OK" if bad == 0 else "%d FEHLER" % bad)
	quit(0 if bad == 0 else 1)


func check(ok: bool, what: String) -> void:
	print("  ", "ok     " if ok else "FEHLER ", what)
	if not ok:
		bad += 1


func _cfg() -> Dictionary:
	var pl: Array = []
	for k in 6:
		pl.append({"name": "S%d" % k, "color": Defs.COLORS[k], "faction": 0, "ai": k > 2, "difficulty": 1, "team": k / 2})
	var c := NetProto.map_cfg(map_size, 1, 6)
	c.merge({"seed": 77, "win": 1000.0, "players": pl})
	return c


func _server(units: int) -> GameState:
	var g := GameState.new()
	g.setup(_cfg())
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var types: Array = Defs.UNITS.keys()
	while g.ents.size() < units:
		var i := rng.randi() % g.grid.n
		var t: String = types[rng.randi() % types.size()]
		if g.grid.walkable(i) and g.grid.occ[i] + int(Defs.UNITS[t]["slots"]) <= Defs.HEX_CAPACITY:
			g.spawn_unit(rng.randi() % 6, t, i, g.grid.center(i))
	for p in 3:
		var ids: Array = g.ents.values().filter(func(e): return e.owner_id == p and e.kind == "unit").map(func(e): return e.id)
		g.submit_command({"type": "auto", "player": p, "units": ids, "level": 3})
	return g


func _client() -> GameState:
	var g := GameState.new()
	g.remote = true
	g.setup(_cfg())
	return g


func _follow() -> void:
	print("Änderungen ergeben den Stand des Servers")
	var srv := _server(900)
	var pids := [0, 1, 2]   # 0 und 1 sind verbündet
	var clients: Array = pids.map(func(_p): return _client())
	var out: Array = pids.map(func(_p): return NetProto.new_snap())
	var inp: Array = pids.map(func(_p): return NetProto.new_snap())
	var errs := {}
	var full_at := [0, 301, 600]
	var shots := 0
	for k in 900:
		srv.step(Defs.TICK)
		if k % 2 == 1:
			continue
		for c in pids.size():
			if c == 1 and k % 100 < 30:
				continue   # dieser Spieler kommt eine Weile nicht nach
			if k in full_at:
				out[c].reset()
			var d := NetProto.make_snapshot(out[c], srv, pids[c], true, srv.events)
			if not NetProto.apply_snapshot(inp[c], clients[c], pids[c], bytes_to_var(var_to_bytes(d))):
				errs["Daten passen nicht"] = k
			shots += clients[c].events.size()
			clients[c].events.clear()
			var e := _diff(srv, clients[c], pids[c])
			if e != "":
				errs[e] = k
		srv.events.clear()
	check(errs.is_empty(), "450 Stände für 3 Spieler, am Ende %d Objekte, %d Ereignisse %s" % [srv.ents.size(), shots, errs if not errs.is_empty() else ""])
	for c in clients:
		c.free()
	srv.free()


func _diff(a: GameState, b: GameState, pid: int) -> String:
	var n := 0
	for e: Entity in a.ents.values():
		if not a.is_visible_to(e, pid):
			continue
		n += 1
		var o: Entity = b.ents.get(e.id)
		if o == null:
			return "Objekt fehlt"
		if o.type != e.type or o.kind != e.kind or o.owner_id != e.owner_id or o.hex != e.hex or o.max_hp != e.max_hp:
			return "Objekt falsch"
		if o.pos.distance_to(e.pos) > 0.01 or absf(o.hp - e.hp) > 0.07:
			return "Ort oder Zustand falsch"
		if absf(angle_difference(o.facing, e.facing)) > 0.02 or absf(angle_difference(o.aim, e.aim)) > 0.02:
			return "Richtung falsch"
		if e.owner_id == pid and (o.auto_mode != e.auto_mode or o.squad != e.squad):
			return "Auto-Modus oder Verband falsch"
		if e.kind == "building" and b.building_at(e.hex) != o:
			return "Gebäude steht nicht auf dem Feld"
	if b.ents.size() != n:
		return "Objekte zu viel"
	var ga := a.grid
	var gb := b.grid
	if ga.tile_owner != gb.tile_owner or ga.capturer != gb.capturer or ga.occ != gb.occ:
		return "Felder falsch"
	for i in ga.n:
		if int(ga.control[i]) != int(gb.control[i]):
			return "Kontrolle falsch"
	var p: PlayerState = a.players[pid]
	var q: PlayerState = b.players[pid]
	if p.visible != q.visible or p.explored != q.explored:
		return "Sicht falsch"
	if p.counts != q.counts or absf(p.credits - q.credits) > 0.01:
		return "Spieler falsch"
	return ""


## Beschädigte Daten dürfen nichts abstürzen lassen; danach hilft ein voller Stand
func _damaged() -> void:
	print("Beschädigte Daten")
	var srv := _server(400)
	var cli := _client()
	var out := NetProto.new_snap()
	var inp := NetProto.new_snap()
	var rng := RandomNumberGenerator.new()
	rng.seed = 8
	var refused := 0
	for k in 600:
		srv.step(Defs.TICK)
		if k % 5 == 0:
			out.reset()
		var raw := out.write(srv.core, 0, true, srv.events)
		srv.events.clear()
		if rng.randf() < 0.5:
			raw.resize(rng.randi() % raw.size())
		for j in 1 + rng.randi() % 8:
			if raw.size() > 0:
				raw[rng.randi() % raw.size()] = rng.randi() % 256
		if not inp.apply(cli.core, 0, raw):
			refused += 1
		cli.core.rebuild(cli.ents, false)
		cli.events.clear()
	check(refused > 300, "%d von 600 beschädigten Ständen erkannt, kein Absturz" % refused)
	out.reset()
	var ok := NetProto.apply_snapshot(inp, cli, 0, NetProto.make_snapshot(out, srv, 0, true, []))
	check(ok and _diff(srv, cli, 0) == "", "ein voller Stand stellt alles wieder her %s" % _diff(srv, cli, 0))
	srv.free()
	cli.free()
