#!/usr/bin/env python3
"""Write a small made-up Xbox disc image: make_iso.py <file> <contents of default.xbe> <number of files>"""
import struct
import sys

S = 2048


def entry(name, sector, size, attr):
    e = struct.pack('<HHIIBB', 0, 0, sector, size, attr, len(name)) + name
    return e + b'\xff' * (-len(e) % 4)


def directory(entries):
    """Entries do not cross a sector."""
    out = b''
    for e in entries:
        if len(out) % S + len(e) > S:
            out = out.ljust(len(out) + -len(out) % S, b'\xff')
        out += e
    return out.ljust(len(out) + -len(out) % S, b'\xff')


path, xbe, count = sys.argv[1], sys.argv[2].encode(), int(sys.argv[3])
data = directory([entry(b'file%03d.big' % i, 50, 200_000, 0x80) for i in range(count - 1)])
root = directory([entry(b'default.xbe', 34, len(xbe), 0x80), entry(b'data', 35, len(data), 0x10)])
image = bytearray(50 * S + 200 * S)
image[32 * S:32 * S + 28] = b'MICROSOFT*XBOX*MEDIA' + struct.pack('<II', 33, S)
image[33 * S:34 * S] = root
image[34 * S:34 * S + len(xbe)] = xbe
image[35 * S:35 * S + len(data)] = data
with open(path, 'wb') as f:
    f.write(image)
