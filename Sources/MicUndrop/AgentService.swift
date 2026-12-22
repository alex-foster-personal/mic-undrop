// AgentService.swift -- the app's own launchd agent, registered with SMAppService.
//
// The agent plist ships INSIDE the bundle, in Contents/Library/LaunchAgents/<label>.plist, with
// a BundleProgram relative to the bundle, so nothing is written to ~/Library/LaunchAgents and
// the job follows the bundle when it is replaced at the same path.
//
// The app registers itself (`--ensure-agents`) instead of an installer script calling
// `launchctl bootstrap`. Some installer sandboxes refuse SMAppService.register()
// (SMAppServiceErrorDomain 57), `launchctl bootstrap` and `open` alike.
//
// A LEGACY job is a manually written ~/Library/LaunchAgents/<label>.plist with the same label;
// ensure() boots it out and deletes the file first, because a label cannot be loaded twice.
//
// smd files a registration under the caller's RESPONSIBLE process. Run from a shell, that is the
// terminal or whatever launched the shell, not this app: launchd then gets no bundle to resolve BundleProgram in and
// the job fails `108: Invalid path` / EX_CONFIG, or register is refused "Operation not permitted"
// (seen live). Spawning with responsibility disclaimed was tried and is NOT
// enough: BTM still recorded no app URL. So --ensure-agents and --remove-agents relaunch the app
// through LaunchServices (`open -W -n`), exactly as when it is opened from Finder. Being its own
// responsible process is not enough on its own: a copy started over ssh is too, and registering
// from there left the same EX_CONFIG job. So registration runs in-process only when the parent
// is launchd (pid 1), i.e. launchd or LaunchServices started this copy.
import Foundation
import ServiceManagement

enum AgentService {
    struct Agent {
        let label: String
        /// True for a KeepAlive agent that should always have a process, as the watcher is. False
        /// means idle between runs is normal; only the selftest uses that.
        let keepRunning: Bool
    }

    /// SMAppService.Status, as a plain value so the planner below stays pure.
    enum Status: String { case notRegistered, enabled, requiresApproval, notFound }

    enum Step: String, Equatable { case retireLegacy, register, kickstart }

    struct Failure: Error, CustomStringConvertible { let description: String }

    // ----- pure rules (driven by the selftest)

    /// What ensure() does for one agent, given what it observed. Throws when only a person can fix it.
    static func plan(agent: Agent, legacyPlist: Bool, disabled: Bool, status: Status,
                     loaded: Bool, running: Bool) throws -> [Step] {
        var steps: [Step] = []
        var loaded = loaded, running = running
        if legacyPlist { steps.append(.retireLegacy); loaded = false; running = false }
        // Start at Login turned off (launchctl disable) is a choice, not a fault: leave it alone.
        if disabled { return steps }
        switch status {
        case .requiresApproval:
            throw Failure(description: "\(agent.label) is waiting for approval: System Settings > General > Login Items & Extensions > Allow in the Background")
        case .notRegistered, .notFound:
            // notFound is also what a never-registered service reports once BTM holds no record
            // for it (seen after a bootout), so it registers too. A plist really
            // missing from the bundle is caught by ensure() before plan() is reached.
            steps.append(.register); return steps
        case .enabled:
            // Registered but not loaded: something booted it out. register() reloads it (measured:
            // bootout, status still `enabled`, register brings the pid back).
            if !loaded { steps.append(.register); return steps }
        }
        if agent.keepRunning && !running { steps.append(.kickstart) }
        return steps
    }

