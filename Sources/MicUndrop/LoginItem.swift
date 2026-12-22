// LoginItem.swift -- the watcher agent and the "Start at Login" toggle.
//
// The agent is io.github.alex-foster-personal.mic-undrop, shipped in the bundle (LaunchAgents/)
// and registered by the app itself with SMAppService (AgentService.swift).
//
// Start at Login is the job's launchctl enable/disable override and nothing else: `disable`
// persists across reboots and does not kill the running instance, which is what a menu
// checkbox should do. Unregistering would stop the watcher under the mouse that clicked it.
import Foundation

enum LoginItem {
    static let label = "io.github.alex-foster-personal.mic-undrop"
    static let agents = [AgentService.Agent(label: label, keepRunning: true)]
    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/\(label).log")
    }

    /// False when the agent is not registered -- running straight out of build/ for example.
    /// The menu greys the item out rather than offering a toggle that cannot work.
    static var isInstalled: Bool { AgentService.status(label) == .enabled }

    static var isEnabled: Bool { !AgentService.isDisabled(label) }

    /// Returns false if launchctl refused, so the caller can report it instead of showing a
    /// checkmark for a change that did not happen.
    static func setEnabled(_ enabled: Bool) -> Bool {
        AgentService.launchctl([enabled ? "enable" : "disable", "\(AgentService.domain)/\(label)"]).status == 0
    }
}
