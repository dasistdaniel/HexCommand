# HexCommand

Echtzeit-Strategie auf einem Hexfeld-Raster: Einheiten bauen, Felder erobern, einen eingestellten Anteil der Karte halten. Gegen die KI, im LAN oder übers Internet, mit bis zu 6 Spielern und tausenden Einheiten.

[![Trailer ansehen](docs/media/trailer.jpg)](https://github.com/user-attachments/assets/9dec133f-9d44-4592-8e90-35407f9fbdec)

<table>
<tr>
<td><img src="docs/media/basis.jpg" alt="Basisbau"></td>
<td><img src="docs/media/gefecht.jpg" alt="Gefecht"></td>
<td><img src="docs/media/luft.jpg" alt="Hubschrauber und Luftabwehr"></td>
</tr>
<tr>
<td><img src="docs/media/zuschauen.jpg" alt="KI gegen KI zuschauen"></td>
<td><img src="docs/media/masse.jpg" alt="Massenschlacht"></td>
<td><img src="docs/media/karte.jpg" alt="Ganze Karte mit über 7000 Einheiten"></td>
</tr>
</table>

## Herunterladen

Das neueste Release gibt es hier: **https://github.com/dasistdaniel/HexCommand/releases/latest**

Dort das Zip für das eigene System laden (`HexCommand-Windows.zip`, `HexCommand-macOS.zip` oder `HexCommand-Linux.zip`) und entpacken. Eine Installation ist nicht nötig. Die Builds sind nicht signiert, deshalb warnt das System beim ersten Start:

- **Windows:** `HexCommand.exe` starten. SmartScreen warnt → „Weitere Informationen“ → „Trotzdem ausführen“. Beim ersten LAN-Spiel fragt die Windows-Firewall nach, ob das Spiel ins Netz darf → erlauben.
- **macOS:** `HexCommand.app` in „Programme“ ziehen, dann **Rechtsklick → Öffnen** (zweimal bestätigen). Klappt das nicht, im Terminal: `xattr -cr /Applications/HexCommand.app`
- **Linux (x86_64):** `HexCommand.x86_64` starten. Fehlt das Ausführrecht: `chmod +x HexCommand.x86_64`

## Aktualisieren

Neues Zip laden und das alte Spiel ersetzen; Einstellungen bleiben erhalten. Für Mehrspieler müssen alle dieselbe Version haben. Ist ein Server neuer, zeigt das Spiel beim Verbinden einen Link aufs neueste Release.

## Weiter

- [Spielanleitung](docs/ANLEITUNG.md): Einzelspieler, Mehrspieler, Regeln, Steuerung, Benchmark
- [Entwicklung](docs/ENTWICKLUNG.md): aus dem Quellcode starten, eigenen Spielserver betreiben, Release bauen, Aufbau des Codes, Tests
