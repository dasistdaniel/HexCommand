class_name Entity
extends RefCounted
## Einheit oder Gebäude in der Simulation (reine Daten, keine Grafik).

const CMD_NONE := 0
const CMD_MOVE := 1
const CMD_AMOVE := 2
const CMD_ATTACK := 3
const CMD_DEPLOY := 4
const CMDS := {"move": CMD_MOVE, "amove": CMD_AMOVE, "attack": CMD_ATTACK, "deploy": CMD_DEPLOY}

var id := 0
var kind := "unit":         # "unit" oder "building"
	set(v):
		kind = v
		is_bld = v == "building"
var is_bld := false
var type := ""
## Werte aus Defs; die oft gebrauchten stehen zusätzlich in eigenen Feldern (schneller als
## das Nachschlagen im Dictionary, das bei vielen Einheiten viel Zeit kostet)
var def: Dictionary = {}:
	set(v):
		def = v
		slots = int(v.get("slots", 0))
		speed = float(v.get("speed", 0.0))
		power = float(v.get("power", 0.0))
		reach = int(v.get("range", 0))
		min_reach = int(v.get("min_range", 0))
		armed = float(v.get("dmg", 0.0)) > 0.0
		air = v.get("air", false)
		aa = v.get("aa", false)
		infantry = v.get("armor", "") == "inf"
var slots := 0
var speed := 0.0
var power := 0.0
var reach := 0
var min_reach := 0
var armed := false
var air := false
var aa := false
var infantry := false
var owner_id := 0
var hp := 1.0
var max_hp := 1.0
var hex := -1               # aktuelles Feld
var next_hex := -1          # reserviertes Nachbarfeld während der Bewegung
var to_pos := Vector3.ZERO    # wohin sie gerade läuft: Mitte von next_hex oder ihr Platz im Feld
var to_speed := 0.0         # Tempo auf dem Weg dorthin
var goal := -1
var path: Array[int] = []
var pos := Vector3.ZERO
var slot := Vector2.ZERO    # Position innerhalb des Feldes
var settled := false
var at_rest := false        # steht genau auf seinem Platz, muss nicht bewegt werden
var facing := 0.0
var aim := 0.0
var cooldown := 0.0
var scan_t := 0.0
var repath_t := 0.0
var wait_t := 0.0
var target_id := 0
var held_id := 0            # zuletzt geprüftes Ziel: von held_from aus ist es auf held_at in
var held_from := -1         # Reichweite (spart die Prüfung, solange sich beide nicht bewegen)
var held_at := -1
## {"type": "move"/"amove"/"attack"/"deploy", ...}, leer = kein Befehl. Immer ganz ersetzen,
## nicht einzelne Einträge ändern: cmd ist die Art als Zahl, schneller zu vergleichen als Text.
var order: Dictionary = {}:
	set(v):
		order = v
		cmd = CMD_NONE if v.is_empty() else int(CMDS.get(v.get("type", ""), CMD_NONE))
var cmd := CMD_NONE
var auto_mode := 0          # 0 aus, 1 defensiv, 2 offensiv, 3 aggressiv
var auto_anchor := -1       # Mittelpunkt des Einsatzgebiets
var auto_group := 0
var squad := 0              # Verband 1-9, 0 = keiner
var dead := false


func is_unit() -> bool:
	return kind == "unit"


func is_air() -> bool:
	return air


func is_infantry() -> bool:
	return infantry
