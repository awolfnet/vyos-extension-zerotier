#!/bin/bash
# One-shot installer for the VyOS ZeroTier CLI integration.
# Usage (on the VyOS box, from the unpacked folder):  sudo ./setup.sh
set -e
[ "$(id -u)" = 0 ] || exec sudo bash "$0" "$@"

HERE=$(cd "$(dirname "$0")" && pwd)
D=/config/user-data/zerotier
PRE=/config/scripts/vyos-preconfig-bootup.script

if [ ! -x /usr/sbin/zerotier-cli ]; then
    echo "zerotier-one is not installed (/usr/sbin/zerotier-cli missing)." >&2
    echo "Install it first, see README.md." >&2
    exit 1
fi

mkdir -p $D
cp "$HERE"/zerotier/install.sh "$HERE"/zerotier/zerotier-conf.py "$HERE"/zerotier/zerotier-op.py $D/
chown -R root:vyattacfg $D
chmod 755 $D/install.sh $D/zerotier-conf.py $D/zerotier-op.py

# Re-install at every boot, before the saved config is loaded
grep -q "$D/install.sh" $PRE || echo "$D/install.sh" >> $PRE

bash $D/install.sh

# install.sh may restart zerotier-one; re-apply the running VyOS config to it
$D/zerotier-conf.py

echo
echo "Installed. Log out and back in (or run _vyatta_op_init) to get the new commands."
