# Stage 30: copy this printer's own vendor files and data from the old
# system into the new one. The old system is only read.
say "30. this printer's files into the new system"
[ -f "$N/.infimech-image" ] || die "no unpacked image in $N (stage 20)"
case "$(cat "$L/etc/debian_version" 2>/dev/null)" in 11.*) ;; *) die "$L is not the stock Debian 11 system" ;; esac
grep -q 'which_klipper' "$L$G/kp.sh" 2>/dev/null && die "$L$G/kp.sh is not the stock one - this printer was converted before"
[ -f "$L/go.sh" ] || die "$L/go.sh missing"
[ -d "$L$G/klipper/klippy" ] || die "the stock Klipper ($L$G/klipper) is missing"
[ -d "$L$PD/config" ] && [ ! -L "$L$PD/config" ] || die "$L$PD/config is not the stock config folder"

cp_in() {   # <path inside the systems> [required]
    if [ -e "$L$1" ] || [ -L "$L$1" ]; then
        rm -rf "$N$1"; mkdir -p "$(dirname "$N$1")"
        cp -a "$L$1" "$N$1" || die "copying $1 failed"
        note "copied $1"
    elif [ "${2:-}" = required ]; then die "$L$1 missing"
    else note "not on this printer: $1"; fi
}
# Tina's start file and the vendor flash and KAMP scripts (rollback, stock fallback)
cp_in /go.sh required
cp_in /update_stm32.sh
cp_in /update_stm32_mainboard.sh
cp_in /kamp_init.sh
cp_in /etc/resolv.conf required
# the stock Klipper (Tina's Kilpper_check.sh looks for it; the fallback runs it)
cp_in $G/klipper required
cp_in $G/Klipper-Adaptive-Meshing-Purging
cp_in $G/kamp.tar
cp_in /usr/local/bin/klipper_mcu
# stock start scripts, kept for the fallback
cp -p "$L$G/kp.sh" "$N$G/kp.sh.stock" && cp -p "$L$G/local_mcu.sh" "$N$G/local_mcu.sh.stock" || die "copying the stock start scripts failed"
note "stock kp.sh / local_mcu.sh kept as kp.sh.stock / local_mcu.sh.stock"
# the stock config, used by the stock Klipper and as the source of the new one
rm -rf "$N$PD/config_stock"
cp -a "$L$PD/config" "$N$PD/config_stock" || die "copying the stock config failed"
note "stock config -> printer_data/config_stock ($(ls "$N$PD/config_stock" | wc -l) entries)"
[ -f "$L$PD/saved_variables.cfg" ] && cp -p "$L$PD/saved_variables.cfg" "$N$PD/"
E=$L$PD/systemd/klipper.env
if [ -f "$E" ]; then
    sed 's#/home/gem/printer_data/config/printer.cfg#/home/gem/printer_data/config_stock/printer.cfg#' "$E" > "$N$PD/systemd/klipper.env"
    grep -q config_stock/printer.cfg "$N$PD/systemd/klipper.env" || die "unexpected stock klipper.env"
    note "stock klipper.env -> config_stock"
else
    die "$E missing (the stock Klipper's start settings)"
fi
u=$(grep '^gem:' "$L/etc/passwd" | cut -d: -f3)
[ "$u" = 1000 ] || note "NOTE: user gem has UID $u in the old system, 1000 in the new one (files are owned by root on both)"
done_stage 30
