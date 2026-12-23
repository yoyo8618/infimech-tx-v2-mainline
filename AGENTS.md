# AGENTS.md

Notes for AI coding assistants working in this repository or helping an
owner with an Infimech TX V2 / Flying Bear S1. People read
[`README.md`](README.md); this file only lists what must not break and how
to check changes. When this file and the README disagree, the README wins.

## The printer: what not to do

These can leave a printer unusable. Don't do them, and don't suggest them
to an owner:

- **Never let apt replace the rebuilt glibc** (`2.36-9+deb12uN+tx1`), and
  never remove or weaken the pin `/etc/apt/preferences.d/glibc-tx`. Stock
  Debian glibc can't start on the vendor kernel 4.9.191 (syscalls 397/398).
  Debian glibc security updates go through
  `steps/5_debian12/pc_glibc_update.sh` (PC) and
  `steps/extras/glibc_update.sh` (printer). See [`glibc/`](glibc/README.md).
- **Power-cycle with the button, never `reboot`.** A soft reboot can leave
  the board black.
- **No vendor updates**, and no vendor update stick left in the printer:
  they can undo the conversion (README section 2, known quirks).
- **Check before you change:** `install.sh check` before `install`,
  `fw_update.sh --check` before flashing the STM32, `glibc_update.sh check`
  before `apply`. Every step has a way back; say what it is before you run
  the step.
- **The owner runs printer commands.** Give the command and let them run
  it; don't run commands on someone's printer over SSH yourself unless
  they ask. Nothing is changed during a print.
- Don't add steps that change Tina's own system (its root file system and
  partitions). The guide's changes live in `/server`.

## Commands for owners

- Windows: **cmd, not PowerShell**, for `ssh ... < file` and `> file`
  (PowerShell has no `<` redirection).
- Pattern: `ssh root@<PRINTER_IP> "sh -s" < script.sh > result.txt 2>&1`;
  Debian-side scripts run as `chroot /server/tmp bash -s`.

## Privacy: nothing private in the repository, Issues or logs

- No IP addresses, Wi-Fi names or passwords, serial numbers, MCU chip IDs
  (the USB serial `usb-Klipper_stm32f072xb_<chip ID>`), host names, owner
  names or API keys. Use placeholders such as `<PRINTER_IP>`.
- No vendor files: no vendor scripts, binaries, update packages or
  firmware. `steps/files/vendor_expected/` holds the only vendor config
  text, published on purpose; don't add more.

## Repository rules

- `*.sh` files use LF line endings (`.gitattributes`). Scripts that run on
  Tina must work with its BusyBox (`ash`, no `tar -z`, few options); the
  applet list is `installer/tests/tina_applets.txt`.
- `usb-sticks/info|backup|rescue/` are byte-for-byte: the printer checks
  them against `md5.txt`. Change `usb-sticks/src/` and run
  `python3 usb-sticks/tools/build_sticks.py --build`, never edit the stick
  folders by hand.
- The Debian 12 image is built, not edited: `image/build_image.sh`, then
  `image/test_image.sh` (WSL, root). It must not contain the build PC's
  name, SSH host keys, a machine ID or vendor files; the test checks this.
- Release binaries (firmware, glibc packages, the image, installer
  bundles) belong in GitHub releases, not in git (`.gitignore`).
- Keep the docs factual: what was tested, on which printer, and what
  wasn't. Don't claim a step works on hardware it hasn't run on.

## Checks before a change

```
bash installer/tests/run_install_tests.sh     # needs busybox; prints "passed N, failed 0"
bash installer/tests/run_check_tests.sh
python3 usb-sticks/tools/build_sticks.py      # stick checksums still match
```
After changing the image scripts: `sudo bash image/build_image.sh --glibc
<folder>` (WSL, 1–2 hours), then `sudo bash image/test_image.sh` must end
with `ALL TESTS PASSED`.
