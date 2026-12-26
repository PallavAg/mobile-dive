# Release checks for 1.0 (14)

- 10 simulator UI tests passed with the isolated service model. They cover the pairing guide, missing support, recovery, preparing, the touch target, sign-in entry, voice presentation and answers. The views run without a live sign-in.
- 43 startup scenarios passed, including late developer support availability and connection teardown.
- Input policy checks, 53 synthetic vision checks, four app resolution cases and both local route configurations passed.
- Nine offline native image checks passed. The optional download-dependent test was skipped. No physical developer image was removed during release testing.
- The distribution export passed deep signature verification for the app and local tunnel. App Store Connect processed build 14 as valid.
- The website loaded at 320, 390, 820, 1200 and 1440 CSS pixels. Preview switching and FAQ expansion worked in Chrome.

Run the commands in [Development](Development.md) to repeat the local checks. A development-signed device test and an App Store Connect upload do not prove a TestFlight installation can control a device.

## 1.0 (16) browsing and recovery

The offline command test exercises the production event handler and delivery functions with a synthetic product page. It covers Return with a visible Buy link, toolbar and near-edge taps, drags, duplicate commands, failed input, refusal, confirmation and a follow-up. The controller test advances a simulated clock through a 12-second foreground lookup failure and verifies that media remains available, input waits, the driver is replaced and stale commands are invalidated.

On an iPhone 18 Pro a local WebKit page measured scroll position on finger release and 840 ms later. The original five vertical swipes drifted by 112–714 points. After slowing the last part of the gesture, ten swipes in both directions had zero additional movement in whole points. Pages can still snap to their own positions. The temporary measurement page is excluded from the app.

The owner confirmed live Apple product browsing, scroll stopping and notification delivery on development builds. A later foreground timeout motivated the recovery change. The controller test uses a simulated connection, not a physical outage.

## 1.0 (17) quiet recovery

A 74-second live session on build 16 recovered three times. The session stayed active until the owner ended sharing. The original counters do not identify the cause. A separate WebKit test on the same phone passed 168 foreground lookups, with a maximum measured latency of 245 ms. It used a local page without a live call.

Build 17 records only fixed failure categories for the lookup. It retries a failed read before dispatch if the original command deadline allows it. It never retries a delivered gesture. The automated test simulates a 12-second outage, two channel resets and a replacement driver without a notification. Notification tests also cover a persistent issue and suppression of repeat alerts.

## 1.0 (18) finding controls and explaining failures

A tester on an iPhone 17 Pro with iOS 27.2.1 paired on Wi-Fi, then saw “Couldn’t open iPhone controls” from both Check controls and Test one tap. In build 17 that text covered only failures the app couldn’t name, chiefly its 20-second limit for the whole connection. Other on-device projects document the pattern that fits: the pairing service had moved from port 49152, and another listener accepted the connection there without answering. The tester’s phone wasn’t available, so this cause is inferred, not confirmed.

Measured on an iPhone 18 Pro with iOS 27.3, with a development build:

| Check | Result |
|---|---|
| Port named by Bonjour on the loopback interface | 27 ms |
| Usual connection, after the local VPN is up | 172–185 ms |
| A silent listener tried first | Passed over, connected in 4.2 s |
| A second connection on the same route | 145–147 ms. Build 17 allowed one follow-up port per route, so replacing a stalled driver couldn’t work |
| Every other high port, 16,382 in all | 4.1–5.1 s |
| Cancel during a silent wait | 0.33 s |
| Check connection from start to finish | 1.3 s |
| Test one tap | The target received the tap |
| Pairing left waiting with Settings in front | Still advertised after 72 s |

Offline tests cover 24 native outcomes, 49 startup scenarios, a refused and a moved port, stalled tunnels, cellular alone, a port search that finds nothing, blocked GitHub, resumed downloads and replaced files. A test checks that every code has a section in the guide.

Not verified: the tester’s phone, a phone that has never used Xcode, an owner’s VPN sharing its route, and a live voice session on this build.

