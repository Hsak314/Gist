import CoreAudio
import Foundation

// Adapted from CallGuard 3.3.1 (MIT, docs/licenses/CallGuard-LICENSE.txt).

/// macOS lowers other sound on whichever output the call app plays to. During a call this makes the Mac's own
/// speakers, muted, the system output, so the lowering happens where nobody listens.
/// How the speakers were is saved first: after a crash they stay silent and the next launch puts them back.
final class DecoyOutput {
    private(set) var active = false
    private var listenUID: String?
    private var decoyUID: String?
    private let listeners = Listeners()
    private let defaults = UserDefaults.standard
    private enum Key { static let listen = "calls.decoy.listen", decoy = "calls.decoy.speakers", mute = "calls.decoy.mute", volume = "calls.decoy.volume" }

    /// The earbuds the call is really heard on.
    var realDevice: AudioObjectID? { listenUID.flatMap(CA.device(uid:)) }
    var isSystemOutput: Bool { CA.uid(CA.defaultOutput) == decoyUID }

    /// The Mac's speakers, if they can be muted and aren't what you're listening on.
    static func speakers(besides real: AudioObjectID) -> AudioObjectID? {
        CA.devices.first { $0 != real && CA.isBuiltIn($0) && CA.streams($0, input: false) > 0 && CA.settable($0, CA.outputMute) }
    }

    func engage(real: AudioObjectID) -> Bool {
        guard !active, let realUID = CA.uid(real), let speakers = Self.speakers(besides: real), let uid = CA.uid(speakers) else { return false }
        defaults.set(realUID, forKey: Key.listen)
        defaults.set(uid, forKey: Key.decoy)
        defaults.set(CA.isMuted(speakers), forKey: Key.mute)
        defaults.set(CA.volume(speakers), forKey: Key.volume)
        listenUID = realUID; decoyUID = uid; active = true

        CA.setMuted(speakers, true)
        guard CA.isMuted(speakers) else { release(); return false }   // never play the call out loud
        if let volume = CA.volume(real) { CA.setVolume(speakers, volume) }

        // The volume keys now act on the speakers: pass them on to the earbuds.
        if let address = CA.volumeAddresses(speakers).first {
            listeners.add(speakers, address) { [weak self] in
                guard let self, self.active, let real = self.realDevice, let volume = CA.volume(speakers) else { return }
                CA.setVolume(real, volume)
            }
        }
        // The mute key would unmute the speakers: keep them silent and mute the earbuds instead.
        listeners.add(speakers, CA.outputMute) { [weak self] in
            guard let self, self.active, !CA.isMuted(speakers) else { return }
            CA.setMuted(speakers, true)
            if let real = self.realDevice { CA.setMuted(real, !CA.isMuted(real)) }
        }
        CA.defaultOutput = speakers
        return true
    }

    /// Puts everything back. If you picked another output meanwhile, that choice stays.
    func release() {
        listeners.removeAll()
        let real = defaults.string(forKey: Key.listen).flatMap(CA.device(uid:))
        let speakers = defaults.string(forKey: Key.decoy).flatMap(CA.device(uid:))
        if let real, CA.defaultOutput == speakers || CA.defaultOutput == 0 { CA.defaultOutput = real }
        if let speakers {
            if let volume = defaults.object(forKey: Key.volume) as? Float { CA.setVolume(speakers, volume) }
            CA.setMuted(speakers, defaults.bool(forKey: Key.mute))
        }
        for key in [Key.listen, Key.decoy, Key.mute, Key.volume] { defaults.removeObject(forKey: key) }
        active = false; listenUID = nil; decoyUID = nil
    }

    func recoverAfterCrash() { if defaults.string(forKey: Key.decoy) != nil { release() } }
}

/// Bluetooth earbuds drop to muffled headset sound whenever an app records from their microphone.
/// Keeping the Mac's own microphone as the system input keeps them in full quality.
final class MacMicrophone {
    private(set) var isOn = false
    private let listeners = Listeners()
    private let defaults = UserDefaults.standard
    private let previous = "calls.previousInput"

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        if on {
            enforce()
            for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
                listeners.add(CA.system, CA.addr(selector)) { [weak self] in self?.enforce() }
            }
        } else {
            listeners.removeAll()
            if let device = defaults.string(forKey: previous).flatMap(CA.device(uid:)) { CA.defaultInput = device }
            defaults.removeObject(forKey: previous)
        }
    }

    private func enforce() {
        let input = CA.defaultInput
        guard isOn, input != 0, CA.isBluetooth(input),
              let mac = CA.devices.first(where: { CA.isBuiltIn($0) && CA.streams($0, input: true) > 0 }) else { return }
        defaults.set(CA.uid(input), forKey: previous)
        CA.defaultInput = mac
    }
}
