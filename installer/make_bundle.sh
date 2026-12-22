#!/bin/sh
# Assemble the installer bundle (the folder owners copy to the printer).
#   sh installer/make_bundle.sh <output folder>
# Writes <output folder>/installer/ from this repository.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
OUT=${1:?usage: make_bundle.sh <output folder> [--image <infimech-deb12-*.tar.gz>] [--firmware <folder>] [--camera-debs <folder>]}
shift
IMAGE=; FWDIR=$REPO/firmware; CAMDEBS=$REPO/camera-debs
while [ $# -gt 0 ]; do
    case "$1" in
        --image) IMAGE=$2; shift 2 ;;
        --firmware) FWDIR=$2; shift 2 ;;
        --camera-debs) CAMDEBS=$2; shift 2 ;;
        *) echo "unknown option $1"; exit 2 ;;
    esac
done
B=$OUT/installer
rm -rf "$B"
mkdir -p "$B/files"
cp "$HERE/install.sh" "$HERE/VERSION" "$HERE/PREREQUISITES.md" "$B/"
cp -r "$HERE/lib" "$HERE/stages" "$HERE/data" "$B/"
cp "$REPO/steps/files/make_config.py" "$B/files/"
# vendor_expected/ is not bundled: the installer only reads the first line of
# the vendor config (data/supported.conf) and writes the stock config
cp -r "$REPO/steps/files/config" "$B/files/"
# the STM32 firmware (from the GitHub release; not in git)
FW=klipper-v0.14.0-stm32f072-mainboard
mkdir -p "$B/files/firmware"
for e in bin bin.md5 dict; do
    [ -f "$FWDIR/$FW.$e" ] || { echo "ERROR: $FWDIR/$FW.$e missing (--firmware <folder with the release files>)"; exit 1; }
    cp "$FWDIR/$FW.$e" "$B/files/firmware/"
done
( cd "$B/files/firmware" && md5sum -c "$FW.bin.md5" > /dev/null ) || { echo "ERROR: firmware checksum mismatch"; exit 1; }
# the USB camera: camera.sh and the Debian 12 packages it needs (ustreamer,
# v4l-utils and their libraries; not in git), checked against SHA256SUMS
mkdir -p "$B/files/camera"
cp "$REPO/steps/extras/camera.sh" "$B/files/camera/"
if [ -f "$CAMDEBS/SHA256SUMS" ]; then
    ( cd "$CAMDEBS" && sha256sum -c --quiet SHA256SUMS ) || { echo "ERROR: camera packages checksum mismatch"; exit 1; }
    mkdir -p "$B/files/camera/debs"
    cp "$CAMDEBS"/*.deb "$CAMDEBS/SHA256SUMS" "$B/files/camera/debs/"
else
    echo "camera packages: none bundled (the image has ustreamer and v4l-utils since infimech-deb12-20261130)"
fi
# the image (full bundle)
if [ -n "$IMAGE" ]; then
    [ -f "$IMAGE" ] && [ -f "$IMAGE.sha256" ] || { echo "ERROR: $IMAGE or $IMAGE.sha256 missing"; exit 1; }
    mkdir -p "$B/image"
    cp "$IMAGE" "$IMAGE.sha256" "$B/image/"
    want=$(sed -n 's/^IMAGE_SHA256=//p' "$B/data/release.conf")
    [ "$(cut -c1-64 "$IMAGE.sha256")" = "$want" ] || { echo "ERROR: the image does not match data/release.conf"; exit 1; }
fi
# no Windows line endings in anything that runs on the printer
if grep -rl --exclude-dir=image --exclude=*.bin "$(printf '\r')" "$B" > /dev/null 2>&1; then
    echo "ERROR: CR line endings in the bundle:"; grep -rl "$(printf '\r')" "$B"; exit 1
fi
( cd "$B" && find . -type f ! -path ./image/\* ! -name 'MD5SUMS*' | sort | xargs md5sum ) > "$B/MD5SUMS.tmp" && mv "$B/MD5SUMS.tmp" "$B/MD5SUMS"
echo "bundle: $B ($(find "$B" -type f | wc -l) files)"
