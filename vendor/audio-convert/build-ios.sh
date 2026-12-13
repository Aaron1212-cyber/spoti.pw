#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
INSTALL="$BUILD/ios"
WORK="$BUILD/work"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="$(xcrun --sdk iphoneos --find clang)"
JOBS="$(sysctl -n hw.logicalcpu)"

rm -rf "$WORK" "$INSTALL"
mkdir -p "$WORK" "$INSTALL/include/FLAC" "$INSTALL/include/lame"

# libFLAC decodes FLAC streams; LAME encodes the resulting PCM as MP3.
curl -fL --retry 3 https://downloads.xiph.org/releases/flac/flac-1.4.3.tar.xz -o "$WORK/flac.tar.xz"
tar -xf "$WORK/flac.tar.xz" -C "$WORK"
FLAC_SRC="$WORK/flac-1.4.3"

cmake -S "$FLAC_SRC" -B "$WORK/flac-build" \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=OFF \
  -DBUILD_CXXLIBS=OFF \
  -DBUILD_PROGRAMS=OFF \
  -DBUILD_EXAMPLES=OFF \
  -DBUILD_TESTING=OFF \
  -DBUILD_DOCS=OFF \
  -DWITH_OGG=OFF \
  -DINSTALL_MANPAGES=OFF \
  -DINSTALL_PKGCONFIG_MODULES=OFF \
  -DINSTALL_CMAKE_CONFIG_MODULE=OFF
cmake --build "$WORK/flac-build" --target FLAC --parallel "$JOBS"
FLAC_LIB="$(find "$WORK/flac-build" -name 'libFLAC.a' -type f -print -quit)"
test -n "$FLAC_LIB"

curl -fL --retry 3 https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz -o "$WORK/lame.tar.gz"
tar -xf "$WORK/lame.tar.gz" -C "$WORK"
(
  cd "$WORK/lame-3.100"
  ./configure --host=aarch64-apple-darwin --prefix="$WORK/lame-install" \
    --enable-static --disable-shared --disable-frontend --disable-decoder \
    CC="$CC" \
    CFLAGS="-O2 -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0" \
    LDFLAGS="-arch arm64 -isysroot $SDK -miphoneos-version-min=16.0"
  make -j"$JOBS"
  make install
)

cp "$FLAC_LIB" "$WORK/libFLAC.a"
# LAME's autotools install layout varies across macOS runner versions.
# Prefer the installed archive, then fall back to the build-tree libtool archive.
LAME_LIB=""
for candidate in \
  "$WORK/lame-install/lib/libmp3lame.a" \
  "$WORK/lame-3.100/libmp3lame/.libs/libmp3lame.a" \
  "$WORK/lame-3.100/libmp3lame/.libs/libmp3lame.la"; do
  if [ -f "$candidate" ]; then LAME_LIB="$candidate"; break; fi
done
if [ -z "$LAME_LIB" ]; then
  echo "Could not locate the LAME static library. Build tree:"
  find "$WORK/lame-3.100" -name '*mp3lame*' -maxdepth 5 -print
  exit 1
fi
cp "$LAME_LIB" "$WORK/libmp3lame.a"
cp "$FLAC_SRC/include/FLAC/"*.h "$INSTALL/include/FLAC/"
cp "$WORK/flac-build/include/FLAC/"*.h "$INSTALL/include/FLAC/" 2>/dev/null || true
cp "$WORK/lame-install/include/lame/lame.h" "$INSTALL/include/lame/lame.h"
libtool -static -o "$INSTALL/libsgclconvert.a" "$WORK/libFLAC.a" "$WORK/libmp3lame.a"
lipo -info "$INSTALL/libsgclconvert.a"
