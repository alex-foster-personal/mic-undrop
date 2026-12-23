// main.swift -- the CLI, and the menu bar agent that watches the default input.
//
// The panel's Switch buttons and the menu's actions have CLI equivalents, so the app can be
// driven and tested headlessly.
//   --report    JSON state. 0 clean, 1 something took the input, 2 cannot look,
//               3 something else is wrong.
//   --devices   every input device, built-in first (the panel's button order).
//   --switch X  the panel's "Switch" button, by UID, exact name, or unique substring.
//   --demo      show the panel against a fake offender, to eyeball it without headphones.
//   --render-preview DIR   the real panel and menu bar symbols as PNG files, with made-up devices.
//   --selftest  the pure rules, with fixtures.
//   --doctor [--dry-run]   the menu's Check and fix: checks, then safe fixes.
//               0 clean, 1 broken, 3 degraded, 2 cannot look (Health.swift)
import AppKit
import CoreAudio

/// The menu bar item's left click, as a message. It gives "show the panel" a headless
/// equivalent, because clicking a menu bar icon by screen coordinate is not a testable
/// operation: menu bar extras reflow between runs.
let showPanelNotification = Notification.Name("io.github.alex-foster-personal.mic-undrop.show-panel")

// MARK: - shared reads

private func snapshot() throws -> (devices: [AudioDevice], input: AudioDevice?, output: AudioDevice?) {
    let devices = try CoreAudioSystem.allDevices()
    let inputID = try CoreAudioSystem.defaultInput()
    let outputID = try CoreAudioSystem.defaultOutput()
    return (devices,
            devices.first { $0.id == inputID },
            devices.first { $0.id == outputID })
}

private func json(_ object: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
          let text = String(data: data, encoding: .utf8) else { return "{}" }
    return text
}

private func describe(_ device: AudioDevice?) -> Any {
    guard let device else { return NSNull() }
    return ["name": device.name, "uid": device.uid, "transport": device.transportLabel,
            "built_in": device.isBuiltIn, "bluetooth": device.isBluetooth]
}

// MARK: - CLI

private func runReport() -> Int32 {
    do {
        let state = try snapshot()
        let verdict = Rules.verdict(input: state.input, output: state.output)
        let findings = (try? Health.observe().get()).map(Health.findings) ?? []
        print(json(["findings": findings.map { ["severity": $0.severity.rawValue, "title": $0.title] },
                    "input": describe(state.input),
                    "output": describe(state.output),
                    "alerting": verdict.isAlerting,
                    "reason": verdict.reason ?? NSNull(),
                    "switch_targets": Rules.switchTargets(devices: state.devices, excluding: state.input).map(\.name)]))
        // 1 means exactly "the input is taken", so it always agrees with `alerting`. Anything
        // else worth knowing (the watcher is down, Start at Login is off) is 3.
        if verdict.isAlerting { return 1 }
        return findings.isEmpty ? 0 : 3
    } catch {
        FileHandle.standardError.write("[ERROR] \(error)\n".data(using: .utf8)!)
        return 2
    }
}

private func runDevices() -> Int32 {
    do {
        let state = try snapshot()
        for device in Rules.switchTargets(devices: state.devices, excluding: nil) {
            let live = device.uid == state.input?.uid ? " *live*" : ""
            print("\(device.isBuiltIn ? "[built-in]" : "[\(device.transportLabel)]") \(device.name)\(live)  \(device.uid)")
        }
        return 0
    } catch {
        FileHandle.standardError.write("[ERROR] \(error)\n".data(using: .utf8)!)
        return 2
    }
}

private func runSwitch(_ key: String) -> Int32 {
    do {
        let state = try snapshot()
        let target = try Rules.resolve(key, in: state.devices)
        try CoreAudioSystem.setDefaultInput(target.id)
        // Read it back: AudioObjectSetPropertyData returning noErr is not proof the
        // system honoured the change (a device can vanish between the two calls).
        let now = try CoreAudioSystem.defaultInput()
        guard now == target.id else {
            FileHandle.standardError.write("[ERROR] set input to \(target.name) but the system kept \(now)\n".data(using: .utf8)!)
            return 1
        }
        print("[OK] input is now \(target.name)")
        return 0
    } catch {
        FileHandle.standardError.write("[ERROR] \(error)\n".data(using: .utf8)!)
        return 2
    }
}

