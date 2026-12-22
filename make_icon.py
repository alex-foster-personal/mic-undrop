# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow>=10"]
# ///
"""make_icon.py -- render Resources/AppIcon.icns for Mic Undrop.

A microphone with a red slash through it. The picture IS the thesis: the app exists to
take the mic AWAY from whatever grabbed it, because an open mic on a Bluetooth headset
drags playback down into headset mode.
"""
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
OUT = HERE / "Resources" / "AppIcon.icns"
C = 1024
TILE, CORNER = 824, 185
BG1, BG2 = (34, 20, 24), (17, 10, 12)
MIC, CUT = (236, 238, 242), (232, 68, 72)


def tile() -> Image.Image:
    img = Image.new("RGBA", (TILE, TILE), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for y in range(TILE):  # vertical gradient
        t = y / TILE
        d.line([(0, y), (TILE, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(BG1, BG2)))
    mask = Image.new("L", (TILE, TILE), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, TILE - 1, TILE - 1], CORNER, fill=255)
    img.putalpha(mask)

    d = ImageDraw.Draw(img)
    cx = TILE // 2

    # capsule
    d.rounded_rectangle([cx - 96, 178, cx + 96, 482], 96, fill=MIC)
    # cradle
    d.arc([cx - 178, 300, cx + 178, 590], start=0, end=180, fill=MIC, width=40)
    # stem and base
    d.line([(cx, 566), (cx, 646)], fill=MIC, width=40)
    d.rounded_rectangle([cx - 132, 626, cx + 132, 666], 20, fill=MIC)

    # the slash: drawn twice, dark underlay first, so it reads as cutting THROUGH the mic
    for colour, width in (((17, 10, 12), 78), (CUT, 42)):
        d.line([(cx - 232, 660), (cx + 232, 168)], fill=colour, width=width)
    return img


def main() -> None:
    canvas = Image.new("RGBA", (C, C), (0, 0, 0, 0))
    canvas.paste(tile(), ((C - TILE) // 2, (C - TILE) // 2), tile())
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "AppIcon.iconset"
        iconset.mkdir()
        for size in (16, 32, 64, 128, 256, 512, 1024):
            canvas.resize((size, size), Image.LANCZOS).save(iconset / f"icon_{size}x{size}.png")
            half = size // 2
            if half >= 16:
                canvas.resize((size, size), Image.LANCZOS).save(iconset / f"icon_{half}x{half}@2x.png")
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(OUT)], check=True)
    print(f"[OK] {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
