class_name Defs
extends RefCounted
## Alle Spielwerte an einer Stelle: Gelände, Einheiten, Gebäude, Balance.

const TICK := 0.05                 # Simulationsschritt (20 Ticks/s)
const HEX_W := 1.7320508           # Breite eines Hexfelds (Radius 1)
const ROW_H := 1.5                 # Zeilenabstand
const HEX_CAPACITY := 20           # Platz pro Feld (Infanterie 1, Fahrzeug 4-5)
const HEIGHT_STEP := 0.28          # Höhe pro Hügelstufe
const BUILD_RADIUS := 4            # Bauradius um einen Bauhof
const START_CREDITS := 2500.0

# Einkommen pro Sekunde
const INCOME_TILE := 0.15
const INCOME_RESOURCE := 3.0

# Eroberung: Kontrollpunkte pro Sekunde = BASE + PER_POWER * Kraftvorsprung (max MAX)
const CAPTURE_BASE := 8.0
const CAPTURE_PER_POWER := 6.0
const CAPTURE_MAX := 50.0

const T_PLAIN := 0
const T_FOREST := 1
const T_MOUNTAIN := 2
const T_WATER := 3
const TERRAIN_NAMES := ["Ebene", "Wald", "Berg", "Wasser"]

const FACTIONS := ["Allianz", "Kollektiv"]
const COLOR_NAMES := ["Blau", "Rot", "Grün", "Gelb", "Orange", "Lila", "Türkis", "Weiß"]
const COLORS := [
	Color(0.22, 0.48, 0.95), Color(0.9, 0.2, 0.18), Color(0.25, 0.8, 0.3), Color(0.95, 0.85, 0.2),
	Color(1.0, 0.55, 0.1), Color(0.65, 0.3, 0.9), Color(0.2, 0.85, 0.85), Color(0.92, 0.92, 0.92),
]

# armor: Rüstungsklasse; vs: Schadensfaktor gegen inf/veh/bld; power: Eroberungskraft
const UNITS := {
	"schuetze": {"name": "Schützen", "cat": "inf", "cost": 100, "time": 4.0, "hp": 60.0, "slots": 1,
		"speed": 1.5, "range": 1, "dmg": 6.0, "rof": 1.0, "armor": "inf", "weapon": "mg",
		"vs": {"inf": 1.0, "veh": 0.25, "bld": 0.3}, "power": 1.0, "sight": 3, "req": [],
		"desc": "Günstige Infanterie, stark gegen Infanterie."},
	"raketen": {"name": "Raketentrupp", "cat": "inf", "cost": 250, "time": 6.0, "hp": 50.0, "slots": 1,
		"speed": 1.2, "range": 2, "dmg": 30.0, "rof": 2.5, "armor": "inf", "weapon": "rocket",
		"vs": {"inf": 0.3, "veh": 1.0, "bld": 0.7}, "power": 1.0, "sight": 3, "req": [],
		"desc": "Panzerabwehr-Infanterie mit Reichweite 2."},
	"scharf": {"name": "Scharfschütze", "cat": "inf", "cost": 300, "time": 7.0, "hp": 45.0, "slots": 1,
		"speed": 1.3, "range": 3, "dmg": 45.0, "rof": 3.0, "armor": "inf", "weapon": "sniper",
		"vs": {"inf": 1.0, "veh": 0.08, "bld": 0.05}, "power": 1.0, "sight": 6, "req": [],
		"desc": "Sieht weit (6 Felder) und trifft Infanterie auf Reichweite 3. Gegen Fahrzeuge und Gebäude fast wirkungslos."},
	"buggy": {"name": "Buggy", "cat": "veh", "cost": 450, "time": 6.0, "hp": 180.0, "slots": 4,
		"speed": 3.0, "range": 1, "dmg": 9.0, "rof": 0.45, "armor": "veh", "weapon": "mg",
		"vs": {"inf": 1.0, "veh": 0.4, "bld": 0.25}, "power": 2.0, "sight": 5, "req": [],
		"desc": "Schneller Späher, gut zum schnellen Erobern."},
	"panzer": {"name": "Kampfpanzer", "cat": "veh", "cost": 800, "time": 10.0, "hp": 450.0, "slots": 5,
		"speed": 1.7, "range": 2, "dmg": 40.0, "rof": 1.8, "armor": "veh", "weapon": "cannon",
		"vs": {"inf": 0.5, "veh": 1.0, "bld": 1.0}, "power": 4.0, "sight": 3, "req": [],
		"desc": "Schwerer Panzer, hohe Eroberungskraft."},
	# min_range: näher als so viele Felder kann die Einheit nicht schießen
	"artillerie": {"name": "Artillerie", "cat": "veh", "cost": 1100, "time": 13.0, "hp": 200.0, "slots": 5,
		"speed": 1.1, "range": 4, "min_range": 2, "dmg": 70.0, "rof": 4.0, "armor": "veh", "weapon": "shell",
		"vs": {"inf": 0.5, "veh": 0.6, "bld": 1.6}, "power": 1.0, "sight": 3, "req": [],
		"desc": "Reichweite 4, stark gegen Gebäude und Türme. Langsam, schwach gepanzert, kann Nachbarfelder nicht beschießen. Einheiten trifft sie nur, wenn jemand sie sieht."},
	"baufahrzeug": {"name": "Baufahrzeug", "cat": "veh", "cost": 2500, "time": 20.0, "hp": 700.0, "slots": 5,
		"speed": 0.9, "range": 0, "dmg": 0.0, "rof": 1.0, "armor": "veh", "weapon": "",
		"vs": {}, "power": 0.0, "sight": 3, "req": [], "mcv": true,
		"desc": "Baut sich zu einem neuen Bauhof auf (Taste B)."},
}

const BUILDINGS := {
	"bauhof": {"name": "Bauhof", "cat": "bld", "cost": 3000, "time": 0.0, "hp": 2000.0, "sight": 4,
		"buildable": false, "req": [], "desc": ""},
	"kaserne": {"name": "Kaserne", "cat": "bld", "cost": 500, "time": 8.0, "hp": 800.0, "sight": 3,
		"buildable": true, "req": [], "desc": "Bildet Infanterie aus."},
	"fabrik": {"name": "Waffenfabrik", "cat": "bld", "cost": 1500, "time": 14.0, "hp": 1400.0, "sight": 3,
		"buildable": true, "req": ["kaserne"], "desc": "Baut Fahrzeuge."},
	"turm": {"name": "Geschützturm", "cat": "bld", "cost": 700, "time": 9.0, "hp": 900.0, "sight": 4,
		"buildable": true, "req": ["kaserne"], "range": 3, "dmg": 30.0, "rof": 1.3, "weapon": "cannon",
		"vs": {"inf": 0.8, "veh": 1.0, "bld": 0.5}, "desc": "Verteidigung mit Reichweite 3."},
}

const PRODUCER := {"bld": "bauhof", "inf": "kaserne", "veh": "fabrik"}
const BUILD_MENU := {
	"bld": ["kaserne", "fabrik", "turm"],
	"inf": ["schuetze", "raketen", "scharf"],
	"veh": ["buggy", "panzer", "artillerie", "baufahrzeug"],
}

static func get_def(t: String) -> Dictionary:
	if UNITS.has(t):
		return UNITS[t]
	if BUILDINGS.has(t):
		return BUILDINGS[t]
	return {}
