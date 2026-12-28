import sys,unittest,subprocess,tempfile
from pathlib import Path
from contextlib import nullcontext
from unittest.mock import patch,call
root=Path(__file__).resolve().parents[2]
sys.path[:0]=[str(root/'iptv-client'),str(root/'openwrt-iptv/files/usr/lib/iptvhelper-app')]
import control,policy,app

class Tests(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch.object(control,'operation',side_effect=lambda **kw:nullcontext()))
        self.enterContext(patch.object(control,'MAINTENANCE')).exists.return_value=False
        self.run=self.enterContext(patch.object(control,'run',side_effect=lambda *args:'0' if 'get' in args else ''))
        self.instances=self.enterContext(patch.object(control,'instances'))
        self.instances.ACTIVE.exists.return_value=False
        self.instances.snapshot.return_value={}
        self.instances.BASE='/usr/lib/iptvhelper-app/'
        self.rc=Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(control,'RC',self.rc))
        self.apply=self.enterContext(patch.object(policy,'apply'))
        self.remove=self.enterContext(patch.object(policy,'remove_owned'))
        self.recover=self.enterContext(patch.object(app,'recover_execution'))
        self.drain=self.enterContext(patch.object(control,'drain',return_value=nullcontext()))

    def test_failed_start_never_reports_success_or_starts_app(self):
        self.instances.wait.side_effect=RuntimeError('not running')
        with self.assertRaises(RuntimeError):control.start()
        self.assertEqual([c.args[0] for c in self.instances.add.call_args_list],['policy'])
        self.instances.remove.assert_called_once_with()

    def test_failed_drain_does_not_remove_routes_or_recover(self):
        self.drain.side_effect=RuntimeError('busy')
        with self.assertRaises(RuntimeError):control.change(False)
        self.remove.assert_not_called()
        self.recover.assert_not_called()

    def test_command_timeout_propagates(self):
        self.run.side_effect=subprocess.TimeoutExpired('service',5)
        with self.assertRaises(subprocess.TimeoutExpired):control.change(True)

    def test_successful_enable_checks_both_services(self):
        self.run.side_effect=['','0','','']
        self.assertEqual(control.change(True),{'service_enabled':True})
        self.assertEqual([c.args[0] for c in self.instances.add.call_args_list],['policy','app'])
        self.assertEqual(self.instances.wait.call_count,2)
        self.apply.assert_called_once_with(initial=True)
        self.assertTrue((self.rc/'S19iptvhelper').is_symlink())
        self.assertTrue((self.rc/'K80iptvhelper').is_symlink())
        self.assertIn(call('uci','commit','iptvhelper'),self.run.call_args_list)

    def test_disabled_boot_and_stale_links(self):
        control.sync_links(True)
        control.dispatch('boot')
        self.assertFalse(list(self.rc.iterdir()))
        self.instances.add.assert_not_called()
        self.apply.assert_not_called()

    def test_start_stop_leave_boot_preference_untouched(self):
        control.dispatch('start')
        self.instances.ACTIVE.exists.return_value=True
        self.instances.running.return_value=True
        control.dispatch('start')
        self.assertEqual(self.instances.add.call_count,2)
        control.dispatch('stop')
        self.instances.ACTIVE.unlink.assert_called_once()
        self.run.assert_not_called()

    def test_unchanged_enable_repairs_links_without_commit_or_start(self):
        self.run.side_effect=lambda *args:'1' if 'get' in args else ''
        control.dispatch('enable')
        control.dispatch('enable')
        self.assertEqual(self.run.call_args_list,[call('uci','changes','iptvhelper'),call('uci','-q','get',control.OPTION)]*2)
        self.assertEqual(len(list(self.rc.iterdir())),2)
        self.instances.add.assert_not_called()
