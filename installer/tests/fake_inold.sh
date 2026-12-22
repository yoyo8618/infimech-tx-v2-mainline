#!/bin/sh
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH; export PATH
# Test stand-in for "chroot /server/tmp <command>": runs the command on the
# test machine with paths mapped into the fake root, or fakes its answer.
# Also fakes dfu-util and the STM32 (see FAKE_* variables).
L=$INFIMECH_ROOT/server/tmp
GP=$INFIMECH_ROOT/sys/class/gpio
BYID=$INFIMECH_ROOT/dev/serial/by-id
map() { case "$1" in /tmp/*|/home/*) echo "$L$1" ;; *) echo "$1" ;; esac; }
case "$1" in
    */python3)
        shift
        if [ "$1" = - ]; then
            body=$(cat)
            case "$body" in
                *libc.syscall*) echo "${FAKE_SYSCALLS:-397:-1:22 398:-1:22}"; exit 0 ;;
                *urlopen*)
                    case "$2" in
                        /server/info) echo '{"klippy_state": "'"${FAKE_KSTATE:-ready}"'", "moonraker_version": "v0.11.0-4"}' ;;
                        /printer/info) echo '{"state_message": "'"${FAKE_KMSG:-Printer is ready}"'"}' ;;
                        /printer/objects/query*) echo '{"status": {"mcu": {"mcu_version": "v0.14.0-0-gc9559fa04"}, "mcu rpi": {"mcu_version": "v0.14.0-0-gc9559fa04"}}}' ;;
                        /machine/update/refresh*)
                            [ "${FAKE_REFRESH:-}" = fail ] && echo '{"error": "HTTP Error 503: Service Unavailable"}' || echo '"ok"' ;;
                        /machine/update/status) echo '{"version_info": {"system": {"package_count": 3}}}' ;;
                        *) echo '{}' ;;
                    esac; exit 0 ;;
            esac
            echo "fake_inold: unknown python stdin" >&2; exit 9
        fi
        if [ "$1" = -c ]; then
            case "$2" in
                *print_stats*) echo "${FAKE_PSTATE:-standby}"; exit 0 ;;
                *json.loads*) shift; exec python3 -c "$@" ;;
            esac
            echo "fake_inold: unknown python -c" >&2; exit 9
        fi
        args=; prev=
        for a in "$@"; do
            [ "$prev" != --home ] && a=$(map "$a")
            args="$args '$a'"; prev=$a
        done
        eval "exec python3 $args" ;;
    curl)
        case "$*" in
            *ipinfo.io/timezone*)      # time zone look-up; FAKE_TZ=none: no internet
                [ "${FAKE_TZ:-}" = none ] && exit 7
                echo "${FAKE_TZ:-Europe/Bucharest}" ;;
            *"-o /dev/null"*) echo "${FAKE_HTTP:-200}" ;;
            *) exit 22 ;;
        esac ;;
    sh)
        case "$3" in *"command -v dfu-util"*) echo /usr/bin/dfu-util; exit 0 ;; esac
        # stage 20: unpacking with the old system's gzip and GNU tar
        case "$3" in "gzip -dc | tar --numeric-owner -xpf - -C /"*)
            PATH=/usr/bin:/bin exec sh -c "$(echo "$3" | sed "s| -C /| -C $L/|")" ;; esac
        echo "fake_inold: sh $*" >&2; exit 9 ;;
    dfu-util)
        shift
        inboot=0; [ "$(cat "$GP/gpio228/value" 2>/dev/null)" = 1 ] && inboot=1
        [ "${FAKE_NO_DFU:-}" = 1 ] && inboot=0
        # no /dev mounted in this system: dfu-util sees no USB devices at all
        [ -d "$L/dev/bus/usb" ] || inboot=0
        case "$1" in -l) [ $inboot = 1 ] && echo 'Found DFU: [0483:df11] ver=2200, devnum=5, cfg=1, intf=0, alt=0'; exit 0 ;; esac
        [ $inboot = 1 ] || { echo "No DFU capable USB device available"; exit 74; }
        mode=; file=; addr=
        while [ $# -gt 0 ]; do
            case "$1" in -D) mode=D; file=$(map "$2"); shift ;; -U) mode=U; file=$(map "$2"); shift ;; -s) addr=$2; shift ;; esac
            shift
        done
        FL=$INFIMECH_ROOT/fake_stm32_flash.bin
        case "$mode" in
            D) [ "${FAKE_DFU_WRITE_FAIL:-}" = 1 ] && { echo "write error"; exit 74; }
               cp "$file" "$FL"
               rm -f "$BYID"/usb-Klipper_stm32f072xb_*
               if cmp -s "$file" "$INFIMECH_ROOT/fake_stock_flash.bin"; then : > "$BYID/usb-Klipper_stm32f072xb_mainboard-if00"
               else : > "$BYID/usb-Klipper_stm32f072xb_3B0028001451303131383238-if00"; fi ;;
            U) size=${addr#*:}
               if [ -f "$FL" ]; then head -c "$size" "$FL" > "$file"
               else head -c "$size" "$INFIMECH_ROOT/fake_stock_flash.bin" > "$file"; fi ;;
        esac
        echo "fake dfu-util $mode ok"; exit 0 ;;
    *) echo "fake_inold: $*" >&2; exit 9 ;;
esac
