#!/usr/bin/env python3
"""Generate crisp Cuevo app icons across iOS, Android, Desktop, and Windows Installer."""

from __future__ import annotations

import json
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parent.parent

# Warm Indie Studio Palette
BG_DARK = (20, 18, 20)        # #141214
BG_WARM = (34, 29, 34)        # #221D22 subtle radial warmth
PEACH = (247, 178, 139)       # #F7B28B
MINT = (167, 215, 197)        # #A7D7C5
INK_BRIGHT = (255, 253, 249)  # #FFFDF9
INK_PRIMARY = (247, 243, 238) # #F7F3EE
INK_MUTED = (169, 159, 166)   # #A99FA6


def _render_backdrop(size: int) -> Image.Image:
    base = Image.new("RGBA", (size, size), (*BG_DARK, 255))
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    cx = cy = size / 2.0
    r = size * 0.44
    gdraw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(*BG_WARM, 215))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=size * 0.16))
    return Image.alpha_composite(base, glow)


def _render_emblem(size: int, scale: float = 1.0) -> Image.Image:
    """Render transparent RGBA emblem (stylized C cue-lens + text lines + mint live dot)."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    cx = cy = size / 2.0

    # Subtle outer camera lens ring
    ring_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(ring_layer)
    outer_ring_r = size * 0.385 * scale
    rdraw.ellipse(
        (cx - outer_ring_r, cy - outer_ring_r, cx + outer_ring_r, cy + outer_ring_r),
        outline=(*INK_PRIMARY, 22),
        width=max(2, int(size * 0.012 * scale)),
    )
    layer = Image.alpha_composite(layer, ring_layer)

    # Geometric "C" camera-lens / cue bracket in warm peach
    c_r_outer = size * 0.315 * scale
    c_stroke = size * 0.088 * scale
    c_r_inner = c_r_outer - c_stroke
    c_r_mid = (c_r_outer + c_r_inner) / 2.0

    c_mask = Image.new("L", (size, size), 0)
    mdraw = ImageDraw.Draw(c_mask)
    mdraw.ellipse((cx - c_r_outer, cy - c_r_outer, cx + c_r_outer, cy + c_r_outer), fill=255)
    mdraw.ellipse((cx - c_r_inner, cy - c_r_inner, cx + c_r_inner, cy + c_r_inner), fill=0)

    # Cut open the right-facing mouth between -50 deg and +50 deg
    open_deg = 50.0
    cut_r = c_r_outer * 1.4
    p1 = (
        cx + cut_r * math.cos(math.radians(-open_deg)),
        cy + cut_r * math.sin(math.radians(-open_deg)),
    )
    p2 = (
        cx + cut_r * math.cos(math.radians(open_deg)),
        cy + cut_r * math.sin(math.radians(open_deg)),
    )
    mdraw.polygon([(cx, cy), p1, (cx + cut_r, cy - cut_r * 0.45), (cx + cut_r, cy + cut_r * 0.45), p2], fill=0)

    # Add smooth rounded circular end-caps at both arc tips
    cap_r = c_stroke / 2.0
    for angle in (-open_deg, open_deg):
        rad = math.radians(angle)
        ex = cx + c_r_mid * math.cos(rad)
        ey = cy + c_r_mid * math.sin(rad)
        mdraw.ellipse((ex - cap_r, ey - cap_r, ex + cap_r, ey + cap_r), fill=255)

    c_colored = Image.new("RGBA", (size, size), (*PEACH, 255))
    c_colored.putalpha(c_mask)
    layer = Image.alpha_composite(layer, c_colored)

    # Floating teleprompter text lines inside the "C"
    tdraw = ImageDraw.Draw(layer)
    bar_h = size * 0.044 * scale
    bar_gap = size * 0.082 * scale
    bar_left = cx - size * 0.135 * scale

    lines = [
        (cy - bar_gap, size * 0.250 * scale, (*INK_BRIGHT, 255)),     # Active reading line
        (cy, size * 0.210 * scale, (*INK_PRIMARY, 215)),              # Next line
        (cy + bar_gap, size * 0.160 * scale, (*INK_MUTED, 175)),      # Trailing line
    ]
    for ly, lw, color in lines:
        y0 = ly - bar_h / 2.0
        y1 = ly + bar_h / 2.0
        tdraw.rounded_rectangle(
            (bar_left, y0, bar_left + lw, y1),
            radius=bar_h / 2.0,
            fill=color,
        )

    # Subtle soft mint live indicator dot cleanly spaced at upper-right
    dot_x = cx + size * 0.285 * scale
    dot_y = cy - size * 0.235 * scale
    dot_r = size * 0.043 * scale

    dot_glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    dg_draw = ImageDraw.Draw(dot_glow)
    glow_r = dot_r * 1.95
    dg_draw.ellipse(
        (dot_x - glow_r, dot_y - glow_r, dot_x + glow_r, dot_y + glow_r),
        fill=(*MINT, 85),
    )
    dot_glow = dot_glow.filter(ImageFilter.GaussianBlur(radius=size * 0.025 * scale))
    layer = Image.alpha_composite(layer, dot_glow)

    ddraw = ImageDraw.Draw(layer)
    ddraw.ellipse(
        (dot_x - dot_r, dot_y - dot_r, dot_x + dot_r, dot_y + dot_r),
        fill=(*MINT, 255),
    )
    return layer


def _save_rgb_png(img: Image.Image, path: Path, px: int) -> None:
    resized = img.resize((px, px), Image.Resampling.LANCZOS).convert("RGB")
    path.parent.mkdir(parents=True, exist_ok=True)
    resized.save(path, format="PNG", optimize=True)


def _save_rgba_png(img: Image.Image, path: Path, px: int) -> None:
    resized = img.resize((px, px), Image.Resampling.LANCZOS).convert("RGBA")
    path.parent.mkdir(parents=True, exist_ok=True)
    resized.save(path, format="PNG", optimize=True)


def _save_ico(master_rgb: Image.Image, path: Path, sizes: list[int]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    # Pillow builds multi-size ICO from the largest image via sizes=
    largest = master_rgb.resize((max(sizes), max(sizes)), Image.Resampling.LANCZOS).convert("RGBA")
    largest.save(path, format="ICO", sizes=[(s, s) for s in sizes])


def main() -> None:
    hi_res = 2048
    backdrop = _render_backdrop(hi_res)
    emblem = _render_emblem(hi_res, scale=1.0)
    master_rgba = Image.alpha_composite(backdrop, emblem)
    master_rgb = master_rgba.convert("RGB")

    # 1. Master & Windows ICO
    _save_rgb_png(master_rgb, ROOT / "assets" / "icons" / "cuevo_icon_1024.png", 1024)
    _save_ico(master_rgb, ROOT / "assets" / "icons" / "cuevo.ico", [16, 24, 32, 48, 64, 128, 256])

    # 2. Desktop Favicons
    _save_rgb_png(master_rgb, ROOT / "desktop" / "public" / "favicon.png", 64)
    _save_ico(master_rgb, ROOT / "desktop" / "public" / "favicon.ico", [16, 32, 48, 64])

    # 3. iOS AppIcon.appiconset (strictly opaque RGB — zero alpha channel!)
    ios_dir = ROOT / "mobile" / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    contents = json.loads((ios_dir / "Contents.json").read_text(encoding="utf-8"))
    for entry in contents["images"]:
        filename = entry["filename"]
        base_str = entry["size"].split("x")[0]
        scale_val = int(entry["scale"].rstrip("x"))
        px = int(round(float(base_str) * scale_val))
        _save_rgb_png(master_rgb, ios_dir / filename, px)

    # 4. Android Legacy + Adaptive Icons
    android_res = ROOT / "mobile" / "android" / "app" / "src" / "main" / "res"
    legacy_sizes = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for folder, px in legacy_sizes.items():
        _save_rgb_png(master_rgb, android_res / folder / "ic_launcher.png", px)

    adaptive_fg = _render_emblem(hi_res, scale=0.66)
    adaptive_sizes = {
        "mipmap-mdpi": 108,
        "mipmap-hdpi": 162,
        "mipmap-xhdpi": 216,
        "mipmap-xxhdpi": 324,
        "mipmap-xxxhdpi": 432,
    }
    for folder, px in adaptive_sizes.items():
        _save_rgba_png(adaptive_fg, android_res / folder / "ic_launcher_foreground.png", px)

    colors_xml = android_res / "values" / "colors.xml"
    colors_xml.write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<resources>\n"
        '    <color name="ic_launcher_background">#141214</color>\n'
        "</resources>\n",
        encoding="utf-8",
    )

    anydpi_dir = android_res / "mipmap-anydpi-v26"
    anydpi_dir.mkdir(parents=True, exist_ok=True)
    (anydpi_dir / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        "</adaptive-icon>\n",
        encoding="utf-8",
    )

    print("Generated all Cuevo icons cleanly.")


if __name__ == "__main__":
    main()
