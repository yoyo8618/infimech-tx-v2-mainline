#!/bin/sh
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH; export PATH
# Test stand-in for "chroot /server/deb12 <command>".
N=$INFIMECH_ROOT/server/deb12
mapstr() { echo "$1" | sed -e "s#/tmp/#$N/tmp/#g" -e "s#/home/gem#$N/home/gem#g"; }
case "$1" in
    */python3)
        shift
        case "$1" in -c) exit 0 ;; esac   # python3 -c test: only the exit code counts
        args=; prev=
        for a in "$@"; do
            [ "$prev" != --home ] && case "$a" in /tmp/*|/home/*) a=$N$a ;; esac
            args="$args '$a'"; prev=$a
        done
        eval "exec python3 $args" ;;
    ls|git) exit 0 ;;
    sh)
        c=$3
        case "$c" in
            *klippy.py*--help*|*"import moonraker"*) exit 0 ;;
            *klippy.py*check.log*)
                [ "${FAKE_PRINT_FAIL:-}" = 1 ] && { echo "Move out of range" > "$N/tmp/check.log"; exit 255; }
                echo "Exiting (print time 123.4s)" > "$N/tmp/check.log"; exit 0 ;;
        esac
        exec sh -c "$(mapstr "$c")" ;;
    *) echo "fake_innew: $*" >&2; exit 9 ;;
esac
