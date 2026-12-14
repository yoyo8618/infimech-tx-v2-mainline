NETWORK RESCUE STICK - Infimech TX V2 / Flying Bear S1 with the mainline setup

For a printer you cannot reach over the network or SSH. When this stick is
plugged in, the printer's own USB update hook (Tina's repair.sh) runs
zy3d_files/debug.sh as root. With the printer idle it:
  1. saves Tina's Wi-Fi files and the screen launcher to rescue_backup;
  2. if wifi.txt is on the stick: adds that network (or updates it if the
     printer knows it already) and joins it; starts Wi-Fi if it is off;
  3. starts SSH if it is not running;
  4. puts back the HelixScreen launcher (helix_run.sh version 5) if the one
     on the printer is missing or different; the old copy is kept in
     /home/gem/infimech/backup; the launcher is used from the next power-on;
  5. writes rescue_report.txt (addresses, network names and keys hidden).
It changes nothing while a print is running or paused (it only writes the
report). It installs nothing from the vendor and the printer does not
restart. The screen shows "Rescue stick" while it works and "Rescue done" at
the end; HelixScreen comes back about 15 s later.
It renames zy3d_files to zy3d_files.done so it runs only once.

How to use
  1. USB stick formatted FAT32. Copy md5.txt and the zy3d_files folder to the
     top level of the stick.
  2. Optional, to set Wi-Fi: copy wifi.txt.example to wifi.txt on the stick
     and write your network's name and password into it. After use the
     stick deletes wifi.txt and leaves wifi_used.txt with the name only.
  3. Printer switched on and idle. Plug the stick in, wait for "Rescue done"
     (or 2 minutes), unplug it, read rescue_report.txt on a PC.
  To run it again: rename zy3d_files.done back to zy3d_files.

Do not change the files in zy3d_files: the printer checks them against
md5.txt and refuses the stick if they differ. wifi.txt is not checked.
