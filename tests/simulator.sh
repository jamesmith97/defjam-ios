#!/usr/bin/env bash
# On an iPhone simulator, without game files: the runtime's own POSIX memory tests built for iOS, the launcher with a
# made-up disc, and pictures of it and the touch pad. $1: the patched source, $2: a folder for the pictures and results.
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
  grep FAIL "$work/run.log"; tail -25 "$work/run.log"; echo "exit $code"
  [ $code = 0 ] || failed=1
done

app=$work/Preview.app; mkdir "$app"
bash "$here/build/python.sh" "$src" "$work/py" iphonesimulator && cp -R "$work/py/app/." "$app/" || exit 1
sed -e 's/iPhoneOS/iPhoneSimulator/' -e 's/>DefJam</>Preview</' "$src/ios/Info.plist" > "$app/Info.plist"
[ -z "${REPORT_URL:-}" ] || plutil -replace DJReportURL -string "$REPORT_URL" "$app/Info.plist"
cp "$src"/ios/bundle/* "$app/"
cp -R "$here/langpack/pack" "$app/thai-defjam"
python3 "$here/tests/make_iso.py" "$work/game.iso" XBEH-test 118
hash=$(printf XBEH-test | shasum -a 256 | cut -d' ' -f1)
set=$tk/src/settings
xcrun --sdk iphonesimulator clang -target "$target" -c -I"$set" "$set/recomp_settings.c" -o "$work/settings.o" || exit 1
xcrun --sdk iphonesimulator clang -target "$target" -c -Wall -DDEFJAM_VERSION='"1.4.0"' -I"$work/py/Python.framework/Headers" -I"$src/src" \
  "$src/src/ios/ios_python.c" -o "$work/python.o" || exit 1
xcrun --sdk iphonesimulator clang -target "$target" -c -w -I"$tk/src/input" -I"$tk/src" "$tk/src/input/input_map.c" -o "$work/input.o" || exit 1
xcrun --sdk iphonesimulator clang -target "$target" -c -Wall -I"$src/src" -I"$set" "$here/tests/settings_stubs.c" -o "$work/stubs.o" || exit 1
xcrun --sdk iphonesimulator clang -target "$target" -fobjc-arc -Wall -Werror=objc-method-access -DDEFJAM_XBE_SHA256="\"$hash\"" -I"$src/src" -I"$set" \
  "$here/tests/preview.m" "$src"/src/ios/{ios_setup,touch_view,settings_sheet,performance_hud,support_sheet,mods_page,report_sheet}.m "$src"/src/ios/{touch_layout,xiso,pack_zip}.c "$work"/{python,settings,input,stubs}.o \
  -framework UIKit -framework Foundation -framework GameController -framework UniformTypeIdentifiers -framework PhotosUI \
  -F"$work/py" -framework Python -Wl,-rpath,@executable_path/Frameworks \
  -framework QuartzCore -framework CoreGraphics -lz -o "$app/Preview" || exit 1
codesign -s - "$app"/Frameworks/*.framework 2> /dev/null; codesign -s - "$app"
id=io.github.defjamffny.ios
xcrun simctl install "$dev" "$app"
start() { xcrun simctl terminate "$dev" $id > /dev/null 2>&1; xcrun simctl launch "$dev" $id "$@"; }
# The device is upright, so the picture of this landscape app is turned back.
shot() { sleep "$2"; xcrun simctl io "$dev" screenshot "$out/$1.png" > /dev/null 2>&1; sips -r 270 "$out/$1.png" > /dev/null; }
start -AppleLanguages '(th)'; shot launcher-no-game 8
start launcher-settings -AppleLanguages '(th)'; shot settings-launcher 5
start pad; shot pad 4
echo '<fighter><ID>7</ID><name>x</name><dispname>Test Fighter</dispname></fighter>' > "$work/fighter.xml"
docs=$(xcrun simctl get_app_container "$dev" $id data)/Documents
mkdir -p "$docs/game" "$docs/song-state"; cp "$work/fighter.xml" "$docs/game/"
printf 'retail 1\nr01 03 First song - Someone\nr02 06 Second song - Other\n' > "$docs/song-state/TOTO.txt"
for p in 0 1 2 3 4 5; do start settings settings-page-$p -AppleLanguages '(th)'; shot settings-$p 4; done
for p in 1 2 4; do start settings settings-page-$p end -AppleLanguages '(th)'; shot settings-$p-end 4; done
grep -q '^aspect = stretch' "$docs/settings.ini" || { echo "the full picture was not saved"; failed=1; }
rm -rf "$docs/game" "$docs/song-state"
start support; shot support 6
start report -AppleLanguages '(th)'; shot report 8
if [ -n "${REPORT_URL:-}" ]; then start report send -AppleLanguages '(th)'; shot report-sent 12; fi
docs=$(xcrun simctl get_app_container "$dev" $id data)/Documents
start arrange -AppleLanguages '(th)'; shot pad-arrange 5
[ "$(cat "$docs/arrange.txt")" = ok ] || { echo "moving a button:"; cat "$docs/arrange.txt"; failed=1; }
start pad; shot pad-moved 4                 # as the game shows it afterwards
start mods -AppleLanguages '(th)'; shot mods 4
# A texture pack from a file is unpacked and switched on; the store's own file beside it is left out.
mkdir -p "$work/zip/test-pack/hd"; echo x > "$work/zip/icon.png"; echo '[pack]' > "$work/zip/test-pack/manifest.ini"
head -c 3000000 /dev/zero > "$work/zip/test-pack/hd/a.png"
(cd "$work/zip" && zip -qr "$docs/test-mod.zip" .)
start mods -AppleLanguages '(th)'; shot mods-installed 5
[ "$(wc -c < "$docs/mods/test-pack/hd/a.png" | tr -d ' ')" = 3000000 ] && grep -q 'packs = test-pack' "$docs/settings.ini" && [ ! -e "$docs/mods/.partial" ] \
  || { echo "the test pack was not installed"; find "$docs/mods"; cat "$docs/settings.ini"; failed=1; }
# A clothing pack goes through the helper, in Python; turning it on needs the game's files, which are not here.
python3 "$here/tests/make_clothing.py" "$docs/test-mod.zip"
start mods -AppleLanguages '(th)'; shot mods-clothing 12
grep -q test-shirt "$docs/mod-manager/state.json" && [ -e "$docs/mods/test-shirt/red/01.png" ] \
  || { echo "the clothing pack was not installed"; find "$docs/mods" "$docs/mod-manager"; cat "$docs/mod-manager/progress.ini"; failed=1; }
rm "$docs/test-mod.zip"
# An image of some other disc is refused and leaves nothing behind.
python3 "$here/tests/make_iso.py" "$docs/other.iso" other 3
start -AppleLanguages '(en)'; shot launcher-other-disc 5
if [ -e "$docs/game.partial" ] || [ -e "$docs/game" ]; then echo "the refused disc left files behind"; failed=1; fi
rm "$docs/other.iso"
# The picked copy of a disc is unpacked and then gone.
cp "$work/game.iso" "$docs/picked.img"
start pick -AppleLanguages '(th)'; shot launcher-picked 8
n=$(find "$docs/game" -type f | wc -l | tr -d ' ')
[ "$n" = 118 ] && [ ! -e "$docs/picked.img" ] && [ -z "$(find "$docs/../tmp" -name picked.iso)" ] \
  || { echo "the picked disc: $n files, not 118, or its copy is still there"; find "$docs/../tmp"; failed=1; }
rm -rf "$docs/game"
cat > "$work/iso.m" <<'E'
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
int main(void) { UTType *t = [UTType typeWithFilenameExtension:@"iso"];
    printf("iso is %s: item %d, data %d\n", t.identifier.UTF8String, [t conformsToType:UTTypeItem], [t conformsToType:UTTypeData]);
    return ![t conformsToType:UTTypeItem]; }
E
xcrun --sdk iphonesimulator clang -target "$target" -fobjc-arc "$work/iso.m" -framework Foundation -framework UniformTypeIdentifiers -o "$work/iso" \
  && xcrun simctl spawn "$dev" "$work/iso" || failed=1
cp "$work/game.iso" "$docs/"
start -AppleLanguages '(th)'; shot launcher-unpacked 6
n=$(find "$docs/game" -type f | wc -l | tr -d ' ')
[ "$n" = 118 ] || { echo "$n files were unpacked, not 118"; failed=1; }
rm "$docs/game.iso"
mkdir -p "$docs/logs"
for t in 1 2 3; do echo "out $t" > "$docs/logs/run-20270101-00000$t.log"; echo "err $t" > "$docs/logs/run-20270101-00000$t.log.err"; done
mkdir -p "$docs/save/UserData"; mkfile -n 700m "$docs/save/Partition3.img"
start -AppleLanguages '(th)'; shot launcher-ready 5
[ ! -e "$docs/save/Partition3.img" ] && [ "$(du -k "$docs/../Library/disk-images/Partition3.img" | cut -f1)" -lt 1000 ] \
  || { echo "the disk image was not moved, or takes room"; ls -las "$docs/save" "$docs/../Library/disk-images"; failed=1; }
grep -q 'out 3' "$docs/logs/DefJam-log-1-latest.txt" && grep -q 'err 3' "$docs/logs/DefJam-log-1-latest.txt" \
  && grep -q 'err 2' "$docs/logs/DefJam-log-2-previous.txt" || { echo "the two logs are wrong"; ls "$docs/logs"; failed=1; }
[ "$(ls "$docs/logs" | wc -l | tr -d ' ')" = 2 ] && [ "$(ls "$docs/../Library/run-logs" | wc -l | tr -d ' ')" = 4 ] \
  || { echo "more than the two logs"; ls "$docs/logs" "$docs/../Library/run-logs"; failed=1; }
cat "$docs/logs/DefJam-log-1-latest.txt"
ls "$docs"
xcrun simctl shutdown "$dev"
rm -rf "$work"
exit $failed
