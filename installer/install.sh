#!/bin/sh
# Infimech TX V2 / Flying Bear S1 installer: mainline Klipper on Debian 12.
# Runs on the printer's Tina system as root (BusyBox sh):
#   sh /server/infimech/installer/install.sh <command>
# Commands:
#   check      read-only check of the printer (changes nothing)
#   install    backup, image, carry-over, config, flash, switch; stops for the
#              power cycle. Running it again continues where it stopped.
#   verify     after the power cycle: checks the new system, then the options
#   rollback   back to the old system and the saved motor-board firmware
#   newimage   after a rollback: the next install unpacks this installer's
#              image instead of reusing the kept system in /server/deb12
#              (which is moved to /server/deb12.old-<image>; DELETE_OLD=1
#              deletes it instead)
#   status     progress so far
#   logs       packs the installer's logs (chip IDs and IP addresses masked)
#   timezone [Region/City|auto]   show or set the time zone after the install
# Settings (before the command, e.g. "TIMEZONE=Europe/Bucharest sh install.sh install"):
#   TIMEZONE=Region/City  time zone of the new system (default: looked up once
#                         on the internet via ipinfo.io; UTC if that fails)
#   NO_HELIXSCREEN=1      keep the stock touchscreen program
#   NO_VENDOR_BLOCK=1     do not block the vendor servers
#   CAMERA=0              do not set up a USB camera (default: set up when one
#                         is plugged in; Wi-Fi 640x480 at 10 fps, Ethernet the
#                         camera's largest size at 15 fps)
#   BENCH=1               a bare board on the bench: accept missing-hardware errors
#   REUSE=1               after a rollback, reinstall the kept system even if it
#                         is from another image than this installer's
INST=$(cd "$(dirname "$0")" && pwd)
. "$INST/lib/common.sh"
[ "$(id -u)" = 0 ] || [ -n "$R" ] || { echo "run as root"; exit 1; }
CMD=${1:-}

run_logged() {   # <name> <commands...>: output also into a log file
    mkdir -p "$LOGDIR"
    LOGF=$LOGDIR/$1-$(date -u +%Y%m%d-%H%M%S).log; shift
    rcf=$STATE_DIR/.rc; rm -f "$rcf"
    ( "$@"; echo $? > "$rcf" ) 2>&1 | tee -a "$LOGF"
    rc=$(cat "$rcf" 2>/dev/null || echo 1); rm -f "$rcf"
    echo "(log: $LOGF)"
    return "$rc"
}
stage() { . "$INST/stages/$1.sh"; }

