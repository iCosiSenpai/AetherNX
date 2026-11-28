#!/usr/bin/env python3
"""Fuzz dm/gfx/tools/forge.py's readers of Ubisoft forge archives: entries (the file and data headers, the chained tables, the index rows and the name records of versions 25 / 31,
and the index headers and rows of version 28), read of every entry it lists (the compressed blocks and their chunk tables, the data containers of version 28, stored and decoder
chunks) and nvn_shaders over every decoded block. The game's Oodle is a stand-in that returns the requested number of bytes, so the decoder's own checks are out of scope; version 27
(LZO1X through liblzo2) is not seeded.
Seeds: a version 31 forge whose entry holds a stored block with one shader record and a decoder block, the same as version 25, and a version 28 forge with one data container.
Clean rejection: ValueError, which every reader raises for what does not fit. Any other exception (struct.error from a read past the end of a table, for one), a hang or an oversized
allocation is a finding. Usage: see fuzzlib.py"""
import struct
import sys

import fuzzlib
import forge

HARNESS = 'forge'
fuzzlib.guard(forge)


def shader():
    """A 0x880-byte control section (+0x20 its length, +0x704 the code's) and a headed code area of one stage, adjacent as in a decoded material template"""
    code = forge.GFX_MAGIC + bytes(0x2c) + struct.pack('<I', 5 << 10) + bytes(0x4c) + bytes(0x40)
    ctl = bytearray(0x880); ctl[:4] = forge.CTL_MAGIC; struct.pack_into('<I', ctl, 0x20, len(ctl)); struct.pack_into('<I', ctl, 0x704, len(code))
    return bytes(ctl) + code


def block(chunks, typ=6):   # chunks [(raw size, stored bytes)]: stored when the sizes match, else a decoder chunk
    head = forge.BLOCK + struct.pack('<HBHHH', 1, typ, 0x8000, 0x8000, len(chunks)) + b''.join(struct.pack('<HH', raw, len(s)) for raw, s in chunks)
    return head + b''.join(b'\xcc' * 4 + s for _, s in chunks)


def scimitar(version):
    data = shader()
    e = b'FILEDATA' + b'Default Material Template'.ljust(forge.ENTRY_HEAD - 8, b'\0') + struct.pack('<II', 1, 0) + block([(len(data), data)]) + block([(0x40, b'\x8c\x0c' + bytes(6))], typ=4 if version == 25 else 6)
    hdr = 0x20; tab = hdr + 0x28; idx = tab + 0x30; names = idx + 16; at = names + forge.NAME_REC
    out = bytearray(forge.MAGIC + struct.pack('<Iq', version, hdr)).ljust(hdr, b'\0')
    out += struct.pack('<IIqqII', 1, 1, 0, -1, 5000, 1) + struct.pack('<q', tab) + struct.pack('<IIqqIIqq', 1, 1, idx, -1, 0, 4999, names, at)
    out += struct.pack('<qII', at, 0x1000, len(e) - forge.ENTRY_HEAD)
    rec = struct.pack('<IQ', len(e), 0x1234) + bytes(forge.NAME_AT - 12) + b'Default Material Template'
    return bytes(out + rec.ljust(forge.NAME_REC, b'\0') + e)


def anvil():
    data = b'GPUCODEONLY\0' + bytes(0x20)
    container = forge.BLOCK + struct.pack('<HBII', 1, 6, 0x40000, 2) + struct.pack('<II', len(data), len(data)) + struct.pack('<II', 0x40, 8) + b'\xcc' * 4 + data + b'\xcc' * 4 + bytes(8)
    hdr = 0x18; ih = hdr + 0x2c; tab = ih + 0x18; at = tab + 20
    out = bytearray(forge.MAGIC + struct.pack('<Iq', 28, hdr)).ljust(hdr, b'\0')
    out += struct.pack('<I', 1) + bytes(0x20) + struct.pack('<q', ih) + struct.pack('<IIqq', 1, 0, tab, -1)
    out += struct.pack('<QQI', at, 0x77, len(container))
    return bytes(out + container)


def seeds():
    return {'v31': scimitar(31), 'v25': scimitar(25), 'v28': anvil()}


def decode(comp, n): return bytes(n)   # the game's Oodle, as far as these readers can tell: n bytes


def check(data):
    try:
        ver = forge.version(data)
        for e in forge.entries(data):
            off, size = e[0], e[1]
            for b in forge.read(data, off, size, decode, version=ver): forge.nvn_shaders(b)
    except ValueError: return


if __name__ == '__main__':
    sys.exit(fuzzlib.main(HARNESS, check, seeds))
