"""Thai versions of the menu pictures that have words in them (th/pictures.txt).

Each line: archive, the numbers of the pictures side by side that make up one word, style, text with |
between lines. Everything is drawn from scratch, in the place and size of the English words.
"""
import io
import random
import struct
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

DXT5 = 0x62
BIG = 4             # drawn this many times larger
STYLES = {          # font, light and dark of the face, tilt in degrees, outline in pixels, shadow
    'title': ('Kanit-ExtraBold.ttf', (250, 247, 226), (200, 186, 128), 0, 2.2, 3),
    'brush': ('Kanit-Bold.ttf', (252, 178, 52), (226, 132, 22), 1.5, 2.2, 1),
    'plain': ('Kanit-Bold.ttf', (252, 252, 252), (196, 192, 192), 1.5, 2.4, 2),
    'stars': ('Kanit-ExtraBold.ttf', (222, 196, 150), (176, 146, 100), 0, 2.4, 1),
}


def find(shapes, number):
    """(offset, width, height) of a picture in an .xsh file."""
    count, = struct.unpack_from('<I', shapes, 8)
    for i in range(count):
        name, at = struct.unpack_from('<4sI', shapes, 16 + 8 * i)
        if name.decode('latin-1').strip() == number:
            if shapes[at] != DXT5:
                raise SystemExit(f'picture {number} is not DXT5')
            return at, *struct.unpack_from('<HH', shapes, at + 4)
    raise SystemExit(f'no picture {number}')


def dds(w, h):
    return b'DDS ' + struct.pack('<7I44x', 124, 0x81007, h, w, w * h, 0, 0) \
        + struct.pack('<2I4s5I', 32, 4, b'DXT5', 0, 0, 0, 0, 0) + struct.pack('<5I', 0x1000, 0, 0, 0, 0)


def read(shapes, at, w, h):
    return Image.open(io.BytesIO(dds(w, h) + shapes[at + 16:at + 16 + w * h])).convert('RGBA')


def compress(image):
    out = io.BytesIO()
    image.save(out, 'DDS', pixel_format='DXT5')
    data = out.getvalue()[128:]
    assert len(data) == image.width * image.height
    return data


def star(draw, x, y, r, fill):
    from math import cos, pi, sin
    draw.polygon([(x + (r if i % 2 == 0 else r * .42) * sin(i * pi / 5), y - (r if i % 2 == 0 else r * .42) * cos(i * pi / 5))
                  for i in range(10)], fill=fill)


def words(font, lines, style):
    """A mask of the text, cut to its ink."""
    size = font.size
    step = round(size * (1.18 if len(lines) > 1 else 1))
    widths = [font.getlength(t) for t in lines]
    full = round(max(widths) + size * 6), round(step * len(lines) + size * 2)
    mask = Image.new('L', full)
    draw = ImageDraw.Draw(mask)
    for i, (text, w) in enumerate(zip(lines, widths)):
        spare = max(widths) - w
        x = size * 3 + (spare / 2 if style != 'title' else (0 if i % 2 == 0 else spare))
        draw.text((x, size + step * i), text, font=font, fill=255, anchor='ls')
        if style == 'stars':
            for side in (x - size * .75, x + w + size * .75):
                star(draw, side, size * .72, size * .34, 255)
            for side in (x - size * 1.45, x + w + size * 1.45):
                star(draw, side, size * .72, size * .24, 255)
    return mask.crop(mask.getbbox())


