#!/usr/bin/env python3
# Op-mode helper: "show zerotier info"
import json
import subprocess
import sys


def yes_no(v):
    return None if v is None else ('Yes' if v else 'No')


def enabled(v):
    return None if v is None else ('Enabled' if v else 'Disabled')


def port(v):
    return None if v is None else ('0 (random)' if v == 0 else str(v))


# (label, json section, json key, formatter, value shown when missing)
FIELDS = [
    ('Node ID',            None,       'address',               None,    None),
    ('Online',             None,       'online',                yes_no,  None),
    ('TCP fallback relay', 'settings', 'allowTcpFallbackRelay', enabled, None),
    ('Bind addresses',     'settings', 'bind',                  None,    'All'),
    ('Listening on',       'settings', 'listeningOn',           None,    None),
    ('Primary port',       'settings', 'primaryPort',           port,    None),
    ('Secondary port',     'settings', 'secondaryPort',         port,    None),
    ('Surface addresses',  'settings', 'surfaceAddresses',      None,    None),
]


def lines_of(value, formatter, missing):
    if formatter:
        value = formatter(value)
    if value is None or value == []:
        return [missing or '-']
    if isinstance(value, list):
        return [str(v) for v in value]
    return [str(value)]


def show_info():
    r = subprocess.run(['/usr/sbin/zerotier-cli', '-j', 'info'],
                       capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f'zerotier-one is not responding: {r.stdout.strip()} {r.stderr.strip()}')
    info = json.loads(r.stdout)
    settings = info.get('config', {}).get('settings', {})
    width = max(len(label) for label, *_ in FIELDS) + 3
    for label, section, key, formatter, missing in FIELDS:
        src = settings if section == 'settings' else info
        lines = lines_of(src.get(key), formatter, missing)
        print(f'{label + ":":<{width}}{lines[0]}')
        for extra in lines[1:]:
            print(f'{"":<{width}}{extra}')


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] == 'info':
        show_info()
    else:
        sys.exit('usage: zerotier-op.py info')
