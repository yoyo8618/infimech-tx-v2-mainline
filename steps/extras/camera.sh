#!/bin/bash
# USB camera stream for Fluidd and timelapse: µStreamer on 127.0.0.1:8080,
# which nginx already serves as /webcam/. Runs inside the Debian 12 system
# (step 5); kept running by svc_loop.sh in the free tmux pane 0.0 of /run.sh,
# and controlled from Fluidd like Klipper and Moonraker ("camera").
# The camera goes into the USB-A port on the mainboard (next to the GL850G
# hub chip); the kernel's built-in uvcvideo driver makes it /dev/video0.
# Run from the folder with this file (cmd):
#   check (default, changes nothing):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s" < camera.sh > camera_check.txt 2>&1
#   install (installs ustreamer and v4l-utils if missing: from the .deb files
#   in $CAMERA_DEBS if set (the installer's bundle), otherwise with apt-get,
#   which needs internet):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- apply" < camera.sh > camera.txt 2>&1
#   status (stream, frame rate, CPU use, Klipper timing errors):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- status" < camera.sh > camera_status.txt 2>&1
#   set camera controls now and at every start (exposure, gain, mains
#   frequency ...; names from v4l2-ctl --list-ctrls; set in this order):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- set 'power_line_frequency=1 exposure_auto=1 exposure_auto_priority=0 exposure_absolute=300'" < camera.sh > camera_set.txt 2>&1
#   load (whole-system CPU with the camera on, with one viewer, and off;
#   about 90 s; close Fluidd's camera view first):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- load" < camera.sh > camera_load.txt 2>&1
#   size (picture size and frame rate of one profile; checked against what
#   the camera offers; restarts the camera):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- size wifi 800x600 10" < camera.sh > camera_size.txt 2>&1
#   profile (auto = LAN size on Ethernet, Wi-Fi size on Wi-Fi; or wifi / lan):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- profile auto" < camera.sh > camera_profile.txt 2>&1
#   undo (stops it and removes everything it added; keeps the two packages):
#     ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- undo" < camera.sh > camera_undo.txt 2>&1
# Settings after the install: printer_data/config/camera.conf, which Fluidd
# shows under Configuration (PROFILE, WIFI_/LAN_RESOLUTION and _FPS, FORMAT,
# DEVICE, CTRLS); after a change restart "camera" in Fluidd's services menu.
# cam.sh reads only these keys and checks each value (it runs as root, and
# the file can be edited from Fluidd), it never runs the file.
set -u
MODE=${1:-check}
R=${CAMERA_ROOT:-}                       # tests only: a fake root folder
G=/home/gem; I=$G/infimech; C=$I/camera; PD=$G/printer_data
MCONF=$PD/config/moonraker.conf; WCONF=$PD/config/infimech_camera.conf
CONF=$PD/config/camera.conf            # settings, editable in Fluidd
OLDCONF=$C/camera.conf                 # where camera.sh before 2026-11-30 evening kept them
ASVC=$PD/moonraker.asvc; SUPCONF=/etc/supervisord.conf; SUPCTL=/usr/local/bin/supervisorctl
RUN=/run.sh; DEV=/dev/video0; FLAGS=/run/infimech
SVC_CMD="sudo bash $I/svc/svc_loop.sh camera bash $C/cam.sh"
SVC_LINE="tmux send-keys -t my_session:0.0 '$SVC_CMD' C-m"
INCLUDE='[include infimech_camera.conf]'
CTRLS_HELP='# Camera controls set before every start, in this order (names and ranges:
# v4l2-ctl -d /dev/video0 --list-ctrls). Set them with "camera.sh set".
# Example: power_line_frequency=1 (50 Hz) exposure_auto=1 (manual)
# exposure_auto_priority=0 (keep the frame rate) exposure_absolute=300 (30 ms)'
SUPCTL_V2=7b3c99a74b2ca2bec82f3906dfffe5d9   # steps/files/supervisorctl version 2
# Two profiles. Wi-Fi: 640x480 at 10 fps (about 3 Mbit/s; at 1280x720 and
# 15 fps the printer's Wi-Fi driver alone used about a quarter of the CPU
# per viewer, journal 154/155). LAN (Ethernet): the camera's largest JPEG
# size at 15 fps. Which one is used is decided when the camera starts.
FORMAT=MJPEG; SIZES=; WIFI_RES=640x480; WIFI_FPS=10; LAN_RES=640x480; LAN_FPS=15
PROFILE=auto
P=0; W=0; F=0
pass() { echo "PASS  $*"; P=$((P + 1)); }
warn() { echo "WARN  $*"; W=$((W + 1)); }
fail() { echo "FAIL  $*"; F=$((F + 1)); }
info() { echo "      $*"; }
say()  { echo; echo "$(date -u +%H:%M:%SZ) === $*"; }
die()  { echo "ERROR: $*"; exit 1; }

