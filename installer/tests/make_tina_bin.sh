#!/bin/sh
# Builds a folder of commands that matches Tina's BusyBox 1.33.2 applet list
# (tests/tina_applets.txt, from "busybox --list" on a real printer,
# 2026-11-30), plus the tar stand-in without compression. The tests run the
# installer with PATH set to this folder only, so a command Tina does not
# have fails the tests.   usage: sh make_tina_bin.sh <folder>
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$1; BB=$(command -v busybox)
rm -rf "$OUT"; mkdir -p "$OUT"
while read -r a; do
    [ -n "$a" ] && ln -s "$BB" "$OUT/$a"
done < "$HERE/tina_applets.txt"
ln -s "$BB" "$OUT/busybox"                     # Tina has /bin/busybox itself
rm -f "$OUT/tar"
sed "s|\${TINA_BUSYBOX:-busybox}|$BB|" "$HERE/tina_bin/tar" > "$OUT/tar"; chmod +x "$OUT/tar"
