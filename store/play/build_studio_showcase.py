#!/usr/bin/env python3
"""Studio showcase stills: the app's captures on a clean, unbranded phone in a soft studio.

Companion to build_screens.py (which makes the Play listing tiles); this one is for socials,
the website and the press kit. Non-destructive: it only reads the CI goldens and writes into
--out, never into store/play/screens or the feature graphic.

    python3 store/play/build_studio_showcase.py [--out DIR] [--only NAME ...]

Geometry follows the device-frames skill (modern handheld, continuous corners, camera cut-out
above the screen, buttons on the right edge, no logos) at the Pixel 8 Pro's 20:9 panel, which is
also the 360 x 800 golden's aspect, so nothing is cropped or stretched. Finish follows
photographing-software at 2D level: one soft key light from the upper left, a contact shadow plus
a wide ambient one, a thin catch-light along the lit rim and a diagonal glass sheen. No depth of
field is faked (the skill asks for a real renderer for that); this is a studio product still.

Needs Pillow only (assets/brand/requirements.txt).
"""
import argparse
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
GOLD = REPO / "test" / "golden" / "goldens"
FONTS = REPO / "assets" / "fonts"
DEFAULT_OUT = Path.home() / "Drop" / "design-10x-overnight" / "fitness" / "run-supreme"

# (name, golden, caption, kicker, top). Goldens use a fake map, so no map-bearing screen is shown.
# `top` is the y (golden pixels) the 20:9 window starts at, for a golden taller than a phone.
SHOTS = [
    ("progress", "home_progress_up_360x800", "Where you rank for your age", "PROGRESS", 0),
    ("verdict", "verdict_faster", "An honest verdict, with the number", "VERDICT", 0),
    ("boards", "boards_overview_cards", "Every personal best, on a board", "BOARDS", 2380),
    ("plan", "plan_plan_360x800", "A four-week plan built on your scores", "PLAN", 0),
    ("zones", "detail_chart_4x4_360x640", "Where the effort went", "RUN DETAIL", 0),
    ("history", "history_weeks_360x800", "Every run, by week", "HISTORY", 0),
]

# Studio ground: warm paper to a slightly cooler floor, matching the app's Ledger bg (#F6F5F1).
TOP, BOTTOM = (244, 243, 238), (226, 227, 226)
INK, INK2 = (20, 22, 27), (74, 79, 92)

# Panel 20:9 at 1.5 px per golden pixel -> 540 x 1200 screen, bezel 22 px, body radius 92.
SCREEN_W, SCREEN_H = 540, 1200
BEZEL, SCREEN_R = 22, 70
BODY_R = SCREEN_R + BEZEL
CANVAS_W, CANVAS_H = 1600, 2000
SCALE = 1.3  # final phone size on the canvas
SS = 2  # supersample the hardware, then reduce, for clean curved edges


def head_font(size):
    return ImageFont.truetype(str(FONTS / "SairaExtraCondensed-ExtraBold.ttf"), size)


def body_font(size, weight=500):
    f = ImageFont.truetype(str(FONTS / "SchibstedGrotesk-Variable.ttf"), size)
    f.set_variation_by_axes([weight])
    return f


def rr_mask(size, radius, scale=1):
    m = Image.new("L", (size[0] * scale, size[1] * scale), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, m.width - 1, m.height - 1], radius * scale, fill=255)
    return m.resize(size, Image.LANCZOS) if scale != 1 else m


def vertical_gradient(size, top, bottom):
    col = Image.linear_gradient("L").resize(size)  # black at top -> white at bottom
    return Image.composite(Image.new("RGB", size, bottom), Image.new("RGB", size, top), col)