## 1.0 (19) speed

Measured on an iPhone 18 Pro with iOS 27.3, with development builds. Repeat the first eight rows with `-selfcheck speed`. The last three ran the real session code against a second WebRTC peer on the same phone, so they exclude OpenAI and the internet.

| Step | Build 18 | Build 19 |
|---|---|---|
| Send a tap | 58–59 ms | 23 ms |
| First tap of a session | 249–272 ms | 36–49 ms |
| Scroll | 520–597 ms | 303–309 ms |
| Scroll on a web page with 900 paragraphs | Up to 1.5 s, then refused | 304–309 ms |
| Type 47 characters | 3.05–3.11 s | 0.45–0.49 s |
| Find an app by name | 0.67–1.35 s | Under 3 ms, read while you choose what to share |
| Open a found app | 95–102 ms | 48–65 ms |
| Press Home | 90 ms | 40–45 ms. iOS then takes about a second to report the Home Screen |
| New screen reaches the other end | 196–1,284 ms | 32–86 ms |
| A current frame after a tap that changed nothing | 222 ms or more | 130–137 ms |
| Input after a switch to a screen that is already still | Refused until something moved | 0.36–0.48 s |

Typed text was exact in every run, including 128 characters with autocorrect on. Every scroll stopped where the finger lifted. Taps landed while a lookup beside them took up to 1.3 s.

No live call had run on build 19 when it was released. Skydive’s own thinking time isn’t included and may be the largest part of a task. Slower iPhones and slow networks weren’t measured.

## 1.0 (20) errors during a call

A call on build 18 ended after 144 seconds of playing a tapping game, with “Skydive returned an error. Check your plan and usage.” The controls were working. The app had ended the call itself, because it treated every error from Skydive as final, and it had not kept the error’s name. A backlog of taps without results is the likely trigger, since another client saw that error in the same situation. It isn’t confirmed for this call.

Offline tests run the real message handler. A call survives the three errors seen by that client and an unknown one, and the next tap works each time. Forty taps in one batch report in messages of at most 16, before the batch ends. Fifty batches that finish at once leave at least 25 ms between messages. Putting the old behavior back makes the test fail.

Not verified: a live call that receives such an error.

## 1.0 (21) iPhone Duo and declined accounts

Three testers on iPhone Duo (iOS 27.3 and 27.4) couldn’t start. The app said “Turn your iPhone upright and try again” while the phone was closed and upright. iOS describes the shared content on that phone as wider than tall, and the app refused anything but a tall screen.

Offline tests draw a spot on a panel where a tap would land and check that the upright picture shows it where the tap was aimed. They cover the outer screen and the inner one in all four turns, as the panel’s own frame, a marked frame and a frame with bars. They also check three points measured on a real open phone, taps after a fold, taps on bars, and that a fold during a call drops old steps. Native tests read the eight displays such a phone lists and pick the right one.

An account that OpenAI turns down now shows MD-76, about the ChatGPT plan, instead of advice about VPNs.

Not verified: a real iPhone Duo. No public source says which frames iOS shares on it, so the first call on one is the real test.

## 1.0 (22) iPhone Duo layout

Eight screens of the real interface were checked in an iPhone Duo simulator on iOS 27.2, closed and open, with one also half open. Two were too tight on the closed phone. The report’s Copy button sat below the edge, and after a failed tap test the first two steps were hidden. The report’s buttons and the test button now stay in view, and the steps scroll.

The one-tap test starts on the open phone in the simulator. Before build 21 it refused, because it needed a tall window. The simulator has no screen sharing or developer services, so sharing and real taps on an iPhone Duo are still unverified.

## 1.0 (23) answering, staying on the call and hands-off setup

A tester on iPhone Duo couldn’t answer Skydive, and calls ended by themselves. Two causes were in the app. Opening Mobile Dive ended the call, and tapping Skydive’s notification opens Mobile Dive. Every request for permission was also answered no. Another tester couldn’t finish setup until he locked and unlocked his phone, because iOS kept naming another process as the app in front.