/// Other running copies of this executable, counted by asking the process table rather than
/// by a pid file that can outlive the process it names.
private func runningInstanceCount() -> Int {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    process.arguments = ["-x", "MicUndrop"]
    let pipe = Pipe()
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return 0 }
    let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    process.waitUntilExit()
    let mine = String(ProcessInfo.processInfo.processIdentifier)
    return text.split(separator: "\n").filter { $0 != mine }.count
}

// MARK: - selftest and preview

private func device(_ name: String, _ transport: UInt32, input: Bool = true, output: Bool = true) -> AudioDevice {
    AudioDevice(id: 0, uid: "uid-\(name)", name: name, transport: transport, hasInput: input, hasOutput: output)
}

private func runRenderPreview(_ path: String) -> Int32 {
    let headphones = device("Example Headphones", kAudioDeviceTransportTypeBluetooth)
    let builtIn = device("MacBook Pro Microphone", kAudioDeviceTransportTypeBuiltIn, output: false)
    let desk = device("USB Microphone", kAudioDeviceTransportTypeUSB, output: false)
    do {
        try Preview.write(to: URL(fileURLWithPath: path), offender: headphones, devices: [headphones, builtIn, desk])
        return 0
    } catch {
        FileHandle.standardError.write("[ERROR] \(error)\n".data(using: .utf8)!)
        return 2
    }
}

