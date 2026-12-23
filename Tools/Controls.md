# Mobile Dive in Control Center

Follow [Development](../Docs/Development.md) for the toolchain and first build.
`make prepare` includes the Control Center button and Live Activity by default.
Open `build/TestFlight/src/MobileDive.xcodeproj`, sign all three targets and
build the MobileDive scheme. For a fork, use the app's bundle identifier
with the `.Controls` suffix for DiveControls in `iOS/Controls.yml`.

To build just the app and VPN extension, run `DIVE_CONTROLS=0 make prepare`.
Both configurations generate the same project path. Use the same
`DIVE_CONTROLS=0` setting when running `Tests/Flight/archive.py` for that build.

Keep the Skydive symbol in the extension's asset catalog. Its three source
glyphs (`Ultralight-S`, `Regular-S` and `Black-S`) let iOS interpolate the
requested size and weight. A single `Regular-M` glyph compiled and appeared
in a Mac preview but left the button blank in Control Center on iOS 27.2.
Check the gallery and the installed button after closing and reopening
Control Center. Neither check requires starting a call.

Finish setup in Mobile Dive first, including the local VPN, sign-in and
microphone permission. Allow Live Activities for Mobile Dive. On trusted
Wi-Fi, open Control Center, tap **+ → Add a Control** and choose **Mobile Dive**.

1. Start on the Home Screen or a screen you are comfortable sharing. Tap
   the control and dismiss Control Center if it stays open.
2. Turn on the microphone and choose **Share Entire Screen** in the system
   panel. Canceling here leaves the local connection and voice service off.
3. Wait for the timer in the Live Activity before speaking. The call starts
   on the current screen. Your selected service receives your display and
   voice. Stop before opening sensitive information.
4. Stop with the control, the Live Activity or the system sharing indicator.

The button shows Skydive when idle, a cross while starting, a red stop
symbol during the call and an hourglass while ending. A tap on the hourglass
only refreshes the status. iOS may skip the hourglass on a quick stop.

To check synchronization, cancel the sharing picker once. Then try ending
separate calls from Mobile Dive, the Live Activity and the sharing indicator.
Reopen Control Center after each stop and check that Skydive returns. Start
again immediately and make sure the previous call's refresh cannot clear
the new call. Checking the connection in Settings should leave the button idle.

The authenticated intent runs in the main app process in the background.
If Mobile Dive itself is in front, its normal start flow handles the request.
Use the app for initial permissions and connection repair.

**Settings → Control Center → Allow VPN switching** is on by default.
Mobile Dive reuses a compatible VPN. If your VPN cannot carry the local
connection, iOS can switch to the previously approved Mobile Dive Local
profile once you confirm sharing and both screen and microphone are ready.
Traffic can then travel outside your previous VPN until you reconnect it.
Turn the setting off to keep that VPN connected. In that case the control
stops with MD-32 if the VPN is incompatible. Your choice survives app updates.

With **Speak replies** enabled and the local voice downloaded, the control
prepares playback before the system panel takes focus. This output-only
session mixes with other audio. The microphone comes exclusively from the
approved screen share. The connection requires both a frame and microphone
samples. Canceling releases the player and its audio session.

Paradee speaks English, French, Spanish and Hindi. Other languages use
the system synthesizer. The system voice is also a fallback when iOS
declines background audio activation or the local voice is unavailable.

The control uses its own Keychain group for call status. A one-byte marker
lets the app check whether the control has read the idle state and retry
missed refreshes. The Live Activity shows only connection state and time.
The control uses the same keyboard
layout and input protections as a call started in the app.
