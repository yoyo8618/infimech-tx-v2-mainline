#!/bin/bash
# Runs the install stages against a fake TX tree. Test machine only.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
INSTSRC=$(dirname "$HERE"); REPO=$(dirname "$INSTSRC")
rm -f "${W:-/tmp/iitest}.all-out.txt"
TB=${W:-/tmp}/tina-bin-$$
sh "$(dirname "$0")/make_tina_bin.sh" "$TB" || exit 1
W=${W:-/tmp/iitest}
NPASS=0; NFAIL=0
# The STM32 firmware is a release download, not in git: without it, the
# bundle gets a stand-in (the tests never flash a real board)
FWARG=
if [ ! -f "$(dirname "$INSTSRC")/firmware/klipper-v0.14.0-stm32f072-mainboard.bin" ]; then
    FWD=$W-firmware; FWF=klipper-v0.14.0-stm32f072-mainboard
    rm -rf "$FWD"; mkdir -p "$FWD"
    echo "stand-in firmware for the tests" > "$FWD/$FWF.bin"; echo '{}' > "$FWD/$FWF.dict"
    (cd "$FWD" && md5sum "$FWF.bin" > "$FWF.bin.md5")
    FWARG="--firmware $FWD"
fi
ok() { NPASS=$((NPASS + 1)); echo "ok    $*"; }
bad() { NFAIL=$((NFAIL + 1)); echo "FAIL  $*"; }

setup() {   # fresh fake printer + bundle with the fake image in it
    rm -rf "$W"; mkdir -p "$W"
    sh "$INSTSRC/make_bundle.sh" "$W/bundle" $FWARG > /dev/null || exit 1
    R=$W/root; I=$W/bundle/installer
    vals=$(python3 "$HERE/make_fake_tina.py" "$R" "${KIND:-tx}")
    eval "$(echo "$vals" | head -n 1)"
    chain=$(echo "$vals" | sed -n 's/^CHAIN //p')
    L=$R/server/tmp; G=$L/home/gem
    mkdir -p "$G/klipper/klippy" "$L/usr/local/bin" "$G/printer_data/systemd" "$G/printer_data/gcodes" "$G/printer_data/database" "$G/timelapse"
    printf '#!/bin/bash\ncd /home/gem/klipper\n' > "$G/kp.sh"; printf '#!/bin/bash\n/usr/local/bin/klipper_mcu\n' > "$G/local_mcu.sh"
    echo 'KLIPPER_ARGS="/home/gem/klipper/klippy/klippy.py /home/gem/printer_data/config/printer.cfg -l x"' > "$G/printer_data/systemd/klipper.env"
    : > "$L/usr/local/bin/klipper_mcu"; echo 'nameserver 8.8.8.8' > "$L/etc/resolv.conf"
    echo 'gem:x:1000:1000::/home/gem:/bin/bash' > "$L/etc/passwd"
    echo 'G1 X10' > "$G/printer_data/gcodes/part.gcode"; echo db > "$G/printer_data/database/data.mdb"
    for g in 228 142; do mkdir -p "$R/sys/class/gpio/gpio$g"; echo 0 > "$R/sys/class/gpio/gpio$g/value"; echo in > "$R/sys/class/gpio/gpio$g/direction"; done
    : > "$R/sys/class/gpio/export"; : > "$R/sys/class/gpio/unexport"
    python3 -c "import os; open('$R/fake_stock_flash.bin','wb').write(bytes(range(256))*512)"
    mkdir -p "$I/image"
    sum=$(sh "$HERE/make_fake_image.sh" "$REPO" "$I/image/infimech-deb12-test.tar.gz")
    echo "$sum  infimech-deb12-test.tar.gz" > "$I/image/infimech-deb12-test.tar.gz.sha256"
    python3 - "$I/data" "$BOOT" "$DTB" "$SCREEN" "$GO" "$chain" "$sum" <<'PY'
import re, sys
d, boot, dtb, screen, go, chain, sha = sys.argv[1:]
p = d + '/supported.conf'; s = open(p).read()
s = re.sub(r"TINA_BUILDS='.*?'", "TINA_BUILDS='fake|#1 FAKE|%s|%s|tested'" % (boot, dtb), s, flags=re.S)
s = re.sub(r"STOCK_SCREENS='.*?'", "STOCK_SCREENS='%s|TX|9.9.9'" % screen, s, flags=re.S)
s = re.sub(r"BOOT_CHAIN='.*?'", "BOOT_CHAIN='%s'" % chain, s, flags=re.S)
s = re.sub(r"GO_SH_STOCK=\S+", "GO_SH_STOCK=" + go, s)
open(p, 'w').write(s)
p = d + '/release.conf'; s = open(p).read()
s = re.sub(r"IMAGE_NAME=.*", "IMAGE_NAME=infimech-deb12-test.tar.gz", s)
s = re.sub(r"IMAGE_SHA256=.*", "IMAGE_SHA256=" + sha, s)
s = re.sub(r"IMAGE_UNPACKED_MB=.*", "IMAGE_UNPACKED_MB=1", s)
open(p, 'w').write(s)
PY
    # the bundle is copied to the printer: /server/infimech/installer
    mkdir -p "$R/server/infimech" && cp -r "$I" "$R/server/infimech/"
    IN=$R/server/infimech/installer
}
inst() {   # <command> [env...]: run install.sh in the fake root
    c=$1; shift
    env INFIMECH_ROOT="$R" INFIMECH_INOLD="$HERE/fake_inold.sh" INFIMECH_INNEW="$HERE/fake_innew.sh" \
        INFIMECH_UNAME_R=4.9.191 INFIMECH_UNAME_V="#1 FAKE" PATH="$TB" "$@" \
        VERIFY_WAIT=2 busybox sh "$IN/install.sh" "$c" ${ARG:+"$ARG"} > "$W/out-$c.txt" 2>&1
    rc=$?; cat "$W/out-$c.txt" >> "$W.all-out.txt"; return $rc
}
S() { cat "$R/server/infimech/state" 2>/dev/null; }
power_cycle() {   # Tina's boot: /dev is mounted into /server/tmp only
    for d in deb12 tmp_stock tmp; do rm -rf "$R/server/$d/dev/bus"; done
    mkdir -p "$R/server/tmp/dev/bus/usb"
}

