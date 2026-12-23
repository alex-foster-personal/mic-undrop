# Mic Undrop -- who just took the mic, and how to take it back

A macOS menu bar app that warns you when something takes your microphone in a way that may
wreck playback, and offers one click to give the mic back.

**For you if** your Bluetooth headphones suddenly sound muffled and mono during or after a call:
an app has opened their microphone, and macOS has dropped them to headset mode.

![Headphones drop from stereo to mono when a call opens their microphone; the red panel says so, one click on Switch gives the microphone back to the Mac, and the menu bar symbol goes from red to plain](docs/demo.gif)

Needs macOS 14 or later and the Swift toolchain (Xcode or the Command Line Tools). No
third-party dependencies.

Started Tue 22 Sep 2026 as a private tool. This public copy was cleaned up and published, with a fresh history, on Wed 23 Dec 2026.

## Install

```
git clone https://github.com/alex-foster-personal/mic-undrop.git
cd mic-undrop
./install.sh
```

This builds the app, ad-hoc signs it, copies it to `/Applications` and registers its own launchd
agent with SMAppService (`--ensure-agents`; plist in `Contents/Library/LaunchAgents`), so it
starts at login. macOS may ask you to allow it to run in the background (System Settings >
General > Login Items & Extensions).

## Uninstall

```
./install.sh --uninstall
```

This unregisters the agent and removes the app. The log file in `~/Library/Logs` stays.

Coding agents: project notes are in [CLAUDE.md](CLAUDE.md).

## Command line

```
./build.sh          # build only, into "build/Mic Undrop.app"

BIN="build/Mic Undrop.app/Contents/MacOS/MicUndrop"
"$BIN" --report     # JSON state. 0 clean, 1 input taken, 2 cannot look, 3 something else is wrong
"$BIN" --doctor     # the menu's Check and fix (--dry-run only looks). 0 clean, 1 broken, 3 degraded, 2 cannot look
"$BIN" --devices    # input devices, built-in first (the panel's button order)
"$BIN" --switch X   # the panel's Switch button, by uid, name, or unique substring
"$BIN" --demo       # show the panel against a fake offender, no headphones needed
"$BIN" --show-panel # the menu bar item's left click, headlessly
"$BIN" --login-item on|off|status
"$BIN" --selftest   # pure rules, nothing touched
"$BIN" --render-preview DIR   # draw the real panel and menu bar symbols to PNG files, made-up devices, nothing on screen
bash tests/test_mic_undrop.sh   # the above plus the live CLI contract, ~5s
```

`make_icon.py` regenerates the icon and is only needed if you change it (needs Pillow).

## What it is for

Bluetooth audio cannot do good playback and microphone at the same time. The moment
anything opens a BT headset's mic, the link leaves A2DP (stereo) for
HFP/HSP, and playback collapses to a low-quality mono voice codec. Nothing announces this.
The music just quietly turns to mush, and the usual reaction is to assume the headphones
are having a bad day rather than that a Meet tab took the mic thirty seconds ago.

So when the default input changes to something that may do that, a red pulsing panel
says which device did it and offers one click to give the mic back -- **built-in mic at
the top**, because that is almost always the right answer: the Mac's own mic is fine, and
using it leaves the headphones in A2DP.

## The menu bar item

An **outline mic** when everything is fine, a **red filled slashed mic** when something has
taken the input. Deliberately not a slashed mic at rest: a mic with a line
through it reads as "muted", and other apps already put that glyph in the menu bar.

| gesture | does |
|:--|:--|
| left click | shows the red panel for whatever holds the input right now, **whether or not it would have alerted** -- this is the prove-it-works path, so it is not gated on the verdict |
| right click | the menu: `Mic Undrop <version>`, the live input device, *Check and fix*, *Show the alert panel (test)*, *Start at Login*, *Quit Mic Undrop* |

**Left click shows; it does not toggle.** `NSStatusBarButton` sends its action on **both**
mouse-down and mouse-up -- measured here as two calls per click, both reporting
`leftMouseUp` -- so a toggle opened the panel and shut it again inside one click, which
looks exactly like a handler that never ran. Anything reached from that action has to be
idempotent.

