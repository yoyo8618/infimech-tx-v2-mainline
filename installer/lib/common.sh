# Shared helpers for the installer stages. Sourced, BusyBox sh compatible.
#
# R      root prefix (empty on the printer; a fake Tina tree in tests)
# INST   the installer folder
# S      /server, L the running Debian system, N the staging folder
R=${INFIMECH_ROOT:-}
S=$R/server
L=$S/tmp
N=$S/deb12
STATE_DIR=$S/infimech
STATE=$STATE_DIR/state
G=/home/gem

. "$INST/data/supported.conf"

ts() { date -u '+%H:%M:%SZ'; }   # UTC: Tina's clock runs on China time
say() { echo; echo "$(ts) ===== $*"; }
note() { echo "      $*"; }

NPASS=0; NWARN=0; NFAIL=0
pass() { NPASS=$((NPASS + 1)); printf 'PASS  %-14s %s\n' "$1" "$2"; }
warn() { NWARN=$((NWARN + 1)); printf 'WARN  %-14s %s\n' "$1" "$2"; }
fail() { NFAIL=$((NFAIL + 1)); printf 'FAIL  %-14s %s\n' "$1" "$2"; }
info() { printf 'INFO  %-14s %s\n' "$1" "$2"; }

md5() { [ -f "$1" ] && md5sum "$1" 2>/dev/null | cut -c1-32; }

# hide chip IDs in USB names, and IPv4 addresses
mask() {
    sed -e 's/\(stm32f072xb_\)[0-9A-Fa-f]\{8,\}/\1<CHIP_ID>/g' \
        -e 's/\([0-9]\{1,3\}\.\)\{3\}[0-9]\{1,3\}/<IP>/g'
}

# a command inside the running (old) Debian system; tests replace it
inold() {
    if [ -n "${INFIMECH_INOLD:-}" ]; then "$INFIMECH_INOLD" "$@"
    else chroot "$L" "$@"; fi
}

# field N (1-based) of a "|" list entry
field() { echo "$1" | cut -d'|' -f"$2"; }

# entry of list $1 whose field $2 equals $3 (first match)
lookup() {
    echo "$1" | while IFS= read -r e; do
        [ "$(field "$e" "$2")" = "$3" ] && { echo "$e"; break; }
    done
}

# device name of a partition by its name on the kernel command line
part_dev() {
    tr ' ' '\n' < "$R/proc/cmdline" | sed -n 's/^partitions=//p' | tr ':' '\n' |
        while IFS=@ read -r name dev; do [ "$name" = "$1" ] && { echo "$dev"; break; }; done
}

state_get() { grep "^$1=" "$STATE" 2>/dev/null | tail -n 1 | cut -d= -f2-; }
state_set() { mkdir -p "$STATE_DIR" && echo "$1=$2 $(date -u '+%F %TZ')" >> "$STATE"; }   # UTC, like the output

# ---- used by the install stages ------------------------------------------
LOGDIR=$STATE_DIR/logs
BACKUP=$STATE_DIR/backup
IMGDIR=$STATE_DIR/image
OLD=$S/tmp_stock
PD=$G/printer_data
GPIO=$R/sys/class/gpio
BYID=$R/dev/serial/by-id
BOOT0=228
RESET=142
FWNAME=klipper-v0.14.0-stm32f072-mainboard.bin

