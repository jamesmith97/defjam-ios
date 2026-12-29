#!/usr/bin/env bash
# Lay out the Python that the game's mod helper runs on. $1: the patched source, $2: a new folder, $3: iphoneos or iphonesimulator.
#   $2/Python.framework   to link with
#   $2/app                to copy into the app: Frameworks/, python/ (standard library, Pillow) and helper/ (setup/ and config/)
# iOS loads code only from Frameworks, so each compiled module becomes a framework there and leaves a .fwork file with its place.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); src=$(cd "$1" && pwd); mkdir -p "$2"; out=$(cd "$2" && pwd); platform=$3
. "$here/build/pins.sh"
case $platform in
  iphoneos) slice=ios-arm64; pillow=$PILLOW_IPHONEOS_URL; pillow_sha=$PILLOW_IPHONEOS_SHA256 ;;
  iphonesimulator) slice=ios-arm64_x86_64-simulator; pillow=$PILLOW_IPHONESIMULATOR_URL; pillow_sha=$PILLOW_IPHONESIMULATOR_SHA256 ;;
  *) echo "which platform?" >&2; exit 1 ;;
esac
work=$(mktemp -d)
sha() { if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
get() { curl -fsSL --retry 3 -o "$3" "$1"; [ "$(sha "$3")" = "$2" ] || { echo "$1 is not the pinned file" >&2; exit 1; }; }
get "$PYTHON_URL" "$PYTHON_SHA256" "$work/python.tgz"
get "$pillow" "$pillow_sha" "$work/pillow.whl"
tar xzf "$work/python.tgz" -C "$work"
fw=$work/Python.xcframework; lib=$out/app/python/lib/python3.13
mkdir -p "$out/app/python/lib" "$out/app/Frameworks" "$out/app/helper/config"
cp -R "$fw/$slice/Python.framework" "$out/"
cp -R "$out/Python.framework" "$out/app/Frameworks/"
rm -rf "$out/app/Frameworks/Python.framework/Headers"
cp -R "$fw/lib/python3.13" "$out/app/python/lib/"
cp "$fw/$slice/lib-arm64/python3.13"/_sysconfigdata*.py "$lib/"
(cd "$lib" && rm -rf test idlelib tkinter turtledemo turtle.py ensurepip lib2to3 pydoc_data venv __phello__ unittest site-packages)
find "$lib" -name __pycache__ -type d -prune -exec rm -rf {} +
mkdir -p "$lib/lib-dynload" "$lib/site-packages"
unzip -q "$work/pillow.whl" -d "$lib/site-packages"

framework() {  # a compiled module, its dotted name, and where Python looks for it below the app
  local dir=$out/app/Frameworks/$2.framework
  mkdir -p "$dir"
  cp "$1" "$dir/$2"
  sed -e "s|<string></string>|<string>$2</string>|" "$fw/build/iOS-dylib-Info-template.plist" > "$dir/Info.plist"
  # The template's two empty values are the program's name and the identifier, which has no "_" and may not be the app's.
  python3 - "$dir/Info.plist" "io.github.defjamffny.py.$(echo "$2" | tr -d _)" "$platform" <<'PY'
import plistlib, sys
path, name, platform = sys.argv[1:]
with open(path, 'rb') as f:
    p = plistlib.load(f)
p.update(CFBundleIdentifier=name, CFBundlePackageType='FMWK',
         CFBundleSupportedPlatforms=['iPhoneOS' if platform == 'iphoneos' else 'iPhoneSimulator'])
with open(path, 'wb') as f:
    plistlib.dump(p, f)
PY
  echo "Frameworks/$2.framework/$2" > "$out/app/$3.fwork"
  echo "$3.fwork" > "$dir/$2.origin"
}
# What setup/*.py and Pillow import; no network, OpenSSL or ctypes.
for m in _bisect _blake2 _contextvars _csv _datetime _decimal _elementtree _heapq _json _md5 _opcode _pickle _queue _random _sha1 _sha2 _sha3 \
         _socket _statistics _struct _uuid array binascii cmath fcntl math mmap pyexpat select unicodedata zlib; do
  so=$(cd "$fw/$slice/lib-arm64/python3.13/lib-dynload" && ls "$m".*.so)
  framework "$fw/$slice/lib-arm64/python3.13/lib-dynload/$so" "$m" "python/lib/python3.13/lib-dynload/${so%.so}"
done
for so in "$lib"/site-packages/PIL/*.so; do
  n=$(basename "$so" .so)
  case $n in _imaging.*|_imagingft.*) framework "$so" "PIL.${n%%.*}" "python/lib/python3.13/site-packages/PIL/$n" ;; esac
  rm "$so"
done
cp -R "$src/setup" "$out/app/helper/"
rm -rf "$out/app/helper/setup/__pycache__"
cp -R "$src/config/mods" "$src"/config/fighter-*.json "$out/app/helper/config/"
# The fighter helper marks what it makes with a hash of these sources, and stops when one is missing. A name
# that starts with a dot could get lost when the app is signed again, so .gitmodules goes in without it.
mkdir -p "$out/app/helper/src/hooks" "$out/app/helper/src/patches"
cp "$src/src/recomp_manual.c" "$out/app/helper/src/"
cp "$src"/src/hooks/fighter_*.[ch] "$out/app/helper/src/hooks/"
cp "$src"/src/patches/fighter_*.[ch] "$out/app/helper/src/patches/"
cp "$src/CMakeLists.txt" "$out/app/helper/"
cp "$src/.gitmodules" "$out/app/helper/gitmodules"
python3 - "$out/app/helper/setup/fighter_cache.py" <<'PY'
import sys
with open(sys.argv[1], encoding='utf-8') as f:
    text = f.read()
assert text.count("'.gitmodules'") == 1
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    f.write(text.replace("'.gitmodules'", "'gitmodules'"))
PY
for py in python3.13 python3; do
  "$py" -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2> /dev/null || continue
  "$py" -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import fighter_cache; fighter_cache.compiler_identity()' "$out/app/helper/setup"
  break
done
# Compiled ahead, since the app's folder is read-only: only the same Python can do it.
if command -v python3.13 > /dev/null; then
  python3.13 -m compileall -q --invalidation-mode unchecked-hash -s "$out/app" "$lib" "$out/app/helper/setup" || true
fi
rm -rf "$work"
