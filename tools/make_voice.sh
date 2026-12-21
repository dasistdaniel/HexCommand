#!/usr/bin/env bash
# Erzeugt die Ansagen als WAV-Dateien in assets/voice/<key>.wav.
# Mit Piper (natürliche Stimme), falls vorhanden, sonst mit espeak-ng (deutsch, robotisch).
#   tools/make_voice.sh                      # espeak-ng
#   PIPER_MODEL=pfad/de_DE-thorsten-high.onnx tools/make_voice.sh
# Die Texte müssen zu ANNOUNCE in scripts/audio_manager.gd passen.
set -euo pipefail
cd "$(dirname "$0")/.."
out=assets/voice
mkdir -p "$out"

declare -A T=(
  [building_ready]="Bau abgeschlossen."
  [unit_ready]="Einheit bereit."
  [base_attack]="Unsere Basis wird angegriffen!"
  [tile_lost]="Feld verloren."
  [resource_lost]="Rohstofffeld verloren."
  [resource_captured]="Rohstofffeld erobert."
  [mcv_deployed]="Bauhof aufgebaut."
  [derrick_built]="Förderturm errichtet."
  [derrick_attack]="Förderturm wird angegriffen!"
  [low_funds]="Unzureichende Geldmittel."
  [player_defeated]="Spieler vernichtet."
  [victory]="Mission erfüllt."
  [defeat]="Mission gescheitert."
)

# Funk-Effekt (RADIO=0 schaltet ihn ab): Bandpass wie ein Funkgerät, leicht übersteuert,
# kurzes Rauschen beim Drücken und Loslassen der Sprechtaste.
radio() {
  local f=$1 tmp
  tmp=$(mktemp --suffix=.wav)
  ffmpeg -loglevel error -y -i "$f" \
    -f lavfi -t 0.07 -i "anoisesrc=r=22050:a=0.25:c=white" \
    -f lavfi -t 0.14 -i "anoisesrc=r=22050:a=0.18:c=white" \
    -filter_complex "[0:a]aresample=22050,highpass=f=400,highpass=f=400,lowpass=f=3000,lowpass=f=3000,volume=4,alimiter=limit=0.5:attack=1:release=20,volume=1.6[v];\
[1:a]highpass=f=800,lowpass=f=4000[n1];[2:a]highpass=f=800,lowpass=f=4000,afade=t=out:st=0.04:d=0.1[n2];\
[n1][v][n2]concat=n=3:v=0:a=1,aformat=sample_fmts=s16:channel_layouts=mono" \
    "$tmp"
  mv "$tmp" "$f"
}

pd="$HOME/.local/share/piper"
piper_bin=$(command -v piper-tts || true)
[[ -z "$piper_bin" && -x "$pd/venv/bin/piper" ]] && piper_bin="$pd/venv/bin/piper"
[[ -z "${PIPER_MODEL:-}" && -f "$pd/de_DE-thorsten-high.onnx" ]] && PIPER_MODEL="$pd/de_DE-thorsten-high.onnx"
# Ohne Angabe alle, sonst nur die genannten: tools/make_voice.sh derrick_built
keys=("$@")
[[ $# -eq 0 ]] && keys=("${!T[@]}")
for key in "${keys[@]}"; do
  if [[ -n "${PIPER_MODEL:-}" && -n "$piper_bin" ]]; then
    echo "${T[$key]}" | "$piper_bin" -m "$PIPER_MODEL" -f "$out/$key.wav" >/dev/null
  else
    espeak-ng -v de+m3 -s 150 -p 35 -w "$out/$key.wav" "${T[$key]}"
  fi
  if [[ "${RADIO:-1}" == 1 ]] && command -v ffmpeg >/dev/null; then
    radio "$out/$key.wav"
  fi
  echo "$out/$key.wav"
done
