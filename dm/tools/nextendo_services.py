"""Original automatic service profiles for native Nextendo game hosts.

Only public service facts and the provider's authenticated public CA are used.
No Nintendo files, account tokens, game patches or system trust changes.
"""
from pathlib import Path
import base64
import hashlib
import ipaddress
import json
import os
import re
import subprocess
import urllib.request


def contract(repository):
    value = json.loads((Path(repository) / 'dm/net/nextendo-services.json').read_text())
    if value.get('formatVersion') != 1: raise ValueError('Unsupported Nextendo service contract')
    for name in ('server', 'nat'):
        address = ipaddress.IPv4Address(value['provider'][name])
        if address.is_unspecified or address.is_multicast or address.is_loopback: raise ValueError('Invalid public Nextendo service address')
    if not re.fullmatch('[0-9a-f]{64}', value['provider']['caSHA256']): raise ValueError('Invalid provider CA digest')
    certificates = value.get('certificates', {})
    if not isinstance(certificates, dict) or len(certificates) > 16: raise ValueError('Invalid pinned certificate list')
    for digest, encoded in certificates.items():
        der = base64.b64decode(encoded, validate=True) if isinstance(encoded, str) else b''
        if not re.fullmatch('[0-9a-f]{64}', digest) or not 0 < len(der) <= 65536 or der[0] != 0x30 or hashlib.sha256(der).hexdigest() != digest:
            raise ValueError('Invalid pinned certificate')
    return value


def pinned(value, digest):
    """The DER bytes of one certificate the contract pins, by its SHA-256 digest."""
    encoded = value.get('certificates', {}).get(digest)
    if not isinstance(encoded, str): raise ValueError('A pinned route names a certificate the contract does not carry')
    return base64.b64decode(encoded, validate=True)


def provider_ca(value):
    cache = Path.home() / 'Library/Application Support/NX Port Studio/Nextendo/public-provider-ca.der'
    if cache.is_file() and not cache.is_symlink() and cache.stat().st_size <= 65536:
        data = cache.read_bytes()
        if hashlib.sha256(data).hexdigest() == value['provider']['caSHA256']: return data
    url = value['provider']['caURL']
    if not url.startswith('https://raw.githubusercontent.com/NextendoNetwork/Prelude-Nextendo/'):
        raise ValueError('The provider CA must come from its official source')
    request = urllib.request.Request(url, headers={'User-Agent': 'NX-Port-Studio'})
    with urllib.request.urlopen(request, timeout=15) as response: encoded = response.read(65537)
    if len(encoded) > 65536: raise ValueError('Provider CA exceeds its bounds')
    match = re.fullmatch(rb'\s*-----BEGIN CERTIFICATE-----\s*([A-Za-z0-9+/=\r\n]+)\s*-----END CERTIFICATE-----\s*', encoded)
    if not match: raise ValueError('Expected exactly one public provider certificate')
    der = base64.b64decode(re.sub(rb'\s', b'', match[1]), validate=True)
    if hashlib.sha256(der).hexdigest() != value['provider']['caSHA256']:
        raise ValueError('The public provider CA integrity check failed')
    cache.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if not cache.is_symlink():
        import tempfile
        with tempfile.NamedTemporaryFile(dir=cache.parent, prefix='.ca-', delete=False) as out:
            temporary = Path(out.name)
            try: out.write(der); out.close(); temporary.chmod(0o600); temporary.replace(cache)
            finally: temporary.unlink(missing_ok=True)
    return der


