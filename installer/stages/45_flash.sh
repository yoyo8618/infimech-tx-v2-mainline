# Stage 45: save the motor board's current (stock) firmware, then flash the
# mainline Klipper firmware. Uses the old system's dfu-util; the STM32 is
# put into its ROM bootloader with GPIO 228 (BOOT0) and 142 (RESET), as the
# vendor's update_stm32.sh does.
say "45. motor board (STM32)"
FW=$INST/files/firmware/$FWNAME
CFG=$N$PD/config_new/printer_config.cfg
STOCK_SER=$BYID/$STOCK_SERIAL
SAVED=$BACKUP/stm32-flash-before-install.bin
FLASH_SIZE=131072
[ -f "$CFG" ] || die "no config_new in the new system (stage 40)"
[ -f "$FW" ] && [ -f "$FW.md5" ] || die "firmware $FWNAME missing in the installer"
[ "$(md5sum "$FW" | cut -c1-32)" = "$(cut -c1-32 "$FW.md5")" ] || die "firmware checksum mismatch"
[ -f "$L/updatestm32" ] && [ -f "$N/updatestm32" ] || die "updatestm32 marker missing (Tina would flash the stock firmware at the next boot)"
inold sh -c 'command -v dfu-util' > /dev/null 2>&1 || die "dfu-util missing in the old system"
[ -w "$GPIO/export" ] || die "$GPIO/export not writable"

gpio_out() { [ -d "$GPIO/gpio$1" ] || echo "$1" > "$GPIO/export"; echo "$2" > "$GPIO/gpio$1/direction"; }
reset_stm32() {   # <boot0 value>
    gpio_out $RESET high; gpio_out $BOOT0 low
    echo "$1" > "$GPIO/gpio$BOOT0/value"
    echo 0 > "$GPIO/gpio$RESET/value"; sleep 0.1; echo 1 > "$GPIO/gpio$RESET/value"
}
gpio_release() { echo $BOOT0 > "$GPIO/unexport" 2>/dev/null; echo $RESET > "$GPIO/unexport" 2>/dev/null; }
dfu_present() { inold dfu-util -l 2>/dev/null < /dev/null | grep -q '0483:df11'; }
new_serial() { for s in "$BYID"/usb-Klipper_stm32f072xb_*-if00; do [ -e "$s" ] && [ "$s" != "$STOCK_SER" ] && echo "$s"; done; }

if [ -e "$STOCK_SER" ]; then note "STM32 on USB with the stock firmware"
elif [ -n "$(new_serial)" ]; then note "STM32 on USB as $(new_serial | mask) (not the stock name) - it is saved, then replaced"
elif dfu_present; then note "STM32 is in its ROM bootloader (an earlier flash did not finish)"
else die "the STM32 is not on USB"; fi
require_idle
note "stopping the stock Klipper and host MCU program"
stop_pids "stock Klipper" $(pids_of "$G/klipper/klippy/klippy.py")
stop_pids "stock host MCU" $(pids_of "/usr/local/bin/klipper_mcu")

T=$L/tmp/infimech-fw; rm -rf "$T"; mkdir -p "$T" "$BACKUP" "$LOGDIR"
cp "$FW" "$T/fw.bin"
DLOG=$LOGDIR/flash.log
# dfu-util runs in the system at /server/tmp, which needs /dev mounted (lib/common.sh)
SYSMNT=
if ! sys_mounted "$L"; then
    mount_sys "$L" || die "could not mount /dev, /proc, /sys into $L - power-cycle and run again"
    SYSMNT=1; note "mounted /dev, /proc, /sys into $L for dfu-util (no power-on since the last swap)"
fi
note "entering the ROM bootloader"
reset_stm32 1; sleep 0.5
i=0; until dfu_present; do i=$((i + 1)); [ $i -ge 20 ] && break; sleep 0.5; done
dfu_present || { reset_stm32 0; gpio_release; die "the STM32 did not enter DFU mode; it was restarted with its old firmware. Power-cycle to return to normal."; }

if [ -s "$SAVED" ]; then
    note "firmware from before the install already saved: $SAVED"
else
    note "saving the current firmware (whole flash, $FLASH_SIZE bytes)"
    inold dfu-util -d 0483:df11 -a 0 -s 0x08000000:$FLASH_SIZE -U /tmp/infimech-fw/saved.bin < /dev/null > "$DLOG" 2>&1 \
        || { tail -n 10 "$DLOG"; reset_stm32 0; gpio_release; die "reading the current firmware failed - nothing was written, the old firmware runs again"; }
    sz=$(wc -c < "$T/saved.bin" | tr -d ' ')
    [ "$sz" = $FLASH_SIZE ] || { reset_stm32 0; gpio_release; die "read $sz bytes instead of $FLASH_SIZE - nothing was written"; }
    used=$(head -c 4096 "$T/saved.bin" | tr -d '\377' | wc -c | tr -d ' ')
    [ "$used" -gt 0 ] || { reset_stm32 0; gpio_release; die "the read-out is empty (all 0xFF) - nothing was written"; }
    cp "$T/saved.bin" "$SAVED" && md5sum "$SAVED" | cut -c1-32 > "$SAVED.md5" || die "could not store the read-out"
    note "saved: $SAVED (md5 $(cat "$SAVED.md5"))"
fi

note "writing $FWNAME"
inold dfu-util -d 0483:df11 -a 0 -s 0x08000000 -D /tmp/infimech-fw/fw.bin < /dev/null >> "$DLOG" 2>&1 || {
    tail -n 15 "$DLOG"
    die "write failed. The STM32 stays in its ROM bootloader (safe, outputs off). Run the install again, or rollback."; }
FWSIZE=$(wc -c < "$FW" | tr -d ' ')
inold dfu-util -d 0483:df11 -a 0 -s 0x08000000:"$FWSIZE" -U /tmp/infimech-fw/readback.bin < /dev/null >> "$DLOG" 2>&1 \
    || die "read-back failed. The STM32 stays in its ROM bootloader (safe). Run the install again."
cmp "$T/fw.bin" "$T/readback.bin" > /dev/null || die "VERIFY FAILED. The STM32 stays in its ROM bootloader (safe). Run the install again."
note "verify OK ($FWSIZE bytes identical)"
reset_stm32 0; sleep 0.5; gpio_release
i=0
until [ -n "$(new_serial)" ]; do
    i=$((i + 1)); [ $i -ge 30 ] && { ls "$BYID" 2>&1 | mask; die "the STM32 did not come back on USB with the mainline firmware. Power-cycle and send this output."; }
    sleep 0.5
done
SER=$(new_serial)
[ "$(echo "$SER" | grep -c .)" = 1 ] || die "more than one Klipper board on USB: $(echo $SER | mask)"
note "STM32 back on USB: $(echo "$SER" | mask)"
rm -rf "$T"
SER_IN=${SER#$R}
cp -p "$CFG" "$CFG.bak-flash"
awk -v s="$SER_IN" '/^\[mcu\]/ {m=1} /^\[/ && !/^\[mcu\]/ {m=0}
     m && /^serial[ \t]*:/ {print "serial: " s; next} {print}' "$CFG.bak-flash" > "$CFG.new"
grep -q "^serial: $SER_IN\$" "$CFG.new" || die "could not write the serial into config_new"
mv "$CFG.new" "$CFG"; rm -f "$CFG.bak-flash"
sync
note "[mcu] serial set in config_new"
[ -n "$SYSMNT" ] && umount_sys "$L"
done_stage 45
