#!/bin/sh
# Builds a tiny stand-in for the Debian 12 image (test machine only):
#   make_fake_image.sh <repo> <output.tar.gz>
set -e
REPO=$1; OUTF=$2
T=$(mktemp -d); G=$T/home/gem; I=$G/infimech; F=$REPO/steps/files
mkdir -p "$T/etc" "$T/tmp" "$T/usr/share/zoneinfo/Europe" "$I/files" "$I/clean" "$I/firmware" "$I/netblock" \
         "$G/klipper-host" "$G/printer_data/config" "$G/printer_data/logs" "$G/printer_data/systemd" "$G/klipper-new/klippy"
echo 12.15 > "$T/etc/debian_version"
printf 'image: %s\nbuilt: test\n' "${FAKE_IMAGE_NAME:-infimech-deb12-test}" > "$T/.infimech-image"
: > "$T/updatestm32"; : > "$T/updatestm32.txt"
: > "$T/usr/share/zoneinfo/Europe/Bucharest"
mkdir -p "$T/usr/share/zoneinfo/Etc"; : > "$T/usr/share/zoneinfo/Etc/UTC"
: > "$T/usr/share/zoneinfo/Europe/Berlin"
cp -r "$F/config" "$I/files/"; cp "$F/make_config.py" "$F/check_print_start.gcode" "$I/files/"
cp "$F/klipper-v0.14.0-stm32f072-mainboard.dict" "$I/firmware/"
echo '[server]' > "$I/clean/moonraker.conf"; echo '[update_manager]' > "$I/clean/infimech_moonraker.conf"
echo '#!/bin/sh' > "$I/netblock/netblock.sh"
echo '{}' > "$G/klipper-host/klipper.dict"
echo stock > "$I/screen.conf"
printf 'klipper_mcu\n' > "$G/printer_data/moonraker.asvc"
tar -C "$T" -czf "$OUTF" .
rm -rf "$T"
sha256sum "$OUTF" | cut -c1-64
