"""Manage only the assistant-owned procd relay, never the official UCI service."""
import ipaddress,json,re,socket,subprocess,threading,time
from pathlib import Path
from iptv_client.client import atomic_text
import instances
import policy
from task_lifecycle import operation, MAINTENANCE
STATE=Path('/var/lib/iptvhelper-app/relay.json')
PLAYER_PLAYLIST=Path('/etc/iptvhelper-data/media/playlist.m3u')

def plan(config,device):
    if not device or not re.fullmatch(r'[A-Za-z0-9_.:-]{1,15}',device):raise ValueError('Invalid upstream device')
    ip=str(ipaddress.IPv4Address(config.get('relay_listen','0.0.0.0')))
    port=str(config.get('relay_port','5141'))
    if not port.isdigit() or not 1<=int(port)<=65535:raise ValueError('Invalid relay port')
    return ['--noconfig','--listen',ip+':'+port,'--upstream-interface',device,
            '--mcast-rejoin-interval','60',
            '--pid-file','/var/run/iptvhelper-relay.pid','--maxclients','3','--workers','1','--verbose','1',
            '--external-m3u','file://'+PLAYER_PLAYLIST.as_posix(),'--external-m3u-update-interval','120']
def available(config):
    with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as probe:
        probe.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
        probe.bind((config.get('relay_listen','0.0.0.0'),int(config.get('relay_port','5141'))))
def desired(settings,interface):
    config=settings();status=interface(config.get('interface','iptv'));state=policy.read_state()
    device=status.get('l3_device')
    if not status.get('up') or not state.get('up') or state.get('device')!=device or state.get('interface')!=config.get('interface','iptv') or time.time()-state.get('time',0)>20:
        raise ConnectionError('IPTV policy unavailable')
    return config,plan(config,device)
def running():
    return bool(instances.snapshot().get('relay',{}).get('running'))

def reconcile(settings,interface):
    with operation(timeout=1):
        if not instances.ACTIVE.exists() or MAINTENANCE.exists():return
        try:
            config,args=desired(settings,interface)
        except Exception:
            instances.remove('relay')
            raise
        # A pending LuCI edit must not replace a running relay before Apply.
        if subprocess.check_output(['uci','changes','iptvhelper'],timeout=2).strip():return
        command=['/usr/bin/rtp2httpd']+args
        current=instances.snapshot().get('relay',{})
        if not current.get('running') or current.get('command')!=command:
            instances.remove('relay')
            available(config)
            instances.add('relay',command)
        return dict(running=running(),listen=config.get('relay_listen','0.0.0.0'),
                    port=config.get('relay_port','5141'))

def start(settings,interface):
    def worker():
        last_error=None
        while True:
            try:
                result=reconcile(settings,interface)
                if result is not None:
                    atomic_text(STATE,json.dumps(dict(result,checked=time.time())))
                last_error=None
            except Exception as error:
                message=str(error) if isinstance(error,(ValueError,ConnectionError,OSError)) else type(error).__name__
                atomic_text(STATE,json.dumps({'running':False,'error':message,'checked':time.time()}))
                if message!=last_error and not isinstance(error,ConnectionError):
                    print('assistant relay: '+message,flush=True)
                last_error=message
            # Notice hotplug transitions promptly without querying ubus every second.
            was_up=bool(policy.read_state().get('up'))
            for _ in range(10):
                time.sleep(1)
                if bool(policy.read_state().get('up')) != was_up:
                    break
    threading.Thread(target=worker,name='assistant-relay',daemon=True).start()
