#!/usr/bin/env python3
"""Compose App Store screenshots from raw simulator captures:
iPhone 6.9" (1320x2868, portrait) and iPhone Duo inner display (2853x2007, landscape).

Usage: python3 tools/appstore_screens.py [raw_dir] [out_dir]
Raw captures are 1320x2868 PNGs named after the `shot` key of each slide.
"""
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1320, 2868
ROUNDED = "/System/Library/Fonts/SFNSRounded.ttf"

SLIDES = [
    dict(shot="focus", title="See time,\nnot just numbers",
         sub="A shrinking disc makes every minute visible.",
         top=(108, 92, 255), bottom=(54, 176, 255), blobs=[(255, 120, 220), (90, 240, 230)]),
    dict(shot="card", title="Start in\none tap",
         sub="Quick starts you can edit. Your running timer stays on top.",
         top=(18, 190, 170), bottom=(40, 120, 235), blobs=[(170, 255, 150), (120, 110, 255)]),
    dict(shot="newtimer", title="Plans that\nmatch reality",
         sub="Hora learns how long things really take you.",
         top=(34, 120, 255), bottom=(140, 80, 240), blobs=[(60, 230, 255), (255, 110, 200)]),
    dict(shot="overtime", title="Overtime\nis fine",
         sub="No hard stops. Your log stays honest.",
         top=(255, 150, 60), bottom=(250, 70, 130), blobs=[(255, 220, 90), (190, 90, 255)]),
    dict(shot="summary", title="Logged to\nyour calendar",
         sub="Start, finish, pauses and subtasks, saved as one event.",
         top=(214, 60, 220), bottom=(110, 80, 250), blobs=[(255, 140, 120), (80, 200, 255)]),
    dict(shot="insights", title="Know your\nbest days",
         sub="By weekday, time of day, category or week. Learned on your iPhone.",
         top=(60, 60, 200), bottom=(20, 170, 200), blobs=[(255, 160, 70), (150, 110, 255)]),
    dict(shot="month", title="Your month,\nat a glance",
         sub="Every day's focus on a calendar. Tap a day to see what you did.",
         top=(88, 70, 230), bottom=(180, 80, 220), blobs=[(90, 220, 255), (255, 150, 110)]),
    dict(shot="suggestions", title="A nudge at\nyour usual time",
         sub="Hora spots your routines and offers to start them. Two a day at most.",
         top=(0, 170, 220), bottom=(40, 100, 230), blobs=[(140, 255, 220), (150, 110, 255)]),
    dict(shot="private", title="Private when\nit matters",
         sub="Hide a timer's name from the Lock Screen, widgets and your calendar.",
         top=(52, 44, 140), bottom=(108, 102, 217), blobs=[(255, 131, 96), (120, 110, 255)]),
    dict(shot="categories", title="Colours that\nmean something",
         sub="Red for work, green for free time. You decide.",
         top=(250, 80, 110), bottom=(255, 170, 60), blobs=[(120, 230, 140), (120, 110, 255)]),
]

# iPhone Duo, inner display (landscape, 2853x2007). `shots` are placed side by side.
DUO_W, DUO_H = 2853, 2007
DUO_SLIDES = [
    dict(shots=["duo_o_focus"], title="Open it up. Time gets room.",
         sub="Disc on one side, controls and subtasks on the other.",
         top=(108, 92, 255), bottom=(54, 176, 255), blobs=[(255, 120, 220), (90, 240, 230)]),
    dict(shots=["duo_o_timers"], title="Every timer at a glance",
         sub="Your running timer, quick starts and cards on one screen.",
         top=(18, 190, 170), bottom=(40, 120, 235), blobs=[(170, 255, 150), (120, 110, 255)]),
    dict(shots=["duo_o_insights"], title="Your patterns, side by side",
         sub="Weekdays, planned against actual, and why you paused.",
         top=(60, 60, 200), bottom=(20, 170, 200), blobs=[(255, 160, 70), (150, 110, 255)]),
    dict(shots=["duo_o_month"], title="Your month, with room to read",
         sub="The calendar on one side, the day's sessions on the other.",
         top=(88, 70, 230), bottom=(180, 80, 220), blobs=[(90, 220, 255), (255, 150, 110)]),
    dict(shots=["duo_c_focus", "duo_o_overtime"], title="Closed or open, it just fits",
         sub="The same timer on the outer screen and the inner one.",
         top=(255, 150, 60), bottom=(250, 70, 130), blobs=[(255, 220, 90), (190, 90, 255)]),
]


