# Installer design (draft)

Status, 2026-12-22 (0.1-dev12): `check` has run on the author's TX V2 and on
a Flying Bear S1 spare board. On that S1 board (on the bench, `BENCH=1`)
`install`, `verify`, `rollback`, a second install and `newimage` all ran,
with the earlier image `infimech-deb12-20261130`. dev12 and its image
`infimech-deb12-20261222` have passed the simulation tests (56 install
tests, the check tests) and the image tests, but haven't run on a printer
yet. Not written yet: the HelixScreen print signals (stage 70). Settings
are environment variables (`TIMEZONE=…` (default: looked up once via
ipinfo.io, UTC if that fails), `NO_HELIXSCREEN=1`, `NO_VENDOR_BLOCK=1`,
`BENCH=1`, `CAMERA=0`); see `install.sh`. What owners need:
`PREREQUISITES.md`.

Goal: a stock Infimech TX V2 or Flying Bear S1 goes to mainline Klipper,
Moonraker, Fluidd and HelixScreen on Debian 12 with **no PC build** (no WSL),
only SSH from the owner's PC. Tina and its kernel stay as they are.

## 1. Pieces

| Piece | Where it runs | What it is |
|---|---|---|
| `image/build_image.sh` | maintainer's PC (WSL, qemu-arm) | builds one clean Debian 12 armhf system from Debian's own packages and our scripts; packs it as `infimech-deb12-<ver>.tar.gz` + `SHA256SUMS` + `manifest.txt` |
| GitHub release | GitHub | the image (split into parts below 2 GiB if needed), the rebuilt glibc `.deb`s, the STM32 firmware, the installer bundle |
| `installer/` bundle | the printer, on Tina (BusyBox `sh`) | `install.sh` plus stage scripts and data; copied to `/server/infimech/installer/`. Released twice: **full** (with the image in `installer/image/`, ~1.1 GB, one download for owners) and **scripts only** (small, for fixes and for printers that download the image themselves) |

The image never contains anything from a printer: no vendor files, no
owner data, no SSH keys, no Moonraker database, no Wi-Fi. Vendor files that
the stock fallback needs are copied **on the printer** from its own old
system during the install.

## 2. Owner's commands (target)

In cmd on Windows (or any terminal), in the folder with the unpacked bundle:

```
tar -cf - installer | ssh root@<PRINTER_IP> "mkdir -p /server/infimech && tar -xf - -C /server/infimech"
ssh root@<PRINTER_IP> "sh /server/infimech/installer/install.sh check" > check.txt 2>&1
ssh root@<PRINTER_IP> "sh /server/infimech/installer/install.sh install" > install.txt 2>&1
(power-cycle with the button)
ssh root@<PRINTER_IP> "sh /server/infimech/installer/install.sh verify" > verify.txt 2>&1
```

`install` stops at the point that needs the owner (the power cycle) and prints what to do next. Running it again continues where it
stopped. `status` shows the progress, `rollback` goes back, `logs` packs a
masked log bundle for an Issue.

## 3. Stages

Each stage is a separate script in `installer/stages/`, can be run alone,
has a `--check` mode, and records success in the state file. A stage that
already succeeded is skipped. Nothing outside `/server/infimech` and the
staging folder changes before stage 50.

