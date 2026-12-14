# USB sticks: info, backup and network rescue (beta)

These sticks use the printer's own USB update hook to run a script as root. You
don't need the screen, the network, SSH or a PC. [`docs/usb-hook.md`](../docs/usb-hook.md)
explains how the hook works and why the sticks can't install vendor firmware.

| Stick | What it does on the printer | What you get on the stick |
|---|---|---|
| [`info/`](info/) | Reads only | `printer_report.txt`: versions, storage, services, network, logs, USB devices |
| [`backup/`](backup/) | Reads only | `printer_backup/`: config folders, Moonraker database, `/home/gem/infimech`, Wi-Fi settings |
| [`rescue/`](rescue/) | Adds or updates a Wi-Fi network from `wifi.txt`, starts SSH if it's off, puts back launcher v5 if it's missing or different (keeps the old copy) | `rescue_report.txt`, `rescue_backup/` |

Each folder has a `README.txt` with the details. The reports hide IP and MAC
addresses, Wi-Fi names, passwords, keys and the board's serial. The backup
archives don't hide anything. They contain your Wi-Fi password, so keep that
stick private.

## How to use a stick
1. Format a USB stick as FAT32.
2. Copy `md5.txt` and the `zy3d_files` folder from one stick folder to the top
   level of the stick. Use one stick at a time.
3. With the printer on and idle, plug the stick in.
   - The backup and rescue sticks show a blue "working" screen, then a green
     "done" screen. HelixScreen comes back about 15 s later.
   - The info stick shows nothing. Wait a minute.
4. Unplug the stick and read the report on a PC.

Each stick renames its `zy3d_files` folder to `zy3d_files.done`, so it runs
only once. The printer also reruns the hook at every power-on for a stick that
is left in. To run a stick again, rename the folder back.

The launcher falls back to the stock screen if HelixScreen stops 3 times in 5
minutes. Running several sticks one after the other can trigger that, so leave
a few minutes between them. The next power-on puts HelixScreen back.

## Safety
- The printer checks `zy3d_files` against `md5.txt` and refuses the stick if
  anything differs. Don't edit the files in `zy3d_files`. Anything outside
  that folder (README, `wifi.txt`) is not checked.
- `zy3d_files/version` is `0`, so the vendor's install step never applies.
  Every script also ends the vendor's script before that step. Nothing is
  copied over Tina, no partition is written, and the printer doesn't restart.
- The backup and rescue sticks check the print state first. The rescue stick
  changes nothing while a print is running or paused. The backup stick still
  copies during a print, but leaves the screen alone.
- When you get a copy of this repository, make sure Git keeps the files as
  they are. `.gitattributes` turns off line-end conversion for this folder.
  Check with `python3 usb-sticks/tools/build_sticks.py`.

## Tested on
| Printer | Tina | Info | Backup | Rescue |
|---|---|---|---|---|
| Infimech TX V2 (author's), mainline setup | `V1.0`, kernel 4.9.191 (April 2024 build) | ✓ | ✓ | ✓ (Wi-Fi update of a known network) |

Not tested yet:
- Flying Bear S1;
- the October Tina build;
- a stock printer (the info stick should work there, but the parts that read
  the Debian 12 system will report "missing");
- the rescue stick adding a new network or starting a stopped `wpa_supplicant`.

Please report results in an Issue.

## Changing a stick
- `src/lib.sh` is the shared part. `tools/build_sticks.py --build` copies it
  and the launcher into the sticks and rewrites `md5.txt`. Add `--pictures` to
  redraw the screen pictures; that needs Pillow and DejaVu Sans Bold.
- `tools/md5tool.py` (and `md5tool.c`, which is faster) computes the sum the
  printer expects. See `docs/usb-hook.md`.
- `tools/gen_pics.py` draws the 480x272 pictures. The display memory stores
  each pixel as blue, green, red, alpha. Pictures are turned 180°, the same
  way HelixScreen draws on this panel.
