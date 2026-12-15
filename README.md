# HexCommand

Echtzeit-Strategie in Godot 4 auf einem Hexfeld-Raster. Ziel: einen eingestellten Anteil der Karte erobern und halten.

## Starten

```bash
godot --path /home/daniel/HexConquer
```

Oder das Projekt im Godot-Editor öffnen und F5 drücken.

## Einzelspieler

Bis zu 6 Spieler, jeder mit eigener Farbe, Fraktion, Team und KI-Stärke (z. B. 3 gegen 3 oder eine schwere KI gegen zwei leichte).

- **Kartenform:** Rechteck (bis 4 Spieler) oder Sechseck (2 bis 6 Spieler, ab 5 immer). Auf dem Sechseck startet jeder in einer Ecke, und alle Ecken sind genau gleich aufgebaut. Bei 4 Spielern bleiben zwei gegenüberliegende Ecken leer, das ist für alle gleich. Bei 5 Spielern bleibt eine leer: Wer daneben startet, ist deutlich im Vorteil.
- **KI gegen KI:** zuschauen ohne Nebel. Tempo mit den Knöpfen rechts oben oder den Tasten 1, 2 und 4, Pause mit P. Ein Klick auf einen Namen springt zu dessen Basis, H zur Kartenmitte.

## Mehrspieler

Im Hauptmenü auf **Mehrspieler**.

- **LAN:** Einer klickt „LAN-Spiel eröffnen“, die anderen sehen das Spiel in der Liste und treten per Doppelklick bei. Mit aktiver Firewall (ufw) auf allen beteiligten Rechnern die UDP-Ports 7777–7789 fürs Heimnetz freigeben: `sudo ufw allow from 192.168.178.0/24 to any port 7777:7789 proto udp`. Spiele auf dem eigenen Rechner erscheinen auch ohne Freigabe.
- **Internet:** Auf dem VPS läuft ein eigener Spielserver (siehe unten). Alle tragen dessen Adresse ein (`server.example.de` oder `1.2.3.4:7777`) und klicken „Verbinden“. Niemand braucht eine Portweiterleitung.
- **Räume:** Nach dem Verbinden erscheint die Liste der Spiele auf dem Server. „Neues Spiel eröffnen“ (optional mit Passwort, 🔒 in der Liste) oder ein offenes per Doppelklick betreten. Bis zu 8 Räume spielen gleichzeitig und unabhängig; ein Raum verschwindet, sobald niemand mehr drin ist. Beim LAN-Spiel eröffnet der Gastgeber automatisch einen Raum.
- **Lobby (pro Raum):** bis zu 6 Plätze, Menschen oder KI. Jeder wählt Farbe, Fraktion und Team, der Spielleiter (★, wer zuerst da war) fügt KI hinzu, wählt Kartengröße, Kartenform (siehe oben) und Siegziel und startet, sobald alle „Bereit“ sind. Chat in der Lobby und im Spiel (Enter).
- **Teams:** gleiche Teamnummer = verbündet. Verbündete sehen gemeinsam, ihre Eroberungskraft auf einem Feld zählt zusammen (das Feld bekommt der Stärkste), man darf auf Feldern von Verbündeten bauen und der Kartenanteil des Teams zählt für den Sieg. „allein“ = jeder gegen jeden.
- **Verbindung weg:** Das Spiel läuft weiter, die Einheiten des Spielers bleiben stehen und wehren sich, seine Produktion ruht; alle sehen einen Countdown. Sein Spiel verbindet sich 60 s lang von selbst neu und er spielt weiter (auch nach einem Neustart des Spiels: einfach wieder mit dem Server verbinden). Kommt er nicht rechtzeitig zurück, scheidet er aus: Einheiten und Gebäude verschwinden, seine Felder zählen weiter für sein Team, bis Gegner sie erobern.
- **Spiel verlassen:** Wer freiwillig geht, scheidet sofort auf dieselbe Weise aus.
- **Spielende:** Statistik pro Spieler (Felder erobert/verloren, Einheiten gebaut/verloren, Abschüsse, Gebäude, Einnahmen) und ein Diagramm des Kartenanteils über die Zeit – auch im Einzelspiel.
- Der Server rechnet das Spiel, die Spieler schicken nur Befehle und bekommen 10× pro Sekunde den Stand, den ihr Team sieht (etwa 30–40 KB/s pro Spieler). Pause gibt es nur im Einzelspiel.

