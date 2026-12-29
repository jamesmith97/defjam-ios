#!/usr/bin/env bash
# Build the app from the source folder $1 with the libraries in $2, and pack it as $3 (an unsigned .ipa).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); src=$(cd "$1" && pwd); deps=$(cd "$2" && pwd); ipa=$3
. "$here/build/pins.sh"
b=$src/build/ios; py=$src/build/python
rm -rf "$py"; bash "$here/build/python.sh" "$src" "$py" iphoneos
cmake -S "$src" -B "$b" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" \
  -DSDL3_DIR="$deps/sdl/lib/cmake/SDL3" \
  -DVulkan_INCLUDE_DIR="$deps/mvk/include" -DVulkan_LIBRARY="$deps/mvk/libMoltenVK.a" \
  -DSHADERC_LIBRARY="$deps/shaderc/lib/libshaderc_combined.a" -DSHADERC_INCLUDE_DIR="$deps/shaderc/include" \
  -DDEFJAM_PYTHON="$py" -DPython3_EXECUTABLE="$(command -v python3)" -DDEFJAM_BUILD_APP=OFF
cmake --build "$b" --target defjam_recomp
app=$(find "$b" -maxdepth 2 -name DefJam.app | head -1)
[ -x "$app/DefJam" ] || { echo "no app was built" >&2; exit 1; }
nm -gU "$app/DefJam" | grep ' _vkGetInstanceProcAddr$' >/dev/null || { echo "MoltenVK is not visible to SDL in the app" >&2; exit 1; }
work=$(mktemp -d)
mkdir "$work/Payload"
cp -R "$app" "$work/Payload/"
cp -R "$py/app/." "$work/Payload/DefJam.app/"
cp -R "$here/langpack/pack" "$work/Payload/DefJam.app/thai-defjam"
strip -S -x "$work/Payload/DefJam.app/DefJam"     # exported names stay: the crash report uses them
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER:-1}" "$work/Payload/DefJam.app/Info.plist"
# Where the launcher's bug reports go; without it the button shares the logs instead.
[ -z "${REPORT_URL:-}" ] || /usr/libexec/PlistBuddy -c "Add :DJReportURL string $REPORT_URL" "$work/Payload/DefJam.app/Info.plist"
rm -f "$ipa"
mkdir -p "$(dirname "$ipa")"; out=$(cd "$(dirname "$ipa")" && pwd)/$(basename "$ipa")
(cd "$work" && zip -qry -9 "$out" Payload)
rm -rf "$work"
ls -lh "$out"
