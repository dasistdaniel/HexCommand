#!/usr/bin/env bash
# Baut die C++-Bibliothek für dieses System nach bin/ (braucht scons und einen C++-Compiler).
# Zusätzliche Angaben gehen an scons, z. B.: native/build.sh platform=macos arch=universal
set -euo pipefail
cd "$(dirname "$0")"
GODOT_CPP=10.0.1-stable
if [ ! -f godot-cpp/SConstruct ]; then
	git clone --depth 1 -b "$GODOT_CPP" https://github.com/godotengine/godot-cpp.git godot-cpp
fi
scons -j"$(getconf _NPROCESSORS_ONLN)" "$@"