def rules(value, title_id, protocol=None):
    title_id = title_id.lower()
    if not re.fullmatch('[0-9a-f]{16}', title_id) or int(title_id, 16) == 0: raise ValueError('Invalid game title identity')
    families = value.get('titleFamilies', {})
    family = protocol or families.get(title_id, 'nex')
    items = list(value['base']) + value.get('families', {}).get(family, []) + value.get('titles', {}).get(title_id, [])
    seen, output = set(), []
    for item in items:
        kind, host = item['match'], item['host'].lower()
        if kind not in ('exact', 'suffix', 'label') or len(host) > 253:
            raise ValueError('Invalid service route pattern')
        pattern = host.replace('*', 'x')
        if not re.fullmatch(r'[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?', pattern) or '..' in pattern:
            raise ValueError('Invalid service route hostname')
        if (kind == 'label' and host.count('*') != 1) or (kind != 'label' and '*' in host):
            raise ValueError('Invalid service label wildcard')
        if (kind, host) in seen: continue
        seen.add((kind, host))
        if item['server'] == 'public-dns':
            # A provider service under its own public name (a signed game adapter names it directly). The host
            # admits and resolves only this exact name with the system resolver; its certificate is the
            # service's own publicly trusted one, so the route carries no address, peer or provider CA.
            if kind != 'exact' or item.get('tls'): raise ValueError('A public-DNS route is one exact name without a provider CA')
            output.append('\t'.join([kind, host, '@dns', '-', '-', '-'])); continue
        address = value['provider'][item['server']]
        secure = item.get('secureAddress', False)
        if secure is not False and (secure is not True or kind != 'exact' or not item.get('tls')):
            raise ValueError('A secure-server address belongs to one exact TLS name')
        if 'pin' in item:
            # A provider endpoint whose certificate is self-signed rather than issued by the provider CA. Its
            # exact DER is enrolled in the contract and the host accepts only those bytes for this one name,
            # with its own SNI (docs/reference/services.md, a private endpoint with no CA-authenticated name).
            if kind != 'exact' or not item.get('tls'): raise ValueError('A pinned route is one exact TLS name')
            pinned(value, item['pin'])
            files = [item['pin'] + '.der', item['pin']]
            output.append('\t'.join(['pinned-exact', host, address, host] + files))
        else:
            files = ['provider-ca.der', value['provider']['caSHA256']]
            output.append('\t'.join([kind, host, address] + (['@host'] + files if item['tls'] else ['-', '-', '-'])))
        if secure:
            # The NEX secure server this service hands the game to, named by its address: TLS to that address
            # keeps this exact name as its peer and SNI, with the same pin or provider CA (docs/reference/services.md,
            # NEX secure-server handoff). It admits only the provider's own address, never another numeric name.
            if ('address', address) in seen: raise ValueError('Two services claim one secure-server address')
            seen.add(('address', address))
            output.append('\t'.join(['pinned-address' if 'pin' in item else 'address', address, address, host] + files))
    if not 0 < len(output) <= 128: raise ValueError('Invalid service route count')
    return 'NXNEXTENDO_ROUTES_2\n' + '\n'.join(output) + '\n'


def pin_files(value, text):
    """The certificate files a profile's pinned routes name: {'<sha256>.der': DER bytes}."""
    rows = [line.split('\t') for line in text.splitlines()[1:]]
    return {row[4]: pinned(value, row[5]) for row in rows if row[0] == 'pinned-exact'}


def prepare(repository, title_id, destination, protocol=None, ca=None):
    value = contract(repository); ca = provider_ca(value) if ca is None else ca
    if hashlib.sha256(ca).hexdigest() != value['provider']['caSHA256']: raise ValueError('Invalid provider CA')
    text = rules(value, title_id, protocol)
    files = {'routes.tsv': text.encode(), 'provider-ca.der': ca, **pin_files(value, text)}
    manifest = {'formatVersion': 1, 'titleID': title_id.lower(), 'protocol': protocol,
                'identity': value.get('identities', {}).get(title_id.lower(), {'account':'pid','friends':'pid'}),
                'routeCount': len(text.splitlines()) - 1,
                'files': {name: hashlib.sha256(data).hexdigest() for name, data in files.items()}}
    files['manifest.json'] = (json.dumps(manifest, sort_keys=True) + '\n').encode()
    destination = Path(destination)
    if destination.is_symlink(): raise ValueError('The service profile must not be a symbolic link')
    destination.mkdir(parents=True, exist_ok=True, mode=0o700)
    for name, data in files.items():
        path = destination / name
        if path.is_symlink(): raise ValueError('A service profile file must not be a symbolic link')
        temporary = destination / ('.' + name + '.partial')
        if temporary.exists() or temporary.is_symlink(): raise ValueError('A service profile preparation is already in progress')
        try:
            with temporary.open('xb') as output: output.write(data)
            temporary.chmod(0o600); temporary.replace(path)
        finally: temporary.unlink(missing_ok=True)
    return destination