# iPad 13" (portrait, 2064x2752), required for a universal app.
IPAD_W, IPAD_H = 2064, 2752
IPAD_SLIDES = [
    dict(shot="ipad_focus", title="See time,\nnot just numbers", sub="A shrinking disc makes every minute visible.",
         top=(108, 92, 255), bottom=(54, 176, 255), blobs=[(255, 120, 220), (90, 240, 230)]),
    dict(shot="ipad_card", title="Start in\none tap", sub="Quick starts, your cards and the running timer on one screen.",
         top=(18, 190, 170), bottom=(40, 120, 235), blobs=[(170, 255, 150), (120, 110, 255)]),
    dict(shot="ipad_overtime", title="Overtime\nis fine", sub="No hard stops. Your log stays honest.",
         top=(255, 150, 60), bottom=(250, 70, 130), blobs=[(255, 220, 90), (190, 90, 255)]),
    dict(shot="ipad_insights", title="Know your\nbest days", sub="By weekday, time of day, category or week. Learned on your iPad.",
         top=(60, 60, 200), bottom=(20, 170, 200), blobs=[(255, 160, 70), (150, 110, 255)]),
    dict(shot="ipad_month", title="Your month,\nat a glance", sub="Every day's focus on a calendar. Tap a day to see what you did.",
         top=(88, 70, 230), bottom=(180, 80, 220), blobs=[(90, 220, 255), (255, 150, 110)]),
]


def font(size, weight="Bold"):
    f = ImageFont.truetype(ROUNDED, size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def gradient(top, bottom):
    """Diagonal two-colour gradient."""
    base = Image.new("RGB", (W, H))
    px = base.load()
    for y in range(H):
        for x in range(0, W, 4):
            t = min(1.0, max(0.0, (y / H) * 0.85 + (x / W) * 0.15))
            t = t * t * (3 - 2 * t)
            c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
            for dx in range(min(4, W - x)):
                px[x + dx, y] = c
    return base


def backdrop(slide, index):
    img = gradient(slide["top"], slide["bottom"]).convert("RGBA")

    # Soft colour blobs.
    blobs = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(blobs)
    spots = [(-120, 420, 760), (W - 380, 1750, 900)] if index % 2 == 0 else [(W - 520, 260, 780), (-260, 1900, 880)]
    for (x, y, r), col in zip(spots, slide["blobs"]):
        d.ellipse((x, y, x + r, y + r), fill=col + (150,))
    img.alpha_composite(blobs.filter(ImageFilter.GaussianBlur(190)))

    # The app's motif: a dial with a pie wedge of "time left", drawn large and faint.
    motif = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(motif)
    cx, cy = (W + 140, 520) if index % 2 == 0 else (-140, 560)
    r = 760
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(255, 255, 255, 46), width=6)
    sweep = 70 + index * 38
    start = -90 if index % 2 else 90
    d.pieslice((cx - r + 60, cy - r + 60, cx + r - 60, cy + r - 60), start, start + sweep, fill=(255, 255, 255, 30))
    # The logo's overtime arc, running on past 12 o'clock outside the dial.
    d.arc((cx - r - 70, cy - r - 70, cx + r + 70, cy + r + 70), start, start + sweep + 80, fill=(255, 200, 120, 70), width=34)
    for i in range(60):
        a = math.radians(i * 6)
        r1, r2 = (r - 12, r - (58 if i % 5 == 0 else 34))
        d.line((cx + r1 * math.cos(a), cy + r1 * math.sin(a), cx + r2 * math.cos(a), cy + r2 * math.sin(a)),
               fill=(255, 255, 255, 60 if i % 5 == 0 else 34), width=7 if i % 5 == 0 else 4)
    img.alpha_composite(motif)

    # Fine grain so the gradient doesn't band.
    noise = Image.effect_noise((W, H), 18).convert("L")
    grain = Image.merge("RGBA", (noise, noise, noise, Image.new("L", (W, H), 14)))
    img.alpha_composite(grain)
    return img


