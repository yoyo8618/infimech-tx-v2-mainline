# Network rescue stick for the Infimech TX V2 / Flying Bear S1, mainline setup.
# For a printer you cannot reach. With the printer idle it:
#   1. saves Tina's Wi-Fi files and the launcher to the stick (rescue_backup);
#   2. if wifi.txt is on the stick: adds or updates that network and joins it;
#   3. starts SSH if it is not running;
#   4. puts back the HelixScreen launcher (helix_run.sh version 5) if the
#      installed one is missing or different (old copy kept);
#   5. writes rescue_report.txt (addresses, names and keys hidden).
# It refuses to change anything while a print is running.
Z0=${STICK_TEST:-/mnt}/zy3d_files
. "$Z0/lib.sh"
stick_start rescue
H=$D/home/gem
V5_MD5=9350618a1452f03de5d7f516235ddf33
state=$(print_state)
log "network rescue stick, print state: $state"
if [ "$state" = printing ] || [ "$state" = paused ]; then
    log "a print is running or paused: nothing changed"
    stick_end
fi
screen_take
screen_show working

# 1. backup first
B=$(newdir "$S/rescue_backup")
archive "$B" tina_wifi $T wpa_supplicant.conf wpa_supplicant.conf.before-helix system.ini wifi_current_save
[ -f $H/infimech/screen/helix_run.sh ] && cp -p $H/infimech/screen/helix_run.sh "$B/" && log "launcher copied to $(basename "$B")"

