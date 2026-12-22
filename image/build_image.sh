#!/bin/bash
# Builds the clean Debian 12 system for the installer, on a PC (WSL Ubuntu,
# ARM emulator). Nothing from any printer goes into it.
#
#   sudo bash image/build_image.sh --glibc <folder>      (from the repository folder)
#
#   --glibc <folder>  the rebuilt glibc: libc6, libc6-dev, libc-bin,
#                     libc-dev-bin, libc-devtools (2.36-9+deb12uN+tx1, armhf)
#                     and SHA256SUMS, as made by steps/5_debian12/pc_glibc_update.sh
#                     or in the GitHub release; the version is read from the
#                     file names. It must not be older than Debian's current
#                     glibc (a security update means: rebuild it first;
#                     ALLOW_OLD_GLIBC=1 builds anyway)
#   --work <folder>   build folder (default /srv/tx/img); REDO=1 to start over
#   --out <folder>    where the image goes (default /srv/tx/release)
# Versions (environment): KLIPPER_REF (v0.14.0), MOONRAKER_REF (master),
# HELIX_VERSION (v1.1.3), FLUIDD_VERSION (latest), TIMELAPSE_REF (main),
# FLUIDD_CONFIG_REF (master), MIRROR (http://deb.debian.org/debian).
#
# Needs on the PC: debootstrap, qemu-user-static + binfmt-support, git, curl,
# unzip, python3. Takes about 1-2 hours; everything ARM runs in the emulator.
# Result: <out>/infimech-deb12-<date>.tar.gz, .sha256, -manifest.txt
set -uo pipefail
REPO=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
F=$REPO/steps/files
GLIBC=; T=/srv/tx/img; OUT=/srv/tx/release
while [ $# -gt 0 ]; do
    case "$1" in
        --glibc) GLIBC=$2; shift 2 ;;
        --work) T=$2; shift 2 ;;
        --out) OUT=$2; shift 2 ;;
        *) echo "unknown option $1"; exit 2 ;;
    esac
done
KLIPPER_REF=${KLIPPER_REF:-v0.14.0}
MOONRAKER_REF=${MOONRAKER_REF:-master}
HELIX_VERSION=${HELIX_VERSION:-v1.1.3}
FLUIDD_VERSION=${FLUIDD_VERSION:-latest}
TIMELAPSE_REF=${TIMELAPSE_REF:-main}
FLUIDD_CONFIG_REF=${FLUIDD_CONFIG_REF:-master}
MIRROR=${MIRROR:-http://deb.debian.org/debian}
# rebuilt glibc version: from the .deb names in the --glibc folder
if [ -z "${GLIBC_VER:-}" ] && [ -n "$GLIBC" ]; then
    GLIBC_VER=$(ls "$GLIBC"/libc6_*+tx1_armhf.deb 2>/dev/null | sed -n 's|.*/libc6_\(.*\)_armhf\.deb$|\1|p' | sort -V | tail -n 1)
fi
GLIBC_VER=${GLIBC_VER:-2.36-9+deb12u15+tx1}
GLIBC_PKGS="libc6 libc6-dev libc-bin libc-dev-bin libc-devtools"
G=/home/gem
DATE=$(date -u +%Y%m%d)
NAME=infimech-deb12-$DATE
export DEBIAN_FRONTEND=noninteractive LC_ALL=C LANG=C
APT="apt-get -y -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef --no-install-recommends"

# Debian packages (Moonraker's own list is added from its repository; its
# packagekit is left out: updates go through apt directly)
PKGS="ca-certificates curl wget git sudo tmux nginx procps psmisc iproute2 iptables
      wireless-tools xz-utils unzip tzdata python3 python3-dev python3-venv python3-pip
      python3-virtualenv python3-numpy build-essential gcc make libffi-dev libssl-dev
      zlib1g-dev libjpeg-dev libopenjp2-7 libsodium-dev liblmdb-dev dfu-util stm32flash
      ffmpeg libsystemd0 libusb-1.0-0 libasound2
      ustreamer v4l-utils"   # USB camera (installer stage 70, steps/extras/camera.sh)

ts() { date -u '+%H:%M:%SZ'; }
say() { echo; echo "$(ts) ===== $*"; }
die() { echo "$(ts) ERROR: $*"; exit 1; }
in_t() { chroot "$T" "$@"; }
umount_all() {
    for m in dev/pts dev sys proc; do umount "$T/$m" 2>/dev/null; done
}
mount_all() {
    mkdir -p "$T/proc" "$T/sys" "$T/dev" "$T/dev/pts"
    mount -t proc proc "$T/proc" && mount --bind /sys "$T/sys" && mount --bind /dev "$T/dev" \
        && mount --bind /dev/pts "$T/dev/pts" || { umount_all; die "mounting failed"; }
}
gh_latest() {  # owner/repo -> latest release tag
    curl -fsSL "https://api.github.com/repos/$1/releases/latest" | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])'
}

