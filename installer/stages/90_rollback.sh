# Stage 90: back to the system and motor-board firmware from before the install.
# Order (changed 2026-11-30, after S1 A): the firmware first, while the
# system at /server/tmp still has /dev mounted, then the swap of the systems.
say "90. rollback"
SAVED=$BACKUP/stm32-flash-before-install.bin
SWITCHED=; [ -f "$L/.switched-by-installer" ] && SWITCHED=1
if [ -n "$SWITCHED" ]; then
    [ -d "$OLD" ] || die "the old system ($OLD) is missing - restore it from the PC backup"
    [ -f "$OLD/updatestm32" ] || die "updatestm32 marker missing in $OLD"
    [ -e "$N" ] && die "$N exists - move it away first (mv $N $S/deb12.old)"
    stop_pids "Klipper" $(pids_of "klipper-new/klippy/klippy.py")
    stop_pids "host MCU" $(pids_of "klipper-host/klipper.elf")
fi

# 1. motor board
if [ "$(state_get 45 | cut -d' ' -f1)" = rolled-back ]; then
    note "motor board: already rolled back"
elif is_done 45 || [ -s "$SAVED" ]; then
    if [ -s "$SAVED" ] && [ "$(md5sum "$SAVED" | cut -c1-32)" = "$(cat "$SAVED.md5" 2>/dev/null)" ]; then
        note "flashing back the firmware saved before the install"
        gpio_out() { [ -d "$GPIO/gpio$1" ] || echo "$1" > "$GPIO/export"; echo "$2" > "$GPIO/gpio$1/direction"; }
        reset_stm32() { gpio_out $RESET high; gpio_out $BOOT0 low; echo "$1" > "$GPIO/gpio$BOOT0/value"
                        echo 0 > "$GPIO/gpio$RESET/value"; sleep 0.1; echo 1 > "$GPIO/gpio$RESET/value"; }
        dfu_present() { inold dfu-util -l 2>/dev/null < /dev/null | grep -q '0483:df11'; }
        SYSMNT=
        if ! sys_mounted "$L"; then
            mount_sys "$L" || die "could not mount /dev, /proc, /sys into $L - power-cycle and run rollback again"
            SYSMNT=1; note "mounted /dev, /proc, /sys into $L for dfu-util (no power-on since the last swap)"
        fi
        T=$L/tmp/infimech-fw; rm -rf "$T"; mkdir -p "$T" "$LOGDIR"; cp "$SAVED" "$T/saved.bin"
        reset_stm32 1; sleep 0.5
        i=0; until dfu_present; do i=$((i + 1)); [ $i -ge 20 ] && break; sleep 0.5; done
        dfu_present || die "the STM32 did not enter DFU mode - power-cycle and run rollback again"
        inold dfu-util -d 0483:df11 -a 0 -s 0x08000000 -D /tmp/infimech-fw/saved.bin < /dev/null >> "$LOGDIR/flash.log" 2>&1 \
            || die "writing the saved firmware failed (the STM32 stays in its bootloader, safe) - run rollback again"
        inold dfu-util -d 0483:df11 -a 0 -s 0x08000000:131072 -U /tmp/infimech-fw/check.bin < /dev/null >> "$LOGDIR/flash.log" 2>&1 \
            && cmp "$T/saved.bin" "$T/check.bin" > /dev/null || die "verify of the saved firmware failed - run rollback again"
        reset_stm32 0; sleep 0.5
        echo $BOOT0 > "$GPIO/unexport" 2>/dev/null; echo $RESET > "$GPIO/unexport" 2>/dev/null
        rm -rf "$T"
        [ -n "$SYSMNT" ] && umount_sys "$L"
        state_set 45 rolled-back
        note "motor board: firmware from before the install is back (verified)"
    elif { [ -n "$SWITCHED" ] && [ -f "$OLD$G/klipper/stm32_mainboard.bin" ] && [ -f "$OLD/update_stm32.sh" ]; } ||
         { [ -z "$SWITCHED" ] && [ -f "$L$G/klipper/stm32_mainboard.bin" ] && [ -f "$L/update_stm32.sh" ]; }; then
        # no read-out: the old system's go.sh flashes its stock file at the next power-on
        if [ -n "$SWITCHED" ]; then rm -f "$OLD/updatestm32"; else rm -f "$L/updatestm32"; fi
        state_set 45 rolled-back-at-boot
        note "motor board: Tina's go.sh flashes the stock firmware at the next power-on (marker removed)"
    else
        die "no saved firmware and no stock firmware file - flash the stock firmware from the PC backup"
    fi
fi

# 2. the systems
if [ -n "$SWITCHED" ]; then
    sync
    mv "$L" "$N" || die "renaming $L failed (the motor board is already rolled back - run rollback again)"
    if ! mv "$OLD" "$L"; then mv "$N" "$L"; die "renaming $OLD failed - run rollback again"; fi
    rm -f "$N/.switched-by-installer"
    state_set 50 rolled-back
    note "/server/tmp -> the old system again; the new one is kept as $N"
elif [ "$(state_get 50 | cut -d' ' -f1)" = rolled-back ]; then
    note "systems: already rolled back (/server/tmp is the old system)"
else
    note "the system was not switched"
fi
note "ROLLED BACK. Power the printer off and on with its button."