# 2. Wi-Fi from wifi.txt (ssid=..., password=...; Windows line ends allowed)
W=$S/wifi.txt
wcli() { wpa_cli -i wlan0 "$@" 2>&1; }
if [ -f "$W" ]; then
    ssid=$(sed -n 's/\r$//; s/^ssid=//p' "$W" | head -1)
    pw=$(sed -n 's/\r$//; s/^password=//p' "$W" | head -1)
    if [ -z "$ssid" ]; then
        log "wifi.txt: no ssid= line"
    elif [ -n "$pw" ] && { [ ${#pw} -lt 8 ] || [ ${#pw} -gt 63 ]; }; then
        log "wifi.txt: the password must have 8 to 63 characters (has ${#pw})"
    elif echo "$pw" | grep -q '"'; then
        log "wifi.txt: passwords with a double quote are not supported"
    else
        if [ -z "$(pidof wpa_supplicant)" ]; then
            # Tina's own command line (seen on a running TX), without -d
            log "wifi: wpa_supplicant not running, starting it"
            ifconfig wlan0 up 2>>"$R"
            wpa_supplicant -B -i wlan0 -c $T/wpa_supplicant.conf -C /var/run/wpa_supplicant >> "$R" 2>&1
            sleep 3
        fi
        if [ -z "$(ps | grep -v grep | grep 'udhcpc -i wlan0')" ]; then
            udhcpc -i wlan0 -b -p /run/udhcpc_wlan0.pid >/dev/null 2>&1 && log "wifi: udhcpc started for wlan0"
        fi
        hex=$(printf '%s' "$ssid" | od -An -tx1 | tr -d ' \n')
        id=$(wcli list_networks | tail -n +2 | awk -F'\t' -v s="$ssid" '$2 == s {print $1; exit}')
        if [ -n "$id" ]; then log "wifi: network already known (id $id), updating it"
        else id=$(wcli add_network | tail -1); log "wifi: added network id $id"; fi
        wcli set_network "$id" ssid "$hex" >/dev/null
        wcli set_network "$id" scan_ssid 1 >/dev/null
        if [ -n "$pw" ]; then
            wcli set_network "$id" key_mgmt WPA-PSK >/dev/null
            r=$(wcli set_network "$id" psk "\"$pw\"")
        else
            r=$(wcli set_network "$id" key_mgmt NONE)
        fi
        log "wifi: settings $r; enable $(wcli enable_network "$id" | tail -1)"
        sv=$(wcli save_config | tail -1)
        log "wifi: save_config $sv"
        if [ "$sv" != OK ]; then
            # update_config is off: add the network to the file by hand
            cp -p $T/wpa_supplicant.conf $T/wpa_supplicant.conf.before-rescue 2>/dev/null
            { echo; echo "network={"; echo "	ssid=$hex"; echo "	scan_ssid=1"
              [ -n "$pw" ] && echo "	psk=\"$pw\"" || echo "	key_mgmt=NONE"; echo "}"; } >> $T/wpa_supplicant.conf
            log "wifi: network appended to wpa_supplicant.conf (old copy wpa_supplicant.conf.before-rescue)"
        fi
        wcli reassociate >/dev/null
        i=0; st=""
        while [ $i -lt 45 ]; do
            st=$(wcli status | sed -n 's/^wpa_state=//p')
            cur=$(wcli status | sed -n 's/^id=//p')
            [ "$st" = COMPLETED ] && [ "$cur" = "$id" ] && break
            sleep 1; i=$((i + 1))
        done
        log "wifi: state $st after $i s (connected to the new network: $([ "$cur" = "$id" ] && echo yes || echo no))"
        sleep 5
        ip addr show wlan0 2>/dev/null | grep -q 'inet ' && log "wifi: wlan0 has an address" || log "wifi: wlan0 has no address yet"
        # do not leave the password on the stick
        { echo "ssid=$ssid"; echo "# password removed by the rescue stick after use"; } > "$S/wifi_used.txt"
        rm -f "$W"
    fi
else
    log "no wifi.txt on the stick: Wi-Fi left as it is"
fi

# 3. SSH
if [ -n "$(pidof sshd)$(pidof dropbear)" ]; then
    log "ssh: running"
else
    for f in /etc/init.d/S50sshd /etc/init.d/*; do
        grep -qE '(sshd|dropbear)' "$f" 2>/dev/null || continue
        log "ssh: not running, starting $f"; "$f" start >> "$R" 2>&1; break
    done
    sleep 2
    [ -n "$(pidof sshd)$(pidof dropbear)" ] && log "ssh: running now" || log "ssh: still not running"
fi

# 4. launcher
if [ -d $H/infimech/screen ]; then
    cur=$(md5sum $H/infimech/screen/helix_run.sh 2>/dev/null | cut -d' ' -f1)
    if [ "$cur" = "$V5_MD5" ]; then
        log "launcher: version 5 installed, unchanged"
    elif [ "$(md5sum "$Z/helix_run.sh" | cut -d' ' -f1)" != "$V5_MD5" ]; then
        log "launcher: the stick's copy is damaged, nothing changed"
    else
        mkdir -p $H/infimech/backup
        [ -n "$cur" ] && cp -p $H/infimech/screen/helix_run.sh $H/infimech/backup/helix_run.sh.bak-rescue-$cur
        cp "$Z/helix_run.sh" $H/infimech/screen/helix_run.sh.new && chmod 755 $H/infimech/screen/helix_run.sh.new &&
            mv -f $H/infimech/screen/helix_run.sh.new $H/infimech/screen/helix_run.sh &&
            log "launcher: version 5 installed (was ${cur:-missing}; old copy in infimech/backup); used from the next power-on"
    fi
    log "launcher setting (screen.conf): $(cat $H/infimech/screen.conf 2>/dev/null || echo missing)"
else
    log "launcher: no /home/gem/infimech/screen on this printer (mainline setup missing?)"
fi

# 5. state after
{ echo; echo "== network now"
  ip addr 2>/dev/null | grep -E '^[0-9]+:|inet '
  wpa_cli -i wlan0 status 2>&1 | grep -E 'wpa_state|key_mgmt|freq|ip_address|^ssid'
  echo "== screen programs"; for c in helix-screen FdmPrinter helix_run.sh; do echo "$c: $(pidof $c)"; done
} 2>&1 | mask >> "$R"
stick_end done
