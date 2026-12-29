import AppKit
import CoreAudio

// Adapted from CallGuard 3.3.1 (MIT, docs/licenses/CallGuard-LICENSE.txt).

/// Thin helpers over Core Audio's C interface.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                     _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func settable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address; var answer: DarwinBoolean = false
        guard AudioObjectHasProperty(object, &address) else { return false }
        return AudioObjectIsPropertySettable(object, &address, &answer) == noErr && answer.boolValue
    }

    static func get<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ start: T) -> T? {
        var address = address
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value = start; var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    static func set<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var address = address; var value = value
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    static func ids(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var address = address; var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = addr(selector); var text: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectHasProperty(object, &address),
              AudioObjectGetPropertyData(object, &address, 0, nil, &size, &text) == noErr else { return nil }
        return text?.takeRetainedValue() as String?
    }

    // MARK: Devices

    static var devices: [AudioObjectID] { ids(system, addr(kAudioHardwarePropertyDevices)) }
    static func uid(_ device: AudioObjectID) -> String? { string(device, kAudioDevicePropertyDeviceUID) }
    static func device(uid: String) -> AudioObjectID? { devices.first { self.uid($0) == uid } }

    static func streams(_ device: AudioObjectID, input: Bool) -> Int {
        ids(device, addr(kAudioDevicePropertyStreams, input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)).count
    }

    private static func transport(_ device: AudioObjectID) -> UInt32 {
        get(device, addr(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
    }
    static func isBluetooth(_ device: AudioObjectID) -> Bool {
        [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport(device))
    }
    static func isBuiltIn(_ device: AudioObjectID) -> Bool { transport(device) == kAudioDeviceTransportTypeBuiltIn }

    static func sampleRate(_ device: AudioObjectID) -> Double {
        get(device, addr(kAudioDevicePropertyNominalSampleRate), Float64(0)) ?? 0
    }

    static var defaultInput: AudioObjectID {
        get { get(system, addr(kAudioHardwarePropertyDefaultInputDevice), AudioObjectID(0)) ?? 0 }
        set { set(system, addr(kAudioHardwarePropertyDefaultInputDevice), newValue) }
    }
    static var defaultOutput: AudioObjectID {
        get { get(system, addr(kAudioHardwarePropertyDefaultOutputDevice), AudioObjectID(0)) ?? 0 }
        set { set(system, addr(kAudioHardwarePropertyDefaultOutputDevice), newValue) }
    }

    // MARK: Output volume and mute

    static let outputMute = addr(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)

    static func volumeAddresses(_ device: AudioObjectID) -> [AudioObjectPropertyAddress] {
        (0...2).map { addr(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, $0) }.filter { settable(device, $0) }
    }
    static func volume(_ device: AudioObjectID) -> Float32? {
        volumeAddresses(device).first.flatMap { get(device, $0, Float32(0)) }
    }
    static func setVolume(_ device: AudioObjectID, _ volume: Float32) {
        for address in volumeAddresses(device) { set(device, address, volume) }
    }
    static func isMuted(_ device: AudioObjectID) -> Bool { (get(device, outputMute, UInt32(0)) ?? 0) != 0 }
    @discardableResult
    static func setMuted(_ device: AudioObjectID, _ on: Bool) -> Bool { set(device, outputMute, UInt32(on ? 1 : 0)) }

    // MARK: Apps using sound

    static var processes: [AudioObjectID] {
        let me = getpid()
        return ids(system, addr(kAudioHardwarePropertyProcessObjectList)).filter { pid(of: $0) != me }
    }
    static func pid(of process: AudioObjectID) -> pid_t { get(process, addr(kAudioProcessPropertyPID), pid_t(0)) ?? 0 }
    static func isPlaying(_ process: AudioObjectID) -> Bool {
        (get(process, addr(kAudioProcessPropertyIsRunningOutput), UInt32(0)) ?? 0) != 0
    }
    static func isRecording(_ process: AudioObjectID) -> Bool {
        (get(process, addr(kAudioProcessPropertyIsRunningInput), UInt32(0)) ?? 0) != 0
    }
    static func outputDevices(of process: AudioObjectID) -> [AudioObjectID] {
        ids(process, addr(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput))
    }

    static var ownProcess: AudioObjectID? {
        var address = addr(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid(); var object = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != 0 ? object : nil
    }

    static func appName(of process: AudioObjectID) -> String {
        let bundle = string(process, kAudioProcessPropertyBundleID) ?? ""
        return displayName(NSRunningApplication(processIdentifier: pid(of: process))?.localizedName, bundle: bundle)
    }

    /// "Discord Helper (Renderer)" → "Discord". Some apps (WhatsApp) put invisible characters in their name.
    static func displayName(_ name: String?, bundle: String) -> String {
        if let shown = name?.components(separatedBy: " Helper").first?.filter({ !$0.unicodeScalars.allSatisfy { $0.properties.isDefaultIgnorableCodePoint } })
            .trimmingCharacters(in: .whitespaces), !shown.isEmpty { return shown }
        return bundle.split(separator: ".").last.map(String.init) ?? "An app"
    }
}

/// Owns a set of Core Audio listeners and removes them together. Everything arrives on the main thread.
final class Listeners {
    private var items: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    func add(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ handler: @escaping () -> Void) {
        var address = address
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        if AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr { items.append((object, address, block)) }
    }

    func removeAll() {
        for (object, address, block) in items {
            var address = address
            AudioObjectRemovePropertyListenerBlock(object, &address, .main, block)
        }
        items.removeAll()
    }

    deinit { removeAll() }
}
