#!/bin/sh
# tx_followup.sh - read-only follow-up to tx_survey.sh for an Infimech TX V2.
# Changes nothing. Chip IDs, long hex IDs and IP addresses are masked.
# Run from a PC (cmd or a Linux shell), in the folder that holds this file:
#   ssh root@<PRINTER_IP> "sh -s" < tx_followup.sh > tx_followup.txt 2>&1
# Then send tx_followup.txt.

L=/server/tmp
C=$L/home/gem/printer_data/config
mask() {
    sed -E -e 's/[0-9A-Fa-f]{16,}/<ID>/g' \
           -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/<IP>/g'
}
sec() { echo; echo "===== $1"; }

{
echo "tx_followup v1  $(date -u +%Y-%m-%dT%H:%MZ)"
echo "uname: $(uname -r -v)"

sec "1. Kernel: system calls 397 / 398 (decide whether Debian 12 needs the rebuilt glibc)"
if [ -x $L/usr/bin/python3 ]; then
chroot $L /usr/bin/python3 - <<'PY'
import ctypes, os
libc = ctypes.CDLL(None, use_errno=True)
buf = ctypes.create_string_buffer(512)
def t(name, nr, *a):
    ctypes.set_errno(0)
    r = libc.syscall(nr, *a)
    e = ctypes.get_errno()
    print("%-44s -> %d %s" % (name, r, os.strerror(e) if r < 0 else "(ok)"))
t("statx(AT_FDCWD, '/', NO_AUTOMOUNT, BASIC)", 397, -100, b"/", 0x800, 0x7ff, buf)
t("statx(AT_FDCWD, '/', 0, 0)", 397, -100, b"/", 0, 0, buf)
t("syscall 398 (rseq on newer kernels)", 398, 0, 0, 0, 0)
t("syscall 9999 (does not exist)", 9999, 0, 0, 0, 0)
PY
else
    echo "no python3 in $L"
fi

sec "2. Kernel modules"
K=/lib/modules/$(uname -r)
echo "folder: $K ($(find $K -name '*.ko' 2>/dev/null | wc -l) modules)"
for m in iptable_filter ipt_REJECT nf_reject_ipv4 xt_multiport xt_comment uvcvideo videobuf2_vmalloc videodev; do
    f=$(find $K -name "$m.ko" 2>/dev/null | head -n 1)
    if [ -n "$f" ]; then echo "$m: present"; else echo "$m: missing"; fi
done
echo "--- loaded"; cut -d' ' -f1 /proc/modules | tr '\n' ' '; echo
echo "--- ip_tables tables"; cat /proc/net/ip_tables_names 2>/dev/null || echo "(none)"
echo "--- all module names"; find $K -name '*.ko' 2>/dev/null | sed 's#.*/##' | sort | tr '\n' ' '; echo
echo "--- video devices"; ls /dev/video* 2>/dev/null || echo "(none)"

sec "3. Vendor scripts called at boot inside the Debian system"
for f in $L/init-service.sh $L/run.sh; do
    echo "--- $f"; grep -v '^[[:space:]]*#' "$f" 2>/dev/null | grep -v '^[[:space:]]*$'
done
for f in $L/upstm32.sh $L/find-acm.sh $L/update_stm32.sh; do
    if [ -f "$f" ]; then
        echo "--- $f (md5 $(md5sum "$f" | cut -c1-32))"
        mask < "$f"
    else
        echo "--- $f (missing)"
    fi
done
echo "--- firmware files the scripts may use"
ls -la $L/*.bin $L/home/gem/*.bin $L/home/gem/klipper/*.bin 2>/dev/null | awk '{print $5, $6, $7, $8, $NF}' | mask

sec "4. Vendor printer config (IDs masked)"
echo "--- files in printer_data/config"; ls -la $C/ 2>/dev/null | awk 'NR>1 {print $1, $5, $NF}'
for f in printer_config.cfg printer.cfg; do
    echo "--- $f (md5 $(md5sum $C/$f 2>/dev/null | cut -c1-32))"
    [ -f "$C/$f" ] && mask < "$C/$f"
done

echo; echo "===== end of follow-up"
} 2>&1
