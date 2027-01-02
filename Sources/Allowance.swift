import Foundation

/// How much a save may download before the owner is asked. Everything being downloaded for it reports here. While the question is open,
/// nothing new starts; what is on its way continues, because macOS can crash when a download is paused just as it ends. A no cancels it.
final class Allowance {
    struct Declined: Error {}
    static let limit: Int64 = 10_000_000

    /// Asks with the size, and whether it's more than that. Answers on any thread. Nil: never asks.
    private let ask: ((Int64, _ atLeast: Bool, @escaping (Bool) -> Void) -> Void)?
    private let lock = NSLock()
    private var parts: [String: (got: Int64, whole: Int64?, isPhoto: Bool)] = [:]
    private var tasks: [ObjectIdentifier: URLSessionTask] = [:]
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private enum State { case fine, asking, granted, declined }
    private var state = State.fine
    /// Pictures to come, for a guess from the first ones.
    private var photos = 0

    init(ask: ((Int64, Bool, @escaping (Bool) -> Void) -> Void)? = nil) { self.ask = ask }

    func expect(photos count: Int) { lock.withLock { photos += count } }
    var isDeclined: Bool { lock.withLock { state == .declined } }

    /// Before asking a server for anything: waits while the question is open.
    func turn() async throws {
        await withCheckedContinuation { back in
            let waits = lock.withLock { () -> Bool in
                if state == .asking { waiting.append(back); return true }
                return false
            }
            if !waits { back.resume() }
        }
        if isDeclined { throw Declined() }
    }

    /// When everything is there: waits for the answer if there's still a question. Not for the main thread.
    func settle() throws {
        let done = DispatchSemaphore(value: 0)
        Task.detached { [self] in try? await turn(); done.signal() }
        done.wait()
        if isDeclined { throw Declined() }
    }

    /// `whole`: how large it will be, if that's known already.
    func report(_ name: String, got: Int64, whole: Int64?, isPhoto: Bool, task: URLSessionTask? = nil) {
        var question: (Int64, Bool)?
        lock.withLock {
            parts[name] = (got, whole.flatMap { $0 > 0 ? max($0, got) : nil }, isPhoto)
            if let task { tasks[ObjectIdentifier(task)] = task.state == .completed ? nil : task }
            guard state == .fine, ask != nil else { return }
            let known = parts.values.filter { $0.isPhoto }.compactMap(\.whole), started = parts.values.filter { $0.isPhoto }.count
            var sum = parts.values.reduce(0) { $0 + ($1.whole ?? $1.got) }
            let isWhole = parts.values.allSatisfy { $0.whole != nil }
            if known.count >= min(4, max(photos, 1)), photos > started { sum += known.reduce(0, +) / Int64(known.count) * Int64(photos - started) }
            guard sum > Self.limit else { return }
            state = .asking
            question = (sum, !isWhole)
        }
        if let question { ask?(question.0, question.1) { [self] in answer($0) } }
    }
    func done(_ task: URLSessionTask) { lock.withLock { tasks[ObjectIdentifier(task)] = nil } }

    /// It isn't wanted any more, whatever was said.
    func stop() { answer(false, always: true) }
    private func answer(_ yes: Bool, always: Bool = false) {
        let (running, back) = lock.withLock { () -> ([URLSessionTask], [CheckedContinuation<Void, Never>]) in
            guard state == .asking || always else { return ([], []) }
            state = yes ? .granted : .declined
            defer { waiting = [] }
            return (Array(tasks.values), waiting)
        }
        if !yes { running.forEach { $0.cancel() } }
        back.forEach { $0.resume() }
    }
}

/// Lets only so many work at the same time.
actor Gate {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []
    init(_ count: Int) { free = count }
    func enter() async {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
    }
    func leave() { if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() } }
}
