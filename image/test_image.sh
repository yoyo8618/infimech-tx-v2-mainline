#!/bin/bash
# Tests the built image on the PC (ARM emulator), after build_image.sh:
#   sudo bash image/test_image.sh [--work /srv/tx/img]
# 1. builds a mainline config from a stock-like TX and S1 config with the
#    installer's make_config.py (as the installer will on a printer)
# 2. runs Klipper's offline test print with it
# 3. starts Klipper and Moonraker together and asks Moonraker what it sees
# Changes nothing in the image except /tmp (emptied at the end).
set -uo pipefail
REPO=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
T=/srv/tx/img
[ "${1:-}" = --work ] && T=$2
G=/home/gem
PIDS=
LOGS=$(dirname "$T")/test-logs
ts() { date -u '+%H:%M:%SZ'; }
say() { echo; echo "$(ts) ===== $*"; }
die() { echo "$(ts) ERROR: $*"; exit 1; }
in_t() { chroot "$T" "$@"; }
cleanup() {
    for p in $PIDS; do kill "$p" 2>/dev/null; done; sleep 2
    for p in $PIDS; do kill -9 "$p" 2>/dev/null; done
    rm -rf "$T"/tmp/* "$T$G/printer_data/comms/klippy.sock"
    cp -a "$T/etc/resolv.conf.image" "$T/etc/resolv.conf" 2>/dev/null && rm -f "$T/etc/resolv.conf.image"
    for m in dev/pts dev sys proc; do umount "$T/$m" 2>/dev/null; done
}
[ "$(id -u)" = 0 ] || die "run with sudo"
[ -f "$T/.infimech-image" ] || die "no built image in $T (run build_image.sh first)"
grep -q " $T/" /proc/mounts && die "something is mounted in $T"
mount -t proc proc "$T/proc" && mount --bind /sys "$T/sys" && mount --bind /dev "$T/dev" \
    && mount --bind /dev/pts "$T/dev/pts" || { cleanup; die "mounting failed"; }
trap cleanup EXIT
cp -a "$T/etc/resolv.conf" "$T/etc/resolv.conf.image"; cp -L /etc/resolv.conf "$T/etc/resolv.conf"
cat "$T/.infimech-image"

FAILED=0
for kind in tx s1-126; do
    # the S1 reference is not published; without it there is no S1 conversion test
    if [ $kind = s1-126 ] && [ ! -f "$REPO/steps/files/vendor_expected/expected_printer_config-s1-v1.0.24.txt" ]; then
        echo "skipped: config from a stock-like $kind config (no S1 reference in this copy)"; continue
    fi
    say "config from a stock-like $kind config"
    rm -rf "$T/tmp/fake" "$T/tmp/cfg" "$T/tmp/tpl"
    python3 "$REPO/installer/tests/make_fake_tina.py" "$T/tmp/fake" "$kind" > /dev/null || die "fake config failed"
    mkdir -p "$T/tmp/tpl" && cp "$T$G"/infimech/files/config/*.cfg "$REPO"/steps/files/vendor_expected/*.txt "$T/tmp/tpl/"
    in_t $G/klippy-env/bin/python $G/infimech/files/make_config.py --home $G \
        --old /tmp/fake/server/tmp/home/gem/printer_data/config --templates /tmp/tpl --out /tmp/cfg --diff /tmp/cfg.diff \
        || { cat "$T/tmp/cfg.diff" 2>/dev/null | head -n 40; echo "FAILED: make_config ($kind)"; FAILED=1; continue; }
    # the STM32 gets its new USB name when it is flashed; any name works offline
    sed -i 's#^serial:.*stm32f072xb.*#serial: /dev/serial/by-id/usb-Klipper_stm32f072xb_TEST-if00#' "$T/tmp/cfg/printer_config.cfg"
    sed -i 's/^manage_thresholds: .*/manage_thresholds: off/' "$T/tmp/cfg/infimech.cfg"
    # In batch mode the probe "touches" at stepper_z position_min, so the wipe
    # moves would go below it ("Move out of range"); step 3 uses z_offset -1 in
    # its test copy for the same reason. (Only the test copy.)
    sed -i 's/^z_offset: .*/z_offset: -1/' "$T/tmp/cfg/printer.cfg"
    # on a printer these two are links to the image's own files; the fake config only has placeholders
    ln -sfn $G/fluidd-config/client.cfg "$T/tmp/cfg/fluidd.cfg"
    ln -sfn $G/moonraker-timelapse/klipper_macro/timelapse.cfg "$T/tmp/cfg/timelapse.cfg"
    rm -f "$T/tmp/check.log" "$T/tmp/check.out"*
    in_t sh -c "cd /tmp && $G/klippy-env/bin/python $G/klipper-new/klippy/klippy.py /tmp/cfg/printer.cfg \
        -i $G/infimech/files/check_print_start.gcode -o /tmp/check.out \
        -d $G/infimech/firmware/klipper-v0.14.0-stm32f072-mainboard.dict \
        -d rpi=$G/klipper-host/klipper.dict -l /tmp/check.log > /dev/null 2>&1"
    rc=$?
    L=$T/tmp/check.log
    echo "offline print ($kind): exit $rc, unknown commands $(grep -c 'Unknown command' "$L"), adaptive mesh $(grep -c '^Adapted probe count' "$L"), finished $(grep -c '^Exiting (print time' "$L")"
    mkdir -p "$LOGS" && cp "$L" "$LOGS/check-$kind.log"
    if [ $rc != 0 ] || ! grep -q '^Exiting (print time' "$L"; then
        echo "--- last lines of the Klipper log ($LOGS/check-$kind.log):"
        grep -vE 'device-tree|dmi/id|git config|^Stats ' "$L" | tail -n 30
        FAILED=1
    fi
done

say "Klipper and Moonraker together (no printer attached)"
rm -rf "$T/tmp/mtest"; mkdir -p "$T/tmp/mtest/logs" "$T/tmp/mtest/gcodes" "$T/tmp/mtest/comms" "$T/tmp/mtest/database"
cp -a "$T/tmp/cfg" "$T/tmp/mtest/config"
cp "$T$G/infimech/clean/moonraker.conf" "$T$G/infimech/clean/infimech_moonraker.conf" "$T/tmp/mtest/config/"
sed -i "s#/home/gem/printer_data/comms/klippy.sock#/tmp/mtest/comms/klippy.sock#" "$T/tmp/mtest/config/moonraker.conf"
cp "$T$G/printer_data/moonraker.asvc" "$T/tmp/mtest/"
chroot "$T" sh -c "cd $G/klipper-new && exec $G/klippy-env/bin/python klippy/klippy.py /tmp/mtest/config/printer.cfg -I /tmp/printer -a /tmp/mtest/comms/klippy.sock -l /tmp/mtest/logs/klippy.log" > /dev/null 2>&1 &
PIDS="$!"
chroot "$T" sh -c "export PATH=/usr/local/sbin:/usr/local/bin:\$PATH; cd $G/moonraker && exec $G/moonraker-env/bin/python moonraker/moonraker.py -d /tmp/mtest" > /dev/null 2>&1 &
PIDS="$PIDS $!"
up=
for i in $(seq 1 90); do
    curl -s -m 2 http://127.0.0.1:7125/server/info 2>/dev/null | grep -q '"klippy_connected": *true' && up=1 && break
    sleep 2
done
if [ -n "$up" ]; then
    python3 - <<'EOF'
import json, urllib.request
def get(p):
    try:
        return json.load(urllib.request.urlopen("http://127.0.0.1:7125" + p, timeout=60))["result"]
    except Exception as e:
        return {"error": str(e)}
i = get("/server/info")
print("moonraker:", i.get("moonraker_version"), " klippy connected:", i.get("klippy_connected"), " state:", i.get("klippy_state"))
print("failed components:", i.get("failed_components"), " warnings:", i.get("warnings"))
p = get("/printer/info")
print("klipper:", p.get("software_version"))
import time
for _ in range(45):   # Moonraker checks the git repos a few seconds after start
    u = get("/machine/update/status")
    vi = u.get("version_info") or {}
    if vi and all(v.get("version") not in (None, "?") for k, v in vi.items() if k not in ("system", "klipper")):
        break
    time.sleep(2)
for name, v in (u.get("version_info") or {}).items():
    if name != "system":
        print("  update entry %s: version %s, valid %s, dirty %s" % (name, v.get("version"), v.get("is_valid"), v.get("is_dirty")))
EOF
else
    echo "FAILED: Klipper/Moonraker did not connect within 3 minutes"
    tail -n 15 "$T/tmp/mtest/logs/moonraker.log" 2>/dev/null; tail -n 15 "$T/tmp/mtest/logs/klippy.log" 2>/dev/null
    FAILED=1
fi
cp "$T/tmp/mtest/logs/moonraker.log" "$LOGS/moonraker.log" 2>/dev/null
cp "$T/tmp/mtest/logs/klippy.log" "$LOGS/klippy-moonraker-test.log" 2>/dev/null
echo "--- moonraker.log: errors and the timelapse/klipper update entries"
grep -i -E 'error|exception|timelapse|git repo|update_manager' "$T/tmp/mtest/logs/moonraker.log" 2>/dev/null \
    | grep -v -i 'klippy.*not connected' | cut -c1-220 | head -n 30

say "camera programs (USB camera, installer stage 70)"
for c in "ustreamer --version" "v4l2-ctl --version"; do
    if v=$(in_t $c 2>&1 | head -n 1) && [ -n "$v" ]; then echo "ok: ${c%% *} $v"
    else echo "FAILED: ${c%% *} missing or does not start ($v)"; FAILED=1; fi
done

say "guide files and versions in the image"
same() {  # same <file in image> <file in repository> <name>
    if cmp -s "$T$1" "$REPO/$2"; then echo "ok: $3 is the repository's ($(md5sum < "$T$1" | cut -c1-8))"
    else echo "FAILED: $3 differs from $2"; FAILED=1; fi
}
same $G/infimech/screen/helix_run.sh steps/files/helix_run.sh "launcher helix_run.sh"
same $G/infimech/files/config/macros.cfg steps/files/config/macros.cfg "macros.cfg for new configs"
grep -q "in_job = printer.print_stats.state" "$T$G/infimech/files/config/macros.cfg" 2>/dev/null \
    && echo "ok: load/unload macros turn the heater off outside a print" \
    || { echo "FAILED: load/unload macros without the heater-off change"; FAILED=1; }
v=$(sed -n 's/.*"version" *: *"\([^"]*\)".*/\1/p' "$T$G/helixscreen/release_info.json" 2>/dev/null | head -n 1)
echo "HelixScreen in the image: ${v:-unknown}"
g=$(in_t dpkg-query -W -f='${Version}' libc6 2>/dev/null)
case "$g" in *+tx1) echo "ok: glibc $g (rebuilt)" ;; *) echo "FAILED: glibc $g is not the rebuilt one"; FAILED=1 ;; esac
s=$(in_t apt-cache policy libc6 2>/dev/null | sed -n 's/^ *Candidate: //p')
echo "apt's candidate for libc6: ${s:-?} (must be the installed one)"
[ "$s" = "$g" ] || { echo "FAILED: apt would change glibc"; FAILED=1; }

