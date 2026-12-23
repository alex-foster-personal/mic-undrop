// Rules.swift -- pure functions over AudioDevice values. No CoreAudio, no AppKit, no clock.
// --selftest drives exactly these, so a rule change is testable without pairing headphones.
import CoreGraphics
import Foundation

/// Why the current input device is worth interrupting the user about.
enum AlertReason: String {
    /// A Bluetooth device holds the input. This is the one that costs audio quality: the
    /// moment a BT headset's microphone is opened, the link drops A2DP for HFP/HSP and
    /// playback collapses to a low-quality mono voice codec.
    case bluetoothHoldsInput = "bluetooth-input"
    /// Input and output are the same non-built-in device. That may be headset mode, whatever
    /// the transport says -- it catches USB headsets too.
    case sameDeviceBothWays = "headset-mode"
}

struct Verdict: Equatable {
    let reason: String?
    var isAlerting: Bool { reason != nil }
}

enum Rules {
    /// One level UNDER `.statusBar`, so the panel never covers overlays drawn at that level.
    /// Named here rather than inlined in AlertPanel so the selftest reads the value the panel
    /// actually uses.
    static let panelWindowLevel = Int(CGWindowLevelForKey(CGWindowLevelKey.statusWindow)) - 1

    /// The only place the alert condition is decided.
    static func verdict(input: AudioDevice?, output: AudioDevice?) -> Verdict {
        guard let input else { return Verdict(reason: nil) }
        if input.isBuiltIn { return Verdict(reason: nil) }
        if input.isBluetooth { return Verdict(reason: AlertReason.bluetoothHoldsInput.rawValue) }
        if let output, output.uid == input.uid, output.hasOutput {
            return Verdict(reason: AlertReason.sameDeviceBothWays.rawValue)
        }
        return Verdict(reason: nil)
    }

    /// Switch targets offered on the panel: every input device other than the offender,
    /// built-in first (it is almost always the right answer), then the rest by name.
    static func switchTargets(devices: [AudioDevice], excluding current: AudioDevice?) -> [AudioDevice] {
        devices
            .filter { $0.hasInput && $0.uid != current?.uid }
            .sorted { a, b in
                if a.isBuiltIn != b.isBuiltIn { return a.isBuiltIn }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    /// "Example Headphones have taken mac audio"
    static func headline(for device: AudioDevice) -> String {
        "\(device.name) have taken mac audio"
    }

    /// The panel's second line. The reason codes stay in `--report`; any other text is shown as it is.
    static func subtitle(for device: AudioDevice, reason: String) -> String {
        let live = "Mic is live on \(device.transportName)."
        switch AlertReason(rawValue: reason) {
        case .bluetoothHoldsInput: return live + " Playback has dropped to headset-mode quality."
        // Only Bluetooth is certain to lose quality; a USB or virtual device may not.
        case .sameDeviceBothWays: return live + " Playback may have dropped to headset-mode quality."
        case nil: return live + " " + reason
        }
    }

    /// Match a `--switch` argument against a device by UID first, then exact name, then a
    /// case-insensitive substring of the name. Ambiguity is an error rather than a guess.
    static func resolve(_ key: String, in devices: [AudioDevice]) throws -> AudioDevice {
        let inputs = devices.filter(\.hasInput)
        if let exact = inputs.first(where: { $0.uid == key }) { return exact }
        if let named = inputs.first(where: { $0.name == key }) { return named }
        let fuzzy = inputs.filter { $0.name.localizedCaseInsensitiveContains(key) }
        guard fuzzy.count == 1 else { throw AudioError.noSuchDevice(key) }
        return fuzzy[0]
    }
}
