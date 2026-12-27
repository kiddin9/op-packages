"""Exercise the init entry point before rc.common submits service state to procd."""
import subprocess
import sys
import unittest
from pathlib import Path
from unittest.mock import call, patch


ROOT = Path(__file__).resolve().parents[2]
INIT = ROOT / 'openwrt-iptv/files/etc/init.d/iptvhelper-relay'
sys.path[:0] = [str(ROOT / 'iptv-client'), str(ROOT / 'openwrt-iptv/files/usr/lib/iptvhelper-app')]
import policy
import relay


class RelayUpgradeTests(unittest.TestCase):
    def dispatch(self, action, upgrade=''):
        # Model rc.common sourcing the init script before opening a service.
        # Submitting even an empty service could replace a live relay.
        return subprocess.run(
            ['sh', '-ec', 'action=$1; . "$2"; echo "dispatch $action"', 'rc.common',
             action, str(INIT)],
            env={'PKG_UPGRADE': upgrade}, capture_output=True, text=True, check=True)

    def test_upgrade_auto_start_does_not_touch_procd(self):
        result = self.dispatch('start', '1')
        self.assertEqual((result.stdout, result.stderr), ('', ''))

    def test_normal_starts_and_other_actions_still_dispatch(self):
        for action, upgrade in [('start', ''), ('start', '0'), ('stop', '1'),
                                ('running', '1'), ('disable', '1'), ('restart', '')]:
            with self.subTest(action=action, upgrade=upgrade):
                self.assertEqual(self.dispatch(action, upgrade).stdout.splitlines(), [f"dispatch {action}"])

    def test_worker_waits_for_policy_before_starting_relay(self):
        # Execute two polling cycles synchronously without contacting procd.
        ready = dict(up=True, interface='iptv', device='eth3', time=100)
        with (patch.object(relay.threading, 'Thread') as thread,
              patch.object(relay.time, 'time', return_value=101),
              patch.object(relay.time, 'sleep', side_effect=[None, StopIteration]),
              patch.object(policy, 'read_state', side_effect=[{}, ready]),
              patch.object(relay, 'running', side_effect=[False, True]),
              patch.object(relay, 'available') as available,
              patch.object(relay, 'run', return_value='') as run,
              patch.object(relay.subprocess, 'run') as stop,
              patch.object(relay, 'atomic_text'),
              patch('builtins.print')):
            relay.start(dict, lambda name: {'up': True, 'l3_device': 'eth3'})
            with self.assertRaises(StopIteration):
                thread.call_args.kwargs['target']()
            stop.assert_called_once()
            available.assert_called_once_with({})
            check = call('uci', 'changes', 'iptvhelper')
            self.assertEqual(run.call_args_list, [
                check, check, call(relay.SERVICE, 'stop'), call(relay.SERVICE, 'start')])
