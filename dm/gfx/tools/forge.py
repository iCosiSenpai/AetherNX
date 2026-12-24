#!/usr/bin/env python3
"""Ubisoft's Scimitar / Anvil .forge archives on the Switch:
· Version 28 (Anvil, Immortals Fenyx Rising): 'scimitar\\0', u32 version, u64 data header offset; the data header holds u32 count at +0 and u64 first index header at +0x24; each chained
  index header {u32 count, u32, u64 index table offset, u64 next or -1} points at 20-byte rows {u64 offset, u64 file ID, u32 size}. Each entry is one or more sequential compressed
  containers: magic 33 AA FB 57 99 FA 04 10, u16 version, u8 compression, u32 chunk size, u32 chunk count, {u32 raw size, u32 stored size} per chunk, then per chunk u32 checksum and stored
  bytes; equal sizes are stored, the others are Oodle. Shaders inside are 'GPUCODEONLY\\0' records (shader_split.py anvil_shaders).
· Versions 25 and 31 (Scimitar, Assassin's Creed: The Ezio Collection: 31 for AC II in AC2/, 25 for Brotherhood in its first DLC's ACB/): 'scimitar\\0', u32 version, i64 file data header
  offset {u32 entry count, u32, i64, i64 -1, u32 most entries (4999 or 5000), u32, i64 first table offset at +0x20}; each chained table {u32 entry count, u32, i64 index offset, i64 next (-1),
  u32 first, u32 last, i64 name table offset, i64 raw data offset} points at 16-byte index rows {i64 offset, u32 id, u32 size: what follows the entry's 0x1b8-byte FILEDATA header} and
  0xbc-byte name records (NUL-terminated name at +0x2c). Each entry's compressed blocks have magic 33 AA FB 57 99 FA 04 10, u16 version 1, u8 type (4 Mermaid, 6 Leviathan), u16 0x8000,
  u16 0x8000, u16 chunk count, {u16 raw size, u16 stored size} per chunk, then per chunk u32 checksum and stored bytes; equal sizes are stored, the others are Oodle. The decoded material
  templates hold NVN control sections (+0x20 its length, 0x880) each followed directly by its code area (length at control +0x704).
· Version 27 (Assassin's Creed III Remastered and The Rebel Collection): the Scimitar chained tables, with the first table pointer at data header +0x24, 20-byte index rows {u64 offset, u64 ID, u32 full size},
  and 0xc0-byte name records. Type 0 (LZO1X) blocks have a u16 chunk count and either u16 (block v1) or u32 (block v2) sizes. Material templates contain complete BNSH files.
· Version 42 (Anvil, Assassin's Creed Shadows, Switch 2): 'scimitar\\0', u32 42, u64 data header offset; the data header holds u32 count at +0 and u64 first index header at +0x1c; each chained
  index header {u32 count, u64 index table offset, u64 next or -1} points at 24-byte rows {u64 offset, u64 file ID, u32 size, u32 type ID}. Entries use the same Oodle container blocks as v28;
  entries with type ID 0x7af98a66 (in *_nvn.forge) hold 'NVN2' single-stage shader records (shader_split.py anvil_nvn2_shaders).
Used by shader_split.py (forge_jobs, forge_shaders)."""
import ctypes
import ctypes.util
import functools
import os
import struct
import sys

MAGIC, BLOCK = b'scimitar\0', bytes.fromhex('33aafb5799fa0410')
SCIMITAR_LZO_VERSION = 27
SCIMITAR_VERSIONS = frozenset((25, SCIMITAR_LZO_VERSION, 31))
ANVIL_V42_VERSION = 42
ANVIL_V42_SHADER_TYPE = 0x7af98a66
ANVIL_VERSIONS = frozenset((28, ANVIL_V42_VERSION))
KNOWN_VERSIONS = SCIMITAR_VERSIONS | ANVIL_VERSIONS
OODLE = {4: 'Mermaid', 6: 'Leviathan'}   # v25/v31 block types: Oodle compressors (stored chunks in either)
LZO = {0: 'LZO1X'}
OODLE_BLOCK = 1 << 18   # OODLELZ_BLOCK_LEN (Oodle's oodle2.h): every block of up to this many raw bytes in an Oodle stream opens with a 2-byte block header
CHUNK_V1, CHUNK_V2 = struct.Struct('<HH'), struct.Struct('<II')
NAME_REC, NAME_AT = 0xbc, 0x2c
ENTRY_HEAD = 0x1b8   # v25/v31 entry FILEDATA header, which the index's size leaves out
CTL_MAGIC, GFX_MAGIC, CS_MAGIC = bytes.fromhex('34127698'), bytes.fromhex('78563412'), bytes.fromhex('79563412')
RECORD = 0x30   # a built-in shader record's header before its control section (nvn_shaders)


