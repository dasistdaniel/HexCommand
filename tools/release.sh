#!/usr/bin/env bash
# Neue Version veröffentlichen: Build-Kennung schreiben, Windows/macOS/Linux exportieren,
# Zips als GitHub-Release hochladen, Spielserver auf mediaqualle neu bauen.
#
#   tools/release.sh              alles
#   NO_RELEASE=1 tools/release.sh ohne GitHub-Upload
#   NO_DEPLOY=1  tools/release.sh ohne Server-Update
#
# Voraussetzungen: alles committet, godot im PATH, gh (github-cli) angemeldet,
# ssh-Zugang zum Server (HEX_HOST).
set -euo pipefail
cd "$(dirname "$0")/.."

HEX_HOST="${HEX_HOST:-daniel@192.168.178.20}"
HEX_DIR="${HEX_DIR:-hexcommand}"

if [ -n "$(git status --porcelain)" ]; then
	echo "Es gibt nicht committete Änderungen – bitte erst committen:" >&2
	git status --short >&2
	exit 1
fi

TAG="v$(date +%Y.%m.%d)-$(git rev-parse --short HEAD)"
echo "$TAG" > build.txt
echo "== Version $TAG"

# C++-Teile aller Systeme: baut GitHub (.github/workflows/native.yml) passend zum Stand von native/
echo "== C++-Teile"
NATIVE="hexcore-$(git rev-parse HEAD:native)"
native_run() {
	gh api "repos/{owner}/{repo}/actions/artifacts?name=$NATIVE" \
		--jq '[.artifacts[] | select(.expired | not)][0].workflow_run.id // empty'
}
RUN="$(native_run)"
if [ -z "$RUN" ]; then
	echo "Paket $NATIVE gibt es auf GitHub noch nicht (oder nicht mehr)." >&2
	echo "Erst pushen und den Lauf abwarten, oder ihn neu starten: gh workflow run native.yml --ref $(git branch --show-current)" >&2
	exit 1
fi
rm -rf build/native
gh run download "$RUN" -n "$NATIVE" -D build/native
cp build/native/libhexcore.* bin/

echo "== Export"
rm -rf build/windows build/macos build/linux build/HexCommand-*.zip
mkdir -p build/windows build/macos build/linux
godot --headless --path . --export-release "Windows" build/windows/HexCommand.exe >build/export.log 2>&1
godot --headless --path . --export-release "macOS" build/macos/HexCommand-macOS.zip >>build/export.log 2>&1
godot --headless --path . --export-release "Linux" build/linux/HexCommand.x86_64 >>build/export.log 2>&1
[ -f build/windows/HexCommand.exe ] && [ -f build/macos/HexCommand-macOS.zip ] && [ -f build/linux/HexCommand.x86_64 ] \
	|| { echo "Export fehlgeschlagen, siehe build/export.log" >&2; exit 1; }
[ -f build/windows/libhexcore.windows.x86_64.dll ] && [ -f build/linux/libhexcore.linux.x86_64.so ] \
	&& unzip -l build/macos/HexCommand-macOS.zip | grep -q libhexcore.macos \
	|| { echo "C++-Teile fehlen im Export, siehe build/export.log" >&2; exit 1; }
python3 -c "import shutil; shutil.make_archive('build/HexCommand-Windows', 'zip', 'build/windows')"
python3 -c "import shutil; shutil.make_archive('build/HexCommand-Linux', 'zip', 'build/linux')"   # behält das Ausführrecht
cp build/macos/HexCommand-macOS.zip build/
ls -lh build/HexCommand-*.zip

# Erst hochladen, dann den Server tauschen: der Link in der Fehlermeldung zeigt dann schon auf die neue Version
if [ -z "${NO_RELEASE:-}" ]; then
	echo "== GitHub-Release"
	git push -q origin HEAD
	gh release create "$TAG" build/HexCommand-Windows.zip build/HexCommand-macOS.zip build/HexCommand-Linux.zip \
		--title "HexCommand $TAG" --target "$(git rev-parse HEAD)" --latest \
		--notes "Windows: HexCommand-Windows.zip entpacken, HexCommand.exe starten. macOS: HexCommand-macOS.zip entpacken, App mit Rechtsklick → Öffnen starten. Linux (x86_64): HexCommand-Linux.zip entpacken, HexCommand.x86_64 starten."
fi

if [ -z "${NO_DEPLOY:-}" ]; then
	echo "== Server $HEX_HOST:$HEX_DIR"
	rsync -a --delete --exclude .godot Dockerfile docker-compose.yml .dockerignore project.godot build.txt bin scenes scripts "$HEX_HOST:$HEX_DIR/"
	ssh "$HEX_HOST" "cd $HEX_DIR && docker compose up -d --build 2>&1 | tail -1 && sleep 6 && docker compose logs --tail 2"
fi
echo "== Fertig: $TAG"
