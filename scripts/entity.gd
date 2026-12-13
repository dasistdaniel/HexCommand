class_name Entity
extends RefCounted
## Einheit oder Gebäude in der Simulation (reine Daten, keine Grafik).

var id := 0
var kind := "unit"          # "unit" oder "building"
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
var order: Dictionary = {}  # {"type": "move"/"amove"/"attack"/"deploy", ...}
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
