# Stage 70: options after a good start. NO_VENDOR_BLOCK=1 skips the block.
say "70. options"
if [ "${NO_VENDOR_BLOCK:-}" = 1 ]; then
    note "vendor-server block: skipped (NO_VENDOR_BLOCK=1)"
elif grep -q 'infimech netblock' "$L/go.sh" 2>/dev/null; then
    note "vendor-server block: already set up"
else
    NB=$L$G/infimech/netblock/netblock.sh
    [ -f "$NB" ] || die "netblock.sh missing in the new system"
    if [ -n "$R" ]; then note "(test) would run: sh $NB apply"
    else
        # addresses masked (they are the vendor's; owners share this output);
        # netblock.sh's own closing hint is for the manual guide; its times
        # are UTC since the 2026-11-30 image (before: Tina's China time)
        sh "$NB" apply < /dev/null 2>&1 | mask | sed -e '/Status any time/d' -e 's/^/      /'
    fi
    grep -q 'infimech netblock' "$L/go.sh" 2>/dev/null || [ -n "$R" ] || die "the vendor-server block was not set up (see above)"
    note "vendor-server block: on (undo: sh $G/infimech/netblock/netblock.sh undo, from Tina at /server/tmp$G/...)"
fi
# USB camera: set up when one is plugged in (CAMERA=0 skips it). camera.sh
# (steps/extras) runs inside the new system, as on a converted printer;
# its packages come from files/camera/debs (no internet needed). A camera
# problem does not stop the install: the camera can be set up later.
CAMF=$INST/files/camera
CAMSH=$G/infimech/camera.sh
if [ -f "$CAMF/camera.sh" ]; then
    mkdir -p "$L$G/infimech" && cp "$CAMF/camera.sh" "$L$CAMSH" && chmod 755 "$L$CAMSH"
fi
CAMLATER="chroot /server/tmp bash $CAMSH apply   (from Tina, as root)"
if [ "${CAMERA:-}" = 0 ]; then
    note "camera: skipped (CAMERA=0); later: $CAMLATER"
elif [ ! -f "$CAMF/camera.sh" ]; then
    note "camera: camera.sh is not in this installer bundle - skipped"
elif [ ! -e "$R/dev/video0" ]; then
    note "camera: none plugged in. To add one later: plug it into the mainboard's"
    note "        camera USB port, power-cycle, then run: $CAMLATER"
elif [ -n "$R" ]; then
    note "(test) would run: $CAMSH apply with CAMERA_DEBS"
else
    rm -rf "$L/tmp/camera-debs"
    # ustreamer and v4l-utils are in the image since infimech-deb12-20261130;
    # bundled .deb files (optional) or apt-get only for an older image
    if ls "$CAMF"/debs/*.deb > /dev/null 2>&1; then
        mkdir -p "$L/tmp/camera-debs" && cp "$CAMF"/debs/*.deb "$L/tmp/camera-debs/"
    elif [ ! -x "$L/usr/bin/ustreamer" ]; then
        note "camera: ustreamer is not in this image - camera.sh installs it with apt-get (needs internet)"
    fi
    mkdir -p "$LOGDIR"
    inold env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
        CAMERA_DEBS=/tmp/camera-debs bash "$CAMSH" apply < /dev/null > "$LOGDIR/camera.log" 2>&1
    rc=$?
    mask < "$LOGDIR/camera.log" | sed 's/^/      /'
    rm -rf "$L/tmp/camera-debs"
    if [ $rc = 0 ] && grep -q '^PASS  snapshot from' "$LOGDIR/camera.log"; then
        note "camera: on - Fluidd shows it as \"printer\". On Wi-Fi 640x480 at 10 fps, on"
        note "        Ethernet the camera's largest size at 15 fps. Settings: Fluidd >"
        note "        Configuration > camera.conf, then restart \"camera\" (services menu)"
    else
        note "camera: NOT set up (see the lines above). The install itself is fine;"
        note "        send this output, or try again later with: $CAMLATER"
    fi
fi
note "HelixScreen print signals: not in this installer version yet"
done_stage 70
