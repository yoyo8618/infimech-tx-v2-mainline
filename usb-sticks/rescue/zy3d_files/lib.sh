# lib.sh - shared part of the Infimech TX / Flying Bear S1 rescue sticks.
# Sourced by zy3d_files/debug.sh, which Tina's /etc/udev/repair.sh sources
# after its md5 check, as root, with Tina's / already read-write.
# Rules every stick follows:
#   - disable itself first (udev replays plug-in events at every boot);
#   - write a report to the stick; hide addresses, names, keys, serials;
#   - put Tina's / back to read-only and end repair.sh with exit, so the
#     vendor install step never runs (no copy, no partition write, no reboot).

S=${STICK_TEST:-/mnt}              # STICK_TEST: only for tests off the printer
T=${STICK_TINA:-/server}           # Tina's data partition
D=$T/tmp                           # the Debian 12 system
L=$D/home/gem/printer_data/logs
FB=/dev/fb0
BL_GPIO=/sys/class/gpio/gpio232/value
STOPPED_UI=""

# 1. disable: rename the folder, so it runs once
stick_start() {                    # $1 = report name, e.g. backup
    Z=$S/zy3d_files.done
    mv "$S/zy3d_files" "$Z" 2>/dev/null
    sync
    R=$S/${1}_report.txt
    local n=1
    while [ -e "$R" ]; do n=$((n + 1)); R=$S/${1}_report_$n.txt; done
    : > "$R"
}

log() { echo "[$(cut -d' ' -f1 /proc/uptime) s] $*" >> "$R"; }

mask() {
  sed -E -e 's/((psk|PSK|password|passwd|pass)"?[ ]*[=:][ ]*).*/\1<HIDDEN>/' \
         -e 's/((ssid|SSID)"?[ ]*:[ ]*).*/\1<HIDDEN>/' \
         -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/<IP>/g' \
         -e 's/([0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}/<MAC>/g' \
         -e 's/(ssid=).*/\1<HIDDEN>/' \
         -e 's/("[a-z_]*ssid"[ ]*:[ ]*)"[^"]*"/\1"<HIDDEN>"/g' \
         -e 's/((SSID|api_?key|token)[^,;]{0,3}[ =:'"'"'"]+)[^ ,;'"'"'"]+/\1<HIDDEN>/g' \
         -e 's#(serial/by-id/)[^ ,;"'"'"']+#\1<SERIAL>#g' \
         -e 's/(usb-Klipper_[a-z0-9]+_)[0-9A-Fa-f]+/\1<SERIAL>/g' \
         -e 's/(serial[ =:]+)[0-9A-Fa-f]{8,}/\1<SERIAL>/g'
}

# print state from Moonraker (through the Debian system); prints printing,
# paused, standby, complete, ... or "unknown" when Moonraker does not answer
print_state() {
    local j
    j=$(chroot $D curl -s -m 3 'http://127.0.0.1:7125/printer/objects/query?print_stats=state' 2>/dev/null)
    echo "$j" | sed -nE 's/.*"state": *"([a-z]+)".*/\1/p' | grep . || echo unknown
}
busy_printing() { case "$(print_state)" in printing|paused) return 0;; esac; return 1; }

# 2. screen messages (pictures made for this display: zy3d_files/pics/*.raw)
ui_pids() {
    local p c
    for p in /proc/[0-9]*; do
        c=$(cat $p/comm 2>/dev/null)
        [ "$c" = "$1" ] && echo "${p#/proc/}"
    done
}
screen_take() {                    # freeze HelixScreen so it cannot draw over us
    [ -c "$FB" ] && [ -d "$Z/pics" ] || return 0
    [ -n "$(ui_pids FdmPrinter)" ] && { log "screen: stock screen running, no pictures"; return 0; }
    STOPPED_UI=$(ui_pids helix-screen | tr '\n' ' ')
    [ -n "$STOPPED_UI" ] && kill -STOP $STOPPED_UI 2>/dev/null
    echo 0 > /sys/class/graphics/fb0/blank 2>/dev/null
    echo 1 > "$BL_GPIO" 2>/dev/null
    for b in /sys/class/backlight/*/brightness; do
        [ -w "$b" ] && cat "${b%brightness}max_brightness" > "$b" 2>/dev/null
    done
    SCREEN=1
}
# the display memory holds two screens (480x544); the picture goes into both,
# so it shows whichever half is on the panel
screen_show() { [ "${SCREEN:-0}" = 1 ] && [ -f "$Z/pics/$1.raw" ] && cat "$Z/pics/$1.raw" "$Z/pics/$1.raw" > "$FB" 2>/dev/null; return 0; }
screen_give_back() {               # $1 = seconds to leave the last picture up
    [ "${SCREEN:-0}" = 1 ] || return 0
    sleep "${1:-15}"
    if [ -n "$STOPPED_UI" ]; then
        # continue, then stop it cleanly: the launcher starts it again and it
        # redraws the whole screen
        kill -CONT $STOPPED_UI 2>/dev/null
        kill -TERM $STOPPED_UI 2>/dev/null
    fi
}

# archive DEST NAME DIR ENTRY... : tar of the entries that exist, logged.
# Tina's BusyBox tar has no -z; gzip, if present, compresses through a pipe.
archive() {
    local dest=$1 name=$2 dir=$3; shift 3
    local have="" e f
    for e in "$@"; do [ -e "$dir/$e" ] && have="$have $e"; done
    [ -n "$have" ] || { log "$name: nothing found in $dir"; return 0; }
    if gzip -c < /dev/null > /dev/null 2>&1; then
        f=$dest/$name.tar.gz
        tar -cf - -C "$dir" $have 2>>"$R" | gzip -c > "$f"
        gzip -t "$f" 2>/dev/null || { log "$name: gzip FAILED"; rm -f "$f"; f=""; }
    else
        f=""
    fi
    if [ -z "$f" ]; then
        f=$dest/$name.tar
        tar -cf "$f" -C "$dir" $have 2>>"$R" || { log "$name: FAILED"; return 1; }
    fi
    log "$(basename "$f"): $(wc -c < "$f") bytes, md5 $(md5sum "$f" | cut -d' ' -f1) ($dir:$have)"
}
newdir() {   # newdir BASE -> prints BASE, BASE_2, ... (first that does not exist), created
    local b=$1 d=$1 n=1
    while [ -e "$d" ]; do n=$((n + 1)); d=${b}_$n; done
    mkdir -p "$d" && echo "$d"
}

# 3. finish: the report is complete and on the stick BEFORE the "done"
# picture tells the owner to remove it; then / read-only, then the screen
# is handed back, then repair.sh ends.
stick_end() {                      # $1 = picture to show at the end (optional)
    [ "${SCREEN:-0}" = 1 ] && [ -n "$STOPPED_UI" ] &&
        log "screen: HelixScreen is restarted 15 s after the last picture"
    log "done"
    sync
    [ -n "$STICK_TEST" ] || mount -o ro,remount / 2>/dev/null
    sync
    [ -n "$1" ] && screen_show "$1"
    screen_give_back 15
    exit 0
}
