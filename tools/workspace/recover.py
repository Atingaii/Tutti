#!/usr/bin/env python3
"""Online SQLite snapshots, offline restore staging, and local health probes."""
import argparse
import hashlib
import http.client
import os
from pathlib import Path
import socket
import sqlite3
import subprocess
import tempfile
import time

STORE = Path('/var/lib/kettu-workspace-accounts/workspace.sqlite')
BACKUPS = Path('/var/backups/tutti-accounts')
SOCKET = '/run/kettu-workspace-accounts/account.sock'


def digest(path):
    hash_ = hashlib.sha256()
    with path.open('rb') as source:
        for chunk in iter(lambda: source.read(256 * 1024), b''):
            hash_.update(chunk)
    return hash_.hexdigest()


def clone(source, dest):
    if dest.exists() or source.is_symlink() or not source.is_file():
        raise ValueError('Use an existing regular database and a new target path')
    temp = tempfile.NamedTemporaryFile(dir=dest.parent, delete=False)
    temp.close()
    path = Path(temp.name)
    try:
        reader = sqlite3.connect(source.absolute().as_uri() + '?mode=ro', uri=True, timeout=2)
        writer = sqlite3.connect(path)
        try:
            reader.backup(writer, pages=128, sleep=0.1)
            writer.execute('PRAGMA journal_mode=DELETE')
            if writer.execute('PRAGMA quick_check').fetchall() != [('ok',)]:
                raise ValueError('Snapshot failed integrity check')
            for table in ['accounts', 'relay_nodes']:
                writer.execute('SELECT 1 FROM ' + table + ' LIMIT 0')
        finally:
            writer.close()
            reader.close()
        os.link(path, dest)
    finally:
        path.unlink(missing_ok=True)


def snapshot(store, folder):
    folder.mkdir(mode=0o700, exist_ok=True)
    info = folder.stat()
    if folder.is_symlink() or info.st_mode & 0o077 or info.st_uid != os.geteuid():
        raise ValueError('Snapshot folder must be private and owned by the service user')
    path = folder / time.strftime('workspace-%Y%m%d-%H%M%S.sqlite', time.gmtime())
    clone(store, path)
    path.with_suffix('.sha256').write_text(digest(path) + '\n')
    # Rotate only complete, verified copies, never the last good snapshot.
    copies = sorted(p for p in folder.glob('workspace-????????-??????.sqlite')
                    if p.with_suffix('.sha256').is_file())
    for old in copies[:-96]:
        old.unlink()
        old.with_suffix('.sha256').unlink()
    print('Verified', path.name)


def restore(source, dest):
    if digest(source) != source.with_suffix('.sha256').read_text().strip():
        raise ValueError('Snapshot checksum mismatch')
    clone(source, dest)
    print('Staged verified database. No running service was changed.')


def probe(account, hostname):
    client = http.client.HTTPConnection('127.0.0.1', 8799, timeout=1.5)
    try:
        if account:
            client.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            client.sock.settimeout(1.5)
            client.sock.connect(SOCKET)
        client.request('GET', '/api/workspace' if account else '/v1/ping',
                       headers={'Host': hostname, 'X-Real-IP': '127.0.0.1'})
        return client.getresponse().status == (401 if account else 204)
    except (OSError, http.client.HTTPException):
        return False
    finally:
        client.close()


def monitor(hostname):
    for account, unit in [(True, 'kettu-workspace-accounts'), (False, 'kettu-workspace-relay')]:
        if probe(account, hostname):
            continue
        for _ in range(2):
            time.sleep(1)
            if probe(account, hostname):
                break
        else:
            # Respect deliberate maintenance. systemd handles a crashed process.
            if subprocess.call(['systemctl', 'is-active', '--quiet', unit]):
                continue
            marker = Path('/run/tutti-health') / unit
            if marker.exists() and time.time() - marker.stat().st_mtime < 300:
                continue
            marker.touch(mode=0o600)
            print('Restarting unresponsive service', unit, flush=True)
            subprocess.run(['systemctl', 'try-restart', '--no-block', unit], check=True)


if __name__ == '__main__':
    os.umask(0o077)
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest='action', required=True)
    save = commands.add_parser('snapshot')
    save.add_argument('--store', type=Path, default=STORE)
    save.add_argument('--folder', type=Path, default=BACKUPS)
    restore_cli = commands.add_parser('restore')
    restore_cli.add_argument('source', type=Path)
    restore_cli.add_argument('destination', type=Path)
    health = commands.add_parser('monitor')
    health.add_argument('--host', default='tutti.sparkon.cn')
    args = cli.parse_args()
    if args.action == 'snapshot':
        snapshot(args.store, args.folder)
    elif args.action == 'restore':
        restore(args.source, args.destination)
    else:
        monitor(args.host)