Offline tests run the real message handler. Allow gives a yes and nothing runs while a question waits. Don’t Allow, silence, a question taken back, a wrong question’s button and nowhere to ask all give a no. A hangup right after a question is refused, and a written reply goes out unchanged. Fifty setup scenarios cover the stale answer, one that never clears, the download that starts by itself, which failures are tried again and which never are. Fourteen interface tests cover the Allow and reply screens and setup without the download button.

Not verified on a phone: notification buttons, dialling again after a dropped call, and how often Skydive still asks. These need a live call.

## 1.0 (24) sound from other apps

Starting a call stopped music, and a video or song in another app could end the call with “Audio was interrupted.” The app had claimed the phone’s sound for itself and treated any interruption as the end. It now mixes with other sound and asks for the microphone back.

The instructions also became much more permissive: finish the job, choose sensibly, try other ways after a failure, and ask only before paying or for steps nobody asked for. How Skydive follows them needs live calls.

The offline test covers when it asks again and when it gives up. Not verified on a phone: whether iOS keeps the shared microphone running while each kind of app plays, and how well Skydive hears its owner over a loud speaker.

## 1.0 (24) the notification crash and the new pages

Build 23 crashed whenever someone touched a Skydive notification, to open the app, reply or allow a step. Five testers reported it within half an hour, and it ended a call on the owner’s phone too. All six logs show the same thing: iOS stops an app that finishes answering a tap away from the main thread, and Swift’s `async` form of that callback does exactly that. Handing the released code and the new code the same tap gives “off the main thread” and “on the main thread”. `make test` now refuses the `async` form. Tapping a real notification on a phone during a call is still to be checked.

Settings, How it works, the answer, reports and setup details now share one page, card and row in `Page.swift`. Every page was looked at on iPhone 18 Pro, the closed iPhone Duo and with large text. That found Settings scrolling away past its own end, which is fixed.

`make test` runs its parts side by side and takes about 20 seconds instead of a minute. The interface tests went from fourteen to the seven that guard consent, pairing, sign-in, real touches, failures and starting or cancelling a call.

## 1.0 (25) spoken replies

Skydive's answers can be read out on the phone. The first version was silent in every call: iOS logged “Failed to start audio queue” (`what`), because during screen sharing it refuses sound that starts behind another app. When an audio engine already ran from the moment sharing began, the owner heard the reply.

Out of the speaker the voice came back into the shared microphone at −16 dB, against −36 dB for the room. The microphone stays open anyway by default, so its owner can talk over a reply, and Skydive is told it may hear its own words. A switch in Settings pauses the microphone instead.

The better voice is Paradee-8M, distilled from Kokoro. Kokoro's own Core ML version has crashed on iOS 27 inside Apple's code after up to an hour of speech (FluidAudio issue 889). Paradee runs on the main processor and its models don't use the 16-bit math those reports name. On an iPhone 18 Pro with iOS 27.3 it made 937 replies behind another app, 95 minutes of speech in 100 seconds, with no crash and at most 245 ms for a reply. If the app ever ends while the voice is working, it goes back to the phone's own voice.

Turning on Speak replies fetches it at once and shows “Preparing” with a percentage. Until it’s ready, or if that fails, the phone’s own voice speaks. Its 29 files (28 MB) come from Hugging Face, pinned to one version and checked by hash. It speaks English, French, Spanish and Hindi. Other languages use the phone's own voice. FluidAudio also brings an unused GPL word list, which the build leaves out and the archive check refuses.

In a live call on the same iPhone it had four replies ready in 62 to 135 ms each, with the microphone open. Not checked: headphones, languages other than English in a call, and how often Skydive reacts to its own voice from the speaker.

## 1.0 (26) Action button

