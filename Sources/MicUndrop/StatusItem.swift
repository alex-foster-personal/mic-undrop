// StatusItem.swift -- the menu bar item.
//
//   left click  -> force the red panel open, so the thing can be tested without headphones
//   right click -> the menu: app name, live input, Check and fix, Start at Login, Quit
//
// The glyph is an OUTLINE mic when idle and a filled red slashed mic when alerting,
// deliberately not a slashed mic at rest: a mic with a line through it reads as "muted", and
// other apps already put that glyph in the menu bar.
import AppKit

final class StatusItemController {
    private let item: NSStatusItem
    private let onTest: () -> Void
    private let onQuit: () -> Void
    private let onCheckAndFix: () -> Void

    init(onTest: @escaping () -> Void, onQuit: @escaping () -> Void,
         onCheckAndFix: @escaping () -> Void) {
        self.onTest = onTest
        self.onQuit = onQuit
        self.onCheckAndFix = onCheckAndFix
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        setAlerting(false, input: nil)
        // Logged because the icon's screen position is the only handle a test (or an agent)
        // has on it, and menu bar extras reflow whenever another one appears or leaves.
        // 3s, because the frame reads as unplaced (x=15, y=0) for the first second or so
        // after the item is created. Reported in CGEvent's top-left coordinates, which is
        // what anything clicking it will use -- NSWindow's own frame is bottom-left.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let frame = self?.item.button?.window?.frame,
                  let height = NSScreen.screens.first?.frame.height else { return }
            FileHandle.standardError.write(
                "[status-item] click-at x=\(Int(frame.midX)) y=\(Int(height - frame.midY))\n"
                    .data(using: .utf8)!)
        }
    }

    static func glyph(alerting: Bool) -> NSImage? {
        NSImage(systemSymbolName: alerting ? "mic.slash.fill" : "mic",
                accessibilityDescription: alerting ? "Mic Undrop: something took the mic" : "Mic Undrop: input is fine")
    }

    /// Both the glyph and the tooltip are re-derived from the live verdict, so the menu bar
    /// never claims a state the app is not in.
    func setAlerting(_ alerting: Bool, input: AudioDevice?) {
        guard let button = item.button else { return }
        button.image = Self.glyph(alerting: alerting)
        button.image?.isTemplate = !alerting
        button.contentTintColor = alerting ? .systemRed : nil
        button.toolTip = "Mic Undrop -- input: \(input?.name ?? "unknown")"
    }

    @objc private func clicked() {
        // NSStatusBarButton sends this action on BOTH mouse-down and mouse-up, so anything
        // reached from here must be idempotent. `onTest` shows the panel; it does not toggle.
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else {
            onTest()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        menu.addItem(disabled("Mic Undrop \(version)"))
        let liveInput = (try? CoreAudioSystem.defaultInput())
            .flatMap { try? CoreAudioSystem.device($0).name } ?? "unknown"
        menu.addItem(disabled("Input: \(liveInput)"))
        menu.addItem(.separator())

        let check = NSMenuItem(title: "Check and fix", action: #selector(checkPressed), keyEquivalent: "")
        check.target = self
        check.image = NSImage(systemSymbolName: "stethoscope", accessibilityDescription: nil)
        check.toolTip = "MicUndrop --doctor"
        menu.addItem(check)
        menu.addItem(.separator())

        let test = NSMenuItem(title: "Show the alert panel (test)", action: #selector(testPressed), keyEquivalent: "")
        test.target = self
        menu.addItem(test)
        menu.addItem(.separator())

        let login = NSMenuItem(title: "Start at Login", action: #selector(loginPressed), keyEquivalent: "")
        login.target = self
        if LoginItem.isInstalled {
            login.state = LoginItem.isEnabled ? .on : .off
        } else {
            // Honest rather than convenient: nothing installed the agent, so there is no
            // login state to toggle. Saying so beats an unchecked box that does nothing.
            login.isEnabled = false
            login.toolTip = "Not installed as an agent -- run ./install.sh"
        }
        menu.addItem(login)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Mic Undrop", action: #selector(quitPressed), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil     // put the left-click action back for the next click
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        return entry
    }

    @objc private func testPressed() { onTest() }
    @objc private func quitPressed() { onQuit() }
    @objc private func checkPressed() { onCheckAndFix() }

    @objc private func loginPressed(_ sender: NSMenuItem) {
        guard LoginItem.setEnabled(sender.state == .off) else {
            NSSound.beep()
            FileHandle.standardError.write("[ERROR] launchctl refused the Start at Login change\n".data(using: .utf8)!)
            return
        }
    }
}
