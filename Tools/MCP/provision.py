"""Prepare a private, per-installation TLS identity outside the repository."""
import hashlib
import json
import os
import secrets
import ssl
import subprocess
import argparse
import tempfile
from pathlib import Path

from bridge import ROOT, local


def provision(root, host):
    host = local(host)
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
    der = ssl.PEM_cert_to_DER_cert(cert.read_text())
    token = secrets.token_hex(32)
    verifier = hashlib.sha256(token.encode()).hexdigest()
    (root / "server.json").write_text(json.dumps(dict(host=host, verifier=verifier)))
    return json.dumps(dict(host=host, pin=hashlib.sha256(der).hexdigest(), token=token))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("host")
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    args = parser.parse_args()
    os.umask(0o077)
    with tempfile.TemporaryDirectory() as folder:
        payload = Path(folder) / "phone.json"
        payload.write_text(provision(ROOT, args.host))
        subprocess.run(["xcrun", "devicectl", "device", "copy", "to", "--quiet",
                        "--device", args.device, "--domain-type", "appDataContainer",
                        "--domain-identifier", args.bundle, "--source", payload,
                        "--destination", "Library/Caches/phone.json"], check=True)
