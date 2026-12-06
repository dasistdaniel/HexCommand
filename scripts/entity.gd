class_name Entity
extends RefCounted
## Einheit oder Gebäude in der Simulation (reine Daten, keine Grafik).

var id := 0
var kind := "unit"          # "unit" oder "building"
var type := ""
var def: Dictionary = {}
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
	return def.get("air", false)


func is_infantry() -> bool:
	return kind == "unit" and def.get("armor", "") == "inf"
