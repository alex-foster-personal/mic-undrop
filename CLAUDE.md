# Mic Undrop

macOS 14+ menu bar app (Swift, SwiftPM, no dependencies). It watches the default audio input and
shows a panel when something takes it in a way that may wreck playback. Details: README.md.

## Commands

```bash
./build.sh                               # release build, assembles "build/Mic Undrop.app"
.build/release/MicUndrop --selftest      # pure rules, touches nothing
bash tests/test_mic_undrop.sh            # selftest plus live CLI contract; run ./build.sh first
.build/release/MicUndrop --report        # JSON state (contains device names and UIDs)
.build/release/MicUndrop --doctor --dry-run   # checks only, changes nothing
```

## Commands that change the machine (ask the user first)

- `./install.sh` and `./install.sh --uninstall`: install or remove the app and its launchd agent.
- `--ensure-agents`, `--remove-agents`, `--login-item on|off`: change launchd registration.
- Running the bundled app with no arguments, including `open`, is the same as `--ensure-agents`.
- `--switch X` and `--doctor` without `--dry-run` can change the default microphone.

## Key files

| file | what |
|:--|:--|
| `Sources/MicUndrop/main.swift` | CLI, selftest, app delegate |
| `Sources/MicUndrop/Rules.swift` | the alert rule and switch target order, pure |
| `Sources/MicUndrop/AudioDevices.swift` | the `AudioDevice` value type and CoreAudio calls |
| `Sources/MicUndrop/AlertPanel.swift` | the non-activating red panel |
| `Sources/MicUndrop/StatusItem.swift` | menu bar item and menu |
| `Sources/MicUndrop/Health.swift` | Check and fix (`--doctor`) |
| `Sources/MicUndrop/AgentService.swift` | launchd agent registration with SMAppService |
| `Sources/MicUndrop/LoginItem.swift` | agent label, Start at Login, log path |
| `LaunchAgents/` | the agent plist copied into the bundle |

## Conventions

- Keep decisions pure (values in, values out) and add a check in `runSelftest()` in main.swift.
- No button gets a `keyEquivalent`, and the panel must not take focus.
- CoreAudio errors are reported, not replaced with defaults.
- CI (`.github/workflows/ci.yml`) builds and runs the selftest; it does not run the live tests.