### Spielserver auf dem VPS (Docker)

Projektordner auf den VPS kopieren (`project.godot`, `scenes/`, `scripts/`, `Dockerfile`, `docker-compose.yml` genügen), dann:

```bash
docker compose up -d --build
```

Name und Port stehen in `docker-compose.yml` (`HEX_NAME`, `HEX_PORT`). In der Firewall des VPS UDP-Port 7777 freigeben. Logs: `docker compose logs -f`. Server und Spieler müssen denselben Stand haben; neue Versionen deshalb immer mit `tools/release.sh` veröffentlichen (siehe unten).

Ohne Docker, z. B. zum Testen auf dem eigenen Rechner:

```bash
godot --headless --path /home/daniel/HexConquer -- --server --port=7777 --name="Mein Server"
```

## Spiel an Freunde weitergeben (Windows / macOS / Linux)

Neue Version veröffentlichen (alles committet, `gh` angemeldet):

```bash
tools/release.sh
```

Das Skript schreibt die Versionskennung (`v<Datum>-<Commit>`) nach `build.txt`, exportiert Windows, macOS und Linux nach `build/`, lädt die drei Zips als [GitHub-Release](https://github.com/dasistdaniel/HexCommand/releases/latest) hoch und baut den Server auf mediaqualle neu. `NO_RELEASE=1` bzw. `NO_DEPLOY=1` lassen Upload bzw. Server-Update weg.

**C++-Teile:** Was bei vielen Einheiten am meisten rechnet, steckt als Godot-Erweiterung in `native/` (`sim_core.h`: Einheiten bewegen, Ziele suchen, schießen, Felder erobern, Suchen für die KI; `entity.h`: Daten einer Einheit oder eines Gebäudes; `net_snap.h`: Spielstände fürs Netz, nur Änderungen; `unit_renderer.h`: Zeichnen der Einheiten). Nach dem Klonen und nach Änderungen dort einmal bauen, sonst startet kein Spiel (braucht `scons` und einen C++-Compiler, lädt beim ersten Mal `godot-cpp`):

```bash
native/build.sh
```

Das baut nur für das eigene System nach `bin/`. Für Releases baut GitHub alle drei Systeme bei jedem Push, der `native/` ändert, und prüft sie in Godot (`.github/workflows/native.yml`); `tools/release.sh` holt das passende Paket ab. Test: `tools/native_test.gd`.

**Versionsprüfung:** Server und Spieler vergleichen die Kennung beim Beitreten. Bei einem anderen Stand weist der Server den Spieler ab und zeigt beide Versionen und einen anklickbaren Link auf das neueste Release. Ohne `build.txt` (Entwicklung) heißt die Version „dev“. Test: `tools/version_test.gd`.

Download für Freunde: https://github.com/dasistdaniel/HexCommand/releases/latest. Die Builds sind nicht signiert:

- **Windows:** Beim ersten Start warnt SmartScreen → „Weitere Informationen“ → „Trotzdem ausführen“. Beim LAN-Spiel fragt die Windows-Firewall nach, ob das Spiel ins Netz darf → erlauben.
- **macOS:** Zip entpacken, `HexCommand.app` in „Programme“ ziehen, dann **Rechtsklick → Öffnen** (zweimal bestätigen). Klappt das nicht: Terminal, `xattr -cr /Applications/HexCommand.app`.
- **Linux (x86_64):** Zip entpacken, `HexCommand.x86_64` starten. Fehlt das Ausführrecht: `chmod +x HexCommand.x86_64`.

## Regeln (Prototyp)

- **Eroberung:** Einheiten auf einem Feld nehmen es ein. Es zählt die Eroberungskraft (Kraft × verbleibende Lebenspunkte). Die stärkste Seite bewegt die Kontrolle, umso schneller, je größer ihr Vorsprung ist. Gegnerische Felder fallen zuerst auf neutral, dann gehören sie dir.
- **Platz:** 20 Punkte pro Feld. Infanterie belegt 1 Punkt, Buggy 4, Panzer, Artillerie und Baufahrzeug 5.
- **Luft:** Der Flugplatz (braucht die Waffenfabrik) baut Hubschrauber. Sie fliegen über Wasser, Berge und Wald, belegen keinen Platz auf den Feldern und erobern nichts. Treffen können sie nur Raketentrupp, Geschützturm, Flakpanzer und andere Hubschrauber; Schützen, Scharfschützen, Buggys, Panzer und Artillerie kommen nicht nach oben. Der Flakpanzer (Waffenfabrik) ist die günstige Antwort.
- **Besondere Einheiten:** Der Scharfschütze sieht 6 Felder weit und trifft Infanterie auf 3 Felder, ist gegen Fahrzeuge und Gebäude aber fast wirkungslos. Die Artillerie reicht 4 Felder (weiter als ein Geschützturm) und ist stark gegen Gebäude, kann aber Nachbarfelder nicht beschießen und trifft Einheiten nur, wenn jemand sie sieht.
- **Einkommen:** jedes eigene Feld 0,15 $/s, Rohstofffelder (Kristalle) 3 $/s.
- **Bauen:** nur auf eigenen, voll eroberten Feldern im Umkreis von 4 Feldern um einen Bauhof. Gebäude halten ihr Feld.
- **Gelände:** Wald verlangsamt, gibt Infanterie Deckung und verbirgt Einheiten (nur aus der Nähe sichtbar). Hügel: +1 Reichweite gegen tiefer stehende Ziele und mehr Sicht. Berge und Wasser sind nicht begehbar.
- **Auto-Erobern:** Eine markierte Gruppe teilt sich in Trupps (bis 5), die jeweils ein Feld gemeinsam einnehmen und dann weiterziehen; Rohstofffelder zuerst. Ein normaler Bewegungs- oder Stoppbefehl schaltet die Automatik ab. Farbpunkt über der Einheit zeigt die Stufe.
  - *Defensiv* (grün): nur freie neutrale Felder im Umkreis von 3 Feldern um den Befehlsort.
  - *Offensiv* (gelb): auch gegnerische Felder ohne gegnerische Einheiten, Umkreis 6 (wird erweitert, wenn nichts mehr da ist).
  - *Aggressiv* (rot): auch von Gegnern besetzte Felder, Umkreis 10, kämpft sich durch.
  - **Neue Einheiten** (Seitenleiste): frisch produzierte Einheiten starten im gewählten Modus (Standard: Offensiv), ab Sammelpunkt bzw. Fabrik.
- **Verbände:** bis zu 9, unten als Leiste mit Anzahl, Zusammensetzung, Lebenspunkten und Auto-Modus (Farbe). Mit „Verstärkung für Verband“ (Seitenleiste oder Rechtsklick auf den Verband) treten neue Einheiten dem Verband bei, laufen zu ihm und übernehmen seinen Auto-Modus.
- **Audio:** alle Töne und die Musik werden im Code erzeugt (`scripts/sfx_synth.gd`). Ansagen kommen aus `assets/voice/<key>.wav` (erzeugt mit `tools/make_voice.sh`: Piper mit der Stimme „Thorsten“ aus `~/.local/share/piper/`, falls vorhanden, sonst espeak-ng). Fehlt eine Datei, wird die Sprachausgabe des Systems genutzt, sonst ein Signalton.
- **Sieg:** Zielanteil der begehbaren Felder halten oder alle Gegner vernichten.

## Steuerung

| Eingabe | Aktion |
|---|---|
| Linksklick / Ziehen | Auswählen |
| Doppelklick | Alle sichtbaren Einheiten gleichen Typs |
| Rechtsklick | Bewegen bzw. Angreifen |
| Rechtsklick mit Kaserne/Fabrik | Sammelpunkt |
| G (oder Knöpfe in der Seitenleiste) | Auto-Erobern für die Auswahl: Aus → Defensiv → Offensiv → Aggressiv |
| F, dann Linksklick | Angriffsbewegung |
| X | Stopp |
| B | Baufahrzeug zum Bauhof aufbauen |
| Mittlere Maustaste ziehen, WASD / Pfeile / Bildschirmrand | Kamera schwenken |
| Q / E, Shift + mittlere Maustaste | Drehen / Neigen |
| Minikarte: Linksklick/Ziehen, Rechtsklick | Kamera dorthin / Auswahl dorthin schicken |
| Mausrad | Zoom |
| Strg+1–9 | Auswahl als Verband speichern (Einheiten verlassen ihren alten Verband) |
| Strg+Shift+1–9 | Auswahl zum Verband hinzufügen (Verbände zusammenlegen) |
| 1–9 (zweimal: hinspringen), Shift+1–9 | Verband wählen / zur Auswahl hinzufügen |
| Verbandsleiste unten: Klick / Doppelklick / Rechtsklick | wählen / hinspringen / Verstärkung hierhin (★) |
| M | Musik an/aus |
| H | Zur Basis |
| P | Pause |
| Leertaste | Zur letzten Warnung |
| Esc | Abbrechen, sonst Menü (Einstellungen, Steuerung, Neu starten, Verlassen) |

Die Tasten für Befehle, Kamera, Chat, Pause und Musik lassen sich unter **Einstellungen → Steuerung** ändern (im Hauptmenü und im Spiel über Esc). Dort stehen auch Grafik (Schatten, Kantenglättung, Bildraten-Grenze, Auflösung der 3D-Ansicht), Ton und Kamera-Optionen.

Baumenü: Linksklick = in Auftrag geben bzw. fertiges Gebäude platzieren, Rechtsklick = abbrechen (Geld zurück).

## Benchmark

Im Hauptmenü unter **Benchmark** (oder `godot --path /home/daniel/HexConquer -- --benchmark`): Sechs KIs kämpfen auf einer festen großen Sechseck-Karte, die Zahl der Einheiten steigt in Stufen. Das Ergebnis sind zwei Zahlen: Einheiten bei flüssigen 60 FPS und bei noch spielbaren 30 FPS, dazu ein Diagramm und was die langsamsten Bilder aufhält.

- Eine Stufe hält eine Bildrate, wenn höchstens ein Bild pro Sekunde länger braucht als erlaubt; der Durchschnitt allein würde kurze Hänger verstecken. Eine verfehlte Stufe wird einmal wiederholt.
- Gemessen wird mit den eigenen Grafikeinstellungen, VSync und Bildraten-Grenze sind währenddessen aus. Die Kamera ist so weit herausgezoomt wie im Spiel möglich.
- Nach der Messung läuft das Gefecht ohne weitere Verstärkung weiter; das Ergebnis lässt sich mit Esc aus- und wieder einblenden.
- Die Spiellogik rechnet in einem eigenen Thread. Kommt sie nicht mehr mit (unter 95 % Spieltempo, also Zeitlupe), gilt die Stufe auch bei guter Bildrate als nicht geschafft.
- Nicht enthalten: Sichtberechnung, Oberfläche und Ton eines menschlichen Spielers. Im echten Spiel liegt die Grenze deshalb etwas niedriger.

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

Nach Änderungen an `sim_runner.gd` oder wenn Anzeige oder Oberfläche neue Werte aus dem Spielstand brauchen: `tools/thread_test.gd` prüft, dass das Spiel mit und ohne Thread gleich verläuft.

KI-gegen-KI-Test:

```bash
godot --headless --path /home/daniel/HexConquer --script res://tools/sim_test.gd
```

Weitere Tests: `tools/map_test.gd` (Sechseck-Karten: gleiche Ecken, Wege), `tools/team_test.gd` (2 gegen 2), `tools/rejoin_test.gd` (Verbindungsabbruch, Rückkehr, Ausscheiden), `tools/snap_test.gd` (Spielstände fürs Netz: nur Änderungen, beschädigte Daten), `tools/net_test.gd` (Server, Räume mit Passwort und drei Clients in einem Prozess). Zum Ausprobieren mit Grafik: `godot --path /home/daniel/HexConquer -- --mp-autostart` eröffnet ein LAN-Spiel gegen die KI und startet es sofort.
