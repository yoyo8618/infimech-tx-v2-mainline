#!/usr/bin/env python3
"""Build a fake Tina root for installer tests.

make_fake_tina.py ROOT KIND  writes ROOT/... and prints the md5 values the
test copy of supported.conf must use.
KIND: tx | s1 | s1-126 | s1-owner | converted
"""
import hashlib, os, re, sys

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
VE = os.path.join(REPO, 'steps', 'files', 'vendor_expected')
STOCK_SAVE_CONFIG = ['[gcode_macro SAVE_CONFIG]', 'rename_existing: SAVE_CONFIG_BASE',
                     'gcode:', '', '    SAVE_CONFIG_BASE', '    RESTART']


def w(root, path, text, mode=0o644):
    p = os.path.join(root, path.lstrip('/'))
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, 'w') as f:
        f.write(text)
    os.chmod(p, mode)
    return p


def md5(p):
    return hashlib.md5(open(p, 'rb').read()).hexdigest()


S1_REF = os.path.join(VE, 'expected_printer_config-s1-v1.0.24.txt')


def s1_ref():
    """The S1 reference, or (it is not published) the TX one with the S1
    first line: the installer only reads that line."""
    if os.path.isfile(S1_REF):
        return denormalize(S1_REF)
    pc = denormalize(os.path.join(VE, 'expected_printer_config.txt'))
    return '#OCTO-v1.0.24-20250702\n' + pc.split('\n', 1)[1]


def denormalize(ref):
    out = []
    for l in open(ref).read().split('\n'):
        if l == '@SAVE_CONFIG_MACRO@':
            out += STOCK_SAVE_CONFIG
            continue
        l = (l.replace('serial:@SERIAL@', 'serial:/dev/serial/by-id/usb-Klipper_stm32f072xb_mainboard-if00')
              .replace('check_gain_time:@BEDGAIN@', 'check_gain_time:400')
              .replace('filename:@SAVEVARS@', 'filename:/home/gem/klipper/config/saved_variables.cfg')
              .replace('@WIPE1@', '-0.15').replace('@WIPE2@', '-0.2')
              .replace('rotation_distance:@ROT_X@', 'rotation_distance:40')
              .replace('rotation_distance:@ROT_Y@', 'rotation_distance:40'))
        out.append(l)
    return '\n'.join(out)


PRINTER_CFG = """#OCTO-printer.cfg-v1.0.1-20240925
[include fluidd.cfg]
[include timelapse.cfg]
[virtual_sdcard]
path: /home/gem/printer_data/gcodes
on_error_gcode: CANCEL_PRINT
[include printer_config.cfg]
[mcu rpi]
serial: /tmp/klipper_host_mcu
[smart_effector]
z_offset: 0.00
[heater_bed]
control: pid
pid_Kp=66.771
pid_Ki=0.814
pid_Kd=1369.644

#*# <---------------------- SAVE_CONFIG ---------------------->
#*# DO NOT EDIT THIS BLOCK OR BELOW. The contents are auto-generated.
#*#
#*# [smart_effector]
#*# z_offset = -0.120
#*#
#*# [extruder]
#*# control = pid
#*# pid_kp = 38.510
#*# pid_ki = 7.780
#*# pid_kd = 47.656
"""