Start a Call is an App Shortcut, so the Action button, Siri, Spotlight and Shortcuts can all run it. It opens the app and starts a call, or ends the one that is live. Unfinished setup stays on screen, and its owner still approves sharing each time. Run the way iOS runs it, in the simulator, it started from behind another app with Settings open, ended a live call and left setup alone. On an iPhone 18 Pro its owner confirmed that a real press starts and ends a call. Siri is not yet checked.

## 1.0 (26) Your own mix

On December 22, 2026 the app's own `RouterCall` ran seven requests per round against Apple's apps on an iPhone 18 Pro simulator with iOS 27.2: dark mode, Reduce Motion, a reminder, a contact, a web search, a calendar entry and a phone number. A request is right if the phone holds the result and the answer came within 50 seconds. Two rounds each:

| Model | Right | Steps per request | Time to choose a step | Ten requests |
|---|---|---|---|---|
| Claude Opus 5.6, low effort | 14 of 14 | 8.4 | 1.8 s | $1.23 |
| Claude Sonnet 5.6, low effort | 14 of 14 | 8.8 | 1.3 s | $0.69 |
| GPT-6.1 Terra, no thinking | 12 of 14 | 12 | 0.8 s on the fast tier | about $0.50 on the fast tier |
| Claude Haiku 5.5, no thinking | 11 of 14 | 10.3 | 1.1 s | $0.06 |
| DeepSeek V4.1 Flash, no thinking | 10 of 14 | 15 | 0.5 s | $0.20 |

Terra did these requests on the standard tier, where a step takes about 1.9 s, and ran out of time twice. Tencent Hy4, Hy4 Flash and GPT-6 Sol got five of seven in one round, and Gemini 3.6 Flash as well.

Quick models took more steps, so whole requests took about as long. On an iPhone 18 Pro with iOS 27.3, Sonnet and GPT-6.1 Terra each got four of four new requests right (weather, a calculation, a web search, a timer set and cancelled) in 6 to 22 seconds. Haiku got two of four. Opening a named app while its owner was talking worked every time. The one-tap model test under Advanced ran against the real service: all five models above and Gemini 3.6 Flash hit the target, at three picture sizes and with thinking from minimal to high. Gemini set to pixels was found to count in thousandths. Claude and Gemini can't turn thinking off, and OpenRouter's own message says so. Not checked: signing in with OpenRouter instead of saving a key, headphones, other languages, and calls longer than five minutes.

## 1.0 (27) No fixed length

Calls used to end after ten minutes. Offline, the app's own code now ends a call after 120 quiet seconds, keeps one with a request every 100 seconds open for three simulated hours, and renews the route once a minute. The route extension's code, run on a Mac with a two-second lease, ended after two seconds without its app and stayed up while it was asked. Not checked on a phone: a call longer than ten minutes, and how long Skydive itself allows.

## 1.0 (28) Keyboards and small fixes

The key maps come from Unicode CLDR and describe older OS X keyboards. `Tools/keyboard-check.swift` ran each one through the layout files in the iOS 27.2 simulator. 89 of 134 matched completely. 19 differed on more than a tenth of their keys and were left out, among them Estonian, Lithuanian, Macedonian and Urdu. The other 26 lost only the keys that differ. Not checked: typing on a real iPhone with another keyboard, keys that sit differently on ISO keyboards such as `<` and `^`, and whether the on-screen keyboard shows during a call.

Offline tests cover a click after a rejected pointer move, one retry of the app list, a 333 ms burst from the microphone and the reason iOS gives when sharing ends. None of these was tried in a call.

## 1.0 (29) Control Center

The author of this change tried it on an iPhone with iOS 27.3: a call started from Control Center over Calculator, a tap, a spoken reply and the end of the call from the button. Canceling the panel, ending from iOS’s sharing indicator and MD-32 with VPN replacement turned off worked as well.

Offline tests cover the state of the button, a quick restart, Keychain failures, the wait for a stable app in front, late and early screen and microphone samples, and that a background start never searches ports or changes the network. The start of every call changed with it: the route, the first samples and the channel are awaited by event instead of polled.

## 1.0 (30) Action button

