#!/usr/bin/env python3
"""Write a small clothing pack for the game's mod helper: make_clothing.py <file.zip>"""
import hashlib
import json
import struct
import sys
import zipfile
import zlib


def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))


red = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 8, 8, 8, 2, 0, 0, 0))
       + chunk(b'IDAT', zlib.compress((b'\0' + b'\xff\0\0' * 8) * 8)) + chunk(b'IEND', b''))
item = {'id': 'red', 'name': 'Red Shirt', 'base': 'Shirt',
        'textures': {'01': {'path': 'red/01.png', 'sha256': hashlib.sha256(red).hexdigest()}}}
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    z.writestr('test-shirt/clothing.json', json.dumps({'format': 'clothing-pack-1', 'name': 'Test', 'items': [item]}))
    z.writestr('test-shirt/red/01.png', red)
