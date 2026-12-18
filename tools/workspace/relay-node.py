#!/usr/bin/env python3
"""Install one Tutti workspace relay, or report the local relay's health to its issuer."""
import hashlib
import http.client
import ipaddress
import json
import os
import platform
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path
from urllib.request import HTTPRedirectHandler, Request, build_opener, urlopen
from urllib.error import HTTPError

VERSION = '0.1.8'
IP_HASHES = {
    'amd64': 'f56c18c6224230a8da09f52975bb6f81d3452e7d448555d0df5b3835b7d87e10',
    'arm64': '451d9ec3766882b273208caa61b7afa7e699b815819d09ab7f34804f4eb47341',
}
HASHES = {
    'amd64': '3f19ba4fe52227663fbf6e831e4a104cbca859c5dc77a98c567feabc7f54ed83',
    'arm64': '34f828546ec27eea7315704e7ce2f57256303e5a6088825ccd496a15ede196d7',
}
CONF = Path('/etc/tutti-relay')
UNITS = Path('/etc/systemd/system')
SERVICE = 'tutti-relay.service'
BINARY = '/usr/local/bin/tutti-relay'
REPORT = 'tutti-relay-report'


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def public_v4(value):
    try:
        ip = ipaddress.IPv4Address(value)
    except ipaddress.AddressValueError:
        return False
    return str(ip) == value and ip.is_global and not ip.is_multicast and not ip.is_reserved


def ipv4_connection(address, timeout, *args, **kwargs):
    # Force the claim to originate from the server's IPv4, keeping the
    # original host for SNI and standard certificate verification.
    host, port = address
    error = None
    for item in socket.getaddrinfo(host, port, socket.AF_INET, socket.SOCK_STREAM):
        try:
            return socket.create_connection(item[4], timeout)
        except OSError as exc:
            error = exc
    raise error or OSError('No IPv4 route to the workspace.')


def post(origin, path, token, data):
    if path == 'claim' and data['domain'] == 'auto':
        conn = http.client.HTTPSConnection(origin[8:], timeout=15)
        conn._create_connection = ipv4_connection
        try:
            conn.request('POST', '/api/workspace/relay-nodes/claim', json.dumps(data).encode(),
                         {'Content-Type': 'application/json', 'Authorization': 'Bearer ' + token})
            response = conn.getresponse()
            if response.status == 400:
                raise SystemExit('No public IPv4 detected. Set the public IPv4 in the relay panel.')
            if response.status == 409:
                raise SystemExit('A relay with this address is already registered.')
            if response.status != 200:
                raise SystemExit('Enrollment failed (HTTP ' + str(response.status) + ').')
            return json.load(response)
        finally:
            conn.close()
    req = Request(origin + '/api/workspace/relay-nodes/' + path,
                  data=json.dumps(data).encode(),
                  headers={'Content-Type': 'application/json', 'Authorization': 'Bearer ' + token})
    with build_opener(NoRedirect).open(req, timeout=12) as response:
        return json.load(response)


def ready(domain):
    conn = http.client.HTTPSConnection(domain, timeout=4)
    conn._create_connection = lambda *a, **kw: socket.create_connection(('127.0.0.1', 443), 4)
    try:
        conn.request('GET', '/v1/ping')
        return conn.getresponse().status == 204
    except (OSError, http.client.HTTPException):
        return False
    finally:
        conn.close()


def heartbeat():
    config = json.loads((CONF / 'node.json').read_text())
    stats = subprocess.check_output(['systemctl', 'show', SERVICE, '-p', 'MemoryCurrent',
                                     '-p', 'IPIngressBytes', '-p', 'IPEgressBytes'], text=True)
    metrics = {k: int(v) for k, v in (line.split('=', 1) for line in stats.splitlines())
               if v.isdecimal() and int(v) < 2**53}
    connections = None
    if shutil.which('ss'):
        rows = subprocess.check_output(['ss', '-Hnt', 'state', 'established', 'sport', '=', ':443'], text=True)
        connections = len(rows.splitlines())
    traffic = None
    if 'IPIngressBytes' in metrics and 'IPEgressBytes' in metrics:
        traffic = metrics['IPIngressBytes'] + metrics['IPEgressBytes']
    post(config['origin'], 'heartbeat', config['secret'], {
        'version': VERSION, 'ready': ready(config['domain']), 'connections': connections,
        'cores': os.cpu_count(), 'load': round(os.getloadavg()[0], 2), 'bytes': traffic, 'memory': metrics.get('MemoryCurrent')
    })


def download(origin, arch, directory, ip_mode=False):
    if ip_mode:
        name = 'tutti-ip-relay-' + VERSION + '-linux-' + arch
        for timeout in (40, 100):
            try:
                with urlopen(origin + '/workspace/' + name, timeout=timeout) as response:
                    data = response.read(32 * 1024 * 1024)
                if hashlib.sha256(data).hexdigest() == IP_HASHES[arch]:
                    binary = directory / 'relay'
                    binary.write_bytes(data)
                    return binary
            except OSError:
                pass
        raise SystemExit('IP relay download or checksum failed. No enrollment consumed.')
    name = 'kettu-relay-' + VERSION + '-linux-' + arch
    archive = directory / 'relay.tar.gz'
    for base in (origin + '/workspace/', 'https://github.com/KettuAI/relay/releases/download/v' + VERSION + '/'):
        try:
            with urlopen(base + name + '.tar.gz', timeout=40) as response:
                data = response.read(32 * 1024 * 1024)
            if hashlib.sha256(data).hexdigest() == HASHES[arch]:
                archive.write_bytes(data)
                break
        except OSError:
            pass
    else:
        raise SystemExit('Relay download or checksum failed. No enrollment consumed.')
    with tarfile.open(archive, 'r:gz') as tar:
        item = tar.getmember(name + '/kettu-relay')
        if not item.isfile():
            raise SystemExit('Unexpected archive.')
        binary = directory / 'relay'
        with tar.extractfile(item) as source, binary.open('wb') as dest:
            shutil.copyfileobj(source, dest)
    return binary


