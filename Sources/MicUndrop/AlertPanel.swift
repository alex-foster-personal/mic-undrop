// AlertPanel.swift -- the OTT red pulsing modal that must never steal focus.
//
// Three properties carry the whole "does not steal focus" claim, and all three are needed:
//   1. NSApplication.setActivationPolicy(.accessory) -- no Dock tile, the app is never
//      eligible to become the active application on launch.
//   2. .nonactivatingPanel -- clicking a button here does NOT activate this app, so the
//      window the user was typing in keeps its key status and its insertion point.
//   3. orderFrontRegardless() rather than makeKeyAndOrderFront(_:) -- the panel appears
//      without ever asking to be key.
// It sits one level UNDER .statusBar so it never covers overlays drawn at that level.
import AppKit

final class AlertPanel {
    private var panel: NSPanel?
    private let onSwitch: (AudioDevice) -> Void
    private let onDismiss: () -> Void

    init(onSwitch: @escaping (AudioDevice) -> Void, onDismiss: @escaping () -> Void) {
        self.onSwitch = onSwitch
        self.onDismiss = onDismiss
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
    }

    func show(offender: AudioDevice, targets: [AudioDevice], reason: String) {
        dismiss()
        let content = buildContent(offender: offender, targets: targets, reason: reason)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                            styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered,
                            defer: false)
        panel.contentView = content
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.worksWhenModal = true
        panel.level = NSWindow.Level(rawValue: Rules.panelWindowLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        position(panel)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                     y: frame.maxY - size.height - 24))
    }

    // MARK: - content

    private func buildContent(offender: AudioDevice, targets: [AudioDevice], reason: String) -> NSView {
        let root = NSView(frame: .zero)
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(calibratedRed: 0.12, green: 0.02, blue: 0.03, alpha: 0.97).cgColor
        root.layer?.cornerRadius = 16
        root.layer?.borderWidth = 3
        root.layer?.borderColor = NSColor.systemRed.cgColor
        pulse(root.layer!)

        let headline = label(Rules.headline(for: offender), size: 22, weight: .bold, color: .systemRed)
        // Only Bluetooth is certain to lose quality; a USB or virtual device may not.
        let dropped = reason == AlertReason.bluetoothHoldsInput.rawValue ? "has" : "may have"
        let subtitle = label("Mic is live on \(offender.transportLabel) -- playback \(dropped) dropped to headset-mode quality (\(reason)).",
                             size: 12, weight: .regular, color: NSColor.white.withAlphaComponent(0.72))
        subtitle.lineBreakMode = .byWordWrapping
        subtitle.preferredMaxLayoutWidth = 460

        let switches = NSStackView(views: targets.map(switchRow))
        switches.orientation = .vertical
        switches.alignment = .leading
        switches.spacing = 6

        // Never set a keyEquivalent on anything here: the panel is non-activating, and a
        // Return/Escape equivalent on a visible panel would swallow those keys from the
        // window the user is actually typing in.
        let okay = PillButton(title: "Okay", filled: true, target: self, action: #selector(okayPressed))

        let stack = NSStackView(views: [headline, subtitle] + (targets.isEmpty ? [] : [divider(), switchHeader()]) + [switches, okay])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 20, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: 504),
        ])
        root.frame = NSRect(origin: .zero, size: root.fittingSize)
        return root
    }

    private func switchRow(_ device: AudioDevice) -> NSView {
        let button = DeviceButton(device: device, target: self, action: #selector(switchPressed(_:)))
        button.setContentHuggingPriority(.required, for: .horizontal)

        let name = label(device.isBuiltIn ? "\(device.name)  (built-in)" : device.name,
                         size: 13, weight: .medium, color: .white)
        let row = NSStackView(views: [button, name])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func switchHeader() -> NSTextField {
        label("Give the mic back to:", size: 11, weight: .semibold,
              color: NSColor.white.withAlphaComponent(0.55))
    }

    private func divider() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.35).cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.widthAnchor.constraint(equalToConstant: 460).isActive = true
        return line
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.maximumNumberOfLines = 3
        return field
    }

    private func pulse(_ layer: CALayer) {
        let animation = CABasicAnimation(keyPath: "borderColor")
        animation.fromValue = NSColor.systemRed.withAlphaComponent(0.30).cgColor
        animation.toValue = NSColor.systemRed.cgColor
        animation.duration = 0.62
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "pulse")
    }

    // MARK: - actions

    @objc private func okayPressed() { onDismiss() }

    @objc private func switchPressed(_ sender: DeviceButton) { onSwitch(sender.device) }
}

/// The stock `.rounded` bezel is drawn for a light window chrome and all but disappears on
/// this panel's near-black red, so every button here paints its own pill.
private class PillButton: NSButton {
    private let filled: Bool

    init(title: String, filled: Bool, target: AnyObject, action: Selector) {
        self.filled = filled
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = filled ? 0 : 1.5
        layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.85).cgColor
        layer?.backgroundColor = (filled ? NSColor.systemRed : NSColor.systemRed.withAlphaComponent(0.14)).cgColor
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: filled ? NSColor.white : NSColor(calibratedRed: 1, green: 0.78, blue: 0.78, alpha: 1),
            .font: NSFont.systemFont(ofSize: filled ? 14 : 12, weight: .semibold),
        ])
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: filled ? 32 : 26).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: filled ? 92 : 78).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

private final class DeviceButton: PillButton {
    let device: AudioDevice
    init(device: AudioDevice, target: AnyObject, action: Selector) {
        self.device = device
        super.init(title: "Switch", filled: false, target: target, action: action)
    }
    required init?(coder: NSCoder) { fatalError("not used") }
}
