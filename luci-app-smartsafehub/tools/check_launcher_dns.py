#!/usr/bin/env python3
"""Query the router from a LAN computer. No public DNS or third-party packages."""
import argparse
import ipaddress
import secrets
import socket
import struct
import sys

DOMAIN = b'\x04apps\x0csmartsafehub\x03com\0'


def skip_name(data, offset):
    while True:
        size = data[offset]
        offset += 1
        if not size:
            return offset
        if size >= 192:
            return offset + 1
        if size > 63:
            raise ValueError('invalid DNS label')
        offset += size


def query(host, port, kind):
    tx = secrets.token_bytes(2)
    question = DOMAIN + struct.pack('!HH', kind, 1)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
        client.settimeout(3)
        client.connect((host, port))
        client.send(tx + struct.pack('!5H', 256, 1, 0, 0, 0) + question)
        data = client.recv(4096)
    ident, flags, count, answers = struct.unpack_from('!2sHHH', data)
    if (ident != tx or not flags & 0x8000 or flags & 0x020f or count != 1
            or data[12:12 + len(question)].lower() != question.lower()):
        raise ValueError(f'invalid, truncated or error response (flags={flags:#x})')
    offset = 12 + len(question)
    records = set()
    for _ in range(answers):
        offset = skip_name(data, offset)
        record, family, _, size = struct.unpack_from('!HHIH', data, offset)
        offset += 10
        if record != kind or family != 1 or kind not in (1, 28):
            raise ValueError(f'unexpected answer type {record}')
        ip = ipaddress.ip_address(data[offset:offset + size])
        if ip.version != (4 if kind == 1 else 6):
            raise ValueError('wrong address family')
        records.add(str(ip))
        offset += size
    return records


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('router', type=ipaddress.IPv4Address)
    parser.add_argument('--port', type=int, default=53)
    parser.add_argument('--lan6', type=ipaddress.IPv6Address, action='append', default=[])
    args = parser.parse_args()
    host = str(args.router)
    failed = False
    for kind, label in [(1, 'A'), (28, 'AAAA'), (64, 'SVCB'), (65, 'HTTPS')]:
        try:
            values = query(host, args.port, kind)
            if kind == 1 and values != {host}:
                raise ValueError(f'expected {host}, received {sorted(values)}')
            if kind == 28 and not values.issubset(set(map(str, args.lan6))):
                raise ValueError(f'check against router LAN addresses with --lan6: {sorted(values)}')
            print('PASS', label, ', '.join(sorted(values)) or 'NODATA')
        except (OSError, ValueError, IndexError, struct.error) as exc:
            print('FAIL', label, exc)
            failed = True
    return int(failed)


if __name__ == '__main__':
    sys.exit(main())
