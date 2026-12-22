# Before you install

The installer moves an Infimech TX V2 or a Flying Bear S1 (new revision, the
same board) from the vendor Klipper to mainline Klipper on Debian 12.

## You need

- **Free space on the printer (`/server`): 3,000 MB** before you copy the
  full installer to it (the installer with the image is about 750 MB; the
  new system needs 1,520 MB next to the old one). Check with
  `ssh root@<PRINTER_IP> "df -m /server"`. To make space, delete old G-code
  or timelapse files.
- **Free space on the PC or Mac: about 1 GB** (the installer, and later the
  small backup folder from the printer).
- `ssh` and `tar` on the PC: Windows 10 (version 1803 or newer) and
  Windows 11 have both; macOS and Linux too. On Windows use **cmd**, not
  PowerShell.
- The PC on the same network as the printer, and the printer's root password.
- The printer idle (no print), no USB stick in it, and stable power.

**Time zone:** the install looks it up once on the internet (it asks
`ipinfo.io`, which sees only your network's public address). Behind a VPN
the guess can be wrong; the install prints what it set. Without internet it
sets UTC and tells you how to set yours. To choose it yourself, put
`TIMEZONE=Region/City ` before `sh` in the install command; to change it
later: `install.sh timezone Region/City`, then a power cycle.

**USB camera (optional):** if a USB camera is plugged into the
mainboard's camera port, the install sets it up for Fluidd and timelapse
(the programs are in the image, no internet needed). When the printer is
on Wi-Fi the camera sends 640x480 at 10 fps; on Ethernet, the camera's
largest size at 15 fps. Sending video over the printer's Wi-Fi costs CPU
(about 2 % at 640x480 and 10 fps, about a quarter at 1280x720 and 15 fps,
measured); close the camera view when you do not need it. Sizes and the
profile are in `camera.conf` (Fluidd: Configuration); after a change,
restart "camera" in Fluidd's services menu. To skip the camera, put
`CAMERA=0 ` before `sh`. A camera can also be added later with
`chroot /server/tmp bash /home/gem/infimech/camera.sh apply`.

`install.sh check` tests everything else (printer model, Tina version,
vendor update waiting, space, network) and changes nothing.

## The new config

The install writes the **stock config**, the same on every printer, with
the vendor's values (Z offset, bed and extruder PID). Your own changes and
calibration are not carried over: treat it as a new printer. Calibrate it
after the install (PID of bed and extruder, Z offset, then `SAVE_CONFIG`)
and make your own changes then. Your old config stays in
`printer_data/config_stock` to copy from.

## The way back

Nothing of the old system is deleted:

- The old Debian 11 system stays on the printer as `/server/tmp_stock`.
- Before it flashes the motor board, the installer reads out the stock
  firmware and saves it in `/server/infimech/backup/`, with a copy of the
  old config and the start files.
- `install.sh rollback` puts the old system and the stock motor-board
  firmware back.

When the install has finished, copy the backup folder to the PC (in cmd,
in a folder of your choice). A factory reset that formats `/server` (such
as the community `hardReset.sh`) deletes the printer's copy of the stock
motor-board firmware; this one stays:

    ssh root@<PRINTER_IP> "tar -C /server/infimech -cf - backup" > printer-backup.tar

The installer does not change Tina's partitions (p1-p5, boot0, boot1).

## Steps

In cmd, in the folder that has the `installer` folder:

    tar -cf - installer | ssh root@<PRINTER_IP> "mkdir -p /server/infimech && tar -xf - -C /server/infimech"
    ssh root@<PRINTER_IP> "sh /server/infimech/installer/install.sh check" > check.txt 2>&1
    ssh root@<PRINTER_IP> "sh /server/infimech/installer/install.sh install" > install.txt 2>&1

Fix every FAIL line from `check` before you run `install`. When `install`
says SWITCHED, power-cycle the printer **with its button** (never
`reboot`), wait a few minutes, then:

    ssh root@<PRINTER_IP> "sh /server/infimech/installer/install.sh verify" > verify.txt 2>&1

A bare board on the bench (only the screen connected): put `BENCH=1 `
before `sh` in the install and verify commands.