private func runSelftest() -> Int32 {
    var failures: [String] = []
    var total = 0
    func check(_ what: String, _ ok: Bool) {
        total += 1
        print("\(ok ? "[PASS]" : "[FAIL]") \(what)")
        if !ok { failures.append(what) }
    }

    let builtInMic = device("MacBook Pro Microphone", kAudioDeviceTransportTypeBuiltIn, output: false)
    let builtInSpeakers = device("MacBook Pro Speakers", kAudioDeviceTransportTypeBuiltIn, input: false)
    let headphones = device("Example Headphones", kAudioDeviceTransportTypeBluetooth)
    let usbHeadset = device("Jabra Evolve", kAudioDeviceTransportTypeUSB)
    let usbMic = device("USB Microphone", kAudioDeviceTransportTypeUSB, output: false)
    let blackHole = device("BlackHole 2ch", kAudioDeviceTransportTypeVirtual)

    check("the built-in mic holding the input is not an alert",
          !Rules.verdict(input: builtInMic, output: builtInSpeakers).isAlerting)
    check("bluetooth headphones taking the input alerts",
          Rules.verdict(input: headphones, output: headphones).reason == AlertReason.bluetoothHoldsInput.rawValue)
    check("a usb headset on both ends is headset mode too",
          Rules.verdict(input: usbHeadset, output: usbHeadset).reason == AlertReason.sameDeviceBothWays.rawValue)
    // Mutation control: without this, a rule that fired on every non-built-in device would
    // pass both alert checks above and be indistinguishable from the real one.
    check("a usb mic that is input only is NOT an alert",
          !Rules.verdict(input: usbMic, output: builtInSpeakers).isAlerting)
    check("no input device at all is not an alert",
          !Rules.verdict(input: nil, output: builtInSpeakers).isAlerting)

    let targets = Rules.switchTargets(devices: [headphones, blackHole, builtInMic, usbMic], excluding: headphones)
    check("the built-in mic is the first switch target", targets.first?.name == builtInMic.name)
    check("the offending device is never offered as a switch target",
          !targets.contains { $0.uid == headphones.uid })
    check("an output-only device is never offered as a switch target",
          !Rules.switchTargets(devices: [builtInSpeakers, builtInMic], excluding: nil)
              .contains { $0.uid == builtInSpeakers.uid })
    check("remaining switch targets are sorted by name",
          targets.dropFirst().map(\.name) == ["BlackHole 2ch", "USB Microphone"])

    check("the headline reads as designed",
          Rules.headline(for: headphones) == "Example Headphones have taken mac audio")
    check("the second line says Bluetooth playback has dropped, without the reason code",
          Rules.subtitle(for: headphones, reason: AlertReason.bluetoothHoldsInput.rawValue)
              == "Mic is live on Bluetooth. Playback has dropped to headset-mode quality.")
    check("for a usb headset it only says playback may have dropped",
          Rules.subtitle(for: usbHeadset, reason: AlertReason.sameDeviceBothWays.rawValue)
              == "Mic is live on USB. Playback may have dropped to headset-mode quality.")
    check("the test panel still says nothing is wrong",
          Rules.subtitle(for: builtInMic, reason: "Test, nothing is actually wrong.")
              == "Mic is live on the built-in microphone. Test, nothing is actually wrong.")

    check("a device resolves by uid", (try? Rules.resolve("uid-USB Microphone", in: [headphones, usbMic]))?.name == usbMic.name)
    check("a device resolves by a unique substring", (try? Rules.resolve("microphone", in: [headphones, usbMic]))?.name == usbMic.name)
    check("an ambiguous substring is an error, not a guess",
          (try? Rules.resolve("o", in: [headphones, device("Focusrite", kAudioDeviceTransportTypeUSB)])) == nil)
    check("an unknown key is an error", (try? Rules.resolve("nothing-like-this", in: [headphones])) == nil)

    // The agent registration rules (AgentService.swift).
    for (what, ok) in AgentService.selfChecks() { check(what, ok) }

    // The panel must never cover anything drawn at the status-bar level.
    check("the panel's own level is below the status bar level",
          Rules.panelWindowLevel < NSWindow.Level.statusBar.rawValue)
    check("the panel's level is still above an ordinary window",
          Rules.panelWindowLevel > NSWindow.Level.normal.rawValue)

    // Check and fix (Health.swift): the judgement is pure, so every branch is driven with fixtures.
    let builtIn = device("MacBook Pro Microphone", kAudioDeviceTransportTypeBuiltIn)
    let healthy = Health.Observed(input: builtIn, output: device("Speakers", kAudioDeviceTransportTypeBuiltIn),
                                  builtInInput: builtIn, agent: .running, startsAtLogin: true, instances: 1)
    check("a healthy Mac gives Check and fix nothing to do", Health.findings(healthy).isEmpty)
    var taken = healthy
    taken.input = device("Example Headphones", kAudioDeviceTransportTypeBluetooth)
    let takenFindings = Health.findings(taken)
    check("bluetooth holding the input is broken, and the first fix switches to the built-in mic",
          Health.exitCode(takenFindings) == 1
          && Health.nextFix(takenFindings, tried: []) == takenFindings[0]
          && takenFindings[0].quickFix == "switch the input to MacBook Pro Microphone")
    var noBuiltIn = taken
    noBuiltIn.builtInInput = nil
    check("with no built-in mic to switch to, it stays broken and no fix is invented",
          Health.exitCode(Health.findings(noBuiltIn)) == 1
          && Health.nextFix(Health.findings(noBuiltIn), tried: []) == nil)
    // Mutation control: an input-only USB mic (someone recording) must stay silent here too.
    var recording = healthy
    recording.input = device("USB Microphone", kAudioDeviceTransportTypeUSB, input: true, output: false)
    check("an input-only USB mic is not a finding", Health.findings(recording).isEmpty)
    var degraded = healthy
    degraded.startsAtLogin = false
    degraded.instances = 2
    check("Start at Login off and two watchers are degraded only, never fixed",
          Health.nextFix(Health.findings(degraded), tried: []) == nil
          && Health.exitCode(Health.findings(degraded)) == 3)
    var dead = healthy
    dead.agent = Health.Observed.Agent.loadedNotRunning
    check("a loaded-but-dead watcher is kickstarted first", Health.findings(dead).first?.quickFix == Health.kickstart)
    var applied: [String] = []
    let stuck = Health.checkAndFix(look: { .success(takenFindings) },
                                   fix: { applied.append($0.id); return "[ERROR] fixture" })
    check("a fix that does not help runs once, and the run still ends broken",
          applied == ["input-taken"] && stuck.exitCode == 1)
    check("a run that cannot look exits 2 and fixes nothing",
          Health.checkAndFix(look: { .failure(LookFailure(description: "fixture")) },
                             fix: { applied.append($0.id); return "" }).exitCode == 2
          && applied.count == 1)
    let looked = Health.checkAndFix(dryRun: true, look: { .success(takenFindings) },
                                    fix: { applied.append($0.id); return "" })
    check("a dry run reports the broken finding and fixes nothing", looked.exitCode == 1 && applied.count == 1)

    print(failures.isEmpty ? "\n[OK] \(total) checks passed" : "\n[FAIL] \(failures.count) of \(total) failed")
    return failures.isEmpty ? 0 : 1
}

