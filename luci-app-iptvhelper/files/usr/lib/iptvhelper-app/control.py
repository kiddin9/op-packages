"""Shared entry for rc.common, LuCI and package lifecycle operations."""
import os
import signal
import subprocess
import sys
from pathlib import Path

import instances
import policy
from task_lifecycle import operation, drain, MAINTENANCE

OPTION = 'iptvhelper.main.service_enabled'
RC = Path('/etc/rc.d')


def run(*args):
    return subprocess.check_output(args, text=True, timeout=2).strip()


def enabled():
    # Existing pre-switch installations defaulted to enabled.
    try:
        return run('uci', '-q', 'get', OPTION) != '0'
    except subprocess.CalledProcessError:
        run('uci', '-q', 'get', 'iptvhelper.main')
        return True


def sync_links(value):
    for prefix in ('S19', 'K80'):
        link = RC / (prefix + 'iptvhelper')
        target = '../init.d/iptvhelper'
        if link.is_symlink() and os.readlink(link) == target:
            if not value:
                link.unlink()
        elif value:
            link.symlink_to(target)


def persist(value):
    if run('uci', 'changes', 'iptvhelper'):
        raise RuntimeError('Save pending IPTVHelper changes first')
    if enabled() != value:
        run('uci', 'set', OPTION + ('=1' if value else '=0'))
        run('uci', 'commit', 'iptvhelper')
    sync_links(value)


def start():
    if instances.ACTIVE.exists() and instances.running():
        return
    policy.apply(initial=True)
    instances.ACTIVE.touch(mode=0o600)
    try:
        items = instances.snapshot()
        for name, args in [('policy', ['policy.py', '--watch']), ('app', ['app.py', 'daemon'])]:
            if not items.get(name, {}).get('running'):
                instances.add(name, ['/usr/bin/python3', instances.BASE + args[0], args[1]])
            instances.wait(lambda: instances.snapshot().get(name, {}).get('running'))
    except Exception:
        stop()
        raise


def stop():
    instances.ACTIVE.unlink(missing_ok=True)
    instances.remove()
    with drain(timeout=3):
        policy.remove_owned()
    from app import recover_execution
    recover_execution()


def dispatch(action):
    if action in ('running', 'status'):
        ok = instances.running()
        if action == 'status':
            print('running' if ok else 'inactive')
        return 0 if ok else 3
    with operation(timeout=4):
        if MAINTENANCE.exists():
            raise RuntimeError('Package maintenance is in progress')
        if action in ('sync', 'boot'):
            value = enabled()
            sync_links(value)
            if action == 'boot' and value:
                start()
        elif action in ('enable', 'disable'):
            persist(action == 'enable')
        elif action == 'start':
            start()
        elif action == 'stop':
            stop()
        elif action == 'restart':
            stop()
            start()
        elif action == 'reload':
            if instances.ACTIVE.exists():
                instances.remove('app')
                start()
        else:
            raise ValueError('Unknown service action')
    return 0


def change(value):
    with operation():
        if MAINTENANCE.exists():
            raise RuntimeError('Package maintenance is in progress')
        persist(value)
        if value:
            start()
        else:
            stop()
        return {'service_enabled': value}


if __name__ == '__main__':
    os.umask(0o077)
    # RouterHA kills a stop command at 10 s. Abort before that boundary.
    if sys.argv[1] == 'stop':
        def deadline(*_):
            raise TimeoutError('IPTVHelper stop exceeded 8 seconds')
        signal.signal(signal.SIGALRM, deadline)
        signal.alarm(8)
    sys.exit(dispatch(sys.argv[1]))
