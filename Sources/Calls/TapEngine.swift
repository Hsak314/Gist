import CoreAudio
import Foundation

// Adapted from CallGuard 3.3.1 (MIT, docs/licenses/CallGuard-LICENSE.txt).

/// Mixes the two captured streams on the audio thread: plain memory, no locks, no allocation.
final class Mixer: @unchecked Sendable {
    // Written on the main thread, read on the audio thread.
    var callGain: Float = 1
    var sampleRate: Float = 48000 { didSet { smooth = expf(-1 / (0.03 * sampleRate)); release = expf(-1 / (0.15 * sampleRate)) } }
    /// Listening only: measures what arrives and plays nothing.
    var silent = true

    // Written on the audio thread, read on the main thread.
    private(set) var heard = false
    private(set) var blocks = 0

    private var gain: Float = 1, envelope: Float = 0
    private var smooth: Float = expf(-1 / (0.03 * 48000)), release: Float = expf(-1 / (0.15 * 48000))
    static let ceiling: Float = 0.891   // −1 dBFS

    private typealias Channel = (samples: UnsafeMutablePointer<Float>, channels: Int, frames: Int)
    @inline(__always)
    private static func channel(_ list: UnsafeMutableAudioBufferListPointer, _ index: Int) -> Channel? {
        guard index < list.count, let data = list[index].mData else { return nil }
        let channels = max(Int(list[index].mNumberChannels), 1)
        return (data.assumingMemoryBound(to: Float.self), channels, Int(list[index].mDataByteSize) / (4 * channels))
    }

    /// Input 0 is every app except the call; input 1, when present, is the call.
    func process(input: UnsafeMutableAudioBufferListPointer, output: UnsafeMutableAudioBufferListPointer) {
        blocks &+= 1
        for buffer in output { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        guard let media = Self.channel(input, 0) else { return }
        if silent {
            for i in 0..<(media.frames * media.channels) where media.samples[i] != 0 { heard = true; return }
            return
        }
        let call = Self.channel(input, 1)
        var frames = media.frames
        if let call { frames = min(frames, call.frames) }
        for buffer in output { frames = min(frames, Int(buffer.mDataByteSize) / (4 * max(Int(buffer.mNumberChannels), 1))) }

        let target = callGain
        for i in 0..<frames {
            gain = target + (gain - target) * smooth
            var left = media.samples[i * media.channels]
            var right = media.channels > 1 ? media.samples[i * media.channels + 1] : left
            if let call {
                let voice = call.samples[i * call.channels]
                left += voice * gain
                right += (call.channels > 1 ? call.samples[i * call.channels + 1] : voice) * gain
            }
            // Limiter: the two streams added together never clip.
            envelope = max(max(abs(left), abs(right)), envelope * release)
            if envelope > Self.ceiling { left *= Self.ceiling / envelope; right *= Self.ceiling / envelope }
            for buffer in output {
                guard let out = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channels = max(Int(buffer.mNumberChannels), 1)
                if channels == 1 { out[i] = (left + right) / 2 } else { out[i * channels] = left; out[i * channels + 1] = right }
            }
        }
        if !envelope.isFinite || !gain.isFinite { envelope = 0; gain = target }
    }
}

/// Captures other apps' sound before macOS lowers it and plays it on one output, with no driver:
/// process taps → a private aggregate device → `Mixer`.
final class TapEngine {
    struct Setup: Equatable {
        var output: String          // device UID
        var rate: Double
        var calls: [AudioObjectID]  // the call's processes, sorted
        /// false: only listen, other apps keep playing normally. true: take over playing everything.
        var carrying: Bool
    }

    struct Failure: LocalizedError {
        var step: String, status: OSStatus
        var errorDescription: String? { "macOS refused to \(step) (\(status))." }
    }

    private(set) var current: Setup?
    private(set) var mixer = Mixer()
    var callGain: Float = 1 { didSet { mixer.callGain = callGain } }
    private var taps: [AudioObjectID] = []
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?

    func start(_ setup: Setup) throws {
        stop()
        do { try build(setup) } catch { stop(); throw error }
        current = setup
    }

    private func build(_ setup: Setup) throws {
        func check(_ status: OSStatus, _ step: String) throws { if status != noErr { throw Failure(step: step, status: status) } }

        let own = CA.ownProcess.map { [$0] } ?? []
        var descriptions = [CATapDescription(stereoGlobalTapButExcludeProcesses: own + (setup.carrying ? setup.calls : []))]
        if setup.carrying { descriptions.append(CATapDescription(stereoMixdownOfProcesses: setup.calls)) }
        for description in descriptions {
            description.name = "Bin call audio"
            description.isPrivate = true
            description.muteBehavior = setup.carrying ? .mutedWhenTapped : .unmuted
            var tap = AudioObjectID(kAudioObjectUnknown)
            try check(AudioHardwareCreateProcessTap(description, &tap), "capture sound")
            taps.append(tap)
        }

        let layout: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Bin call audio",
            kAudioAggregateDeviceUIDKey: "local.gist.mac.calls." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: setup.output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: setup.output]],
            kAudioAggregateDeviceTapListKey: descriptions.map {
                [kAudioSubTapUIDKey: $0.uuid.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]
            },
        ]
        try check(AudioHardwareCreateAggregateDevice(layout as CFDictionary, &device), "create an output")

        let mixer = Mixer()
        mixer.silent = !setup.carrying
        mixer.callGain = callGain
        mixer.sampleRate = Float(max(CA.sampleRate(device), 8000))
        self.mixer = mixer
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, output, _ in
            mixer.process(input: UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)),
                          output: UnsafeMutableAudioBufferListPointer(output))
        }, "play sound")
        try check(AudioDeviceStart(device, proc), "start playing")
    }

    /// Other apps go back to playing for themselves the moment the taps are gone, even if Bin crashes.
    func stop() {
        if device != kAudioObjectUnknown {
            if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
            AudioHardwareDestroyAggregateDevice(device)
        }
        for tap in taps { AudioHardwareDestroyProcessTap(tap) }
        taps = []; proc = nil; device = AudioObjectID(kAudioObjectUnknown); current = nil
    }

    deinit { stop() }
}
