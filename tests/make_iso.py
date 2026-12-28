#!/usr/bin/env python3
"""Write a small Xbox disc image that is not the game's: make_iso.py <file>"""
import struct
import sys

S = 2048


def entry(name, sector, size, attr):
    e = struct.pack('<HHIIBB', 0, 0, sector, size, attr, len(name)) + name
    return e + b'\xff' * (-len(e) % 4)


root = (entry(b'default.xbe', 34, 4, 0x80) + entry(b'data.big', 35, 3_000_000, 0x80)).ljust(S, b'\xff')
with open(sys.argv[1], 'wb') as f:
    f.seek(32 * S)
    f.write((b'MICROSOFT*XBOX*MEDIA' + struct.pack('<II', 33, S)).ljust(S, b'\0'))
    f.write(root + b'XBEH'.ljust(S, b'\0') + bytes(3_000_000 + S))