On an iPhone 18 Pro with iOS 27.3, calls started from Control Center, from the app, from the Action button and with Siri worked. Offline, the shortcut leaves the app closed once setup is done and opens it otherwise. Not checked separately: the shortcut and the control on the Action button.

## 1.0 (31) Staying in the app

Skydive's instructions said to start at Home, and were sent again after every dropped connection, so a call could leave the app in the middle of a task. They now say to stay in the open app and go Home only when asked. After an answer in Mobile Dive, the app that was in front comes back instead of the Home Screen, and a drag no longer starts on the bottom edge, where iOS takes it for its own way Home.

Skydive and the mix can press and hold, for 0.9 to 5 seconds.

Scrolling failed in two places. Every scroll started at the same height, which is on the keyboard when one is open, so nothing moved and Skydive took it for the end. A swipe of about half the screen didn't turn a full-screen video, because the finger rests before it lifts. A scroll now starts near the place Skydive points at, and a quick long swipe goes far enough.

On an iPhone 18 Pro with iOS 27.3, on the app's own test pages:

| | Before | Now |
|---|---|---|
| Large scroll with the keyboard open | 0 points | 277 to 320 points |
| Skydive's swipe on a full-screen feed | Fell back | 7 of 7 turned the page, and 3 of 3 large scrolls |
| Large scroll on a whole page | 471 points | 471 points |

The long press was recognized there, a scroll right after it worked, and the app that was in front came back each time.

Skydive was also shown drawn pictures and asked to scroll, open a menu or go to the next video. It sends `computer.move` and then `computer.scroll`, usually with 2, 8 or 20 and sometimes with pixels. A swipe is `computer.move`, `computer.drag` with a button, more moves and `computer.release`. A long press is the same without the moves, with a pause. Up to build 30 that was a tap. The owner then confirmed that scrolling works.

## 1.0 (32) new design

Every page has the light design, and instructions are numbered steps with the buttons in bold. The 9 simulator UI tests passed, and all startup scenarios and offline tests did too. The pages were looked at on an iPhone 18 Pro and an iPhone SE simulator, with large text and with the device in Dark Mode, where the app stays light. The distribution export passed its content and signature checks. This build had not run on an iPhone before release.

The new website was looked at in Chromium and WebKit. Widths were 320, 375, 390, 768, 852 × 393, 1024 and 1440 CSS pixels in Chromium, 393 and 1440 in WebKit. Its content security policy was on, and Reduce Motion and no JavaScript were tried too.

## 1.0 (33) dropped calls that carry on

On an iPhone 18 Pro with iOS 27.3, Skydive was shown a drawn board of twelve letters and asked to tap them in order. The call was then cut on purpose. Nothing was shared from the phone.

| | Before | Now |
|---|---|---|
| Cut after 2 of 7 taps, request typed | Silent for the 10 seconds it was watched | Tapped the third letter 2.6 seconds later and went on |
| Cut after 4 of 7 | Not tried | Tapped the other three in order and said it was finished |
| Cut before the first tap | Not tried | Did all seven |
| Cut after 4 or 5 of 12, request spoken | Not tried | Next letter 1.3 seconds later, all twelve tapped |
| Cut after it had finished | Not tried | Stayed quiet and repeated nothing |

One more cut came while the request was still being spoken. The rest of it was lost, and Skydive asked for the next letter.

With no new picture for 54 seconds, Skydive closed the call with `server_closed`. With the last picture repeated every 15 seconds, the call was still open after 68. A damaged copy of the notes was turned down with `invalid_session`, which the app answers by dialling without them.

Offline tests cover the replies, updates in parts, the packed pages, the repeat of the last picture and the five-second network limit. The distribution export passed its content and signature checks. Not verified on a phone: a real move between Wi-Fi and mobile data, and a call that drops by itself during shared use.

## 1.0 (34) Local

Called “On this iPhone” up to build 42.

