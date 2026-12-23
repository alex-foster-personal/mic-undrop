// Preview.swift -- `--render-preview DIR` draws the real alert panel and menu bar symbols to PNG files,
// for the README. The devices are made up. No window is put on screen and no audio device is read or changed.
import AppKit

enum Preview {
    static func write(to dir: URL, offender: AudioDevice, devices: [AudioDevice]) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let panel = AlertPanel(onSwitch: { _ in }, onDismiss: {})
        // The two ends of the border's pulse.
        for (name, phase) in [("panel-dim", 0.0), ("panel-bright", 1.0)] {
            let content = panel.buildContent(offender: offender,
                                             targets: Rules.switchTargets(devices: devices, excluding: offender),
                                             reason: Rules.verdict(input: offender, output: offender).reason ?? "")
            content.layer?.removeAllAnimations()
            content.layer?.borderColor = AlertPanel.pulseColor(phase).cgColor
            try png(of: content).write(to: dir.appendingPathComponent(name + ".png"), options: .atomic)
        }
        for (name, alerting) in [("mic-fine", false), ("mic-taken", true)] {
            guard let glyph = StatusItemController.glyph(alerting: alerting) else { throw Failure.noBitmap(name) }
            let view = NSImageView(image: glyph)
            view.contentTintColor = alerting ? .systemRed : .black
            view.frame = NSRect(x: 0, y: 0, width: 24, height: 24)
            try png(of: view).write(to: dir.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }

    enum Failure: Error { case noBitmap(String) }

    /// Draws a view and its layers at 3x, inside a window that is never ordered in.
    static func png(of view: NSView) throws -> Data {
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        view.wantsLayer = true
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let size = view.bounds.size, scale = 3
        guard let bitmap = NSBitmapImageRep(
                  bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw Failure.noBitmap("view") }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failure.noBitmap("png") }
        return data
    }
}