def is_forge(head): return head[:len(MAGIC)] == MAGIC


def version(d, what='forge'):
    """The u32 forge format version after the 'scimitar\\0' magic."""
    if not is_forge(d[:len(MAGIC)]): raise ValueError(f'{what}: not a Scimitar/Anvil forge (magic {bytes(d[:9]).hex()})')
    if len(d) < 13: raise ValueError(f'{what}: the header runs past the end')
    return struct.unpack_from('<I', d, 9)[0]


def entries(d, what='forge'):
    """A .forge file's entries in index order:
    · versions 25 / 27 / 31: [(offset, full entry size, name)]
    · version 28: [(offset, size, file ID)]
    · version 42: [(offset, size, file ID, type ID)]
    Raises ValueError on any unknown version or out-of-bounds table/entry."""
    ver = version(d, what)
    if len(d) < 0x15: raise ValueError(f'{what}: the header runs past the end')
    if ver in SCIMITAR_VERSIONS:
        if ver == SCIMITAR_LZO_VERSION:
            tab_off, row, name_stride, entry_head = 0x24, struct.Struct('<QQI'), 0xc0, 0
        else:
            tab_off, row, name_stride, entry_head = 0x20, struct.Struct('<qII'), NAME_REC, ENTRY_HEAD
        hdr = struct.unpack_from('<q', d, 13)[0]
        if not 0x15 <= hdr <= len(d) - tab_off - 8: raise ValueError(f'{what}: the file data header at {hdr:#x} is outside the file')
        count, tab = struct.unpack_from('<I', d, hdr)[0], struct.unpack_from('<q', d, hdr + tab_off)[0]
        out, seen = [], set()
        while tab != -1:
            if tab in seen or not 0 <= tab <= len(d) - 0x30: raise ValueError(f'{what}: a table at {tab:#x} is outside the file or read twice')
            seen.add(tab)
            n, _, idx, nxt, _, _, names, _ = struct.unpack_from('<IIqqIIqq', d, tab)
            if not (0 <= idx and idx + row.size * n <= len(d) and 0 <= names and names + name_stride * n <= len(d)):
                raise ValueError(f'{what}: the {n} entries of the table at {tab:#x} run past the end')
            for i in range(n):
                off, _, size = row.unpack_from(d, idx + row.size * i); size += entry_head
                if not 0 <= off <= len(d) - size: raise ValueError(f'{what}: entry {len(out)} ({off:#x}, {size:#x} bytes) is outside the file')
                rec = d[names + name_stride * i:names + name_stride * (i + 1)]
                out.append((off, size, bytes(rec[NAME_AT:]).split(b'\0')[0].decode('latin1')))
            tab = nxt
        if len(out) != count: raise ValueError(f'{what}: {len(out)} entries in the tables, the header counts {count}')
        return out
    if ver in ANVIL_VERSIONS:
        v42 = ver == ANVIL_V42_VERSION
        hdr_off, ih_size, row_size = (0x1c, 0x14, 24) if v42 else (0x24, 0x18, 20)
        hdr = struct.unpack_from('<Q', d, 13)[0]
        if not 0x15 <= hdr <= len(d) - hdr_off - 8: raise ValueError(f'{what}: the data header at {hdr:#x} is outside the file')
        count, ih = struct.unpack_from('<I', d, hdr)[0], struct.unpack_from('<Q', d, hdr + hdr_off)[0]
        out, seen = [], set()
        while ih != 0xffffffffffffffff:
            if ih in seen or not 0 <= ih <= len(d) - ih_size: raise ValueError(f'{what}: index header {ih:#x} is outside the file or chained twice')
            seen.add(ih)
            if v42: cnt, tab, nxt = struct.unpack_from('<IQQ', d, ih)
            else: cnt, _, tab, nxt = struct.unpack_from('<IIQQ', d, ih)
            if not (0 <= tab and tab + row_size * cnt <= len(d)): raise ValueError(f'{what}: index table at {tab:#x} runs past the end')
            for i in range(cnt):
                if v42:
                    off, fid, size, tid = struct.unpack_from('<QQII', d, tab + 24 * i)
                    if not (0 <= off and size <= len(d) - off): raise ValueError(f'{what}: entry {len(out)} ({off:#x}, {size:#x} bytes) is outside the file')
                    out.append((off, size, fid, tid))
                else:
                    off, fid, size = struct.unpack_from('<QQI', d, tab + 20 * i)
                    if not (0 <= off and size <= len(d) - off): raise ValueError(f'{what}: entry {len(out)} ({off:#x}, {size:#x} bytes) is outside the file')
                    out.append((off, size, fid))
            ih = nxt
        if len(out) != count: raise ValueError(f'{what}: the index tables list {len(out)} files, the data header {count}')
        return out
    raise ValueError(f'{what}: forge version {ver} is not known (known: {sorted(KNOWN_VERSIONS)})')