Internal testing only. Checked on an iPhone 17 Pro with a test copy of the app that was given drawn pictures and recorded speech instead of a shared screen and a microphone:

- Download of the 12 parts, stopping it, going on after a stop, and a part that wasn't there yet.
- First setup: 584 seconds. A second install on the same phone and iOS took 22 seconds.
- 22 of 24 taps on real iPhone screenshots, median 3.8 seconds a step, with the app in the background. About 4.1 GB of memory.
- Spoken requests, a question and “Hang up” during one call, and a second call after it. The first try at a second call failed, because iOS kept the first listener. Short sentences could get lost. Both are fixed.
- Twelve practice tasks on drawn iPhone pages, on a Mac with the unconverted model: 9 done with quick answers, 12 with the second look described under Architecture.

Known: it can miss that it is done and repeat a step. Not verified: a real call with a shared screen, setup from start to end in the background, other iPhones.

### 1.0 (43)

- Setup, the choice between the three AIs, a download, a setup and a failed one were checked in the simulator with stand-ins for the services. The download and the setup themselves haven't changed since build 42.
- The comparison under More options is a judgment, not one measurement. Skydive, the models on OpenRouter and the one on the iPhone never did the same test. OpenRouter's best models passed 14 of 14 requests in Apple's apps at 1.3 to 1.8 seconds a step. The local one gets most named controls right in about a second, needs 2 to 4 with a picture, and got lost in several longer real tasks.
- The closed Dynamic Island was seen in the simulator while listening, tapping and done, with only a symbol in each. Not checked: the same beside a real screen recording.
- `make test` crashed once on a busy Mac. The stand-in for a call ran the app's code on several threads, which the app never does. It now runs on the main actor like the app, and 20 runs, four at a time, passed.

### 1.0 (42)

- The model on the phone now picks from the names of the controls before it looks at a picture. On the iPhone 17 Pro one look took 0.4 to 0.8 seconds, a step from a picture 3.4. Of the same 70 requests on 17 real pages, the names were right 47 times and the pictures 43.
- Being sure matters more than being right on average. Of 148 requests, the rules in `MindList` tapped 32 of the 57 where it had an idea of a tap, and all 32 were right. The other 25 went to the picture. The first rule, one look and 70%, was right 45 of 46 times on the pages it was made with and 7 of 11 on new ones, so those numbers say little about other apps.
- "Is it done?" needs no picture either: from 60% on the quick look was right 12 of 12 times and never too early.
- Replayed inside the app with real pages of Settings: "Go to the night shift page" took 1.8 seconds instead of 12.9, and no longer goes on to flip a switch there. "Show the AirDrop settings" took 1.4, "Turn off use cellular data" 1.7. Requests that don't name anything, like "Change who can send me things", still take the picture's time and one of them went in circles.
- iOS says whether a switch is on, where its knob is, which button leads back and what is on a web page in Safari. Apple's home page took 0.3 to 0.5 seconds. Hacker News didn't finish in 1.4 and goes to the picture.
- Putting the model's own words in another form than it was trained on made it guess: letters for the names were right 37 of 74 times, the names themselves 48.
- Not checked: a whole call with real touches. Touches sent from a Mac got lost while the test app was in a call. The app sends its own in another way, which hasn't changed.

### 1.0 (41)

- On the iPhone 18 Pro with build 40, over a cable: the half that reads the picture failed twice, and the repair worked in 70 seconds. Then loading neither failed nor ended, while the page said Ready. iOS's own compiler (`ANECompilerService`) ran at full load the whole time: iOS had lost the larger half too and was making it again, which took 37 minutes the first time. The app now notices after 40 seconds, shows "Setting up again" with the time, asks for background time, logs every minute, and says so in a call instead of waiting without a word.
- MD-60 on the same phone wasn't the app's connection. iOS's helper for it (`axauditd`) ran but answered nobody, also not the Mac: 6 of 6 tries failed. On the iPhone 17 Pro, ending a working helper brought back a new one, once after some seconds and once within 0.1 seconds, on the same port. The app now does that once by itself and otherwise says that the iPhone needs a restart. Not checked: ending a helper that hangs, and the same from inside the app.
- iOS names every control of the app in front, also symbols. On the iPhone 17 Pro that took 0.1 to 0.4 seconds for 13 to 41 elements with four questions at once. 64 at once, as the library did it, mostly got no answer. Reading the text on a picture takes 0.2 seconds, the AI 2.4 to 3.6. So a control named by its owner is now looked up there when its name isn't written on the screen: in Calculator "history" and "change mode" were found that way, in Settings the switch of "true tone". Not checked: a real call with it.
- Parts of a web page, and apps that don't name their buttons, still need the AI. In Notes and Maps some buttons weren't found.