// MARK: - the agent

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: AlertPanel!
    private var status: StatusItemController!
    private var acknowledgedUID: String?
    private let demo: Bool

    init(demo: Bool) {
        self.demo = demo
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // .accessory: no Dock tile, and the app is never a candidate for activation. This
        // is half of the "does not steal focus" guarantee; the panel's style mask is the rest.
        NSApp.setActivationPolicy(.accessory)
        panel = AlertPanel(onSwitch: { [weak self] in self?.switchTo($0) },
                           onDismiss: { [weak self] in self?.acknowledge() })
        status = StatusItemController(onTest: { [weak self] in self?.showTestPanel() },
                                      onQuit: { NSApp.terminate(nil) },
                                      onCheckAndFix: { [weak self] in self?.runCheckAndFix() })
        if demo {
            showDemo()
            return
        }
        DistributedNotificationCenter.default().addObserver(
            forName: showPanelNotification, object: nil, queue: .main) { [weak self] _ in
            self?.showTestPanel()
        }
        do {
            try CoreAudioSystem.watchDefaultInput { [weak self] in self?.evaluate() }
        } catch {
            FileHandle.standardError.write("[ERROR] could not watch the default input: \(error)\n".data(using: .utf8)!)
            exit(2)
        }
        evaluate()
    }

    /// The whole decision, re-derived from the machine every time. Nothing is remembered
    /// except which device the user has already said Okay to.
    private func evaluate() {
        guard let state = try? snapshot() else { return }
        let verdict = Rules.verdict(input: state.input, output: state.output)
        status?.setAlerting(verdict.isAlerting, input: state.input)
        guard verdict.isAlerting, let offender = state.input else {
            acknowledgedUID = nil
            panel.dismiss()
            return
        }
        guard offender.uid != acknowledgedUID else { return }
        panel.show(offender: offender,
                   targets: Rules.switchTargets(devices: state.devices, excluding: offender),
                   reason: verdict.reason ?? "")
    }

    private func switchTo(_ device: AudioDevice) {
        do {
            try CoreAudioSystem.setDefaultInput(device.id)
        } catch {
            FileHandle.standardError.write("[ERROR] switch failed: \(error)\n".data(using: .utf8)!)
        }
        panel.dismiss()
        // The listener fires on its own, but re-evaluating here means the panel reappears
        // immediately if the switch did not take rather than looking like it worked.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.evaluate() }
    }

    private func acknowledge() {
        if let state = try? snapshot() { acknowledgedUID = state.input?.uid }
        panel.dismiss()
    }

    /// The menu bar item's left click. Shows the real panel for whatever holds the input
    /// right now, whether or not it would have alerted -- this is the "prove it works"
    /// path, so it must not be gated on the verdict.
    ///
    /// It SHOWS rather than toggles, deliberately. NSStatusBarButton sends its action on
    /// both mouse-down and mouse-up (measured: two calls per click, both reporting
    /// `leftMouseUp`), so a toggle opened the panel and shut it again within the same
    /// click and looked exactly like a handler that never ran. Showing is idempotent.
    /// Okay closes it.
    private func showTestPanel() {
        guard let state = try? snapshot() else {
            FileHandle.standardError.write("[ERROR] could not read the audio devices\n".data(using: .utf8)!)
            return
        }
        let offender = state.input ?? device("no input device", kAudioDeviceTransportTypeUnknown)
        let verdict = Rules.verdict(input: state.input, output: state.output)
        panel.show(offender: offender,
                   targets: Rules.switchTargets(devices: state.devices, excluding: state.input),
                   reason: verdict.reason ?? "Test, nothing is actually wrong.")
    }

    /// The menu's Check and fix. Runs off the main thread, then says what happened in one
    /// alert: it was pressed by hand, so taking focus for the answer is what was asked for.
    private func runCheckAndFix() {
        DispatchQueue.global(qos: .userInitiated).async {
            let out = Health.checkAndFix()
            DispatchQueue.main.async {
                self.evaluate()
                Self.say(out.lines.joined(separator: "\n"))
            }
        }
    }

    static func say(_ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Mic Undrop: Check and fix"
        alert.informativeText = text
        alert.runModal()
    }

    private func showDemo() {
        let fake = device("Example Headphones", kAudioDeviceTransportTypeBluetooth)
        let targets = (try? snapshot().devices).map { Rules.switchTargets(devices: $0, excluding: fake) } ?? []
        panel.show(offender: fake, targets: targets, reason: AlertReason.bluetoothHoldsInput.rawValue)
    }
}

// MARK: - entry

