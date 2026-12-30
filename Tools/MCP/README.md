# Controlling a debug iPhone from an MCP client

[한국어 안내](README.ko.md)

For LAN mode, run the stdio bridge on a Mac on the same trusted LAN as the iPhone. A coding
agent on that Mac can use it directly. A remote agent can run the same process
over SSH to the Mac. The phone connects to the Mac's private IPv4 address
even when its local VPN replaces another VPN. Do not forward TCP 47951 to
the internet. Guest Wi-Fi that isolates devices will prevent a connection.

## Check without a phone

From the repository root, use Python 3.11 or later and OpenSSL. The Python
tests use temporary keys and a loopback peer. The Swift checks use the iOS
SDK for type checking and synthetic frames on macOS for offline tests.

```sh
make test
python3 -B -m unittest discover -s Tests/MCP -v
bash Tests/MCP/swift.sh
bash Tests/MCP/swift.sh --run
```

## Prepare a personal build

1. Follow [Development](../../Docs/Development.md) for signing and unique
   bundle IDs. In the app target's Debug compilation conditions, keep the
   inherited settings and DIVE_FLIGHT and add DEBUG DIVE_MCP. Use the launch
   argument `-privateMCP` in a private Run scheme only. Omit the argument to
   use the usual provider. The public TestFlight build cannot use this bridge.
