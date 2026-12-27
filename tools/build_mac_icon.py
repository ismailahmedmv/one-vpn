#!/usr/bin/env python3
"""Build the macOS app icon from the iOS artwork, or check that it is complete.

macOS before version 26 does not round app icons, so a full square image shows as a
square in the Dock. This puts the artwork on Apple's macOS icon grid: an 824 px
rounded tile with a soft shadow on a transparent 1024 px canvas.

    python3 tools/build_mac_icon.py          # rebuild (needs Pillow)
    python3 tools/build_mac_icon.py --check  # check every size (no dependencies)
"""

from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "ios/OneVPN/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
ICON_SET = ROOT / "macos/OneVPNMac/Assets.xcassets/AppIcon.appiconset"

# Every size and scale Apple asks for in a macOS icon set.
REQUIRED = {(size, scale) for size in (16, 32, 128, 256, 512) for scale in (1, 2)}
CANVAS, TILE, RADIUS = 1024, 824, 185.4
SMALL_SIZES = (16, 32, 64)  # Cropped closer so the shields stay readable.
SMALL_CROP = (124, 124, 924, 924)
PNG_RGBA = 6


def check(icon_set: Path = ICON_SET) -> list[str]:
    errors: list[str] = []
    found = set()
    for image in json.loads((icon_set / "Contents.json").read_text())["images"]:
        size = int(image["size"].split("x")[0])
        scale = int(image["scale"].rstrip("x"))
        label = f"{size}x{size}@{scale}x"
        found.add((size, scale))
        path = icon_set / image.get("filename", "")
        if not path.is_file():
            errors.append(f"{label}: no image")
            continue
        header = path.read_bytes()[:26]
        if header[:8] != b"\x89PNG\r\n\x1a\n":
            errors.append(f"{label}: {path.name} is not a PNG")
            continue
        width, height, _, color_type = struct.unpack(">IIBB", header[16:26])
        if (width, height) != (size * scale, size * scale):
            errors.append(f"{label}: {path.name} is {width}x{height}")
        if color_type != PNG_RGBA:
            errors.append(f"{label}: {path.name} has no transparency, so it shows as a square")
    errors += [f"{s}x{s}@{x}x: missing from Contents.json" for s, x in sorted(REQUIRED - found)]
    return errors


def tile_outline(origin: float, side: float, radius: float) -> list[tuple[float, float]]:
    """Points along a rounded square with Apple's continuous corners."""
    # One corner as Bezier segments: distances from the corner along each edge, in radii.
    start = (1.528665, 0.0)
    segments = [
        ((1.08849296, 0.0), (0.86840694, 0.0), (0.63149379, 0.07491139)),
        ((0.37282383, 0.16905956), (0.16905956, 0.37282383), (0.07491139, 0.63149379)),
        ((0.0, 0.86840694), (0.0, 1.08849296), (0.0, 1.528665)),
    ]
    corner = [start]
    for c1, c2, end in segments:
        p0 = corner[-1]
        for step in range(1, 33):
            t = step / 32
            u = 1 - t
            corner.append(tuple(
                u**3 * p0[i] + 3 * u * u * t * c1[i] + 3 * u * t * t * c2[i] + t**3 * end[i]
                for i in (0, 1)
            ))
    corner = [(x * radius, y * radius) for x, y in corner]
    quarters = [
        corner,
        [(x, side - y) for x, y in reversed(corner)],
        [(side - x, side - y) for x, y in corner],
        [(side - x, y) for x, y in reversed(corner)],
    ]
    return [(origin + x, origin + y) for quarter in quarters for x, y in quarter]


def build() -> None:
    from PIL import Image, ImageChops, ImageDraw, ImageFilter

    oversample = 4
    margin = (CANVAS - TILE) // 2
    mask = Image.new("L", (CANVAS * oversample,) * 2, 0)
    outline = tile_outline(margin * oversample, TILE * oversample, RADIUS * oversample)
    ImageDraw.Draw(mask).polygon(outline, fill=255)
    mask = mask.resize((CANVAS, CANVAS), Image.Resampling.LANCZOS)

    # Apple's template shadow: 12 px down, 28 px blur, half-strength black.
    blurred = ImageChops.offset(mask, 0, 12).filter(ImageFilter.GaussianBlur(14))
    shadow = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    shadow.putalpha(blurred.point(lambda value: value // 2))

    source = Image.open(SOURCE).convert("RGB")

    def master(artwork: Image.Image) -> Image.Image:
        tile = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
        tile.paste(artwork.resize((TILE, TILE), Image.Resampling.LANCZOS), (margin, margin))
        tile.putalpha(mask)
        return Image.alpha_composite(shadow, tile)

    full, close = master(source), master(source.crop(SMALL_CROP))
    for pixels in sorted({size * scale for size, scale in REQUIRED}):
        icon = close if pixels in SMALL_SIZES else full
        if pixels != CANVAS:
            icon = icon.resize((pixels, pixels), Image.Resampling.LANCZOS)
        icon.save(ICON_SET / f"AppIcon-{pixels}.png", optimize=True)


def main() -> int:
    if "--check" not in sys.argv[1:]:
        build()
    errors = check()
    for error in errors:
        print(f"Mac icon: {error}", file=sys.stderr)
    if not errors:
        print(f"Mac icon OK: all {len(REQUIRED)} sizes present.")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
