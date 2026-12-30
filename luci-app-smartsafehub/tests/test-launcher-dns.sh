#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
cd "$(dirname "$0")/.."
python3 - <<'PYTHON'
"""Exercise the LAN DNS checker against a loopback fixture, never public DNS."""
from pathlib import Path
import socket
import struct
import subprocess
import sys
import unittest


class LauncherDns(unittest.TestCase):
    def probe(self, bad_type=None):
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as server:
            server.bind(('127.0.0.1', 0))
            server.settimeout(5)
            script = Path.cwd() / 'tools/check_launcher_dns.py'
            with subprocess.Popen(
                [sys.executable, str(script), '127.0.0.1', '--port', str(server.getsockname()[1]),
                 '--lan6', 'fd00::1'], stdout=subprocess.PIPE, text=True
            ) as process:
                for kind in (1, 28, 64, 65):
                    request, client = server.recvfrom(512)
                    self.assertEqual(request[12:-4], b'\x04apps\x0csmartsafehub\x03com\0')
                    self.assertEqual(struct.unpack('!HH', request[-4:]), (kind, 1))
                    answer = {1: socket.inet_aton('127.0.0.1'),
                              28: socket.inet_pton(socket.AF_INET6, 'fd00::1')}.get(kind)
                    if kind == bad_type:
                        answer = {1: socket.inet_aton('192.0.2.1'),
                                  28: socket.inet_pton(socket.AF_INET6, '2001:db8::1')}.get(kind, b'\x00\x01\x00')
                    header = request[:2] + struct.pack('!5H', 0x8180, 1, int(bool(answer)), 0, 0)
                    data = header + request[12:]
                    if answer:
                        data += struct.pack('!HHHIH', 0xc00c, kind, 1, 0, len(answer)) + answer
                    server.sendto(data, client)
                output, _ = process.communicate(timeout=5)
                self.assertEqual(process.returncode, int(bool(bad_type)), output)
                self.assertEqual(output.count('FAIL'), int(bool(bad_type)), output)

    def test_local_and_foreign_answers(self):
        for bad_type in (None, 1, 28, 64, 65):
            with self.subTest(bad_type=bad_type):
                self.probe(bad_type)


if __name__ == '__main__':
    unittest.main()
PYTHON