def stage(source, destination, title_id):
    """Stage only a complete public profile, never arbitrary configuration files."""
    source, destination = Path(source), Path(destination)
    if source.is_symlink(): raise ValueError('Unexpected Nextendo profile contents')
    path = source / 'manifest.json'
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 65536: raise ValueError('Invalid Nextendo profile file')
    manifest = json.loads(path.read_bytes())
    if manifest.get('formatVersion') != 1 or manifest.get('titleID') != title_id.lower():
        raise ValueError('Nextendo profile belongs to another game')
    value = contract(Path(__file__).resolve().parents[2])
    expected = rules(value, title_id, manifest.get('protocol'))
    pins = pin_files(value, expected)
    names = {'routes.tsv', 'provider-ca.der', 'manifest.json', *pins}
    if {p.name for p in source.iterdir()} != names or set(manifest.get('files', {})) != names - {'manifest.json'}:
        raise ValueError('Unexpected Nextendo profile contents')
    data = {}
    for name in names:
        path = source / name
        if path.is_symlink() or not path.is_file() or path.stat().st_size > 65536:
            raise ValueError('Invalid Nextendo profile file')
        data[name] = path.read_bytes()
    for name in names - {'manifest.json'}:
        if hashlib.sha256(data[name]).hexdigest() != manifest['files'][name]:
            raise ValueError('Incomplete Nextendo profile integrity')
    if manifest.get('identity') != value.get('identities', {}).get(title_id.lower(), {'account':'pid','friends':'pid'}):
        raise ValueError('Invalid service identity namespace')
    if hashlib.sha256(data['provider-ca.der']).hexdigest() != value['provider']['caSHA256'] or data['routes.tsv'] != expected.encode() \
            or any(data[name] != der for name, der in pins.items()):
        raise ValueError('The profile does not match the public service contract')
    destination.mkdir(parents=True, exist_ok=True)
    for name in names: (destination / name).write_bytes(data[name])
    return destination


def client_id():
    """The registered Nextendo application client ID for in-game sign-in: DM_NEXTENDO_CLIENT_ID, else the one saved in Studio's Nextendo page.
    Mac apps (dm/mac/pack_app.py) and iOS projects (build_ipa_from_nsp.py) read it here, so a port built outside Studio offers sign-in too.
    It identifies the OAuth application (PKCE, no secret), so the app can link an account without Studio. None when unset or malformed."""
    value = os.environ.get('DM_NEXTENDO_CLIENT_ID')
    if value is None:
        try: value = subprocess.run(['defaults', 'read', 'org.nxnative.portstudio', 'nextendoClientID'], capture_output=True, text=True, timeout=10).stdout
        except (OSError, subprocess.SubprocessError): value = ''
    value = value.strip()
    return value if re.fullmatch(r'[A-Za-z0-9._-]{1,256}', value) and value not in ('nextendo-emulator', 'unregistered') else None


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('repository', type=Path); parser.add_argument('title_id'); parser.add_argument('destination', type=Path)
    parser.add_argument('--protocol')
    args = parser.parse_args()
    try: print(prepare(args.repository, args.title_id, args.destination, args.protocol))
    except (OSError, ValueError) as error: raise SystemExit('Nextendo services could not be prepared: ' + str(error)) from None
