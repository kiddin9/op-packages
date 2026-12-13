#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Targeted regression guard for volatile procfs text reads (not a shell parser)."""
from pathlib import Path
import re
import sys

sys.dont_write_bytecode = True
from check_openwrt_commands import router_scripts

ROOT = Path(__file__).resolve().parents[1]
# Numeric, self and variable PID paths, including a configurable proc root.
PID_FIELD = re.compile(r'/(?:cmdline|comm|environ|stat|status|statm|wchan|io|maps)(?=[\s"\'\);|]|$)')
PID_ROOT = re.compile(r'/proc/|\$(?:\{?PROC_ROOT\}?)/|\$\{?pid\}?/', re.I)
READER = re.compile(r'\b(?:cat|tr|awk|sed|head|tail|cut|grep|read|dd|hexdump)\s')
ASSIGN = re.compile(r'^\s*(?:local\s+|readonly\s+|export\s+)?([A-Za-z_]\w*)=')


def violations(source):
    # Join shell continuation lines. Comments are not command sites.
    lines = []
    pending = ''
    for number, raw in enumerate(source.splitlines(), 1):
        if not pending:
            start = number
        if raw.lstrip().startswith('#'):
            continue
        pending += raw.rstrip('\\')
        if raw.endswith('\\'):
            continue
        lines.append((start, pending))
        pending = ''
    if pending:
        lines.append((start, pending))

    proc_vars, pid_vars = set(), set()
    # Recognize ordinary assignments/aliases, including environment defaults.
    # This is deliberately conservative; arbitrary shell indirection is not parsed.
    def references(line, names):
        return any(re.search(r'\$(?:\{' + name + r'(?:\}|:)|' + name + r'\b)', line) for name in names)

    for _ in range(len(lines) + 1):
        before = (len(proc_vars), len(pid_vars))
        for _, line in lines:
            match = ASSIGN.match(line)
            if not match or '$(' in line:
                continue
            name = match[1]
            if '/proc' in line or references(line, proc_vars):
                proc_vars.add(name)
            if (PID_FIELD.search(line) and (PID_ROOT.search(line) or references(line, proc_vars))) or references(line, pid_vars):
                pid_vars.add(name)
        if before == (len(proc_vars), len(pid_vars)):
            break

    for number, line in lines:
        if not READER.search(line) and "ssh_read_complete " not in line:
            continue
        pid_read = (PID_FIELD.search(line) and (PID_ROOT.search(line) or references(line, proc_vars))) or references(line, pid_vars)
        proc_read = '/proc/' in line or references(line, proc_vars) or pid_read
        if not proc_read:
            continue
        if pid_read and not re.search(r'\$\(ssh_read_complete\s', line):
            yield number, 'PID text read must use ssh_read_complete and check its status'
        elif pid_read and not (re.search(r'\b(?:if|elif)\s+!?\s*\w+=\$?"?\$\(', line) or re.search(r'\)"?\s*\|\|\s*(?:return|continue|exit|\w+=)', line)):
            yield number, 'PID text read result needs an explicit failure branch'
        if re.search(r'\|\|\s*(?:true|:)(?:[\s);]|$)', line) and '$(' in line and 'ssh_read_complete' not in line:
            yield number, 'proc read must not retain partial stdout via || true or || :'
        if re.search(r'\b(?:tr|cat|sed)\s.*(?<!\|)\|(?!\|)\s*(?:grep|head|awk)\b', line):
            yield number, 'proc producer failure must not be masked by the last pipeline command'


def self_test():
    unsafe = [
        '''cmdline="$(tr '\\000' ' ' < "$PROC_ROOT/$pid/cmdline")"''',
        '''[ -r "/proc/$pid/status" ] && cat "/proc/$pid/status"''',
        '''file="/proc/${pid}/comm"\ncopy="$file"\nvalue="$(cat "$copy")"''',
        '''value="$(ssh_read_complete "/proc/$pid/cmdline" cat)"''',
        '''MEM="${TEST:-/proc/meminfo}"\nvalue="$(awk 'NR==1' "$MEM" 2>/dev/null || true)"''',
        '''tr '\\000' '\\n' < /proc/device-tree/compatible | grep -qx model''',
        '''cmdline="$(tr '\\000' ' ' \\\n < "$PROC_ROOT/$pid/cmdline")"''',
    ]
    safe = [
        '''if ! cmdline="$(ssh_read_complete "$PROC_ROOT/$pid/cmdline" tr '\\000' ' ')"; then\n continue\nfi''',
        '''value="$(ssh_read_complete "/proc/$pid/status" cat)" || return 1''',
        '''MEM="${TEST:-/proc/meminfo}"\nvalue="$(awk 'NR==1' "$MEM" 2>/dev/null)" || return 1''',
        '''compatible="$(tr '\\000' '\\n' < /proc/device-tree/compatible)" || return 1\nprintf '%s\\n' "$compatible" | grep -x model >/dev/null''',
        '''# cat /proc/$pid/status\npidof uhttpd 2>/dev/null || true''',
    ]
    for fixture in unsafe:
        assert list(violations(fixture)), f'unsafe fixture escaped: {fixture}'
    for fixture in safe:
        assert not list(violations(fixture)), f'safe fixture rejected: {fixture}'


def main():
    self_test()
    scripts = router_scripts(ROOT)
    failures = []
    for path in scripts:
        for number, reason in violations(path.read_text(encoding='utf-8')):
            failures.append(f'{path.relative_to(ROOT)}:{number}: {reason}')
    if failures:
        print('\n'.join(failures), file=sys.stderr)
        return 1
    print(f'PASS: proc read safety audit ({len(scripts)} shell files; 12 detector fixtures)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
