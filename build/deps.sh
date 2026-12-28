#!/usr/bin/env bash
# Build or fetch the libraries the app links, for iPhone arm64, into the folder $1:
# SDL3 and shaderc as static libraries from source, MoltenVK as its own release.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd); mkdir -p "$1"; out=$(cd "$1" && pwd)
. "$here/build/pins.sh"
[ ! -f "$out/done" ] || exit 0
work=$(mktemp -d)
ios=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos
     -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN")

get() { curl -fsSL --retry 3 -o "$3" "$1"; echo "$2  $3" | shasum -a 256 -c - > /dev/null; }

get "https://github.com/libsdl-org/SDL/releases/download/release-$SDL_VERSION/SDL3-$SDL_VERSION.tar.gz" "$SDL_SHA256" "$work/sdl.tgz"
tar xzf "$work/sdl.tgz" -C "$work"
cmake -S "$work/SDL3-$SDL_VERSION" -B "$work/sdl" "${ios[@]}" -DCMAKE_INSTALL_PREFIX="$out/sdl" \
  -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_CAMERA=OFF -DSDL_GPU=OFF
cmake --build "$work/sdl"
cmake --install "$work/sdl"

git init -q "$work/shaderc"
git -C "$work/shaderc" fetch -q --depth 1 "$SHADERC_URL" "$SHADERC_REV"
git -C "$work/shaderc" -c advice.detachedHead=false checkout -q FETCH_HEAD
(cd "$work/shaderc" && python3 utils/git-sync-deps > /dev/null)
cmake -S "$work/shaderc" -B "$work/shaderc-build" "${ios[@]}" -DCMAKE_MACOSX_BUNDLE=OFF -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_EXAMPLES=ON \
  -DSHADERC_SKIP_EXECUTABLES=ON -DSHADERC_SKIP_COPYRIGHT_CHECK=ON -DSHADERC_SKIP_INSTALL=ON -DSHADERC_ENABLE_WERROR_COMPILE=OFF \
  -DSPIRV_SKIP_EXECUTABLES=ON -DSPIRV_SKIP_TESTS=ON -DSPIRV_WERROR=OFF -DENABLE_GLSLANG_BINARIES=OFF
cmake --build "$work/shaderc-build" --target shaderc_combined
mkdir -p "$out/shaderc/lib"
cp "$(find "$work/shaderc-build" -name libshaderc_combined.a | head -1)" "$out/shaderc/lib/"
cp -R "$work/shaderc/libshaderc/include" "$out/shaderc/"

get "$MVK_URL" "$MVK_SHA256" "$work/mvk.tar"
tar xf "$work/mvk.tar" -C "$work"
mkdir -p "$out/mvk"
cp "$(find "$work/MoltenVK" -name libMoltenVK.a -path '*ios-arm64/*' | head -1)" "$out/mvk/"
cp -R "$work/MoltenVK/MoltenVK/include" "$out/mvk/"
rm -rf "$work"
touch "$out/done"