print_state() {
    curl -s -m 3 'http://127.0.0.1:7125/printer/objects/query?print_stats' 2>/dev/null |
        sed -n 's/.*"state": *"\([a-z]*\)".*/\1/p'
}
# What the camera offers (v4l2-ctl): FORMAT, SIZES (its JPEG sizes), and the
# two profiles: Wi-Fi = 640x480 or the size nearest to it, LAN = the largest.
# µStreamer's format name must match the camera's: MJPEG for 'MJPG', JPEG
# for 'JPEG'; a name the camera does not offer makes the driver give YUYV.
pick_mode() {
    local fmts cc; fmts=$(v4l2-ctl -d "$R$DEV" --list-formats-ext 2>/dev/null)
    if echo "$fmts" | grep -q "'MJPG'"; then cc=MJPG; FORMAT=MJPEG
    elif echo "$fmts" | grep -q "'JPEG'"; then cc=JPEG; FORMAT=JPEG
    else cc=; fi
    if [ -n "$cc" ]; then
        # sizes of that format only (up to the next format's [n]: line)
        SIZES=$(echo "$fmts" | awk -v f="'$cc'" '/^[[:space:]]*\[[0-9]+\]:/{on=index($0,f)>0; next}
            on && /Size: Discrete/{print $3}' | awk '!s[$0]++' | tr '\n' ' ' | sed 's/ $//')
        [ -n "$SIZES" ] || SIZES=640x480
        WIFI_RES=$(nearest 640x480); LAN_RES=$(largest); WIFI_FPS=10; LAN_FPS=15
    else
        FORMAT=YUYV; SIZES=640x480; WIFI_RES=640x480; LAN_RES=640x480; WIFI_FPS=10; LAN_FPS=10   # the CPU encodes
    fi
}
pixels() { echo $(( ${1%x*} * ${1#*x} )); }
largest() { local r b=''; for r in $SIZES; do [ -z "$b" ] || [ "$(pixels "$r")" -gt "$(pixels "$b")" ] && b=$r; done; echo "$b"; }
nearest() { local r b='' d bd; for r in $SIZES; do d=$(( $(pixels "$r") - $(pixels "$1") )); d=${d#-}
    if [ -z "$b" ] || [ "$d" -lt "$bd" ]; then b=$r; bd=$d; fi; done; echo "$b"; }
has_size() { case " $SIZES " in *" $1 "*) return 0 ;; esac; return 1; }

# a value from camera.conf: only KEY=value lines, quotes removed
getv() { [ -f "$R$CONF" ] && sed -n "s/^$1=//p" "$R$CONF" | tail -n 1 | sed 's/^"\(.*\)"$/\1/'; }
setv() {   # KEY value: replace the line, or add it
    if grep -q "^$1=" "$R$CONF"; then sed -i "s|^$1=.*|$1=$2|" "$R$CONF"; else echo "$1=$2" >> "$R$CONF"; fi
}
default_route() { awk '$2 == "00000000" && $1 != "Iface" {print $1; exit}' /proc/net/route 2>/dev/null; }

check() {
    say "checks"
    grep -q '^12' "$R/etc/debian_version" 2>/dev/null && pass "Debian $(cat "$R/etc/debian_version")" ||
        fail "not the Debian 12 system (run it with chroot /server/tmp)"
    if [ -e "$R$DEV" ]; then pass "camera: $DEV"
    else fail "no $DEV - plug the camera into the USB-A port on the mainboard, power-cycle, check again"; fi
    if command -v ustreamer > /dev/null; then pass "ustreamer $(ustreamer --version 2>/dev/null)"
    elif [ -n "${CAMERA_DEBS:-}" ]; then info "ustreamer not installed yet (apply installs it from $CAMERA_DEBS)"
    else info "ustreamer not installed yet (apply installs it with v4l-utils; needs internet)"; fi
    # another program holding the camera (e.g. the vendor's snapshot tool)
    if [ -e "$R$DEV" ]; then
        local f who=
        for f in /proc/[0-9]*/fd/*; do
            case "$(readlink "$f" 2>/dev/null)" in "$R$DEV"|"$DEV"|*"$DEV") ;; *) continue ;; esac
            f=${f#/proc/}; f=${f%%/*}
            [ "$(cat "/proc/$f/comm" 2>/dev/null)" = ustreamer ] && continue
            grep -q 'ustreamer' "/proc/$f/cmdline" 2>/dev/null && continue
            who="$who $(cat "/proc/$f/comm" 2>/dev/null)($f)"
        done
        [ -z "$who" ] || fail "the camera is in use by another program:$who - stop it first (on a stock system: the vendor's snapshot tool)"
    fi
    if command -v v4l2-ctl > /dev/null && [ -e "$R$DEV" ]; then
        pick_mode
        if [ "$FORMAT" != YUYV ]; then pass "the camera sends JPEG ($FORMAT), no encoding on the CPU; sizes: $SIZES"
        else warn "the camera sends no JPEG: the CPU must encode (640x480 at 10 fps) - watch Klipper during prints"; fi
        info "profiles: Wi-Fi $WIFI_RES at $WIFI_FPS fps, LAN (Ethernet) $LAN_RES at $LAN_FPS fps; printer's network now: $(default_route || true)"
    fi
    if grep -q 'svc_loop.sh camera' "$R$RUN" 2>/dev/null; then info "/run.sh: camera already started there"
    elif grep -q 'send-keys -t my_session:0.0' "$R$RUN" 2>/dev/null; then fail "/run.sh: tmux pane 0.0 is already in use"
    elif grep -q 'tmux attach-session' "$R$RUN" 2>/dev/null && grep -q 'svc_loop.sh klipper ' "$R$RUN"; then pass "/run.sh: pane 0.0 free"
    else fail "/run.sh: not the expected layout (svc_loop.sh, tmux attach-session)"; fi
    if grep -q ustreamer "$R$SUPCTL" 2>/dev/null; then pass "supervisorctl knows the camera already"
    elif [ "$(md5sum < "$R$SUPCTL" 2>/dev/null | cut -c1-32)" = "$SUPCTL_V2" ]; then pass "supervisorctl version 2 (camera is added)"
    else fail "supervisorctl: unknown version ($R$SUPCTL)"; fi
    [ -f "$R$SUPCONF" ] && pass "$SUPCONF" || fail "$SUPCONF missing"
    [ -f "$R$MCONF" ] && pass "moonraker.conf" || fail "$MCONF missing"
    if grep -rqs '127.0.0.1:8080' "$R/etc/nginx/"; then pass "nginx: /webcam/ goes to 127.0.0.1:8080"
    else fail "nginx: no upstream on 127.0.0.1:8080"; fi
    # port 8080 (hex 1F90) listening, but not by ustreamer: something else has it
    if awk '$4 == "0A" && toupper($2) ~ /:1F90$/' /proc/net/tcp 2>/dev/null | grep -q . && ! pidof ustreamer > /dev/null 2>&1; then
        fail "port 8080 is already used by another program"
    fi
    st=$(print_state)
    case "$st" in printing|paused) fail "the printer is $st - run it when idle" ;; *) pass "printer ${st:-state unknown}" ;; esac
    echo; echo "PASS $P   WARN $W   FAIL $F"
}

write_conf_new() {   # a new camera.conf from the camera's capabilities
    cat > "$R$CONF" <<EOF
# USB camera (infimech camera.sh). Edit it here, then restart "camera" in
# Fluidd's services menu (or power-cycle the printer).
#
# PROFILE: auto = the LAN values when the printer is on Ethernet and the
# Wi-Fi values when it is on Wi-Fi (checked each time the camera starts);
# wifi or lan = always those values.
PROFILE=$PROFILE
# Wi-Fi: small. Sending video over the printer's Wi-Fi costs CPU: about 2 %
# at 640x480 and 10 fps, about a quarter at 1280x720 and 15 fps (measured).
WIFI_RESOLUTION=$WIFI_RES
WIFI_FPS=$WIFI_FPS
# Ethernet: the largest size this camera sends as JPEG.
LAN_RESOLUTION=$LAN_RES
LAN_FPS=$LAN_FPS
# Sizes this camera offers ($FORMAT): $SIZES
# FORMAT: MJPEG or JPEG = the camera's own JPEG frames, no work for the CPU
# (use the name v4l2-ctl shows); YUYV = the CPU encodes every frame.
FORMAT=$FORMAT
DEVICE=$DEV
$CTRLS_HELP
CTRLS="${KEEP_CTRLS:-}"
EOF
}

write_cam() {
    mkdir -p "$R$C" "$(dirname "$R$CONF")"
    if [ ! -f "$R$CONF" ]; then
        KEEP_CTRLS=
        if [ -f "$R$OLDCONF" ]; then
            # carry over the earlier camera.conf: its size becomes the Wi-Fi profile
            local o; o=$(sed -n 's/^RESOLUTION=//p' "$R$OLDCONF" | tail -n 1); [ -n "$o" ] && WIFI_RES=$o
            o=$(sed -n 's/^FPS=//p' "$R$OLDCONF" | tail -n 1); [ -n "$o" ] && WIFI_FPS=$o
            o=$(sed -n 's/^FORMAT=//p' "$R$OLDCONF" | tail -n 1); [ "$o" = JPEG ] && [ "$FORMAT" = MJPEG ] || { [ -n "$o" ] && FORMAT=$o; }
            KEEP_CTRLS=$(sed -n 's/^CTRLS=//p' "$R$OLDCONF" | tail -n 1 | sed 's/^"\(.*\)"$/\1/')
            write_conf_new
            mv "$R$OLDCONF" "$R$OLDCONF.moved"
            info "camera.conf moved to $CONF (Fluidd: Configuration); its size is now the Wi-Fi profile; old file kept as $OLDCONF.moved"
        else
            write_conf_new
        fi
    fi
    cat > "$R$C/cam.sh" <<'EOF'
#!/bin/bash
# Camera stream for Fluidd (infimech camera.sh), run by svc_loop.sh as
# "camera". Without a camera it waits and checks again.
# Settings: /home/gem/printer_data/config/camera.conf (editable in Fluidd).
# Only known keys are read and each value is checked: this runs as root.
# No --slowdown: Fluidd and timelapse take single pictures (snapshots),
# which µStreamer does not count as viewers, so it would stay at 1 fps.
CONF=/home/gem/printer_data/config/camera.conf
getv() { [ -f "$CONF" ] && sed -n "s/^$1=//p" "$CONF" | tail -n 1 | sed 's/^"\(.*\)"$/\1/'; }
ok() { echo "$2" | grep -Eqx "$1"; }
DEVICE=$(getv DEVICE); ok '/dev/video[0-9]+' "$DEVICE" || DEVICE=/dev/video0
FORMAT=$(getv FORMAT); ok 'MJPEG|JPEG|YUYV' "$FORMAT" || FORMAT=MJPEG
PROFILE=$(getv PROFILE); ok 'auto|wifi|lan' "$PROFILE" || PROFILE=auto
[ -e "$DEVICE" ] || { sleep 30; exit 0; }
net=
if [ "$PROFILE" = auto ]; then
    # the printer's network: the interface of the default route (Wi-Fi: wl...);
    # at power-on wait up to 30 s for it
    for _ in $(seq 30); do
        net=$(awk '$2 == "00000000" && $1 != "Iface" {print $1; exit}' /proc/net/route 2>/dev/null)
        [ -n "$net" ] && break; sleep 1
    done
    case "$net" in wl*|"") PROFILE=wifi ;; *) PROFILE=lan ;; esac
fi
if [ "$PROFILE" = lan ]; then RES=$(getv LAN_RESOLUTION); FPS=$(getv LAN_FPS)
else RES=$(getv WIFI_RESOLUTION); FPS=$(getv WIFI_FPS); fi
ok '[0-9]{2,4}x[0-9]{2,4}' "$RES" || { echo "camera.conf: bad size '$RES', using 640x480"; RES=640x480; }
ok '[1-9][0-9]?' "$FPS" || { echo "camera.conf: bad frame rate '$FPS', using 10"; FPS=10; }
for c in $(getv CTRLS); do
    if ok '[a-z_]+=-?[0-9]+' "$c"; then v4l2-ctl -d "$DEVICE" -c "$c" || echo "camera control $c not set"
    else echo "camera.conf: ignored control '$c'"; fi
done
echo "camera: profile $PROFILE${net:+ (network $net)}: $RES at $FPS fps, $FORMAT"
ENC=CPU; case "$FORMAT" in JPEG|MJPEG) ENC=HW ;; esac
exec ustreamer --device="$DEVICE" --host=127.0.0.1 --port=8080 \
    --format="$FORMAT" --encoder="$ENC" --resolution="$RES" --desired-fps="$FPS" \
    --persistent --drop-same-frames=30
EOF
    chmod 755 "$R$C/cam.sh"
}

loop_running() {  # svc_loop.sh camera already runs (an earlier apply)
    local f; for f in /proc/[0-9]*/cmdline; do
        tr '\0' ' ' < "$f" 2>/dev/null | grep -q 'svc_loop\.sh camera ' && return 0
    done; return 1
}

backup() { [ -e "$R$1.before-camera" ] || cp -a "$R$1" "$R$1.before-camera"; }

apply() {
    check
    [ $F -eq 0 ] || die "fix the FAIL lines first; nothing was changed"
    say "install"
    pk=
    command -v ustreamer > /dev/null || pk="$pk ustreamer"
    command -v v4l2-ctl > /dev/null || pk="$pk v4l-utils"
    command -v curl > /dev/null || pk="$pk curl"
    if [ -n "$pk" ]; then
        if [ -n "${CAMERA_DEBS:-}" ] && ls "$CAMERA_DEBS"/*.deb > /dev/null 2>&1; then
            # the installer's bundle: the same packages, no internet needed
            if dpkg -i "$CAMERA_DEBS"/*.deb > /tmp/camera-apt.log 2>&1; then info "installed from $CAMERA_DEBS: $(cd "$CAMERA_DEBS" && ls *.deb | sed 's/_.*//' | tr '\n' ' ')"
            else tail -n 5 /tmp/camera-apt.log; dpkg --configure -a > /dev/null 2>&1
                 warn "the bundled packages did not install; trying apt-get (needs internet)"; fi
        fi
        pk=
        command -v ustreamer > /dev/null || pk="$pk ustreamer"
        command -v v4l2-ctl > /dev/null || pk="$pk v4l-utils"
        command -v curl > /dev/null || pk="$pk curl"
        if [ -n "$pk" ]; then
            # shellcheck disable=SC2086
            apt-get install -y --no-install-recommends $pk > /tmp/camera-apt.log 2>&1 ||
                { tail -n 5 /tmp/camera-apt.log; die "apt-get install failed (internet?)"; }
            info "installed:$pk"
        fi
        pick_mode
    fi
    write_cam; info "$C/cam.sh; $CONF: $(grep -E '^(PROFILE|WIFI_RESOLUTION|WIFI_FPS|LAN_RESOLUTION|LAN_FPS|FORMAT)=' "$R$CONF" | tr '\n' ' ')"
    # /run.sh: start it in pane 0.0 at every boot
    if ! grep -q 'svc_loop.sh camera' "$R$RUN"; then
        backup "$RUN"
        awk -v l="$SVC_LINE" '/^tmux attach-session/ && !d {print l; d=1} {print}' "$R$RUN" > "$R$RUN.new" &&
            cat "$R$RUN.new" > "$R$RUN" && rm -f "$R$RUN.new"
        grep -q 'svc_loop.sh camera' "$R$RUN" || die "could not add the camera to /run.sh"
        info "/run.sh: camera started in pane 0.0 (backup /run.sh.before-camera)"
    fi
    # supervisorctl: knows "camera" (the ustreamer process)
    if ! grep -q ustreamer "$R$SUPCTL"; then
        backup "$SUPCTL"
        sed -i -e 's/^ALL="klipper moonraker klipper_mcu"$/ALL="klipper moonraker klipper_mcu camera"/' \
            -e 's#|bin/klipper_mcu'"'"' \\$#|bin/klipper_mcu|ustreamer'"'"' \\#' \
            -e '/\*klipper\.elf\\|\*|\*bin\/klipper_mcu\\|\*)/a\            *ustreamer\\|*)                       [ -n "${PID[camera]:-}" ] || PID[camera]=$p ;;' \
            "$R$SUPCTL"
        { grep -q 'klipper_mcu camera"' "$R$SUPCTL" && grep -q 'PID\[camera\]' "$R$SUPCTL" && grep -q "|ustreamer'" "$R$SUPCTL" &&
          bash -n "$R$SUPCTL"; } || { cp -a "$R$SUPCTL.before-camera" "$R$SUPCTL"; die "could not add the camera to supervisorctl (restored)"; }
        info "supervisorctl: camera added (backup $SUPCTL.before-camera)"
    fi
    grep -q '^\[program:camera\]' "$R$SUPCONF" || { backup "$SUPCONF"; printf '%s\n' '[program:camera]' "command=$C/cam.sh" >> "$R$SUPCONF"; }
    grep -qx camera "$R$ASVC" 2>/dev/null || { [ -f "$R$ASVC" ] && backup "$ASVC"; echo camera >> "$R$ASVC"; }
    # Moonraker: the camera for Fluidd and timelapse
    local cfps; cfps=$(getv LAN_FPS); cfps=${cfps:-15}
    cat > "$R$WCONF" <<EOF
# USB camera (infimech camera.sh): µStreamer behind nginx's /webcam/.
# mjpegstreamer = the video stream (mjpegstreamer-adaptive only polls
# snapshots, which looked like 1 fps).
[webcam printer]
service: mjpegstreamer
stream_url: /webcam/?action=stream
snapshot_url: /webcam/?action=snapshot
target_fps: $cfps
EOF
    if ! grep -qxF "$INCLUDE" "$R$MCONF"; then
        backup "$MCONF"
        [ -n "$(tail -c 1 "$R$MCONF")" ] && echo >> "$R$MCONF"     # only a missing final newline
        echo "$INCLUDE" >> "$R$MCONF"
    fi
    chown -R 1000:1000 "$R$C" "$R$WCONF" "$R$CONF" 2>/dev/null
    info "moonraker: $WCONF, included from moonraker.conf"
    say "start"
    mkdir -p "$R$FLAGS"; rm -f "$R$FLAGS/stop_camera"
    if loop_running; then
        local old; old=$(pidof ustreamer | cut -d" " -f1)
        "$R$SUPCTL" restart camera > /dev/null 2>&1
        # supervisorctl stops it 0.5 s later in the background: wait, so the
        # snapshot test below gets its answer from the new µStreamer
        for _ in $(seq 24); do [ -n "$old" ] && [ -d "/proc/$old" ] || break; sleep 0.5; done
        info "camera restarted (reads cam.sh and camera.conf again)"
    elif su gem -c "tmux send-keys -t my_session:0.0 \"$SVC_CMD\" C-m" 2>/dev/null; then info "camera started in pane 0.0"
    else info "tmux session not found: the camera starts at the next power-on"; fi
    "$R$SUPCTL" restart moonraker > /dev/null 2>&1; info "Moonraker restarted (reads the camera and the service list)"
    test_stream
    [ "$F" -eq 0 ]   # the exit code says whether every test passed
}

test_stream() {
    local code online=no
    # µStreamer answers with a blank "no signal" picture until the camera
    # delivers frames: wait for "online": true first
    for _ in $(seq 20); do
        curl -s -m 3 http://127.0.0.1:8080/state 2>/dev/null | tr -d ' \n' | grep -q '"online":true' && { online=yes; break; }
        sleep 1
    done
    [ $online = yes ] || warn "µStreamer reports the camera offline after 20 s (the snapshot below is its blank picture)"
    # a snapshot answers at once with the frame µStreamer holds, which right
    # after a start can be empty (HTTP 200, 0 bytes; seen on S1 A): try again
    # until it is a JPEG
    local isjpeg=no
    for _ in $(seq 20); do
        code=$(curl -s -m 5 -o /tmp/camera-test.jpg -w '%{http_code}' 'http://127.0.0.1:8080/?action=snapshot' 2>/dev/null)
        if [ "$code" = 200 ] && [ "$(head -c 2 /tmp/camera-test.jpg | od -An -tx1 | tr -d ' \n')" = ffd8 ]; then isjpeg=yes; break; fi
        sleep 1
    done
    if [ $isjpeg = yes ]; then
        pass "snapshot from µStreamer: $(wc -c < /tmp/camera-test.jpg) bytes of JPEG"
    else fail "no JPEG snapshot from 127.0.0.1:8080 after 20 s (last answer: HTTP ${code:-none}, $(wc -c < /tmp/camera-test.jpg 2>/dev/null || echo 0) bytes)"; fi
    code=$(curl -s -m 5 -o /dev/null -w '%{http_code}' 'http://127.0.0.1/webcam/?action=snapshot' 2>/dev/null)
    [ "$code" = 200 ] && pass "through nginx: /webcam/?action=snapshot answers" || fail "nginx /webcam/: HTTP ${code:-none}"
    rm -f /tmp/camera-test.jpg
}

cpu10() {  # CPU % of one core used by pid $1 over 10 s
    local t1 t2 hz; hz=$(getconf CLK_TCK)
    t1=$(awk '{print $14 + $15}' "/proc/$1/stat"); sleep 10; t2=$(awk '{print $14 + $15}' "/proc/$1/stat")
    echo $(( (t2 - t1) * 100 / (10 * hz) ))
}

state_line() {  # µStreamer /state, short: encoder, quality, captured fps, viewers
    curl -s -m 3 http://127.0.0.1:8080/state 2>/dev/null | tr -d ' \n' |
        sed -n 's/.*"encoder":{"type":"\([A-Z-]*\)","quality":\([0-9]*\)}.*"captured_fps":\([0-9]*\).*"clients":\([0-9]*\).*/encoder \1, quality \2, captured \3 fps, viewers \4/p'
}

status() {
    say "status"
    info "camera.conf: $(grep -E '^(PROFILE|WIFI_RESOLUTION|WIFI_FPS|LAN_RESOLUTION|LAN_FPS|FORMAT|CTRLS)=' "$R$CONF" 2>/dev/null | tr '\n' ' ')"
    info "printer's network now: $(default_route || true) (Wi-Fi: wl...; the profile is chosen when the camera starts)"
    local pid; pid=$(pidof ustreamer | cut -d" " -f1)
    if [ -n "$pid" ]; then
        pass "ustreamer running (pid $pid)"
        info "  $(tr '\0' ' ' < "/proc/$pid/cmdline")"
        info "no viewer:  CPU $(cpu10 "$pid")% of one core; $(state_line)"
        curl -s -m 14 -o /dev/null 'http://127.0.0.1:8080/?action=stream' 2>/dev/null & local v=$!
        sleep 2
        info "one viewer: CPU $(cpu10 "$pid")% of one core; $(state_line)"
        kill "$v" 2>/dev/null; wait "$v" 2>/dev/null
        local st; st=$(curl -s -m 3 http://127.0.0.1:8080/state 2>/dev/null | tr -d ' \n')
        case "$st" in
            *'"type":"HW"'*) pass "encoder HW: the camera's own JPEG frames are passed on" ;;
            *'"type":"CPU"'*) if getv FORMAT | grep -Eq '^M?JPEG$' 
                then warn "encoder CPU although the camera sends JPEG (see the µStreamer messages below)"
                else info "encoder CPU (the camera sends no JPEG)"; fi ;;
        esac
        info "camera controls: $(v4l2-ctl -d "$R$DEV" -C "$CTRL_LIST" 2>/dev/null | tr '\n' ' ')"
        info "µStreamer messages since it started (tmux pane 0.0):"
        su gem -c "tmux capture-pane -p -J -t my_session:0.0 -S -3000" 2>/dev/null |
            grep -E 'camera: profile|camera.conf:|Using|Switching|Falling|pixelformat|encoder|quality|ERROR|Can.t|Unable' | tail -25 | sed 's/^/        /'
    else
        if [ -f "$R$FLAGS/stop_camera" ]; then warn "camera stopped by request"; else fail "ustreamer not running"; fi
    fi
    test_stream
    local log=$PD/logs/klippy.log
    [ -f "$log" ] && info "klippy.log: $(grep -c -i 'timer too close' "$log") 'Timer too close' since Klipper started"
    echo; echo "PASS $P   WARN $W   FAIL $F"
}

# --- load: whole-system CPU, camera on / one viewer / off -------------------
procsnap() {  # "pid name jiffies" for every process (user + system time)
    local f line rest comm
    for f in /proc/[0-9]*/stat; do
        { read -r line < "$f"; } 2>/dev/null || continue   # the process may have ended
        comm=${line#*(}; comm=${comm%)*}; rest=${line##*) }
        # shellcheck disable=SC2086
        set -- $rest
        echo "${line%% *} ${comm// /_} $(( ${12} + ${13} ))"
    done
}
cpusnap() { awk '/^cpu /{print $2+$3, $4, $5, $6, $7+$8}' /proc/stat; }  # user system idle iowait irq
irqsnap() { awk 'NR>1{n=0; for(i=2;i<=NF && $i ~ /^[0-9]+$/;i++) n+=$i; name=""; for(j=i;j<=NF;j++) name=name" "$j; print $1, n, name}' /proc/interrupts; }

measure() {  # $1 = label; 20 s
    local c1 c2 p1 p2 i1 i2 secs=20
    c1=$(cpusnap); p1=$(procsnap); i1=$(irqsnap)
    sleep $secs
    c2=$(cpusnap); p2=$(procsnap); i2=$(irqsnap)
    echo; echo "--- $1 ($secs s)"
    echo "$c1 $c2" | awk '{u=$6-$1; s=$7-$2; i=$8-$3; w=$9-$4; q=$10-$5; t=u+s+i+w+q; if(t<1)t=1;
        printf "      CPU busy %d%%: user %d%%, kernel %d%%, interrupts %d%%, waiting for disk %d%%\n", (u+s+q)*100/t, u*100/t, s*100/t, q*100/t, w*100/t}'
    info "load average (1, 5, 15 min): $(cut -d' ' -f1-3 /proc/loadavg)"
    info "busiest programs (% of the CPU):"
    { echo "$p1" | sed 's/^/A /'; echo "$p2" | sed 's/^/B /'; } |
        awk -v hz="$(getconf CLK_TCK)" -v secs=$secs '$1=="A"{a[$2]=$4; next} {d=$4-a[$2]; if($2 in a && d>0) n[$3]+=d}
            END{for(k in n) printf "%6.1f  %s\n", n[k]*100/(hz*secs), k}' | sort -rn | head -8 | sed 's/^/        /'
    info "interrupts per second (top 3):"
    { echo "$i1" | sed 's/^/A /'; echo "$i2" | sed 's/^/B /'; } |
        awk -v secs=$secs '$1=="A"{a[$2]=$3; next} {d=$3-a[$2]; if(d>0){$1=""; $3=""; printf "%8d  %s\n", d/secs, $0}}' |
        sort -rn | head -3 | sed 's/^/        /'
}

load() {
    say "load"
    local st v; st=$(print_state)
    case "$st" in printing|paused) warn "the printer is $st: the numbers include the print" ;; esac
    [ -x "$R$SUPCTL" ] && grep -q ustreamer "$R$SUPCTL" || die "camera not installed (run apply first)"
    pidof ustreamer > /dev/null || die "ustreamer not running"
    info "viewers now: $(curl -s -m 3 http://127.0.0.1:8080/state 2>/dev/null | tr -d ' \n' | sed -n 's/.*"clients":\([0-9]*\).*/\1/p') (close Fluidd's camera view for a clean 'no viewer' number)"
    measure "camera on, no viewer"
    curl -s -m 25 -o /dev/null 'http://127.0.0.1/webcam/?action=stream' 2>/dev/null & v=$!
    sleep 2
    measure "camera on, one viewer through nginx (like Fluidd)"
    kill "$v" 2>/dev/null; wait "$v" 2>/dev/null
    "$R$SUPCTL" stop camera > /dev/null 2>&1
    for _ in $(seq 20); do pidof ustreamer > /dev/null || break; sleep 0.5; done
    pidof ustreamer > /dev/null && warn "ustreamer did not stop"
    sleep 2
    measure "camera stopped"
    "$R$SUPCTL" start camera > /dev/null 2>&1; info "camera started again"
    test_stream
    echo; echo "PASS $P   WARN $W   FAIL $F"
}

CTRL_LIST=exposure_auto,exposure_absolute,exposure_auto_priority,gain,power_line_frequency,brightness,white_balance_temperature_auto

setctl() {
    say "set camera controls"
    local want=${1:-} c bad=0
    [ -f "$R$CONF" ] || die "camera not installed (run apply first)"
    for c in $want; do
        echo "$c" | grep -Eq '^[a-z_]+=-?[0-9]+$' || die "not name=number: $c (nothing changed)"
    done
    for c in $want; do
        if v4l2-ctl -d "$R$DEV" -c "$c" 2>/tmp/camera-ctl.err; then pass "$c"
        else fail "$c: $(head -1 /tmp/camera-ctl.err)"; bad=1; fi
    done
    if [ $bad -eq 0 ]; then
        grep -q '^CTRLS=' "$R$CONF" || printf '%s\nCTRLS=""\n' "$CTRLS_HELP" >> "$R$CONF"
        sed -i "s/^CTRLS=.*/CTRLS=\"$want\"/" "$R$CONF"
        info "saved in camera.conf: CTRLS=\"$want\" (set again at every start)"
    else info "not saved: fix the FAIL lines"; fi
    info "now: $(v4l2-ctl -d "$R$DEV" -C "$CTRL_LIST" 2>/dev/null | tr '\n' ' ')"
    echo; echo "PASS $P   WARN $W   FAIL $F"
}

restart_cam() {   # restart the running camera; wait until the old µStreamer has ended
    if loop_running; then
        local old; old=$(pidof ustreamer | cut -d" " -f1)
        "$R$SUPCTL" restart camera > /dev/null 2>&1
        for _ in $(seq 24); do [ -n "$old" ] && [ -d "/proc/$old" ] || break; sleep 0.5; done
        info "camera restarted"
        test_stream
    else info "the camera is not running here: the change applies at its next start"; fi
}

size() {   # size wifi|lan WxH [fps]
    say "size"
    local prof=${1:-} res=${2:-} fps=${3:-} K
    [ -f "$R$CONF" ] || die "camera not installed (run apply first)"
    case "$prof" in wifi) K=WIFI ;; lan) K=LAN ;; *) die "usage: size wifi|lan <width>x<height> [fps]" ;; esac
    echo "$res" | grep -Eqx '[0-9]{2,4}x[0-9]{2,4}' || die "size must look like 800x600 (got '$res')"
    [ -z "$fps" ] || echo "$fps" | grep -Eqx '[1-9][0-9]?' || die "fps must be 1..99 (got '$fps')"
    if command -v v4l2-ctl > /dev/null && [ -e "$R$DEV" ]; then
        pick_mode
        has_size "$res" || die "the camera does not offer $res as $FORMAT; it offers: $SIZES (nothing changed)"
    else warn "cannot ask the camera which sizes it offers; saved without checking"; fi
    setv "${K}_RESOLUTION" "$res"; [ -n "$fps" ] && setv "${K}_FPS" "$fps"
    info "saved: $(grep -E "^${K}_(RESOLUTION|FPS)=" "$R$CONF" | tr '\n' ' ')"
    restart_cam
    echo; echo "PASS $P   WARN $W   FAIL $F"
}

