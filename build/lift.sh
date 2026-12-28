#!/usr/bin/env bash
# Translate the owner's default.xbe ($2) to C in the source folder $1. The result is game code:
# it stays on the machine that builds the app.
set -euo pipefail
src=$(cd "$1" && pwd); xbe=$2
want=31cc0d11f7c656b1a6f337fdf7d9bbaac9df11c324a2fb881f7eb639d4be00c2
got=$(shasum -a 256 "$xbe" | cut -d' ' -f1)
[ "$got" = "$want" ] || { echo "default.xbe is not the USA version this project translates (sha256 $got)" >&2; exit 1; }
tk=$src/tools/xboxrecomp
mkdir -p "$tk/game_files"
cp "$xbe" "$tk/game_files/default.xbe"
# pipeline.py analyze first checks the whole disc; the translation reads only this file.
python3 "$src/scripts/pipeline-state.py" analyze --toolkit "$tk"
python3 "$src/scripts/pipeline.py" --toolkit "$tk" recomp
