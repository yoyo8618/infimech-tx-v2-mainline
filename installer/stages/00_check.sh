#!/bin/sh
# Stage 00: read-only check of a printer before the install.
# Runs on Tina (BusyBox sh) as root:
#   sh /server/infimech/installer/install.sh check
# Changes nothing on the printer. The config test writes the stock config
# into the old system's /tmp and removes it again (Tina's go.sh empties that
# folder at every boot anyway).
# Prints PASS / WARN / FAIL lines and a summary. Exit code 0 = ready,
# 1 = at least one FAIL.

UNAME_R=${INFIMECH_UNAME_R:-$(uname -r)}
UNAME_V=${INFIMECH_UNAME_V:-$(uname -v)}

echo "infimech installer check $(cat "$INST/VERSION" 2>/dev/null)  $(date -u '+%Y-%m-%dT%H:%MZ')"

# ---------------------------------------------------------------- Tina
say "1. Tina and kernel"
if grep -q 'Octopus' "$R/etc/issue" 2>/dev/null; then pass tina "Octopus Tina (/etc/issue)"
else fail tina "/etc/issue does not say Octopus - not a TX/S1 Tina system?"; fi

if [ "$UNAME_R" = 4.9.191 ]; then pass kernel "version 4.9.191"
else fail kernel "version $UNAME_R (expected 4.9.191)"; fi

BUILD=$(lookup "$TINA_BUILDS" 2 "$UNAME_V")
BOOTDEV=$(part_dev boot); DTBDEV=$(part_dev dtb)
BOOTMD5=$( [ -n "$BOOTDEV" ] && md5sum "$R/dev/$BOOTDEV" 2>/dev/null | cut -c1-32 )
DTBMD5=$( [ -n "$DTBDEV" ] && md5sum "$R/dev/$DTBDEV" 2>/dev/null | cut -c1-32 )
if [ -z "$BUILD" ]; then
    fail tina-build "unknown kernel build: $UNAME_V (boot $BOOTMD5, dtb $DTBMD5)"
else
    name=$(field "$BUILD" 1); status=$(field "$BUILD" 5)
    if [ "$BOOTMD5" = "$(field "$BUILD" 3)" ] && [ "$DTBMD5" = "$(field "$BUILD" 4)" ]; then
        if [ "$status" = tested ]; then pass tina-build "$name (boot and dtb partitions match)"
        else warn tina-build "$name: known but not yet tested with the installer"; fi
    else
        fail tina-build "$name kernel string, but boot $BOOTMD5 / dtb $DTBMD5 do not match"
    fi
fi

# ---------------------------------------------------------- kernel calls
say "2. Kernel system calls used by the rebuilt glibc"
if [ -x "$L/usr/bin/python3" ] || [ -n "${INFIMECH_INOLD:-}" ]; then
    calls=$(inold /usr/bin/python3 - 2>&1 <<'PY'
import ctypes, sys
libc = ctypes.CDLL(None, use_errno=True)
buf = ctypes.create_string_buffer(512)
out = []
for nr, args in ((397, (-100, b"/", 0x800, 0x7ff, buf)), (398, (0, 0, 0, 0))):
    ctypes.set_errno(0)
    r = libc.syscall(nr, *args)
    out.append("%d:%d:%d" % (nr, r, ctypes.get_errno() if r < 0 else 0))
print(" ".join(out))
PY
)
    if [ "$calls" = "397:-1:22 398:-1:22" ]; then pass syscalls "397 and 398 answer EINVAL, as on the tested printers"
    else fail syscalls "unexpected answers: $calls (expected 397:-1:22 398:-1:22)"; fi
else
    fail syscalls "no python3 in $L - cannot test"
fi

# ------------------------------------------------------------ model
say "3. Model, stock screen and vendor config"
SCR=$(md5 "$R/opt/FdmPrinter"); FWV=$(cat "$R/opt/FWVersion" 2>/dev/null)
e=$(lookup "$STOCK_SCREENS" 1 "$SCR")
MODEL_SCREEN=
if [ -n "$e" ]; then
    MODEL_SCREEN=$(field "$e" 2)
    pass stock-screen "$(field "$e" 2) firmware $(field "$e" 3) (FWVersion file: ${FWV:-none})"
else
    warn stock-screen "unknown stock screen $SCR (FWVersion file: ${FWV:-none}) - please say which printer this is"
fi
PC=$L$G/printer_data/config/printer_config.cfg
HDR=$(head -n 1 "$PC" 2>/dev/null | tr -d '\r')
e=$(lookup "$VENDOR_CONFIGS" 1 "$HDR")
MODEL_CFG=
if [ -n "$e" ]; then
    MODEL_CFG=$(field "$e" 2)
    extra=
    grep -qi '^\[include power_loss_recovery.cfg\]' "$PC" && extra=" with the 1.0.26 power-loss include"
    pass vendor-config "$HDR ($MODEL_CFG)$extra"
