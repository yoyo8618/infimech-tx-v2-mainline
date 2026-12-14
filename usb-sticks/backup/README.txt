BACKUP STICK - Infimech TX V2 / Flying Bear S1 with the mainline setup

What it does
  When this stick is plugged into the printer, the printer's own USB update
  hook (Tina's repair.sh) runs zy3d_files/debug.sh as root. The script copies
  the printer's settings to the stick, in a folder printer_backup (then
  printer_backup_2, ...), and writes backup_report.txt. It changes nothing on
  the printer and installs nothing; the printer does not restart.
  Saved: printer_data config folders, Moonraker's database, /home/gem/infimech
  (launcher and installer backups), Tina's Wi-Fi settings and HelixScreen's
  saved networks. Not saved: G-code files, time-lapses, logs.
  The screen shows "Backup stick" while it works and "Backup done" at the
  end; HelixScreen comes back about 15 s later.
  It renames zy3d_files to zy3d_files.done so it runs only once.

  The archives contain Wi-Fi passwords and keys: keep this stick private.

How to use
  1. USB stick formatted FAT32. Copy md5.txt and the zy3d_files folder to the
     top level of the stick (this README is optional).
  2. Printer switched on and idle.
  3. Plug the stick in. Wait for "Backup done" (or 2 minutes), unplug it.
  To run it again: rename zy3d_files.done back to zy3d_files.
  Running several sticks within 5 minutes can make the launcher fall back to
  the stock screen (it counts HelixScreen restarts); the next power-on fixes it.

Do not change the files in zy3d_files: the printer checks them against
md5.txt and refuses the stick if they differ.
