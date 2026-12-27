<p align="center"><img src="Website/public/cloud.png" alt="" width="86"></p>
<h1 align="center">Mobile Dive</h1>
<p align="center">Talk to Skydive and watch it tap, swipe, type and switch apps on your iPhone.</p>
<p align="center"><a href="https://skydiveios.com/">Website</a> · <a href="https://testflight.apple.com/join/v1aUvTQM">TestFlight</a> · <a href="https://skydiveios.com/#setup">Setup</a> · <a href="Docs/Development.md">Build from source</a></p>

<p align="center"><img width="86%" src="Website/public/hero.webp" alt="Three iPhones during a call: a message being sent, Mobile Dive listening and a saved trip"></p>

**Starting with 1.0 (14), Mobile Dive runs on the iPhone itself.** If TestFlight still offers build 11, wait for the standalone update. Updating replaces the previous companion. You’ll set up your phone again. [Previous companion source](https://github.com/PallavAg/mobile-dive/tree/eaf5c9b414c2580a1f7b176abfa00a6922f8db22).

## First call

<img src="Docs/Images/setup.webp" alt="Setup in five pages: start, approve in Settings, prepare, sign in with ChatGPT, done">

1. Start on trusted Wi-Fi with an unlocked iPhone on iOS 27 or later. Tap **Pair this iPhone**, allow Local Network and approve Mobile Dive in Settings → Privacy & Security → Developer Mode. Restart if prompted. [No Developer Mode?](Docs/Troubleshooting.md#no-developer-mode)
2. Tap **Check connection**. Approve the temporary VPN. If iOS needs Apple’s control files, Mobile Dive downloads 20.5 MB, sends Apple device details to approve them and installs them by itself. Setup tries again on its own when something is only briefly in the way. Use **Test one tap** before signing in.
3. Tap **Sign in with ChatGPT** and use an account with Skydive access. This is an independent, experimental integration. The sign-in may appear as Codex. Only continue if you recognize and accept the request.
4. Tap **Start Skydive**, enable the microphone, choose **Share Entire Screen** and dismiss the panel. At Home, say “Open Calculator and multiply 47 by 29.” Then try “Now add ten.” Look for 1,363 and then 1,373.
5. Answer Skydive’s questions by voice, by replying to its notification or in Mobile Dive. Asking for something covers sending, posting or deleting what you named. It should still ask before paying, and only you can allow that.
6. Stop with the sharing indicator or return to Mobile Dive and tap **Stop Skydive**. Opening Mobile Dive doesn’t end the call.

To start without leaving your app, open Control Center, tap **+ → Add a Control** and choose **Mobile Dive**. For the Action button, choose it under **Settings → Action Button → Controls**. Press again to end the call ([how it works](Docs/ControlCenter.md)).

<img src="Docs/Images/calls.webp" alt="A call in five pages: ready, share your screen, listening, a question, a permission">

**OpenAI receives the shared display, including notifications, and your voice.** Calls use your Skydive allowance. Stay present, supervise actions and stop before opening anything sensitive. [Privacy](https://skydiveios.com/privacy) · [Security](SECURITY.md)

### Without a ChatGPT plan

Tap **More options** during setup, or change it later under Settings → Your AI. Both are experimental.

| | Accuracy | Speed | Cost | Sees your screen |
|---|---|---|---|---|
| **ChatGPT** (Skydive) | Best | Fastest | Your ChatGPT plan | OpenAI |
| **OpenRouter** | Good, depends on the model | 1 to 3 seconds a step | Pay for what you use | The model’s maker. ElevenLabs hears you |
| **Local** | Simple requests | About a second for a named button, 2 to 4 otherwise | Free | Nobody. It stays on your iPhone |

**Local** runs Microsoft’s Sico-GUI 4B on the Neural Engine. It needs an iPhone with 8 GB of memory, a 2.6 GB download and a one-time setup of 10 to 40 minutes. It opens apps, changes settings, taps what you name and answers questions about the screen. It gets lost in long tasks and on long web pages. It was tested on an iPhone 17 Pro and an iPhone 18 Pro. It’s in the public beta from build 43.

### When something goes wrong

Every problem shows a code such as **MD-31**, what happened and numbered steps to fix it. Tap **Details** to copy a private report. The [troubleshooting guide](Docs/Troubleshooting.md) has the same codes with more background, and explains how to [keep your own VPN connected](Docs/Troubleshooting.md#keep-your-own-vpn).

### Answers and connection issues

Turn on **Speak replies** to hear answers. The voice downloads once (28 MB, from Hugging Face) and then runs on your iPhone. The microphone stays open while it talks. If Skydive reacts to its own voice, turn off **Listen while speaking** in Settings or use headphones.

Allow optional notifications to see answers and problems while using another app. Check your iOS preview settings first. If control is lost, the app reconnects silently and pauses touch input only while it replaces the connection. Screen and voice sharing continue until you stop them or the session ends.

## How it works

ScreenCaptureKit captures the screen and microphone. WebRTC connects directly to OpenAI. A temporary local VPN lets the app reach the same phone’s paired developer services. Mobile Dive follows which app is in front while it works and drops actions meant for a previous one. It does not classify page content or filter actions by label. There’s no desktop relay or separate automation app.

- **Setup** requires Developer Mode. If it’s missing, waiting to pair in Mobile Dive may make it appear, and pairing with Xcode once is the known way. Recovery worked on a previously prepared phone. First use on a never-paired phone is unverified.
- **Cellular** needs Airplane Mode for a moment when a session starts, because iOS opens controls only on Wi-Fi or offline. The session keeps working after cellular returns.
- **VPNs** run one at a time on iOS. Mobile Dive uses yours if it can return `10.7.0.1` to this iPhone. Otherwise the local VPN replaces it until the session ends.
- **Controls** work in unlocked portrait mode. On iPhone Duo they’re meant to follow whichever screen is lit, open or closed. That is new and not yet confirmed on a real Duo. Open and held sideways, a request that needs two apps puts them side by side with **Open in Split View**, so you can follow both. A call ends after 2 minutes without a request. Ambiguous names, iOS restrictions and Skydive refusals can prevent individual actions.

### Typing in other languages

Mobile Dive types as a keyboard that is plugged in, on the keyboards your iPhone has. With English and Hebrew it types English text on the English one and Hebrew text on the Hebrew one. Skydive and OpenRouter models look at the keyboard before typing and switch its language themselves, as Control-Space does. If text still comes out in the wrong alphabet, they erase it, switch and type again. Switching was seen on an iPhone with English and Hebrew.

**Settings → Keyboard** shows which keyboards it found. If yours has another arrangement of keys, such as Dvorak or Hebrew QWERTY, choose it there instead. There are 115, checked against the layouts in iOS 27.2 but mostly not yet on a real iPhone. For Chinese, Japanese, Korean or anything else, choose **On-screen keyboard**, which taps the keys it sees.

[Architecture and device tests](Docs/Architecture.md) · [Contributing](CONTRIBUTING.md) · [Apache 2.0](LICENSE) · [Licenses and credits](NOTICE)

Independent project by PallavAg. Unaffiliated with Apple or OpenAI.
