#!/usr/bin/env python3
"""App Store "Header and Search Results" creative assets (optional, iOS 27+).

Writes to docs/appstore/creative/:
  universal-5244x2950.png   one asset for both placements (art safe area 1402x962 at 1921,660)
  header-3840x1646.png      product page header        (art safe area 1646x661 at 1097,493)
  search-3840x2560.png      search results             (art safe area 2168x1030 at 836,765)
Key art (the mark and the phrase) stays inside the safe area; phones and colour fill the rest.
Usage: python3 tools/creative_assets.py
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import appstore_screens as A  # noqa: E402
import make_icon as M  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "build" / "appstore-raw"
OUT = ROOT / "docs" / "appstore" / "creative"
LOOK = dict(top=(52, 44, 140), bottom=(108, 102, 217), blobs=[(255, 131, 96), (90, 220, 255)])


def background(w, h):
    A.W, A.H = w, h
    try:
        img = A.gradient(LOOK["top"], LOOK["bottom"]).convert("RGBA")
    finally:
        A.W, A.H = 1320, 2868
    blobs = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(blobs)
    r = int(h * 0.75)
    d.ellipse((w - r, -r // 2, w + r // 3, r // 2 + r // 3), fill=LOOK["blobs"][0] + (120,))
    d.ellipse((-r // 3, h - r // 2, r, h + r // 2), fill=LOOK["blobs"][1] + (90,))
    img.alpha_composite(blobs.filter(ImageFilter.GaussianBlur(h // 9)))
    return img


def mark(size):
    """The app's mark on transparency, `size` px square."""
    big = Image.new("RGBA", (size * 2, size * 2), (0, 0, 0, 0))
    M.draw_past_the_mark(big, size, size * 2 / (2 * 0.38))
    return big.resize((size, size), Image.LANCZOS)


def phone_at(img, shot, height, cx, cy, angle):
    body = A.framed(RAW / f"{shot}.png", height, radius=int(height * 0.055), bezel=int(height * 0.012))
    body = body.rotate(angle, resample=Image.BICUBIC, expand=True)
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    x, y = int(cx - body.width / 2), int(cy - body.height / 2)
    shadow.paste((10, 8, 40, 130), (x + 20, y + 50, x + 20 + body.width, y + 50 + body.height), body.split()[3])
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(height // 28)))
    img.alpha_composite(body, (x, y))


def compose(w, h, safe, name, phrase=None):
    sx, sy, sw, sh = safe
    img = background(w, h)
    # Auxiliary art: phones either side of the safe area, free to be cropped.
    gap = (w - sw) / 2
    # Sized to sit wholly beside the safe area (a phone is about 0.5 as wide as tall once tilted).
    ph = int(min(h * 0.92, gap * 0.8 / 0.5))
    phone_at(img, "focus", ph, gap * 0.5, h * 0.56, 6)
    phone_at(img, "card", ph, w - gap * 0.5, h * 0.56, -6)
    d = ImageDraw.Draw(img)
    if phrase:
        lines = phrase.split("\n")
        size = int(sh * 0.16)
        f = A.font(size, "Heavy")
        widest = max(d.textlength(ln, font=f) for ln in lines)
        if widest > sw * 0.94:  # keep the phrase inside the safe area
            size = int(size * sw * 0.94 / widest)
            f = A.font(size, "Heavy")
        text_h = int(size * 1.12 * len(lines))
        m = int(min(sh - text_h - sh * 0.06, sh * 0.6))
        y = sy + (sh - m - text_h - int(sh * 0.05)) // 2
        img.alpha_composite(mark(m), (sx + (sw - m) // 2, y))
        y += m + int(sh * 0.05)
        for ln in lines:
            d.text((sx + (sw - d.textlength(ln, font=f)) / 2, y), ln, font=f, fill=(255, 255, 255, 255))
            y += int(size * 1.12)
    else:
        m = int(sh * 0.96)
        img.alpha_composite(mark(m), (sx + (sw - m) // 2, sy + (sh - m) // 2))
    out = OUT / name
    img.convert("RGB").save(out, optimize=True)
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    print(compose(5244, 2950, (1921, 660, 1402, 962), "universal-5244x2950.png", "See time,\nnot just numbers"))
    print(compose(3840, 1646, (1097, 493, 1646, 661), "header-3840x1646.png"))
    print(compose(3840, 2560, (836, 765, 2168, 1030), "search-3840x2560.png", "See time, not just numbers"))


if __name__ == "__main__":
    main()