say "nothing from the build PC or the vendor in the image"
h=$(cat "$T/etc/hostname" 2>/dev/null)
[ "$h" = Octopus ] && echo "ok: /etc/hostname is Octopus" || { echo "FAILED: /etc/hostname is not Octopus"; FAILED=1; }
pc=$(hostname)
if [ -n "$pc" ] && [ "$pc" != Octopus ] && grep -rlswF "$pc" "$T/etc" "$T$G/infimech" "$T/.infimech-image" > /dev/null 2>&1; then
    echo "FAILED: this PC's name is in the image:"; grep -rlswF "$pc" "$T/etc" "$T$G/infimech" "$T/.infimech-image" | sed "s#^$T##"; FAILED=1
else echo "ok: this PC's name is not in /etc, infimech/ or the image notes"; fi
for k in "$T"/etc/ssh/ssh_host_*; do [ -e "$k" ] && { echo "FAILED: SSH host key in the image: ${k#$T}"; FAILED=1; }; done
[ -s "$T/etc/machine-id" ] && { echo "FAILED: /etc/machine-id is not empty"; FAILED=1; } || echo "ok: no SSH host keys, empty machine-id"
[ -e "$T$G/infimech/files/vendor_expected" ] && { echo "FAILED: vendor_expected/ is in the image"; FAILED=1; } || echo "ok: no vendor config copies in the image"

say "result"
[ $FAILED = 0 ] && echo "ALL TESTS PASSED" || { echo "SOME TESTS FAILED (see above)"; exit 1; }
