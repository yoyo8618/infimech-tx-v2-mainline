#!/bin/bash
# PC (WSL Ubuntu): rebuild a newer Debian 12 glibc for the TX / S1 vendor
# kernel, e.g. after a Debian security update (DLA). Same three edits as
# pc_glibc.sh (glibc_tx_edit.py), but in a fresh build area of its own, so it
# works when your other Debian 12 copies already have a +tx glibc.
#
#   sudo bash pc_glibc_update.sh [VERSION] 2>&1 | tee pc_glibc_update.log
#     VERSION  Debian's glibc version to rebuild, e.g. 2.36-9+deb12u15.
#              Default: the newest one in bookworm / bookworm-security.
#   (start over: REDO=1; keep the build area afterwards: KEEP=1)
#
# Result: /srv/tx/glibc-<VERSION>+tx1/ with libc6, libc6-dev, libc-bin,
# libc-dev-bin, libc-devtools (armhf) and SHA256SUMS - the folder that
# image/build_image.sh --glibc and steps/extras/glibc_update.sh take.
# Checks: every edit applied exactly once (else it stops), and with the new
# packages installed in the build area, Python makes 0 statx/rseq calls under
# the emulator's system-call trace.
# Needs: debootstrap, qemu-user-static + binfmt-support (as for the image).
# Takes long: glibc is compiled in the ARM emulator (about 20 min to 2 h).
set -uo pipefail
W=/srv/tx
HERE=$(dirname "$(readlink -f "$0")")
EDIT=${EDIT:-$HERE/glibc_tx_edit.py}
MIRROR=${MIRROR:-http://deb.debian.org/debian}
SECMIRROR=${SECMIRROR:-http://deb.debian.org/debian-security}
SUFFIX=+tx1
PKGS="libc6 libc6-dev libc-bin libc-dev-bin libc-devtools"
WANT=${1:-}
B=$W/gbuild-update
export DEBIAN_FRONTEND=noninteractive LC_ALL=C LANG=C

ts() { date '+%H:%M:%S'; }
say() { echo; echo "$(ts) ===== $*"; }
die() { echo "$(ts) ERROR: $*"; exit 1; }
umnt() { for m in dev/pts dev sys proc; do umount "$B/$m" 2>/dev/null; done; }
mnt() { mount -t proc proc "$B/proc" && mount --bind /sys "$B/sys" && mount --bind /dev "$B/dev" \
        && mount --bind /dev/pts "$B/dev/pts"; }
in_b() { chroot "$B" "$@"; }

[ "$(id -u)" = 0 ] || die "run with sudo"
[ -f "$EDIT" ] || die "glibc_tx_edit.py not found next to this script"
command -v debootstrap > /dev/null || die "debootstrap missing: sudo apt install debootstrap"
[ -e /proc/sys/fs/binfmt_misc/qemu-arm ] || die "ARM emulator not registered: sudo apt install qemu-user-static binfmt-support"
START=$(date +%s)
trap umnt EXIT

say "1. build area $B (Debian 12 armhf)"
umnt; grep -q " $B/" /proc/mounts && die "something is still mounted in $B"
[ "${REDO:-}" = 1 ] && rm -rf "$B" && echo "old build area removed"
if [ ! -x "$B/usr/bin/apt-get" ]; then
    rm -rf "$B"
    debootstrap --arch=armhf --variant=buildd bookworm "$B" "$MIRROR" > "$W/glibc-update-debootstrap.log" 2>&1 \
        || { tail -n 15 "$W/glibc-update-debootstrap.log"; die "debootstrap failed"; }
fi
cat > "$B/etc/apt/sources.list" <<EOF
deb $MIRROR bookworm main
deb-src $MIRROR bookworm main
deb $MIRROR bookworm-updates main
deb-src $MIRROR bookworm-updates main
deb $SECMIRROR bookworm-security main
deb-src $SECMIRROR bookworm-security main
EOF
cp -L /etc/resolv.conf "$B/etc/resolv.conf"
mnt || die "mounting failed"
in_b apt-get update > /dev/null || die "apt update failed"
in_b apt-get -y dist-upgrade > /dev/null 2>&1 || die "upgrading the build area failed"
CAND=$(in_b apt-cache showsrc glibc 2>/dev/null | sed -n 's/^Version: //p' | grep '^2\.36-9' | sort -V | tail -n 1)
[ -n "$WANT" ] || WANT=$CAND
[ -n "$WANT" ] || die "no glibc 2.36-9 source found"
case "$WANT" in 2.36-9+deb12u*) ;; *) die "unexpected version $WANT (expected 2.36-9+deb12uN)" ;; esac
echo "glibc to rebuild: $WANT (newest source in the archive: ${CAND:-?})"
OUT=$W/glibc-$WANT$SUFFIX