# ------------------------------------------------------------------ 0
say "0. checks"
[ "$(id -u)" = 0 ] || die "run with sudo"
for t in debootstrap git curl unzip python3 sha256sum; do command -v $t > /dev/null || die "$t missing on the PC (sudo apt install $t)"; done
ls /proc/sys/fs/binfmt_misc/ 2>/dev/null | grep -q qemu-arm || die "ARM emulator not active (sudo apt install qemu-user-static binfmt-support)"
[ -n "$GLIBC" ] && [ -f "$GLIBC/SHA256SUMS" ] || die "give the glibc folder: --glibc <folder with the .deb files and SHA256SUMS>"
(cd "$GLIBC" && grep -F "_${GLIBC_VER}_armhf.deb" SHA256SUMS | sha256sum -c -) || die "glibc checksums do not match"
for p in $GLIBC_PKGS; do [ -f "$GLIBC/${p}_${GLIBC_VER}_armhf.deb" ] || die "missing ${p}_${GLIBC_VER}_armhf.deb"; done
for f in kp.sh local_mcu.sh which_klipper.sh klipper_links.sh svc_loop.sh supervisorctl helix_run.sh screen.sh brightness \
         make_config.py check_print_start.gcode klipper-v0.14.0-stm32f072-mainboard.dict; do
    [ -f "$F/$f" ] || die "repository incomplete: steps/files/$f missing"
done
[ -f "$REPO/scripts/fw_update.sh" ] && [ -f "$REPO/steps/extras/netblock.sh" ] || die "repository incomplete (scripts/fw_update.sh, steps/extras/netblock.sh)"
if [ -e "$T" ]; then
    [ "${REDO:-}" = 1 ] || die "$T exists. To start over: sudo REDO=1 bash image/build_image.sh ..."
    umount_all
    grep -q " $T/" /proc/mounts && die "still mounted inside $T - nothing removed"
    rm -rf "$T"
fi
mkdir -p "$(dirname "$T")" "$OUT"
free=$(df -Pm "$(dirname "$T")" | awk 'NR == 2 {print $4}')
[ "${free:-0}" -ge 8000 ] || die "only ${free:-?} MB free in $(dirname "$T"), needs 8000"
[ "$FLUIDD_VERSION" = latest ] && FLUIDD_VERSION=$(gh_latest fluidd-core/fluidd)
[ -n "$FLUIDD_VERSION" ] || die "could not find the latest Fluidd release"
echo "Klipper $KLIPPER_REF, Moonraker $MOONRAKER_REF, Fluidd $FLUIDD_VERSION, HelixScreen $HELIX_VERSION"
START=$(date +%s)
trap umount_all EXIT

