#!/usr/bin/env python3
"""
prepare_boot_splash.py
Validates an OEM logo (PNG or SVG), automatically calculates the optimal size
for the screen resolution (preserving aspect ratio without overlapping Plymouth's
spinner or bottom distro watermark), warns if a PNG must be upscaled, and
generates a 1:1 black background-tile.png for Plymouth's `two-step` module.

Uses only the Python standard library + ImageMagick (`magick` or `convert`).
"""

import argparse
import os
import re
import shutil
import struct
import subprocess
import sys
import xml.etree.ElementTree as ET


def find_imagemagick():
    for cmd in ("magick", "convert"):
        path = shutil.which(cmd)
        if path:
            return path
    return None


def read_png_dimensions(path):
    """Validate PNG magic bytes and read (width, height) from the IHDR chunk."""
    with open(path, "rb") as f:
        header = f.read(24)
    if len(header) < 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        return None
    width, height = struct.unpack(">II", header[16:24])
    if width == 0 or height == 0:
        return None
    return width, height


def parse_svg_length(val):
    if not val:
        return None
    m = re.match(r"^\s*([0-9]*\.?[0-9]+)", val)
    if not m:
        return None
    num = float(m.group(1))
    return num if num > 0 else None


def read_svg_dimensions(path):
    """Validate that the file is a real SVG and extract (width, height) aspect info."""
    try:
        tree = ET.parse(path)
        root = tree.getroot()
    except Exception:
        return None

    tag = root.tag.split("}")[-1].lower()
    if tag != "svg":
        return None

    viewbox = root.attrib.get("viewBox") or root.attrib.get("viewbox")
    if viewbox:
        parts = re.split(r"[\s,]+", viewbox.strip())
        if len(parts) == 4:
            try:
                vb_w, vb_h = float(parts[2]), float(parts[3])
                if vb_w > 0 and vb_h > 0:
                    return vb_w, vb_h
            except ValueError:
                pass

    w = parse_svg_length(root.attrib.get("width"))
    h = parse_svg_length(root.attrib.get("height"))
    if w and h:
        return w, h
    # Valid SVG without explicit dimensions: let ImageMagick determine bounds
    return 0.0, 0.0


def detect_logo_type(path):
    """Return ('png'|'svg', width, height) or raise ValueError."""
    if not os.path.isfile(path):
        raise ValueError(f"File not found: {path}")

    ext = os.path.splitext(path)[1].lower()
    if ext == ".png":
        dims = read_png_dimensions(path)
        if not dims:
            raise ValueError(f"'{path}' has .png extension but is not a valid PNG file.")
        return "png", dims[0], dims[1]

    if ext == ".svg":
        dims = read_svg_dimensions(path)
        if dims is None:
            raise ValueError(f"'{path}' has .svg extension but is not a valid SVG file.")
        return "svg", dims[0], dims[1]

    raise ValueError(f"Unsupported format '{ext or '(none)'}'. Only .png and .svg are supported.")


def compute_fit_size(src_w, src_h, scr_w, scr_h, requested_height=None):
    """
    Compute (final_w, final_h, offset_y) centered horizontally and centered
    vertically at 42% of screen height (safe margin above spinner at 70%).
    """
    max_w = int(scr_w * 0.22)
    max_h = int(scr_h * 0.40)  # never reach the spinner at 70%
    default_h = int(scr_h * 0.17)  # ~184px on 1080p (OEM BGRT proportion)

    target_h = requested_height if requested_height is not None else default_h
    target_h = max(32, min(target_h, max_h))

    if src_w > 0 and src_h > 0:
        aspect = src_w / src_h
        final_h = target_h
        final_w = round(final_h * aspect)
        if final_w > max_w:
            final_w = max_w
            final_h = max(1, round(final_w / aspect))
    else:
        final_h = target_h
        final_w = target_h

    center_y = int(scr_h * 0.42)
    offset_y = max(0, center_y - final_h // 2)
    # Double-check bottom stays clearly above spinner (70%)
    max_bottom = int(scr_h * 0.62)
    if offset_y + final_h > max_bottom:
        offset_y = max(0, max_bottom - final_h)

    return final_w, final_h, offset_y


def main():
    parser = argparse.ArgumentParser(description="Validate, auto-size, and render a Plymouth OEM background-tile.png.")
    parser.add_argument("--logo", required=True, help="Path to the input .png or .svg logo")
    parser.add_argument("--output", required=True, help="Path to output background-tile.png")
    parser.add_argument("--width", type=int, default=1920, help="Screen width in pixels (default: 1920)")
    parser.add_argument("--height", type=int, default=1080, help="Screen height in pixels (default: 1080)")
    parser.add_argument("--logo-height", type=int, default=None, help="Optional target logo height in pixels (auto if omitted)")
    parser.add_argument("--yes", action="store_true", help="Continue without prompting if a PNG requires upscaling")
    args = parser.parse_args()

    im_cmd = find_imagemagick()
    if not im_cmd:
        print("[!] ImageMagick ('magick' or 'convert') is not installed.", file=sys.stderr)
        sys.exit(1)

    try:
        kind, src_w, src_h = detect_logo_type(args.logo)
    except ValueError as e:
        print(f"[!] {e}", file=sys.stderr)
        sys.exit(1)

    scr_w, scr_h = args.width, args.height
    final_w, final_h, offset_y = compute_fit_size(src_w, src_h, scr_w, scr_h, args.logo_height)

    print(f"[*] Logo format: {kind.upper()} | Source: {src_w:.0f}x{src_h:.0f} | Screen: {scr_w}x{scr_h}")
    if kind == "svg":
        print(f"[*] Vector SVG scales cleanly -> target height: {final_h}px (y={offset_y}px)")
    else:
        print(f"[*] Auto-fitted PNG size: {final_w}x{final_h}px (y={offset_y}px)")
        if final_w > src_w or final_h > src_h:
            scale = max(final_w / src_w, final_h / src_h)
            print("")
            print(f"[!] WARNING: This PNG ({int(src_w)}x{int(src_h)}) is smaller than the target size ({final_w}x{final_h}).")
            print(f"    It will be upscaled by {scale:.2f}x and may look blurry or pixelated on boot.")
            print("    Tip: use an SVG or a higher-resolution PNG for crisp results.")
            if not args.yes and sys.stdin.isatty():
                ans = input("    Continue anyway? [y/N]: ").strip().lower()
                if ans not in ("y", "yes", "s", "si"):
                    print("[*] Cancelled by user.")
                    sys.exit(2)

    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    cmd = [
        im_cmd,
        "-size", f"{scr_w}x{scr_h}", "xc:black",
        "(",
        "-background", "none",
        "-density", "150",
        args.logo,
        "-trim", "+repage",
        "-resize", f"{int(scr_w * 0.22)}x{final_h}",
        ")",
        "-gravity", "North",
        "-geometry", f"+0+{offset_y}",
        "-composite",
        f"PNG24:{args.output}",
    ]
    res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if res.returncode != 0:
        print("[!] ImageMagick failed to render background-tile.png:", file=sys.stderr)
        print(res.stderr.strip(), file=sys.stderr)
        sys.exit(1)

    os.chmod(args.output, 0o644)
    print(f"[+] Rendered {args.output} ({scr_w}x{scr_h}, pure black + centered {kind.upper()} logo)")


if __name__ == "__main__":
    main()
