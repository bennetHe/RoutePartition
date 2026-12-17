"""Generate the RouteBar Pro app icon set (macOS) with Pillow.

Usage: python scripts/make_icon.py
Requires Pillow and numpy.
"""
from pathlib import Path
import json

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
ICONSET = ROOT / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"
ASSETS = ROOT / "Resources" / "Assets.xcassets"


def gradient(size: int, top: tuple[int, int, int], bottom: tuple[int, int, int]) -> Image.Image:
    array = np.zeros((size, size, 3), dtype=np.uint8)
    for y in range(size):
        t = y / (size - 1)
        for channel in range(3):
            array[y, :, channel] = int(top[channel] * (1 - t) + bottom[channel] * t)
    return Image.fromarray(array, "RGB").convert("RGBA")


def bezier(p0, p1, p2, p3, steps=80):
    points = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1 - t
        x = mt**3 * p0[0] + 3 * mt**2 * t * p1[0] + 3 * mt * t**2 * p2[0] + t**3 * p3[0]
        y = mt**3 * p0[1] + 3 * mt**2 * t * p1[1] + 3 * mt * t**2 * p2[1] + t**3 * p3[1]
        points.append((x, y))
    return points


def draw_icon(size: int = 1024, scale: int = 2) -> Image.Image:
    s = size * scale
    canvas = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    margin = int(s * 0.055)
    radius = int(s * 0.225)
    box = [margin, margin, s - margin, s - margin]
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)

    background = gradient(s, (10, 30, 58), (18, 63, 110))
    glow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    glow_draw = ImageDraw.Draw(glow)
    glow_draw.ellipse(
        [int(s * 0.1), int(s * 0.18), int(s * 0.95), int(s * 1.05)],
        fill=(56, 189, 248, 70),
    )
    glow = glow.filter(ImageFilter.GaussianBlur(int(s * 0.12)))
    background = Image.alpha_composite(background, glow)
    canvas.paste(background, (0, 0), mask)

    # subtle top highlight inside the rounded rect
    highlight = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    hd = ImageDraw.Draw(highlight)
    hd.rounded_rectangle(
        [margin + int(s * 0.012), margin + int(s * 0.012), s - margin - int(s * 0.012), int(s * 0.5)],
        radius=max(1, radius - int(s * 0.012)),
        outline=(180, 220, 255, 38),
        width=max(1, int(s * 0.004)),
    )
    canvas = Image.alpha_composite(canvas, highlight)

    draw = ImageDraw.Draw(canvas)
    source = (int(s * 0.235), int(s * 0.5))
    routes = [
        (
            (52, 101, 129),
            (247, 148, 29),
            [(int(s * 0.39), int(s * 0.30)), (int(s * 0.56), int(s * 0.20)), (int(s * 0.73), int(s * 0.235))],
        ),
        (
            (96, 165, 250),
            (37, 99, 235),
            [(int(s * 0.42), int(s * 0.5)), (int(s * 0.58), int(s * 0.5)), (int(s * 0.76), int(s * 0.5))],
        ),
        (
            (251, 191, 36),
            (234, 88, 12),
            [(int(s * 0.39), int(s * 0.70)), (int(s * 0.56), int(s * 0.80)), (int(s * 0.73), int(s * 0.765))],
        ),
    ]

    line_width = max(1, int(s * 0.031))
    end_radius = int(s * 0.045)
    for color, end_color, (c1, c2, end) in routes:
        points = bezier(source, c1, c2, end)
        draw.line(points, fill=color + (255,), width=line_width, joint="curve")
        # soft glow under the endpoint node
        glow_color = end_color
        draw.ellipse(
            [end[0] - end_radius - int(s * 0.02), end[1] - end_radius - int(s * 0.02),
             end[0] + end_radius + int(s * 0.02), end[1] + end_radius + int(s * 0.02)],
            fill=glow_color + (70,),
        )
        draw.ellipse(
            [end[0] - end_radius, end[1] - end_radius, end[0] + end_radius, end[1] + end_radius],
            fill=(255, 255, 255, 255),
            outline=end_color + (255,),
            width=max(1, int(s * 0.012)),
        )
        inner = int(end_radius * 0.45)
        draw.ellipse(
            [end[0] - inner, end[1] - inner, end[0] + inner, end[1] + inner],
            fill=end_color + (255,),
        )

    # source node
    source_outer = int(s * 0.075)
    source_inner = int(s * 0.045)
    draw.ellipse(
        [source[0] - source_outer, source[1] - source_outer, source[0] + source_outer, source[1] + source_outer],
        fill=(15, 42, 78, 255),
        outline=(255, 255, 255, 255),
        width=max(1, int(s * 0.014)),
    )
    draw.ellipse(
        [source[0] - source_inner, source[1] - source_inner, source[0] + source_inner, source[1] + source_inner],
        fill=(255, 255, 255, 255),
    )

    # tiny labels? Keep it clean, no text.
    return canvas.resize((size, size), Image.LANCZOS)


def main():
    ASSETS.mkdir(parents=True, exist_ok=True)
    ICONSET.mkdir(parents=True, exist_ok=True)

    master = draw_icon(1024)
    sizes = [
        ("16x16", "1x", 16, "icon_16x16.png"),
        ("16x16", "2x", 32, "icon_16x16@2x.png"),
        ("32x32", "1x", 32, "icon_32x32.png"),
        ("32x32", "2x", 64, "icon_32x32@2x.png"),
        ("128x128", "1x", 128, "icon_128x128.png"),
        ("128x128", "2x", 256, "icon_128x128@2x.png"),
        ("256x256", "1x", 256, "icon_256x256.png"),
        ("256x256", "2x", 512, "icon_256x256@2x.png"),
        ("512x512", "1x", 512, "icon_512x512.png"),
        ("512x512", "2x", 1024, "icon_512x512@2x.png"),
    ]
    images = []
    for size_name, scale, pixels, filename in sizes:
        master.resize((pixels, pixels), Image.LANCZOS).save(ICONSET / filename)
        images.append({
            "filename": filename,
            "idiom": "mac",
            "scale": scale,
            "size": size_name,
        })

    (ICONSET / "Contents.json").write_text(
        json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )
    (ASSETS / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Generated {len(images)} icons in {ICONSET}")


if __name__ == "__main__":
    main()
