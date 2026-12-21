# HexCommand – Spielanleitung

[← zurück zur Übersicht](../README.md)

## Einzelspieler

Bis zu 6 Spieler, jeder mit eigener Farbe, Fraktion, Team und KI-Stärke (z. B. 3 gegen 3 oder eine schwere KI gegen zwei leichte).

- **Kartenform:** Rechteck (bis 4 Spieler) oder Sechseck (2 bis 6 Spieler, ab 5 immer). Auf dem Sechseck startet jeder in einer Ecke, und alle Ecken sind genau gleich aufgebaut. Bei 4 Spielern bleiben zwei gegenüberliegende Ecken leer, das ist für alle gleich. Bei 5 Spielern bleibt eine leer: Wer daneben startet, ist deutlich im Vorteil.
- **KI gegen KI:** zuschauen ohne Nebel. Tempo mit den Knöpfen rechts oben oder den Tasten 1, 2 und 4, Pause mit P. Ein Klick auf einen Namen springt zu dessen Basis, H zur Kartenmitte.

## Mehrspieler

Im Hauptmenü auf **Mehrspieler**.

- **LAN:** Einer klickt „LAN-Spiel eröffnen“, die anderen sehen das Spiel in der Liste und treten per Doppelklick bei. Mit aktiver Firewall (ufw) auf allen beteiligten Rechnern die UDP-Ports 7777–7789 fürs Heimnetz freigeben, z. B. `sudo ufw allow from 192.168.0.0/16 to any port 7777:7789 proto udp`. Unter Windows fragt die Firewall beim ersten LAN-Spiel nach → erlauben. Spiele auf dem eigenen Rechner erscheinen auch ohne Freigabe.
- **Internet:** Alle tragen die Adresse eines Spielservers ein (`server.example.de` oder `1.2.3.4:7777`) und klicken „Verbinden“. Niemand braucht eine Portweiterleitung. Wie man einen Server aufsetzt, steht in der [Entwickler-Doku](ENTWICKLUNG.md#spielserver-docker).
- **Räume:** Nach dem Verbinden erscheint die Liste der Spiele auf dem Server. „Neues Spiel eröffnen“ (optional mit Passwort, 🔒 in der Liste) oder ein offenes per Doppelklick betreten. Bis zu 8 Räume spielen gleichzeitig und unabhängig; ein Raum verschwindet, sobald niemand mehr drin ist. Beim LAN-Spiel eröffnet der Gastgeber automatisch einen Raum.
- **Lobby (pro Raum):** bis zu 6 Plätze, Menschen oder KI. Jeder wählt Farbe, Fraktion und Team, der Spielleiter (★, wer zuerst da war) fügt KI hinzu, wählt Kartengröße, Kartenform (siehe oben) und Siegziel und startet, sobald alle „Bereit“ sind. Chat in der Lobby und im Spiel (Enter).
- **Teams:** gleiche Teamnummer = verbündet. Verbündete sehen gemeinsam, ihre Eroberungskraft auf einem Feld zählt zusammen (das Feld bekommt der Stärkste), man darf auf Feldern von Verbündeten bauen und der Kartenanteil des Teams zählt für den Sieg. „allein“ = jeder gegen jeden.
- **Verbindung weg:** Das Spiel läuft weiter, die Einheiten des Spielers bleiben stehen und wehren sich, seine Produktion ruht; alle sehen einen Countdown. Sein Spiel verbindet sich 60 s lang von selbst neu und er spielt weiter (auch nach einem Neustart des Spiels: einfach wieder mit dem Server verbinden). Kommt er nicht rechtzeitig zurück, scheidet er aus: Einheiten und Gebäude verschwinden, seine Felder zählen weiter für sein Team, bis Gegner sie erobern.
- **Spiel verlassen:** Wer freiwillig geht, scheidet sofort auf dieselbe Weise aus.
- **Andere Version:** Haben Server und Spieler nicht denselben Stand, weist der Server den Spieler ab und zeigt einen Link auf das neueste Release.
- **Spielende:** Statistik pro Spieler (Felder erobert/verloren, Einheiten gebaut/verloren, Abschüsse, Gebäude, Einnahmen) und ein Diagramm des Kartenanteils über die Zeit – auch im Einzelspiel.
- Der Server rechnet das Spiel, die Spieler schicken nur Befehle und bekommen 10× pro Sekunde den Stand, den ihr Team sieht (etwa 30–40 KB/s pro Spieler). Pause gibt es nur im Einzelspiel.

## Regeln

- **Eroberung:** Einheiten auf einem Feld nehmen es ein. Es zählt die Eroberungskraft (Kraft × verbleibende Lebenspunkte). Die stärkste Seite bewegt die Kontrolle, umso schneller, je größer ihr Vorsprung ist. Gegnerische Felder fallen zuerst auf neutral, dann gehören sie dir.
- **Platz:** 20 Punkte pro Feld. Infanterie belegt 1 Punkt, Buggy 4, Panzer, Artillerie und Baufahrzeug 5.
- **Luft:** Der Flugplatz (braucht die Waffenfabrik) baut Hubschrauber. Sie fliegen über Wasser, Berge und Wald, belegen keinen Platz auf den Feldern und erobern nichts. Treffen können sie nur Raketentrupp, Geschützturm, Flakpanzer und andere Hubschrauber; Schützen, Scharfschützen, Buggys, Panzer und Artillerie kommen nicht nach oben. Der Flakpanzer (Waffenfabrik) ist die günstige Antwort.
- **Besondere Einheiten:** Der Scharfschütze sieht 6 Felder weit und trifft Infanterie auf 3 Felder, ist gegen Fahrzeuge und Gebäude aber fast wirkungslos. Die Artillerie reicht 4 Felder (weiter als ein Geschützturm) und ist stark gegen Gebäude, kann aber Nachbarfelder nicht beschießen und trifft Einheiten nur, wenn jemand sie sieht.
- **Einkommen:** jedes eigene Feld 0,15 $/s, Rohstofffelder (Kristalle) 3 $/s.
- **Förderturm:** schützt ein Rohstofffeld. Gegner müssen ihn erst zerstören, bevor sie das Feld einnehmen können. Er bringt 2 $/s zusätzlich (zusammen 5 $/s) und schießt schwach auf Gegner bis 2 Felder Entfernung, nicht auf Hubschrauber.
- **Pionier** (Kaserne, 400 $): unbewaffnet, baut den Förderturm und wird dabei verbraucht. Das Rohstofffeld muss dir gehören und ringsum von eigenen oder verbündeten Feldern umgeben sein. Von Hand: auf das Feld schicken, dann B. Mit einer beliebigen Automatik sucht er sich selbst Rohstofffelder, nimmt sie ein, kreist sie ein und baut; Gegnern weicht er dabei aus.
- **Bauen:** nur auf eigenen, voll eroberten Feldern im Umkreis von 4 Feldern um einen Bauhof. Gebäude halten ihr Feld.
- **Gelände:** Wald verlangsamt, gibt Infanterie Deckung und verbirgt Einheiten (nur aus der Nähe sichtbar). Hügel: +1 Reichweite gegen tiefer stehende Ziele und mehr Sicht. Berge und Wasser sind nicht begehbar.
- **Auto-Erobern:** Eine markierte Gruppe teilt sich in Trupps (bis 5), die jeweils ein Feld gemeinsam einnehmen und dann weiterziehen; Rohstofffelder zuerst. Ein normaler Bewegungs- oder Stoppbefehl schaltet die Automatik ab. Farbpunkt über der Einheit zeigt die Stufe.
  - *Defensiv* (grün): nur freie neutrale Felder im Umkreis von 3 Feldern um den Befehlsort.
  - *Offensiv* (gelb): auch gegnerische Felder ohne gegnerische Einheiten, Umkreis 6 (wird erweitert, wenn nichts mehr da ist).
  - *Aggressiv* (rot): auch von Gegnern besetzte Felder, Umkreis 10, kämpft sich durch.
- **Front, Basis, Rohstoffe:** vier weitere Automatik-Befehle ohne festes Einsatzgebiet. Bewegungs- oder Stoppbefehl schaltet auch sie ab.
  - *Front-Offensive* (orange, R): geht zur nächsten Grenze und schiebt sie Feld für Feld vor, auch gegen Gegner. Erobert werden nur Felder, die an mindestens zwei eigene grenzen (in Engpässen reicht eins), Lücken zuerst: so rückt die Front in der Breite vor.
  - *Front halten* (hellblau, T): verteilt sich entlang der Grenze, zuerst dort, wo gegnerisches Gebiet anschließt. Dringt in der Nähe ein Gegner ein, rücken die Trupps an und kehren danach zurück. Erobert nichts.
  - *Basis schützen* (violett, V): sammelt sich in einem Ring um den nächsten Bauhof, knapp außerhalb des Bauradius, und greift Gegner an, die der Basis nahe kommen.
  - *Ressourcenjäger* (türkis, C): nimmt Rohstofffelder ein, dann die Felder ringsum, und zerstört gegnerische Fördertürme.
- **Neue Einheiten** (Seitenleiste): frisch produzierte Einheiten starten im gewählten Modus (Standard: Offensiv), ab Sammelpunkt bzw. Fabrik.
- **Verbände:** bis zu 9, unten als Leiste mit Anzahl, Zusammensetzung, Lebenspunkten und Auto-Modus (Farbe). Mit „Verstärkung für Verband“ (Seitenleiste oder Rechtsklick auf den Verband) treten neue Einheiten dem Verband bei, laufen zu ihm und übernehmen seinen Auto-Modus.
- **Sieg:** Vor dem Spiel wählbar:
  - *Kartenanteil* (40 bis 80 %): den Anteil der begehbaren Felder halten oder alle Gegner vernichten.
  - *Basis zerstören:* Wer seinen letzten Bauhof verliert, scheidet sofort mit allen Einheiten und Gebäuden aus. Der Kartenanteil zählt nicht. Ein Baufahrzeug allein rettet nicht, ein zweiter Bauhof schon. Im Team gewinnt, wer als letztes noch einen Bauhof hat.

## Steuerung

| Eingabe | Aktion |
|---|---|
| Linksklick / Ziehen | Auswählen |
| Doppelklick | Alle sichtbaren Einheiten gleichen Typs |
| Rechtsklick | Bewegen bzw. Angreifen |
| Rechtsklick mit Kaserne/Fabrik | Sammelpunkt |
| G (oder Knöpfe in der Seitenleiste) | Auto-Erobern für die Auswahl: Aus → Defensiv → Offensiv → Aggressiv |
| R / T / V / C | Front-Offensive / Front halten / Basis schützen / Ressourcenjäger |
| F, dann Linksklick | Angriffsbewegung |
| X | Stopp |
| B | Baufahrzeug zum Bauhof aufbauen, Pionier zum Förderturm |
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

Im Hauptmenü unter **Benchmark**: KIs kämpfen auf einer festen Karte gegeneinander, die Zahl der Einheiten steigt in Stufen. Wählbar sind Kartengröße, Kartenform, Zahl der KIs und Kamera (normal oder ganze Karte im Bild); jede Auswahl merkt sich ihr letztes Ergebnis. Standard ist die große Sechseck-Karte mit sechs KIs. Das Ergebnis sind zwei Zahlen: Einheiten bei flüssigen 60 FPS und bei noch spielbaren 30 FPS, dazu ein Diagramm und was die langsamsten Bilder aufhält.

- Eine Stufe hält eine Bildrate, wenn höchstens ein Bild pro Sekunde länger braucht als erlaubt; der Durchschnitt allein würde kurze Hänger verstecken. Eine verfehlte Stufe wird einmal wiederholt.
- Gemessen wird mit den eigenen Grafikeinstellungen, VSync und Bildraten-Grenze sind währenddessen aus. Die Kamera ist so weit herausgezoomt wie im Spiel möglich.
- Während der Messung zeigt ein Diagramm oben links laufend Bildrate und Einheitenzahl; gestrichelt sind 60 und 30 FPS.
- Nach der Messung läuft das Gefecht ohne weitere Verstärkung weiter; das Ergebnis lässt sich mit Esc aus- und wieder einblenden.
- Die Spiellogik rechnet in einem eigenen Thread. Kommt sie nicht mehr mit (unter 95 % Spieltempo, also Zeitlupe), gilt die Stufe auch bei guter Bildrate als nicht geschafft.
- Nicht enthalten: Sichtberechnung, Oberfläche und Ton eines menschlichen Spielers. Im echten Spiel liegt die Grenze deshalb etwas niedriger.
