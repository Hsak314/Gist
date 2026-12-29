import AppKit
import CoreAudio

/// Keeps everything at full volume while an app is on a call. Decides; `TapEngine` and `DecoyOutput` do.
///
/// Order matters: it first only listens, and takes over playing once real sound has come through. If macOS
/// withholds permission it delivers silence, and taking over then would silence the whole Mac.
final class CallAudio {
    enum Status: Equatable {
        case off, ready, checking, noPermission, needsEarbuds
        case working(app: String), refused(app: String), failed(String)
    }

    private(set) var status = Status.off { didSet { if status != oldValue { onChange?() } } }
    var onChange: (() -> Void)?

    private let engine = TapEngine()
    private let decoy = DecoyOutput()
    private let microphone = MacMicrophone()
    private let listeners = Listeners()
    private let defaults = UserDefaults.standard
    private var timer: Timer?

    private var calls: Set<AudioObjectID> = []
    private var heard = false               // real sound has come through since launch
    private var checkEnds = Date.distantPast
    private var silentLooks = 0             // times other apps were playing and only silence came through
    private var engagedAt = Date.distantPast
    private var problem: Status?            // for this call: stay out of the way
    private var pending: TapEngine.Setup?
    private var lastBlocks = 0, stalled = 0

    // MARK: Switches (saved)

    var fullVolume = false {
        didSet {
            guard fullVolume != oldValue else { return }
            defaults.set(fullVolume, forKey: "calls.fullVolume")
            fullVolume ? begin() : end()
        }
    }
    var useMacMicrophone = false {
        didSet {
            defaults.set(useMacMicrophone, forKey: "calls.macMicrophone")
            microphone.setOn(useMacMicrophone)
        }
    }
    /// 0.5…2, the other person's voice next to everything else.
    var voice: Float = 1 {
        didSet { defaults.set(voice, forKey: "calls.voice"); engine.callGain = voice }
    }

    /// Applies the saved switches. Everything is off until it is turned on.
    func start() {
        decoy.recoverAfterCrash()
        voice = defaults.object(forKey: "calls.voice") as? Float ?? 1
        useMacMicrophone = defaults.bool(forKey: "calls.macMicrophone")
        fullVolume = defaults.bool(forKey: "calls.fullVolume")
    }

    /// Puts the Mac's sound back as it was; the switches stay saved.
    func shutdown() {
        end()
        microphone.setOn(false)
    }

    /// Asks macOS for permission if it hasn't been given, and listens for up to a minute to see that it works.
    func check() {
        guard fullVolume, !heard else { return }
        checkEnds = Date().addingTimeInterval(60)
        silentLooks = 0; problem = nil
        update()
    }

    private func begin() {
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            listeners.add(CA.system, CA.addr(selector)) { [weak self] in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.update() }   // let macOS settle first
            }
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.update() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if defaults.bool(forKey: "calls.worked") { update() } else { check() }
    }

    private func end() {
        timer?.invalidate(); timer = nil
        listeners.removeAll()
        pending = nil
        engine.stop()
        if decoy.active { decoy.release() }
        calls = []; problem = nil; checkEnds = .distantPast
        status = .off
    }

    // MARK: Deciding

    private func update() {
        guard fullVolume, timer != nil else { return }
        let before = calls
        calls = Self.calls(before: calls, now: CA.processes.map { ($0, CA.isRecording($0), CA.isPlaying($0)) })
        if calls.isEmpty, !before.isEmpty { problem = nil }
        notice()
        apply(wanted())
        status = describe()
    }

    /// An app is on a call when it records and plays at once; it stays on it until it stops recording.
    /// Dictation only records, so it never counts.
    static func calls(before: Set<AudioObjectID>, now: [(id: AudioObjectID, records: Bool, plays: Bool)]) -> Set<AudioObjectID> {
        Set(now.filter { $0.records && ($0.plays || before.contains($0.id)) }.map(\.id))
    }

    /// What the engine heard since the last look, and whether it still runs.
    private func notice() {
        guard let setup = engine.current else { stalled = 0; return }
        let playing = CA.processes.contains(where: CA.isPlaying)
        if !setup.carrying {
            if engine.mixer.heard {
                heard = true
                defaults.set(true, forKey: "calls.worked")
            } else if playing {
                silentLooks += 1
                if silentLooks % 5 == 0 { engine.stop() }   // if permission came meanwhile, a new tap picks it up
            }
            return
        }
        let running = engine.mixer.blocks != lastBlocks
        lastBlocks = engine.mixer.blocks
        stalled = playing && !running ? stalled + 1 : 0
        if stalled >= 3 { stalled = 0; giveUp(.failed("The sound stopped, so \(AppDelegate.appName) stepped aside for this call.")) }
    }

    private func wanted() -> TapEngine.Setup? {
        if calls.isEmpty || problem != nil {
            if decoy.active { decoy.release() }
            guard calls.isEmpty, !heard else { return nil }
            return Date() < checkEnds ? setup(on: CA.defaultOutput, carrying: false) : nil
        }
        if decoy.active {
            guard let real = decoy.realDevice, decoy.isSystemOutput else {   // earbuds gone, or you picked another output
                decoy.release()
                return nil
            }
            if Date().timeIntervalSince(engagedAt) > 4, calls.contains(where: { CA.outputDevices(of: $0).contains(real) }) {
                giveUp(.refused(app: callName))
                return nil
            }
            return setup(on: real, carrying: true)
        }
        let output = CA.defaultOutput
        guard DecoyOutput.speakers(besides: output) != nil, let listening = setup(on: output, carrying: false) else { return nil }
        guard heard else { return listening }
        guard decoy.engage(real: output) else { return nil }
        engagedAt = Date()
        return setup(on: output, carrying: true)
    }

    /// nil for a headset that is one device with its microphone: using it needs microphone access, which Bin doesn't have.
    private func setup(on device: AudioObjectID, carrying: Bool) -> TapEngine.Setup? {
        guard let uid = CA.uid(device), CA.streams(device, input: true) == 0 else { return nil }
        return .init(output: uid, rate: CA.sampleRate(device), calls: carrying ? calls.sorted() : [], carrying: carrying)
    }

    private func apply(_ wanted: TapEngine.Setup?) {
        guard wanted != (pending ?? engine.current) else { return }
        engine.stop()
        pending = wanted
        guard let wanted else { return }
        // Core Audio needs a moment to clear old taps before new ones can be made.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.pending == wanted else { return }
            self.pending = nil
            do { try self.engine.start(wanted) } catch { self.giveUp(.failed(error.localizedDescription)) }
            self.status = self.describe()
        }
    }

    /// Hands the sound back to macOS until this call is over.
    private func giveUp(_ reason: Status) {
        problem = reason
        pending = nil
        checkEnds = .distantPast
        engine.stop()
        if decoy.active { decoy.release() }
    }

    // MARK: Describing

    private var callName: String { calls.sorted().first.map(CA.appName(of:)) ?? "The app" }

    private func describe() -> Status {
        guard fullVolume, timer != nil else { return .off }
        if let problem { return problem }
        if !heard, silentLooks >= 10 { return .noPermission }   // about 20 seconds
        if let setup = pending ?? engine.current { return setup.carrying ? .working(app: callName) : .checking }
        return calls.isEmpty ? .ready : .needsEarbuds
    }
}
