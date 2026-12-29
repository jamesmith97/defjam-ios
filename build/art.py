#!/usr/bin/env python3
"""Make the app's icons and the launcher's pictures from upstream's branding folder: art.py <source folder>

The artwork is the game's own (branding/README.md there says whose), so this repository keeps no copy.
"""
import os
import sys
from pathlib import Path

from PIL import Image

src = Path(sys.argv[1])
out = src / 'ios/bundle'
out.mkdir(parents=True, exist_ok=True)

# The icon's rounded plate is cropped to a full square: iOS rounds it itself, and allows no transparency.
plate = Image.open(src / 'branding/icon/png/defjam-1024.png').convert('RGBA').resize((1240, 1240), Image.LANCZOS)
icon = Image.new('RGBA', (1024, 1024), (16, 16, 18, 255))
icon.alpha_composite(plate.crop((108, 108, 1132, 1132)))
# A square picture named by APP_ICON takes its place (build.yml: disc/icon.png in the private repository).
if os.environ.get('APP_ICON'):
    icon = Image.open(os.environ['APP_ICON'])
icon = icon.convert('RGB')
for name, size in (('AppIcon60x60@2x', 120), ('AppIcon60x60@3x', 180),
                   ('AppIcon76x76@2x~ipad', 152), ('AppIcon83.5x83.5@2x~ipad', 167)):
    icon.resize((size, size), Image.LANCZOS).save(out / f'{name}.png')

# The part of the panorama with the water tower between the launcher's buttons and its panel.
scene = Image.open(src / 'branding/masters/scene.png').convert('RGB')
width = scene.height * 852 // 393
left = 1950 - width * 60 // 100
scene.crop((left, 0, left + width, scene.height)).resize((1912, 882), Image.LANCZOS).save(out / 'launcher-city.jpg', quality=86)
Image.open(src / 'branding/masters/wordmark.png').convert('RGBA').resize((1020, 182), Image.LANCZOS).save(out / 'launcher-title.png')
