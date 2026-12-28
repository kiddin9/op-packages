"""Named procd instances. Use add, never set: a relay update must not replace its siblings."""
import json
import subprocess
import time
from pathlib import Path

NAME = 'iptvhelper'
ACTIVE = Path('/var/run/iptvhelper-active')
BASE = '/usr/lib/iptvhelper-app/'


def call(method, **params):
    result = subprocess.check_output(
        ['ubus', '-t', '2', 'call', 'service', method, json.dumps(params)],
        text=True, timeout=2.5)
    return json.loads(result or '{}')


def snapshot(name=NAME):
    return call('list', name=name).get(name, {}).get('instances', {})


def running():
    items = snapshot()
    return all(items.get(k, {}).get('running') for k in ('policy', 'app'))


def add(instance, command):
    spec = dict(command=command, respawn=['3600', '5', '5'], term_timeout=2, stderr=True)
    if instance == 'relay':
        # rtp2httpd manages its own pidfile. procd already tracks its foreground PID.
        spec['stdout'] = True
    trigger = ['config.change', ['if', ['eq', 'package', NAME],
               ['run_script', '/etc/init.d/iptvhelper', 'reload']], 1000]
    call('add', name=NAME, instances={instance: spec}, triggers=[trigger])


def wait(predicate, timeout=3):
    deadline = time.monotonic() + timeout
    while not predicate():
        if time.monotonic() >= deadline:
            raise RuntimeError('Timed out waiting for IPTVHelper processes')
        time.sleep(0.1)


def remove(instance=None, name=NAME):
    items = snapshot(name)
    selected = {key: item for key, item in items.items() if instance is None or key == instance}
    if not selected:
        return
    pids = [Path('/proc') / str(item['pid']) for item in selected.values() if item.get('pid')]
    call('delete', name=name, **({'instance': instance} if instance else {}))
    # service delete may return before the children have actually exited.
    wait(lambda: not any(p.exists() for p in pids) and not selected.keys() & snapshot(name).keys())
