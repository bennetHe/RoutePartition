"""Generate the RouteBar Pro app icon set (macOS) with Pillow.

The icon is a purple gradient rounded square with a white Y-shaped split arrow,
matching the dark/purple RouteBar-style interface accent.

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


def cubic(p0, p1, p2, p3, steps=160):
    points = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1 - t
        x = mt**3 * p0[0] + 3 * mt * mt * t * p1[0] + 3 * mt * t * t * p2[0] + t**3 * p3[0]
        y = mt**3 * p0[1] + 3 * mt * mt * t * p1[1] + 3 * mt * t * t * p2[1] + t**3 * p3[1]
        points.append((x, y))
    return points


def capsule(draw, p1, p2, width, fill=255):
    radius = width / 2
    draw.line([p1, p2], fill=fill, width=int(round(width)))
    for point in (p1, p2):
        draw.ellipse(
            [point[0] - radius, point[1] - radius, point[0] + radius, point[1] + radius],
            fill=fill,
        )


def draw_icon(size: int = 1024, scale: int = 4) -> Image.Image:
    s = size * scale
    margin = int(s * 0.0732)
    radius = int(s * 0.225)

    # Vertical violet gradient, matching the UI accent.
    top = np.array((150, 130, 254), dtype=np.float32)
    bottom = np.array((90, 64, 208), dtype=np.float32)
    array = np.zeros((s, s, 3), dtype=np.float32)
    for y in range(s):
        t = y / (s - 1)
        array[y, :, :] = top * (1 - t) + bottom * t
    background = Image.fromarray(np.clip(array, 0, 255).astype(np.uint8), "RGB").convert("RGBA")

    # Soft highlight in the upper-left of the tile.
    glow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse(
        [-int(s * 0.20), -int(s * 0.40), int(s * 0.80), int(s * 0.50)],
        fill=(255, 255, 255, 30),
    )
    glow = glow.filter(ImageFilter.GaussianBlur(int(s * 0.13)))
    background = Image.alpha_composite(background, glow)

    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [margin, margin, s - margin, s - margin], radius=radius, fill=255
    )
    canvas = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    canvas.paste(background, (0, 0), mask)

    edge = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle(
        [margin, margin, s - margin, s - margin],
        radius=radius,
        outline=(214, 205, 255, 55),
        width=max(1, int(s * 0.0025)),
    )
    canvas = Image.alpha_composite(canvas, edge)

    # White split-arrow symbol.
    symbol = Image.new("L", (s, s), 0)
    draw = ImageDraw.Draw(symbol)
    stroke = 66 / 1024 * s
    radius = stroke / 2

    def point(x, y):
        return (x * s, y * s)

    capsule(draw, point(0.5, 0.708), point(0.5, 0.535), stroke)

    for side in (-1, 1):
        branch = cubic(
            point(0.5, 0.545),
            point(0.5, 0.475),
            point(0.5 + side * 0.082, 0.447),
            point(0.5 + side * 0.148, 0.382),
        )
        for p in branch:
            draw.ellipse([p[0] - radius, p[1] - radius, p[0] + radius, p[1] + radius], fill=255)

        tip = point(0.5 + side * 0.196, 0.3125)
        wing = point(0.5 + side * 0.072, 0.3125)
        leg = point(0.5 + side * 0.196, 0.440)
        capsule(draw, tip, wing, stroke)
        capsule(draw, tip, leg, stroke)
        draw.ellipse([tip[0] - radius, tip[1] - radius, tip[0] + radius, tip[1] + radius], fill=255)

    shadow_alpha = symbol.filter(ImageFilter.GaussianBlur(int(s * 0.007))).point(
        lambda a: int(a * 0.16)
    )
    shadow = Image.new("RGBA", (s, s), (40, 25, 120, 0))
    shadow.putalpha(shadow_alpha)
    canvas = Image.alpha_composite(canvas, shadow)

    white = Image.new("RGBA", (s, s), (255, 255, 255, 0))
    white.putalpha(symbol)
    canvas = Image.alpha_composite(canvas, white)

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
    for size_name, scale_name, pixels, filename in sizes:
        master.resize((pixels, pixels), Image.LANCZOS).save(ICONSET / filename)
        images.append(
            {
                "filename": filename,
                "idiom": "mac",
                "scale": scale_name,
                "size": size_name,
            }
        )

    (ICONSET / "Contents.json").write_text(
        json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2)
        + "\n",
        encoding="utf-8",
    )
    (ASSETS / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Generated {len(images)} icons in {ICONSET}")


if __name__ == "__main__":
    main()
