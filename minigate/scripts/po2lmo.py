#!/usr/bin/env python3
"""Convert a .po catalog to LuCI's .lmo format.

Reimplements the logic of luci-base src/po2lmo.c so release tarballs and
the ipk build do not depend on a host po2lmo binary. Verified byte-for-byte
against the reference implementation in tests.
"""
import re
import struct
import sys

MASK = 0xFFFFFFFF


def signed_char(byte):
    return byte - 256 if byte >= 128 else byte


def u16le(data, pos):
    return data[pos] | (data[pos + 1] << 8)


def sfh_hash(data, init):
    """Paul Hsieh's hash as implemented in luci-base src/lib/lmo.c."""
    if len(data) <= 0:
        return 0
    hash_ = init & MASK
    rem = len(data) & 3
    length = len(data) >> 2
    pos = 0
    for _ in range(length):
        hash_ = (hash_ + u16le(data, pos)) & MASK
        tmp = ((u16le(data, pos + 2) << 11) & MASK) ^ hash_
        hash_ = ((hash_ << 16) & MASK) ^ tmp
        pos += 4
        hash_ = (hash_ + (hash_ >> 11)) & MASK
    if rem == 3:
        hash_ = (hash_ + u16le(data, pos)) & MASK
        hash_ ^= (hash_ << 16) & MASK
        hash_ ^= ((signed_char(data[pos + 2]) << 18) & MASK)
        hash_ = (hash_ + (hash_ >> 11)) & MASK
    elif rem == 2:
        hash_ = (hash_ + u16le(data, pos)) & MASK
        hash_ ^= (hash_ << 11) & MASK
        hash_ = (hash_ + (hash_ >> 17)) & MASK
    elif rem == 1:
        hash_ = (hash_ + signed_char(data[pos])) & MASK
        hash_ ^= (hash_ << 10) & MASK
        hash_ = (hash_ + (hash_ >> 1)) & MASK
    hash_ ^= (hash_ << 3) & MASK
    hash_ = (hash_ + (hash_ >> 5)) & MASK
    hash_ ^= (hash_ << 4) & MASK
    hash_ = (hash_ + (hash_ >> 17)) & MASK
    hash_ ^= (hash_ << 25) & MASK
    hash_ = (hash_ + (hash_ >> 6)) & MASK
    return hash_ & MASK


def decode_po_string(text):
    """po2lmo.c only folds \\" and \\\\; other escapes stay literal."""
    return text.replace('\\"', '"').replace('\\\\', '\\')


def po_string_token(line):
    match = re.match(r'^\s*"((?:\\.|[^"\\])*)"\s*$', line)
    return match.group(1) if match else None


def parse_entries(source):
    """Parse single- or multi-line msgid/msgstr pairs like po2lmo.c does."""
    entries = []
    header = None
    msgid = msgstr = None
    field = None
    for line in source.splitlines():
        if line.startswith('msgid "'):
            if msgid is not None and msgstr is not None:
                if msgid:
                    entries.append((msgid, msgstr))
                elif header is None:
                    header = msgstr
            msgid, msgstr, field = '', None, 'id'
            token = po_string_token(line[6:])
            if token is not None:
                msgid += decode_po_string(token)
        elif line.startswith('msgstr "'):
            msgstr, field = '', 'str'
            token = po_string_token(line[7:])
            if token is not None:
                msgstr += decode_po_string(token)
        elif line.startswith('"') and field:
            token = po_string_token(line)
            if token is not None:
                if field == 'id':
                    msgid += decode_po_string(token)
                else:
                    msgstr += decode_po_string(token)
    if msgid is not None and msgstr is not None:
        if msgid:
            entries.append((msgid, msgstr))
        elif header is None:
            header = msgstr
    return header, entries


def build(source):
    header, entries = parse_entries(source)
    data = bytearray()
    index = []

    def emit(content, key_id, val_id):
        raw = content if isinstance(content, bytes) else content.encode('utf-8')
        index.append((key_id, val_id, len(data), len(raw)))
        data.extend(raw)
        data.extend(b'\0' * ((4 - len(raw) % 4) % 4))

    if header:
        # po2lmo.c scans the undecoded \\n sequences of the header line by line
        for line in re.split(r'\\n', header):
            if line[:14] == 'Plural-Forms: ':
                emit(line[14:], 0, 0)
                break

    for msgid, msgstr in entries:
        if not msgstr:
            continue
        key = msgid.encode('utf-8')
        val = msgstr.encode('utf-8')
        key_id = sfh_hash(key, len(key))
        val_id = sfh_hash(val, len(val))
        if key_id == val_id:
            continue
        emit(val, key_id, 1)

    index.sort(key=lambda entry: entry[0])
    out = bytes(data)
    for key_id, val_id, offset, length in index:
        out += struct.pack('>IIII', key_id, val_id, offset, length)
    out += struct.pack('>I', len(data))
    return out


def main(argv):
    if len(argv) != 3:
        sys.stderr.write('Usage: %s input.po output.lmo\n' % argv[0])
        return 1
    with open(argv[1], 'r', encoding='utf-8') as handle:
        result = build(handle.read())
    with open(argv[2], 'wb') as handle:
        handle.write(result)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
