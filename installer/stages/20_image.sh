# Stage 20: find the image, check it, unpack it to /server/deb12, test it there.
say "20. Debian 12 image"
[ -e "$N" ] && [ -f "$N/.infimech-image" ] && is_done 20 && { note "already unpacked"; return 0 2>/dev/null; }
[ -e "$N" ] && die "$N exists but is not a finished unpack - move it away (mv $N $S/deb12.old) and run again"
. "$INST/data/release.conf"
ARC=; SUMF=
for d in "$INST/image" "$IMGDIR"; do
    for f in "$d"/infimech-deb12-*.tar.gz; do
        [ -f "$f" ] && ARC=$f
    done
    [ -n "$ARC" ] && break
done
if [ -z "$ARC" ]; then
    [ -n "${IMAGE_URL:-}" ] || die "no image found: put infimech-deb12-*.tar.gz (and its .sha256) in $IMGDIR, or use the full bundle"
    mkdir -p "$IMGDIR"
    note "downloading $IMAGE_URL"
    mkdir -p "$L/tmp/infimech-dl"
    inold curl -fL --retry 3 -o "/tmp/infimech-dl/$IMAGE_NAME" "$IMAGE_URL" < /dev/null || die "download failed - send the image from the PC instead (see the guide)"
    mv "$L/tmp/infimech-dl/$IMAGE_NAME" "$IMGDIR/" && rmdir "$L/tmp/infimech-dl"
    ARC=$IMGDIR/$IMAGE_NAME
    echo "$IMAGE_SHA256  $IMAGE_NAME" > "$ARC.sha256"
fi
SUMF=$ARC.sha256
note "image: $ARC ($(( $(wc -c < "$ARC") / 1048576 )) MB)"
[ -f "$SUMF" ] || die "checksum file $SUMF missing"
want=$(cut -c1-64 "$SUMF")
[ -n "${IMAGE_SHA256:-}" ] && [ "$want" != "$IMAGE_SHA256" ] && die "the image's checksum file does not match this installer's release.conf"
note "checking SHA-256 (a minute or two)"
have=$(sha256 "$ARC")
[ "$have" = none ] && die "no sha256sum on this Tina"
[ "$have" = "$want" ] || die "SHA-256 mismatch: the image is damaged or not the right file (have $have)"
note "SHA-256 OK"
free=$(df -k "$S" | tail -n 1 | awk '{print $4}')
need=$(( ${IMAGE_UNPACKED_MB:-1600} * 1024 + 204800 ))
[ "$free" -ge "$need" ] || die "not enough space to unpack: $((free / 1024)) MB free, needs $((need / 1024)) MB"
note "unpacking to $N.part (a few minutes)"
# Tina's BusyBox tar has no gzip support (found on the S1 spare board,
# 2026-11-30), so the old Debian system's gzip and GNU tar unpack it, into a
# folder inside the old system (the chroot sees only that), which is then
# moved next to it. Same file system, so the move is a rename.
P=/infimech-deb12.part
rm -rf "$N.part" "$L$P"; mkdir -p "$L$P"
inold sh -c "gzip -dc | tar --numeric-owner -xpf - -C $P" < "$ARC" ||
    { rm -rf "$L$P"; die "unpacking failed"; }
mv "$L$P" "$N.part" || { rm -rf "$L$P"; die "moving the unpacked image to $N.part failed"; }
[ -f "$N.part/.infimech-image" ] && [ -f "$N.part/updatestm32" ] || { rm -rf "$N.part"; die "the unpacked image is incomplete"; }
mv "$N.part" "$N" || die "renaming $N.part failed"
sync
# skip manifest lines without a value (image 20261129 has an empty "guide files:")
grep -v ': *$' "$N/.infimech-image" | head -n 12 | sed 's/^/      /'

note "testing the new system in place (the running system is not touched)"
mount_new
ok=1
innew /usr/bin/python3 -c 'import os, ssl, sqlite3; os.listdir("/home")' < /dev/null \
    && note "Python ok" || { note "Python FAILED"; ok=0; }
innew ls -l / > /dev/null 2>&1 && note "ls -l ok (rebuilt glibc works on this kernel)" || { note "ls -l FAILED"; ok=0; }
innew sh -c 'cd /tmp && /home/gem/klippy-env/bin/python /home/gem/klipper-new/klippy/klippy.py --help > /dev/null' < /dev/null \
    && note "Klipper starts" || { note "Klipper FAILED to start"; ok=0; }
innew sh -c 'cd /home/gem/moonraker && /home/gem/moonraker-env/bin/python -c "import moonraker.server"' < /dev/null \
    && note "Moonraker imports" || { note "Moonraker import FAILED"; ok=0; }
innew git --version > /dev/null 2>&1 || ok=0
umount_new || die "could not unmount everything in $N"
[ $ok = 1 ] || die "the new system does not work on this printer - nothing else was changed; send this output (remove $N to free the space)"
case "$ARC" in "$INST"/image/*|"$IMGDIR"/*) rm -f "$ARC" "$SUMF"; note "archive removed to free space (keep your copy on the PC)" ;; esac
done_stage 20
