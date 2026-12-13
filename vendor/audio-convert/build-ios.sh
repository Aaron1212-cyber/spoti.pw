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
curl -fL --retry 5 --retry-all-errors --retry-delay 5 --connect-timeout 30 --max-time 300 \
  https://github.com/xiph/flac/releases/download/1.4.3/flac-1.4.3.tar.xz -o "$WORK/flac.tar.xz"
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

curl -fL --retry 5 --retry-all-errors --retry-delay 5 --connect-timeout 30 --max-time 300 \
  https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz -o "$WORK/lame.tar.gz"
tar -xf "$WORK/lame.tar.gz" -C "$WORK"
(
  cd "$WORK/lame-3.100"
  # Configure generates config.h. Compile encoder sources directly because old LAME 3.100
  # libtool rules can emit empty .la placeholders on current macOS/Xcode runners.
  CC="$CC" CFLAGS="-O2 -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0" \
    LDFLAGS="-arch arm64 -isysroot $SDK -miphoneos-version-min=16.0" \
    ./configure --host=aarch64-apple-darwin --prefix="$WORK/lame-install" \
      --enable-static --disable-shared --disable-frontend --disable-decoder
  test -s config.h
  mkdir -p "$WORK/lame-objects"
  SOURCES=(
    VbrTag.c bitstream.c encoder.c fft.c gain_analysis.c id3tag.c lame.c
    newmdct.c presets.c psymodel.c quantize.c quantize_pvt.c reservoir.c
    set_get.c tables.c takehiro.c util.c vbrquantize.c version.c
  )
  for source in "${SOURCES[@]}"; do
    test -f "libmp3lame/$source"
    echo "Compiling LAME encoder source: $source"
    "$CC" -c "libmp3lame/$source" -o "$WORK/lame-objects/${source%.c}.o" \
      -O2 -arch arm64 -isysroot "$SDK" -miphoneos-version-min=16.0 \
      -DHAVE_CONFIG_H -I. -Iinclude -Ilibmp3lame \
      -include stdlib.h -include string.h -include strings.h
  done
  rm -f "$WORK/libmp3lame.a"
  xcrun --sdk iphoneos libtool -static -o "$WORK/libmp3lame.a" "$WORK"/lame-objects/*.o
  test -s "$WORK/libmp3lame.a"
)

cp "$FLAC_LIB" "$WORK/libFLAC.a"
cp "$WORK/libmp3lame.a" "$WORK/libmp3lame-final.a"
cp "$FLAC_SRC/include/FLAC/"*.h "$INSTALL/include/FLAC/"
cp "$WORK/flac-build/include/FLAC/"*.h "$INSTALL/include/FLAC/" 2>/dev/null || true
test -f "$WORK/lame-3.100/include/lame.h"
cp "$WORK/lame-3.100/include/lame.h" "$INSTALL/include/lame/lame.h"
libtool -static -o "$INSTALL/libsgclconvert.a" "$WORK/libFLAC.a" "$WORK/libmp3lame.a"
lipo -info "$INSTALL/libsgclconvert.a"