def rounded_mask(size, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), radius, fill=255)
    return m


def phone(shot_path, width):
    """Screenshot inside a simple dark bezel, returned as RGBA."""
    shot = Image.open(shot_path).convert("RGB")
    scale = width / shot.width
    sw, sh = width, int(shot.height * scale)
    shot = shot.resize((sw, sh), Image.LANCZOS)
    bezel = int(26 * scale / 0.8)
    radius = int(150 * scale)
    pw, ph = sw + bezel * 2, sh + bezel * 2
    body = Image.new("RGBA", (pw, ph), (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    d.rounded_rectangle((0, 0, pw - 1, ph - 1), radius + bezel, fill=(16, 16, 22, 255))
    d.rounded_rectangle((3, 3, pw - 4, ph - 4), radius + bezel - 3, outline=(96, 96, 110, 255), width=3)
    body.paste(shot, (bezel, bezel), rounded_mask((sw, sh), radius))
    # Dynamic Island.
    iw, ih = int(sw * 0.285), int(sw * 0.083)
    ix, iy = (pw - iw) // 2, bezel + int(sw * 0.026)
    d.rounded_rectangle((ix, iy, ix + iw, iy + ih), ih // 2, fill=(0, 0, 0, 255))
    return body


def lockup(img, x, y, size=120):
    """The app icon and name, for the first slide of each set."""
    icon_path = Path(__file__).resolve().parent.parent / "Hora/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    icon = Image.open(icon_path).convert("RGBA").resize((size, size), Image.LANCZOS)
    mask = rounded_mask((size * 4, size * 4), int(size * 4 * 0.2237)).resize((size, size), Image.LANCZOS)
    img.paste(icon, (x, y), mask)
    ImageDraw.Draw(img).text((x + size + 30, y + size // 2), "Hora", font=font(int(size * 0.72), "Heavy"),
                             fill=(255, 255, 255, 255), anchor="lm")


def draw_text(img, slide, index=1):
    d = ImageDraw.Draw(img)
    title_font, sub_font = font(150, "Heavy"), font(58, "Medium")
    x, y = 96, 190
    if index == 0:
        lockup(img, x, 110)
        y = 290
    for line in slide["title"].split("\n"):
        d.text((x, y), line, font=title_font, fill=(255, 255, 255, 255))
        y += 164
    y += 30
    # Wrap the subtitle to the canvas width.
    words, line, lines = slide["sub"].split(), "", []
    for w in words:
        trial = (line + " " + w).strip()
        if d.textlength(trial, font=sub_font) > W - 2 * x:
            lines.append(line)
            line = w
        else:
            line = trial
    lines.append(line)
    for ln in lines:
        d.text((x, y), ln, font=sub_font, fill=(255, 255, 255, 225))
        y += 76
    return y


def compose(slide, index, raw_dir, out_dir):
    img = backdrop(slide, index)
    text_bottom = draw_text(img, slide, index)

    body = phone(raw_dir / f"{slide['shot']}.png", 900)
    px = (W - body.width) // 2
    # Centre the phone in the space left under the text, whole device in frame.
    py = text_bottom + max(60, (H - text_bottom - body.height) // 2)

    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle(
        (px + 10, py + 50, px + body.width - 10, py + body.height + 50), 150, fill=(10, 10, 40, 150))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(60)))
    img.alpha_composite(body, (px, py))

    out = out_dir / f"{index + 1:02d}-{slide['shot']}.png"
    img.convert("RGB").save(out, optimize=True)
    return out


def framed(shot_path, height, radius=70, bezel=22):
    """A capture in a plain dark bezel, scaled to `height` (no Dynamic Island drawn)."""
    shot = Image.open(shot_path).convert("RGB")
    sw, sh = int(shot.width * height / shot.height), height
    shot = shot.resize((sw, sh), Image.LANCZOS)
    body = Image.new("RGBA", (sw + bezel * 2, sh + bezel * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    d.rounded_rectangle((0, 0, body.width - 1, body.height - 1), radius + bezel, fill=(16, 16, 22, 255))
    d.rounded_rectangle((3, 3, body.width - 4, body.height - 4), radius + bezel - 3, outline=(96, 96, 110, 255), width=3)
    body.paste(shot, (bezel, bezel), rounded_mask((sw, sh), radius))
    return body


def compose_duo(slide, index, raw_dir, out_dir):
    global W, H
    W, H = DUO_W, DUO_H  # backdrop() draws at the module canvas size
    try:
        img = backdrop(slide, index)
    finally:
        W, H = 1320, 2868
    d = ImageDraw.Draw(img)
    if index == 0:
        lockup(img, DUO_W - 520, 130, 140)
    d.text((130, 96), slide["title"], font=font(150, "Heavy"), fill=(255, 255, 255, 255))
    d.text((134, 286), slide["sub"], font=font(62, "Medium"), fill=(255, 255, 255, 225))

    top, gap = 440, 90
    avail_h = DUO_H - top - 110
    bodies = [framed(raw_dir / f"{n}.png", avail_h - 44) for n in slide["shots"]]
    total = sum(b.width for b in bodies) + gap * (len(bodies) - 1)
    if total > DUO_W - 200:  # too wide: shrink to fit
        scale = (DUO_W - 200 - gap * (len(bodies) - 1)) / sum(b.width for b in bodies)
        bodies = [framed(raw_dir / f"{n}.png", int((avail_h - 44) * scale)) for n in slide["shots"]]
        total = sum(b.width for b in bodies) + gap * (len(bodies) - 1)
    x = (DUO_W - total) // 2
    for b in bodies:
        y = top + (avail_h - b.height) // 2
        shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(shadow).rounded_rectangle((x + 10, y + 44, x + b.width - 10, y + b.height + 44), 90, fill=(10, 10, 40, 150))
        img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(55)))
        img.alpha_composite(b, (x, y))
        x += b.width + gap

    out = out_dir / f"{index + 1:02d}-{slide['shots'][-1]}.png"
    img.convert("RGB").save(out, optimize=True)
    return out


def compose_ipad(slide, index, raw_dir, out_dir):
    global W, H
    W, H = IPAD_W, IPAD_H  # backdrop() draws at the module canvas size
    try:
        img = backdrop(slide, index)
    finally:
        W, H = 1320, 2868
    d = ImageDraw.Draw(img)
    x, y = 130, 150
    if index == 0:
        lockup(img, x, 110, 130)
        y = 300
    for line in slide["title"].split("\n"):
        d.text((x, y), line, font=font(190, "Heavy"), fill=(255, 255, 255, 255))
        y += 208
    y += 30
    d.text((x + 4, y), slide["sub"], font=font(64, "Medium"), fill=(255, 255, 255, 225))
    y += 150
    body = framed(raw_dir / f"{slide['shot']}.png", IPAD_H - y - 150, radius=56, bezel=26)
    px = (IPAD_W - body.width) // 2
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((px + 10, y + 50, px + body.width - 10, y + body.height + 50), 90, fill=(10, 10, 40, 150))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(60)))
    img.alpha_composite(body, (px, y))
    out = out_dir / f"{index + 1:02d}-{slide['shot']}.png"
    img.convert("RGB").save(out, optimize=True)
    return out


def main():
    root = Path(__file__).resolve().parent.parent
    raw_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "build" / "appstore-raw"
    out_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else root / "docs" / "appstore"
    out_dir.mkdir(parents=True, exist_ok=True)
    iphone, duo = out_dir / "iphone-6.9", out_dir / "iphone-duo"
    iphone.mkdir(parents=True, exist_ok=True)
    duo.mkdir(parents=True, exist_ok=True)
    for i, slide in enumerate(SLIDES):
        print(compose(slide, i, raw_dir, iphone))
    for i, slide in enumerate(DUO_SLIDES):
        print(compose_duo(slide, i, raw_dir, duo))
    ipad = out_dir / "ipad-13"
    ipad.mkdir(parents=True, exist_ok=True)
    for i, slide in enumerate(IPAD_SLIDES):
        print(compose_ipad(slide, i, raw_dir, ipad))


if __name__ == "__main__":
    main()
