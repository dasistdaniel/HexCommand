# HexCommand – Entwicklung

[← zurück zur Übersicht](../README.md)

Alle Befehle im Projektordner ausführen.

## Aus dem Quellcode starten

Braucht Godot 4. Zuerst einmal die C++-Teile bauen (siehe unten), dann:

```bash
godot --path .
```

Oder das Projekt im Godot-Editor öffnen und F5 drücken. Benchmark direkt starten: `godot --path . -- --benchmark`.

## C++-Teile

Was bei vielen Einheiten am meisten rechnet, steckt als Godot-Erweiterung in `native/` (`sim_core.h`: Einheiten bewegen, Ziele suchen, schießen, Felder erobern, Suchen für die KI; `entity.h`: Daten einer Einheit oder eines Gebäudes; `net_snap.h`: Spielstände fürs Netz, nur Änderungen; `unit_renderer.h`: Zeichnen der Einheiten). Nach dem Klonen und nach Änderungen dort einmal bauen, sonst startet kein Spiel (braucht `scons` und einen C++-Compiler, lädt beim ersten Mal `godot-cpp`):

```bash
native/build.sh
```

Das baut nur für das eigene System nach `bin/`. Für Releases baut GitHub alle drei Systeme bei jedem Push, der `native/` ändert, und prüft sie in Godot (`.github/workflows/native.yml`); `tools/release.sh` holt das passende Paket ab. Test: `tools/native_test.gd`.

## Spielserver (Docker)

Projektordner auf den Server kopieren (`project.godot`, `scenes/`, `scripts/`, `Dockerfile`, `docker-compose.yml` genügen), dann:

```bash
docker compose up -d --build
```

Name und Port stehen in `docker-compose.yml` (`HEX_NAME`, `HEX_PORT`). In der Firewall des Servers UDP-Port 7777 freigeben. Logs: `docker compose logs -f`. Server und Spieler müssen denselben Stand haben; neue Versionen deshalb immer mit `tools/release.sh` veröffentlichen (siehe unten).

Ohne Docker, z. B. zum Testen auf dem eigenen Rechner:

```bash
godot --headless --path . -- --server --port=7777 --name="Mein Server"
```

## Release veröffentlichen

Alles committet, `gh` angemeldet:

```bash
tools/release.sh
```

Das Skript schreibt die Versionskennung (`v<Datum>-<Commit>`) nach `build.txt`, exportiert Windows, macOS und Linux nach `build/`, lädt die drei Zips als [GitHub-Release](https://github.com/dasistdaniel/HexCommand/releases/latest) hoch und baut den Spielserver neu (per SSH auf `HEX_HOST`). `NO_RELEASE=1` bzw. `NO_DEPLOY=1` lassen Upload bzw. Server-Update weg.

**Versionsprüfung:** Server und Spieler vergleichen die Kennung beim Beitreten. Bei einem anderen Stand weist der Server den Spieler ab und zeigt beide Versionen und einen anklickbaren Link auf das neueste Release. Ohne `build.txt` (Entwicklung) heißt die Version „dev“. Test: `tools/version_test.gd`.

## Audio

Alle Töne und die Musik werden im Code erzeugt (`scripts/sfx_synth.gd`). Ansagen kommen aus `assets/voice/<key>.wav` (erzeugt mit `tools/make_voice.sh`: Piper mit der Stimme „Thorsten“ aus `~/.local/share/piper/`, falls vorhanden, sonst espeak-ng). Fehlt eine Datei, wird die Sprachausgabe des Systems genutzt, sonst ein Signalton.

## Aufbau

| Datei | Inhalt |
|---|---|
| `scripts/defs.gd` | Alle Spielwerte (Einheiten, Gebäude, Balance) |
| `scripts/hex_grid.gd` | Hex-Geometrie, Feldzustand, Wegfindung (AStar2D) |
| `scripts/map_gen.gd` | Kartengenerator: Rechteck (punktsymmetrisch) und Sechseck (sechsfach drehsymmetrisch) |
| `scripts/game_state.gd` | Simulation; alle Aktionen laufen über `submit_command()` |
| `scripts/sim_runner.gd` | Rechnet Einzelspiel, Menü-Hintergrund und Benchmark in einem eigenen Thread; Anzeige und Eingabe arbeiten mit einem Spiegel des Spielstands |
| `scripts/ai_player.gd` | KI, nutzt dieselben Befehle wie der Spieler |
| `scripts/net_server.gd`, `net_room.gd` | Spielserver: Verbindungen, Versionsprüfung, Räume; ein Raum = Lobby + Simulation |
| `scripts/net_client.gd`, `net_proto.gd` | Client, Nachrichten und Snapshots |
| `scripts/stats_chart.gd` | Verlaufsdiagramm auf dem Endbildschirm |
| `scripts/hud.gd`, `ui_style.gd` | Spieloberfläche: Leiste mit Kartenanteil, Warnbanner, Baumenü, Auswahl mit Befehlen, Verbände, Endbildschirm; gemeinsames Aussehen |
| `scripts/main_menu.gd`, `game_settings.gd` | Hauptmenü (Einzelspieler, Mehrspieler, Einstellungen, Steuerung), gespeicherte Einstellungen |
| `scripts/benchmark.gd` | Benchmark: Ablauf, Messung, Ergebnisanzeige |
| `scripts/lobby_ui.gd` | Mehrspieler-Menü, LAN-Suche, Raumliste, Lobby mit Chat |
| `scripts/world_view.gd`, `shape_batch.gd` | 3D-Darstellung, Platzhalter-Modelle; gleiche Einheiten (und Lebensbalken) werden gruppiert gezeichnet |
| `scripts/camera_rig.gd`, `input_controller.gd`, `hud.gd` | Kamera, Eingabe, Oberfläche |
| `tools/sim_test.gd` | KI gegen KI ohne Grafik, gibt den Spielverlauf aus |

## Tests

KI-gegen-KI-Test:

```bash
godot --headless --path . --script res://tools/sim_test.gd
```

Nach Änderungen an `sim_runner.gd` oder wenn Anzeige oder Oberfläche neue Werte aus dem Spielstand brauchen: `tools/thread_test.gd` prüft, dass das Spiel mit und ohne Thread gleich verläuft.

Weitere Tests: `tools/map_test.gd` (Karten: gleiche Ecken, Wege, Grenzen fürs Netz), `tools/front_test.gd` (Front-Offensive, Front halten, Basis schützen), `tools/derrick_test.gd` (Pionier, Förderturm, Ressourcenjäger, auch bei der KI), `tools/base_test.gd` (Siegziel „Basis zerstören“), `tools/team_test.gd` (2 gegen 2), `tools/rejoin_test.gd` (Verbindungsabbruch, Rückkehr, Ausscheiden), `tools/snap_test.gd` (Spielstände fürs Netz: nur Änderungen, beschädigte Daten), `tools/net_test.gd` (Server, Räume mit Passwort und drei Clients in einem Prozess). Zum Ausprobieren mit Grafik: `godot --path . -- --mp-autostart` eröffnet ein LAN-Spiel gegen die KI und startet es sofort.