# 1. full install
setup
inst install TIMEZONE=Europe/Bucharest
L=$R/server/tmp; OLDS=$R/server/tmp_stock
if grep -q 'SWITCHED' "$W/out-install.txt"; then ok "install ran to the switch"; else bad "install did not finish"; tail -n 30 "$W/out-install.txt"; fi
[ -f "$L/.switched-by-installer" ] && [ -f "$OLDS/etc/passwd" ] && ok "systems switched (old kept as tmp_stock)" || bad "switch"
[ "$(readlink "$L/home/gem/printer_data/config")" = config_new ] && ok "printer_data/config -> config_new" || bad "config link"
grep -q '^serial: /dev/serial/by-id/usb-Klipper_stm32f072xb_3B00' "$L/home/gem/printer_data/config_new/printer_config.cfg" && ok "new MCU serial written" || bad "serial"
CN=$L/home/gem/printer_data/config_new
grep -q '^z_offset: -0.02$' "$CN/printer.cfg" && [ "$(grep -c '^rotation_distance: 40$' "$CN/printer_config.cfg")" = 2 ] && ! grep -q 'SAVE_CONFIG ---' "$CN/printer.cfg" && [ -L "$CN/fluidd.cfg" ] && ok "stock config written (vendor values, no calibration carried over)" || bad "stock config"
grep -q 'tar -C /server/infimech -cf - backup' "$W/out-install.txt" && ok "install tells how to copy the backup folder to the PC" || bad "backup copy hint"
[ -f "$L/go.sh" ] && [ -f "$L/updatestm32" ] && [ -d "$L/home/gem/klipper/klippy" ] && [ -f "$L/home/gem/kp.sh.stock" ] && ok "vendor files carried over" || bad "carry"
grep -q config_stock "$L/home/gem/printer_data/systemd/klipper.env" && ok "stock klipper.env -> config_stock" || bad "klipper.env"
[ -f "$L/home/gem/printer_data/gcodes/part.gcode" ] && [ -f "$L/home/gem/printer_data/database/data.mdb" ] && ok "gcodes and database carried over" || bad "data"
[ "$(cat "$L/home/gem/infimech/screen.conf")" = helix ] && [ "$(cat "$L/etc/timezone")" = Europe/Bucharest ] && ok "HelixScreen on, time zone set" || bad "options at switch"
cmp -s "$R/server/infimech/backup/stm32-flash-before-install.bin" "$R/fake_stock_flash.bin" && ok "stock firmware read out before flashing" || bad "read-out"
[ ! -e "$IN/image/infimech-deb12-test.tar.gz" ] && ok "archive removed after unpacking" || bad "archive left"
[ -f "$L/home/gem/printer_data/config_new/KAMP_Settings.cfg" ] && ok "KAMP placeholder in config_new" || bad "KAMP placeholder"