// File scope, NOT a local in the switch below: NSApplication holds its delegate weakly, and
// ARC is free to release a local at its last use -- which is the assignment, not the end of
// app.run(). Observed live: the panel appeared and then vanished a few seconds later with
// the process still running.
private var appDelegate: AppDelegate?

let arguments = Array(CommandLine.arguments.dropFirst())
if let rc = AgentService.handleCLI(arguments, agents: LoginItem.agents) { exit(rc) }
/// The watcher runs only as the launchd agent: `--agent` from the bundled plist, or a bare argv
/// from a legacy ~/Library/LaunchAgents job that --ensure-agents has not migrated yet.
let isWatcher = arguments == ["--agent"] || (arguments.isEmpty && AgentService.isLaunchedAs(LoginItem.label))
switch arguments.first {
case "--report":   exit(runReport())
case "--doctor":   exit(Health.checkAndFix(dryRun: arguments.contains("--dry-run"), onLine: { print($0) }).exitCode)
case "--devices":  exit(runDevices())
case "--show-panel":
    // Honest about reach: this posts to a running instance and cannot itself draw anything.
    let others = runningInstanceCount()
    DistributedNotificationCenter.default().postNotificationName(showPanelNotification, object: nil,
                                                                userInfo: nil, deliverImmediately: true)
    if others == 0 {
        FileHandle.standardError.write("[ERROR] no Mic Undrop instance is running to show it\n".data(using: .utf8)!)
        exit(1)
    }
    print("[OK] asked \(others) running instance(s) to show the panel")
    exit(0)
case "--render-preview":
    guard arguments.count == 2 else {
        FileHandle.standardError.write("[ERROR] --render-preview needs a folder\n".data(using: .utf8)!)
        exit(2)
    }
    exit(runRenderPreview(arguments[1]))
case "--selftest": exit(runSelftest())
case "--login-item":
    switch arguments.count == 2 ? arguments[1] : "status" {
    case "on":  exit(LoginItem.setEnabled(true) ? 0 : 1)
    case "off": exit(LoginItem.setEnabled(false) ? 0 : 1)
    case "status":
        guard LoginItem.isInstalled else { print("not-installed"); exit(1) }
        print(LoginItem.isEnabled ? "on" : "off")
        exit(0)
    default:
        FileHandle.standardError.write("[ERROR] --login-item takes on, off, or status\n".data(using: .utf8)!)
        exit(2)
    }
case "--switch":
    guard arguments.count == 2 else {
        FileHandle.standardError.write("[ERROR] --switch needs a device uid, name, or unique substring\n".data(using: .utf8)!)
        exit(2)
    }
    exit(runSwitch(arguments[1]))
case "--help":
    print("""
    Mic Undrop -- warns when something takes the Mac's audio input.
      --report     JSON state. 0 clean, 1 input taken, 3 something else is wrong, 2 cannot look
      --devices    input devices, built-in first
      --switch X   set the default input by uid, name, or unique substring
      --show-panel the menu bar item's left click: show the panel in the running instance
      --login-item on|off|status   the menu's Start at Login checkbox
      --demo       show the panel against a fake offender
      --render-preview DIR   draw the panel to PNG files, offscreen, with made-up devices
      --doctor [--dry-run]   the menu's Check and fix: applies safe fixes, or only looks. 0 clean, 1 broken, 3 degraded, 2 cannot look
      --selftest   the pure rules
      --ensure-agents   register the watcher agent with launchd (SMAppService), migrate a legacy one, start it
      --remove-agents   unregister it    --agents   JSON: what launchd says about it
      --agent      run the watcher (what the agent runs)
      (no flag)    same as --ensure-agents: opening the app from Finder starts the watcher
    """)
    exit(0)
case nil where !isWatcher:
    // Opened from Finder, Spotlight or `open`: make sure the agent is up, then get out of its way.
    exit(AgentService.handleCLI(["--ensure-agents"], agents: LoginItem.agents)!)
default:
    let isDemo = arguments.first == "--demo"
    if isWatcher { AgentService.redirectOutput(stdout: nil, stderr: LoginItem.logURL) }
    if let unknown = arguments.first, !isDemo, !isWatcher {
        FileHandle.standardError.write("[ERROR] unknown argument '\(unknown)' -- see --help\n".data(using: .utf8)!)
        exit(2)
    }
    let app = NSApplication.shared
    appDelegate = AppDelegate(demo: isDemo)
    app.delegate = appDelegate
    app.run()
}
