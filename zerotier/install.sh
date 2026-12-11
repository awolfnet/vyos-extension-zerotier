#!/bin/bash
# Install the ZeroTier CLI integration into VyOS.
# Must run before the boot config is loaded: called from
# /config/scripts/vyos-preconfig-bootup.script
D=/config/user-data/zerotier
OP=/opt/vyatta/share/vyatta-op/templates
CFG=/opt/vyatta/share/vyatta-cfg/templates

w() { mkdir -p "$(dirname "$1")"; cat > "$1"; }

chmod 755 $D/zerotier-conf.py $D/zerotier-op.py

########## op mode ##########
w $OP/show/zerotier/node.def <<'EOF'
help: Show ZeroTier information
EOF
w $OP/show/zerotier/version/node.def <<'EOF'
help: Show ZeroTier version
run: sudo /usr/sbin/zerotier-cli -v
EOF
w $OP/show/zerotier/info/node.def <<EOF
help: Show ZeroTier node information
run: sudo $D/zerotier-op.py info
EOF
w $OP/show/zerotier/peers/node.def <<'EOF'
help: Show ZeroTier peers
run: sudo /usr/sbin/zerotier-cli peers
EOF
w $OP/show/zerotier/networks/node.def <<'EOF'
help: Show ZeroTier networks
run: sudo /usr/sbin/zerotier-cli listnetworks
EOF

########## config: service zerotier ##########
S=$CFG/service/zerotier
rm -rf $S   # drop nodes removed in newer versions (e.g. primary-port)
w $S/node.def <<EOF
help: ZeroTier global settings
priority: 450
end: sudo $D/zerotier-conf.py
EOF
w $S/port/node.def <<'EOF'
help: UDP ports
EOF
w $S/port/primary/node.def <<'EOF'
type: txt
help: Primary UDP port (default 9993)
val_help: u32:0-65535; Port number, 0 means random port
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/numeric --range 0-65535\"  --value \'$VAR(@)\'"; "Port must be between 0 and 65535"
EOF
w $S/port/secondary/node.def <<'EOF'
type: txt
help: Secondary UDP port (default derived from node address)
val_help: u32:0-65535; Port number, 0 means random port
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/numeric --range 0-65535\"  --value \'$VAR(@)\'"; "Port must be between 0 and 65535"
EOF
w $S/port/tertiary/node.def <<'EOF'
type: txt
help: Tertiary UDP port (default random)
val_help: u32:0-65535; Port number, 0 means random port
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/numeric --range 0-65535\"  --value \'$VAR(@)\'"; "Port must be between 0 and 65535"
EOF
w $S/disable-secondary-port/node.def <<'EOF'
help: Do not use the secondary port
EOF
w $S/disable-port-mapping/node.def <<'EOF'
help: Disable UPnP/NAT-PMP port mapping
EOF
w $S/disable-tcp-fallback-relay/node.def <<'EOF'
help: Disable TCP fallback relay
EOF
w $S/disable-metrics/node.def <<'EOF'
help: Do not write Prometheus metrics (metrics.prom)
EOF
w $S/bind/node.def <<'EOF'
multi:
type: txt
help: Bind to a specific local IP address
val_help: ipv4; IPv4 address
val_help: ipv6; IPv6 address
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/ip-address \"  --value \'$VAR(@)\'"; "Invalid IP address"
EOF
w $S/exclude-interface-prefix/node.def <<'EOF'
multi:
type: txt
help: Never use local interfaces whose name starts with this prefix
val_help: txt; Interface name prefix, e.g. zt or docker
syntax:expression: exec "${vyos_libexec_dir}/validate-value --regex \'[a-zA-Z0-9._-]{1,15}\'  --value \'$VAR(@)\'"; "Invalid interface prefix"
EOF
w $S/physical/node.def <<'EOF'
tag:
type: txt
help: Settings for a physical network
val_help: ipv4net; IPv4 network
val_help: ipv6net; IPv6 network
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/ip-prefix \"  --value \'$VAR(@)\'"; "Invalid network prefix"
EOF
w $S/physical/node.tag/exclude/node.def <<'EOF'
help: Never use this network for ZeroTier traffic
EOF
w $S/physical/node.tag/trusted-path-id/node.def <<'EOF'
type: txt
help: Trusted path ID (skips encryption and authentication, must match on both ends)
val_help: u32:1-4294967295; Trusted path ID
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/numeric --range 1-4294967295\"  --value \'$VAR(@)\'"; "Trusted path ID must be between 1 and 4294967295"
EOF
w $S/physical/node.tag/mtu/node.def <<'EOF'
type: txt
help: UDP MTU for this physical path
val_help: u32:1400-10000; MTU in bytes
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/numeric --range 1400-10000\"  --value \'$VAR(@)\'"; "MTU must be between 1400 and 10000"
EOF
w $S/peer/node.def <<'EOF'
tag:
type: txt
help: Settings for a remote ZeroTier node
val_help: txt; ZeroTier node ID (10 hex digits)
syntax:expression: exec "${vyos_libexec_dir}/validate-value --regex \'[0-9a-fA-F]{10}\'  --value \'$VAR(@)\'"; "Node ID must be 10 hex digits"
EOF
w $S/peer/node.tag/endpoint/node.def <<'EOF'
multi:
type: txt
help: Additional address to try for this node
val_help: txt; IP address and port, e.g. 192.0.2.1/9993
syntax:expression: exec "${vyos_libexec_dir}/validate-value --regex \'([0-9.]+|[0-9a-fA-F:]+)/[0-9]{1,5}\'  --value \'$VAR(@)\'"; "Endpoint must be <ip>/<port>"
EOF
w $S/peer/node.tag/exclude-network/node.def <<'EOF'
multi:
type: txt
help: Never use this physical network to reach this node
val_help: ipv4net; IPv4 network
val_help: ipv6net; IPv6 network
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/ip-prefix \"  --value \'$VAR(@)\'"; "Invalid network prefix"
EOF