def save(path, data, mode=0o600):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        tmp.write(data)
        os.fchmod(tmp.fileno(), mode)
    os.replace(tmp.name, path)


def install(origin, domain=None):
    if not re.fullmatch(r'https://[a-z0-9.-]+', origin):
        raise SystemExit('Invalid workspace.')
    if os.geteuid() or not Path('/run/systemd/system').is_dir() or not Path('/usr/bin/python3').exists():
        raise SystemExit('Use sudo on a Linux server with systemd.')
    arch = {'aarch64': 'arm64', 'x86_64': 'amd64'}.get(platform.machine())
    if not arch:
        raise SystemExit('Unsupported architecture.')
    if CONF.exists() or Path(BINARY).exists() or (UNITS / SERVICE).exists():
        raise SystemExit('An installation exists. Nothing was replaced.')
    token = sys.stdin.readline().strip()
    if not re.fullmatch(r'[A-Za-z0-9_-]{43}', token):
        raise SystemExit('Expected a one-time enrollment ticket on stdin.')
    if domain is None:
        domain = post(origin, 'prepare', token, {})['domain']
    ip_mode = domain == 'auto' or public_v4(domain)
    if not ip_mode and not re.fullmatch(r'[a-z0-9][a-z0-9-]{0,46}\.relay\.sparkon\.cn', domain):
        raise SystemExit('Invalid relay address.')
    if not ip_mode and not socket.getaddrinfo(domain, 443):
        raise SystemExit('Set DNS for the relay first.')
    for port in ((443,) if ip_mode else (80, 443)):
        with socket.socket() as s:
            try:
                s.bind(('0.0.0.0', port))
            except OSError as exc:
                raise SystemExit(f'TCP {port} is unavailable ({exc}). Nothing changed.') from exc
    with tempfile.TemporaryDirectory() as directory:
        binary = download(origin, arch, Path(directory), ip_mode)
        secret = secrets.token_urlsafe(32)
        result = post(origin, 'claim', token, {'secret': secret, 'domain': domain})
        if domain == 'auto':
            domain = result.get('domain')
            if not public_v4(domain):
                raise SystemExit('Invalid public relay address.')
        key = result['publicKey']
        if result['domain'] != domain or not re.fullmatch(r'[A-Za-z0-9_-]{43}', key):
            raise SystemExit('Invalid enrollment response.')
        CONF.mkdir(mode=0o700)
        save(CONF / 'node.json', json.dumps(dict(origin=origin, domain=domain, secret=secret)).encode())
        save(CONF / 'report.py', Path(__file__).read_bytes())
        save(Path(BINARY), binary.read_bytes(), 0o755)
    route = (f'KETTU_RELAY_IP={domain}\nTUTTI_IP_TLS=public\n' if ip_mode else
             f'KETTU_RELAY_DOMAIN={domain}\n')
    save(CONF / 'relay.env', (route +
          'KETTU_RELAY_DATA=/var/lib/tutti-relay\n'
          'KETTU_RELAY_WEB=off\nKETTU_RELAY_WEBHOOKS=off\nKETTU_RELAY_SYNC=off\n'
          'KETTU_RELAY_DISCOVERY=off\n'
          f'KETTU_RELAY_TOKEN_KEYS=\'{{"edge":"{key}"}}\'\n').encode())
    save(UNITS / SERVICE, b"""[Unit]
Description=Tutti workspace relay
After=network-online.target
Wants=network-online.target
[Service]
DynamicUser=yes
StateDirectory=tutti-relay
StateDirectoryMode=0700
EnvironmentFile=/etc/tutti-relay/relay.env
ExecStart=/usr/local/bin/tutti-relay
Restart=always
RestartSec=4
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
MemoryAccounting=yes
IPAccounting=yes
[Install]
WantedBy=multi-user.target
""", 0o644)
    save(UNITS / (REPORT + '.service'), b"""[Unit]
Description=Tutti relay health report
After=tutti-relay.service
[Service]
Type=oneshot
ExecStart=/usr/bin/python3 -I /etc/tutti-relay/report.py
NoNewPrivileges=yes
ProtectHome=yes
ProtectSystem=strict
PrivateTmp=yes
TimeoutStartSec=20
""", 0o644)
    save(UNITS / (REPORT + '.timer'), b"""[Timer]
OnActiveSec=3
OnUnitActiveSec=25
RandomizedDelaySec=3
AccuracySec=1
[Install]
WantedBy=timers.target
""", 0o644)
    subprocess.run(['systemctl', 'daemon-reload'], check=True)
    subprocess.run(['systemctl', 'enable', '--now', SERVICE, REPORT + '.timer'], check=True)
    print('Installed Tutti relay ' + VERSION + ' for ' + domain)
    if ip_mode:
        print('Check that inbound TCP 443 on ' + domain + ' reaches this server directly.')
    print('Waiting for TLS and first heartbeat. Check the Relays page or journalctl -u tutti-relay.')


if __name__ == '__main__':
    os.umask(0o077)
    try:
        if len(sys.argv) == 1:
            heartbeat()
        else:
            install(*sys.argv[1:])
    except HTTPError as error:
        sys.exit('Workspace returned HTTP ' + str(error.code) + '. Check the relay enrollment.')
    except OSError as error:
        sys.exit('Relay installation or health check failed: ' + str(error))