### 1.0 (40)

- Build 39 named the part on the iPhone 18 Pro: the half that reads the picture, every time, within a second. Another app with Core AI [describes the same error](https://github.com/ultralytics/yolo-ios-app/blob/main/docs/performance.md) for an entry that went stale with a reinstall, and that deleting the entry fixes it. The app now does this by itself, for this half only. The first setup took 84 seconds for it on the iPhone 18 Pro.
- With the same failure injected on the iPhone 17 Pro during a call, the app said it was repairing the AI, had iOS make the half again in 50 seconds and then answered the question. Cut off in the middle, it finished at the next opening. When the repair didn't help, it wasn't repeated and the page offered Set up again.
- The real fault could not be made on the iPhone 17 Pro. Replacing the model file, changing it and removing the prepared picture data all still opened.
- "Go home, open apple.com and find the latest MacBook Pro" ended as "....... and find the latest MacBook Pro." The app now keeps what was heard before the dots.
- MD-60 after that call could not be repeated either: all 40 channels opened on the iPhone 17 Pro, after a polite end, a dropped one, a request cut off halfway and a lost tunnel, next to a second client and while the AI loaded. Nothing was changed for it.
- Not checked: the repair on the iPhone 18 Pro.

### 1.0 (39)

- On the iPhone 18 Pro, iOS did not open the prepared AI after the update to build 38. Every step ended with "nilError" and the call with MD-70. The cause isn't known. Installing one build over another twice on the iPhone 17 Pro did not repeat it, and files missing from what iOS prepared give other errors or a crash there. The load now names the part that failed, with everything iOS says about it.
- With the prepared files broken on purpose on the iPhone 17 Pro, the app tried three times, the call went on, "What is 57 plus 12?" was answered without the model, and Set up again repaired the AI in 35 seconds without a download.
- Every load used to keep about 0.85 GB for good, and iOS closed the app during the fourth. Swift never freed the engine's states. The engine now empties them, and after each of five loads the app was back at 0.07 to 0.18 GB.
- Opening the app again while the AI was still loading started a second load next to the first. Now there is one.
- "Do 96×159" reached the app as "to 96×159?" and was left alone. A bare sum now counts as a request, and "you do it" means the sentence before.
- The log from the iPhone 18 Pro shrinks from 830 lines to the 72 of its own build in the report.
- Not checked: whether the AI opens on the iPhone 18 Pro with this build.

### 1.0 (38)

- The third real call on an iPhone 18 Pro spent 188 seconds and 45 steps on "Now find the price of the latest MacBook Pro." and failed. The model typed the same words six times, because its history never said that it had typed, and waited eleven times without being told that nothing changed. Both are in the history now. The same request opens a Google search first. On the real page, on the iPhone 17 Pro, the unconverted model on a Mac answered it in one step.
- Every stage was seen in the Dynamic Island of the iPhone 17 Pro, small and held open, and on the card in Notification Center.
- After 30 seconds iOS refuses updates from an app that only plays audio. A background task doesn't help. While the app records with the microphone, as in every call, updates still arrive.
- The word in the island doesn't disturb the model: 22 of 24 taps on real iPhone screenshots with and without it, with the same two misses. Steps of a call took as long with the island as without.
- Not checked: a real call with screen sharing on this build, the card on a locked iPhone, and any of this on an iPhone 18 Pro.

### 1.0 (37)

- The second real call on an iPhone 18 Pro needed 5 to 7.8 seconds for a step. The phone was cool and Low Power Mode off, so why it was slower than the day's first call isn't known.
- A step on the iPhone 17 Pro, same 8 screens, same answers word for word: 3.6 seconds before, 3.1 with guesses checked in the same run (14 to 23 runs instead of 27 to 32), 1.1 when the model had read the screen while its owner talked.
- In spoken calls there, "Which letter is green?" was answered 1.6 seconds after the voice stopped, and "Tap on the letter K" done 1.7 seconds after it, without the model. Later steps of a long task take about 2.8 seconds.
- Reading the screen early doesn't disturb speech recognition: 6 spoken sums came out the same with and without it. While the model works, the last word on "Scroll down" was sometimes "Scroll." The longer guess before it now counts.
- Rows and switches in Settings were found on the iPhone 17 Pro for Appearance, Bluetooth, Airplane Mode, Silent Mode, Display, Location Services and Power Mode. Cellular Data and Personal Hotspot were dimmed by Airplane Mode there, so their switches weren't read. One switch, True Tone, was really turned off and on.
- Apple's own model was tried twice. As a reader of requests it turned about 8 of 35 into something else ("Set a timer" became a sum) at 0.84 seconds each. In 12 practice tasks it finished 4, against 12. It isn't used.
- Not checked: a real call with screen sharing on this build, and any of this on an iPhone 18 Pro.

### 1.0 (36)

- The first real call with the AI on an iPhone 18 Pro lasted 152 seconds: 23 sentences heard, 15 steps, 3.4 to 4.2 seconds each, 4.9 GB of memory, cool. It went badly for reasons outside the model. Eight of the sentences were half sentences or voices from the room, and each ended the request before it. Every short request carried all earlier ones with it, so "Continue." answered an old sum again. "Open apple.com" looked for an app of that name.
- Sentences are now sorted before the model sees them. `Tests/Flight/Moves.swift` replays made-up ones like them. Spoken into the app on an iPhone 17 Pro, "I got", "Denver needs" and "waiting" are left alone, and the request goes on.
- Web addresses and Google searches go straight to Safari through iOS's own way to open an app with an address. Checked on the iPhone 17 Pro with the same request from a Mac.
- The iPhone's Calculator ignores a keyboard. With "Tap one key per step." the model pressed 8 and 9 for "type 89" on the real phone. Before, it pressed one key and called that done.
- A second look only when it is about to do the same thing in the same place: 12 of 12 practice tasks in 52 steps with 14 second looks, against 61 and 22.
- A call that had ended opened speech recognition once more. iOS allows only one, so the next call in the same run of the app heard nothing. Two calls in a row now both hear.
- Not solved: finding something on a long web page. "Open apple.com and tap on Mac" opened the page and then scrolled past it.

### 1.0 (35)

- On the first iPhone 18 Pro (iOS 27.3, hot), part 1 of the setup took 84 seconds against 51 on the iPhone 17 Pro, and part 2 took 38 minutes. iOS took the background time back after 10 minutes. Then the first load took another 37 minutes and ended with a cool phone, so iOS had probably paused the app behind others. The background time now lasts until that load is done. Loads after that took 8 seconds, and a step 2.4. Why the time was taken back isn't known: a heat limit, a swipe on the progress or the progress standing still near its end.
- Apple's compiler on a Mac needs 276 seconds for part 1 for the iPhone 18 Pro's chip and 126 for the iPhone 17 Pro's. For part 2 it needs 43 minutes against 6. Build 35 starts its timer there from 25 minutes, which is too low. The iPhone itself took 39 minutes in all, which the code now uses, and after that the last real time.
- On the iPhone 17 Pro, a setup held open for 324 seconds behind another app, five times the time it expected, kept its background time. After the time was taken away on purpose, the app got it back three seconds later.
