#!/usr/bin/python3
# SPDX-License-Identifier: MIT
"""Apply/restore only the selected user's three network-screen power settings."""
import argparse
import datetime
import json
import os
from pathlib import Path
from gi.repository import Gio, GLib


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['apply', 'restore', 'state'])
    parser.add_argument('--backup', type=Path)
    args = parser.parse_args()
    assert os.getuid() == 1000
    assert os.environ.get('DBUS_SESSION_BUS_ADDRESS') == 'unix:path=/run/user/1000/bus'
    settings = Gio.Settings.new('org.gnome.settings-daemon.plugins.power')
    desired = {'sleep-inactive-ac-type': 'nothing',
               'sleep-inactive-battery-type': 'nothing',
               'power-button-action': 'nothing'}

    def state():
        return {key: {'effective': settings.get_string(key),
                      'user_variant': settings.get_user_value(key).print_(True)
                      if settings.get_user_value(key) is not None else None}
                for key in desired}

    before = state()
    if args.action == 'apply':
        assert args.backup is not None and not args.backup.exists()
        args.backup.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with args.backup.open('x') as stream:
            json.dump({'date': datetime.datetime.now().astimezone().isoformat(),
                       'settings': before}, stream, indent=2)
            stream.write('\n')
        args.backup.chmod(0o600)
        try:
            for key, value in desired.items():
                assert settings.is_writable(key), key
                assert settings.set_string(key, value), key
            Gio.Settings.sync()
            assert all(settings.get_string(key) == value for key, value in desired.items())
        except Exception:
            for key, record in before.items():
                if record['user_variant'] is None:
                    settings.reset(key)
                else:
                    settings.set_value(key, GLib.Variant.parse(None, record['user_variant'], None, None))
            Gio.Settings.sync()
            raise
    elif args.action == 'restore':
        assert args.backup is not None
        saved = json.loads(args.backup.read_text())['settings']
        assert set(saved) == set(desired)
        for key, record in saved.items():
            if record['user_variant'] is None:
                settings.reset(key)
            else:
                settings.set_value(key, GLib.Variant.parse(None, record['user_variant'], None, None))
        Gio.Settings.sync()
    print(json.dumps({'action': args.action, 'before': before, 'after': state()}, indent=2))


if __name__ == '__main__':
    main()
