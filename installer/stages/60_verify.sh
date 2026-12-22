# Stage 60: after the power cycle - is the new system running as it should?
# BENCH=1: a board without heaters/sensors; Klipper errors from missing
# hardware ("ADC out of range", TMC, bed sensor) are accepted.
say "60. checking the new system after the power cycle"
[ -f "$L/.switched-by-installer" ] && [ -f "$L/.infimech-image" ] || die "/server/tmp is not the new system (stage 50 not done?)"
ok=1
sel=$(tail -n 1 "$L$PD/logs/boot_select.log" 2>/dev/null)
case "$sel" in *": new "*) pass boot "the new Klipper was chosen at power-on" ;;
    *) fail boot "boot selection: ${sel:-no log} (expected 'new')"; ok=0 ;; esac
q() { inold /usr/bin/python3 - "$1" 2>/dev/null <<'PY'
import json, sys, urllib.request
try:
    print(json.dumps(json.load(urllib.request.urlopen("http://127.0.0.1:7125" + sys.argv[1], timeout=10))["result"]))
except Exception as e:
    print(json.dumps({"error": str(e)}))
PY
}
jget() { inold /usr/bin/python3 -c 'import json,sys; d=json.loads(sys.argv[1])
for k in sys.argv[2].split("."):
    d = d.get(k, {}) if isinstance(d, dict) else {}
print(d if d != {} else "")' "$1" "$2" < /dev/null; }
st=; i=0
while [ $i -lt "${VERIFY_WAIT:-30}" ]; do
    info=$(q /server/info); st=$(jget "$info" klippy_state)
    [ "$st" = ready ] && break
    i=$((i + 1)); sleep 2
done
if [ -z "$st" ]; then fail moonraker "Moonraker does not answer"; ok=0
else
    pass moonraker "Moonraker $(jget "$info" moonraker_version) answers"
    msg=$(jget "$(q /printer/info)" state_message | head -n 1)
    if [ "$st" = ready ]; then pass klipper "Klipper is ready"
    elif [ "${BENCH:-}" = 1 ] && echo "$msg" | grep -q -i -E 'ADC out of range|tmc|bed.sensor|infimech'; then
        warn klipper "Klipper: $st - '$msg' (bench mode: expected without the printer's hardware)"
    else fail klipper "Klipper: $st - $msg"; ok=0; fi
fi
mcu=$(q '/printer/objects/query?mcu&mcu%20rpi')
v1=$(jget "$mcu" "status.mcu.mcu_version"); v2=$(jget "$mcu" "status.mcu rpi.mcu_version")
[ -n "$v1" ] && pass mcu "motor board firmware $v1" || { [ "${BENCH:-}" = 1 ] && warn mcu "motor board version not reported" || { fail mcu "motor board version not reported"; ok=0; }; }
[ -n "$v2" ] && pass mcu-rpi "host MCU $v2" || warn mcu-rpi "host MCU version not reported"
code=$(inold curl -s -o /dev/null -w '%{http_code}' --max-time 10 http://127.0.0.1/ < /dev/null 2>/dev/null)
[ "$code" = 200 ] && pass fluidd "Fluidd answers on port 80" || { fail fluidd "Fluidd: HTTP ${code:-none}"; ok=0; }
# Moonraker's database was copied from the old system (stage 50) with its
# cached list of system package updates, which belongs to the old Debian.
# Ask Moonraker to read the list again (apt update; needs internet; never fatal).
pq() { inold /usr/bin/python3 - "$1" 2>/dev/null <<'PY'
import json, sys, urllib.request
try:
    r = urllib.request.Request("http://127.0.0.1:7125" + sys.argv[1], data=b"", method="POST")
    print(json.dumps(json.load(urllib.request.urlopen(r, timeout=180))["result"]))
except Exception as e:
    print(json.dumps({"error": str(e)}))
PY
}
if [ "$st" = ready ] || [ "${BENCH:-}" = 1 ]; then
    r=$(pq '/machine/update/refresh?name=system')
    e=$(jget "$r" error)
    if [ -z "$e" ]; then
        n=$(jget "$(q /machine/update/status)" "version_info.system.package_count")
        pass packages "system package list read again (${n:-?} updates offered)"
    else
        warn packages "system package list not refreshed ($e); Fluidd → Update manager → refresh does it later"
    fi
fi
if [ "$(cat "$L$G/infimech/screen.conf" 2>/dev/null)" = helix ]; then
    [ -n "$(pids_of helix-screen)" ] && pass screen "HelixScreen is running" || warn screen "HelixScreen is not running (the stock screen may have taken over; see printer_data/logs)"
fi
state_set 60 "$([ $ok = 1 ] && echo "done" || echo failed)"
[ $ok = 1 ] || die "the new system does not run as it should - send this output. Way back: install.sh rollback"
echo "$(ts) stage 60 done"
