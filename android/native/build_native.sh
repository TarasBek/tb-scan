#!/bin/bash
# Збирає libtbscan.so (SANE genesys + libusb + JNI) для Android arm64 за допомогою NDK.
# Використання: build_native.sh <вихідна_папка_jniLibs>
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:?jniLibs dir}"
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}"
[ -d "$NDK" ] || { echo "NDK not found"; exit 1; }

API=26
HOST=aarch64-linux-android
TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
export CC="$TC/bin/${HOST}${API}-clang"
export CXX="$TC/bin/${HOST}${API}-clang++"
export AR="$TC/bin/llvm-ar"
export RANLIB="$TC/bin/llvm-ranlib"
export STRIP="$TC/bin/llvm-strip"
export CFLAGS="-O2 -fPIC -Wno-error=incompatible-function-pointer-types -Wno-error=int-conversion -Wno-error=implicit-function-declaration"
export CXXFLAGS="-O2 -fPIC"

WORK="${WORK:-$HOME/tbscan-native}"
PREFIX="$WORK/prefix"
mkdir -p "$WORK" "$PREFIX"
cd "$WORK"

# ---------- libusb ----------
LIBUSB_VER=1.0.27
if [ ! -f "$PREFIX/lib/libusb-1.0.a" ]; then
  curl -fsSL -o libusb.tar.bz2 \
    "https://github.com/libusb/libusb/releases/download/v${LIBUSB_VER}/libusb-${LIBUSB_VER}.tar.bz2"
  rm -rf "libusb-${LIBUSB_VER}" && tar xjf libusb.tar.bz2
  (cd "libusb-${LIBUSB_VER}" && \
    ./configure --host=$HOST --prefix="$PREFIX" --disable-udev --enable-static --disable-shared --with-pic && \
    make -j"$(nproc)" && make install)
fi

# ---------- SANE ----------
SANE_VER=1.2.1
SANE_SHA=11be4ef05a61277d18698c2c9d86495dff97557bc8da7af44e3f6ef5154e9ea8
if [ ! -f sane.tar.gz ]; then
  curl -fsSL -o sane.tar.gz \
    "http://archive.ubuntu.com/ubuntu/pool/main/s/sane-backends/sane-backends_${SANE_VER}.orig.tar.gz" || \
  curl -fsSL -o sane.tar.gz \
    "https://gitlab.com/sane-project/backends/-/archive/${SANE_VER}/backends-${SANE_VER}.tar.gz"
fi
echo "${SANE_SHA}  sane.tar.gz" | sha256sum -c -
rm -rf "backends-${SANE_VER}" && tar xzf sane.tar.gz
cd "backends-${SANE_VER}"
echo "${SANE_VER}" > .tarball-version
python3 "$HERE/patch_sanei_usb.py" sanei/sanei_usb.c
./autogen.sh >/dev/null
PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig" PKG_CONFIG_PATH="" \
./configure --host=$HOST --prefix="$PREFIX" \
  BACKENDS="genesys" \
  --disable-shared --enable-static --with-pic \
  --disable-nls --disable-locking --disable-pthread \
  --without-gphoto2 --without-v4l --without-avahi --without-snmp --without-systemd \
  --without-usb-record-replay --without-libcurl --without-poppler-glib
make -C include
make -j"$(nproc)" -C lib
make -j"$(nproc)" -C sanei
make -j"$(nproc)" -C backend
SANE_SRC="$PWD"
cd "$WORK"

# ---------- JNI ----------
mkdir -p "$OUT/arm64-v8a"
"$CC" -c -fPIC -O2 -I"$HERE" -I"$SANE_SRC/include" -o jni.o "$HERE/tbscan_jni.c"
"$CC" -c -fPIC -O2 -I"$HERE" -I"$SANE_SRC/include" -o core.o "$HERE/scan_core.c"
"$CXX" -shared -fPIC -O2 -o "$OUT/arm64-v8a/libtbscan.so" jni.o core.o \
  "$SANE_SRC/backend/.libs/libsane.a" "$SANE_SRC/lib/.libs/liblib.a" "$PREFIX/lib/libusb-1.0.a" \
  -static-libstdc++ -llog -lm -Wl,-z,max-page-size=16384 -Wl,--no-undefined
"$STRIP" --strip-unneeded "$OUT/arm64-v8a/libtbscan.so"
ls -la "$OUT/arm64-v8a/"
echo "native build OK"