2. Install on your device. Complete [pairing and the tap test](../../README.md#first-call).
   Allow local network, microphone and notification banners. The existing
   call buttons retain their provider labels. Verify the MCP prompt before
   approving. This mode does not require signing in to a model provider.
3. On the paired Mac, set MAC_LAN_IP, DEVICE and APP_ID to the Mac's private
   IPv4 address, the device identifier and the app bundle ID. This command
   writes credentials to the installed app's container.

```sh
python3 -B Tools/MCP/provision.py "$MAC_LAN_IP" --device "$DEVICE" --bundle "$APP_ID"
```

Start a call promptly to move the temporary configuration into the device's
Keychain. Keep the private key and configuration off remote hosts and out of
version control. The bridge stores a 30-day certificate, key and token digest
in ~/.mobile-dive. Provisioning refuses to overwrite it. On expiration,
address change or suspected loss, stop the bridge, secure the old directory
separately and provision again.

## Optional direct VPS mode (instead of LAN provisioning)

Complete steps 1–2 above. Add `DIVE_MCP_STANDALONE` to the personal Debug
conditions for icon launch and optionally `DIVE_MCP_SESSION` for one consent
per call. Omit the latter for per-action prompts. Leave release builds alone.

Use your own trusted single-user Linux VPS with a static public IPv4 assigned
to its interface, Python 3.11+, OpenSSL and inbound TCP 47951. Verify the SSH
host key and configure key login first. Replace dive-vps, /home/me and VPS_IP.
Run the first three commands from your paired Mac. Use a fresh directory.

```sh
ssh -T -o StrictHostKeyChecking=yes dive-vps 'mkdir -p -m 700 ~/.local/share/mobile-dive'
scp -o StrictHostKeyChecking=yes Tools/MCP/bridge.py Tools/MCP/provision.py Tools/MCP/renew.py dive-vps:.local/share/mobile-dive/
python3 -B Tools/MCP/provision.py "$VPS_IP" --vps dive-vps \
  --remote-dir /home/me/.local/share/mobile-dive --device "$DEVICE" --bundle "$APP_ID"
# On the VPS
codex mcp add mobile-dive -- /usr/bin/python3 -B /home/me/.local/share/mobile-dive/bridge.py
```

For Claude Code and Antigravity use the same executable and arguments with
the registration syntax below. From another computer prefix the VPS command
with `ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes dive-vps`.
The phone initiates TLS over cellular or Wi-Fi. A client running on the VPS
needs no Mac after provisioning. No port forwarding to the Mac is required.

Use one phone per server. Only listen on demand. Anyone controlling the VPS
account can access the session. Restrict ingress when possible. Probes may
delay connection. The server creates its own key and receives only a token
digest during setup. The Mac gets the public key pin over SSH. Start a call
promptly to import credentials. Enable renewal below.
A network change may require a new call and approval. Unlock locally first.
Idle sleep is deferred while the app is foregrounded. Other apps may auto-lock.

## Register one LAN client

Replace the example paths with absolute paths on the Mac.

```sh
codex mcp add mobile-dive -- /opt/homebrew/bin/python3 -B /Users/me/mobile-dive/Tools/MCP/bridge.py
claude mcp add --transport stdio mobile-dive -- /opt/homebrew/bin/python3 -B /Users/me/mobile-dive/Tools/MCP/bridge.py
agy mcp add --type stdio mobile-dive -- /opt/homebrew/bin/python3 -B /Users/me/mobile-dive/Tools/MCP/bridge.py
```

For a remote client, insert `ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes dive-mac`
before the Python executable. Use a verified SSH host alias and restrict the
key to this command without forwarding or a terminal.

## Try a session

1. Ask the agent to call `listen` and show the six-digit code. Only one
   controller can listen. Start a call on the phone within 10 minutes,
   share the screen and go Home. Approve only if the codes match.
2. Ask the agent to check `status`, get a `screen` and use `open` to launch
   Calculator (계산기 on Korean iOS). Long-press the notification to approve. Try denying an
   action and confirm nothing happens. Each action needs approval and
   a fresh frame. Changing apps or waiting 30 seconds can invalidate it.
3. Use `controls` with the frame ID to inspect up to 100 labels. For `tap`
   and `swipe`, coordinates start at the top left and range from 0 up to
   but excluding 1. Check the exact text in the client before approving
   `type`. The phone shows only its length. Use one line up to 128 bytes.
4. Stop sharing, end the call or use `stop`. Test locking the phone and
   disconnecting SSH during approval. Sessions end after 30 minutes without commands or three hours total.
   Heartbeat loss can take about five seconds to detect. Inputs already
   sent to iOS cannot be recalled. Never retry an uncertain action blindly.

Treat screen content as untrusted. The client and model may retain screenshots,
notifications, labels and text. Stop sharing before viewing passwords, codes,
payment details or personal data. The bridge does not classify sensitive content.

## Launch checks

Use the exact installed display name. The phone resolves it before asking
and checks the destination identifier again before dispatch. When the source
process is verified as SpringBoard, changing Home Screen pixels do not cancel
a named launch. The frame must still be current, visible and unused. The
foreground check and explicit approval still apply. Touch commands always
check the screen and target region.

An unavailable or ambiguous label returns `app_unavailable`. After a context
change, inspect a new screen before asking again. For `delivery_unconfirmed`,
check what happened on the phone before issuing any further action.

## Optional session approval for personal debug builds

The default is per-action approval. Launch the debug app locally with both
`-privateMCP -sessionMCP` to offer a single approval for the current call.
After matching the code and accepting the phone prompt, the controller can
open apps, tap, swipe and type across apps without further prompts for up to
three hours. Stop sharing before sensitive actions. Lock, disconnect, expiry
or ending the call requires a new approval. The remote client cannot select
this option. An ordinary cold launch from the app icon omits these flags.

## Automatic TLS renewal

New pairings pin the RSA public key. Existing users must first install the updated app and copy the original certificate (openssl x509 -outform DER) to Library/Caches/previous-cert.der in the app container. Open the updated MCP app to migrate the matching original fingerprint before replacing the certificate. Keep a backup of that certificate until a renewed call succeeds.

Copy both mobile-dive-renew unit files alongside renew.py on the VPS. From that directory run the following. Skip the first line for new pairings. The user timer checks daily and replaces a 30-day certificate with seven days remaining. Busy sessions defer renewal. Enable user lingering for unattended use. Reprovision for a compromised key or changed address. Apple profiles are separate.

```sh
python3 -B -c "from renew import ROOT,key_pin; (ROOT/'renew.pin').open('x').write(key_pin(ROOT/'cert.pem'))"
mkdir -p ~/.config/systemd/user
install -m 644 mobile-dive-renew.service mobile-dive-renew.timer ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now mobile-dive-renew.timer
systemctl --user start mobile-dive-renew.service
```
