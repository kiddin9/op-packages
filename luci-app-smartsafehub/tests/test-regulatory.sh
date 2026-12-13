#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
python3 - "$ROOT_DIR" <<'PYTHON'
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(sys.argv[1]) / "root"
helper = root / "usr/libexec/smartsafehub-regulatory-apply"
init = root / "etc/init.d/smartsafehub-regulatory"
defaults = root / "etc/uci-defaults/96-smartsafehub-regulatory"
for path in (helper, init, defaults):
    assert os.access(path, os.X_OK), path
    subprocess.run(["sh", "-n", str(path)], check=True)
    assert "# SMARTSAFEHUB_REGULATORY_PACKAGE_CONTRACT=1" in path.read_text()
assert "START=15" in init.read_text().splitlines()
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    policy = tmp / "regulatory.json"
    identity = tmp / "firmware.json"
    state = tmp / "state.json"
    log = tmp / "calls"
    def executable(name, source):
        path = tmp / name
        path.write_text(source)
        path.chmod(0o755)
        return path
    executable("jsonfilter", """#!/usr/bin/env python3
import json, sys
try:
    value = json.load(open(sys.argv[2]))[sys.argv[4][2:]]
    print(value)
except (OSError, ValueError, KeyError):
    sys.exit(1)
""")
    executable("uci", """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
path = Path(os.environ['TEST_STATE'])
s = json.loads(path.read_text())
args = sys.argv[2:]
with open(os.environ['TEST_LOG'], 'a') as log:
    log.write(' '.join(args)+'\\n')
if args[0] == 'show':
    print('\\n'.join(k+'='+v for k,v in s.items()))
elif args[0] == 'changes':
    print(os.environ.get('TEST_PENDING', ''))
elif args[0] == 'get':
    if args[1] not in s: sys.exit(1)
    print(s[args[1]])
elif args[0] == 'set':
    k,v = args[1].split('=',1); s[k]=v
elif args[0] == 'delete':
    del s[args[1]]
elif args[0] == 'commit' and os.environ.get('TEST_COMMIT_FAIL'):
    sys.exit(1)
elif args[0] == 'revert':
    s = json.loads(os.environ['TEST_ORIGINAL'])
elif args[0] != 'commit':
    sys.exit(1)
path.write_text(json.dumps(s))
""")
    executable("logger", '#!/bin/sh\nprintf "%s\\n" "$*" >> "$TEST_LOG"\n')
    wifi = executable("wifi", '#!/bin/sh\nprintf "wifi %s\\n" "$*" >> "$TEST_LOG"\nexit "${TEST_RELOAD_FAIL:-0}"\n')
    apply = executable("apply", helper.read_text().replace('/rom/usr/share/smartsafehub/regulatory.json', str(policy)).replace('/rom/usr/share/smartsafehub/firmware.json', str(identity)).replace('/sbin/wifi', str(wifi)))
    boot = executable("boot", init.read_text().replace('/usr/libexec/smartsafehub-regulatory-apply', str(apply)))
    enable = executable("enable", '#!/bin/sh\nprintf "service %s\\n" "$*" >> "$TEST_LOG"\n')
    first = executable("defaults", defaults.read_text().replace('/etc/init.d/smartsafehub-regulatory', str(enable)))
    env = {**os.environ, 'PATH': f'{tmp}:{os.environ["PATH"]}', 'TEST_STATE': str(state), 'TEST_LOG': str(log)}
    original = {'wireless.radio0': 'wifi-device', 'wireless.radio0.country': 'US', 'wireless.radio0.channel': '36', 'wireless.radio0.txpower': '17', 'wireless.radio0.disabled': '1', 'wireless.radio1': 'wifi-device', 'wireless.radio1.country': 'KR', 'wireless.radio1.channel': '1', 'wireless.default_radio0': 'wifi-iface', 'wireless.default_radio0.ssid': 'keep', 'wireless.default_radio0.key': 'secret', 'wireless.guest': 'wifi-iface', 'wireless.guest.ssid': 'guest'}
    expected = {**original, 'wireless.radio0.country': 'KR', 'wireless.radio0.channel': 'auto'}
    del expected['wireless.radio0.txpower']
    def run(command, config=original, **overrides):
        state.write_text(json.dumps(config)); log.write_text('')
        result = subprocess.run(command, env={**env, 'TEST_ORIGINAL': json.dumps(config), **overrides}, capture_output=True, text=True, timeout=15)
        return result.returncode, json.loads(state.read_text()), log.read_text().splitlines()
    def write_policy(country='KR', region=None, schema=1, identity_region=None):
        policy.write_text(json.dumps({'schema':schema, 'region':region or country, 'country':country}))
        identity.write_text(json.dumps({'region':identity_region or country}))
    boot_cmd = ['sh', '-c', '. "$1"; boot', 'test', str(boot)]
    start_cmd = ['sh', '-c', '. "$1"; start', 'test', str(boot)]
    write_policy()
    assert run(['sh', str(first)]) == (0, original, ['service enable'])
    assert run(start_cmd) == (0, original, [])
    rc, actual, calls = run(boot_cmd)
    assert rc == 0 and actual == expected and calls.count('commit wireless') == 1 and 'wifi reload' not in calls
    rc, actual, calls = run(boot_cmd, expected)
    assert rc == 0 and actual == expected and not any(c.startswith(('set ', 'delete ', 'commit ', 'wifi ')) for c in calls)
    rc, actual, calls = run([str(apply), '--reload'])
    assert rc == 10 and actual == expected and calls.count('wifi reload') == 1
    rc, actual, calls = run([str(apply), '--reload'], expected)
    assert rc == 0 and actual == expected and 'wifi reload' not in calls
    rc, actual, calls = run([str(apply), '--reload'], TEST_RELOAD_FAIL='1')
    assert rc == 11 and actual == expected and calls.count('wifi reload') == 1
    rc, actual, calls = run([str(apply), '--reload'], TEST_COMMIT_FAIL='1')
    assert rc == 1 and actual == original and 'revert wireless' in calls and 'wifi reload' not in calls
    rc, actual, calls = run(boot_cmd, TEST_PENDING='wireless.radio0.ssid=other')
    assert rc != 0 and actual == original and not any(c.startswith(('set ', 'commit ', 'revert ')) for c in calls)
    policy.unlink(); identity.write_text('{}')
    assert run(boot_cmd) == (0, original, [])
    rc, actual, calls = run([str(apply), '--reload'])
    assert rc != 0 and actual == original and not calls
    identity.write_text('{"region":"KR"}')
    rc, actual, calls = run(boot_cmd)
    assert rc != 0 and actual == original and any('Unable to apply' in c for c in calls)
    for kwargs in ({'schema':2}, {'region':'JP'}, {'country':'US'}, {'identity_region':'JP'}):
        write_policy(**kwargs)
        rc, actual, calls = run(boot_cmd)
        assert rc != 0 and actual == original and 'commit wireless' not in calls
    write_policy('JP')
    rc, actual, calls = run(boot_cmd)
    assert rc == 0 and actual['wireless.radio0.country'] == actual['wireless.radio1.country'] == 'JP'
    write_policy()
    missing = original.copy(); del missing['wireless.radio0.country']
    rc, actual, calls = run(boot_cmd, missing)
    assert rc == 0 and actual == expected
    rc, actual, calls = run(boot_cmd, {})
    assert rc != 0 and actual == {} and 'commit wireless' not in calls
PYTHON
printf 'PASS: regulatory boot, legacy, package install and RPC helper contract\n'
