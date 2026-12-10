#!/usr/bin/env python3
# Op-mode helper: "show zerotier info"
import json
import subprocess
import sys

FIELDS = [
    ('address', None),
    ('online', None),
    ('allowTcpFallbackRelay', 'settings'),
    ('bind', 'settings'),
    ('listeningOn', 'settings'),
    ('primaryPort', 'settings'),
    ('secondaryPort', 'settings'),
    ('surfaceAddresses', 'settings'),
]


def fmt(value):
    if value is None:
        return ['-']
    if isinstance(value, bool):
        return ['true' if value else 'false']
    if isinstance(value, list):
        return [str(v) for v in value] or ['-']
    return [str(value)]


def show_info():
    r = subprocess.run(['/usr/sbin/zerotier-cli', '-j', 'info'],
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f'zerotier-one is not responding: {r.stdout.strip()} {r.stderr.strip()}')
    info = json.loads(r.stdout)
    settings = info.get('config', {}).get('settings', {})
    width = max(len(name) for name, _ in FIELDS) + 2
    for name, section in FIELDS:
        src = settings if section == 'settings' else info
        lines = fmt(src.get(name))
        print(f'{name:<{width}}{lines[0]}')
        for extra in lines[1:]:
            print(f'{"":<{width}}{extra}')


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] == 'info':
        show_info()
    else:
        sys.exit('usage: zerotier-op.py info')
