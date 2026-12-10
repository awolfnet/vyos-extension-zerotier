#!/bin/bash
# Remove the VyOS ZeroTier CLI integration.
# First delete "interfaces zerotier" and "service zerotier" from the config
# and commit + save, otherwise the next boot fails to load that config.
set -e
[ "$(id -u)" = 0 ] || exec sudo bash "$0" "$@"

D=/config/user-data/zerotier
PRE=/config/scripts/vyos-preconfig-bootup.script
OP=/opt/vyatta/share/vyatta-op/templates
CFG=/opt/vyatta/share/vyatta-cfg/templates
X=/usr/lib/python3/dist-packages/vyos/xml_ref
P=/usr/lib/python3/dist-packages/vyos/ifconfig

if grep -qE '^    zerotier( |$)' /config/config.boot; then
    echo "config.boot still contains zerotier settings: delete them, commit and save first." >&2
    exit 1
fi

rm -rf $OP/show/zerotier $OP/show/interfaces/zerotier
rm -rf $CFG/service/zerotier $CFG/interfaces/zerotier

sed -i '/from vyos.ifconfig.zerotier import ZeroTierIf/d' $P/__init__.py
rm -f $P/zerotier.py

rm -f $X/pkg_cache/zerotier_cache.py
if [ -f $X/cache.py.orig ]; then
    mv $X/cache.py.orig $X/cache.py
else
    (cd $X && python3 update_cache.py)
fi
rm -rf $X/__pycache__/cache.* $P/__pycache__/zerotier.* $P/__pycache__/__init__.*

sed -i "\#$D/install.sh#d" $PRE
rm -rf $D

systemctl restart vyos-configd
echo "Uninstalled. ZeroTier networks joined by hand and zerotier-one itself are untouched."