else
    warn vendor-config "not a stock vendor config (${HDR:-no first line}): changed or from an unknown firmware. The install replaces it with the stock TX/S1 config; if this printer has changed parts (hotend, extruder, probe, motors), that config may not fit them. Your config stays in the backup. Install only at your own risk."
fi
if [ -n "$MODEL_SCREEN" ] && [ -n "$MODEL_CFG" ] && [ "$MODEL_SCREEN" != "$MODEL_CFG" ]; then
    warn model "stock screen says $MODEL_SCREEN, vendor config says $MODEL_CFG"
fi

# -------------------------------------------------------- boot chain
say "4. Boot chain"
printf '%s\n' "$BOOT_CHAIN" > /tmp/.inst_bc
while IFS='|' read -r f want; do
    have=$(md5 "$R$f")
    if [ "$have" = "$want" ]; then pass boot-chain "$f"
    elif [ -z "$have" ]; then fail boot-chain "$f missing"
    else
        case "$f" in */rcS|*/MountServer) fail boot-chain "$f differs ($have)" ;;
                     *) warn boot-chain "$f differs ($have)" ;; esac
    fi
done < /tmp/.inst_bc
rm -f /tmp/.inst_bc

GO=$(md5 "$L/go.sh")
if [ "$GO" = "$GO_SH_STOCK" ]; then pass go.sh "stock"
elif grep -q 'infimech netblock' "$L/go.sh" 2>/dev/null; then info go.sh "has the vendor-block line of this guide"
elif [ -z "$GO" ]; then fail go.sh "$L/go.sh missing"
else warn go.sh "differs from stock ($GO)"; fi

if [ -f "$R/etc/udev/hotplug-udisk.sh" ]; then
    warn usb-update "Tina installs vendor updates from USB sticks: never plug in a stick with a zy3d_files folder"
else
    info usb-update "no USB-stick update hook"
fi
grep -q 'upstm32.sh' "$L/init-service.sh" 2>/dev/null && info factory "init-service.sh runs upstm32.sh at every boot (factory script; the new system has its own)"
grep -q 'find-acm.sh' "$L/run.sh" 2>/dev/null && info factory "run.sh runs find-acm.sh at every boot (factory script; the new system has its own)"

if ls -d "$S/printer/zy3d_files"* > /dev/null 2>&1; then
    fail vendor-update "a vendor update is waiting in $S/printer - it would be installed at the next boot"
else
    pass vendor-update "no vendor update waiting"
fi

# ------------------------------------------------- current system state
say "5. Current system"
DV=$(cat "$L/etc/debian_version" 2>/dev/null)
CFGDIR=$L$G/printer_data/config
parts=
[ -e "$L$G/klipper-new" ] && parts="$parts klipper-new"
[ -L "$CFGDIR" ] && parts="$parts config-link"
[ -e "$L$G/printer_data/config_new" ] && parts="$parts config_new"
[ -e "$L$G/infimech" ] && parts="$parts infimech"
case "$DV" in
    11.*) if [ -z "$parts" ]; then pass system "stock Debian $DV"; STOCK_SYSTEM=1
          else fail system "Debian $DV, partly converted:$parts - undo the earlier steps first, or ask"; fi ;;
    12.*) if [ -n "$parts" ]; then fail system "already converted (Debian $DV:$parts) - the installer is for stock printers"
          else fail system "Debian $DV without this guide's files - unknown state, please ask"; fi ;;
    *)    fail system "no Debian found in $L (debian_version: ${DV:-missing})" ;;
esac
for d in "$N" "$S/tmp_stock"; do
    [ -e "$d" ] && fail leftovers "$d exists (from an earlier attempt?)"
done
st=$(cat "$STATE" 2>/dev/null | tail -n 1)
[ -n "$st" ] && info installer "earlier installer progress: $st"

# ---------------------------------------------------------- config test
say "6. Config (the install writes the stock config; yours is kept as config_stock)"
F=$INST/files
if [ -f "$F/make_config.py" ] && [ -d "$F/config" ]; then
    T=$L/tmp/infimech-check
    rm -rf "$T"; mkdir -p "$T"
    cp "$F/make_config.py" "$T/" && cp -r "$F/config" "$T/tpl"
    inold /usr/bin/python3 /tmp/infimech-check/make_config.py --stock --home "$G" \
        --templates /tmp/infimech-check/tpl --out /tmp/infimech-check/out > "$T/run.log" 2>&1 < /dev/null
    rc=$?
    if [ $rc = 0 ] && [ -f "$T/out/printer.cfg" ]; then
        pass config "the stock config can be written"
        info config "your own changes (and calibration) are not carried over: make them after the install; your config stays in printer_data/config_stock"
    else
        fail config "the stock config could not be written (exit $rc):"; tail -n 15 "$T/run.log" | mask | sed 's/^/      /'
    fi
    rm -rf "$T"
else
    fail config "installer files incomplete (files/make_config.py, files/config)"
fi

