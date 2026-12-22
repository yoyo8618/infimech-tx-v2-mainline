#!/bin/bash
# Runs "install.sh check" against fake Tina trees. Test machine only.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
INSTSRC=$(dirname "$HERE")
TB=${W:-/tmp}/tina-bin-$$
sh "$(dirname "$0")/make_tina_bin.sh" "$TB" || exit 1
W=${W:-/tmp/itest}
rm -rf "$W"; mkdir -p "$W"
# The STM32 firmware is a release download, not in git: without it, the
# bundle gets a stand-in (the tests never flash a real board)
FWARG=
if [ ! -f "$(dirname "$INSTSRC")/firmware/klipper-v0.14.0-stm32f072-mainboard.bin" ]; then
    FWD=$W-firmware; FWF=klipper-v0.14.0-stm32f072-mainboard
    rm -rf "$FWD"; mkdir -p "$FWD"
    echo "stand-in firmware for the tests" > "$FWD/$FWF.bin"; echo '{}' > "$FWD/$FWF.dict"
    (cd "$FWD" && md5sum "$FWF.bin" > "$FWF.bin.md5")
    FWARG="--firmware $FWD"
fi
sh "$INSTSRC/make_bundle.sh" "$W/bundle" $FWARG > /dev/null || exit 1

run() {   # kind, expected exit code, extra env...
    kind=$1; want=$2; shift 2
    R=$W/$kind; I=$W/inst-$kind
    vals=$(env "$@" python3 "$HERE/make_fake_tina.py" "$R" "${FAKE_KIND:-$kind}")
    cp -r "$W/bundle/installer" "$I"
    eval "$(echo "$vals" | head -n 1)"
    chain=$(echo "$vals" | sed -n 's/^CHAIN //p')
    python3 - "$I/data/supported.conf" "$BOOT" "$DTB" "$SCREEN" "$GO" "$chain" "${FAKE_KIND:-$kind}" <<'PY'
import re, sys
p, boot, dtb, screen, go, chain, kind = sys.argv[1:]
s = open(p).read()
model = 'TX' if kind == 'tx' or kind == 'converted' else 'S1'
s = re.sub(r"TINA_BUILDS='.*?'", "TINA_BUILDS='fake|#1 FAKE|%s|%s|tested'" % (boot, dtb), s, flags=re.S)
s = re.sub(r"STOCK_SCREENS='.*?'", "STOCK_SCREENS='%s|%s|9.9.9'" % (screen, model), s, flags=re.S)
s = re.sub(r"BOOT_CHAIN='.*?'", "BOOT_CHAIN='%s'" % chain, s, flags=re.S)
s = re.sub(r"GO_SH_STOCK=\S+", "GO_SH_STOCK=" + go, s)
open(p, 'w').write(s)
PY
    out=$W/$kind.out
    env INFIMECH_ROOT="$R" INFIMECH_INOLD="$HERE/fake_inold.sh" INFIMECH_UNAME_R=4.9.191 \
        INFIMECH_UNAME_V="#1 FAKE" PATH="$TB" "$@" \
        busybox sh "$I/install.sh" check > "$out" 2>&1
    rc=$?
    if [ "$rc" = "$want" ]; then echo "ok    $kind (exit $rc) $(grep '^PASS .* WARN' "$out")"
    else echo "FAIL  $kind: exit $rc, wanted $want"; fi
}

run tx 0
run s1 0
run s1-126 0
run s1-owner 0   # owner-edited config: fine, the install writes the stock config
FAKE_KIND=s1 run s1-factory-mcu 0 FAKE_MCU=3B0041000B51333236363838   # motor board with the chip ID as USB name: WARN
run converted 1
FAKE_KIND=tx run tx-printing 1 FAKE_PSTATE=printing
FAKE_KIND=tx run tx-syscalls 1 FAKE_SYSCALLS="397:-1:38 398:-1:38"
FAKE_KIND=tx run tx-nonet 0 FAKE_HTTP=000