# ------------------------------------------------------------------ 1
say "1. Debian 12 base system (debootstrap, ARM emulator)"
debootstrap --arch=armhf --variant=minbase --foreign bookworm "$T" "$MIRROR" || die "debootstrap (first stage) failed"
in_t /debootstrap/debootstrap --second-stage || die "debootstrap (second stage) failed"
umount_all
cat > "$T/etc/apt/sources.list" <<EOF
deb $MIRROR bookworm main
deb $MIRROR bookworm-updates main
deb http://deb.debian.org/debian-security bookworm-security main
EOF
printf 'APT::Install-Recommends "false";\nAPT::Install-Suggests "false";\n' > "$T/etc/apt/apt.conf.d/90norecommends"
cat > "$T/etc/dpkg/dpkg.cfg.d/01-printer-nodoc" <<'EOF'
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/man/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/locale/*
path-include=/usr/share/locale/locale.alias
EOF
mount_all
cp -L /etc/resolv.conf "$T/etc/resolv.conf"

# ------------------------------------------------------------------ 2
say "2. packages"
in_t $APT update || die "apt update failed"
in_t $APT upgrade || die "apt upgrade failed"
in_t $APT install $PKGS || die "package install failed"

# ------------------------------------------------------------------ 3
say "3. rebuilt glibc (for the vendor kernel), pinned"
mkdir -p "$T$G/infimech/glibc-tx"
debs=
for p in $GLIBC_PKGS; do
    cp "$GLIBC/${p}_${GLIBC_VER}_armhf.deb" "$T$G/infimech/glibc-tx/"
    debs="$debs $G/infimech/glibc-tx/${p}_${GLIBC_VER}_armhf.deb"
done
cp "$GLIBC/SHA256SUMS" "$T$G/infimech/glibc-tx/"
cp "$REPO/scripts/glibc_tx_edit.py" "$T$G/infimech/glibc-tx/" 2>/dev/null
have=$(in_t dpkg-query -W -f='${Version}' libc6)
if [ "$have" != "${GLIBC_VER%+tx1}" ]; then
    newest=$(printf '%s\n%s\n' "$have" "${GLIBC_VER%+tx1}" | sort -V | tail -n 1)
    if [ "$newest" = "$have" ] && [ "${ALLOW_OLD_GLIBC:-}" != 1 ]; then
        die "Debian's glibc is now $have, newer than the rebuilt $GLIBC_VER (a security update): rebuild it with steps/5_debian12/pc_glibc_update.sh $have, or ALLOW_OLD_GLIBC=1"
    fi
    echo "NOTE: Debian's glibc is $have; installing the rebuilt $GLIBC_VER in its place"
fi
# through apt, so libc-devtools gets its own dependencies
in_t $APT --allow-downgrades install $debs || die "installing the rebuilt glibc failed"
cat > "$T/etc/apt/preferences.d/glibc-tx" <<EOF
# glibc rebuilt for the Infimech TX / Flying Bear S1 vendor kernel (see
# /home/gem/infimech/glibc-tx). Keep it: stock Debian glibc cannot start on
# that kernel. A glibc security update has to be rebuilt the same way.
Package: $GLIBC_PKGS
Pin: version *+tx1
Pin-Priority: 1001
EOF
cat > "$T/etc/apt/preferences.d/no-firmware-compilers" <<'EOF'
# Firmware is built on a PC (WSL); these don't fit on the printer.
Package: gcc-arm-none-eabi binutils-arm-none-eabi libnewlib-arm-none-eabi libnewlib-dev libstdc++-arm-none-eabi-newlib gcc-avr avr-libc binutils-avr avrdude
Pin: release *
Pin-Priority: -1
EOF
in_t dpkg-query -W -f='${Package} ${Version}\n' $GLIBC_PKGS
in_t apt-get -s upgrade 2>/dev/null | grep -E '^Inst (libc6|libc-bin)' && die "apt would replace the rebuilt glibc"
n=$(QEMU_STRACE=1 chroot "$T" /usr/bin/python3 -c 'import os; os.stat("/"); os.listdir("/etc")' 2>&1 | grep -c -E '^[0-9]+ (statx|rseq)\(')
echo "statx+rseq calls with the rebuilt glibc: $n"
[ "$n" = 0 ] || die "the glibc still calls statx or rseq"

# ------------------------------------------------------------------ 4
say "4. user gem, sudo, system settings"
in_t groupadd -g 1000 gem 2>/dev/null; in_t useradd -m -u 1000 -g 1000 -s /bin/bash gem 2>/dev/null
in_t id gem > /dev/null || die "user gem missing"
for g in sudo dialout tty video; do in_t usermod -aG "$g" gem 2>/dev/null; done
in_t passwd -l gem > /dev/null
echo 'gem ALL=(ALL:ALL) NOPASSWD:ALL' > "$T/etc/sudoers.d/gem" && chmod 440 "$T/etc/sudoers.d/gem"
in_t visudo -c > /dev/null || die "sudoers check failed"
grep -q '[[:space:]]Octopus$' "$T/etc/hosts" || echo "127.0.1.1 Octopus" >> "$T/etc/hosts"
in_t git config --system --replace-all safe.directory '*'
printf '[global]\nextra-index-url=https://www.piwheels.org/simple\n' > "$T/etc/pip.conf"
ln -sf /usr/share/zoneinfo/Etc/UTC "$T/etc/localtime"; echo Etc/UTC > "$T/etc/timezone"

# ------------------------------------------------------------------ 5
say "5. Klipper, Moonraker, timelapse, Fluidd, HelixScreen (downloaded on the PC)"
git clone -q https://github.com/Klipper3d/klipper.git "$T$G/klipper-new" || die "Klipper clone failed"
git -C "$T$G/klipper-new" checkout -q -B master "$KLIPPER_REF" || die "Klipper $KLIPPER_REF not found"
git -C "$T$G/klipper-new" branch -q --set-upstream-to=origin/master master
git clone -q https://github.com/Arksine/moonraker.git "$T$G/moonraker" || die "Moonraker clone failed"
if [ "$MOONRAKER_REF" != master ]; then
    git -C "$T$G/moonraker" checkout -q -B master "$MOONRAKER_REF" || die "Moonraker $MOONRAKER_REF not found"
    git -C "$T$G/moonraker" branch -q --set-upstream-to=origin/master master
fi
git clone -q -b "$TIMELAPSE_REF" https://github.com/mainsail-crew/moonraker-timelapse.git "$T$G/moonraker-timelapse" || die "timelapse clone failed"
git clone -q -b "$FLUIDD_CONFIG_REF" https://github.com/fluidd-core/fluidd-config.git "$T$G/fluidd-config" || die "fluidd-config clone failed"
DL=$T/tmp/dl; mkdir -p "$DL"
curl -fsSL -o "$DL/fluidd.zip" "https://github.com/fluidd-core/fluidd/releases/download/$FLUIDD_VERSION/fluidd.zip" || die "Fluidd download failed"
mkdir -p "$T$G/fluidd" && unzip -q -o "$DL/fluidd.zip" -d "$T$G/fluidd" || die "Fluidd unzip failed"
curl -fsSL -o "$DL/helix.zip" "https://github.com/prestonbrown/helixscreen/releases/download/$HELIX_VERSION/helixscreen-pi32.zip" || die "HelixScreen download failed"
python3 - "$DL/helix.zip" "$T$G/helixscreen" <<'EOF' || die "HelixScreen unzip failed"
import os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
assert "release_info.json" in z.namelist(), "not a HelixScreen release zip"
for i in z.infolist():
    p = z.extract(i, sys.argv[2])
    mode = (i.external_attr >> 16) & 0o777
    if mode and not i.is_dir():
        os.chmod(p, mode)
EOF
rm -rf "$DL"
echo "fluidd: $(cat "$T$G/fluidd/release_info.json" 2>/dev/null)"
echo "helixscreen: $(cat "$T$G/helixscreen/release_info.json" 2>/dev/null)"
missing=$(in_t ldd $G/helixscreen/bin/helix-screen 2>&1 | grep 'not found')
[ -z "$missing" ] || die "HelixScreen is missing libraries: $missing"

# Moonraker's own list of Debian packages
mdeps=$(python3 - "$T$G/moonraker/scripts/system-dependencies.json" <<'EOF'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(0)
pk = d.get("debian", d)
# entries may carry a condition: "python3-libcamera; vendor == 'raspberry-pi' and distro_version >= '11'"
env = {"vendor": "debian", "distro_id": "debian", "distro_version": "12", "distro_like": "debian"}
out, skipped = [], []
for v in (pk.values() if isinstance(pk, dict) else [pk]):
    for e in (v if isinstance(v, list) else [v]):
        if not isinstance(e, str):
            continue
        name, _, cond = e.partition(";")
        name, cond = name.strip(), cond.strip()
        if not name or name == "packagekit":
            continue
        if cond:
            try:
                keep = bool(eval(cond, {"__builtins__": {}}, env))
            except Exception:
                keep = False
            if not keep:
                skipped.append(name)
                continue
        out.append(name)
if skipped:
    sys.stderr.write("not needed here (conditions): %s\n" % " ".join(sorted(set(skipped))))
print(" ".join(sorted(set(out))))
EOF
)
echo "Moonraker's packages: ${mdeps:-none found}"
[ -n "$mdeps" ] && { in_t $APT install $mdeps || die "Moonraker's packages failed"; }

# ------------------------------------------------------------------ 6
say "6. Python environments"
in_t python3 -m venv --system-site-packages $G/klippy-env || die "klippy-env failed"
in_t $G/klippy-env/bin/pip install --no-cache-dir --progress-bar off -r $G/klipper-new/scripts/klippy-requirements.txt \
    || die "klippy-env packages failed"
in_t $G/klippy-env/bin/python -c "import greenlet, cffi, jinja2, serial, numpy; print('klippy-env ok, numpy', numpy.__version__)" \
    || die "klippy-env import test failed"
in_t python3 -m venv $G/moonraker-env || die "moonraker-env failed"
in_t $G/moonraker-env/bin/pip install --no-cache-dir --progress-bar off -r $G/moonraker/scripts/moonraker-requirements.txt lmdb \
    || die "moonraker-env packages failed"
in_t sh -c "cd $G/klipper-new/klippy && $G/klippy-env/bin/python -c 'import chelper; chelper.get_ffi(); print(\"chelper ok\")'" \
    || die "Klipper's C helper failed"
in_t $G/klippy-env/bin/python -m compileall -q $G/klipper-new/klippy > /dev/null 2>&1
in_t $G/moonraker-env/bin/python -m compileall -q $G/moonraker/moonraker > /dev/null 2>&1

# ------------------------------------------------------------------ 7
say "7. host MCU program (Klipper's 'rpi' MCU), built in the emulator"
mkdir -p "$T$G/infimech/firmware" "$T$G/klipper-host"
printf 'CONFIG_MACH_LINUX=y\n' > "$T$G/infimech/firmware/config.host"
in_t sh -c "cd $G/klipper-new && make KCONFIG_CONFIG=$G/infimech/firmware/config.host OUT=$G/klipper-host/ olddefconfig > /dev/null \
    && make KCONFIG_CONFIG=$G/infimech/firmware/config.host OUT=$G/klipper-host/ -j\$(nproc)" > "$OUT/$NAME-host-build.log" 2>&1 \
    || { tail -n 20 "$OUT/$NAME-host-build.log"; die "host MCU build failed"; }
[ -x "$T$G/klipper-host/klipper.elf" ] && [ -f "$T$G/klipper-host/klipper.dict" ] || die "host MCU program missing"
echo "host MCU: $(grep -o '"version": *"[^"]*"' "$T$G/klipper-host/klipper.dict" | head -n 1)"

# ------------------------------------------------------------------ 8
say "8. this guide's files"
I=$G/infimech
mkdir -p "$T$I/svc" "$T$I/klippy_extras" "$T$I/screen" "$T$I/backup" "$T$I/clean" "$T$I/netblock" "$T$I/files"
install -m 755 "$F/kp.sh" "$F/local_mcu.sh" "$T$G/"
install -m 755 "$F/which_klipper.sh" "$F/klipper_links.sh" "$F/screen.sh" "$T$I/"
install -m 755 "$F/svc_loop.sh" "$T$I/svc/"
install -m 755 "$F/helix_run.sh" "$T$I/screen/"
install -m 755 "$F/supervisorctl" "$T/usr/local/bin/supervisorctl"
install -m 755 "$F/brightness" "$T/usr/bin/brightness"
install -m 644 "$F"/klippy_extras/*.py "$T$I/klippy_extras/"
install -m 755 "$REPO/scripts/fw_update.sh" "$T$I/firmware/"
install -m 644 "$F/klipper-v0.14.0-stm32f072-mainboard.dict" "$T$I/firmware/"
install -m 644 "$F/klipper-v0.14.0-stm32f072-mainboard.dict" "$T$I/"
install -m 755 "$REPO/steps/extras/netblock.sh" "$T$I/netblock/"
# vendor_expected/ is not copied: the installer writes the stock config
# (make_config.py --stock) and never reads it
cp -r "$F/config" "$T$I/files/" && install -m 644 "$F/make_config.py" "$F/check_print_start.gcode" "$T$I/files/"
echo stock > "$T$I/screen.conf"
in_t bash $I/klipper_links.sh
ls -l "$T$G/klipper-new/klippy/extras/" | grep -c 'infimech_' | sed 's/^/add-on links: /'
cat > "$T$G/moon.sh" <<'EOF'
#!/bin/bash
# Starts Moonraker (run from /run.sh through svc_loop.sh).
export PATH=/usr/local/sbin:/usr/local/bin:$PATH
cd /home/gem/moonraker
source /home/gem/printer_data/systemd/moonraker.env
exec /home/gem/moonraker-env/bin/python $MOONRAKER_ARGS
EOF
chmod 755 "$T$G/moon.sh"
# timelapse component inside Moonraker (not counted as a change by git)
ln -sf $G/moonraker-timelapse/component/timelapse.py "$T$G/moonraker/moonraker/components/timelapse.py"
echo "moonraker/components/timelapse.py" >> "$T$G/moonraker/.git/info/exclude"
# services for Moonraker's supervisord_cli provider (no real supervisord)
printf '%s\n' '; Not used by a real supervisord: describes the services for Moonraker.' \
    '; They are kept running by /home/gem/infimech/svc/svc_loop.sh (see /run.sh)' \
    '; and controlled through /usr/local/bin/supervisorctl.' \
    '[program:klipper]' 'command=/home/gem/kp.sh' \
    '[program:moonraker]' 'command=/home/gem/moon.sh' \
    '[program:klipper_mcu]' 'command=/home/gem/local_mcu.sh' > "$T/etc/supervisord.conf"
# Moonraker: update manager (the installer writes moonraker.conf from the template)
cat > "$T$I/clean/infimech_moonraker.conf" <<'EOF'
# Updates from Fluidd (Settings -> Software Updates). Klipper follows
# releases only. After a Klipper update the firmware must match: see
# /home/gem/infimech/firmware.
[update_manager]
channel: dev
refresh_interval: 168
enable_auto_refresh: False
enable_system_updates: True
enable_packagekit: False

[update_manager klipper]
channel: stable

[update_manager fluidd]
type: web
channel: stable
repo: fluidd-core/fluidd
path: /home/gem/fluidd

[update_manager timelapse]
type: git_repo
primary_branch: main
path: /home/gem/moonraker-timelapse
origin: https://github.com/mainsail-crew/moonraker-timelapse.git
managed_services: klipper moonraker

# HelixScreen (touchscreen). Moonraker replaces /home/gem/helixscreen with
# the new release; the user's files stay in printer_data/config/helixscreen
# (linked by infimech/screen/helix_run.sh).
[update_manager helixscreen]
type: web
channel: stable
repo: prestonbrown/helixscreen
path: /home/gem/helixscreen
EOF
cat > "$T$I/clean/moonraker.conf" <<'EOF'
# Moonraker for the Infimech TX V2 / Flying Bear S1 (mainline guide)
[server]
host: 0.0.0.0
port: 7125
klippy_uds_address: /home/gem/printer_data/comms/klippy.sock

[authorization]
trusted_clients:
    10.0.0.0/8
    127.0.0.0/8
    169.254.0.0/16
    172.16.0.0/12
    192.168.0.0/16
    FE80::/10
    ::1/128
cors_domains:
    *.lan
    *.local
    *://localhost
    *://localhost:*
    *://my.mainsail.xyz
    *://app.fluidd.xyz

[machine]
provider: supervisord_cli
validate_service: False
validate_config: False

[file_manager]
file_system_observer: none

[octoprint_compat]

[history]

[timelapse]
output_path: /home/gem/timelapse/
frame_path: /tmp/timelapse/
ffmpeg_binary_path: /usr/bin/ffmpeg

[include infimech_moonraker.conf]
EOF

# ------------------------------------------------------------------ 9
say "9. start files Tina runs, nginx, printer_data skeleton"
cat > "$T/init-service.sh" <<'EOF'
#!/bin/bash
# Started by Tina's go.sh at every boot (chroot /server/tmp ./init-service.sh).
# The factory version also ran /upstm32.sh here; this system does not.
sudo -u gem -i /run.sh
EOF
cat > "$T/run.sh" <<'EOF'
#!/bin/bash
# Started by init-service.sh as gem. Each service runs in its own restart
# loop (svc_loop.sh) in a tmux pane; supervisorctl (Moonraker) controls them.
cd ~
tmux new-session -s my_session -d -c ~
tmux split-window -h -t my_session
tmux split-window -v -t my_session:0.0
tmux split-window -v -t my_session:0.1
tmux split-window -v -t my_session:0.2
tmux split-window -v -t my_session:0.3
tmux send-keys -t my_session:0.4 'sleep 2 && sudo bash /home/gem/infimech/svc/svc_loop.sh klipper bash /home/gem/kp.sh' C-m
tmux send-keys -t my_session:0.1 'sudo bash /home/gem/infimech/svc/svc_loop.sh moonraker bash /home/gem/moon.sh' C-m
tmux send-keys -t my_session:0.2 'sudo nginx' C-m
tmux send-keys -t my_session:0.3 'sudo bash /home/gem/infimech/svc/svc_loop.sh klipper_mcu bash /home/gem/local_mcu.sh' C-m
tmux attach-session -t my_session
EOF
cat > "$T/shutdown.sh" <<'EOF'
#!/bin/bash
# Run by Tina's S100ki at power-off (chroot /server/tmp /shutdown.sh).
sudo pkill nginx
sudo pkill tmux
EOF
chmod 755 "$T/init-service.sh" "$T/run.sh" "$T/shutdown.sh"
: > "$T/updatestm32"          # Tina's go.sh flashes the stock STM32 firmware when this is missing
: > "$T/updatestm32.txt"      # the same for the S1's factory upstm32.sh
rm -f "$T/etc/nginx/sites-enabled/default"
cat > "$T/etc/nginx/conf.d/common_vars.conf" <<'EOF'
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}
EOF
cat > "$T/etc/nginx/conf.d/upstreams.conf" <<'EOF'
upstream apiserver {
    ip_hash;
    server 127.0.0.1:7125;
}
upstream mjpgstreamer1 {
    ip_hash;
    server 127.0.0.1:8080;
}
EOF
cat > "$T/etc/nginx/sites-available/fluidd" <<'EOF'
server {
    listen 80 default_server;
    access_log /var/log/nginx/fluidd-access.log;
    error_log /var/log/nginx/fluidd-error.log;
    root /home/gem/fluidd;
    index index.html;
    server_name _;
    client_max_body_size 0;
    proxy_request_buffering off;

    location / {
        try_files $uri $uri/ /index.html;
    }
    location = /index.html {
        add_header Cache-Control "no-store, no-cache, must-revalidate";
    }
    location /websocket {
        proxy_pass http://apiserver/websocket;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $http_host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_read_timeout 86400;
    }
    location ~ ^/(printer|api|access|machine|server)/ {
        proxy_pass http://apiserver$request_uri;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Host $http_host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Scheme $scheme;
        proxy_read_timeout 600;
    }
    location /timelapse/ {
        root /tmp;
    }
    location /webcam/ {
        postpone_output 0;
        proxy_buffering off;
        proxy_ignore_headers X-Accel-Buffering;
        access_log off;
        error_log off;
        proxy_pass http://mjpgstreamer1/;
    }
}
EOF
ln -sf /etc/nginx/sites-available/fluidd "$T/etc/nginx/sites-enabled/fluidd"
in_t nginx -t 2>&1 | tail -n 2
PD=$T$G/printer_data
mkdir -p "$PD/config" "$PD/logs" "$PD/comms" "$PD/gcodes" "$PD/database" "$PD/systemd" "$T$G/timelapse"
printf 'MOONRAKER_ARGS="/home/gem/moonraker/moonraker/moonraker.py -d /home/gem/printer_data"\n' > "$PD/systemd/moonraker.env"
printf '%s\n' klipper_mcu timelapse > "$PD/moonraker.asvc"

# ------------------------------------------------------------------ 10
say "10. tests in the emulator"
ok=1
in_t sh -c "cd /tmp && $G/klippy-env/bin/python $G/klipper-new/klippy/klippy.py --help > /dev/null 2>&1" && echo "ok: Klipper starts" || { echo "FAILED: Klipper start"; ok=0; }
in_t sh -c "cd $G/moonraker && $G/moonraker-env/bin/python -c 'import moonraker.server' 2>/dev/null || $G/moonraker-env/bin/python moonraker/moonraker.py --help > /dev/null 2>&1" \
    && echo "ok: Moonraker imports" || { echo "FAILED: Moonraker import"; ok=0; }
in_t bash -n $G/kp.sh && in_t bash -n $G/local_mcu.sh && in_t bash -n /run.sh && echo "ok: start scripts" || { echo "FAILED: start scripts"; ok=0; }
for c in "git --version" "python3 --version" "nginx -v" "tmux -V" "dfu-util -V" "iptables-legacy -V" "ls -l /home"; do
    in_t sh -c "$c" > /dev/null 2>&1 && echo "ok: $c" || { echo "FAILED: $c"; ok=0; }
done
for r in klipper-new moonraker moonraker-timelapse fluidd-config; do
    n=$(git -c safe.directory='*' -C "$T$G/$r" status --porcelain 2>/dev/null | wc -l)
    echo "git $r: $(git -c safe.directory='*' -C "$T$G/$r" describe --tags --always 2>/dev/null) on $(git -c safe.directory='*' -C "$T$G/$r" rev-parse --abbrev-ref HEAD), $n changes"
    [ "$n" = 0 ] || ok=0
done
[ $ok = 1 ] || die "a test failed - the image was not packed"

# ------------------------------------------------------------------ 11
say "11. clean up and pack"
umount_all; trap - EXIT
in_t apt-get clean
rm -rf "$T"/var/lib/apt/lists/* "$T"/var/cache/apt/*.bin "$T"/var/log/*.log "$T"/var/log/apt/* \
       "$T"/root/.cache "$T$G/.cache" "$T"/root/.bash_history "$T"/tmp/* "$T"/var/tmp/* "$T/debootstrap"
: > "$T/etc/machine-id"
echo Octopus > "$T/etc/hostname"   # debootstrap leaves the build PC's name here; Tina's name is Octopus
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$T/etc/resolv.conf"   # the installer copies the printer's own
MAN=$OUT/$NAME-manifest.txt
{
    echo "image: $NAME"
    echo "built: $(date -u '+%F %T') UTC"
    echo "debian: $(cat "$T/etc/debian_version")"
    echo "glibc: $(chroot "$T" dpkg-query -W -f='${Version}' libc6 2>/dev/null)"
    for r in klipper-new moonraker moonraker-timelapse fluidd-config; do
        echo "$r: $(git -c safe.directory='*' -C "$T$G/$r" describe --tags --always) $(git -c safe.directory='*' -C "$T$G/$r" rev-parse HEAD)"
    done
    echo "fluidd: $FLUIDD_VERSION"
    echo "helixscreen: $(cat "$T$G/helixscreen/release_info.json" 2>/dev/null | tr -d '\n')"
    echo "host mcu: $(grep -o '"version": *"[^"]*"' "$T$G/klipper-host/klipper.dict" | head -n 1)"
    echo "guide files: $(git -C "$REPO" describe --tags --always --dirty 2>/dev/null || echo 'not a git checkout')"
    echo "camera: $(chroot "$T" dpkg-query -W -f='${Package} ${Version}, ' ustreamer v4l-utils 2>/dev/null | sed 's/, $//')"
    echo "packages: $(chroot "$T" dpkg-query -W -f='${Package} ' 2>/dev/null | wc -w)"
} > "$MAN"
cp "$MAN" "$T/.infimech-image"
echo "unpacked size: $(du -sm "$T" | cut -f1) MB"
tar -C "$T" --numeric-owner -cpf - . | gzip -6 > "$OUT/$NAME.tar.gz" || die "packing failed"
(cd "$OUT" && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256")
echo "unpacked MB: $(du -sm "$T" | cut -f1)" >> "$MAN"
echo "sha256: $(cut -d' ' -f1 "$OUT/$NAME.tar.gz.sha256")" >> "$MAN"
ls -l "$OUT/$NAME.tar.gz"
cat "$MAN"
say "done in $(( ($(date +%s) - START) / 60 )) minutes: $OUT/$NAME.tar.gz"
echo "Next: sudo bash image/test_image.sh --work $T"
