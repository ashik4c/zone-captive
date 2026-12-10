#!/bin/sh
# Reproducible OpenWrt 25.12 APK build script for zone-captive
set -eu

SDK_DIR="${1:-/tmp/openwrt-sdk}"
PROJ_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

if [ ! -d "$SDK_DIR/include" ]; then
	echo "Usage: $0 <path-to-extracted-openwrt-sdk>" >&2
	exit 1
fi

rm -rf "$SDK_DIR/package/zone-captive"
mkdir -p "$SDK_DIR/package/zone-captive"
cp "$PROJ_DIR/packaging/openwrt/zone-captive/Makefile" "$SDK_DIR/package/zone-captive/Makefile"
cp -r "$PROJ_DIR/src" "$SDK_DIR/package/zone-captive/src"

rm -rf "$SDK_DIR/tmp"
make -C "$SDK_DIR" defconfig
make -C "$SDK_DIR" package/zone-captive/compile V=s
make -C "$SDK_DIR" package/index V=s

mkdir -p "$PROJ_DIR/dist/repo"
cp "$SDK_DIR"/bin/packages/*/base/zone-captive-*.apk "$PROJ_DIR/dist/repo/"
cp "$SDK_DIR"/bin/packages/*/base/packages.adb "$PROJ_DIR/dist/repo/"
cp "$SDK_DIR"/bin/packages/*/base/index.json "$PROJ_DIR/dist/repo/"
cp "$SDK_DIR"/bin/packages/*/sha256sums "$PROJ_DIR/dist/"

echo "Built APK repository in $PROJ_DIR/dist/repo/"
ls -lh "$PROJ_DIR/dist/repo/"
