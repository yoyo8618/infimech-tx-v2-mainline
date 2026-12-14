# Info stick (stage 1) for the Infimech TX V2 / Flying Bear S1, mainline setup.
# Tina's /etc/udev/repair.sh sources this file after its md5 check, as root,
# with Tina's root file system already made read-write. This script:
#   1. renames its own folder on the stick, so it runs only once (udev
#      replays plug-in events at every boot);
#   2. writes printer_report.txt to the stick: it only reads the printer,
#      and hides IP and MAC addresses, network names, keys and serials;
#   3. makes Tina's root file system read-only again and ends repair.sh
#      with exit, so no vendor install step runs (nothing is copied, no
#      partition is written, no reboot).
S=${STICK_TEST:-/mnt}      # STICK_TEST: only for testing off the printer
mv "$S/zy3d_files" "$S/zy3d_files.done" 2>/dev/null
sync

R=$S/printer_report.txt
n=1; while [ -e "$R" ]; do n=$((n + 1)); R=$S/printer_report_$n.txt; done
D=/server/tmp
L=$D/home/gem/printer_data/logs

mask() {
  sed -E -e 's/((psk|PSK|password|passwd|pass)"?[ ]*[=:][ ]*).*/\1<HIDDEN>/' \
         -e 's/((ssid|SSID)"?[ ]*:[ ]*).*/\1<HIDDEN>/' \
         -e 's/([0-9]{1,3}\.){3}[0-9]{1,3}/<IP>/g' \
         -e 's/([0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}/<MAC>/g' \
         -e 's/(ssid=).*/\1<HIDDEN>/' \
         -e 's/("[a-z_]*ssid"[ ]*:[ ]*)"[^"]*"/\1"<HIDDEN>"/g' \
         -e 's/((SSID|api_?key|token)[^,;]{0,3}[ =:'"'"'"]+)[^ ,;'"'"'"]+/\1<HIDDEN>/g' \
         -e 's#(serial/by-id/)[^ ,;"'"'"']+#\1<SERIAL>#g' \
         -e 's/(usb-Klipper_[a-z0-9]+_)[0-9A-Fa-f]+/\1<SERIAL>/g' \
         -e 's/(serial[ =:]+)[0-9A-Fa-f]{8,}/\1<SERIAL>/g'
}
sec() { echo; echo "== $*"; }

{
echo "printer_report  (info stick, stage 1)"
echo "clock: $(date -u '+%Y-%m-%d %H:%M:%S UTC')   up $(cut -d' ' -f1 /proc/uptime) s"
echo "(the clock reads 1970 until the printer gets the time from the network)"
sec "Tina"
echo "boot version: $(cat /boot/version 2>/dev/null)"; uname -a
sec "memory and storage"
grep -E 'MemTotal|MemAvailable' /proc/meminfo
df -h 2>/dev/null | grep -vE 'tmpfs|devtmpfs'
sec "mounts"
grep -vE ' (proc|sysfs|devpts|tmpfs|debugfs|configfs|cgroup|mqueue|pstore|securityfs|tracefs) ' /proc/mounts
sec "Debian 12 system on /server"
ls -la /server 2>&1 | head -30
echo "debian_version: $(cat $D/etc/debian_version 2>/dev/null || echo missing)"
ls -la /go.sh $D/home/gem/infimech/screen/helix_run.sh 2>&1
md5sum $D/home/gem/infimech/screen/helix_run.sh 2>/dev/null
sec "processes of interest"
for p in /proc/[0-9]*; do
  c=$(cat $p/comm 2>/dev/null)
  case "$c" in
    FdmPrinter|helix-screen|helix_run.sh|python*|klippy*|moonraker*|nginx|ustreamer|go.sh|kp.sh|svc_loop.sh|dropbear|sshd|wpa_supplicant|udhcpc|ntpd|wifi_monitor|Network_select)
      st=$(awk '{print $22}' $p/stat 2>/dev/null)
      echo "$c pid ${p#/proc/} started $((st / 100)) s after boot: $(tr '\0' ' ' < $p/cmdline 2>/dev/null | cut -c1-160)" ;;
  esac
done | mask
sec "network"
ip addr 2>/dev/null | grep -E '^[0-9]+:|inet ' | mask
ip route 2>/dev/null | mask
cat /proc/net/wireless 2>/dev/null
wpa_cli -i wlan0 status 2>&1 | grep -E 'wpa_state|key_mgmt|freq|ip_address|^ssid' | mask
for r in /sys/class/rfkill/rfkill*; do [ -d "$r" ] && echo "rfkill $(cat $r/name) soft=$(cat $r/soft 2>/dev/null) hard=$(cat $r/hard 2>/dev/null)"; done
sec "Tina Wi-Fi log (/server/wifi_log), last 15 lines"
tail -15 /server/wifi_log 2>/dev/null | mask | sed -E 's#[A-Za-z0-9+/]{12,}={0,2}#<B64>#g'
sec "screen launcher log (screen.log), last 25 lines"
tail -25 $L/screen.log 2>&1 | mask
sec "HelixScreen log, first 3 and last 20 lines"
head -3 $L/helixscreen.log 2>&1 | mask; echo "..."; tail -20 $L/helixscreen.log 2>/dev/null | mask
sec "Klipper log, last 30 lines"
tail -30 $L/klippy.log 2>&1 | mask
sec "Moonraker log, last 20 lines"
tail -20 $L/moonraker.log 2>&1 | mask
sec "USB devices"
for d in /sys/bus/usb/devices/[0-9]*-*; do
  [ -f "$d/idVendor" ] && echo "${d##*/} $(cat $d/idVendor):$(cat $d/idProduct) $(cat $d/product 2>/dev/null)"
done
sec "block devices"
cat /proc/partitions
for b in /sys/block/sd*; do
  [ -d "$b" ] && echo "${b##*/}: $(cat $b/device/vendor 2>/dev/null) $(cat $b/device/model 2>/dev/null) size $(cat $b/size) sectors, removable $(cat $b/removable)  $(readlink $b/device 2>/dev/null | grep -oE 'usb[0-9]+/[0-9.-]+' | head -1)"
done
sec "kernel log, last 40 lines"
dmesg 2>/dev/null | tail -40 | mask
sec "USB hook log (/run/udev.log), last 10 lines"
tail -10 /run/udev.log 2>/dev/null
echo; echo "(end of report)"
} > "$R" 2>&1
sync

[ -n "$STICK_TEST" ] || mount -o ro,remount / 2>/dev/null
sync
exit 0
