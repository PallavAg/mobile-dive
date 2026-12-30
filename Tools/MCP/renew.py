"""Renew a key-pinned Mobile Dive TLS certificate without rotating its key."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import ssl
import subprocess
import tempfile

ROOT = Path.home() / ".mobile-dive"
WINDOW = 7 * 86400


def openssl(*args, data=None):
    return subprocess.run(["openssl", *args], input=data, check=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout


def key_pin(cert):
    pem = openssl("x509", "-in", cert, "-pubkey", "-noout")
    der = openssl("rsa", "-pubin", "-RSAPublicKey_out", "-outform", "DER", data=pem)
    return "rsa256:" + hashlib.sha256(der).hexdigest()


def renew(root, force=False):
    if root.stat().st_uid != os.getuid() or root.stat().st_mode & 0o077:
        raise PermissionError("Expected a private directory")
    with (root / "server.json").open() as lease:
        # A stable inode also coordinates with the bridge during atomic swaps.
        fcntl.flock(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
        host = json.load(lease)["host"]
        cert, key = root / "cert.pem", root / "key.pem"
        current = key_pin(cert)
        if (root / "renew.pin").read_text().strip() != current:
            raise ValueError("Unexpected server key")
        if not force and subprocess.run(
            ["openssl", "x509", "-in", cert, "-checkend", str(WINDOW), "-noout"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False
        ).returncode == 0:
            return "current"
        with tempfile.TemporaryDirectory(dir=root) as folder:
            candidate = Path(folder) / "cert.pem"
            openssl("req", "-new", "-x509", "-key", key, "-sha256", "-days", "30",
                    "-config", root / "openssl.cnf", "-out", candidate)
            candidate.chmod(0o600)
            if key_pin(candidate) != current:
                raise ValueError("Key mismatch")
            ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER).load_cert_chain(candidate, key)
            openssl("verify", "-trusted", candidate, "-verify_ip", host,
                    "-purpose", "sslserver", candidate)
            openssl("x509", "-in", candidate, "-checkend", str(29 * 86400), "-noout")
            os.replace(candidate, cert)
        return "renewed"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--force", action="store_true", help="renew early for a migration test")
    args = parser.parse_args()
    os.umask(0o077)
    try:
        print(renew(ROOT, args.force))
    except BlockingIOError:
        print("busy; retry on the next scheduled run")
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError):
        raise SystemExit("Renewal failed. Existing certificate preserved. Check configuration and key.")
