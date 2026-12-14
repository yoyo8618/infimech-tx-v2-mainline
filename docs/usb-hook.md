# Tina's USB update hook

The TX V2 (and the Flying Bear S1, which shares the board and Tina build)
installs vendor updates from a USB stick. This page explains how that hook
works, as read on the author's TX V2 (Tina `V1.0`, kernel 4.9.191), and how the
sticks in [`usb-sticks/`](../usb-sticks/) use it. It only describes the vendor
scripts; it doesn't copy them.

## When it runs
- A udev rule on Tina's read-only root runs `/etc/udev/hotplug-udisk.sh` when
  a USB disk or one of its partitions appears or goes away.
- On "add", the script waits briefly and mounts the device on `/mnt` without
  naming a file system. The kernel can mount vfat (FAT32), ext2/3/4 and NTFS.
  If the stick has a folder called `zy3d_files` at the top, the script runs
  `/etc/udev/repair.sh /mnt/zy3d_files` as root.
- At every boot, Tina's `/etc/init.d/S10udev` replays "add" events for every
  device (`udevadm trigger --action=add`). So a stick that is left plugged in
  goes through the hook again at every power-on.
- The hook is part of Tina, not of the Debian system that this guide adds, so
  it still works when `/server` is damaged or the screen shows nothing.

## What `repair.sh` does, in order
1. It makes Tina's root file system read-write.
2. It computes a checksum of `zy3d_files` with `/usr/bin/md5tool` and
   compares it with `md5.txt` at the top of the stick. If they differ, it
   writes "UDisk err. stop!" to a `log` file on the stick and stops. In that
   case the root file system stays read-write until the next power-off.
3. **It runs `zy3d_files/debug.sh`**, if there is one, inside its own shell
   (`source`). An `exit` in that file ends `repair.sh` right there.
4. Only after that does it decide whether to install. It installs when
   `zy3d_files/version` is `update`, sorts after Tina's `/boot/version` as a
   string, or is `update-update-update-update`. The install:
   - writes `kernel/boot.img` and `kernel/board.dtb` to their partitions;
   - writes `uboot/boot-resource.fex`, `env.fex` and `boot_package.fex` to
     theirs (each only if the package has the file and its copy checks out);
   - copies `rootfs/*` over Tina's root;
   - copies `version` to `/boot`;
   - for a stick, forces a reboot.
5. If it doesn't install, it makes the root file system read-only again.

The Flying Bear S1 packages seen so far (1.0.24 and 1.0.26) have
`version` = `update`. Combined with the boot-time replay, a vendor stick left
in the printer probably installs again at every power-on (not tested). Remove
vendor sticks after use.

## How `md5tool` computes its checksum
`md5tool <dir>` prints one MD5-style sum for a whole folder. It isn't the MD5
of any file. Read from the program:
- It walks the folder in byte order (`scandir` with `alphasort`), skipping
  `.` and `..`.
- For each folder it hashes the text `Jump In0x78`, then that folder's own
  walk, then the folder's name.
- For each file it hashes `Read Fi0x90`, the file's name, then its contents.
- After the last entry of every folder it hashes `JumpOut0x89`.
- Times, permissions and the name of the top folder are not included.
- The rounds are standard MD5 (RFC 1321). The final padding is different:
  instead of `0x80` and zeros, it takes its bytes from a fixed 64-byte text
  in the program.

[`usb-sticks/tools/md5tool.py`](../usb-sticks/tools/md5tool.py) (and the
faster `md5tool.c`) reproduce it. Both give the same sums as the printer for
test folders and match the `md5.txt` of both S1 vendor packages.

## How the sticks in this repository use it
- `version` is `0`, which is never an install.
- `md5.txt` is computed with `md5tool.py`.
- `debug.sh` does the stick's work and then ends with `exit`, so `repair.sh`
  never reaches its install step. Before exiting, it makes Tina's root
  read-only again.
- The first thing each stick does is rename `zy3d_files` to
  `zy3d_files.done`, so the boot-time replay doesn't run it again.
- The report is saved to the stick (with `sync`) before the "done" picture
  appears, so pulling the stick at that point loses nothing.
- Screen pictures: the sticks pause HelixScreen with SIGSTOP, write a raw
  480x272 picture to both halves of `/dev/fb0` (which holds 480x544, blue,
  green, red, alpha), and then stop HelixScreen cleanly so the launcher starts
  it again and it redraws.

## Security note
Anyone who can plug a stick into the printer can run code as root this way.
That's true of every stock TX and S1, not only of printers set up with this
guide, and it is how the vendor's own updates work. Treat physical access to
the printer like access to its root account.
