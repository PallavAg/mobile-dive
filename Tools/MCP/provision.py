"""Prepare a private, per-installation TLS identity outside the repository."""
import hashlib
import json
import os
import re
import shlex
import sys
import secrets
import subprocess
import argparse
import tempfile
from pathlib import Path

from bridge import ROOT, local, public_host
from renew import key_pin


def identity(root, host, verifier, internet):
    host = (public_host if internet else local)(host)
    if not re.fullmatch("[0-9a-f]{64}", verifier):
        raise ValueError("Invalid verifier")
    root.mkdir(mode=0o700)
    # Separate file for compatibility with the LibreSSL shipped on macOS.
    config = root / "openssl.cnf"
    config.write_text(f"""[req]
prompt=no
distinguished_name=dn
x509_extensions=ext
[dn]
CN=Mobile Dive
[ext]
subjectAltName=IP:{host}
basicConstraints=critical,CA:FALSE
extendedKeyUsage=serverAuth
keyUsage=critical,digitalSignature,keyEncipherment
""")
    cert = root / "cert.pem"
    subprocess.run(["openssl", "req", "-newkey", "rsa:3072", "-nodes", "-x509",
                    "-sha256", "-days", "30", "-config", config,
                    "-keyout", root / "key.pem", "-out", cert],
                   stderr=subprocess.DEVNULL, check=True)
    pin = key_pin(cert)
    (root / "renew.pin").write_text(pin)
    settings = dict(host=host, verifier=verifier, internet=internet)
    (root / "server.json").write_text(json.dumps(settings))
    return pin


def provision(root, host, vps=None, remote_dir=None):
    token = secrets.token_hex(32)
    verifier = hashlib.sha256(token.encode()).hexdigest()
    if vps:
        host = public_host(host)
        if not remote_dir or not Path(remote_dir).is_absolute():
            raise ValueError("Specify the absolute --remote-dir on the VPS")
        command = shlex.join(["python3", "-B", str(Path(remote_dir) / "provision.py"),
                              host, "--init-public"])
        result = subprocess.run(["ssh", "-T", "-o", "BatchMode=yes", "-o",
                                 "StrictHostKeyChecking=yes", "--", vps, command],
                                input=verifier, stdout=subprocess.PIPE, text=True, check=True)
        pin = result.stdout.strip()
        if not re.fullmatch("rsa256:[0-9a-f]{64}", pin):
            raise ValueError("Invalid server pin")
    else:
        host = local(host)
        pin = identity(root, host, verifier, False)
    return json.dumps(dict(host=host, pin=pin, token=token, internet=bool(vps)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("host")
    parser.add_argument("--device")
    parser.add_argument("--vps")
    parser.add_argument("--remote-dir")
    parser.add_argument("--init-public", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--bundle")
    args = parser.parse_args()
    os.umask(0o077)
    if args.init_public:
        print(identity(ROOT, args.host, sys.stdin.read(65), True))
        sys.exit()
    if not args.device or not args.bundle or bool(args.vps) != bool(args.remote_dir):
        parser.error("Provide --device and --bundle. For public mode add --vps and --remote-dir.")
    with tempfile.TemporaryDirectory() as folder:
        payload = Path(folder) / "phone.json"
        payload.write_text(provision(ROOT, args.host, args.vps, args.remote_dir))
        subprocess.run(["xcrun", "devicectl", "device", "copy", "to", "--quiet",
                        "--device", args.device, "--domain-type", "appDataContainer",
                        "--domain-identifier", args.bundle, "--source", payload,
                        "--destination", "Library/Caches/phone.json"], check=True)