# 3. install again after the switch: only says what to do
inst install
grep -q 'Power the printer off and on' "$W/out-install.txt" && ok "second install run: asks for the power cycle" || bad "rerun after switch"

# 4. verify after the "power cycle"
power_cycle
echo "2026-11-30 10:00:00 klippy: new (v0.14 firmware on USB)" > "$L/home/gem/printer_data/logs/boot_select.log"
inst verify
grep -q '^DONE' "$W/out-verify.txt" && ok "verify passed" || { bad "verify"; tail -n 20 "$W/out-verify.txt"; }
grep -q 'camera: none plugged in' "$W/out-verify.txt" && [ -x "$L/home/gem/infimech/camera.sh" ] && ok "no camera: skipped with a hint; camera.sh in the new system" || bad "camera, none plugged in"
grep -q 'PASS  packages.*read again (3 updates offered)' "$W/out-verify.txt" && ok "verify: system package list read again" || bad "package list refresh"
inst verify FAKE_REFRESH=fail
grep -q 'WARN  packages.*not refreshed' "$W/out-verify.txt" && grep -q '^DONE' "$W/out-verify.txt" && ok "verify: refresh failure is only a WARN" || bad "package list refresh failure"
inst verify FAKE_KSTATE=shutdown FAKE_KMSG="ADC out of range"
grep -q 'FAIL  klipper' "$W/out-verify.txt" && ok "verify: Klipper error is a FAIL" || bad "verify error case"
inst verify FAKE_KSTATE=shutdown FAKE_KMSG="ADC out of range" BENCH=1
grep -q 'WARN  klipper' "$W/out-verify.txt" && ok "verify BENCH=1: missing-hardware error accepted" || bad "bench mode"

# 5. rollback
inst rollback
[ -f "$R/server/tmp/etc/passwd" ] && [ -f "$R/server/deb12/.infimech-image" ] && [ ! -e "$R/server/tmp_stock" ] && ok "rollback: old system back, new one kept as deb12" || { bad "rollback rename"; tail -n 20 "$W/out-rollback.txt"; }
cmp -s "$R/fake_stm32_flash.bin" "$R/fake_stock_flash.bin" && [ -e "$R/dev/serial/by-id/usb-Klipper_stm32f072xb_mainboard-if00" ] && ok "rollback: stock firmware flashed back" || bad "rollback flash"

inst rollback
grep -q 'motor board: already rolled back' "$W/out-rollback.txt" && grep -q 'systems: already rolled back' "$W/out-rollback.txt" &&
    cmp -s "$R/fake_stm32_flash.bin" "$R/fake_stock_flash.bin" && ok "rollback run twice: says already rolled back, changes nothing" ||
    { bad "rollback twice"; tail -n 8 "$W/out-rollback.txt"; }

# 5b. install again after the rollback: reuses the kept system, flashes, switches
SAVEDMD5=$(md5sum < "$R/server/infimech/backup/stm32-flash-before-install.bin")
inst install
grep -q 'stage 20 already done\|already unpacked' "$W/out-install.txt" && grep -q 'SWITCHED' "$W/out-install.txt" &&
    [ -f "$R/server/tmp/.switched-by-installer" ] && [ -d "$R/server/tmp_stock" ] && ok "install after rollback: switched again, image not unpacked again" ||
    { bad "install after rollback"; tail -n 25 "$W/out-install.txt"; }
[ "$(md5sum < "$R/server/infimech/backup/stm32-flash-before-install.bin")" = "$SAVEDMD5" ] && grep -q 'already saved' "$W/out-install.txt" &&
    ok "install after rollback: the first read-out is kept" || bad "read-out kept"
! cmp -s "$R/fake_stm32_flash.bin" "$R/fake_stock_flash.bin" && ok "install after rollback: mainline flashed again" || bad "reflash after rollback"
power_cycle
echo "2026-11-30 11:00:00 klippy: new (v0.14 firmware on USB)" > "$R/server/tmp/home/gem/printer_data/logs/boot_select.log"
inst verify
grep -q '^DONE' "$W/out-verify.txt" && ok "verify after the second switch" || { bad "verify after reinstall"; tail -n 10 "$W/out-verify.txt"; }