profile() {   # profile auto|wifi|lan
    say "profile"
    [ -f "$R$CONF" ] || die "camera not installed (run apply first)"
    case "${1:-}" in auto|wifi|lan) ;; *) die "usage: profile auto|wifi|lan" ;; esac
    setv PROFILE "$1"; info "saved: PROFILE=$1 (printer's network now: $(default_route || true))"
    restart_cam
    echo; echo "PASS $P   WARN $W   FAIL $F"
}

undo() {
    say "undo"
    : > "$R$FLAGS/stop_camera" 2>/dev/null
    p=$(pidof ustreamer) && kill $p 2>/dev/null; sleep 1
    sed -i '/svc_loop\.sh camera/d' "$R$RUN" && info "/run.sh: camera line removed"
    if [ -f "$R$SUPCTL.before-camera" ] && grep -q ustreamer "$R$SUPCTL"; then cp -a "$R$SUPCTL.before-camera" "$R$SUPCTL"; info "supervisorctl restored"; fi
    sed -i '/^\[program:camera\]$/,+1d' "$R$SUPCONF"
    [ -f "$R$ASVC" ] && sed -i '/^camera$/d' "$R$ASVC"
    sed -i "/^\[include infimech_camera\.conf\]$/d" "$R$MCONF"; rm -f "$R$WCONF" "$R$CONF"
    rm -rf "$R$C"; info "camera files removed (ustreamer and v4l-utils stay installed)"
    "$R$SUPCTL" restart moonraker > /dev/null 2>&1; info "Moonraker restarted"
    echo "UNDONE. (The idle tmux pane 0.0 is gone at the next power-on.)"
}

case $MODE in
    check) check ;;
    apply) apply ;;
    status) status ;;
    undo) undo ;;
    set) setctl "${2:-}" ;;
    size) size "${2:-}" "${3:-}" "${4:-}" ;;
    profile) profile "${2:-}" ;;
    load) load ;;
    *) die "usage: camera.sh check|apply|status|set 'name=value ...'|size wifi|lan WxH [fps]|profile auto|wifi|lan|load|undo" ;;
esac
