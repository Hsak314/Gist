import Foundation

/// A post or page that the panel shows and nobody has added yet. It is downloaded meanwhile, so that all of it can be seen, and is there at
/// once when it's added. It lies where the library puts its things together; what isn't added is deleted.
final class Draft {
    let id = UUID()
    /// Its files.
    let folder: URL
    // For the main thread:
    private(set) var shown: Dropped, progress = Progress(totalUnitCount: -1), isDone = false
    /// More than is downloaded without asking: about so much.
    private(set) var size: Int64?
    var onChange: () -> Void = {}

    private let posts: PostSaver, pages: PageSaver
    private let state = NSCondition()
    private var wanted: Dropped, turn = 0, saved: Dropped?, done: Result<Dropped, Error>?, isRunning = false, isDropped = false
    typealias Ask = (Int64, Bool, @escaping (Bool) -> Void) -> Void
    private var ask: Ask?, open: ((Bool) -> Void)?
    private lazy var allowance = Allowance { [weak self] bytes, atLeast, answer in
        guard let self else { return answer(false) }
        let ask = state.withLock { () -> Ask? in if self.ask == nil { self.open = answer }; return self.ask }
        if let ask { return ask(bytes, atLeast, answer) }
        DispatchQueue.main.async { self.size = bytes; self.onChange() }
    }

    init(_ thing: Dropped, in staging: URL, posts: PostSaver, pages: PageSaver) {
        folder = staging.appending(path: id.uuidString, directoryHint: .isDirectory).appending(path: "Content", directoryHint: .isDirectory)
        (shown, wanted, self.posts, self.pages) = (thing, thing, posts, pages)
        _ = allowance   // made here, before another thread could
        want(thing)
    }

    /// The same, for example with more answers. What is there already isn't downloaded again.
    func want(_ thing: Dropped) {
        let (starts, before) = state.withLock { () -> (Bool, Dropped?) in
            (wanted, done) = (thing, nil)
            turn += 1
            defer { isRunning = true }
            return (!isRunning && !isDropped, saved)
        }
        (shown, isDone) = (Self.filled(thing, from: before), false)
        if starts { DispatchQueue.global(qos: .userInitiated).async { self.run() } }
    }

    /// It is added. What was asked for and is large comes too: the panel said so. Later questions are for `ask`.
    func accept(_ ask: @escaping Ask) {
        let open = state.withLock { () -> ((Bool) -> Void)? in self.ask = ask; defer { self.open = nil }; return self.open }
        open?(true)
    }
    /// With everything in its folder. Waits for that, so not for the main thread.
    func finish() throws -> Dropped {
        state.lock()
        defer { state.unlock() }
        while done == nil { state.wait() }
        return try done!.get()
    }
    /// It isn't added.
    func drop() {
        let isRunning = state.withLock { isDropped = true; return self.isRunning }
        allowance.stop()
        if !isRunning { DispatchQueue.global(qos: .utility).async { self.sweep() } }
    }
    private func sweep() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    private func run() {
        while true {
            let (thing, now, before) = state.withLock { (wanted, turn, saved) }, round = Progress(totalUnitCount: -1)
            tell(now) { $0.progress = round }
            let result = Result { try save(Self.filled(thing, from: before), now, round) }
            let (isLast, isGone) = state.withLock { () -> (Bool, Bool) in
                if case .success(let new) = result { saved = new }
                guard isDropped || turn == now else { return (false, false) }
                done = result
                isRunning = false
                state.broadcast()
                return (true, isDropped)
            }
            if isGone { return sweep() }
            tell(now) { if case .success(let new) = result { $0.shown = new }; $0.isDone = true }
            if isLast { return }
        }
    }
    /// Unless something newer is wanted already.
    private func tell(_ now: Int, _ change: @escaping (Draft) -> Void) {
        DispatchQueue.main.async { [self] in
            guard state.withLock({ turn == now && !isDropped }) else { return }
            change(self)
            onChange()
        }
    }

    private func save(_ thing: Dropped, _ now: Int, _ round: Progress) throws -> Dropped {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in [Original.folder, Original.fileName] { try? fm.removeItem(at: folder.appending(path: name)) }   // made anew
        switch thing {
        case .post(let post):
            let new = try posts.save(post, in: folder, progress: round, allowance: allowance) { part in self.tell(now) { $0.shown = .post(part) } }
            keep(only: Set(new.entries.flatMap { $0.media.compactMap(\.file) + [$0.author.file].compactMap { $0 } } + [Post.fileName, Original.folder, Original.fileName]), in: folder)
            return .post(new)
        case .page(let page):
            let new = try pages.save(page, in: folder, progress: round, allowance: allowance) { part in self.tell(now) { $0.shown = .page(part) } }
            keep(only: Set(new.media.compactMap(\.file).filter { $0.hasPrefix("Pictures/") }.map { String($0.dropFirst(9)) }), in: folder.appending(path: "Pictures"))
            return .page(new)
        default: return thing
        }
    }
    /// Of answers that aren't wanted any more.
    private func keep(only names: Set<String>, in folder: URL) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !names.contains(name) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    /// With the files that are there already.
    private static func filled(_ thing: Dropped, from old: Dropped?) -> Dropped {
        func files(_ media: [Post.Media]) -> [String: Post.Media] { Dictionary(media.filter { $0.file != nil }.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first }) }
        switch (thing, old) {
        case (.post(var post), .post(let old)):
            let known = files(old.entries.flatMap(\.media)), faces = Dictionary(old.entries.compactMap { one in one.author.picture.flatMap { url in one.author.file.map { (url, $0) } } }, uniquingKeysWith: { first, _ in first })
            func fill(_ entry: inout Post.Entry) {
                entry.media = entry.media.map { known[$0.url] ?? $0 }
                entry.author.file = entry.author.picture.flatMap { faces[$0] }
            }
            fill(&post.main)
            if var quote = post.quote { fill(&quote); post.quote = quote }
            for index in post.replies.indices { fill(&post.replies[index]) }
            return .post(post)
        case (.page(var page), .page(let old)):
            let known = files(old.media), leaves = Dictionary(old.leaves.map { ($0.page, $0) }, uniquingKeysWith: { first, _ in first })
            page.media = page.media.map { known[$0.url] ?? $0 }
            if !page.leaves.isEmpty { page.leaves = page.leaves.map { leaves[$0.page] ?? $0 } }
            return .page(page)
        default: return thing
        }
    }
}
