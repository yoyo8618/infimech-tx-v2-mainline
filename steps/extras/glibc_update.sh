#!/bin/bash
# glibc_update.sh - installs a newer rebuilt glibc (2.36-9+deb12uN+tx1) on a
# printer that already runs the guide's Debian 12, e.g. after a Debian
# security update. The packages come from steps/5_debian12/pc_glibc_update.sh
# or the GitHub release: one folder with libc6, libc6-dev, libc-bin,
# libc-dev-bin, libc-devtools (armhf) and SHA256SUMS.
#
# 1. copy the folder to the printer (PC, cmd, in the folder that holds it):
#    tar -cf - glibc-2.36-9+deb12u15+tx1 | ssh root@<PRINTER_IP> "tar -xf - -C /server/tmp/home/gem/infimech"
# 2. check (changes nothing):
#    ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- check /home/gem/infimech/glibc-2.36-9+deb12u15+tx1" < glibc_update.sh
# 3. install, printer idle:
#    ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- apply /home/gem/infimech/glibc-2.36-9+deb12u15+tx1" < glibc_update.sh > glibc_update.txt 2>&1
# 4. power-cycle the printer, so every program starts with the new library.
# Way back (the previous packages stay in /home/gem/infimech/glibc-tx):
#    ssh root@<PRINTER_IP> "chroot /server/tmp bash -s -- undo" < glibc_update.sh > glibc_undo.txt 2>&1
set -u
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
PKGS="libc6 libc-bin libc6-dev libc-dev-bin libc-devtools"
KEEP=${KEEP_DIR:-/home/gem/infimech/glibc-tx}
MODE=${1:-check}
DIR=${2:-}
note() { echo "$(date '+%H:%M:%S') $*"; }
die() { note "ERROR: $*"; echo "Nothing was changed."; exit 1; }
fail() { note "ERROR: $*"; exit 1; }   # after dpkg has started: something may have changed

CUR=$(dpkg-query -W -f='${Version}' libc6 2>/dev/null)
case "$CUR" in *+tx*) ;; *) die "libc6 is '$CUR', not a rebuilt +tx glibc - this script is for the guide's Debian 12 only" ;; esac
note "installed: libc6 $CUR"

idle() {  # refuse while Klipper prints
    local st
    st=$(curl -s -m 5 'http://127.0.0.1:7125/printer/objects/query?print_stats=state' 2>/dev/null \
         | sed -nE 's/.*"state": *"([a-z]+)".*/\1/p')
    case "$st" in printing|paused) die "a print is in progress ($st) - try again when the printer is idle" ;; esac
    note "print state: ${st:-unknown (Moonraker not answering)}"
}
checks() {
    local ok=1 c
    dpkg-query -W -f='${Package} ${Version}\n' $PKGS
    apt-get -s upgrade 2>/dev/null | grep -E '^Inst (libc6|libc-bin) ' && { note "WARNING: apt would replace the rebuilt glibc"; ok=0; }
    for c in "python3 -c 'import os; os.stat(\"/\")'" \
             "/home/gem/klippy-env/bin/python -c 'import greenlet, cffi'" \
             "/home/gem/moonraker-env/bin/python -c 'import tornado'" "git --version" "nginx -t"; do
        sh -c "$c" > /dev/null 2>&1 && echo "ok: $c" || { echo "FAILED: $c"; ok=0; }
    done
    return $((1 - ok))
}
pin() {
    [ -f /etc/apt/preferences.d/glibc-tx ] && grep -q 'Pin: version \*+tx1' /etc/apt/preferences.d/glibc-tx && return 0
    cat > /etc/apt/preferences.d/glibc-tx <<EOF
# glibc rebuilt for the Infimech TX / Flying Bear S1 vendor kernel (see
# $KEEP). Keep it: stock Debian glibc cannot start on that kernel.
Package: $PKGS
Pin: version *+tx1
Pin-Priority: 1001
EOF
    note "apt pin written"
}

case "$MODE" in
check|apply)
    [ -n "$DIR" ] && [ -f "$DIR/SHA256SUMS" ] || die "give the folder with the .deb files and SHA256SUMS"
    NEW=$(ls "$DIR"/libc6_*+tx1_armhf.deb 2>/dev/null | sed -n 's|.*/libc6_\(.*\)_armhf\.deb$|\1|p' | sort -V | tail -n 1)
    [ -n "$NEW" ] || die "no libc6_*+tx1_armhf.deb in $DIR"
    for p in $PKGS; do [ -f "$DIR/${p}_${NEW}_armhf.deb" ] || die "missing ${p}_${NEW}_armhf.deb"; done
    (cd "$DIR" && grep -F "_${NEW}_armhf.deb" SHA256SUMS | sha256sum -c - > /dev/null) || die "checksums do not match"
    [ "$(cd "$DIR" && grep -cF "_${NEW}_armhf.deb" SHA256SUMS)" = 5 ] || die "SHA256SUMS does not list all five packages"
    note "packages: $NEW (checksums ok)"
    [ "$NEW" = "$CUR" ] && { note "already installed - nothing to do"; exit 0; }
    [ "$(printf '%s\n%s\n' "$CUR" "$NEW" | sort -V | tail -n 1)" = "$NEW" ] || die "$NEW is older than the installed $CUR (use undo to go back)"
    if [ "$MODE" = check ]; then note "check: $CUR -> $NEW would be installed; run with apply"; exit 0; fi
    idle
    mkdir -p "$KEEP" || die "cannot create $KEEP"
    debs=""
    for p in $PKGS; do cp "$DIR/${p}_${NEW}_armhf.deb" "$KEEP/" || die "copy failed"; debs="$debs $KEEP/${p}_${NEW}_armhf.deb"; done
    cp "$DIR/SHA256SUMS" "$KEEP/SHA256SUMS-$NEW"
    note "installing $NEW (the old packages stay in $KEEP)"
    dpkg -i $debs || fail "dpkg -i failed - run undo, then send this output"
    pin
    if checks; then note "glibc $NEW installed. Power-cycle the printer now."
    else note "some checks FAILED - send this output; the way back is: undo"; exit 1; fi
    ;;
undo)
    OLD=$(ls "$KEEP"/libc6_*+tx1_armhf.deb 2>/dev/null | sed -n 's|.*/libc6_\(.*\)_armhf\.deb$|\1|p' \
          | sort -V | awk -v c="$CUR" '$0 != c' | tail -n 1)
    [ -n "$OLD" ] || die "no earlier +tx1 packages in $KEEP"
    [ "$(printf '%s\n%s\n' "$CUR" "$OLD" | sort -V | tail -n 1)" = "$CUR" ] || die "$OLD is not older than $CUR"
    for p in $PKGS; do [ -f "$KEEP/${p}_${OLD}_armhf.deb" ] || die "missing ${p}_${OLD}_armhf.deb in $KEEP"; done
    idle
    debs=""; for p in $PKGS; do debs="$debs $KEEP/${p}_${OLD}_armhf.deb"; done
    note "going back from $CUR to $OLD"
    dpkg -i $debs || fail "dpkg -i failed - send this output"
    pin
    checks && note "glibc $OLD is back. Power-cycle the printer now." || { note "some checks FAILED - send this output"; exit 1; }
    ;;
*) die "mode must be check, apply or undo" ;;
esac