**Start at Login is the launchd agent's enabled state**, `launchctl enable|disable
gui/<uid>/io.github.alex-foster-personal.mic-undrop`, and nothing else. An `SMAppService` login item beside an
agent that already has `RunAtLoad` would mean two things could start the app and no single
answer to the question. `disable` persists across reboots and does **not** kill the running
instance, which is exactly what a menu checkbox should do. If the agent was never installed
(running straight out of `build/`), the item is greyed out rather than offering a toggle
that cannot work. A reinstall does not silently re-enable a toggle that was turned off
on purpose; to turn it back on, run `--login-item on` and then `--ensure-agents`.

## Check and fix

The right-click menu's **Check and fix** (`--doctor`) checks: does something that may wreck
playback hold the input (the rule below); is the watcher agent running; is Start at Login on;
is only one watcher running. The safe fixes are switching the input to the built-in mic and
starting a loaded-but-dead watcher, each tried once. Start at Login off, the agent not
installed, or two watchers are reported as degraded and never changed. `Health.findings` is
pure and the selftest drives it. `--report` carries `findings` and exits 3 when anything
but the input is wrong; 1 means exactly that the input is taken.

## The alert rule

Two conditions, both in `Rules.verdict`, which is a pure function over device values:

| reason | when | why it is not the other one |
|:--|:--|:--|
| `bluetooth-input` | the default input is a Bluetooth device | this is the A2DP-to-HFP drop itself |
| `headset-mode` | input and output are the same non-built-in device | may be a USB headset in headset mode, which the transport does not reveal (some such devices lose no quality) |

A **built-in** input never alerts, and neither does an **input-only** device. That second
exclusion is the one doing real work: a USB microphone with no output taking the input is you
plugging a microphone in on purpose, and it cannot drag playback down because it has no
output. Alerting on "anything that is not built-in" would be a much simpler rule and
would be wrong every time you record something.

## How it avoids stealing focus

Three things, all of them required, none sufficient alone:

1. `NSApplication.setActivationPolicy(.accessory)` -- no Dock tile, never eligible to
   become the active app at launch.
2. `.nonactivatingPanel` -- clicking **Switch** or **Okay** does not activate this app, so
   the window you were typing in keeps key status and its insertion point.
3. `orderFrontRegardless()` rather than `makeKeyAndOrderFront(_:)` -- shown without ever
   asking to be key.

No button carries a `keyEquivalent`, deliberately: a Return or Escape equivalent on a
visible panel would swallow those keys from whatever you are actually typing in.

Measured live, Tue 22 Sep 2026, with another app frontmost: the panel appeared, a
**Switch** button was clicked with a posted HID event, the input moved from BlackHole 2ch
to the built-in mic, and `lsappinfo front` named the same frontmost app before and after.

## Where it sits

Window level **24**, one below `.statusBar` (25), so it never covers overlays drawn at that
level. `Rules.panelWindowLevel` is the single place that number lives and the selftest reads
that constant rather than restating it -- a test that asserts `25 - 1 < 25` is a test that
cannot fail.

## Acknowledging

**Okay** suppresses the panel for that specific device UID only. Plug the same headphones
in again after using something else and it alerts again, because the acknowledgement is
cleared the moment the input returns to a state that does not alert. Nothing else is
remembered: every evaluation re-derives the whole verdict from CoreAudio.

## Tests

`--selftest` drives the pure rules with fixtures; `tests/test_mic_undrop.sh` adds the live
CLI contract (valid JSON, exit code agreeing with the body, built-in first, a failed
switch changing nothing, an unknown flag not falling through into the watcher).

It passed on its first run, which is a red flag rather than a result, so six mutations
were introduced. The selftest catches each one; the table names the intended assertion,
and some mutations fail a second, related check too:

| mutation | caught by |
|:--|:--|
| alert on every non-built-in input device | _a usb mic that is input only is NOT an alert_ |
| drop the built-in-first ordering | _the built-in mic is the first switch target_ |
| offer output-only devices as switch targets | _an output-only device is never offered as a switch target_ |
| put the panel above the status bar level | _the panel's own level is below the status bar level_ |
| read a label absent from `print-disabled` as disabled | _print-disabled: absent label is not disabled_ |
| match the launchd label by substring instead of exactly | _print-disabled: a longer label is not ours_ |

The mutation control is _a usb mic that is input only is NOT an alert_: without it, a rule
that fired on every non-built-in device would pass both alert assertions and be
indistinguishable from the real one.

## Clicking a menu bar icon is not a testable operation

Menu bar extras reflow whenever another one appears or leaves, so a screen coordinate
measured in one command is wrong by the next. Three separate attempts to click this icon by
pixel landed on empty menu bar, then on another app's icon. Two things fix that, and both are worth
keeping:

- **`--show-panel`** posts a `DistributedNotificationCenter` message to the running
  instance. It is the left click's headless equivalent, and it reports honestly when
  nothing is running to receive it rather than exiting 0 into the void.
- The app **logs its own icon position** at startup, in CGEvent's top-left coordinates:
  `[status-item] click-at x=2023 y=15` in `~/Library/Logs/io.github.alex-foster-personal.mic-undrop.log`. The frame
  reads as unplaced (`x=15, y=0`) for about a second after the item is created, hence the
  3s delay.

With that, the real click was driven and verified: panel up, `lsappinfo front` naming the
same app before and after.

## A private macOS call

To decide whether it may register its own agent, the app looks up the private function
`responsibility_get_pid_responsible_for_pid` with `dlsym`. A macOS update may break it.

## Two bugs worth not rediscovering

- **The delegate was a local `let` inside a switch case.** `NSApplication` holds its
  delegate weakly, and ARC is free to release a local at its **last use** -- the
  assignment, not the end of `app.run()`. Observed live: the panel appeared and then
  vanished a few seconds later with the process still running and `CGWindowListCopyWindowInfo`
  reporting zero windows. It is a file-scope variable now.
- **`AudioObjectGetPropertyData` hands back a +1 retained `CFStringRef`.** Reading it into
  a plain `CFString?` leaks a reference per call, and device names are read for every
  device on every default-input change.

## Known gaps

- **Install, reinstall and `--uninstall` have been tested on one Mac only** (macOS 26.5, ad-hoc signed).
- **The live measurements on this page came from an earlier build of the same code**, not from
  a build of this repository. *Check and fix* has only been exercised with fixtures.
- **The Bluetooth branch has not been tested on real headphones.** `bluetooth-input` is
  exercised only by fixtures and by `--demo`. The end-to-end live proof used the
  `headset-mode` branch, staged by putting both the default input and output on
  BlackHole 2ch; the panel appeared on its own, **Switch** restored the built-in mic, and
  the panel dismissed itself.
- **It does not know which app took the mic**, only which device. `kAudioDevicePropertyDeviceIsRunningSomewhere`
  plus the CoreAudio client list could name the offending process, which would turn
  "Example Headphones have taken mac audio" into "Google Meet has taken your headphones".
- **The menu bar glyph has never been seen red.** `setAlerting(true, ...)` is only reached
  by a live alert, and the one staged alert predates the status item.
- **No verdict log**, so there is no history of what keeps grabbing the mic.

## License

Apache License 2.0, see [LICENSE](LICENSE).
