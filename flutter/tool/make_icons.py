#!/usr/bin/env python3
"""Draws the launcher icons from Gaâmtachi's own shapes (the same numbers as lib/ui/pet.dart).

  python3 tool/make_icons.py        writes assets/icon/*.png

Then, once:  dart run flutter_launcher_icons   (settings are in pubspec.yaml)

Needs Pillow. The picture is Gaâmtachi's happy face on the app's mint colour: a pet, nothing
that says what the app is for.
"""
import os
from PIL import Image, ImageDraw, ImageFont

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'icon')
S = 4  # draw 4x bigger, then shrink for smooth edges

MINT = (0xDD, 0xEF, 0xE9)
PET = (0xF7, 0xB7, 0x9B)
EAR = (0xF2, 0xA0, 0x7F)
BELLY = (0xFC, 0xDC, 0xCB)
CHEEK = (0xF0, 0x8E, 0x8E)
INK = (0x3A, 0x2A, 0x25)
WHITE = (255, 255, 255)


def quad(p0, p1, p2, n=24):
    return [((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
             (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1])
            for t in [i / n for i in range(n + 1)]]


def ear(a, b, c, d):
    # moveTo a, lineTo b, quadraticBezierTo(c, d), close
    return [a, b] + quad(b, c, d)


def draw_pet(d, ox, oy, k, mono=False):
    """Gaâmtachi on a 200 x 200 grid, scaled by k and moved to (ox, oy)."""
    def P(x, y): return (ox + x * k, oy + y * k)
    def poly(pts, col): d.polygon([P(*p) for p in pts], fill=col)
    def oval(cx, cy, w, h, col): d.ellipse([P(cx - w / 2, cy - h / 2), P(cx + w / 2, cy + h / 2)], fill=col)
    def line(pts, w, col):
        pp = [P(*p) for p in pts]
        d.line(pp, fill=col, width=int(w * k), joint='curve')
        for (x, y) in (pp[0], pp[-1]):
            r = w * k / 2
            d.ellipse([x - r, y - r, x + r, y + r], fill=col)

    solid = WHITE if mono else None
    poly(ear((52, 70), (44, 22), (70, 28), (88, 56)), solid or EAR)
    poly(ear((148, 70), (156, 22), (130, 28), (112, 56)), solid or EAR)
    oval(100, 120, 152, 132, solid or PET)
    ink = (0, 0, 0, 0) if mono else INK  # the themed icon has the face cut out of the shape
    if not mono:
        oval(100, 142, 88, 60, BELLY)
        oval(62, 128, 20, 14, CHEEK)
        oval(138, 128, 20, 14, CHEEK)
    line(quad((68, 108), (78, 96), (88, 108)), 6 if mono else 5, ink)
    line(quad((112, 108), (122, 96), (132, 108)), 6 if mono else 5, ink)
    line(quad((90, 128), (100, 140), (110, 128)), 6 if mono else 5, ink)


def make(size, bg, scale, mono=False):
    big = size * S
    img = Image.new('RGBA', (big, big), bg)
    d = ImageDraw.Draw(img)
    k = big * scale / 200
    off = (big - 200 * k) / 2
    # Gaâmtachi's body sits a little below the middle of his box; nudge so he looks centred
    draw_pet(d, off, off - 4 * k, k, mono)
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


FONTS = ['/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
         '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf',
         '/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf']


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