# 5c. the S1 A case: an older rollback swapped the systems first and could
# not flash (no /dev in the swapped-in old system); running it again without
# a power cycle must mount /dev for dfu-util and finish
setup
inst install
power_cycle
echo "2026-11-30 10:00:00 klippy: new (v0.14 firmware on USB)" > "$R/server/tmp/home/gem/printer_data/logs/boot_select.log"
inst verify
mv "$R/server/tmp" "$R/server/deb12" && mv "$R/server/tmp_stock" "$R/server/tmp" && rm -f "$R/server/deb12/.switched-by-installer"
echo "50=rolled-back 2026-11-30 14:49:37" >> "$R/server/infimech/state"
[ -d "$R/server/tmp/dev/bus/usb" ] && bad "test setup: old system should have no /dev" || :
inst rollback
grep -q 'mounted /dev, /proc, /sys into' "$W/out-rollback.txt" && grep -q 'firmware from before the install is back' "$W/out-rollback.txt" &&
    grep -q 'systems: already rolled back' "$W/out-rollback.txt" && cmp -s "$R/fake_stm32_flash.bin" "$R/fake_stock_flash.bin" &&
    [ ! -d "$R/server/tmp/dev/bus" ] && ok "S1 A case: half-done rollback finishes without a power cycle, mount removed again" ||
    { bad "S1 A case"; tail -n 12 "$W/out-rollback.txt"; }

# 6. a failed flash, then running again continues at the flash
setup
inst install FAKE_DFU_WRITE_FAIL=1
grep -q 'write failed' "$W/out-install.txt" && ! grep -q '^45=done' "$R/server/infimech/state" && ok "write failure stops before the switch" || bad "write failure"
inst install
grep -q 'stage 40 already done' "$W/out-install.txt" && grep -q 'SWITCHED' "$W/out-install.txt" && ok "second run continues at the flash and finishes" || { bad "resume"; tail -n 20 "$W/out-install.txt"; }

# 7. offline print failure stops before the flash
setup
inst install FAKE_PRINT_FAIL=1
grep -q 'offline test print failed' "$W/out-install.txt" && [ ! -f "$R/fake_stm32_flash.bin" ] && ok "offline print failure: stops, motor board untouched" || bad "print failure"

# 8. wrong image checksum
setup
echo "0000000000000000000000000000000000000000000000000000000000000000  x" > "$IN/image/infimech-deb12-test.tar.gz.sha256"
inst install
grep -q -i 'checksum' "$W/out-install.txt" && [ ! -e "$R/server/deb12" ] && ok "bad checksum: nothing unpacked" || { bad "checksum"; tail -n 10 "$W/out-install.txt"; }

# 9. a printer with the owner's own config changes (S1 owner): installs the stock config
KIND=s1-owner setup
inst install
grep -q 'SWITCHED' "$W/out-install.txt" && grep -q '^z_offset: -0.02$' "$R/server/tmp/home/gem/printer_data/config_new/printer.cfg" &&
    [ -f "$R/server/tmp/home/gem/printer_data/config_stock/printer_config.cfg" ] && ok "owner-edited config: stock config installed, his kept in config_stock" ||
    { bad "owner-edited config"; tail -n 15 "$W/out-install.txt"; }

# 10. S1 spare after a factory reset: the motor board shows the chip ID as USB name
export FAKE_MCU=3B0041000B51333236363838
KIND=s1 setup
unset FAKE_MCU
inst install BENCH=1
grep -q 'not the stock name' "$W/out-install.txt" && grep -q 'SWITCHED' "$W/out-install.txt" && [ -s "$R/server/infimech/backup/stm32-flash-before-install.bin" ] &&
    grep -q '^serial: /dev/serial/by-id/usb-Klipper_stm32f072xb_.*-if00$' "$R/server/tmp/home/gem/printer_data/config_new/printer_config.cfg" &&
    ok "factory firmware with chip-ID name: saved, flashed, serial set" || { bad "factory MCU name"; tail -n 20 "$W/out-install.txt"; }

# 11. time zone found on the internet (no TIMEZONE=)
setup
inst install
TZL=$R/server/tmp/etc/timezone
[ "$(cat "$TZL")" = Europe/Bucharest ] && grep -q 'found from this network' "$W/out-install.txt" && ! grep -q '^TIME ZONE:' "$W/out-install.txt" &&
    ok "time zone looked up on the internet and set" || { bad "time zone look-up"; grep -i 'time zone' "$W/out-install.txt"; }

