#!/usr/bin/env python3
# Commit script for "service zerotier" and "interfaces zerotier".
# Reconciles zerotier-one with the whole VyOS config each time it runs,
# so running it more than once per commit is harmless.
import json
import os
import subprocess
import sys
import time

from vyos.config import Config
from vyos.ifconfig import Interface

ZT = '/usr/sbin/zerotier-cli'
HOME = '/var/lib/zerotier-one'
STATE = '/config/user-data/zerotier/state.json'


class ConfigError(Exception):
    pass


def run(*args, check=True):
    r = subprocess.run(args, capture_output=True, text=True)
    if check and r.returncode != 0:
        raise ConfigError(f'{" ".join(args)} failed: {r.stdout.strip()} {r.stderr.strip()}')
    return r.stdout


def zt(*args):
    return run(ZT, *args)


def wait_daemon(timeout=30):
    run('systemctl', 'start', 'zerotier-one', check=False)
    end = time.time() + timeout
    while time.time() < end:
        if subprocess.run([ZT, 'info'], capture_output=True).returncode == 0:
            return
        time.sleep(1)
    raise ConfigError('zerotier-one is not responding')


def get_config():
    c = Config()
    svc = None
    base = ['service', 'zerotier']
    if c.exists(base):
        svc = {
            'fallback': not c.exists(base + ['disable-tcp-fallback-relay']),
            'secondary_on': not c.exists(base + ['disable-secondary-port']),
            'port_mapping': not c.exists(base + ['disable-port-mapping']),
            'metrics': not c.exists(base + ['disable-metrics']),
            'bind': c.return_values(base + ['bind']) or [],
            'exclude_prefix': c.return_values(base + ['exclude-interface-prefix']) or [],
            'ports': {k: c.return_value(base + ['port', k])
                      for k in ('primary', 'secondary', 'tertiary')},
            'physical': {},
            'peer': {},
        }
        for net in c.list_nodes(base + ['physical']) or []:
            b = base + ['physical', net]
            svc['physical'][net] = {
                'exclude': c.exists(b + ['exclude']),
                'trusted_path_id': c.return_value(b + ['trusted-path-id']),
                'mtu': c.return_value(b + ['mtu']),
            }
        for node in c.list_nodes(base + ['peer']) or []:
            b = base + ['peer', node]
            svc['peer'][node.lower()] = {
                'endpoint': c.return_values(b + ['endpoint']) or [],
                'exclude_network': c.return_values(b + ['exclude-network']) or [],
            }
    ifaces = {}
    base = ['interfaces', 'zerotier']
    if c.exists(base):
        for ifn in c.list_nodes(base):
            b = base + [ifn]
            ifaces[ifn] = {
                'nwid': (c.return_value(b + ['network-id']) or '').lower(),
                'address': c.return_values(b + ['address']) or [],
                'description': c.return_value(b + ['description']) or '',
                'disable': c.exists(b + ['disable']),
                'mss': c.return_value(b + ['ip', 'adjust-mss']),
                'mtu': c.return_value(b + ['mtu']),
                'allow': {k: c.exists(b + [k]) for k in
                          ('allow-managed', 'allow-global', 'allow-default', 'allow-dns')},
            }
    return svc, ifaces


def verify(svc, ifaces):
    if svc:
        used = {}
        for k, v in svc['ports'].items():
            if v is not None and int(v) != 0:
                if v in used:
                    raise ConfigError(f'service zerotier port: {used[v]} and {k} '
                                      f'both use port {v}')
                used[v] = k
        for net, ph in svc['physical'].items():
            if not (ph['exclude'] or ph['trusted_path_id'] or ph['mtu']):
                raise ConfigError(f'service zerotier physical {net}: nothing configured')
        for node, pe in svc['peer'].items():
            if not (pe['endpoint'] or pe['exclude_network']):
                raise ConfigError(f'service zerotier peer {node}: nothing configured')
    seen = {}
    for ifn, i in ifaces.items():
        if not i['nwid']:
            raise ConfigError(f'interfaces zerotier {ifn}: network-id must be set')
        if i['nwid'] in seen:
            raise ConfigError(f'network-id {i["nwid"]} is used by both '
                              f'{seen[i["nwid"]]} and {ifn}')
        seen[i['nwid']] = ifn


def load_state():
    try:
        with open(STATE) as f:
            return json.load(f)
    except (FileNotFoundError, ValueError):
        return {}


def save_state(state):
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    with open(STATE, 'w') as f:
        json.dump(state, f, indent=1)


MANAGED_SETTINGS = ('primaryPort', 'secondaryPort', 'tertiaryPort', 'allowSecondaryPort',
                    'portMappingEnabled', 'allowTcpFallbackRelay', 'bind',
                    'interfacePrefixBlacklist', 'enableMetrics')