die() { echo "$(ts) ERROR: $*"; echo "$(ts) The install stopped here. Run the same command again after fixing it, or send this output."; exit 1; }
# ---- time zone -------------------------------------------------------------
TZ_SERVICE=https://ipinfo.io/timezone
tz_ok() {      # <system root> <zone>: a real zone name in that system?
    case "$2" in ''|/*|*..*|*' '*) return 1 ;; esac
    echo "$2" | grep -Eq '^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$' || return 1
    [ -f "$1/usr/share/zoneinfo/$2" ]
}
tz_set() {     # <system root> <zone>
    ln -sf "/usr/share/zoneinfo/$2" "$1/etc/localtime" && echo "$2" > "$1/etc/timezone"
}
tz_lookup() {  # prints the zone of this network's internet address, or nothing
    inold curl -fsS --max-time 10 -H 'Accept: text/plain' "$TZ_SERVICE" < /dev/null 2>/dev/null |
        head -n 1 | tr -d '\r ' | cut -c1-60
}
tz_ask() {     # the request to the owner when the zone could not be found
    echo "TIME ZONE: the printer could not look up its time zone (no internet, or no"
    echo "answer from ipinfo.io), so it is set to UTC. Set yours, then power-cycle:"
    echo "  ssh root@<PRINTER_IP> \"sh /server/infimech/installer/install.sh timezone Region/City\""
    echo "  (or \"... timezone auto\" to try the look-up again once the printer is online)"
    echo "  (examples: Europe/Berlin, Europe/Moscow, America/New_York; list: zone names"
    echo "  under /usr/share/zoneinfo in the new system)"
}

done_stage() { state_set "$1" "done"; echo "$(ts) stage $1 done"; }
is_done() { [ "$(state_get "$1" | cut -d' ' -f1)" = "done" ]; }

# a command inside the new system in /server/deb12 (its /proc, /sys, /dev mounted)
mount_new() {
    [ -n "${INFIMECH_INNEW:-}" ] && return 0
    for m in proc sys dev dev/pts; do
        grep -q " $N/$m " /proc/mounts && continue
        mkdir -p "$N/$m" && mount --bind "/$m" "$N/$m" || { umount_new; die "mounting /$m into $N failed"; }
    done
}
umount_new() {
    [ -n "${INFIMECH_INNEW:-}" ] && return 0
    for m in dev/pts dev sys proc; do umount "$N/$m" 2>/dev/null; done
    ! grep -q " $N/" /proc/mounts
}
# /dev, /proc, /sys of a system under /server: Tina's go.sh bind-mounts them
# into /server/tmp at boot. A mount stays with its folder when the folder is
# renamed, so after a swap of the systems the one now at /server/tmp has none
# until the next power-on, and its dfu-util sees no USB device. (Found on S1 A,
# 2026-11-30.) Tests (R set): the folder dev/bus/usb stands for the mount.
sys_mounted() {   # <root>
    if [ -n "$R" ]; then [ -d "$1/dev/bus/usb" ]; else grep -q " $1/dev " /proc/mounts; fi
}
mount_sys() {     # <root>
    if [ -n "$R" ]; then mkdir -p "$1/dev/bus/usb"; return 0; fi
    for m in proc sys dev dev/pts; do
        grep -q " $1/$m " /proc/mounts && continue
        mkdir -p "$1/$m" && mount --bind "/$m" "$1/$m" || return 1
    done
}
mounts_under() {  # <folder>: mount points below it (go.sh's bind mounts follow a renamed folder)
    if [ -n "$R" ]; then [ -d "$1/dev/bus/usb" ] && echo "$1/dev"; return 0; fi
    awk -v p="$1/" 'index($2, p) == 1 {print $2}' /proc/mounts
}
umount_all_under() {  # <folder>: unmount everything below it, deepest first; fails if any stay
    if [ -n "$R" ]; then rm -rf "$1/dev/bus"; return 0; fi
    for m in $(mounts_under "$1" | sort -r); do umount "$m" 2>/dev/null || umount -l "$m" 2>/dev/null; done
    [ -z "$(mounts_under "$1")" ]
}
umount_sys() {    # <root>
    if [ -n "$R" ]; then rm -rf "$1/dev/bus"; return 0; fi
    for m in dev/pts dev sys proc; do umount "$1/$m" 2>/dev/null; done
}
innew() {
    if [ -n "${INFIMECH_INNEW:-}" ]; then "$INFIMECH_INNEW" "$@"
    else chroot "$N" "$@"; fi
}

# processes whose command line contains $1 (and whose root is $2, if given)
pids_of() {
    for d in $R/proc/[0-9]*; do
        c=$(tr '\0' ' ' 2>/dev/null < "$d/cmdline") || continue
        case "$c" in *"$1"*) ;; *) continue ;; esac
        [ -n "${2:-}" ] && [ "$(readlink "$d/root" 2>/dev/null)" != "$2" ] && continue
        echo "${d##*/}"
    done
}
stop_pids() {   # <what> <pids...>
    what=$1; shift
    [ -n "$*" ] || { note "$what: not running"; return 0; }
    kill "$@" 2>/dev/null
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        alive=
        for p in "$@"; do [ -d "$R/proc/$p" ] && alive="$alive $p"; done
        [ -z "$alive" ] && { note "$what: stopped"; return 0; }
        sleep 1
    done
    kill -9 $alive 2>/dev/null; sleep 1
    note "$what: stopped (forced)"
}

print_state() {   # through the running Moonraker
    inold /usr/bin/python3 -c '
import json, urllib.request
try:
    r = urllib.request.urlopen("http://127.0.0.1:7125/printer/objects/query?print_stats=state", timeout=5)
    print(json.load(r)["result"]["status"]["print_stats"]["state"])
except Exception:
    print("unknown")' < /dev/null 2>/dev/null
}
require_idle() {
    st=$(print_state)
    case "$st" in
        printing|paused) die "the printer is $st - run the install when it is idle" ;;
        unknown) [ "${ALLOW_UNKNOWN_STATE:-}" = 1 ] || note "print state unknown (Moonraker not answering) - going on" ;;
    esac
}

# sha256 of a file, with whatever this Tina has
sha256() {
    if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -c1-64
    elif busybox sha256sum "$1" > /dev/null 2>&1; then busybox sha256sum "$1" | cut -c1-64
    else echo none; fi
}
