import subprocess,sys,unittest
from pathlib import Path
from unittest.mock import patch
from contextlib import nullcontext

ROOT=Path(__file__).resolve().parents[2]
INIT=ROOT/'openwrt-iptv/files/etc/init.d/iptvhelper'
sys.path[:0]=[str(ROOT/'iptv-client'),str(ROOT/'openwrt-iptv/files/usr/lib/iptvhelper-app')]
import policy,relay

class RelayUpgradeTests(unittest.TestCase):
    def test_package_defaults_do_not_override_uci_or_stop_live_media(self):
        for action in ('enable','start','disable','stop'):
            result=subprocess.run(['sh','-ec','action=$1; . "$2"; echo dispatch','rc.common',action,str(INIT)],
                                  env={'pkgname':'luci-app-iptvhelper'},capture_output=True,check=True)
            self.assertEqual(result.stdout,b'')

    def test_worker_waits_for_policy_before_starting_relay(self):
        ready=dict(up=True,interface='iptv',device='eth3',time=100)
        with (patch.object(relay,'operation',return_value=nullcontext()),
              patch.object(relay,'MAINTENANCE') as marker,
              patch.object(relay,'instances') as instances,
              patch.object(relay.time,'time',return_value=101),
              patch.object(policy,'read_state',side_effect=[{},ready,ready]),
              patch.object(relay.subprocess,'check_output',return_value=b''),
              patch.object(relay,'available') as available):
            marker.exists.return_value=False
            instances.snapshot.return_value={}
            net=lambda name:{'up':True,'l3_device':'eth3'}
            with self.assertRaises(ConnectionError):relay.reconcile(dict,net)
            instances.remove.assert_called_once_with('relay')
            instances.add.assert_not_called()
            relay.reconcile(dict,net)
            cmd=['/usr/bin/rtp2httpd']+relay.plan({},'eth3')
            instances.add.assert_called_once_with('relay',cmd)
            instances.snapshot.return_value={'relay':{'running':True,'command':cmd}}
            relay.reconcile(dict,net)
            available.assert_called_once_with({})
            instances.add.assert_called_once()
            marker.exists.return_value=True
            self.assertIsNone(relay.reconcile(dict,net))
