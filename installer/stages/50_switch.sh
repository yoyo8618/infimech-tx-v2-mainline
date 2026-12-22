# Stage 50: copy the data that changes while the printer runs, then switch:
# /server/tmp -> /server/tmp_stock (kept), /server/deb12 -> /server/tmp.
say "50. switch to the new system"
is_done 45 || die "the motor board was not flashed yet (stage 45)"
[ -f "$N/.infimech-image" ] && [ -L "$N$PD/config" ] && [ -f "$N$PD/config_new/printer.cfg" ] || die "the new system in $N is not complete"
[ -f "$N/updatestm32" ] && [ -f "$N/go.sh" ] || die "go.sh or the updatestm32 marker is missing in $N"
[ ! -e "$OLD" ] || die "$OLD already exists"
grep -q " $N/" "$R/proc/mounts" 2>/dev/null && die "something is mounted in $N"

note "stopping the old Moonraker (its database is copied next)"
stop_pids "Moonraker" $(pids_of "moonraker/moonraker.py" "$L")
for p in database misc certs backup; do
    [ -e "$L$PD/$p" ] || continue
    rm -rf "$N$PD/$p"; cp -a "$L$PD/$p" "$N$PD/$p" || die "copying $p failed"
    note "copied printer_data/$p"
done
[ -f "$L$PD/.moonraker.uuid" ] && cp -p "$L$PD/.moonraker.uuid" "$N$PD/"
for s in klipper_mcu timelapse; do grep -qx "$s" "$N$PD/moonraker.asvc" 2>/dev/null || echo "$s" >> "$N$PD/moonraker.asvc"; done
for d in "$PD/gcodes" "$G/timelapse"; do
    [ -d "$L$d" ] || continue
    rm -rf "$N$d"; cp -a -l "$L$d" "$N$d" || die "linking $d failed"
    note "$d: $(find "$N$d" -type f | wc -l) files (hard links, no extra space)"
done
if [ "${NO_HELIXSCREEN:-}" = 1 ]; then echo stock > "$N$G/infimech/screen.conf"; note "touchscreen: stock screen"
else echo helix > "$N$G/infimech/screen.conf"; note "touchscreen: HelixScreen (stock screen as fallback)"; fi
# time zone: TIMEZONE= wins; otherwise one look-up on the internet (ipinfo.io,
# which sees only this network's public address); otherwise UTC and a request
# to the owner at the end of install and verify
if [ -n "${TIMEZONE:-}" ]; then
    tz_ok "$N" "$TIMEZONE" || die "unknown time zone '$TIMEZONE' (example: Europe/Bucharest)"
    tz_set "$N" "$TIMEZONE"; state_set tz "$TIMEZONE given"
    note "time zone: $TIMEZONE (given with TIMEZONE=)"
else
    z=$(tz_lookup)
    if tz_ok "$N" "$z"; then
        tz_set "$N" "$z"; state_set tz "$z found"
        note "time zone: $z (found from this network's internet address via ipinfo.io;"
        note "  wrong, e.g. behind a VPN? change it later with: install.sh timezone Region/City)"
    else
        tz_set "$N" Etc/UTC; state_set tz "Etc/UTC ask"
        note "time zone: UTC - could not be looked up${z:+ (answer: $z)}; see the end of the output"
    fi
fi
sync
mv "$L" "$OLD" || die "renaming $L failed - nothing was switched"
if ! mv "$N" "$L"; then mv "$OLD" "$L"; die "renaming $N failed - the old system is back in place"; fi
date -u '+%F %T' > "$L/.switched-by-installer"
sync
note "/server/tmp       -> new system ($(head -n 1 "$L/.infimech-image"))"
note "/server/tmp_stock -> the old system (kept)"
done_stage 50