def apply_service(svc, state):
    """Write the managed parts of local.conf; restart zerotier-one if changed.

    Never managed by VyOS: only allowManagementFrom is removed (the local
    API stays on 127.0.0.1 so the VyOS config is the only way to change it).
    """
    path = f'{HOME}/local.conf'
    try:
        with open(path) as f:
            conf = json.load(f)
    except (FileNotFoundError, ValueError):
        conf = {}
    before = json.dumps(conf, sort_keys=True)
    s = conf.setdefault('settings', {})
    s.pop('allowManagementFrom', None)

    if svc is not None or state.get('service'):
        for k in MANAGED_SETTINGS:
            s.pop(k, None)
        conf.pop('physical', None)
        conf.pop('virtual', None)
    if svc:
        for key, name in (('primaryPort', 'primary'), ('secondaryPort', 'secondary'),
                          ('tertiaryPort', 'tertiary')):
            if svc['ports'][name] is not None:
                s[key] = int(svc['ports'][name])
        if not svc['secondary_on']:
            s['allowSecondaryPort'] = False
        if not svc['port_mapping']:
            s['portMappingEnabled'] = False
        if not svc['fallback']:
            s['allowTcpFallbackRelay'] = False
        if not svc['metrics']:
            s['enableMetrics'] = False
        if svc['bind']:
            s['bind'] = svc['bind']
        if svc['exclude_prefix']:
            s['interfacePrefixBlacklist'] = svc['exclude_prefix']
        physical = {}
        for net, ph in svc['physical'].items():
            d = {}
            if ph['exclude']:
                d['blacklist'] = True
            if ph['trusted_path_id']:
                d['trustedPathId'] = int(ph['trusted_path_id'])
            if ph['mtu']:
                d['mtu'] = int(ph['mtu'])
            physical[net] = d
        if physical:
            conf['physical'] = physical
        virtual = {}
        for node, pe in svc['peer'].items():
            d = {}
            if pe['endpoint']:
                d['try'] = pe['endpoint']
            if pe['exclude_network']:
                d['blacklist'] = pe['exclude_network']
            virtual[node] = d
        if virtual:
            conf['virtual'] = virtual
    state['service'] = svc is not None

    if json.dumps(conf, sort_keys=True) == before:
        return
    with open(path, 'w') as f:
        json.dump(conf, f, indent=4)
    print('zerotier: local.conf changed, restarting zerotier-one')
    run('systemctl', 'restart', 'zerotier-one')
    time.sleep(2)
    wait_daemon()


def write_devicemap(ifaces, state):
    path = f'{HOME}/devicemap'
    old_nwids = {v['nwid'] for v in state.get('interfaces', {}).values()}
    entries = {}
    try:
        with open(path) as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith('#') and '=' in line:
                    k, v = line.split('=', 1)
                    entries[k.strip()] = v.strip()
    except FileNotFoundError:
        pass
    for n in old_nwids:
        entries.pop(n, None)
    for ifn, i in ifaces.items():
        entries[i['nwid']] = ifn
    with open(path, 'w') as f:
        f.write('# Example: <networkID>=<interface>\n')
        for k, v in entries.items():
            f.write(f'{k}={v}\n')


def networks():
    return {n['id']: n for n in json.loads(zt('-j', 'listnetworks'))}


def iface_exists(ifn):
    return os.path.exists(f'/sys/class/net/{ifn}')


def wait_iface(ifn, timeout=15):
    end = time.time() + timeout
    while time.time() < end:
        if iface_exists(ifn):
            return True
        time.sleep(0.5)
    return False


def leave(nwid, ifn):
    if ifn and iface_exists(ifn):
        Interface(ifn).set_tcp_ipv4_mss(0)  # drop our nft MSS rule
    zt('leave', nwid)


def apply_interfaces(ifaces, state):
    old = state.get('interfaces', {})
    cur = networks()

    # Networks VyOS managed before that are gone from the config
    wanted = {i['nwid'] for i in ifaces.values()}
    for ifn, o in old.items():
        if o['nwid'] not in wanted and o['nwid'] in cur:
            leave(o['nwid'], cur[o['nwid']].get('portDeviceName'))
            cur.pop(o['nwid'])

    for ifn, i in ifaces.items():
        n = i['nwid']
        if i['disable']:
            if n in cur:
                leave(n, cur[n].get('portDeviceName'))
            continue
        # devicemap only applies when the network is joined: rejoin to rename
        if n in cur and cur[n].get('portDeviceName') != ifn:
            leave(n, cur[n].get('portDeviceName'))
            cur.pop(n)
            time.sleep(2)
        if n not in cur:
            zt('join', n)
        # allow-managed forces it on; otherwise off when a static address is set
        a = i['allow']
        managed = a['allow-managed'] or not i['address']
        for key, on in (('allowManaged', managed),
                        ('allowGlobal', a['allow-global']),
                        ('allowDefault', a['allow-default']),
                        ('allowDNS', a['allow-dns'])):
            zt('set', n, f'{key}={1 if on else 0}')
        if not wait_iface(ifn):
            print(f'zerotier: warning: {ifn} did not appear for network {n}, '
                  'it will be configured on the next commit')
            continue
        iface = Interface(ifn)
        iface.set_alias(i['description'])
        if i['mtu']:
            iface.set_mtu(int(i['mtu']))
        else:
            net = networks().get(n, {})
            if net.get('mtu'):
                iface.set_mtu(int(net['mtu']))
        iface.set_tcp_ipv4_mss(i['mss'] or 0)
        prev = old.get(ifn, {})
        prev_addrs = set(prev.get('address', [])) if prev.get('nwid') == n else set()
        for a in prev_addrs - set(i['address']):
            iface.del_addr(a)
        for a in i['address']:
            iface.add_addr(a)
        # VyOS sets addr_gen_mode=1 (no automatic link-local) on every
        # interface and adds the EUI-64 fe80:: address itself; do the same.
        iface.add_ipv6_eui64_address('fe80::/64')
        iface.set_admin_state('up')

    state['interfaces'] = {ifn: {'nwid': i['nwid'], 'address': i['address']}
                           for ifn, i in ifaces.items()}


def main():
    svc, ifaces = get_config()
    verify(svc, ifaces)
    state = load_state()
    wait_daemon()
    apply_service(svc, state)
    if svc is None and not ifaces and not state.get('interfaces'):
        save_state(state)
        return  # no interfaces configured or managed before
    write_devicemap(ifaces, state)
    apply_interfaces(ifaces, state)
    save_state(state)


if __name__ == '__main__':
    try:
        main()
    except ConfigError as e:
        print(f'zerotier: {e}', file=sys.stderr)
        sys.exit(1)
