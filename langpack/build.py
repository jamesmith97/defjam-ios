#!/usr/bin/env python3
"""Make the Thai language pack: build.py <game files> <upstream source> <fonts folder> <pack folder>

The game draws one glyph per character and knows nothing about Thai marks, so every consonant that
carries marks gets a glyph of its own in the private use area, and the text is written with those.
The pack holds deltas against the player's own files, so it carries none of the game's text or fonts.

Needs fonttools, uharfbuzz, skia-pathops, Pillow and pythainlp.
"""
import collections
import io
import re
import shutil
import struct
import sys
import tempfile
from pathlib import Path

import pathops
import uharfbuzz as hb
from PIL import Image, ImageDraw, ImageFilter
from fontTools.pens.basePen import decomposeQuadraticSegment
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from pythainlp.tokenize import word_tokenize

import pictures

HERE = Path(__file__).resolve().parent
TEXT = HERE / 'th'
CLUSTER = re.compile('[ก-ฮ][ัิ-ฺ็-๎ำ]+')
THAI = re.compile('[฀-๿]')
PRIVATE = 0xE000
MARKS = str.maketrans('', '', 'ัิีึืฺุู็่้๊๋์ํ๎')
LONGEST_RUN = 20    # the game breaks lines only at spaces

# game font -> (Thai font, scale, extra width, outline in thousandths of an em)
MENU_FONTS = {
    'TradeBld.ttf': ('kanit-bold', .95, 1, 0),
    'TradeGothicBold_Outline.ttf': ('kanit-bold', .95, 1, 165),
    'TradeGothicLTStd-BoldExt.ttf': ('kanit-bold', .95, 1.15, 0),
    'TradeCon.ttf': ('noto-condensed', .95, 1, 0),
    'EA05_Body.ttf': ('noto', .88, 1, 0),
    'AachenStd-Bold.ttf': ('kanit-extrabold', 1.05, 1, 0),
    'FERRO___.TTF': ('kanit-extrabold', .92, 1, 0),
    'Ferro Outline.ttf': ('kanit-extrabold', .92, 1, 100),
    'SchwartzHand_Bold2.ttf': ('kanit-bold', 1, .92, 0),
    'TeaChest.ttf': ('kanit-extrabold', .92, .92, 0),
}
# bitmap font -> (Thai font, pixels per em, outline in pixels)
FIGHT_FONTS = {
    'Subtitl.xfn': ('kanit-bold', 20, 1.6),
    'TrGthX9.xfn': ('kanit-bold', 18, 1.6),
    'TrGthX10.xfn': ('kanit-bold', 20, 1.6),
    'ErrorMsg.xfn': ('noto', 19, 0),
    'ErrorTit.xfn': ('kanit-bold', 21, 0),
    # the pause menu's own three: labels, its title, and YES / NO
    'trade12.xfn': ('noto-condensed', 17, 0),
    'ferrob.xfn': ('kanit-extrabold', 34, 0),
    'TrGth32.xfn': ('kanit-bold', 40, 0),
}
# big fonts that only ever show these strings carry just the letters in them
FIGHT_ONLY = {'ferrob.xfn': ('GAME PAUSED',), 'TrGth32.xfn': ('YES', 'NO', 'Yes', 'No')}


# ---- text ----

def read_table(path):
    rows = (line.rstrip('\n').split('\t', 1) for line in path.open(encoding='utf-8'))
    return {a: b for a, b in rows}


def colour(text, names):
    parts = re.split(r'/| (?=w\0)', text.replace('w/', 'w\0'))
    parts = [p.replace('\0', '/') for p in parts]
    if not all(p in names for p in parts):
        return None
    out = names[parts[0]]
    for p in parts[1:]:
        out += (' ' if p.startswith('w/') else '/') + names[p]
    return out


def markers(text):
    return re.findall(r'%%|%[sSd]', text), sorted(re.findall(r'%\d', text)), sorted(re.findall(r'\[\w\]', text)), \
        text.count('#'), text.startswith('@'), text.count('^')