def blocks(d, off, size, what='entry', version=31):
    """The Scimitar compressed blocks of the entry at off: [(type, [(raw size, stored size, offset of the stored bytes)])]"""
    if not (0 <= off and 0 <= size <= len(d) - off): raise ValueError(f'{what}: {size:#x} bytes at {off:#x} run past the forge')
    types = LZO if version == SCIMITAR_LZO_VERSION else OODLE
    p, end, out = off, off + size, []
    while (p := d.find(BLOCK, p, end)) >= 0:
        if p + 17 > end: raise ValueError(f'{what}: a block header at {p - off:#x} runs past the entry')
        ver, typ, chunk_size, n = struct.unpack_from('<HBIH', d, p + 8)
        if ver == 1: sizes = CHUNK_V1
        elif ver == 2 and version == SCIMITAR_LZO_VERSION: sizes = CHUNK_V2
        else: raise ValueError(f'{what}: unsupported block version {ver} at {p - off:#x} in forge version {version}')
        if typ not in types: raise ValueError(f'{what}: unsupported compression type {typ} at {p - off:#x} (known: {sorted(types)})')
        q = p + 17 + sizes.size * n
        if q > end: raise ValueError(f'{what}: the chunk table of the block at {p - off:#x} runs past the entry')
        chunks = []
        for i in range(n):
            raw, stored = sizes.unpack_from(d, p + 17 + sizes.size * i)
            # Rogue's v2 header has 0x80040000 at +11 for 256 KiB chunks. Bound the LZO output before allocating it.
            if ver == 2 and raw > (chunk_size & 0x7fffffff): raise ValueError(f'{what}: chunk {i} exceeds the block chunk size at {p - off:#x}')
            if q + 4 + stored > end: raise ValueError(f'{what}: chunk {i} of the block at {p - off:#x} runs past the entry')
            chunks.append((raw, stored, q + 4)); q += 4 + stored
        out.append((typ, chunks)); p = q
    return out


@functools.cache
def lzo1x_decoder():
    """Resolve the checked LZO1X decoder on first use."""
    name = ctypes.util.find_library('lzo2')
    brew = '/opt/homebrew/lib/liblzo2.dylib'
    if not name and sys.platform == 'darwin' and os.path.isfile(brew):
        name = brew   # Apple's Python does not search the Apple silicon Homebrew prefix.
    try:
        if not name: raise OSError('liblzo2 was not found')
        decode = ctypes.CDLL(name).lzo1x_decompress_safe
    except (OSError, AttributeError) as e:
        raise ValueError(f'LZO1X decoding needs liblzo2 (brew install lzo on macOS): {e}') from e
    decode.argtypes = (ctypes.c_char_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.POINTER(ctypes.c_size_t), ctypes.c_void_p)
    decode.restype = ctypes.c_int
    return decode


def lzo1x(comp, size):
    dst = ctypes.create_string_buffer(size)
    actual = ctypes.c_size_t(size)
    rc = lzo1x_decoder()(comp, len(comp), dst, ctypes.byref(actual), None)
    if rc or actual.value != size:
        raise ValueError(f'LZO1X returned {rc} and {actual.value:#x} bytes, expected {size:#x}')
    return dst.raw


