#!/usr/bin/env bash
# On an iPhone simulator, without game files: the runtime's own POSIX memory tests built for iOS, and pictures of the
# setup screen and the touch pad. $1: the patched source, $2: a folder for the pictures and results.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); src=$(cd "$1" && pwd); mkdir -p "$2"; out=$(cd "$2" && pwd)
. "$here/build/pins.sh"
work=$(mktemp -d); failed=0
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
target=arm64-apple-ios$IOS_MIN-simulator
dev=$(xcrun simctl list devices available | grep -E '^ +iPhone 1[5-9]( Pro)? \(' | tail -1 | grep -oE '[0-9A-F-]{36}')
[ -n "$dev" ] || { echo "no iPhone simulator"; xcrun simctl list devices available; exit 1; }
xcrun simctl boot "$dev"

tk=$src/tools/xboxrecomp
for t in win32_compat_posix mmio_trap_posix; do
  cmake -S "$tk/tests/$t" -B "$work/$t" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" -DCMAKE_MACOSX_BUNDLE=OFF > "$work/$t.log" 2>&1 \
    && cmake --build "$work/$t" >> "$work/$t.log" 2>&1 || { tail -40 "$work/$t.log"; failed=1; }
done
# The whole guest memory map: the kernel library needs no SDL or Vulkan for it.
cc=(xcrun --sdk iphonesimulator clang -target "$target" -std=gnu11 -O1 -w -DWIN32_LEAN_AND_MEAN -DNOMINMAX
    -I"$tk/include" -I"$tk/src" -I"$tk/src/kernel" -I"$tk/src/platform")
"${cc[@]}" "$tk/tests/memory_layout_posix/test_main.c" "$tk"/src/kernel/*.c "$tk"/src/platform/{win32_compat,mmio_trap,host_time,recomp_exit_hook}.c \
  "$here/tests/layout_stubs.c" -o "$work/layout" || failed=1
xcrun simctl bootstatus "$dev" -b > /dev/null
for t in "$work/win32_compat_posix/win32_compat_posix_test" "$work/mmio_trap_posix/mmio_trap_posix_test" "$work/layout $tk/tools/conformance/test.xbe"; do
  echo "== ${t##*/}"
  # shellcheck disable=SC2086
  xcrun simctl spawn "$dev" $t > "$work/run.log" 2>&1; code=$?
  tail -45 "$work/run.log"; echo "exit $code"
  [ $code = 0 ] || failed=1
done

app=$work/Preview.app; mkdir "$app"
sed -e 's/iPhoneOS/iPhoneSimulator/' -e 's/>DefJam</>Preview</' "$src/ios/Info.plist" > "$app/Info.plist"
cp "$src"/ios/bundle/*.png "$app/"
xcrun --sdk iphonesimulator clang -target "$target" -fobjc-arc -I"$src/src" "$here/tests/preview.m" "$src"/src/ios/{ios_setup,touch_view}.m \
  "$src"/src/ios/{touch_layout,xiso}.c -framework UIKit -framework Foundation -framework GameController -framework UniformTypeIdentifiers \
  -framework QuartzCore -framework CoreGraphics -o "$app/Preview" || exit 1
codesign -s - "$app"
id=io.github.defjamffny.ios
xcrun simctl install "$dev" "$app"
shot() { sleep "$2"; xcrun simctl io "$dev" screenshot "$out/$1.png" > /dev/null 2>&1; }
xcrun simctl launch "$dev" $id -AppleLanguages '(th)' ; shot setup-thai 6
xcrun simctl terminate "$dev" $id
xcrun simctl launch "$dev" $id pad; shot pad 4
xcrun simctl terminate "$dev" $id
# An image of some other disc: unpacked, refused, and cleaned up.
docs=$(xcrun simctl get_app_container "$dev" $id data)/Documents
python3 "$here/tests/make_iso.py" "$docs/other.iso"
xcrun simctl launch "$dev" $id -AppleLanguages '(en)'; shot other-disc 6
[ -e "$docs/game.partial" ] || [ -e "$docs/game" ] && { echo "the refused disc left files behind"; failed=1; }
ls "$docs"
xcrun simctl shutdown "$dev"
rm -rf "$work"
exit $failed
