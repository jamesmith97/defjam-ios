#!/usr/bin/env bash
# Put the upstream game source, with this port applied, in the folder $1.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); src=$1
. "$here/build/pins.sh"

at() {  # folder url revision
  git init -q "$1"
  git -C "$1" fetch -q --depth 1 "$2" "$3"
  git -C "$1" -c advice.detachedHead=false checkout -q FETCH_HEAD
}
at "$src" "$GAME_URL" "$GAME_REV"
at "$src/tools/xboxrecomp" "$TOOLKIT_URL" "$TOOLKIT_REV"
git -C "$src" apply "$here/patches/game.patch"
git -C "$src/tools/xboxrecomp" apply "$here/patches/toolkit.patch"
cp -R "$here/overlay/." "$src/"
python3 "$here/build/art.py" "$src"