# 12. no internet: UTC, and the owner is asked at the end of install and verify
setup
inst install FAKE_TZ=none
[ "$(cat "$TZL")" = Etc/UTC ] && grep -q '^TIME ZONE: the printer could not look up' "$W/out-install.txt" &&
    ok "no internet: UTC and a request at the end of install" || { bad "no-internet time zone"; grep -i 'time zone' "$W/out-install.txt"; }
power_cycle
echo "2026-11-30 10:00:00 klippy: new (v0.14 firmware on USB)" > "$R/server/tmp/home/gem/printer_data/logs/boot_select.log"
inst verify
grep -q '^DONE' "$W/out-verify.txt" && grep -q '^TIME ZONE:' "$W/out-verify.txt" && ok "verify passes and repeats the request" || { bad "request after verify"; tail -n 8 "$W/out-verify.txt"; }
ARG=Mars/Olympus inst timezone
grep -q "unknown time zone 'Mars/Olympus'" "$W/out-timezone.txt" && [ "$(cat "$TZL")" = Etc/UTC ] && ok "timezone: unknown name refused" || bad "unknown zone"
ARG=Europe/Bucharest inst timezone
[ "$(cat "$TZL")" = Europe/Bucharest ] && grep -q 'was Etc/UTC' "$W/out-timezone.txt" && ok "timezone: set after the install" || { bad "timezone command"; cat "$W/out-timezone.txt"; }
ARG=auto inst timezone FAKE_TZ=none
grep -q 'could not be looked up' "$W/out-timezone.txt" && [ "$(cat "$TZL")" = Europe/Bucharest ] && ok "timezone auto, offline: refused, zone kept" || bad "timezone auto offline"
ARG=auto inst timezone FAKE_TZ=Europe/Berlin
[ "$(cat "$TZL")" = Europe/Berlin ] && grep -q 'looked up via ipinfo.io: Europe/Berlin' "$W/out-timezone.txt" && ok "timezone auto: looked up and set" || { bad "timezone auto"; cat "$W/out-timezone.txt"; }
unset ARG
inst verify
grep -q '^DONE' "$W/out-verify.txt" && ! grep -q '^TIME ZONE:' "$W/out-verify.txt" && ok "request gone once the zone is set" || bad "request still shown after setting the zone"

# 13. a garbage answer from the service: UTC, nothing broken
setup
inst install 'FAKE_TZ={"title":"Rate limit exceeded"}'
[ "$(cat "$TZL")" = Etc/UTC ] && grep -q 'SWITCHED' "$W/out-install.txt" && ok "garbage answer: UTC, install goes on" || bad "garbage answer"

# 14. a camera plugged in: set up at verify; CAMERA=0 skips it
for cam in on off; do
    setup
    : > "$R/dev/video0"
    if [ $cam = on ]; then inst install TIMEZONE=Etc/UTC; else inst install TIMEZONE=Etc/UTC CAMERA=0; fi
    power_cycle
    echo "2026-11-30 10:00:00 klippy: new (v0.14 firmware on USB)" > "$R/server/tmp/home/gem/printer_data/logs/boot_select.log"
    if [ $cam = on ]; then inst verify; else inst verify CAMERA=0; fi
    if [ $cam = on ]; then
        grep -q '^DONE' "$W/out-verify.txt" && grep -q '(test) would run: /home/gem/infimech/camera.sh apply' "$W/out-verify.txt" && ok "camera plugged in: set up at verify" || { bad "camera on"; tail -n 12 "$W/out-verify.txt"; }
    else
        grep -q '^DONE' "$W/out-verify.txt" && grep -q 'camera: skipped (CAMERA=0)' "$W/out-verify.txt" && ok "CAMERA=0: camera skipped" || { bad "CAMERA=0"; tail -n 12 "$W/out-verify.txt"; }
    fi
done

