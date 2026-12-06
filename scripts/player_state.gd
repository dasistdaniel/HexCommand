class_name PlayerState
extends RefCounted
## Zustand eines Spielers (Mensch oder KI).

var id := 0
var pname := ""
var color := Color.WHITE
var faction := 0
var is_ai := false
var credits := 0.0
var income := 0.0
var income_mult := 1.0
var speed_mult := 1.0
var tiles := 0
var res_tiles := 0
var percent := 0.0
var alive := true
var team := 0          # Spieler mit gleichem Team sind verbündet
var left := false      # hat das Mehrspieler-Spiel verlassen
var away_t := 0.0      # Verbindung weg: Sekunden bis zum Ausscheiden (0 = da)
var queues: Dictionary = {}
var rally: Dictionary = {"inf": -1, "veh": -1}
var new_auto := 0      # Auto-Modus für neu produzierte Einheiten
var prod_group := 0    # gemeinsame Auto-Gruppe neuer Einheiten
var prod_squad := 0    # Verband, dem neue Einheiten als Verstärkung beitreten (0 = keiner)
var counts: Dictionary = {}          # Gebäudetyp -> Anzahl
## Zahlen für den Endbildschirm (Schlüssel siehe GameState.STAT_KEYS)
var stats: Dictionary = {"units": 0, "units_lost": 0, "kills": 0, "bld": 0, "bld_lost": 0,
	"bld_kills": 0, "captured": 0, "tiles_lost": 0, "earned": 0.0}
var visible := PackedByteArray()     # 0 = nicht sichtbar, 1 = sichtbar, 2 = nah (sieht in Wald)
var explored := PackedByteArray()


func _init(pid: int, player_name: String, col: Color, fac: int, ai: bool, tile_count: int) -> void:
	id = pid
	pname = player_name
	color = col
	faction = fac
	is_ai = ai
	for cat in ["bld", "inf", "veh"]:
		queues[cat] = {"item": "", "progress": 0.0, "ready": false, "list": []}
	visible.resize(tile_count)
	visible.fill(0)
	explored.resize(tile_count)
	explored.fill(0)


func clear_visible() -> void:
	visible.fill(0)


func reveal(i: int, level: int) -> void:
	if visible[i] < level:
		visible[i] = level
	explored[i] = 1
