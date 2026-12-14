#!/usr/bin/env python3
"""gen_pics.py - makes the stick's screen pictures as raw frame-buffer
frames for the TX / S1 display (480x272, 32 bits per pixel).
Usage: gen_pics.py <out_dir> <name>=<line1|line2|...>[@color] ...
color: blue (working), green (done), red (refused). Settings below come
from the display probe (stick2_probe.sh)."""
import sys, os
from PIL import Image, ImageDraw, ImageFont

W, H = 480, 272
ROTATE_180 = True        # HelixScreen runs with HELIX_DISPLAY_ROTATION=180 on this panel
BYTE_ORDER = "BGRA"      # probe: HelixScreen background reads 1c 19 19 ff
ALPHA = 255
COLORS = {"blue": (20, 60, 140), "green": (20, 110, 50), "red": (150, 30, 30), "grey": (60, 60, 60)}
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"

def frame(lines, color):
    img = Image.new("RGB", (W, H), COLORS[color])
    d = ImageDraw.Draw(img)
    sizes = [40] + [26] * (len(lines) - 1)
    fonts = [ImageFont.truetype(FONT, s) for s in sizes]
    heights = [d.textbbox((0, 0), t, font=f)[3] for t, f in zip(lines, fonts)]
    gap = 18
    y = (H - (sum(heights) + gap * (len(lines) - 1))) // 2
    for t, f, h in zip(lines, fonts, heights):
        w = d.textlength(t, font=f)
        d.text(((W - w) // 2, y), t, font=f, fill=(255, 255, 255))
        y += h + gap
    if ROTATE_180:
        img = img.rotate(180)
    rgba = img.convert("RGBA")
    r, g, b, a = rgba.split()
    a = a.point(lambda _: ALPHA)
    ch = {"R": r, "G": g, "B": b, "A": a}
    return Image.merge("RGBA", [ch[c] for c in BYTE_ORDER]).tobytes(), img

if __name__ == "__main__":
    out = sys.argv[1]; os.makedirs(out, exist_ok=True)
    for spec in sys.argv[2:]:
        name, rest = spec.split("=", 1)
        color = "grey"
        if "@" in rest:
            rest, color = rest.rsplit("@", 1)
        raw, img = frame(rest.split("|"), color)
        assert len(raw) == W * H * 4
        open(os.path.join(out, name + ".raw"), "wb").write(raw)
        (img.rotate(180) if ROTATE_180 else img).save(os.path.join(out, name + "_preview.png"))
