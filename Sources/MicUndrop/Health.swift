// Health.swift -- "Check and fix" (the menu item and --doctor): check everything Mic Undrop
// depends on, try the safe fixes, and say what is still wrong.
//
//   [if] something that may wreck playback holds the input and a built-in mic exists [then]
//        broken, quick fix: switch the input to the built-in mic (the panel's top button)
//   [if] it holds the input and there is no built-in mic [then] broken, no quick fix
//   [if] the watcher agent is loaded but not running [then] broken, quick fix: start it
//   [if] the agent is not installed, Start at Login is off, or two watchers run [then]
//        degraded only, never fixed automatically
//   [if] CoreAudio cannot be read [then] cannot look (exit 2)
import AppKit
import CoreAudio
import Foundation

struct Finding: Equatable {
    enum Severity: String { case broken, degraded }

    let id: String
    let severity: Severity
    let title: String
    var detail: String = ""
    /// What the safe repair does, or nil when none is safe.
    var quickFix: String? = nil
}

struct LookFailure: Error, CustomStringConvertible { let description: String }

enum Health {
    struct Observed: Equatable {
        enum Agent: Equatable { case running, loadedNotRunning, notInstalled }
        var input: AudioDevice?
        var output: AudioDevice?
        var builtInInput: AudioDevice?
        var agent: Agent
        var startsAtLogin: Bool
        var instances: Int
    }

    static var kickstart: String { "MicUndrop --ensure-agents" }

    static func findings(_ o: Observed) -> [Finding] {
        var out: [Finding] = []
        let verdict = Rules.verdict(input: o.input, output: o.output)
        if verdict.isAlerting, let input = o.input {
            out.append(Finding(
                id: "input-taken", severity: .broken,
                title: Rules.headline(for: input) + " (\(verdict.reason ?? ""))",
                detail: input.isBluetooth
                    ? "Playback drops to headset mode while this device holds the input."
                    : "Playback may drop to headset mode while this device holds the input.",
                quickFix: o.builtInInput.map { "switch the input to \($0.name)" }))
        }
        switch o.agent {
        case .running: break
        case .loadedNotRunning:
            out.append(Finding(id: "agent", severity: .broken, title: "\(LoginItem.label) is loaded but not running",
                                    detail: "Nothing is watching the input.", quickFix: kickstart))
        case .notInstalled:
            out.append(Finding(id: "agent", severity: .degraded, title: "the watcher agent is not installed",
                                    detail: "Open Mic Undrop once, or run MicUndrop --ensure-agents."))
        }
        if o.agent != .notInstalled, !o.startsAtLogin {
            out.append(Finding(id: "login", severity: .degraded, title: "Start at Login is off",
                                    detail: "It runs now but will not come back after a reboot."))
        }
        if o.instances > 1 {
            out.append(Finding(id: "instances", severity: .degraded, title: "\(o.instances) watchers are running",
                                    detail: "Each one shows its own panel."))
        }
        return out
    }

    // MARK: - effects

    static func observe() -> Result<Observed, LookFailure> {
        let devices: [AudioDevice]
        let inputID, outputID: AudioDeviceID
        do {
            devices = try CoreAudioSystem.allDevices()
            inputID = try CoreAudioSystem.defaultInput()
            outputID = try CoreAudioSystem.defaultOutput()
        } catch { return .failure(LookFailure(description: "CoreAudio could not be read: \(error)")) }
        let print = run("/bin/launchctl", ["print", "gui/\(getuid())/\(LoginItem.label)"])
        let agent: Observed.Agent = !LoginItem.isInstalled ? .notInstalled
            : (print.code == 0 && print.out.contains("state = running")) ? .running : .loadedNotRunning
        let pgrep = run("/usr/bin/pgrep", ["-x", "MicUndrop"])
        let mine = String(ProcessInfo.processInfo.processIdentifier)
        let watchers = pgrep.out.split(separator: "\n").filter { $0 != mine }.count
            + (isWatcher ? 1 : 0)   // this process is a watcher only when it is the agent
        return .success(Observed(input: devices.first { $0.id == inputID }, output: devices.first { $0.id == outputID },
                                 builtInInput: devices.first { $0.isBuiltIn && $0.hasInput },
                                 agent: agent, startsAtLogin: LoginItem.isEnabled, instances: watchers))
    }

    static func apply(_ f: Finding) -> String {
        switch f.id {
        case "input-taken":
            guard case .success(let o) = observe(), let builtIn = o.builtInInput else { return "[ERROR] no built-in input" }
            do {
                try CoreAudioSystem.setDefaultInput(builtIn.id)
                return (try? CoreAudioSystem.defaultInput()) == builtIn.id
                    ? "[OK] input is now \(builtIn.name)" : "[ERROR] the system kept the old input"
            } catch { return "[ERROR] \(error)" }
        case "agent":
            do { return try AgentService.ensure(LoginItem.agents).joined(separator: "\n") }
            catch { return "[ERROR] \(error)" }
        default:
            return "[ERROR] no quick fix named \(f.id)"
        }
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String]) -> (code: Int32, out: String) {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: - check and fix

    /// The most quick fixes one run will try before it gives up.
    static let maxFixes = 2

    /// The next safe fix to try, or nil. Only a broken finding is ever fixed, and never twice.
    static func nextFix(_ findings: [Finding], tried: Set<String>) -> Finding? {
        guard tried.count < maxFixes else { return nil }
        return findings.first { $0.severity == .broken && $0.quickFix != nil && !tried.contains($0.id) }
    }

    /// 0 clean, 1 broken, 3 degraded, 2 cannot look (nil).
    static func exitCode(_ findings: [Finding]?) -> Int32 {
        guard let findings else { return 2 }
        if findings.contains(where: { $0.severity == .broken }) { return 1 }
        return findings.isEmpty ? 0 : 3
    }

    /// Look, apply the safe fixes one at a time, look again, and say what is left. A dry run only looks.
    static func checkAndFix(dryRun: Bool = false,
                            look: () -> Result<[Finding], LookFailure> = { observe().map(findings) },
                            fix: (Finding) -> String = apply,
                            onLine: (String) -> Void = { _ in }) -> (lines: [String], exitCode: Int32) {
        var lines: [String] = []
        func say(_ line: String) { lines.append(line); onLine(line) }
        var tried: Set<String> = []
        while true {
            let found: [Finding]
            switch look() {
            case .failure(let error):
                say("[ERROR] cannot look: \(error)")
                return (lines, exitCode(nil))
            case .success(let value):
                found = value
            }
            if !dryRun, let next = nextFix(found, tried: tried) {
                say("-> \(next.title)")
                say("fix: \(next.quickFix ?? "-")")
                say(fix(next))
                tried.insert(next.id)
                continue
            }
            for finding in found {
                say("[\(finding.severity == .broken ? "ERROR" : "WARN")] \(finding.title). \(finding.detail)")
            }
            if found.isEmpty { say("[OK] nothing broken, nothing degraded") }
            return (lines, exitCode(found))
        }
    }
}
