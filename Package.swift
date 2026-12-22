// swift-tools-version:5.9
// Mic Undrop: warns when something takes the Mac's audio INPUT, because on a Bluetooth
// headset that silently drops playback from A2DP to HFP (headset mode) and the audio
// quality collapses. See README.md.
import PackageDescription

let package = Package(
    name: "MicUndrop",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "MicUndrop", path: "Sources/MicUndrop")]
)