do_install() {
    echo "infimech installer $(cat "$INST/VERSION") - install  $(date -u '+%F %T') UTC"
    if is_done 50 && [ -f "$L/.switched-by-installer" ]; then
        echo "The system was switched. Power the printer off and on with its button, then run:"
        echo "  sh /server/infimech/installer/install.sh verify"
        return 0
    fi
    # a system kept by a rollback, from another image than this installer's
    if is_done 20 && [ -f "$N/.infimech-image" ] && [ "${REUSE:-}" != 1 ]; then
        . "$INST/data/release.conf"
        have=$(sed -n 's/^image: *//p' "$N/.infimech-image" | head -n 1)
        if [ -n "$have" ] && [ "$have" != "${IMAGE_NAME%.tar.gz}" ]; then
            echo "The kept system in $N is from image $have; this installer brings"
            echo "${IMAGE_NAME%.tar.gz}. Nothing was changed. Choose one, then run install again:"
            echo "  sh /server/infimech/installer/install.sh newimage"
            echo "      start from ${IMAGE_NAME%.tar.gz} (the kept system is moved aside)"
            echo "  REUSE=1 sh /server/infimech/installer/install.sh install"
            echo "      use the kept system as it was"
            return 1
        fi
    fi
    if ! is_done 10; then
        ( . "$INST/stages/00_check.sh" ) || { echo; echo "The check found problems (FAIL lines above) - nothing was changed."; return 1; }
    fi
    for s in 10_backup 20_image 30_carry 40_config 45_flash 50_switch; do
        n=${s%%_*}
        if is_done "$n"; then echo "$(ts) stage $n already done"; continue; fi
        stage "$s" || return 1
    done
    say "SWITCHED - power the printer off and on with its button now (not 'reboot')"
    echo "Then run:  sh /server/infimech/installer/install.sh verify"
    echo "To keep a copy of the saved stock motor-board firmware and the old config on"
    echo "the PC (recommended; in cmd, in a folder of your choice):"
    echo "  ssh root@<PRINTER_IP> \"tar -C /server/infimech -cf - backup\" > printer-backup.tar"
    case "$(state_get tz)" in *" ask "*|*" ask") echo; tz_ask ;; esac
}
do_verify() {
    echo "infimech installer $(cat "$INST/VERSION") - verify  $(date -u '+%F %T') UTC"
    stage 60_verify || return 1
    is_done 70 || stage 70_options || return 1
    say "Summary"
    echo "PASS $NPASS   WARN $NWARN   FAIL $NFAIL"
    echo "DONE. Fluidd: http://<PRINTER_IP>/   Way back at any time: install.sh rollback"
    echo "The printer has the stock config now, with the vendor's calibration values."
    echo "Calibrate it like a new printer: PID_CALIBRATE HEATER=heater_bed TARGET=60,"
    echo "PID_CALIBRATE HEATER=extruder TARGET=220, the Z offset (first layer), then"
    echo "SAVE_CONFIG. Your old config is in printer_data/config_stock to copy from."
    case "$(state_get tz)" in *" ask "*|*" ask") echo; tz_ask ;; esac
}
do_timezone() {   # [Region/City]
    is_done 50 && [ -f "$L/.switched-by-installer" ] ||
        { echo "The time zone is set by the install (stage 50); run it after the install."; return 1; }
    cur=$(cat "$L/etc/timezone" 2>/dev/null || echo unknown)
    if [ -z "${1:-}" ]; then echo "time zone now: $cur"; return 0; fi
    if [ "$1" = auto ]; then          # the same look-up as the install (ipinfo.io)
        m=; sys_mounted "$L" || { mount_sys "$L" && m=1; }   # before the power cycle /dev is missing
        z=$(tz_lookup)
        [ -n "$m" ] && umount_sys "$L"
        tz_ok "$L" "$z" || { echo "the time zone could not be looked up${z:+ (answer: $z)}; give it by name: install.sh timezone Region/City"; return 1; }
        set -- "$z"; echo "looked up via ipinfo.io: $z"
    fi
    tz_ok "$L" "$1" || { echo "unknown time zone '$1' (examples: Europe/Berlin, Europe/Moscow, America/New_York)"; return 1; }
    tz_set "$L" "$1" && state_set tz "$1 set"
    echo "time zone: $1 (was $cur). Power-cycle the printer with its button so Klipper,"
    echo "Moonraker and HelixScreen use it."
}
do_newimage() {
    echo "infimech installer $(cat "$INST/VERSION") - newimage  $(date -u '+%F %T') UTC"
    if is_done 50 && [ -f "$L/.switched-by-installer" ]; then
        echo "The new system is running. Roll back first (install.sh rollback), then run newimage."
        return 1
    fi
    . "$INST/data/release.conf"
    want=${IMAGE_NAME%.tar.gz}
    if [ -e "$N" ]; then
        # after a swap, Tina's bind mounts (/dev, /proc, /sys, /run) stay with
        # the renamed folder until the next power-on: deleting through them
        # would delete files of the running system
        if [ -n "$(mounts_under "$N")" ]; then
            echo "unmounting what is still mounted below $N: $(mounts_under "$N" | tr '\n' ' ')"
            umount_all_under "$N" || { echo "could not unmount everything below $N - power-cycle the printer, then run newimage again"; return 1; }
        fi
        have=$(sed -n 's/^image: *//p' "$N/.infimech-image" 2>/dev/null | head -n 1)
        if [ "$have" = "$want" ] && [ "${FORCE:-}" != 1 ]; then
            echo "$N is already from $want - nothing to do (FORCE=1 unpacks it again)"
            return 0
        fi
        if [ "${DELETE_OLD:-}" = 1 ]; then
            rm -rf "$N" || { echo "could not delete $N"; return 1; }
            echo "deleted $N (image ${have:-unknown})"
        else
            old=$S/deb12.old-${have:-unknown}
            [ -e "$old" ] && old=$old-$(date -u +%Y%m%d%H%M%S)
            mv "$N" "$old" || { echo "could not move $N"; return 1; }
            echo "moved $N (image ${have:-unknown}) to $old"
            echo "  (it holds the system as it was before the rollback; delete it when you"
            echo "  no longer need it: rm -rf $old)"
        fi
    else
        echo "no unpacked system in $N"
    fi
    rm -rf "$N.part"
    for n in 20 30 40 70; do state_set "$n" redo; done
    free=$(df -k "$S" | tail -n 1 | awk '{print $4}')
    echo "stages 20 (image), 30 (carry-over), 40 (config) and 70 (options) will run again"
    echo "free on /server: $((free / 1024)) MB; unpacking $IMAGE_NAME needs about $(( ${IMAGE_UNPACKED_MB:-1600} + 200 )) MB"
    echo "(plus 751 MB for the archive if it is not on the printer yet)"
    echo "Next:  sh /server/infimech/installer/install.sh install"
}
do_logs() {
    D=$STATE_DIR/logs-masked; rm -rf "$D"; mkdir -p "$D"
    for f in "$LOGDIR"/*.log "$STATE"; do [ -f "$f" ] && mask < "$f" > "$D/$(basename "$f")"; done
    # plain tar: Tina's BusyBox tar cannot compress
    out=$STATE_DIR/infimech-logs-$(date -u +%Y%m%d-%H%M%S).tar
    tar -cf "$out" -C "$STATE_DIR" logs-masked && rm -rf "$D"
    echo "$out"
    echo "Copy it to the PC (cmd):  ssh root@<PRINTER_IP> \"cat $out\" > infimech-logs.tar"
}

case "$CMD" in
    check)    . "$INST/stages/00_check.sh" ;;
    install)  run_logged install do_install ;;
    verify)   run_logged verify do_verify ;;
    rollback) run_logged rollback stage 90_rollback ;;
    newimage) run_logged newimage do_newimage ;;
    status)   if [ -f "$STATE" ]; then cat "$STATE"; else echo "no installer progress recorded"; fi ;;
    logs)     do_logs ;;
    timezone) do_timezone "${2:-}" ;;
    *)        sed -n '2,/^INST=/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 2 ;;
esac