    /// Pure: a label's state in `launchctl print-disabled` output. ABSENT means enabled -- the
    /// list records overrides, not membership.
    static func isDisabled(inPrintDisabled text: String, label: String) -> Bool {
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\"\(label)\"") else { continue }
            return trimmed.hasSuffix("=> disabled")
        }
        return false
    }

    /// Pure: (running, pid) from `launchctl print gui/<uid>/<label>` output.
    static func parsePrint(_ text: String) -> (running: Bool, pid: Int?) {
        var running = false, pid: Int?
        for line in text.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t == "state = running" { running = true }
            if t.hasPrefix("pid = "), let n = Int(t.dropFirst(6)) { pid = n }
        }
        return (running, pid)
    }

    // ----- effects

    /// True when launchd started this process as `label`: launchd sets XPC_SERVICE_NAME to the
    /// job's label. Used only to keep a LEGACY job (plain argv, no `--agent`) working until it
    /// has been migrated.
    static func isLaunchedAs(_ label: String) -> Bool {
        ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label
    }

    static func service(_ label: String) -> SMAppService { .agent(plistName: "\(label).plist") }

    static func status(_ label: String) -> Status {
        switch service(label).status {
        case .notRegistered: return .notRegistered
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        @unknown default: return .notFound
        }
    }

    static func legacyPlist(_ label: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var domain: String { "gui/\(getuid())" }

    @discardableResult
    static func launchctl(_ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    static func isDisabled(_ label: String) -> Bool {
        isDisabled(inPrintDisabled: launchctl(["print-disabled", domain]).output, label: label)
    }

    struct JobState { let loaded: Bool; let running: Bool; let pid: Int? }

    static func job(_ label: String) -> JobState {
        let r = launchctl(["print", "\(domain)/\(label)"])
        guard r.status == 0 else { return JobState(loaded: false, running: false, pid: nil) }
        let p = parsePrint(r.output)
        return JobState(loaded: true, running: p.running, pid: p.pid)
    }

    private static func waitUntil(_ seconds: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            usleep(100_000)
        }
        return condition()
    }

    static func bundledPlist(_ label: String) -> URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/\(label).plist")
    }

    /// After a legacy plist is deleted, BTM keeps its record (same label, now disabled) for a few
    /// minutes, and until it purges it register() is refused "Operation not permitted" or the job
    /// spawns EX_CONFIG. Measured: 12 s to 3 min. So a migration retries for up
    /// to `legacyPurgeWait`; an ordinary register gets one attempt.
    static let legacyPurgeWait: TimeInterval = 240

    static func register(_ agent: Agent, afterRetiringLegacy: Bool) throws {
        let deadline = Date().addingTimeInterval(afterRetiringLegacy ? legacyPurgeWait : 0)
        var attempt = 0
        while true {
            attempt += 1
            var failure: String
            do {
                try service(agent.label).register()
                if waitUntil(5, { let j = job(agent.label); return agent.keepRunning ? j.running : j.loaded }) { return }
                failure = "registered but not \(agent.keepRunning ? "running" : "loaded")"
            } catch { failure = "SMAppService register failed: \(error)" }
            guard Date() < deadline else { throw Failure(description: "\(agent.label): \(failure) (attempt \(attempt))") }
            FileHandle.standardError.write("[..] \(agent.label): \(failure); waiting for macOS to drop the old job's record (attempt \(attempt))\n".data(using: .utf8)!)
            try? service(agent.label).unregister()
            Thread.sleep(forTimeInterval: 5)
        }
    }

    /// Register, heal and start each agent. Idempotent; returns one line per agent.
    @discardableResult
    static func ensure(_ agents: [Agent]) throws -> [String] {
        var lines: [String] = []
        for agent in agents {
            let label = agent.label
            guard FileManager.default.fileExists(atPath: bundledPlist(label).path) else {
                throw Failure(description: "\(label).plist is not in this bundle's Contents/Library/LaunchAgents")
            }
            let legacy = FileManager.default.fileExists(atPath: legacyPlist(label).path)
            if legacy && isLaunchedAs(label) {
                throw Failure(description: "\(label): cannot retire the legacy job from inside it; run --ensure-agents from a shell")
            }
            let before = job(label)
            let steps = try plan(agent: agent, legacyPlist: legacy, disabled: isDisabled(label),
                                 status: status(label), loaded: before.loaded, running: before.running)
            for step in steps {
                switch step {
                case .retireLegacy:
                    launchctl(["bootout", "\(domain)/\(label)"])
                    // bootout returns before launchd has torn the job down
                    guard waitUntil(5, { !job(label).loaded }) else {
                        throw Failure(description: "\(label): legacy job still loaded 5s after bootout")
                    }
                    try FileManager.default.removeItem(at: legacyPlist(label))
                case .register:
                    try register(agent, afterRetiringLegacy: legacy)
                case .kickstart:
                    let r = launchctl(["kickstart", "\(domain)/\(label)"])
                    guard r.status == 0 else { throw Failure(description: "\(label): kickstart failed: \(r.output)") }
                }
            }
            if isDisabled(label) {
                lines.append("[OK] \(label) Start at Login is off; left alone\(legacy ? " (legacy job retired)" : "")")
                continue
            }
            let ok = waitUntil(10, { let j = job(label); return agent.keepRunning ? j.running : j.loaded })
            guard ok else {
                throw Failure(description: "\(label) is not \(agent.keepRunning ? "running" : "loaded") 10s after \(steps.map(\.rawValue))")
            }
            let after = job(label)
            let did = steps.isEmpty ? "already up" : steps.map(\.rawValue).joined(separator: "+")
            lines.append("[OK] \(label) \(did)\(after.pid.map { " pid \($0)" } ?? "")")
        }
        return lines
    }

    /// Unregister each agent (stops it) and delete any legacy plist. For --uninstall.
    @discardableResult
    static func remove(_ agents: [Agent]) throws -> [String] {
        try agents.map { agent in
            let label = agent.label
            if FileManager.default.fileExists(atPath: legacyPlist(label).path) {
                launchctl(["bootout", "\(domain)/\(label)"])
                try FileManager.default.removeItem(at: legacyPlist(label))
            }
            if status(label) != .notRegistered {
                do { try service(label).unregister() } catch {
                    throw Failure(description: "\(label): SMAppService unregister failed: \(error)")
                }
            }
            return "[OK] \(label) removed"
        }
    }

    /// JSON for --agents: what launchd and SMAppService say about each agent, nothing inferred.
    static func reportJSON(_ agents: [Agent]) -> String {
        let rows: [[String: Any]] = agents.map { agent in
            let j = job(agent.label)
            var row: [String: Any] = ["label": agent.label, "status": status(agent.label).rawValue,
                                      "loaded": j.loaded, "running": j.running, "disabled": isDisabled(agent.label),
                                      "legacyPlist": FileManager.default.fileExists(atPath: legacyPlist(agent.label).path)]
            if let pid = j.pid { row["pid"] = pid }
            return row
        }
        let data = (try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    /// A bundled agent plist cannot name a log under $HOME (no expansion), so an agent sends its
    /// own stdout/stderr to the log it always had. Call first thing in agent mode.
    static func redirectOutput(stdout: URL?, stderr: URL) {
        func redirect(_ url: URL, _ fd: Int32) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let target = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
            guard target >= 0 else { return }
            dup2(target, fd)
            close(target)
        }
        if let stdout { redirect(stdout, STDOUT_FILENO) }
        redirect(stderr, STDERR_FILENO)
    }

    // ----- responsibility (see the header)

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t

    private static func symbol<T>(_ name: String, as: T.Type) throws -> T {
        guard let handle = dlopen(nil, RTLD_NOW), let sym = dlsym(handle, name) else {
            throw Failure(description: "libsystem has no \(name) on this macOS")
        }
        return unsafeBitCast(sym, to: T.self)
    }

    /// True only for a copy launchd or LaunchServices started (parent pid 1) that is its own
    /// responsible process. Responsibility alone is not enough: a process started over ssh is also
    /// responsible for itself, and registering from there left a job BTM cannot run (EX_CONFIG)
    /// and an unregister that fails with "Operation not permitted" (seen live).
    static func canRegisterInProcess() throws -> Bool {
        let responsible = try symbol("responsibility_get_pid_responsible_for_pid", as: ResponsibleFn.self)
        return getppid() == 1 && responsible(getpid()) == getpid()
    }

    static let relayEnv = "MIC_UNDROP_AGENT_CLI_RESULT"

    /// Run this app again through LaunchServices (`open -W -n`) with `arguments`, so it is its own
    /// responsible process, and hand back its output and exit code. The relaunched copy writes its
    /// exit code to the file named by MIC_UNDROP_AGENT_CLI_RESULT; no file is a failure, never a pass.
    static func runViaLaunchServices(_ arguments: [String]) throws -> Int32 {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else {
            throw Failure(description: "\(CommandLine.arguments[0]) is not inside an .app bundle; SMAppService needs one")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mic-undrop-agent-cli-\(getpid())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let out = dir.appendingPathComponent("stdout"), err = dir.appendingPathComponent("stderr")
        let result = dir.appendingPathComponent("exit")
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-W", "-n", "-g", "-j", "--stdout", out.path, "--stderr", err.path,
                          "--env", "\(relayEnv)=\(result.path)", app.path, "--args"] + arguments
        let openErr = Pipe()
        open.standardError = openErr
        try open.run()
        open.waitUntilExit()
        let openSaid = String(decoding: openErr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        // without -W's watch (see below) open can return first; give the copy time to write
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: result.path) { usleep(100_000) }
        if let text = try? Data(contentsOf: out) { FileHandle.standardOutput.write(text) }
        if let text = try? Data(contentsOf: err) { FileHandle.standardError.write(text) }
        // The result file is the answer. `open -W` itself exits 1 when the copy finishes before
        // open starts watching it ("initial call to kevent() failed"), which is a race, not a failure.
        if let code = (try? String(contentsOf: result, encoding: .utf8)).flatMap({ Int32($0) }) { return code }
        throw Failure(description: "the relaunched \(app.lastPathComponent) reported no exit code (open exited \(open.terminationStatus): \(openSaid))")
    }

    /// The agent CLI: --ensure-agents, --remove-agents, --agents. nil when not one of them.
    static func handleCLI(_ arguments: [String], agents: [Agent]) -> Int32? {
        func fail(_ error: Error) -> Int32 {
            FileHandle.standardError.write("[ERROR] \(error)\n".data(using: .utf8)!)
            return 1
        }
        func run(_ body: () throws -> [String]) -> Int32 {
            let relay = ProcessInfo.processInfo.environment[relayEnv]
            do {
                if try !canRegisterInProcess() {
                    // Relaunched yet still not eligible would loop; stop instead.
                    if relay != nil { throw Failure(description: "relaunched through open but still not a LaunchServices-started, self-responsible process") }
                    return try runViaLaunchServices(arguments)
                }
            } catch { return fail(error) }
            var code: Int32 = 0
            do { try body().forEach { print($0) } } catch { code = fail(error) }
            if let relay {
                fflush(stdout)
                do { try "\(code)".write(toFile: relay, atomically: true, encoding: .utf8) } catch { return fail(error) }
            }
            return code
        }
        switch arguments.first {
        case "--ensure-agents": return run { try ensure(agents) }
        case "--remove-agents": return run { try remove(agents) }
        case "--agents": print(reportJSON(agents)); return 0
        default: return nil
        }
    }

    /// Selftest checks for the planner.
    static func selfChecks() -> [(String, Bool)] {
        let up = Agent(label: "x", keepRunning: true), periodic = Agent(label: "y", keepRunning: false)
        func p(_ a: Agent, legacy: Bool = false, disabled: Bool = false, _ s: Status, loaded: Bool, running: Bool) -> [Step]? {
            try? plan(agent: a, legacyPlist: legacy, disabled: disabled, status: s, loaded: loaded, running: running)
        }
        return [
            ("an unregistered agent is registered", p(up, .notRegistered, loaded: false, running: false) == [.register]),
            ("a running registered agent is left alone", p(up, .enabled, loaded: true, running: true) == []),
            ("a registered agent that was booted out is re-registered", p(up, .enabled, loaded: false, running: false) == [.register]),
            ("a stopped keep-running agent is kickstarted", p(up, .enabled, loaded: true, running: false) == [.kickstart]),
            ("an idle periodic agent is not kickstarted", p(periodic, .enabled, loaded: true, running: false) == []),
            ("a legacy job is retired before registering", p(up, legacy: true, .notRegistered, loaded: true, running: true) == [.retireLegacy, .register]),
            ("a legacy job with the same label is retired then re-registered", p(up, legacy: true, .enabled, loaded: true, running: true) == [.retireLegacy, .register]),
            ("a disabled agent is never started", p(up, disabled: true, .enabled, loaded: false, running: false) == []),
            ("an agent waiting for approval fails loudly", p(up, .requiresApproval, loaded: false, running: false) == nil),
            ("a service BTM has no record of is registered", p(up, .notFound, loaded: false, running: false) == [.register]),
            ("print-disabled: absent label is not disabled", !isDisabled(inPrintDisabled: "\"other\" => disabled", label: "x")),
            ("print-disabled: a disabled label is disabled", isDisabled(inPrintDisabled: "\t\"x\" => disabled", label: "x")),
            ("print-disabled: a longer label is not ours", !isDisabled(inPrintDisabled: "\t\"x.helper\" => disabled", label: "x")),
            ("launchctl print: running pid is read", parsePrint("\tstate = running\n\tpid = 42\n") == (true, 42)),
            ("launchctl print: spawn failed is not running", parsePrint("\tstate = spawn failed\n").running == false),
        ]
    }
}