| # | Stage | Changes | Notes |
|---|---|---|---|
| 00 | `check` | nothing | see section 4 |
| 10 | `backup` | `/server/infimech/backup/` | small on-printer backup: start files, `go.sh`, the config, md5 of the boot partitions. No PC backup is asked for: the installer never writes Tina's partitions, and the old system is kept whole (stage 50). The end of `install` prints the command that copies this folder (with the stage 45 read-out) to the PC |
| 20 | `image` | `/server/deb12/` | takes the image from, in this order: `installer/image/` (full bundle), `/server/infimech/image/` (sent from the PC with `cat` over SSH), a download from the GitHub release (in the old chroot with `curl`); checks SHA-256 against the release's `SHA256SUMS` before unpacking; tests it in place as a chroot (Python, Klipper import, glibc); removes the archive after unpacking |
| 30 | `carry` | `/server/deb12/` | from the old system: the stock Klipper folder, vendor extras, `update_stm32.sh` + `update_stm32_mainboard.sh` + stock firmware file if present, the stock config as `config_stock`, `saved_variables.cfg`, G-code and timelapse files (hard links), the `updatestm32` marker |
| 40 | `config` | `/server/deb12/.../config_new` | `make_config.py --stock` (the installer's copy): the known-good stock config, the same on every printer; nothing is read from the owner's config (kept as `config_stock`); offline batch test print |
| 45 | `flash` | STM32 | read out the current (stock) firmware over DFU first and keep it in `/server/infimech/backup/`; flash mainline, read back, compare; write the new USB name into `config_new` |
| 50 | `switch` | `/server` | rename `/server/tmp` → `/server/tmp_stock`, `/server/deb12` → `/server/tmp`; then the owner power-cycles |
| 60 | `verify` | nothing | after the power cycle: Klipper ready, both MCU versions, Moonraker, Fluidd, HelixScreen, vendor block |
| 70 | `options` | new system | HelixScreen on (default), vendor block (default), time zone (asked), HelixScreen print signals (default); each can be skipped |
| 90 | `rollback` | `/server`, STM32 | rename back; flash the saved stock firmware; owner power-cycles |

State file: `/server/infimech/state` (one `stage=done <time>` line per
stage). Logs: `/server/infimech/logs/<stage>-<time>.log`. Both live outside
`/server/tmp` so they survive the switch and a rollback.

## 4. The check stage (read-only)

Prints PASS / WARN / FAIL per line and a summary. FAIL stops `install`.

- **Tina build**: `/etc/issue`, kernel version and build string, md5 of the
  `boot` and `dtb` partitions, against `data/supported.conf`. Known so far:
  April 2024 (`#117 … Apr 17 09:36:36 CST 2024`, boot `41968988…`, dtb
  `383b7278…`: this TX, S1 spare) and October 2024 (`#6 … Oct 17 23:39:24 PDT
  2024`, boot `fd4364df…`, dtb `574cf6f7…`: S1 B).
- **Kernel calls**: system calls 397/398 answer `EINVAL` (needed by the
  rebuilt glibc), tested with Python `ctypes` in the old chroot.
- **Model and stock firmware**: `/opt/FdmPrinter` md5 and `/opt/FWVersion`
  (TX 1.0.23 `0515a025…`; S1 1.0.24 `d35bf16e…`; S1 1.0.26 `ac90919a…`);
  `#OCTO-…` header of `printer_config.cfg` (TX 1.0.15/17/18/20, S1 1.0.24;
  1.0.26 has the 1.0.24 header plus `[include power_loss_recovery.cfg]`).
- **Boot chain**: md5 of `inittab`, `rcS`, `MountServer`, `remote_update`,
  `Network_select`, `S100ki`, `Kilpper_check.sh`, the USB-update hook
  (`/etc/udev/*.sh`), `go.sh`; whether `init-service.sh` / `run.sh` call the
  factory `upstm32.sh` / `find-acm.sh`.
- **No vendor update waiting**: no `/server/printer/zy3d_files*`.
- **Current state**: stock Debian 11, or already converted by this guide
  (then the installer is not needed), or a partial conversion.
- **Config**: `make_config.py --stock` in the old chroot, into a temporary
  folder (shows that the stock config can be written). An unknown vendor
  config header is only INFO (section 6).
- **STM32**: on USB with the stock name
  (`usb-Klipper_stm32f072xb_mainboard-if00`); `update_stm32.sh` uses GPIO 228
  (BOOT0) and 142 (RESET).
- **Vendor block**: `iptable_filter.ko`, `ipt_REJECT.ko` present.
- **Space**: free space on `/server` for the image archive, the unpacked
  system and a margin, with the old system kept.
- **Printer idle** (Moonraker `print_stats`), **internet** (GitHub reachable),
  `/server` writable.

Output masks chip IDs and IP addresses, like `tx_survey.sh`.

## 5. The image

Built from scratch with `debootstrap bookworm armhf` under qemu, so it is
reproducible and holds no printer data.

- Packages: the set the current build keeps (nginx, git, python3 + venv +
  dev, sudo, tmux, build-essential, dfu-util, stm32flash, curl, ffmpeg,
  iptables, …).
- The rebuilt glibc (`+tx1`) from the release, pinned (priority 1001).
- User `gem` with the same UID/GID as the vendor system (checked against
  the old system at stage 30; files are re-owned if they differ).
- Klipper v0.14.0 in `/home/gem/klipper-new` (git, branch `master`, pinned
  through Moonraker), `klippy-env`, host MCU built in the image;
  Moonraker v0.11 (`moonraker-env`), Fluidd, HelixScreen v1.1.1
  (`helixscreen-pi32`).
- Our files: `run.sh` / `init-service.sh` (no `upstm32.sh`, no
  `find-acm.sh`), `svc_loop.sh`, `supervisorctl` stand-in, `kp.sh`,
  `local_mcu.sh`, `which_klipper.sh`, `helix_run.sh`, `screen.sh`,
  `brightness`, the add-on modules, `netblock` scripts, `fw_update.sh`, the
  config templates, `go.sh` (stock content; the vendor-block line is added
  by stage 70).
- `/updatestm32` marker in the image root, so neither `go.sh` nor an S1-style
  `upstm32.sh` would flash the stock firmware.
- Stripped: `/etc/machine-id` empty, no shell history, no apt lists, no logs,
  no `.cache`.
- `manifest.txt`: versions of every component, build date, SHA-256.

The stock Klipper (`/home/gem/klipper`) is **not** in the image; stage 30
copies the printer's own. Tina's `Kilpper_check.sh` needs it there.

## 6. Configs

Decided 2026-11-30: the installer writes **one known-good config** for
every printer (`make_config.py --stock`). The owner's config is not
converted and not compared; it stays in `printer_data/config_stock`. Owners
make their changes and calibrate after the install, as on a new printer.

- Values: the vendor's stock ones. `printer.cfg` v1.0.1 (the same in the TX
  and S1 files): `z_offset -0.02`, bed PID 66.771 / 0.814 / 1369.644,
  extruder PID 37.626 / 5.972 / 59.261. X/Y `rotation_distance` 40, the
  vendor value (TX v1.0.17-1.0.20, S1 v1.0.24; 39.971 on the author's TX was
  his own edit). The rest of `printer_config.cfg` from the templates (TX
  v1.0.20), mesh fade on.
