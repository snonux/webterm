#!/usr/bin/env python3
"""Draws the launcher icon (a shell prompt) and writes every size Android
and the store listing need. Run from webterm-android/: python3 tool/make_icon.py

Drawn with shapes, not a font, so the result does not depend on what is
installed. Needs Pillow.
"""
from pathlib import Path

from PIL import Image, ImageDraw

BACKGROUND = (16, 16, 16, 255)
PROMPT = (35, 209, 139, 255)   # the terminal's bright green
CURSOR = (208, 208, 208, 255)
RES = Path('android/app/src/main/res')
LEGACY = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
ADAPTIVE = {'mdpi': 108, 'hdpi': 162, 'xhdpi': 216, 'xxhdpi': 324, 'xxxhdpi': 432}


def prompt(size, scale):
    """The ">_" mark on a transparent square; scale is its share of the side."""
    img = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    unit = size * scale / 10
    left, mid = size / 2 - 4.2 * unit, size / 2
    width = round(1.5 * unit)
    chevron = [(left, mid - 2.8 * unit), (left + 3.2 * unit, mid), (left, mid + 2.8 * unit)]
    draw.line(chevron, fill=PROMPT, width=width, joint='curve')
    for x, y in (chevron[0], chevron[2]):
        draw.ellipse([x - width / 2, y - width / 2, x + width / 2, y + width / 2], fill=PROMPT)
    draw.rounded_rectangle([mid + 0.6 * unit, mid + 2.0 * unit, mid + 4.4 * unit, mid + 3.5 * unit],
                           radius=unit * 0.3, fill=CURSOR)
    return img


def legacy(size):
    """Full icon: rounded dark square with the mark, for old launchers."""
    big = size * 4
    img = Image.new('RGBA', (big, big), (0, 0, 0, 0))
    ImageDraw.Draw(img).rounded_rectangle([0, 0, big - 1, big - 1], radius=big * 0.2, fill=BACKGROUND)
    img.alpha_composite(prompt(big, 0.62))
    return img.resize((size, size), Image.LANCZOS)


def main():
    for density, size in LEGACY.items():
        legacy(size).save(RES / f'mipmap-{density}' / 'ic_launcher.png')
    for density, size in ADAPTIVE.items():
        # The launcher masks the outer third: the mark stays in the middle.
        prompt(size * 4, 0.40).resize((size, size), Image.LANCZOS).save(
            RES / f'mipmap-{density}' / 'ic_launcher_foreground.png')
    legacy(512).save('fastlane/metadata/android/en-US/images/icon.png')


if __name__ == '__main__':
    main()
