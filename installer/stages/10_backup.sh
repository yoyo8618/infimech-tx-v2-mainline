# Stage 10: a small backup on the printer (start files, config, checksums).
# Changes only /server/infimech/backup/. The old system itself is kept whole
# (stage 50 renames it to /server/tmp_stock) and stage 45 saves the stock
# motor-board firmware here too; the end of the install says how to copy
# this folder to the PC.
say "10. backup"
B=$BACKUP/$(date -u +%Y%m%d-%H%M%S)
mkdir -p "$B/server_tmp" "$B/config" || die "cannot create $B"
for f in go.sh init-service.sh run.sh shutdown.sh kamp_init.sh update_stm32.sh update_stm32_mainboard.sh upstm32.sh find-acm.sh; do
    [ -f "$L/$f" ] && cp -p "$L/$f" "$B/server_tmp/"
done
for f in kp.sh local_mcu.sh moon.sh; do [ -f "$L$G/$f" ] && cp -p "$L$G/$f" "$B/server_tmp/"; done
cp -a "$L$PD/config/." "$B/config/" 2>/dev/null || die "copying the config failed"
cp -p "$L$PD/systemd/"*.env "$B/" 2>/dev/null
{
    echo "made: $(date -u '+%F %T') UTC by installer $(cat "$INST/VERSION")"
    echo "kernel: $(uname -r) $(uname -v)"
    for p in boot-resource env boot dtb; do
        d=$(part_dev "$p"); [ -n "$d" ] && echo "partition $p ($d): $(md5sum "$R/dev/$d" 2>/dev/null | cut -c1-32)"
    done
    for f in /etc/inittab /etc/init.d/rcS /opt/FdmPrinter /opt/FWVersion; do echo "$f: $(md5 "$R$f")"; done
} > "$B/README.txt"
du -sh "$B" | sed 's/^/      size: /'
echo "$B" > "$STATE_DIR/last_backup"
note "small backup: $B (the old system itself is also kept, as /server/tmp_stock)"
done_stage 10
