# Give Skydive tasks from another agent

An agent on your computer, such as one that tests an app, can hand Skydive a task in plain words and read its answers. It can't see or tap the phone itself. You start the call and share the screen as usual, and the screen still goes only to the AI you chose.

## Set up

Needs Rust on a Mac or Linux computer that the iPhone can reach, on the same Wi-Fi or a private network such as Tailscale.

1. In this repository, run `cargo install --path Tools/Dive --locked`.
2. Keep `dive serve` running. It is also a [relay](Troubleshooting.md#use-a-relay-instead-of-a-vpn). To leave that out, use `dive serve --only agent`.
3. Run `dive pair`, with `--only agent` if that is what runs. On a Mac it copies a code. Elsewhere it prints one.
4. On the iPhone, open Settings → Agents in Mobile Dive and tap **Paste code**.

A code pasted there doesn’t turn on the computer’s relay, and one pasted under Settings → Connection doesn’t let its agents give tasks. Tap the computer on either page to change that. Several computers can be paired, but only one at a time gives tasks.

Then start a call. The phone connects to the computer by itself, and leaves when the call ends. With an agent connected, a call stays open for up to 10 minutes between tasks instead of 2.

## Use

- **From a shell:** `dive ask "Open Calculator and multiply 47 by 29"`. Answers go to stdout. The exit code is 0 once Skydive has finished. With `--wait` it also waits for you to start a call.
- **From an app that speaks the [Agent Client Protocol](https://agentclientprotocol.com):** add `dive acp` as an agent. A prompt is a task, answers stream back, and cancelling stops Skydive. A prompt waits up to 30 minutes for a call.
- **To correct a running task:** `dive tell "Use dark mode instead"`, or a second prompt in the same session.
- **To hear from you:** tell Skydive “tell the agent to rebuild the app”. An agent with a running task gets it at once. Otherwise it is kept for the next task or for `dive inbox`. With `--wait`, that command returns as soon as there is something, which can wake an agent.
- `dive status` says whether a call is running.

Your iPhone shows no notifications and reads nothing out loud for an agent’s task, a call that an agent started or what Skydive tells the agent. A question that only you can answer still appears.

Skydive does one task at a time, and others wait in line. Nothing that waits survives a restart of `dive serve`. Skydive doesn't say when it is done, so Mobile Dive asks it to begin its last answer with “Done:” or “Stuck:”. Without that, a task ends after 15 seconds of silence. An agent can answer a question from Skydive with its next task.

## Let an agent start the call

For testing without anyone at the phone, turn on **Let agents start calls** in Settings → Agents. A task then starts a call by itself and shares the entire screen with the AI you chose, without asking you. The iPhone has to be unlocked and Mobile Dive open. The microphone stays silent in such a call, and it ends 3 minutes after the last task, or with `dive hangup`.

iOS cuts the connection of an app that isn’t in front, so a computer has to open Mobile Dive first. Give `dive serve` a command for that, such as one that uses Xcode’s tools with a phone paired for development:

```sh
dive serve --wake "xcrun devicectl device process launch --device <name> <bundle identifier>"
```

## Let an agent answer for you

Skydive asks before some steps, such as changing a VPN, and normally only you can answer, on the iPhone. If nobody is there, the answer is no after 90 seconds. Turn on **Let agents answer for you** in Settings → Agents, and the question also goes to the agent whose task is running. You can still answer first in Mobile Dive, but no notification appears. This covers every question Skydive asks during that task, also about deleting, sending or paying, so leave it off unless you trust the agent with that.

- **From a shell:** `dive ask` prints the question and ends with exit code 3. `dive answer yes` or `dive answer no` decides, goes on with the same task and prints the rest.
- **Through the Agent Client Protocol:** the app shows the question with a yes and a no ([elicitation](https://agentclientprotocol.com/protocol/v1/draft/elicitation)). In an app without that, the turn ends with the question. A next prompt of only `yes` or `no` in the same session then decides and goes on with the task. Any other prompt is a no, and is added to the task. It is never a permission request, because some apps approve those by themselves.

Skydive can still refuse a step, whatever the answer. Choosing another computer under Settings → Agents turns this and **Let agents start calls** off again.

## What an agent can’t do

- Start a call or share the screen, unless you turned that on.
- Answer when Skydive asks you to confirm something, such as a payment, unless you turned that on. Otherwise the question stays on the iPhone.
- Connect without the code. The phone accepts only the computer whose certificate is in it, and the computer accepts only a phone with its token, over TLS 1.3. The code is in the iPhone’s Keychain and in `~/.config/dive` on the computer. To replace it, delete that folder and pair again.

Anyone with the code can give tasks during your calls, so treat it like a password. An agent passes on what it has read, so give tasks only from agents you trust with the phone. Turn off **Let agents give tasks** when you don’t need it.
