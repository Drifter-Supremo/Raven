#!/usr/bin/env python3
"""Sign this locally built app with one persistent, private development identity.
No Apple account, network request, global certificate trust, or privacy grant is used.
"""
from pathlib import Path
import os, re, secrets, subprocess, sys

ROOT = Path(__file__).resolve().parent.parent
STATE = ROOT / '.local-signing'
NAME = 'Smart Clipboard Development'
KEYCHAIN = STATE / 'signing.keychain-db'
APP = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / 'build.noindex/Raven.app'
os.umask(0o077)
if not APP.is_dir():
    raise SystemExit('Build the app before signing it.')
STATE.mkdir(mode=0o700, exist_ok=True)
STATE.chmod(0o700)

def run(args):
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode:
        # Don't include argv: it can contain this isolated keychain's password.
        raise RuntimeError(result.stderr.strip() or result.stdout.strip() or 'Local code signing failed')
    return result.stdout

if not KEYCHAIN.exists():
    password = secrets.token_urlsafe(32)
    (STATE / 'password').write_text(password)
    (STATE / 'openssl.cnf').write_text('''[req]
distinguished_name=dn
x509_extensions=extensions
prompt=no
[dn]
CN=Smart Clipboard Development
[extensions]
basicConstraints=critical,CA:TRUE
keyUsage=critical,digitalSignature,keyCertSign
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
authorityKeyIdentifier=keyid:always
''')
    run(['/usr/bin/openssl', 'req', '-new', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '3650',
         '-config', str(STATE / 'openssl.cnf'), '-keyout', str(STATE / 'key.pem'), '-out', str(STATE / 'certificate.pem')])
    run(['/usr/bin/openssl', 'pkcs12', '-export', '-inkey', str(STATE / 'key.pem'), '-in', str(STATE / 'certificate.pem'),
         '-out', str(STATE / 'identity.p12'), '-passout', 'file:' + str(STATE / 'password')])
    # Restore the original search list even if creating the isolated keychain fails.
    keys = re.findall(r'"([^"]+)"', run(['/usr/bin/security', 'list-keychains', '-d', 'user']))
    try:
        run(['/usr/bin/security', 'create-keychain', '-p', password, str(KEYCHAIN)])
    finally:
        run(['/usr/bin/security', 'list-keychains', '-d', 'user', '-s', *keys])
    run(['/usr/bin/security', 'unlock-keychain', '-p', password, str(KEYCHAIN)])
    run(['/usr/bin/security', 'import', str(STATE / 'identity.p12'), '-k', str(KEYCHAIN), '-P', password, '-T', '/usr/bin/codesign'])
    # The imported key stays only in the encrypted isolated keychain.
    (STATE / 'key.pem').unlink()
    (STATE / 'identity.p12').unlink()

password = (STATE / 'password').read_text().strip()
run(['/usr/bin/security', 'unlock-keychain', '-p', password, str(KEYCHAIN)])
fingerprint = run(['/usr/bin/openssl', 'x509', '-in', str(STATE / 'certificate.pem'), '-noout', '-fingerprint', '-sha1']).strip().split('=')[1].replace(':', '')
constraint = 'identifier "com.senceretucker.smartclipboard" and certificate leaf = H"' + fingerprint + '"'
run(['/usr/bin/codesign', '--force', '--sign', NAME, '--keychain', str(KEYCHAIN), '--timestamp=none',
     '--identifier', 'com.senceretucker.smartclipboard', '--requirements', '=designated => ' + constraint, str(APP)])
run(['/usr/bin/codesign', '--verify', '--deep', '--strict', '-R', '=' + constraint, str(APP)])
print('Verified app identity is bound to its persistent local signing certificate.')