say "2. tools and glibc's build dependencies"
in_b apt-get install -y --no-install-recommends build-essential fakeroot devscripts dpkg-dev python3 \
    > "$W/glibc-update-deps.log" 2>&1 || { tail -n 20 "$W/glibc-update-deps.log"; die "tool install failed"; }
in_b apt-get build-dep -y "glibc=$WANT" >> "$W/glibc-update-deps.log" 2>&1 \
    || { tail -n 20 "$W/glibc-update-deps.log"; die "build-dep failed"; }
echo ok

say "3. source and the three edits"
S=/build/$WANT
if ! ls -d "$B$S"/glibc-2.36*/debian > /dev/null 2>&1; then
    rm -rf "$B$S"; mkdir -p "$B$S"
    in_b sh -c "cd $S && apt-get source glibc=$WANT" > "$W/glibc-update-source.log" 2>&1 \
        || { tail -n 15 "$W/glibc-update-source.log"; die "source $WANT not available"; }
    SRC=$(ls -d "$B$S"/glibc-2.36*/ | head -n 1); SRC=${SRC%/}
    python3 "$EDIT" "$SRC" || die "the edits do not fit this source (Debian changed the same code): tell Claude, nothing was built"
    in_b sh -c "cd ${SRC#$B} && DEBEMAIL=printer@localhost DEBFULLNAME='Infimech TX' \
        dch -v '$WANT$SUFFIX' -D bookworm --force-distribution \
        'Infimech TX vendor kernel 4.9: no statx/rseq system calls (397/398 are vendor calls there).'" \
        || die "changelog failed"
fi
SRC=$(ls -d "$B$S"/glibc-2.36*/ | head -n 1); SRC=${SRC%/}
head -n 1 "$SRC/debian/changelog"
head -n 1 "$SRC/debian/changelog" | grep -qF "($WANT$SUFFIX)" || die "changelog does not name $WANT$SUFFIX"

say "4. build (ARM emulator, $(nproc) threads; this is the long part)"
if ! ls "$B$S"/libc6_"$WANT$SUFFIX"_armhf.deb > /dev/null 2>&1; then
    in_b sh -c "cd ${SRC#$B} && DEB_BUILD_OPTIONS='nocheck nodoc parallel=$(nproc)' \
        dpkg-buildpackage -B -uc -us -Pnocheck,nodoc" > "$W/glibc-update-build.log" 2>&1
    rc=$?
    echo "build exit code $rc ($(( ($(date +%s) - START) / 60 )) minutes so far)"
    [ $rc = 0 ] || { grep -n -E 'error|Error' "$W/glibc-update-build.log" | tail -n 25; die "build failed (log: $W/glibc-update-build.log)"; }
fi

say "5. packages and checksums -> $OUT"
rm -rf "$OUT"; mkdir -p "$OUT"
for p in $PKGS; do
    f="$B$S/${p}_${WANT}${SUFFIX}_armhf.deb"
    [ -f "$f" ] || die "missing ${f##*/}"
    cp "$f" "$OUT/"
done
cp "$EDIT" "$OUT/"
(cd "$OUT" && sha256sum *.deb > SHA256SUMS && cat SHA256SUMS)

say "6. check in the build area: stock glibc, then the rebuilt one"
n0=$(QEMU_STRACE=1 chroot "$B" /usr/bin/python3 -c 'import os; os.stat("/")' 2>&1 | grep -c -E '^[0-9]+ (statx|rseq)\(')
echo "statx+rseq calls with stock glibc: $n0"
debs=""; for p in $PKGS; do cp "$OUT/${p}_${WANT}${SUFFIX}_armhf.deb" "$B/tmp/"; debs="$debs /tmp/${p}_${WANT}${SUFFIX}_armhf.deb"; done
in_b dpkg -i $debs > "$W/glibc-update-install.log" 2>&1 || { tail -n 15 "$W/glibc-update-install.log"; die "installing the rebuilt packages failed"; }
in_b dpkg-query -W -f='${Package} ${Version}\n' $PKGS
n=$(QEMU_STRACE=1 chroot "$B" /usr/bin/python3 -c 'import os; os.stat("/"); os.listdir("/tmp")' 2>&1 | grep -c -E '^[0-9]+ (statx|rseq)\(')
echo "statx+rseq calls with the rebuilt glibc: $n"
[ "$n" = 0 ] || die "the rebuilt glibc still calls statx or rseq"
[ "$n0" -gt 0 ] || echo "NOTE: the stock count was 0 too - the trace may not have worked; check by hand"

umnt
if [ "${KEEP:-}" != 1 ]; then rm -rf "$B"; echo "build area removed (KEEP=1 keeps it)"; fi
say "done in $(( ($(date +%s) - START) / 60 )) minutes: $OUT"
