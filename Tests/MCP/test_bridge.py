import base64
import json
import os
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch
import uuid

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Tools/MCP"))
import bridge
import provision
import renew


class Phone:
    def __init__(self, root, token):
        ctx = ssl.create_default_context(cafile=str(root / "cert.pem"))
        raw = socket.create_connection(("127.0.0.1", bridge.PORT), timeout=3)
        self.s = ctx.wrap_socket(raw, server_hostname="127.0.0.1")
        self.stream = self.s.makefile("rb")
        self.send(token=token)

    def send(self, **msg):
        self.s.sendall(json.dumps(msg).encode() + b"\n")

    def read(self):
        while True:
            line = self.stream.readline()
            if not line:
                return None
            msg = json.loads(line)
            if msg.get("ping"):
                self.send(pong=True)
            else:
                return msg

    def close(self):
        self.stream.close()
        self.s.close()


class BridgeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name) / ".mobile-dive"
        cls.token = json.loads(provision.provision(cls.root, "127.0.0.1"))["token"]

    def setUp(self):
        self.enterContext(patch.object(bridge, "ROOT", self.root))
        self.server = bridge.Server()
        self.addCleanup(self.server.tool, "stop", {})

    def wait(self, state):
        for _ in range(150):
            if self.server.link.state == state:
                return
            time.sleep(0.01)
        self.fail("state timeout")

    def phone(self, token=None):
        listen = self.server.tool("listen", {})
        self.assertFalse(listen["isError"])
        phone = Phone(self.root, token or self.token)
        self.addCleanup(phone.close)
        if token is None:
            self.assertTrue(listen["content"][0]["text"].endswith(phone.read()["code"]))
            self.assertTrue(self.server.tool("screen", {})["isError"])
            phone.send(approved=True)
            self.wait("connected")
        return phone

    def test_public_provision(self):
        for host in ("0.0.0.0", "127.0.0.1", "10.0.0.1", "224.0.0.1", "169.254.1.1"):
            with self.assertRaises(ValueError):
                bridge.public_host(host)
        with self.assertRaises(ValueError):
            bridge.local("1.1.1.1")
        with patch.object(subprocess, "run") as ssh:
            ssh.return_value.stdout = "rsa256:" + "a" * 64
            phone = json.loads(provision.provision(self.root, "1.1.1.1", "test", "/srv/dive"))
            self.assertTrue(phone["internet"])
            self.assertNotIn(phone["token"], str(ssh.call_args))
            self.assertEqual(ssh.call_args.kwargs["input"],
                             bridge.hashlib.sha256(phone["token"].encode()).hexdigest())

    def test_public_probe(self):
        path = self.root / "server.json"
        original = path.read_text()
        self.addCleanup(path.write_text, original)
        path.write_text(json.dumps(dict(json.loads(original), internet=True)))
        self.enterContext(patch.object(bridge, "public_host", return_value="127.0.0.1"))
        bad = self.phone("wrong")
        self.assertIsNone(bad.read())
        good = Phone(self.root, self.token)
        self.addCleanup(good.close)
        self.assertEqual(good.read()["code"], self.server.link.code)
        good.send(approved=True)
        self.wait("connected")

    def test_session_expiry(self):
        self.assertEqual((bridge.LISTEN_SECONDS, bridge.IDLE_SECONDS, bridge.SESSION_SECONDS),
                         (600, 1800, 10800))
        self.enterContext(patch.object(bridge, "SESSION_SECONDS", 0.3))
        self.phone()
        self.wait("closed")

    def test_listen_expiry(self):
        self.enterContext(patch.object(bridge, "LISTEN_SECONDS", 0.2))
        self.assertFalse(self.server.tool("listen", {})["isError"])
        self.wait("closed")

    def test_idle_expiry(self):
        self.enterContext(patch.object(bridge, "IDLE_SECONDS", 0.25))
        self.phone()
        self.wait("closed")

    def test_renewal(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "identity"
            phone = json.loads(provision.provision(root, "127.0.0.1"))
            cert = root / "cert.pem"
            before = cert.read_bytes()
            self.assertEqual(renew.renew(root), "current")
            self.assertEqual(before, cert.read_bytes())
            with patch.object(renew, "WINDOW", 31 * 86400):
                self.assertEqual(renew.renew(root), "renewed")
            self.assertNotEqual(before, cert.read_bytes())
            self.assertEqual(renew.key_pin(cert), phone["pin"])
            self.assertEqual(renew.renew(root), "current")
            after = cert.read_bytes()
            config = root / "openssl.cnf"
            config.write_text(config.read_text().replace("127.0.0.1", "127.0.0.2"))
            with self.assertRaises(subprocess.CalledProcessError):
                renew.renew(root, force=True)
            self.assertEqual(after, cert.read_bytes())
            (root / "renew.pin").write_text("wrong")
            with self.assertRaises(ValueError):
                renew.renew(root, force=True)
            self.assertEqual(after, cert.read_bytes())

    def test_renewal_busy(self):
        self.phone()
        with self.assertRaises(BlockingIOError):
            renew.renew(self.root, force=True)

    def test_auth(self):
        self.phone("wrong")
        self.wait("closed")
        self.assertTrue(self.server.tool("screen", {})["isError"])

    def test_exclusive_stop(self):
        phone = self.phone()
        other = bridge.Server()
        self.assertTrue(other.tool("listen", {})["isError"])
        self.server.tool("stop", {})
        self.assertIsNone(phone.read())
        self.assertFalse(other.tool("listen", {})["isError"])
        other.tool("stop", {})

    def test_disconnect_mid_command(self):
        phone = self.phone()
        thread = threading.Thread(target=lambda: (phone.read(), phone.close()))
        thread.start()
        self.assertTrue(self.server.tool("screen", {})["isError"])
        thread.join()
        self.wait("closed")

    def test_fixed_failure_reasons(self):
        phone = self.phone()
        def device():
            for reason in ("app_unavailable", "view_invalidated", "screen_changed", "not_approved", "target_changed",
                           "delivery_unconfirmed", "untrusted device text"):
                request = phone.read()
                phone.send(seq=request["seq"], ok=False, reason=reason)

        worker = threading.Thread(target=device, daemon=True)
        worker.start()
        for expected in ("app_unavailable", "view_invalidated", "screen_changed", "not_approved", "target_changed",
                         "delivery_unconfirmed", "denied_or_stale"):
            response = self.server.tool("screen", {})
            self.assertTrue(response["isError"])
            self.assertEqual(response["content"][0]["text"], expected)
        worker.join(2)
        self.assertFalse(worker.is_alive())

    def test_frames(self):
        phone = self.phone()
        jpeg = base64.b64encode(b"\xff\xd8mock").decode()
        seen = []

        def device():
            for seq in range(1, 12):
                command = phone.read()
                seen.append(command)
                phone.send(seq=seq, ok=seq != 3, frame=str(uuid.uuid4()).upper(), jpeg=jpeg, items=[])

        worker = threading.Thread(target=device, daemon=True)
        worker.start()
        call = self.server.tool
        for op, args in [("tap", dict(x=0, y=0.4)), ("swipe", dict(x=0.1, y=0.2, u=0.2, v=0.7)),
                         ("type", dict(text="mock input")), ("open", dict(app="계산기"))]:
            screen = call("screen", {})["content"]
            self.assertEqual(screen[1]["data"], jpeg)
            args["frame"] = screen[0]["text"].split()[1]
            if op == "tap":
                self.assertFalse(call("controls", dict(frame=args["frame"]))["isError"])
            self.assertEqual(call(op, args)["isError"], op == "tap")
            self.assertTrue(call(op, args)["isError"])
        call("screen", {})
        expired = self.server.link.frame
        self.server.link.until = 0
        self.assertTrue(call("open", dict(frame=expired, app="Clock"))["isError"])
        self.assertTrue(call("screen", {})["content"])
        worker.join(2)
        self.assertEqual(next(m["app"] for m in seen if m["op"] == "open"), "계산기")
        self.assertEqual([m["seq"] for m in seen], list(range(1, 12)))

    def test_validation(self):
        for ip in ("0.0.0.0", "8.8.8.8", "::", "localhost", "100.64.0.1"):
            with self.assertRaises(ValueError):
                bridge.local(ip)
        frame = str(uuid.uuid4()).upper()
        for bad in (True, 1, -1, float("nan"), "0"):
            self.assertFalse(bridge.valid("tap", dict(x=bad, y=0, frame=frame)))
        for bad in ("", "\n", "가" * 43):
            self.assertFalse(bridge.valid("type", dict(frame=frame, text=bad)))
        self.assertFalse(bridge.valid("screen", dict(confirm=True)))

    def test_stdio_stop_during_approval(self):
        env = dict(os.environ, HOME=str(self.root.parent))
        with subprocess.Popen([sys.executable, "-B", bridge.__file__], env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True) as proc:
            def send(i, name, **args):
                proc.stdin.write(json.dumps(dict(jsonrpc="2.0", id=i, method="tools/call",
                                                 params=dict(name=name, arguments=args))) + "\n")
                proc.stdin.flush()

            def read():
                return json.loads(proc.stdout.readline())["result"]

            send(1, "listen")
            self.assertFalse(read()["isError"])
            phone = Phone(self.root, self.token)
            self.addCleanup(phone.close)
            phone.read()
            phone.send(approved=True)
            for _ in range(50):
                send(2, "status")
                if read() == bridge.result("connected"):
                    break
                time.sleep(0.02)
            else:
                self.fail("approval timeout")
            send(3, "screen")
            frame = str(uuid.uuid4()).upper()
            phone.send(seq=phone.read()["seq"], ok=True, frame=frame, jpeg="/9g=")
            self.assertFalse(read()["isError"])
            send(4, "type", frame=frame, text="private mock")
            self.assertEqual(phone.read()["op"], "type")
            send(5, "stop")
            self.assertTrue(read()["isError"])
            self.assertEqual(read(), bridge.result("closed"))
            self.assertIsNone(phone.read())
            out, err = proc.communicate(timeout=3)
            self.assertEqual((out, err), ("", ""))

    def test_stdio(self):
        requests = [dict(jsonrpc="2.0", id=i, method=m) for i, m in
                    enumerate(["initialize", "tools/list", "tools/call"])]
        requests[-1]["params"] = dict(name="status")
        requests.append(dict(jsonrpc="2.0", method="notifications/initialized"))
        lines = "".join(json.dumps(r) + "\n" for r in requests)
        proc = subprocess.run([sys.executable, bridge.__file__], capture_output=True,
                              input=lines, text=True, timeout=5, env=dict(os.environ, HOME=str(self.root.parent)))
        self.assertEqual(proc.stderr, "")
        replies = [json.loads(line)["result"] for line in proc.stdout.splitlines()]
        self.assertEqual(len(replies), 3)
        self.assertEqual({t["name"] for t in replies[1]["tools"]}, set(bridge.TOOLS))
        self.assertEqual(replies[2], bridge.result("closed"))
