// AudioDevices.swift -- the only place CoreAudio is touched. Everything above this file
// works on the plain `AudioDevice` value type, so the rules are testable without a Mac
// that happens to have headphones paired to it.
import CoreAudio
import Foundation

struct AudioDevice: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    let hasInput: Bool
    let hasOutput: Bool

    var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }
    var isBluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// The transport as the panel's sentence says it.
    var transportName: String {
        switch transportLabel {
        case "built-in": return "the built-in microphone"
        case "bluetooth", "bluetooth-le": return "Bluetooth"
        case "usb", "hdmi": return transportLabel.uppercased()
        case "displayport": return "DisplayPort"
        case "airplay": return "AirPlay"
        case "thunderbolt": return "Thunderbolt"
        case "continuity": return "Continuity Camera"
        case "aggregate", "virtual": return "\(transportLabel == "virtual" ? "a virtual" : "an aggregate") device"
        default: return "another device"
        }
    }

    var transportLabel: String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "built-in"
        case kAudioDeviceTransportTypeBluetooth: return "bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: return "bluetooth-le"
        case kAudioDeviceTransportTypeUSB: return "usb"
        case kAudioDeviceTransportTypeAggregate: return "aggregate"
        case kAudioDeviceTransportTypeVirtual: return "virtual"
        case kAudioDeviceTransportTypeDisplayPort: return "displayport"
        case kAudioDeviceTransportTypeHDMI: return "hdmi"
        case kAudioDeviceTransportTypeAirPlay: return "airplay"
        case kAudioDeviceTransportTypeThunderbolt: return "thunderbolt"
        case kAudioDeviceTransportTypeContinuityCaptureWired,
             kAudioDeviceTransportTypeContinuityCaptureWireless: return "continuity"
        default: return "other"
        }
    }
}

enum AudioError: Error, CustomStringConvertible {
    case osStatus(String, OSStatus)
    case noSuchDevice(String)

    var description: String {
        switch self {
        case let .osStatus(what, code): return "\(what) failed with OSStatus \(code)"
        case let .noSuchDevice(key): return "no input device matching '\(key)'"
        }
    }
}

// Fail fast: every CoreAudio call is checked, nothing is defaulted on error. A silent
// fallback here would report "built-in mic is live" on a machine where the query failed.
private func check(_ what: String, _ status: OSStatus) throws {
    guard status == noErr else { throw AudioError.osStatus(what, status) }
}

private func address(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
    -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

enum CoreAudioSystem {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func deviceIDs() throws -> [AudioDeviceID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        try check("AudioObjectGetPropertyDataSize(devices)",
                  AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size))
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard !ids.isEmpty else { return [] }
        try check("AudioObjectGetPropertyData(devices)",
                  AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids))
        return ids
    }

    static func channelCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) throws -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        // A device with no stream in this scope answers with an error rather than zero.
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        try check("AudioObjectGetPropertyData(streamConfiguration)",
                  AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw))
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) throws -> String {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        // CoreAudio hands back a +1 retained CFStringRef, so it is taken as Unmanaged and
        // released here. Reading it into a plain `CFString?` leaks one reference per call,
        // and this runs on every device on every default-input change.
        var value: Unmanaged<CFString>? = nil
        try check("AudioObjectGetPropertyData(string)",
                  AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value))
        guard let value else { throw AudioError.osStatus("string property was null", noErr) }
        return value.takeRetainedValue() as String
    }

    static func transport(_ id: AudioDeviceID) throws -> UInt32 {
        var addr = address(kAudioDevicePropertyTransportType)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        try check("AudioObjectGetPropertyData(transportType)",
                  AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value))
        return value
    }

    static func device(_ id: AudioDeviceID) throws -> AudioDevice {
        AudioDevice(id: id,
                    uid: try string(id, kAudioDevicePropertyDeviceUID),
                    name: try string(id, kAudioObjectPropertyName),
                    transport: try transport(id),
                    hasInput: try channelCount(id, scope: kAudioObjectPropertyScopeInput) > 0,
                    hasOutput: try channelCount(id, scope: kAudioObjectPropertyScopeOutput) > 0)
    }

    static func allDevices() throws -> [AudioDevice] {
        try deviceIDs().compactMap { try? device($0) }
    }

    static func defaultDevice(_ selector: AudioObjectPropertySelector) throws -> AudioDeviceID {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var value = AudioDeviceID(0)
        try check("AudioObjectGetPropertyData(default device)",
                  AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &value))
        return value
    }

    static func defaultInput() throws -> AudioDeviceID { try defaultDevice(kAudioHardwarePropertyDefaultInputDevice) }
    static func defaultOutput() throws -> AudioDeviceID { try defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) }

    static func setDefaultInput(_ id: AudioDeviceID) throws {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var value = id
        try check("AudioObjectSetPropertyData(defaultInputDevice)",
                  AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &value))
    }

    /// Calls `onChange` whenever the system default input device changes. The block runs on
    /// the main queue so the caller can touch AppKit directly.
    static func watchDefaultInput(_ onChange: @escaping () -> Void) throws {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        try check("AudioObjectAddPropertyListenerBlock(defaultInputDevice)",
                  AudioObjectAddPropertyListenerBlock(system, &addr, DispatchQueue.main) { _, _ in onChange() })
    }
}
