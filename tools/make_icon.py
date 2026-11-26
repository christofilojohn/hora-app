#!/usr/bin/env python3
"""Hora app icon: three candidates, a contact sheet, and the installed icon + launch mark.

Usage:
  python3 tools/make_icon.py              # render candidates + contact sheet to docs/icon-candidates/
  python3 tools/make_icon.py --install A  # also install candidate A as AppIcon (iPhone/iPad and
                                          # Apple Watch) and LaunchMark

Everything is drawn from geometry (no fonts, no bitmaps) at 4x and downsampled, so edges are
clean at every size. 1024x1024, RGB (no alpha), content kept inside the iOS icon mask.

The idea is "honest time": the timer doesn't stop at zero, it keeps going.
  A  Past the mark - the dial nearly used up, with the overtime arc running on past 12
  B  Lap           - one bold stroke that completes a full lap and carries on, stepping out
  C  Hourglass     - the app's wedge twice, meeting at the hub of a dial: what's left above,
                     what's done below (installed)
"""
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "icon-candidates"
SIZE = 1024
SS = 4  # supersampling
S = SIZE * SS

# Brand palette (matches LaunchBackground and BrandMark in the app).
INDIGO_TOP = (52, 44, 140)
INDIGO_BOTTOM = (108, 102, 217)   # LaunchBackground (0.424, 0.400, 0.851)
CREAM = (247, 244, 248)
CORAL = (255, 131, 96)
AMBER = (255, 184, 77)
PLUM = (34, 27, 92)


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def gradient(size, top, bottom, angle_deg=100):
    """Linear gradient across the square at `angle_deg` (90 = top to bottom)."""
    w = h = size
    img = Image.new("RGB", (w, h))
    px = img.load()
    a = math.radians(angle_deg)
    dx, dy = math.cos(a), math.sin(a)
    # project corners to find range
    proj = [x * dx + y * dy for x, y in ((0, 0), (w, 0), (0, h), (w, h))]
    lo, hi = min(proj), max(proj)
    # draw row by row with a small 1D lookup (fast enough at 4096)
    line = Image.new("RGB", (w, 1))
    for y in range(h):
        for x in range(0, w, 8):
            t = ((x * dx + y * dy) - lo) / (hi - lo)
            c = lerp(top, bottom, t)
            for k in range(8):
                if x + k < w:
                    px[x + k, y] = c
    return img


def fast_gradient(size, top, bottom, angle_deg=100):
    # Build at low res and upscale: gradients are smooth, so this is lossless to the eye.
    small = gradient(256, top, bottom, angle_deg)
    return small.resize((size, size), Image.BICUBIC)


def radial_glow(size, center, radius, color, strength):
    glow = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(glow)
    cx, cy = center
    d.ellipse((cx - radius, cy - radius, cx + radius, cy + radius), fill=int(255 * strength))
    glow = glow.filter(ImageFilter.GaussianBlur(radius * 0.6))
    layer = Image.new("RGB", (size, size), color)
    return layer, glow


def stroke_path(draw, points, width, fill):
    """Round-capped thick polyline via dense round stamps."""
    r = width / 2
    for i in range(len(points) - 1):
        (x0, y0), (x1, y1) = points[i], points[i + 1]
        n = max(1, int(math.hypot(x1 - x0, y1 - y0) / (r * 0.25)))
        for k in range(n + 1):
            t = k / n
            x, y = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
            draw.ellipse((x - r, y - r, x + r, y + r), fill=fill)


def arc_points(cx, cy, radius_fn, a0, a1, steps=720):
    """Angles in degrees, 0 = 12 o'clock, clockwise."""
    pts = []
    for i in range(steps + 1):
        a = a0 + (a1 - a0) * i / steps
        r = radius_fn(a)
        t = math.radians(a - 90)
        pts.append((cx + r * math.cos(t), cy + r * math.sin(t)))
    return pts


def pie(draw, cx, cy, r, a0, a1, fill):
    # PIL pieslice: 0 deg = 3 o'clock, clockwise. Convert from 12 o'clock.
    draw.pieslice((cx - r, cy - r, cx + r, cy + r), a0 - 90, a1 - 90, fill=fill)


def shadow_under(base, mask, offset, blur, opacity):
    sh = mask.filter(ImageFilter.GaussianBlur(blur))
    sh = sh.point(lambda v: int(v * opacity))
    dark = Image.new("RGB", base.size, PLUM)
    shifted = Image.new("L", base.size, 0)
    shifted.paste(sh, offset)
    base.paste(dark, (0, 0), shifted)


# ---------------------------------------------------------------- candidates

def rounded(mask, radius):
    """Rounds a hard-cornered mask's corners: blur, then threshold at the midpoint."""
    return mask.filter(ImageFilter.GaussianBlur(radius)).point(lambda v: 255 if v >= 128 else 0)


def wedge_mask(cx, cy, r, a0, a1, round_px):
    m = Image.new("L", (S, S), 0)
    pie(ImageDraw.Draw(m), cx, cy, r, a0, a1, 255)
    return rounded(m, round_px)