def paint(size, area, lines, style, fonts):
    """The whole picture: `lines` as large as fits in `area`, both in pixels."""
    name, light, dark, tilt, edge, shadow = STYLES[style]
    x0, y0, x1, y1 = (v * BIG for v in area)
    margin = round((edge + 1) * BIG)
    room = x1 - x0 - 2 * margin, y1 - y0 - 2 * margin
    largest = {'title': 40, 'brush': 24, 'plain': 25, 'stars': 36}[style] * BIG
    points = largest
    while True:
        font = ImageFont.truetype(str(Path(fonts) / name), points, layout_engine=ImageFont.Layout.RAQM)
        mask = words(font, lines, style)
        if tilt:
            mask = mask.rotate(tilt, Image.BICUBIC, expand=True)
            mask = mask.crop(mask.getbbox())
        if mask.width <= room[0] and mask.height <= room[1]:
            break
        points = min(points - 1, int(points * min(1, room[0] / mask.width, room[1] / mask.height)))
        if points < 8 * BIG:
            raise SystemExit(f'{lines} does not fit in {area}')
    big = Image.new('L', (size[0] * BIG, size[1] * BIG))
    left = x0 + margin + ((room[0] - mask.width) // 2 if style in ('stars', 'plain') else 0)
    top = y0 + margin + ((room[1] - mask.height) // 2 if len(lines) == 1 or style == 'stars' else 0)
    big.paste(mask, (left, top))
    # Worn paint: soft blotches between the light and the dark colour.
    rng = random.Random('|'.join(lines))
    cells = Image.new('L', (size[0] // 5 + 1, size[1] // 5 + 1))
    cells.putdata([rng.randrange(256) for _ in range(cells.width * cells.height)])
    blotches = cells.resize(big.size, Image.BICUBIC).point(lambda v: max(0, min(255, (v - 110) * 2)))
    face = Image.composite(Image.new('RGB', big.size, dark), Image.new('RGB', big.size, light), blotches)
    line = big.filter(ImageFilter.GaussianBlur(edge * BIG * .55)).point(lambda v: min(255, v * 9))
    under = ImageChops.offset(line, 0, shadow * BIG).filter(ImageFilter.GaussianBlur(BIG)).point(lambda v: v * 3 // 4)
    alpha = ImageChops.lighter(line, under)
    colour = Image.composite(face, Image.new('RGB', big.size, 0), big)
    out = colour.resize(size, Image.BOX).convert('RGBA')
    out.putalpha(alpha.resize(size, Image.BOX))
    return out


def redraw(table, open_archive, fonts, preview=None):
    """{archive: {.xsh name: new bytes}}. open_archive(name) gives {entry: bytes} of its .xsh files."""
    result, shown = {}, []
    for row in Path(table).read_text(encoding='utf-8').splitlines():
        archive, numbers, style, text = row.split('\t')
        if archive not in result:
            result[archive] = {n: bytearray(d) for n, d in open_archive(archive).items()}
        (shapes,) = result[archive].values()
        parts = [find(shapes, n) for n in numbers.split(',')]
        size = sum(p[1] for p in parts), parts[0][2]
        old, x = Image.new('RGBA', size), 0
        for at, w, h in parts:
            old.paste(read(shapes, at, w, h), (x, 0))
            x += w
        x0, y0, x1, y1 = old.getchannel('A').point(lambda v: 255 if v > 90 else 0).getbbox()
        lines = text.split('|')
        # Thai needs more height than capitals: use what the picture has below the English words.
        need = {'title': 46, 'brush': 32, 'plain': 31, 'stars': 60}[style] * len(lines)
        area = max(0, x0 - 2), max(0, y0 - 2), min(size[0], max(x1 + 2, x0 + 90)), min(size[1], max(y1 + 2, y0 + need))
        if style == 'stars':
            area = 0, 0, size[0], 50
        new, x = paint(size, area, lines, style, fonts), 0
        shown.append(new)
        for at, w, h in parts:
            shapes[at + 16:at + 16 + w * h] = compress(new.crop((x, 0, x + w, h)))
            x += w
    if preview:
        sheet, x, y, tall = Image.new('RGB', (1300, 1500), (90, 60, 60)), 0, 0, 0
        for image in shown:
            if x + image.width > sheet.width:
                x, y, tall = 0, y + tall + 4, 0
            sheet.paste(image, (x, y), image)
            x, tall = x + image.width + 6, max(tall, image.height)
        sheet.crop((0, 0, sheet.width, y + tall)).save(preview)
    return {a: {n: bytes(d) for n, d in files.items()} for a, files in result.items()}
