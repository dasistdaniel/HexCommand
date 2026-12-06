#!/bin/sh
# Nimmt den Trailer auf und wandelt ihn in MP4 um: build/HexCommand-Trailer.mp4
# Braucht Godot mit Grafik (ein Fenster geht auf, bitte nicht hineinklicken) und ffmpeg.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
RAW=build/trailer-roh.avi
OUT=build/HexCommand-Trailer.mp4
LOG=build/trailer.log

echo "== Aufnahme (dauert zwei bis drei Minuten)"
godot --path . --write-movie "$RAW" --fixed-fps 30 --script res://tools/trailer.gd > "$LOG" 2>&1 || true
START=$(grep -m1 '^START_FRAME' "$LOG" | cut -d' ' -f2)
END=$(grep -m1 '^END_FRAME' "$LOG" | cut -d' ' -f2)
if [ -z "$START" ] || [ -z "$END" ]; then
	echo "Aufnahme fehlgeschlagen, siehe $LOG"
	exit 1
fi

echo "== Umwandeln (Bilder $START bis $END)"
SS=$(awk "BEGIN { printf \"%.3f\", $START / 30 }")
ffmpeg -v error -y -ss "$SS" -i "$RAW" -c:v libx264 -preset slow -crf 21 -pix_fmt yuv420p \
	-af loudnorm=I=-16:TP=-1.5:LRA=11 -c:a aac -b:a 160k -movflags +faststart "$OUT"
# kleine Fassung zum Verschicken (WhatsApp, Discord)
SMALL=build/HexCommand-Trailer-klein.mp4
ffmpeg -v error -y -ss "$SS" -i "$RAW" -vf scale=1280:-2 -c:v libx264 -preset slow -crf 27 -pix_fmt yuv420p \
	-af loudnorm=I=-16:TP=-1.5:LRA=11 -c:a aac -b:a 112k -movflags +faststart "$SMALL"
rm -f "$RAW"
ls -lh "$OUT" "$SMALL"