def candidate_a():
    """Past the mark: the shrinking-disc dial, used up, and the overtime arc that keeps
    going around it from 12 o'clock - exactly what the app shows when you run over."""
    img = fast_gradient(S, INDIGO_TOP, INDIGO_BOTTOM, 110)
    c = S / 2
    layer, glow = radial_glow(S, (c, c * 0.92), S * 0.4, (150, 130, 255), 0.30)
    img.paste(layer, (0, 0), glow)
    disc_r = S * 0.27
    ring_r = S * 0.335
    ring_w = S * 0.062
    d = ImageDraw.Draw(img)
    d.ellipse((c - disc_r, c - disc_r, c + disc_r, c + disc_r), fill=CREAM)
    # what's left of the plan: a thin sliver of the wedge, just before 12
    pm = wedge_mask(c, c, disc_r * 0.80, 300, 360, S * 0.008)
    img.paste(Image.new("RGB", (S, S), CORAL), (0, 0), pm)
    hub = S * 0.03
    d.ellipse((c - hub, c - hub, c + hub, c + hub), fill=CORAL)
    am = Image.new("L", (S, S), 0)
    stroke_path(ImageDraw.Draw(am), arc_points(c, c, lambda a: ring_r, 0, 150), ring_w, 255)
    img.paste(fast_gradient(S, AMBER, CORAL, 30), (0, 0), am)
    return img


def candidate_b():
    """Lap: one bold coral stroke runs a whole lap and carries on, stepping out to an outer
    lane: a timer that doesn't stop at zero."""
    img = fast_gradient(S, PLUM, INDIGO_BOTTOM, 105)
    c = S / 2
    r_in, r_out, w = S * 0.22, S * 0.33, S * 0.08
    total = 360 + 120

    def radius(a):
        s0, s1 = 320, 410
        if a <= s0:
            return r_in
        if a >= s1:
            return r_out
        t = (a - s0) / (s1 - s0)
        return r_in + (r_out - r_in) * t * t * (3 - 2 * t)

    m = Image.new("L", (S, S), 0)
    stroke_path(ImageDraw.Draw(m), arc_points(c, c, radius, 0, total, 1600), w, 255)
    img.paste(fast_gradient(S, CORAL, AMBER, 20), (0, 0), m)
    hub = S * 0.045
    ImageDraw.Draw(img).ellipse((c - hub, c - hub, c + hub, c + hub), fill=CORAL)
    return img


HOURGLASS = dict(ring_r=0.335, ring_w=0.048, half_angle=37, top=0.60, bottom=0.94, hub=0.034, round=0.010)


def draw_hourglass(img, c, scale, colors=True):
    """Two pie wedges meeting at the hub inside a ring: sand still to fall above (smaller),
    sand fallen below (fuller). `scale` is the size of the 1.0 unit in pixels."""
    h = HOURGLASS
    ring_r, ring_w = h["ring_r"] * scale, h["ring_w"] * scale
    inner = ring_r - ring_w / 2 - 0.035 * scale
    ring = Image.new("L", img.size, 0)
    rd = ImageDraw.Draw(ring)
    rd.ellipse((c - ring_r - ring_w / 2, c - ring_r - ring_w / 2, c + ring_r + ring_w / 2, c + ring_r + ring_w / 2), fill=255)
    rd.ellipse((c - ring_r + ring_w / 2, c - ring_r + ring_w / 2, c + ring_r - ring_w / 2, c + ring_r - ring_w / 2), fill=0)
    img.paste(Image.new(img.mode, img.size, CREAM if img.mode == "RGB" else CREAM + (255,)), (0, 0), ring)
    ha = h["half_angle"]
    def wedge(r, a0, a1):
        m = Image.new("L", img.size, 0)
        pie(ImageDraw.Draw(m), c, c, r, a0, a1, 255)
        return m.filter(ImageFilter.GaussianBlur(h["round"] * scale)).point(lambda v: 255 if v >= 128 else 0)
    top = wedge(inner * h["top"], -ha, ha)
    bottom = wedge(inner * h["bottom"], 180 - ha, 180 + ha)
    fill = lambda col: Image.new(img.mode, img.size, col if img.mode == "RGB" else col + (255,))
    img.paste(fill(CREAM), (0, 0), top)
    if img.mode == "RGB":
        img.paste(fast_gradient(img.size[0], AMBER, CORAL, 90), (0, 0), bottom)
    else:
        img.paste(fast_gradient(img.size[0], AMBER, CORAL, 90).convert("RGBA"), (0, 0), bottom)
    hub = h["hub"] * scale
    ImageDraw.Draw(img).ellipse((c - hub, c - hub, c + hub, c + hub), fill=CREAM if img.mode == "RGB" else CREAM + (255,))