# 15. a newer bundle after a rollback: install stops, newimage, fresh unpack
setup
inst install TIMEZONE=Etc/UTC
power_cycle; echo "2026-11-30 10:00:00 klippy: new (v0.14 firmware on USB)" > "$R/server/tmp/home/gem/printer_data/logs/boot_select.log"
inst verify; inst rollback
echo mine > "$R/server/deb12/home/gem/printer_data/config/my_edit.cfg"   # a change made while converted
sum2=$(FAKE_IMAGE_NAME=infimech-deb12-test2 sh "$HERE/make_fake_image.sh" "$REPO" "$IN/image/infimech-deb12-test2.tar.gz")
echo "$sum2  infimech-deb12-test2.tar.gz" > "$IN/image/infimech-deb12-test2.tar.gz.sha256"
sed -i -e "s/^IMAGE_NAME=.*/IMAGE_NAME=infimech-deb12-test2.tar.gz/" -e "s/^IMAGE_SHA256=.*/IMAGE_SHA256=$sum2/" "$IN/data/release.conf"
inst install
grep -q 'Nothing was changed. Choose one' "$W/out-install.txt" && [ ! -e "$R/server/tmp/.switched-by-installer" ] && ok "newer bundle after rollback: install stops and offers newimage / REUSE=1" || { bad "install with another kept image"; tail -n 8 "$W/out-install.txt"; }
mkdir -p "$R/server/deb12/dev/bus/usb"   # mounts that followed the folder (no power-on since the swap)
inst newimage
grep -q 'unmounting what is still mounted below' "$W/out-newimage.txt" && [ ! -d "$R/server/deb12.old-infimech-deb12-test/dev/bus" ] && ok "newimage unmounts what followed the folder before moving it" || { bad "newimage mounts"; cat "$W/out-newimage.txt"; }
[ -f "$R/server/deb12.old-infimech-deb12-test/home/gem/printer_data/config/my_edit.cfg" ] && [ ! -e "$R/server/deb12" ] && grep -q 'deb12.old-infimech-deb12-test' "$W/out-newimage.txt" && ok "newimage: kept system moved aside with its changes" || { bad "newimage move"; cat "$W/out-newimage.txt"; }
inst install
grep -q 'image: infimech-deb12-test2' "$R/server/tmp/.infimech-image" 2>/dev/null && [ -f "$R/server/tmp/.switched-by-installer" ] && [ -f "$R/server/tmp/updatestm32" ] && [ -f "$R/server/tmp/home/gem/printer_data/config_new/printer.cfg" ] && ok "install after newimage: new image unpacked, carried over, config written, switched" || { bad "install after newimage"; tail -n 15 "$W/out-install.txt"; }
power_cycle; echo "2026-11-30 10:00:00 klippy: new (v0.14 firmware on USB)" > "$R/server/tmp/home/gem/printer_data/logs/boot_select.log"
inst verify
grep -q '^DONE' "$W/out-verify.txt" && grep -q '70. options' "$W/out-verify.txt" && grep -q 'camera: none plugged in' "$W/out-verify.txt" && ok "verify after newimage: options (stage 70) ran again" || { bad "verify after newimage"; tail -n 12 "$W/out-verify.txt"; }
inst newimage
grep -q 'Roll back first' "$W/out-newimage.txt" && ok "newimage refused while the new system runs" || bad "newimage while switched"
inst rollback; inst newimage
grep -q 'already from infimech-deb12-test2 - nothing to do' "$W/out-newimage.txt" && ok "newimage: same image, nothing to do" || { bad "newimage same image"; cat "$W/out-newimage.txt"; }
DELETE_OLD=1 FORCE=1 inst newimage DELETE_OLD=1 FORCE=1
[ ! -e "$R/server/deb12" ] && ! ls -d "$R"/server/deb12.old-infimech-deb12-test2* > /dev/null 2>&1 && ok "newimage DELETE_OLD=1: kept system deleted" || { bad "newimage delete"; cat "$W/out-newimage.txt"; }

# 16. vendor config: stock first line PASS; changed or unknown one WARN (own risk), install still possible
setup
inst check
grep -q '^PASS  vendor-config' "$W/out-check.txt" && ok "check: stock vendor config is a PASS" || { bad "check stock vendor config"; grep vendor-config "$W/out-check.txt"; }
sed -i '1s/.*/#MY-OWN-CONFIG/' "$G/printer_data/config/printer_config.cfg"
inst check
grep -q '^WARN  vendor-config.*#MY-OWN-CONFIG.*own risk' "$W/out-check.txt" && grep -q 'READY, with warnings' "$W/out-check.txt" && ok "check: unknown vendor config is a WARN (own risk), still ready" || { bad "check unknown vendor config"; grep -E 'vendor-config|READY|NOT' "$W/out-check.txt"; }

# no run may hit a command or option that Tina's BusyBox lacks
if grep -E "applet not found|: not found|invalid option|unrecognized option" "$W.all-out.txt" > "$W.missing.txt"; then
    bad "commands or options missing on Tina:"; sort -u "$W.missing.txt" | head -n 10
else ok "no missing commands or options in any run (Tina's applet list)"; fi

echo; echo "passed $NPASS, failed $NFAIL"
[ $NFAIL = 0 ]
