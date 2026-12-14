INFO STICK (stage 1) - Infimech TX V2 / Flying Bear S1 with the mainline setup

What it does
  When this stick is plugged into the printer, the printer's own USB update
  hook (Tina's repair.sh) runs zy3d_files/debug.sh as root. That script only
  reads the printer and writes printer_report.txt to this stick. It hides IP
  and MAC addresses, Wi-Fi names, passwords, keys and the board's serial.
  It does not install anything: nothing is copied to the printer, no
  partition is written and the printer does not restart.
  It renames zy3d_files to zy3d_files.done so it runs only once.

How to use
  1. Use a USB stick formatted FAT32. Copy md5.txt and the zy3d_files
     folder to the top level of the stick (this README is optional).
  2. Printer switched on (the screen does not need to work).
  3. Plug the stick in, wait 1 minute, unplug it.
  4. Open printer_report.txt on the stick.
  To run it again: rename zy3d_files.done back to zy3d_files.

Do not change the files in zy3d_files: the printer checks them against
md5.txt and refuses the stick if they differ.