def candidate_c():
    """Hourglass of wedges: the shrinking-disc wedge, twice - what's left above, what's
    done below - meeting at the centre of a dial."""
    img = fast_gradient(S, INDIGO_TOP, INDIGO_BOTTOM, 100)
    c = S / 2
    layer, glow = radial_glow(S, (c, c * 1.1), S * 0.34, (255, 150, 110), 0.22)
    img.paste(layer, (0, 0), glow)
    draw_hourglass(img, c, S)
    return img


CANDIDATES = {"A": ("Past the mark", candidate_a), "B": ("Lap", candidate_b), "C": ("Hourglass", candidate_c)}


def finish(img):
    return img.resize((SIZE, SIZE), Image.LANCZOS).convert("RGB")


def squircle_mask(size):
    # The iOS icon mask, approximated by a rounded rectangle at 22.37% radius.
    big = size * 4
    m = Image.new("L", (big, big), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, big - 1, big - 1), radius=big * 0.2237, fill=255)
    return m.resize((size, size), Image.LANCZOS)


def contact_sheet(icons):
    sizes = [1024, 180, 60]
    pad = 40
    label_h = 0
    col_w = sizes[0] + sum(sizes[1:]) + pad * (len(sizes) + 1)
    row_h = sizes[0] + pad * 2
    sheet = Image.new("RGB", (col_w * 2, row_h * len(icons)), (255, 255, 255))
    masks = {s: squircle_mask(s) for s in sizes}
    for row, (key, icon) in enumerate(icons.items()):
        for half, bg in enumerate([(242, 242, 247), (0, 0, 0)]):
            x0 = half * col_w
            y0 = row * row_h
            sheet.paste(Image.new("RGB", (col_w, row_h), bg), (x0, y0))
            x = x0 + pad
            for s in sizes:
                small = icon.resize((s, s), Image.LANCZOS)
                y = y0 + (row_h - s) // 2
                sheet.paste(small, (x, y), masks[s])
                x += s + pad
    return sheet


def install(icon, key):
    # The app icon itself is the layered Hora/Resources/AppIcon.icon (Icon Composer: default,
    # dark, clear and tinted, shared by iPhone, iPad and Apple Watch). Its SVG layers use this
    # file's geometry and palette; change them there if the mark changes.
    # Launch mark: the same mark without the icon's background, on transparency, at the
    # BrandMark's launch size (160 pt) in 1x/2x/3x.
    mark = render_mark(key)
    for scale, name in [(1, "LaunchMark.png"), (2, "LaunchMark@2x.png"), (3, "LaunchMark@3x.png")]:
        px = 160 * scale
        mark.resize((px, px), Image.LANCZOS).save(ROOT / "Hora/Resources/Assets.xcassets/LaunchMark.imageset" / name, optimize=True)
    print("installed", key)


def draw_past_the_mark(img, c, scale):
    """Candidate A's mark on transparency: cream disc, the last sliver of the wedge, hub,
    and the overtime arc. `scale` is the size of the 1.0 unit in pixels."""
    n = img.size[0]
    d = ImageDraw.Draw(img)
    disc_r, ring_r, ring_w = 0.27 * scale, 0.335 * scale, 0.062 * scale
    d.ellipse((c - disc_r, c - disc_r, c + disc_r, c + disc_r), fill=CREAM + (255,))
    pm = Image.new("L", img.size, 0)
    pie(ImageDraw.Draw(pm), c, c, disc_r * 0.80, 300, 360, 255)
    pm = rounded(pm, 0.008 * scale)
    img.paste(Image.new("RGBA", img.size, CORAL + (255,)), (0, 0), pm)
    hub = 0.03 * scale
    d.ellipse((c - hub, c - hub, c + hub, c + hub), fill=CORAL + (255,))
    am = Image.new("L", img.size, 0)
    stroke_path(ImageDraw.Draw(am), arc_points(c, c, lambda a: ring_r, 0, 150), ring_w, 255)
    img.paste(fast_gradient(n, AMBER, CORAL, 30).convert("RGBA"), (0, 0), am)


def render_mark(key):
    """The mark alone on transparency, framed like BrandMark (the 160-pt box spans
    2 x 0.38 icon units, so the mark sits in it with a small margin)."""
    assert key in ("A", "C"), "the launch mark is drawn for candidates A and C"
    M = 160 * 3 * SS
    img = Image.new("RGBA", (M, M), (0, 0, 0, 0))
    (draw_past_the_mark if key == "A" else draw_hourglass)(img, M / 2, M / (2 * 0.38))
    return img


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    icons = {}
    for key, (name, fn) in CANDIDATES.items():
        icon = finish(fn())
        icon.save(OUT / f"candidate-{key}-{name.lower().replace(' ', '-')}.png", optimize=True)
        icons[key] = icon
        print("rendered", key, name)
    contact_sheet(icons).save(OUT / "contact-sheet.png", optimize=True)
    if "--install" in sys.argv:
        key = sys.argv[sys.argv.index("--install") + 1]
        install(icons[key], key)


if __name__ == "__main__":
    main()