def oodle_fits(raw, stored):
    """Whether an Oodle stream of `stored` bytes can decode to `raw` bytes: each block of up to OODLE_BLOCK raw bytes needs at least its 2-byte header (Oodle's
    OODLELZ_BLOCK_MAXIMUM_EXPANSION), so a damaged size, or a chunk with no bytes at all, is refused before the decoder allocates its output (fuzz_forge.py: a 261-byte v28
    forge whose container asked for 0xae010000 bytes from an empty chunk)"""
    return raw <= (stored // 2) * OODLE_BLOCK


def read(d, off, size, decode, what='entry', version=31):
    """The entry's compressed blocks/containers decoded, one bytes each. Version 27 uses LZO1X, the others use the supplied Oodle decoder."""
    if version in ANVIL_VERSIONS:
        if not (0 <= off and 0 <= size <= len(d) - off): raise ValueError(f'{what}: {size} bytes at {off:#x} run past the forge')
        p, end, out = off, off + size, []
        while p < end and d[p:p + 8] == BLOCK:
            if p + 19 > end: raise ValueError(f'{what}: a data container header at {p - off:#x} runs past the entry')
            most, n = struct.unpack_from('<II', d, p + 11)
            q = p + 19 + 8 * n
            if q > end: raise ValueError(f'{what}: the chunk table of the container at {p - off:#x} runs past the entry')
            parts = []   # joined once: one copy of the container's data, not two
            for i in range(n):
                raw, stored = struct.unpack_from('<II', d, p + 19 + 8 * i)
                if q + 4 + stored > end: raise ValueError(f'{what}: chunk {i} of the container at {p - off:#x} runs past the entry')
                # the container's chunk size bounds each chunk's raw size: a damaged one must not have the game's decoder allocate up to 4 GB (fuzz_forge.py)
                if raw > most: raise ValueError(f'{what}: chunk {i} of the container at {p - off:#x} expands to {raw:#x} bytes, more than its {most:#x}-byte chunk size')
                if raw != stored and not oodle_fits(raw, stored): raise ValueError(f'{what}: chunk {i} of the container at {p - off:#x} cannot decode {stored:#x} bytes to {raw:#x}: an Oodle stream needs 2 bytes per {OODLE_BLOCK:#x}-byte block')
                c = bytes(d[q + 4:q + 4 + stored]); q += 4 + stored
                got = c if raw == stored else decode(c, raw)
                if len(got) != raw: raise ValueError(f'{what}: a container chunk decoded to {len(got):#x} bytes, not {raw:#x}')
                parts.append(got)
            out.append(b''.join(parts)); p = q
        return out
    if version not in SCIMITAR_VERSIONS:
        raise ValueError(f'{what}: forge version {version} is not known (known: {sorted(KNOWN_VERSIONS)})')
    types = OODLE
    if version == SCIMITAR_LZO_VERSION:
        decode = lzo1x
        types = LZO
    out = []
    for typ, chunks in blocks(d, off, size, what, version):
        parts = []
        for raw, stored, at in chunks:
            if raw != stored and types is OODLE and not oodle_fits(raw, stored): raise ValueError(f'{what}: a {types[typ]} chunk cannot decode {stored:#x} bytes to {raw:#x}: an Oodle stream needs 2 bytes per {OODLE_BLOCK:#x}-byte block')
            c = bytes(d[at:at + stored])
            got = c if raw == stored else decode(c, raw)
            if len(got) != raw: raise ValueError(f'{what}: a {types[typ]} chunk decoded to {len(got):#x} bytes, not {raw:#x}')
            parts.append(got)
        out.append(b''.join(parts))
    return out


def nvn_shaders(b):
    """The NVN shaders in a decoded Scimitar block: [(offset, control section, code area)] and [(offset, why)] for control sections without their code area. A control magic whose length
    (+0x20) is no control section's (0x760..0x880, shader_split.py ctl_len) is other data and passed over. A code area without a header is taken only for a compute shader kept as a
    record, as the engine's built-in shaders in main are (8 of the 232 in Assassin's Creed The Ezio Collection 1.3, shader_split.py forge_main): the 0x30 bytes before the control
    section give its length twice and the code area's ({u32 control length, u32 code offset, u32 code length, …}), and its thread group (control +0x748) has no zero"""
    out, bad, c = [], [], b.find(CTL_MAGIC)
    while c >= 0:
        if c + 0x708 <= len(b) and 0x760 <= (nctl := struct.unpack_from('<I', b, c + 0x20)[0]) <= 0x880:
            n, k = struct.unpack_from('<I', b, c + 0x704)[0], c + nctl
            if k <= len(b) and k + n <= len(b) and (b[k:k + 4] in (GFX_MAGIC, CS_MAGIC) or headerless_compute(b, c, nctl, n)):
                out.append((c, b[c:k], b[k:k + n])); c = b.find(CTL_MAGIC, k + n); continue
            bad.append((c, f'no code area of {n:#x} bytes right after its {nctl:#x}-byte control section'))
        c = b.find(CTL_MAGIC, c + 4)
    return out, bad


def headerless_compute(b, c, nctl, n):   # nvn_shaders: a compute shader record whose code area has no header
    return n > 0 and c >= RECORD and struct.unpack_from('<3I', b, c - RECORD) == (nctl, nctl, n) and c + 0x754 <= len(b) and all(struct.unpack_from('<3I', b, c + 0x748))