########## config: interfaces zerotier ##########
I=$CFG/interfaces/zerotier
w $I/node.def <<EOF
tag:
type: txt
priority: 460
help: ZeroTier interface
val_help: ztN; ZeroTier interface name
syntax:expression: exec "\${vyos_libexec_dir}/validate-value --regex \'zt[0-9]+\'  --value \'\$VAR(@)\'"; "ZeroTier interface must be named ztN"
end: sudo $D/zerotier-conf.py
EOF
w $I/node.tag/network-id/node.def <<'EOF'
type: txt
help: ZeroTier network ID to join
val_help: txt; 16 hex digits
syntax:expression: exec "${vyos_libexec_dir}/validate-value --regex \'[0-9a-fA-F]{16}\'  --value \'$VAR(@)\'"; "Network ID must be 16 hex digits"
EOF
w $I/node.tag/address/node.def <<'EOF'
multi:
type: txt
help: IPv4 address (disables addresses assigned by the controller)
val_help: ipv4net; IPv4 address and prefix length
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/ipv4-host \"  --value \'$VAR(@)\'"; "Invalid IPv4 address/prefix"
EOF
w $I/node.tag/description/node.def <<'EOF'
type: txt
help: Description
val_help: txt; Description
syntax:expression: exec "${vyos_libexec_dir}/validate-value --regex \'.{0,255}\'  --value \'$VAR(@)\'"; "Description too long (limit 255 characters)"
EOF
w $I/node.tag/disable/node.def <<'EOF'
help: Leave the ZeroTier network and disable the interface
EOF
w $I/node.tag/ip/node.def <<'EOF'
help: IPv4 routing parameters
EOF
w $I/node.tag/ip/adjust-mss/node.def <<'EOF'
type: txt
help: Adjust TCP MSS value
val_help: clamp-mss-to-pmtu; Automatically sets the MSS to the proper value
val_help: u32:536-65535; TCP Maximum segment size in bytes
allowed: echo "clamp-mss-to-pmtu"
syntax:expression: exec "${vyos_libexec_dir}/validate-value --regex \'(clamp-mss-to-pmtu)\' --exec \"${vyos_validators_dir}/numeric --range 536-65535\"  --value \'$VAR(@)\'"; "Invalid value"
EOF
w $I/node.tag/mtu/node.def <<'EOF'
type: txt
help: Maximum Transmission Unit (MTU)
val_help: u32:1280-10000; Maximum Transmission Unit in byte
syntax:expression: exec "${vyos_libexec_dir}/validate-value  --exec \"${vyos_validators_dir}/numeric --range 1280-10000\"  --value \'$VAR(@)\'"; "MTU must be between 1280 and 10000"
EOF

w $I/node.tag/allow-managed/node.def <<'EOF'
help: Always accept addresses and routes assigned by the controller (default: on unless address is set)
EOF
w $I/node.tag/allow-global/node.def <<'EOF'
help: Allow managed addresses and routes to overlap public IP space
EOF
w $I/node.tag/allow-default/node.def <<'EOF'
help: Allow the controller to push a default route (send all traffic via ZeroTier)
EOF
w $I/node.tag/allow-dns/node.def <<'EOF'
help: Accept DNS settings pushed by the controller
EOF
########## register nodes in the VyOS XML reference cache ##########
# vyos-configd and vyos.config look nodes up here; unknown nodes make
# configd fail with "non-existent node data" and hang the commit.
# Regenerated whenever the node list below changes.
X=/usr/lib/python3/dist-packages/vyos/xml_ref
python3 - <<'PY' > /tmp/zerotier_cache.py
def n(t='leaf', multi=False, valueless=False):
    return {'node_data': {'node_type': t, 'multi': multi, 'valueless': valueless,
                          'owner': None, 'priority': None, 'default_value': None}}
