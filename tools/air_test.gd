extends SceneTree
## Test für Flieger: über Wasser und Berge, kein Erobern, kein Platzbedarf,
## Luftabwehr nur durch Raketentrupp, Turm, Flakpanzer und andere Hubschrauber.
## Aufruf: godot --headless --path . --script res://tools/air_test.gd

var fails := 0


func check(ok: bool, text: String) -> void:
	print("  %s  %s" % ["OK    " if ok else "FEHLER", text])
	if not ok:
		fails += 1


func run(g: GameState, secs: float) -> void:
	for s in int(secs / Defs.TICK):
		g.step(Defs.TICK)


func _init() -> void:
	var g := GameState.new()
	root.add_child(g)
	g.setup({
		"w": 44, "h": 32, "seed": 7, "win": 90.0,
		"players": [
			{"name": "A", "color": Color.BLUE, "faction": 0, "ai": false},
			{"name": "B", "color": Color.RED, "faction": 1, "ai": false},
		],
	})
	var grid: HexGrid = g.grid
	var bases: Array = []
	for e in g.ents.values():
		if e.type == "bauhof":
			bases.append(e.hex)
	# Die Starteinheiten sollen nicht dazwischenfunken
	for e in g.ents.values():
		if e.kind == "unit":
			g._remove(e)

	# --- Fliegen: zu einem Wasser- oder Bergfeld, das eine Bodeneinheit nicht betreten kann
	var blocked := -1
	for i in grid.n:
		if not grid.terrain_ok(i) and grid.dist(i, bases[0]) >= 4 and grid.dist(i, bases[0]) <= 14 and grid.dist(i, bases[1]) > 8:
			var inner := true
			for nb in grid.nbs[i]:
				if grid.terrain_ok(nb):
					inner = false
			if inner:
				blocked = i
				break
	check(blocked >= 0, "Wasser- oder Bergfeld ohne Landnachbarn gefunden (%s)" % (Defs.TERRAIN_NAMES[grid.terrain[blocked]] if blocked >= 0 else "-"))
	var start := g._free_hex_near(bases[0], 5)
	var heli := g.spawn_unit(0, "heli", start, grid.center(start))
	var tank := g.spawn_unit(0, "panzer", start, grid.center(start))
	tank.auto_mode = 0
	check(grid.occ[start] == 5, "Hubschrauber belegt keinen Platz auf dem Feld (belegt: %d)" % grid.occ[start])
	g.submit_command({"type": "move", "player": 0, "units": [heli.id, tank.id], "hex": blocked})
	run(g, 14.0)
	check(heli.hex == blocked, "Hubschrauber steht über dem Feld (Abstand %d)" % grid.dist(heli.hex, blocked))
	check(tank.hex != blocked and grid.terrain_ok(tank.hex), "der Panzer bleibt an Land")
	check(heli.order.is_empty(), "Befehl nach der Ankunft erledigt")
	check(heli.pos.y > grid.top_y(blocked) + 0.8, "fliegt in der Höhe (%.2f über Grund)" % (heli.pos.y - grid.top_y(blocked)))
	g._remove(tank)

	# --- Erobern: Hubschrauber über neutralem Feld nimmt es nicht ein
	var neutral := -1
	for i in grid.in_radius(bases[0], 8):
		if grid.walkable(i) and grid.tile_owner[i] < 0 and grid.dist(i, bases[1]) > 10:
			neutral = i
			break
	g.submit_command({"type": "move", "player": 0, "units": [heli.id], "hex": neutral})
	run(g, 12.0)
	check(heli.hex == neutral and grid.tile_owner[neutral] < 0 and grid.control[neutral] == 0.0,
		"Hubschrauber erobert kein Feld (Kontrolle %d)" % grid.control[neutral])

	# --- Luftabwehr: wer trifft den Hubschrauber?
	var spot := neutral
	var around: Array = []
	for j in grid.in_radius(spot, 2):
		if grid.dist(spot, j) == 2 and grid.walkable(j):
			around.append(j)
	check(around.size() >= 1, "Feld für die Gegner gefunden")
	var foe_hex: int = around[0]
	heli.order = {}
	for type in ["schuetze", "scharf", "buggy", "panzer", "artillerie", "raketen", "flak"]:
		var foe := g.spawn_unit(1, type, foe_hex, grid.center(foe_hex))
		foe.auto_mode = 0
		heli.hp = heli.max_hp
		g._rebuild_hex_units()
		g.submit_command({"type": "attack", "player": 1, "units": [foe.id], "target": heli.id})
		# der Hubschrauber soll nur einstecken
		var before := heli.hp
		for s in int(4.0 / Defs.TICK):
			heli.cooldown = 9.0
			g.step(Defs.TICK)
		var hit := heli.hp < before
		var should: bool = Defs.UNITS[type].get("aa", false)
		check(hit == should, "%s %s den Hubschrauber%s" % [Defs.UNITS[type]["name"], "trifft" if hit else "trifft nicht",
			"" if not hit else " (%d Schaden in 4 s)" % (before - heli.hp)])
		if not should:
			check(foe.order.is_empty(), "  … und nimmt den Angriffsbefehl gar nicht an")
		if g.ents.has(foe.id):
			g._remove(foe)
	# Geschützturm
	var turm := g.spawn_building(1, "turm", foe_hex)
	heli.hp = heli.max_hp
	heli.cooldown = 9.0
	g._rebuild_hex_units()
	for s in int(3.0 / Defs.TICK):
		heli.cooldown = 9.0
		g.step(Defs.TICK)
	check(heli.hp < heli.max_hp, "Geschützturm trifft den Hubschrauber")
	g._remove(turm)

	# --- Der Hubschrauber greift an: Panzer in Reichweite 2 verliert Leben, kann sich nicht wehren
	heli.hp = heli.max_hp
	heli.cooldown = 0.0
	var victim := g.spawn_unit(1, "panzer", foe_hex, grid.center(foe_hex))
	victim.auto_mode = 0
	g._rebuild_hex_units()
	run(g, 5.0)
	check(victim.hp < victim.max_hp, "Hubschrauber beschießt den Panzer (%d / %d)" % [victim.hp, victim.max_hp])
	check(heli.hp == heli.max_hp, "der Panzer kann nicht zurückschießen")
	check(victim.order.is_empty(), "und läuft ihm nicht hinterher")

	# --- Produktion: Flugplatz braucht die Waffenfabrik, der Hubschrauber den Flugplatz
	var p: PlayerState = g.players[0]
	g._update_counts()
	check(g.can_build(p, "heli") != "", "ohne Flugplatz kein Hubschrauber: " + g.can_build(p, "heli"))
	check(g.can_build(p, "flugplatz") != "", "ohne Waffenfabrik kein Flugplatz: " + g.can_build(p, "flugplatz"))
	for b in ["kaserne", "fabrik", "flugplatz"]:
		g.spawn_building(0, b, g._free_hex_near(bases[0], 20))
	p.credits = 5000.0
	g.submit_command({"type": "queue", "player": 0, "item": "heli"})
	var n0 := 0
	for e in g.ents.values():
		if e.owner_id == 0 and e.type == "heli":
			n0 += 1
	run(g, float(Defs.UNITS["heli"]["time"]) + 3.0)
	var n1 := 0
	for e in g.ents.values():
		if e.owner_id == 0 and e.type == "heli":
			n1 += 1
	check(n1 == n0 + 1, "Hubschrauber aus dem Flugplatz gebaut (%d -> %d), Konto %d" % [n0, n1, p.credits])

	print("ERGEBNIS: ", "OK" if fails == 0 else "%d FEHLER" % fails)
	quit(0 if fails == 0 else 1)