def fit_screen(src, top=0):
    """The capture at the panel's size. Cover-crop to 20:9 and report it, never stretch."""
    ratio = SCREEN_W / SCREEN_H
    w, h = src.size
    if abs(w / h - ratio) > 0.004:
        if w / h > ratio:
            nw = round(h * ratio)
            src = src.crop(((w - nw) // 2, 0, (w - nw) // 2 + nw, h))
        else:
            nh = round(w / ratio)
            top = min(top, h - nh)  # from `top`; default the top: the app bar
            src = src.crop((0, top, w, top + nh))
        print(f"  cropped {w}x{h} -> {src.size[0]}x{src.size[1]} (cover)")
    return src.resize((SCREEN_W, SCREEN_H), Image.LANCZOS)


def phone(screen):
    """RGBA phone, body size (SCREEN + 2*BEZEL). Hardware drawn at SS x, glass and rim on top."""
    bw, bh = SCREEN_W + 2 * BEZEL, SCREEN_H + 2 * BEZEL
    big = (bw * SS, bh * SS)
    body = Image.new("RGBA", big, (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    # Satin graphite case: a lighter outer rim, then the black glass bezel inside it.
    d.rounded_rectangle([0, 0, big[0] - 1, big[1] - 1], BODY_R * SS, fill=(58, 61, 68, 255))
    rim = 5 * SS
    d.rounded_rectangle([rim, rim, big[0] - 1 - rim, big[1] - 1 - rim], (BODY_R - 5) * SS, fill=(10, 11, 13, 255))
    body = body.resize((bw, bh), Image.LANCZOS)

    # Screen: clipped to its own continuous-corner outline, above the bezel.
    sm = rr_mask((SCREEN_W, SCREEN_H), SCREEN_R, SS)
    body.paste(screen.convert("RGBA"), (BEZEL, BEZEL), sm)

    # Camera cut-out sits above the screen content: a punch-hole, top centre.
    cam = Image.new("L", (40 * SS, 40 * SS), 0)
    ImageDraw.Draw(cam).ellipse([0, 0, 40 * SS - 1, 40 * SS - 1], fill=255)
    cam = cam.resize((40, 40), Image.LANCZOS)
    hole = Image.new("RGBA", (40, 40), (8, 9, 11, 255))
    body.paste(hole, (bw // 2 - 20, BEZEL + 18), cam)

    # Glass sheen: a faint diagonal band across the screen, upper left to lower right.
    sheen = Image.new("L", (SCREEN_W, SCREEN_H), 0)
    sd = ImageDraw.Draw(sheen)
    sd.polygon([(0, 0), (SCREEN_W * 0.62, 0), (0, SCREEN_H * 0.34)], fill=22)
    sheen = ImageChops.multiply(sheen.filter(ImageFilter.GaussianBlur(26)), sm)
    body.paste(Image.new("RGBA", sheen.size, (255, 255, 255, 255)), (BEZEL, BEZEL), sheen)

    # Optical catch-light: a thin bright arc on the lit (upper-left) rim, fading away from it.
    lit = Image.new("L", (bw, bh), 0)
    ImageDraw.Draw(lit).rounded_rectangle([1, 1, bw - 2, bh - 2], BODY_R - 1, outline=255, width=3)
    # Brightness falls off from the upper-left corner (255 there, 0 at the lower right).
    gx = ImageChops.invert(Image.linear_gradient("L").rotate(90).resize((bw, bh)))  # left=255
    gy = ImageChops.invert(Image.linear_gradient("L").resize((bw, bh)))  # top=255
    fall = ImageChops.add(gx, gy, scale=2).point(lambda v: min(255, int(max(0, v - 70) * 1.4)))
    lit = ImageChops.multiply(lit, fall)
    body.paste(Image.new("RGBA", (bw, bh), (255, 255, 255, 255)), (0, 0), lit.point(lambda v: min(255, int(v * 0.85))))

    # Side keys on the right edge, drawn into the margin, so the body is padded by 8 px.
    out = Image.new("RGBA", (bw + 8, bh), (0, 0, 0, 0))
    out.paste(body, (0, 0))
    kd = ImageDraw.Draw(out)
    for y0, y1 in ((230, 310), (360, 520)):  # volume rocker, power key
        kd.rounded_rectangle([bw - 2, y0, bw + 5, y1], 3, fill=(46, 49, 55, 255))
        kd.line([(bw + 1, y0 + 3), (bw + 1, y1 - 3)], fill=(120, 124, 132, 255), width=1)
    return out


def shadow_layers(canvas_size, box):
    """Ambient (wide, faint) plus contact (tight, darker) shadow, offset down and slightly right."""
    x0, y0, x1, y1 = box
    out = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
    for blur, dy, dx, alpha in ((90, 70, 24, 70), (22, 20, 8, 95)):
        s = Image.new("RGBA", canvas_size, (0, 0, 0, 0))
        ImageDraw.Draw(s).rounded_rectangle(
            [x0 + dx + 8, y0 + dy, x1 + dx - 8, y1 + dy], BODY_R, fill=(18, 20, 28, alpha)
        )
        out = Image.alpha_composite(out, s.filter(ImageFilter.GaussianBlur(blur)))
    return out


def still(golden_name, caption, kicker, top=0):
    src = Image.open(GOLD / f"{golden_name}.png").convert("RGB")
    p = phone(fit_screen(src, top))
    p = p.resize((round(p.width * SCALE), round(p.height * SCALE)), Image.LANCZOS)
    canvas = vertical_gradient((CANVAS_W, CANVAS_H), TOP, BOTTOM).convert("RGBA")
    # A very soft key-light pool behind the phone (upper left), the studio's one light.
    pool = Image.new("L", canvas.size, 0)  # a mask: blurring RGBA over transparent black greys it
    ImageDraw.Draw(pool).ellipse([-200, -300, 1200, 900], fill=110)
    canvas.paste(Image.new("RGBA", canvas.size, (255, 255, 255, 255)), (0, 0), pool.filter(ImageFilter.GaussianBlur(160)))
    x = (CANVAS_W - p.width) // 2
    y = CANVAS_H - p.height - 110
    canvas = Image.alpha_composite(canvas, shadow_layers(canvas.size, (x, y, x + p.width, y + p.height)))
    canvas.alpha_composite(p, (x, y))
    d = ImageDraw.Draw(canvas)
    d.text((CANVAS_W // 2, 96), kicker, font=body_font(30, 700), fill=INK2, anchor="mm")
    size = 96
    while size > 24 and d.textlength(caption.upper(), font=head_font(size)) > CANVAS_W - 200:
        size -= 4
    d.text((CANVAS_W // 2, 170), caption.upper(), font=head_font(size), fill=INK, anchor="mm")
    return canvas.convert("RGB")


def contact_sheet(paths, out):
    thumbs = [Image.open(p).resize((CANVAS_W // 4, CANVAS_H // 4), Image.LANCZOS) for p in paths]
    cols = 3
    rows = (len(thumbs) + cols - 1) // cols
    w, h = thumbs[0].size
    sheet = Image.new("RGB", (cols * w, rows * h), TOP)
    for i, t in enumerate(thumbs):
        sheet.paste(t, ((i % cols) * w, (i // cols) * h))
    sheet.save(out)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    ap.add_argument("--only", nargs="*", help="shot names to build (default: all)")
    a = ap.parse_args(argv)
    shots = [s for s in SHOTS if not a.only or s[0] in a.only]
    if not shots:
        sys.exit("no shot matches --only")
    a.out.mkdir(parents=True, exist_ok=True)
    done = []
    for name, golden, caption, kicker, top in shots:
        if not (GOLD / f"{golden}.png").exists():
            print(f"skip {name}: golden {golden}.png not found")
            continue
        print(f"{name}: {golden}")
        dest = a.out / f"run-supreme-studio-{name}.png"
        still(golden, caption, kicker, top).save(dest)
        done.append(dest)
    if len(done) > 1:
        contact_sheet(done, a.out / "run-supreme-studio-contact-sheet.png")
    print(f"wrote {len(done)} stills to {a.out}")


if __name__ == "__main__":
    main()