# ------------------------------------------------------------- STM32
say "7. Motor board (STM32)"
BYID=$R/dev/serial/by-id
if [ -e "$BYID/$STOCK_SERIAL" ]; then pass stm32 "on USB with the stock firmware name"
else
    other=$(ls "$BYID" 2>/dev/null | grep 'stm32f072xb' | head -n 1)
    # Another Klipper firmware (USB name with the chip ID): seen on an S1 spare
    # board after a factory reset. Fine: stage 45 enters DFU with the GPIOs,
    # not through the firmware, saves whatever is there and flashes mainline;
    # rollback puts the saved one back.
    if [ -n "$other" ]; then warn stm32 "on USB as $(echo "$other" | mask): a Klipper firmware, but not the stock name (factory firmware or flashed earlier). The install saves it before flashing; rollback puts it back"
    else fail stm32 "not found on USB ($BYID)"; fi
fi
if [ -f "$L/updatestm32" ]; then pass stm32-marker "updatestm32 marker present"
else fail stm32-marker "updatestm32 marker missing: go.sh would flash the stock firmware at the next boot"; fi
U=$L/update_stm32.sh
if [ -f "$U" ]; then
    if grep -q 'echo 228' "$U" && grep -q 'echo 142' "$U"; then pass flash-pins "vendor flash script uses GPIO 228 (BOOT0) and 142 (RESET)"
    else warn flash-pins "vendor update_stm32.sh does not use GPIO 228/142"; fi
else
    info flash-pins "no vendor update_stm32.sh (the installer uses GPIO 228/142, as on all printers seen)"
fi

# ---------------------------------------------------- vendor block
say "8. Kernel modules for the vendor-server block"
K=$R/lib/modules/$UNAME_R
for m in iptable_filter ipt_REJECT; do
    if [ -n "$(find "$K" -name "$m.ko" 2>/dev/null | head -n 1)" ]; then pass modules "$m.ko"
    else warn modules "$m.ko missing - the vendor block would not work"; fi
done

# ------------------------------------------- space, idle, network
say "9. Space, printer state, network"
if grep -q " /server ext4 rw" "$R/proc/mounts" 2>/dev/null; then pass server-fs "/server is mounted read-write"
else fail server-fs "/server is not mounted read-write"; fi
free=$(df -k "$S" 2>/dev/null | tail -n 1 | awk '{print $4}')
# an image archive already copied to the printer uses part of NEED_MB already
need=$NEED_MB; arcnote=
for f in "$INST"/image/infimech-deb12-*.tar.gz "$IMGDIR"/infimech-deb12-*.tar.gz; do
    [ -f "$f" ] || continue
    amb=$(( $(wc -c < "$f") / 1048576 )); need=$((NEED_MB - amb)); arcnote=", image archive already here"; break
done
if [ -n "$free" ] && [ "$free" -ge $((need * 1024)) ]; then pass space "$((free / 1024)) MB free on /server (needs $need$arcnote)"
else fail space "$(( ${free:-0} / 1024 )) MB free on /server, needs $need$arcnote - delete old G-code or timelapse files (after the backup)"; fi

pstate=$(inold /usr/bin/python3 -c '
import json, urllib.request
try:
    r = urllib.request.urlopen("http://127.0.0.1:7125/printer/objects/query?print_stats=state", timeout=5)
    print(json.load(r)["result"]["status"]["print_stats"]["state"])
except Exception:
    print("unknown")' < /dev/null 2>/dev/null)
case "$pstate" in
    standby|complete|cancelled|error) pass printer "idle ($pstate)" ;;
    printing|paused) fail printer "$pstate - run the install when the printer is idle" ;;
    *) warn printer "state unknown (Moonraker not answering?)" ;;
esac

code=$(inold curl -s -o /dev/null -w '%{http_code}' --max-time 20 https://github.com < /dev/null 2>/dev/null)
case "$code" in
    2??|3??) pass internet "GitHub reachable from the printer" ;;
    *) warn internet "GitHub not reachable from the printer (HTTP ${code:-none}) - the image must come from the PC" ;;
esac
route=$(awk '$2 == "00000000" {print $1; exit}' "$R/proc/net/route" 2>/dev/null)
info network "default route over ${route:-unknown}"

# ------------------------------------------------------------ camera
if [ "${CAMERA:-}" = 0 ]; then info camera "not set up (CAMERA=0)"
elif [ -e "$R/dev/video0" ]; then info camera "USB camera found: set up after the install (Wi-Fi 640x480 at 10 fps, Ethernet the largest size; CAMERA=0 skips it)"
else info camera "no USB camera (one can be added after the install)"; fi

# ------------------------------------------------------------ summary
say "Summary"
echo "PASS $NPASS   WARN $NWARN   FAIL $NFAIL"
if [ "$NFAIL" -gt 0 ]; then
    echo "NOT READY: fix the FAIL lines first, or send this output in an Issue."
    exit 1
fi
[ "$NWARN" -gt 0 ] && echo "READY, with warnings: read the WARN lines." || echo "READY."
exit 0