def main():
    root, kind = sys.argv[1], sys.argv[2]
    L = 'server/tmp'
    C = L + '/home/gem/printer_data/config'
    w(root, 'etc/issue', 'Welcome to Octopus 3D Printer\n')
    chain = {}
    for f in ['/etc/inittab', '/etc/init.d/rcS', '/etc/init.d/MountServer', '/etc/init.d/remote_update',
              '/etc/init.d/Network_select', '/etc/init.d/S100ki', '/etc/init.d/Kilpper_check.sh']:
        chain[f] = md5(w(root, f, 'fake %s\n' % f))
    hook = {}
    for f in ['/etc/udev/hotplug-udisk.sh', '/etc/udev/repair.sh', '/etc/udev/FindUpgrade.sh']:
        hook[f] = md5(w(root, f, 'fake %s\n' % f))
    w(root, 'proc/cmdline', 'root=/dev/mmcblk0p5 partitions=boot-resource@mmcblk0p1:env@mmcblk0p2:'
      'boot@mmcblk0p3:dtb@mmcblk0p4:rootfs@mmcblk0p5:UDISK@mmcblk0p6 x=y\n')
    boot = md5(w(root, 'dev/mmcblk0p3', 'boot-' + kind))
    dtb = md5(w(root, 'dev/mmcblk0p4', 'dtb-' + kind))
    w(root, 'proc/mounts', '/dev/root / ext4 ro,relatime 0 0\n/dev/mmcblk0p6 /server ext4 rw,relatime 0 0\n')
    w(root, 'proc/net/route', 'Iface\tDestination\tGateway\nwlan0\t00000000\t0101A8C0\n')
    for m in ['iptable_filter', 'ipt_REJECT']:
        w(root, 'lib/modules/4.9.191/kernel/%s.ko' % m, 'ko')
    screen = md5(w(root, 'opt/FdmPrinter', 'screen-' + ('tx' if kind == 'tx' else kind)))
    w(root, 'opt/FWVersion', {'tx': '1.0.23', 's1-126': '1.0.26'}.get(kind, '1.0.24') + '\n')
    # FAKE_MCU: the USB name of the motor board's firmware (stock: mainboard;
    # a factory-reset S1 spare showed the chip ID)
    w(root, 'dev/serial/by-id/usb-Klipper_stm32f072xb_%s-if00' % os.environ.get('FAKE_MCU', 'mainboard'), '')
    # Tina's go.sh bind-mounts /dev (and proc, sys) into /server/tmp at boot;
    # this folder stands for that mount (tests: only a "mounted" system sees USB)
    w(root, 'server/tmp/dev/bus/usb/.mounted-at-boot', '')
    # Debian side
    go = md5(w(root, L + '/go.sh', '#!/bin/bash\n# stock go.sh\n', 0o755))
    w(root, L + '/updatestm32', '')
    w(root, L + '/update_stm32.sh', 'echo 228 > /sys/class/gpio/export\necho 142 > /sys/class/gpio/export\n')
    if kind == 'tx':
        w(root, L + '/init-service.sh', '#!/bin/bash\nsudo -u gem -i /run.sh\n')
        w(root, L + '/run.sh', '#!/bin/bash\ncd ~\n')
    else:
        w(root, L + '/init-service.sh', '#!/bin/bash\nsudo /upstm32.sh\nsudo -u gem -i /run.sh\n')
        w(root, L + '/run.sh', '#!/bin/bash\nsudo /find-acm.sh\ncd ~\n')
    w(root, L + '/usr/bin/python3', '', 0o755)
    w(root, L + '/etc/debian_version', '12.15\n' if kind == 'converted' else '11.9\n')
    w(root, L + '/tmp/.keep', '')
    if kind == 'tx':
        pc = denormalize(os.path.join(VE, 'expected_printer_config.txt'))
    elif kind in ('s1', 's1-126'):
        pc = s1_ref()
        if kind == 's1-126':
            pc = pc.replace('[include KAMP_Settings.cfg]\n',
                            '[include KAMP_Settings.cfg]\n[include power_loss_recovery.cfg]\n', 1)
    elif kind == 's1-owner':
        pc = s1_ref()
        pc = pc.replace('probe_accel:40', 'probe_accel:20')
    else:
        pc = denormalize(os.path.join(VE, 'expected_printer_config.txt'))
    if kind == 'converted':
        w(root, L + '/home/gem/printer_data/config_new/printer_config.cfg', pc)
        os.makedirs(os.path.join(root, L, 'home/gem/klipper-new'), exist_ok=True)
        os.symlink('config_new', os.path.join(root, C))
    else:
        w(root, C + '/printer_config.cfg', pc)
        w(root, C + '/printer.cfg', PRINTER_CFG)
        for f in ['fluidd.cfg', 'timelapse.cfg', 'init.cfg', 'KAMP_Settings.cfg']:
            w(root, C + '/' + f, '# %s\n' % f)
    print('BOOT=%s DTB=%s SCREEN=%s GO=%s' % (boot, dtb, screen, go))
    for f, m in chain.items():
        print('CHAIN %s|%s' % (f, m))


main()
