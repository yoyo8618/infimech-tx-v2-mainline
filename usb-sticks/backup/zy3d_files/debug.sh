# Backup stick for the Infimech TX V2 / Flying Bear S1, mainline setup.
# Copies the printer's settings to the stick; changes nothing on the printer.
# What is saved (folder printer_backup[_N] on the stick):
#   config.tar.gz     printer_data/config, config_new, config_stock, saved_variables.cfg,
#                     moonraker.asvc, systemd (Klipper, Moonraker, HelixScreen files)
#   database.tar.gz   printer_data/database (Moonraker's database)
#   infimech.tar.gz   /home/gem/infimech (launcher, installer backups)
#   tina_wifi.tar.gz  Tina's Wi-Fi settings and HelixScreen's saved networks
# These archives contain Wi-Fi passwords and keys: keep the stick private.
# G-code files, time-lapses and logs are not copied.
Z0=${STICK_TEST:-/mnt}/zy3d_files
. "$Z0/lib.sh"
stick_start backup
log "backup stick, print state: $(print_state)"
busy_printing && log "a print is running: no screen pictures, copying anyway (reads only)" || screen_take
screen_show working

B=$(newdir "$S/printer_backup")
H=$D/home/gem
log "free on the stick: $(df -k "$S" | awk 'NR==2 {print $4}') kB; config $(du -sk $H/printer_data/config 2>/dev/null | cut -f1) kB, database $(du -sk $H/printer_data/database 2>/dev/null | cut -f1) kB, infimech $(du -sk $H/infimech 2>/dev/null | cut -f1) kB"
archive "$B" config $H/printer_data config config_new config_stock saved_variables.cfg moonraker.asvc systemd
archive "$B" database $H/printer_data database
archive "$B" infimech $H infimech
archive "$B" tina_wifi $T wpa_supplicant.conf wpa_supplicant.conf.before-helix system.ini wifi_current_save
[ -f $H/helixscreen/config/wifi_networks.json ] && cp $H/helixscreen/config/wifi_networks.json "$B/" &&
    log "wifi_networks.json copied (HelixScreen's saved networks)"
sync
ls -la "$B" | mask >> "$R"
stick_end done