def translate(english):
    """The Thai text for every string of the main table; None keeps the English."""
    by_index = {}
    for path in sorted(TEXT.glob('[1-5]-*.txt')):
        for i, text in read_table(path).items():
            if int(i) in by_index:
                raise SystemExit(f'{path.name}: string {i} is translated twice')
            by_index[int(i)] = text
    names = read_table(TEXT / 'colors.txt')
    by_text = {}
    for i, text in by_index.items():
        by_text.setdefault(english[i], text)
    out = []
    for i, source in enumerate(english):
        text = by_index.get(i)
        if text is None and (580 <= i < 820 or 1596 <= i < 1612 or 1852 <= i < 1945):
            text = colour(source, names)
        out.append(by_text.get(source) if text is None else text)
    return out


def visible(text):
    return len(text.translate(MARKS))


def breakable(text):
    """Add spaces between words where a long line has none for the game to break at."""
    if visible(text) <= 40:
        return text

    def split(match):
        run = match.group()
        if visible(run) <= LONGEST_RUN:
            return run
        words = word_tokenize(run, engine='newmm')
        pieces = max(2, -(-visible(run) // LONGEST_RUN))
        lines, line = [], ''
        for word in words:
            if line and len(lines) < pieces - 1 and visible(line) + visible(word) / 2 > visible(run) / pieces \
                    and word[0] not in 'ๆฯ':
                lines.append(line)
                line = ''
            line += word
        return ' '.join(lines + [line])
    return re.sub('[฀-๿]+', split, text)


def rebuild_loc(data, texts):
    """Put `texts` in the one locale of a LOCH file; None keeps a string."""
    if data[:4] != b'LOCH' or struct.unpack_from('<I', data, 12)[0] != 1:
        raise SystemExit('unexpected string table')
    start = struct.unpack_from('<I', data, 16)[0]
    magic, _, reserved, count = struct.unpack_from('<4sIII', data, start)
    assert magic == b'LOCL' and count == len(texts)
    positions = struct.unpack_from(f'<{count}I', data, start + 16)
    ends = positions[1:] + (len(data) - start,)
    offsets, body, base = [], bytearray(), 16 + 4 * count
    for a, b, text in zip(positions, ends, texts):
        offsets.append(base + len(body))
        body += data[start + a:start + b] if text is None else text.encode('utf-16le') + b'\0\0'
    body += bytes(-(base + len(body)) % 4)
    return data[:start] + struct.pack('<4sIII', magic, base + len(body), reserved, count) \
        + struct.pack(f'<{count}I', *offsets) + body


def loc_strings(data):
    start = struct.unpack_from('<I', data, 16)[0]
    count = struct.unpack_from('<I', data, start + 12)[0]
    out = []
    for p in struct.unpack_from(f'<{count}I', data, start + 16):
        end = p
        while data[start + end:start + end + 2] != b'\0\0':
            end += 2
        out.append(data[start + p:start + end].decode('utf-16le'))
    return out


# ---- glyph shapes ----

class Thai:
    """Outlines of whole Thai clusters, marks placed by the font's own rules, in thousandths of an em."""

    def __init__(self, font):
        stream = io.BytesIO()
        font.save(stream)
        self.unit = 1000 / font['head'].unitsPerEm
        self.set, self.order = font.getGlyphSet(), font.getGlyphOrder()
        self.font = hb.Font(hb.Face(stream.getvalue()))

    def shape(self, text, scale=1, wide=1, outline=0):
        buffer = hb.Buffer()
        buffer.add_str(text)
        buffer.guess_segment_properties()
        hb.shape(self.font, buffer)
        path, x = pathops.Path(), 0
        k = self.unit * scale
        for info, at in zip(buffer.glyph_infos, buffer.glyph_positions):
            part = pathops.Path()
            self.set[self.order[info.codepoint]].draw(part.getPen(glyphSet=self.set))
            path.addPath(part.transform(k * wide, 0, 0, k, (x + at.x_offset) * k * wide, at.y_offset * k))
            x += at.x_advance
        path.simplify(fix_winding=True, keep_starting_points=False)
        if outline:
            edge = pathops.Path(path)
            edge.stroke(2 * outline, pathops.LineCap.ROUND_CAP, pathops.LineJoin.ROUND_JOIN, 4)
            edge.convertConicsToQuads()
            both = pathops.Path(edge)
            both.addPath(path)
            both.simplify(fix_winding=True, keep_starting_points=False)
            path = both
        return path, x * k * wide


def thai_fonts(folder):
    noto = folder / 'NotoSansThai.ttf'
    fonts = {'kanit-bold': TTFont(folder / 'Kanit-Bold.ttf'), 'kanit-extrabold': TTFont(folder / 'Kanit-ExtraBold.ttf'),
             'noto': instantiateVariableFont(TTFont(noto), {'wght': 600, 'wdth': 87.5}),
             'noto-condensed': instantiateVariableFont(TTFont(noto), {'wght': 700, 'wdth': 75})}
    return {name: Thai(font) for name, font in fonts.items()}


# ---- menu fonts (TrueType) ----

def extend_truetype(data, thai, glyphs, scale, wide, outline):
    font = TTFont(io.BytesIO(data))
    k = font['head'].unitsPerEm / 1000
    order = list(font.getGlyphOrder())
    added = {}
    for code, text in glyphs.items():
        path, advance = thai.shape(text, scale, wide, outline)
        pen = TTGlyphPen(None)
        path.transform(k, 0, 0, k, 0, 0).draw(pen)
        name = f'thai{code:04X}'
        glyph = pen.glyph()
        glyph.recalcBounds(font['glyf'])
        added[name] = (code, glyph, round(advance * k))
        order.append(name)
    font.setGlyphOrder(order)
    for name, (code, glyph, advance) in added.items():
        font['glyf'][name] = glyph
        font['hmtx'][name] = (advance, getattr(glyph, 'xMin', 0))
        for table in font['cmap'].tables:
            if table.format == 4:
                table.cmap[code] = name
    for table in ('hdmx', 'VDMX', 'LTSH'):      # per-size widths of the old glyph list
        if table in font:
            del font[table]
    out = io.BytesIO()
    font.save(out)
    return out.getvalue()


# ---- fight and subtitle fonts (EA bitmap fonts) ----

def swizzle(w, h):
    xs, ys, bit = [0] * w, [0] * h, 0
    for i in range(16):
        for size, table in ((w, xs), (h, ys)):
            if 1 << i < size:
                for v in range(size):
                    table[v] |= (v >> i & 1) << bit
                bit += 1
    return xs, ys


def polygon(path, k, ox, oy):
    """Flattened contours of a path, y down."""
    out, points = [], []
    for verb, args in path.segments:
        p = [(ox + x * k, oy - y * k) for x, y in args]
        if verb == 'moveTo':
            points = [p[0]]
        elif verb == 'lineTo':
            points.append(p[0])
        elif verb == 'qCurveTo':
            for c, e in decomposeQuadraticSegment(p):
                s = points[-1]
                points += [((1 - t) ** 2 * s[0] + 2 * t * (1 - t) * c[0] + t * t * e[0],
                            (1 - t) ** 2 * s[1] + 2 * t * (1 - t) * c[1] + t * t * e[1])
                           for t in (.25, .5, .75, 1)]
        elif verb in ('closePath', 'endPath'):
            out.append(points)
    return out


def coverage(path, k, box, ss=8):
    """Anti-aliased coverage of a path in the pixel box (x0, y0, x1, y1)."""
    x0, y0, x1, y1 = box
    size = (x1 - x0) * ss, (y1 - y0) * ss
    total = Image.new('1', size)
    for contour in polygon(path, k * ss, -x0 * ss, -y0 * ss):
        one = Image.new('1', size)
        ImageDraw.Draw(one).polygon(contour, fill=1)
        total = Image.composite(total.point(lambda v: 255 - v), total, one)     # even-odd: contours never overlap
    return total.convert('L').resize((x1 - x0, y1 - y0), Image.BOX)


def colours(palette):
    """Palette index for (coverage of the white face, coverage of the dark edge), both in steps of 8."""
    entries = [tuple(palette[4 * i:4 * i + 4]) for i in range(256)]
    dark = entries[16][:3]
    ramp = {}
    for f in range(32):
        for e in range(32):
            face, alpha = f / 31, max(f, e) / 31
            if not alpha:
                ramp[f, e] = 0
                continue
            want = [d + (255 - d) * face / alpha for d in dark]
            ramp[f, e] = min(range(1, 256), key=lambda i: (entries[i][3] - 255 * alpha) ** 2 * 3
                             + alpha * sum((c - w) ** 2 for c, w in zip(entries[i], want)))
    return ramp


def bitmap(thai, text, ppem, edge, ramp):
    """(pixels, w, h, xoff, yoff, advance)"""
    path, advance = thai.shape(text)
    k = ppem / 1000
    x0, y0, x1, y1 = path.bounds
    pad = 2 if edge else 0
    box = (int(x0 * k // 1) - pad, int(-y1 * k // 1) - pad, int(-(-x1 * k // 1)) + pad, int(-(y0 * k // 1)) + pad)
    face = coverage(path, k, box)
    if edge:
        line = coverage(thai.shape(text, outline=edge / k)[0], k, box)
        line = line.filter(ImageFilter.GaussianBlur(.4))
        pixels = bytes(ramp[f >> 3, e >> 3] for f, e in zip(face.tobytes(), line.tobytes()))
    else:
        pixels = face.tobytes()
    return pixels, box[2] - box[0], box[3] - box[1], box[0], box[1], round(advance * k + (1 if edge else .4))


def extend_bitmap_font(data, thai, glyphs, ppem, edge):
    count, = struct.unpack_from('<H', data, 10)
    chars, kern, shape = struct.unpack_from('<III', data, 20)
    record = '<HBBHHBbbB' if data[14] == 1 else '<HBBHHBbbBHH'       # small records: advance in a byte, no kern index
    stride = struct.calcsize(record)
    kind, w, h = data[shape], *struct.unpack_from('<HH', data, shape + 4)
    following = shape + int.from_bytes(data[shape + 1:shape + 4], 'little')
    tail = data[following:]
    raw = data[shape + 16:shape + 16 + w * h]
    if kind == 0x7b:
        xs, ys = swizzle(w, h)
        raw = bytes(raw[xs[x] | ys[y]] for y in range(h) for x in range(w))
    elif kind != 0x64:
        raise SystemExit(f'unknown glyph image {kind:#x}')
    ramp = colours(tail[16:16 + 1024]) if edge else None
    drawn = {code: bitmap(thai, text, ppem, edge, ramp) for code, text in glyphs.items()}
    # Add rows below the old image, on a wider sheet, and let the height grow to what is needed.
    width = 512
    x, y, row, placed = 1, h + 1, 0, {}
    for code, g in sorted(drawn.items(), key=lambda item: -item[1][2]):
        if x + g[1] + 1 > width:
            x, y, row = 1, y + row + 1, 0
        placed[code] = (x, y)
        x += g[1] + 1
        row = max(row, g[2])
    height = y + row + 1
    if kind == 0x7b:
        height = 1 << (height - 1).bit_length()
    sheet = Image.new('L', (width, height))
    sheet.paste(Image.frombytes('L', (w, h), raw), (0, 0))
    records = [data[chars + stride * i:chars + stride * (i + 1)] for i in range(count)]
    for code, (px, gw, gh, xoff, yoff, advance) in drawn.items():
        sheet.paste(Image.frombytes('L', (gw, gh), px), placed[code])
        if stride == 12:
            records.append(struct.pack(record, code, gw, gh, *placed[code], advance, xoff, yoff, 0))
        else:
            records.append(struct.pack(record, code, gw, gh, *placed[code], 0, xoff, yoff, 0, 0, advance))
    records.sort(key=lambda r: struct.unpack_from('<H', r)[0])
    linear = sheet.tobytes()
    if kind == 0x7b:
        xs, ys = swizzle(width, height)
        pixels = bytearray(width * height)
        for v in range(height):
            for u in range(width):
                pixels[xs[u] | ys[v]] = linear[v * width + u]
    else:
        pixels = linear
    # The two tables keep their order; the image data must start on a 128-byte boundary.
    kern_bytes = data[kern:shape] if kern else b''
    if kern:        # drop the padding that aligned the old image
        kern_bytes = kern_bytes[:kern_length(data, kern, chars, count, stride)]
    out = bytearray(data[:chars]) + b''.join(records)
    new_kern = 0
    if kern:
        out += bytes(-len(out) % 16)
        new_kern = len(out)
        out += kern_bytes
    out += bytes((112 - len(out)) % 128)
    new_shape = len(out)
    gap = following - (shape + 16 + w * h)
    header = bytearray(data[shape:shape + 16])
    header[1:4] = (16 + len(pixels) + gap).to_bytes(3, 'little')
    struct.pack_into('<HH', header, 4, width, height)
    out += header + pixels + bytes(gap) + tail
    struct.pack_into('<I', out, 4, len(out))
    struct.pack_into('<H', out, 10, len(records))
    struct.pack_into('<III', out, 20, chars, new_kern, new_shape)
    if kind == 0x7b:        # texture coordinates are fractions of the sheet
        struct.pack_into('<ff', out, 64, 1 / width, 1 / height)
    return bytes(out), (width, height), sheet


def kern_length(data, kern, chars, count, stride):
    """Pairs are 4 bytes after an 8-byte head; the glyph records say how many each uses."""
    last = 0
    for i in range(count if stride == 16 else 0):
        n, first = struct.unpack_from('<BH', data, chars + 16 * i + 11)
        last = max(last, first + n)
    return 8 + 4 * max(last, struct.unpack_from('<I', data, kern)[0])


def main():
    game, source, fonts, pack = map(Path, sys.argv[1:5])
    sys.path.insert(0, str(source / 'scripts'))
    import langpack as lp
    lp.TARGET_PART = re.compile(r'^[A-Za-z0-9_. \-]+(/[A-Za-z0-9_. \-]+)*$')     # Ferro Outline.ttf; as in patches/game.patch

    def entry(blob, name):
        found = next(e for e in lp.big_entries(blob) if e[0].lower() == name.lower())
        return lp.unpack_entry(blob[found[1]:found[1] + found[2]])

    def replace(blob, edits):
        new = {}
        for name, data in edits.items():
            _, off, size, _ = lp.big_find(lp.big_entries(blob), name)
            new[name] = lp.repack_entry(blob[off:off + size], data)
        return lp.big_replace(blob, new)

    misc = (game / 'assets/misc.viv').read_bytes()
    main_loc, unit_loc = entry(misc, 'cmusen.loc'), entry(misc, 'mcusen.loc')
    english = loc_strings(main_loc)
    texts = translate(english)
    unit_english = loc_strings(unit_loc)
    unit_table = read_table(TEXT / '6-memory-unit.txt')
    unit_texts = [unit_table.get(str(i)) for i in range(len(unit_english))]
    for name, olds, news in (('cmusen', english, texts), ('mcusen', unit_english, unit_texts)):
        for i, (old, new) in enumerate(zip(olds, news)):
            if new is not None and markers(old) != markers(new):
                raise SystemExit(f'{name} {i}: markers differ: {old!r} / {new!r}')
    texts = [t and breakable(t) for t in texts]
    unit_texts = [t and breakable(t) for t in unit_texts]

    everything = [t for t in texts + unit_texts if t]
    clusters = sorted({c for t in everything for c in CLUSTER.findall(t)})
    code = {c: PRIVATE + i for i, c in enumerate(clusters)}
    encode = lambda t: t and CLUSTER.sub(lambda m: chr(code[m.group()]), t)
    texts, unit_texts = [encode(t) for t in texts], [encode(t) for t in unit_texts]
    single = sorted({c for t in texts + unit_texts if t for c in t if THAI.match(c)})
    loose = [c for c in single if not c.translate(MARKS)]
    if loose:
        raise SystemExit(f'marks without a consonant: {loose}')
    glyphs = {**{ord(c): c for c in single}, **{v: k for k, v in code.items()}}
    print(f'{sum(t is not None for t in texts)} of {len(texts)} strings, {len(glyphs)} glyphs')

    thai = thai_fonts(fonts)
    menu = (game / 'fonts/fonts.viv').read_bytes()
    menu_new = {}
    for name, (face, scale, wide, outline) in MENU_FONTS.items():
        menu_new[name] = extend_truetype(entry(menu, name), thai[face], glyphs, scale, wide, outline)
    fight = (game / 'fonts/befonts.viv').read_bytes()
    fight_new = {}
    preview = Path(sys.argv[5]) if len(sys.argv) > 5 else None
    for name, (face, ppem, edge) in FIGHT_FONTS.items():
        shown = glyphs
        if name in FIGHT_ONLY:
            used = {ord(c) for old, new in zip(english, texts) if new and old in FIGHT_ONLY[name] for c in new}
            shown = {code: text for code, text in glyphs.items() if code in used}
        fight_new[name], size, sheet = extend_bitmap_font(entry(fight, name), thai[face], shown, ppem, edge)
        print(f'{name}: {size[0]}x{size[1]}')
        if preview:
            sheet.save(preview / f'{name}.png')

    screens = (game / 'screens/screens.viv').read_bytes()

    def shapes(archive):
        blob = entry(screens, archive)
        return {e[0]: entry(blob, e[0]) for e in lp.big_entries(blob) if e[0].endswith('.xsh')}
    drawn = pictures.redraw(TEXT / 'pictures.txt', shapes, fonts, preview and preview / 'pictures.png')
    screens_new = {archive: replace(entry(screens, archive), files) for archive, files in drawn.items()}
    print(f'{len(drawn)} archives of pictures')

    with tempfile.TemporaryDirectory() as tmp:
        old, new = Path(tmp, 'old'), Path(tmp, 'new')
        for path, data, edits in (
                ('assets/misc.viv', misc, {'cmusen.loc': rebuild_loc(main_loc, texts),
                                           'mcusen.loc': rebuild_loc(unit_loc, unit_texts)}),
                ('fonts/fonts.viv', menu, menu_new), ('fonts/befonts.viv', fight, fight_new),
                ('screens/screens.viv', screens, screens_new)):
            for root, blob in ((old, data), (new, replace(data, edits))):
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                (root / path).write_bytes(blob)
        shutil.rmtree(pack, ignore_errors=True)
        for command in (['make', str(old), str(new), '--out', str(pack), '--info', str(HERE / 'header.ini')],
                        ['check', str(pack), '--game', str(old)], ['info', str(pack)]):
            if lp.main(command):
                raise SystemExit('langpack.py ' + command[0] + ' failed')
        if preview:
            shutil.copytree(new, preview / 'files', dirs_exist_ok=True, ignore=shutil.ignore_patterns('screens'))
    for name in ('Kanit-OFL.txt', 'NotoSansThai-OFL.txt'):
        shutil.copy(fonts / name, pack / name)


if __name__ == '__main__':
    main()
