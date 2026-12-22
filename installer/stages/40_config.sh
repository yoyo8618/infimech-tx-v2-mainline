# Stage 40: write the known-good stock config (the same on every printer) in
# the new system and test it with Klipper's offline test print. The old
# config is not used; it stays in config_stock (and in the old system).
say "40. mainline config"
[ -d "$N$PD/config_stock" ] || die "no config_stock in the new system (stage 30)"
I=$G/infimech
mount_new
rm -rf "$N/tmp/infimech-tpl" "$N$PD/config_new"
mkdir -p "$N/tmp/infimech-tpl/config"
cp "$INST/files/make_config.py" "$N/tmp/infimech-tpl/" && cp "$INST"/files/config/*.cfg "$N/tmp/infimech-tpl/config/" ||
    { umount_new; die "config templates missing in the installer"; }
innew /usr/bin/python3 /tmp/infimech-tpl/make_config.py --stock --home $G --templates /tmp/infimech-tpl/config \
    --out $PD/config_new < /dev/null 2>&1 | sed 's/^/      /'
rc=$(innew sh -c "test -f $PD/config_new/printer.cfg && echo 0 || echo 2" < /dev/null)
rm -rf "$N/tmp/infimech-tpl"
[ "$rc" = 0 ] || { umount_new; die "the stock config could not be written (see above). Nothing on the printer was changed."; }
C=$N$PD/config_new
cp "$N$I/clean/moonraker.conf" "$N$I/clean/infimech_moonraker.conf" "$C/" || { umount_new; die "Moonraker config templates missing"; }
printf '%s\n' '# Not used by the mainline config. It exists so that Tina'"'"'s go.sh' \
    '# does not run kamp_init.sh at every boot (it looks for this file).' > "$C/KAMP_Settings.cfg"
rmdir "$N$PD/config" 2>/dev/null; rm -f "$N$PD/config"
ln -s config_new "$N$PD/config" || { umount_new; die "could not link printer_data/config"; }
note "printer_data/config -> config_new; Moonraker config from the image's templates"

note "offline test print with the new config"
rm -rf "$N/tmp/cfgtest" "$N/tmp/check."*
cp -a "$C" "$N/tmp/cfgtest"
sed -i 's/^manage_thresholds: .*/manage_thresholds: off/' "$N/tmp/cfgtest/infimech.cfg"
sed -i 's/^z_offset: .*/z_offset: -1/' "$N/tmp/cfgtest/printer.cfg"   # batch mode: the probe "touches" at position_min
innew sh -c "cd /tmp && $G/klippy-env/bin/python $G/klipper-new/klippy/klippy.py /tmp/cfgtest/printer.cfg \
    -i $I/files/check_print_start.gcode -o /tmp/check.out \
    -d $I/firmware/klipper-v0.14.0-stm32f072-mainboard.dict -d rpi=$G/klipper-host/klipper.dict \
    -l /tmp/check.log > /dev/null 2>&1" < /dev/null
rc=$?
LG=$N/tmp/check.log
fin=$(grep -c '^Exiting (print time' "$LG" 2>/dev/null)
note "exit $rc, unknown commands $(grep -c 'Unknown command' "$LG" 2>/dev/null), finished ${fin:-0}"
mkdir -p "$LOGDIR" && cp "$LG" "$LOGDIR/offline-print.log" 2>/dev/null
rm -rf "$N/tmp/cfgtest" "$N/tmp/check."*
umount_new || die "could not unmount everything in $N"
[ "$rc" = 0 ] && [ "${fin:-0}" -ge 1 ] || {
    grep -vE 'device-tree|dmi/id|git config|^Stats ' "$LOGDIR/offline-print.log" | tail -n 25 | mask | sed 's/^/      /'
    die "the offline test print failed (log: $LOGDIR/offline-print.log)"; }
done_stage 40
