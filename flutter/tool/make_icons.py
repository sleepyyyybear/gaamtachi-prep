#!/usr/bin/env python3
"""Draws the launcher icons from Gaâmtachi's own shapes (the same numbers as lib/ui/pet.dart).

  python3 tool/make_icons.py        writes assets/icon/*.png

Then, once:  dart run flutter_launcher_icons   (settings are in pubspec.yaml)

Needs Pillow. The picture is Gaâmtachi's happy face on the app's mint colour: a pet, nothing
that says what the app is for.
"""
import math
import os
from PIL import Image, ImageDraw, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'icon')
S = 4  # draw 4x bigger, then shrink for smooth edges

MINT = (0xDD, 0xEF, 0xE9)
FACE = (0xFF, 0xF1, 0xDC)
EAR = (0xE3, 0xA4, 0x68)
BLUSH = (0xF9, 0xC6, 0xB1)  # 0xF7B7A3 at 75% alpha over 0xFFF1DC
INK = (0x2B, 0x1E, 0x1A)
MOUTH = (0xB8, 0x47, 0x3F)
TONGUE = (0xF2, 0x8C, 0x8C)
WHITE = (255, 255, 255)


def quad(p0, p1, p2, n=32):
    return [((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
             (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1])
            for t in [i / n for i in range(n + 1)]]


def draw_pet(d, ox, oy, k, mono=False):
    """Gaâmtachi dog pet shapes from lib/ui/pet.dart, scaled by k and positioned."""
    def P(x, y):
        return (ox + x * k, oy + y * k)

    def circle(cx, cy, r, col):
        d.ellipse([P(cx - r, cy - r), P(cx + r, cy + r)], fill=col)

    def oval(cx, cy, rx, ry, col):
        d.ellipse([P(cx - rx, cy - ry), P(cx + rx, cy + ry)], fill=col)

    def rotated_oval(cx, cy, rx, ry, deg, col, n=64):
        rad = math.radians(deg)
        ca, sa = math.cos(rad), math.sin(rad)
        pts = []
        for i in range(n):
            t = 2 * math.pi * i / n
            u, v = rx * math.cos(t), ry * math.sin(t)
            x = cx + u * ca - v * sa
            y = cy + u * sa + v * ca
            pts.append(P(x, y))
        d.polygon(pts, fill=col)

    def poly(pts, col):
        d.polygon([P(*p) for p in pts], fill=col)

    def line(pts, w, col):
        pp = [P(*p) for p in pts]
        d.line(pp, fill=col, width=max(1, int(round(w * k))), joint='curve')
        r = w * k / 2
        for x, y in (pp[0], pp[-1]):
            d.ellipse([x - r, y - r, x + r, y + r], fill=col)

    solid = WHITE if mono else None
    ink = (0, 0, 0, 0) if mono else INK

    # 1. Dog ears (drawn behind head)
    rotated_oval(62, 86, 22, 40, 24, solid or EAR)
    rotated_oval(178, 86, 22, 40, -24, solid or EAR)

    # 2. Head, paws, forehead tuft
    circle(120, 104, 70, solid or FACE)
    circle(58, 124, 15, solid or FACE)
    circle(182, 124, 15, solid or FACE)
    circle(110, 36, 9, solid or FACE)
    circle(123, 31, 10, solid or FACE)
    circle(134, 38, 8, solid or FACE)

    # 3. Cheeks (blush)
    if not mono:
        circle(78, 124, 9, BLUSH)
        circle(162, 124, 9, BLUSH)

    # 4. Happy eyes (quad curves)
    line(quad((85, 108), (94, 94), (103, 108)), 6 if mono else 5, ink)
    line(quad((137, 108), (146, 94), (155, 108)), 6 if mono else 5, ink)

    # 5. Nose (dog)
    oval(120, 122, 11, 8, ink)

    # 6. Mouth and tongue
    mouth_pts = quad((104, 133), (120, 159), (136, 133))
    poly(mouth_pts, ink if mono else MOUTH)
    if not mono:
        oval(120, 146, 8, 6, TONGUE)


def make(size, bg, scale, mono=False):
    big = size * S
    img = Image.new('RGBA', (big, big), bg)
    d = ImageDraw.Draw(img)
    k = big * scale / 180
    # Dog bounds: X in [36.14, 203.86] (center 120), Y in [21, 174] (center 97.5)
    ox = big / 2 - 120 * k
    oy = big / 2 - 97.5 * k
    draw_pet(d, ox, oy, k, mono)
    out = img.resize((size, size), Image.LANCZOS)
    return out


def main():
    os.makedirs(OUT, exist_ok=True)
    # iOS and the legacy Android icon: solid, no transparency
    make(1024, MINT + (255,), 0.74).convert('RGB').save(os.path.join(OUT, 'icon.png'))
    # Android adaptive icon: the system crops to a circle or a squircle, so keep Gaâmtachi in the
    # middle 60% of the canvas.
    make(1024, (0, 0, 0, 0), 0.56).save(os.path.join(OUT, 'icon_foreground.png'))
    # Android 13+ themed icon: one colour, the system tints it.
    make(1024, (0, 0, 0, 0), 0.56, mono=True).save(os.path.join(OUT, 'icon_monochrome.png'))
    # A flat copy of the background colour for tools that want a file
    Image.new('RGB', (1024, 1024), MINT).save(os.path.join(OUT, 'icon_background.png'))
    # Splash: Gaâmtachi alone on transparent (flutter_native_splash puts it on the mint colour).
    # Android 12 draws it inside a circle, so he stays in the middle 60%.
    make(1152, (0, 0, 0, 0), 0.56).save(os.path.join(OUT, 'splash.png'))
    # Store pictures (not part of the app build)
    store = os.path.join(OUT, '..', 'store')
    os.makedirs(store, exist_ok=True)
    make(512, MINT + (255,), 0.74).convert('RGB').save(os.path.join(store, 'play_icon_512.png'))
    feature_graphic(os.path.join(store, 'play_feature_1024x500.png'))
    print('wrote', sorted(os.listdir(OUT)), sorted(os.listdir(store)))


FONTS = [
    '/System/Library/Fonts/Supplemental/Arial Bold.ttf',
    '/Library/Fonts/Arial Unicode.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf',
    '/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf',
]


def feature_graphic(path):
    """Google Play feature graphic, 1024x500: Gaâmtachi on the left, the name on the right.
    The words are only the app's name and a neutral line: nothing about health, so it is
    safe to show on a phone screen in public. Replace the line with your final wording."""
    W, H = 1024, 500
    img = Image.new('RGB', (W, H), MINT)
    pet = make(400, (0, 0, 0, 0), 0.9)
    img.paste(pet, (40, 50), pet)
    d = ImageDraw.Draw(img)
    font = None
    for f in FONTS:
        if os.path.exists(f):
            font = f
            break
    if font:
        d.text((460, 175), 'Gaâmtachi', font=ImageFont.truetype(font, 72), fill=INK)
        d.text((463, 275), 'A small friend for every day', font=ImageFont.truetype(font, 28), fill=(0x6B, 0x55, 0x4C))
    img.save(path)


if __name__ == '__main__':
    main()
