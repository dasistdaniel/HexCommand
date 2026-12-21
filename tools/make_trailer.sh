#!/bin/sh
# Nimmt den Trailer auf und wandelt ihn in MP4 um: build/HexCommand-Trailer.mp4
# Braucht Godot mit Grafik (ein Fenster geht auf, bitte nicht hineinklicken) und ffmpeg.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
RAW=build/trailer-roh.avi
OUT=build/HexCommand-Trailer.mp4
LOG=build/trailer.log

# eigener Ordner für Einstellungen: volle Qualität im Fenster, die eigenen Einstellungen bleiben unberührt
DATA=$(mktemp -d)
trap 'rm -rf "$DATA"' EXIT
echo "== Aufnahme (dauert einige Minuten)"
XDG_DATA_HOME="$DATA" godot --path . --write-movie "$RAW" --fixed-fps 30 --script res://tools/trailer.gd > "$LOG" 2>&1 || true
START=$(grep -m1 '^START_FRAME' "$LOG" | cut -d' ' -f2)
END=$(grep -m1 '^END_FRAME' "$LOG" | cut -d' ' -f2)
if [ -z "$START" ] || [ -z "$END" ]; then
	echo "Aufnahme fehlgeschlagen, siehe $LOG"
	exit 1
fi

echo "== Umwandeln (Bilder $START bis $END)"
SS=$(awk "BEGIN { printf \"%.3f\", $START / 30 }")
ffmpeg -v error -y -ss "$SS" -i "$RAW" -c:v libx264 -preset slow -crf 25 -pix_fmt yuv420p \
	-af loudnorm=I=-16:TP=-1.5:LRA=11 -c:a aac -b:a 160k -movflags +faststart "$OUT"
# kleine Fassung zum Verschicken, unter 10 MB (Grenze bei Discord)
SMALL=build/HexCommand-Trailer-klein.mp4
for PASS in 1 2; do
	if [ $PASS = 1 ]; then TO="-an -f null /dev/null"; else TO="-af loudnorm=I=-16:TP=-1.5:LRA=11 -c:a aac -b:a 96k -movflags +faststart $SMALL"; fi
	ffmpeg -v error -y -ss "$SS" -i "$RAW" -vf scale=1280:-2 -c:v libx264 -preset slow -b:v 1100k -pix_fmt yuv420p \
		-pass $PASS -passlogfile "$DATA/pass" $TO
done
rm -f "$RAW"
ls -lh "$OUT" "$SMALL"
