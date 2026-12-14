#!/usr/bin/env python3
"""build_sticks.py - checks or rebuilds the USB sticks in usb-sticks/.

  python3 usb-sticks/tools/build_sticks.py            check only (default)
  python3 usb-sticks/tools/build_sticks.py --build    copy shared files, rewrite md5.txt
  python3 usb-sticks/tools/build_sticks.py --build --pictures
                                                      also redraw the screen pictures
                                                      (needs Pillow and DejaVu Sans Bold)
Checks: shared lib.sh and the launcher are the same as their sources, the
rescue stick's expected launcher md5 matches, version is "0", no Windows
line ends in the scripts, and md5.txt equals md5tool's sum of zy3d_files.
"""
import hashlib, os, re, shutil, sys

HERE = os.path.dirname(os.path.abspath(__file__))
STICKS = os.path.dirname(HERE)
REPO = os.path.dirname(STICKS)
sys.path.insert(0, HERE)
from md5tool import md5tool  # noqa: E402

LIB = os.path.join(STICKS, "src", "lib.sh")
LAUNCHER = os.path.join(REPO, "scripts", "boot", "helix_run.sh")
SHARED = {  # stick -> {file in zy3d_files: source}
    "info": {},
    "backup": {"lib.sh": LIB},
    "rescue": {"lib.sh": LIB, "helix_run.sh": LAUNCHER},
}
PICTURES = {
    "backup": ["working=Backup stick|Copying the settings...|Do not remove the stick@blue",
               "done=Backup done|You can remove the stick|Screen returns in 15 s@green"],
    "rescue": ["working=Rescue stick|Repairing network access...|Do not remove the stick@blue",
               "done=Rescue done|Remove the stick and read|rescue_report.txt on a PC@green"],
}

def md5file(p):
    return hashlib.md5(open(p, "rb").read()).hexdigest()

def main():
    build = "--build" in sys.argv
    pictures = "--pictures" in sys.argv
    bad = 0
    def problem(msg):
        nonlocal bad
        bad += 1
        print("  PROBLEM:", msg)
    for stick, shared in SHARED.items():
        z = os.path.join(STICKS, stick, "zy3d_files")
        print(f"{stick}:")
        for name, src in shared.items():
            dst = os.path.join(z, name)
            if build:
                shutil.copyfile(src, dst)
            elif not os.path.exists(dst) or md5file(dst) != md5file(src):
                problem(f"{name} differs from {os.path.relpath(src, REPO)}")
        if pictures and stick in PICTURES:
            import gen_pics
            for spec in PICTURES[stick]:
                name, rest = spec.split("=", 1)
                rest, color = rest.rsplit("@", 1)
                raw, _ = gen_pics.frame(rest.split("|"), color)
                open(os.path.join(z, "pics", name + ".raw"), "wb").write(raw)
        if stick == "rescue":
            want = re.search(r"^V5_MD5=([0-9a-f]{32})", open(os.path.join(z, "debug.sh")).read(), re.M)
            have = md5file(os.path.join(z, "helix_run.sh"))
            if not want or want.group(1) != have:
                problem(f"debug.sh expects launcher md5 {want.group(1) if want else '?'}, the copy is {have}")
        if open(os.path.join(z, "version"), "rb").read() != b"0\n":
            problem('version must be "0" (never an install)')
        for root, _, files in os.walk(z):
            for f in files:
                if f.endswith(".sh") and b"\r" in open(os.path.join(root, f), "rb").read():
                    problem(f"Windows line ends in {f}")
        m = os.path.join(STICKS, stick, "md5.txt")
        s = md5tool(z)
        if build:
            open(m, "w").write(s)
        elif not os.path.exists(m) or open(m).read().strip() != s:
            problem(f"md5.txt is not {s}")
        print(f"  md5 {s}")
    print("all good" if not bad else f"{bad} problem(s)")
    return 1 if bad else 0

if __name__ == "__main__":
    sys.exit(main())