iface = n('tag')
iface.update({'network-id': n(), 'address': n(multi=True), 'description': n(),
              'disable': n(valueless=True), 'mtu': n(),
              'allow-managed': n(valueless=True), 'allow-global': n(valueless=True),
              'allow-default': n(valueless=True), 'allow-dns': n(valueless=True)})
iface['ip'] = n('other')
iface['ip']['adjust-mss'] = n()
svc = n('other')
svc.update({'disable-tcp-fallback-relay': n(valueless=True), 'bind': n(multi=True),
            'disable-secondary-port': n(valueless=True), 'disable-port-mapping': n(valueless=True),
            'disable-metrics': n(valueless=True), 'exclude-interface-prefix': n(multi=True)})
svc['port'] = n('other')
svc['port'].update({'primary': n(), 'secondary': n(), 'tertiary': n()})
svc['physical'] = n('tag')
svc['physical'].update({'exclude': n(valueless=True), 'trusted-path-id': n(), 'mtu': n()})
svc['peer'] = n('tag')
svc['peer'].update({'endpoint': n(multi=True), 'exclude-network': n(multi=True)})
ref = {'interfaces': {'zerotier': iface}, 'service': {'zerotier': svc}}
print(f'reference = {ref!r}')
PY
if ! cmp -s /tmp/zerotier_cache.py $X/pkg_cache/zerotier_cache.py || ! grep -q "'zerotier'" $X/cache.py; then
    cp /tmp/zerotier_cache.py $X/pkg_cache/zerotier_cache.py
    [ -f $X/cache.py.orig ] || cp $X/cache.py $X/cache.py.orig
    (cd $X && python3 update_cache.py) && rm -rf $X/__pycache__/cache.*
    systemctl restart vyos-configd
fi
rm -f /tmp/zerotier_cache.py

########## register the zt interface type in vyos.ifconfig ##########
# Lets "show interfaces" and friends list ztN interfaces.
P=/usr/lib/python3/dist-packages/vyos/ifconfig
RESTART_CONFIGD=0
if [ ! -f $P/zerotier.py ]; then
cat > $P/zerotier.py <<'PY'
# Added by /config/user-data/zerotier/install.sh
from vyos.ifconfig.interface import Interface

@Interface.register
class ZeroTierIf(Interface):
    """
    ZeroTier virtual interface. The tap device is created and removed by
    zerotier-one when a network is joined or left, never by VyOS.
    """
    definition = {
        **Interface.definition,
        **{
            'section': 'zerotier',
            'prefixes': ['zt', ],
            'broadcast': True,
        },
    }

    def _create(self):
        raise RuntimeError(f'{self.ifname} is created by zerotier-one, '
                           'join its network first')
PY
RESTART_CONFIGD=1
fi
if ! grep -q ZeroTierIf $P/__init__.py; then
    echo 'from vyos.ifconfig.zerotier import ZeroTierIf' >> $P/__init__.py
    RESTART_CONFIGD=1
fi
[ $RESTART_CONFIGD = 1 ] && systemctl restart vyos-configd

# show interfaces zerotier ... (cloned from the dummy templates)
SI=$OP/show/interfaces
rm -rf $SI/zerotier
cp -r $SI/dummy $SI/zerotier
find $SI/zerotier -name node.def -exec sed -i 's/dummy/zerotier/g; s/Dummy/ZeroTier/g' {} +

########## migrate old config syntax in config.boot ##########
# v1 used "service zerotier primary-port/secondary-port"; now "port primary/secondary".
CB=/config/config.boot
if grep -qE '^\s+(primary|secondary)-port ' $CB 2>/dev/null; then
python3 - "$CB" <<'PY'
import shutil, sys
from vyos.configtree import ConfigTree
path = sys.argv[1]
with open(path) as f:
    text = f.read()
t = ConfigTree(text)
changed = False
for old, new in (('primary-port', 'primary'), ('secondary-port', 'secondary')):
    p = ['service', 'zerotier', old]
    if t.exists(p):
        v = t.return_value(p)
        t.delete(p)
        t.set(['service', 'zerotier', 'port', new], value=v, replace=True)
        changed = True
if changed:
    shutil.copy2(path, path + '.pre-zerotier-port')
    out = t.to_string()
    with open(path, 'w') as f:
        f.write(out)
    print('zerotier: migrated service zerotier *-port to port <name> in', path)
PY
fi

########## keep the local management API on 127.0.0.1 only ##########
python3 - <<'PY'
import json, subprocess
path = '/var/lib/zerotier-one/local.conf'
try:
    conf = json.load(open(path))
except (FileNotFoundError, ValueError):
    raise SystemExit
if conf.get('settings', {}).pop('allowManagementFrom', None) is not None:
    json.dump(conf, open(path, 'w'), indent=4)
    subprocess.run(['systemctl', 'try-restart', 'zerotier-one'])
PY