- No chamber sensor section (nothing on PB0 on a stock printer), no
  `SAVE_CONFIG` block, no `TEST_SPEED.cfg` include.
- `fluidd.cfg` and `timelapse.cfg` are links to the image's
  `fluidd-config/client.cfg` and `moonraker-timelapse/.../timelapse.cfg`;
  `init.cfg` is the vendor's (`[led LED0] initial_WHITE: 0`).
- The MCU serial is the stock name; stage 45 writes the new one.
- The converting mode (without `--stock`) stays for the manual guide
  (step 3).

## 7. Model and Tina differences handled

| Difference | Handling |
|---|---|
| TX factory image has no stock STM32 firmware; S1 image has it | stage 45 always reads out the current firmware before flashing; rollback flashes that file |
| Factory `upstm32.sh` / `find-acm.sh` calls | the new system brings its own `init-service.sh` / `run.sh`; the old ones stay in `/server/tmp_stock` |
| October 2024 kernel (UVC camera support) | same system-call answers; listed as supported once tested |
| USB-stick vendor updates (`/etc/udev/hotplug-udisk.sh`) | warning in the guide and in `verify`; later: a boot-time check that notices a vendor update and offers repair |

## 8. Testing

1. Simulation in a fake Tina tree (TX and S1 variants, both kernels): fake
   GPIO, `dfu-util`, USB names, Moonraker answers. Every stage, resume after
   a stop, rollback.
2. Image: built on the maintainer's PC, tested there in the qemu chroot,
   then unpacked next to the running system on the author's TX and tested
   in place without switching.
3. Bench: the S1 spare board (April kernel, screen only, factory image
   available for a reset). Klipper will report "ADC out of range" there
   (no thermistors), so `verify` has a `--bench` mode that accepts that one
   error.
4. A real printer other than the author's.

## 9. Open decisions

- Image hosting: GitHub release (2 GiB per file; split if needed). The full
  bundle is the default download; the scripts-only bundle is for fixes.
- Download on the printer vs. from the PC: both supported; the PC route is
  the fallback when the printer can't reach GitHub.
- The installer reads only the first line of the vendor config (the
  `#OCTO-…` version, `data/supported.conf`) and writes the stock config, so
  it needs no vendor reference files; an unknown first line is a WARN
  ("own risk"). The S1 reference (from an owner's printer) isn't published.
- Later: a Moonraker update-manager entry for this repo (installer files and
  our scripts), with Klipper pinned to the tested commit.
