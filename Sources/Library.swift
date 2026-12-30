import AppKit
import UniformTypeIdentifiers

/// The saved items. One folder per item, built in Staging/ and moved into Items/ in a single step, so an
/// item is either fully saved or not there. `items` and the callbacks belong to the main thread.
final class Library {
    enum Failure: LocalizedError {
        case containsLibrary, nothingReceived
        var errorDescription: String? {
            switch self {
            case .containsLibrary: "This folder contains the app’s own library, so it can’t be saved inside it."
            case .nothingReceived: "The other app didn’t hand over the file."
            }
        }
    }

    private(set) var items: [Item] = []   // newest first
    private(set) var saving = 0
    private(set) var arriving: [Arrival] = []   // being saved, already to be shown
    var onChange: () -> Void = {}
    var onFailures: ([(name: String, error: Error)]) -> Void = { _ in }

    private let itemsFolder: URL
    private let staging: URL
    private let deleting: URL   // never cleaned up on its own: a failed delete may leave an item here
    private let discard: (URL) throws -> Void
    private let posts: PostSaver
    private let work = OperationQueue()
    private var failures: [(name: String, error: Error)] = []
    private var lastStamp = Date.distantPast
    private var fm: FileManager { .default }

    /// Named after the bundle id, which survives any change of the app's shown name.
    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "local.gist.mac", directoryHint: .isDirectory)
    }

    init(root: URL = Library.defaultRoot, posts: PostSaver = PostSaver(),
         discard: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        itemsFolder = root.appending(path: "Items", directoryHint: .isDirectory)
        staging = root.appending(path: "Staging", directoryHint: .isDirectory)
        deleting = root.appending(path: "Deleting", directoryHint: .isDirectory)
        self.discard = discard
        self.posts = posts
        work.maxConcurrentOperationCount = 3
        work.qualityOfService = .userInitiated
        try? fm.removeItem(at: staging)   // leftovers of a save that never finished
        try fm.createDirectory(at: itemsFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        items = try fm.contentsOfDirectory(at: itemsFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { folder in
                do { return try JSONDecoder().decode(Item.self, from: Data(contentsOf: folder.appending(path: "item.json"))) }
                catch { NSLog("Unreadable item left in place: %@ (%@)", folder.path, "\(error)"); return nil }
            }
            .sorted { $0.created > $1.created }
    }

    func fileURL(of item: Item) -> URL? { item.file.map { content(of: item).appending(path: $0) } }
    func content(of item: Item) -> URL { folder(of: item).appending(path: "Content", directoryHint: .isDirectory) }
    func post(of item: Item) -> Post? {
        guard item.post != nil, let data = try? Data(contentsOf: content(of: item).appending(path: Post.fileName)) else { return nil }
        return try? JSONDecoder().decode(Post.self, from: data)
    }

    /// Tries again to download what a post is missing. Answers on the main thread; nil if it couldn't be saved.
    @discardableResult func complete(_ item: Item, then: @escaping (Post?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 100)
        guard let post = post(of: item) else { then(nil); return progress }
        work.addOperation { [self] in
            let done = try? posts.save(post, in: content(of: item), progress: progress)
            DispatchQueue.main.async { then(done) }
        }
        return progress
    }

    private func folder(of item: Item) -> URL { itemsFolder.appending(path: item.id.uuidString, directoryHint: .isDirectory) }

    // MARK: Saving

    /// Saves everything on the pasteboard. False if there was nothing readable on it. `ids`: those its previews had, to keep their tiles.
    @discardableResult
    func save(from pasteboard: NSPasteboard, as ids: [UUID] = []) -> Bool {
        let drop = DropReader(pasteboard)
        guard !drop.ready.isEmpty || !drop.promises.isEmpty else { return false }
        for (index, dropped) in drop.ready.enumerated() {
            let stamp = nextStamp(), id = ids.indices.contains(index) ? ids[index] : UUID(), progress = Progress(totalUnitCount: -1)   // how long only posts can tell
            var arrival = dropped.arrival(id, stamp)
            arrival.progress = progress
            arriving.append(arrival)
            saving += 1
            work.addOperation { [self] in
                let result = Result { try write(dropped, stamp, id, progress) }
                DispatchQueue.main.async {
                    self.arriving.removeAll { $0.item.id == id }
                    self.finish(result, dropped.name)
                }
            }
        }
        receive(drop.promises)
        onChange()
        return true
    }

    private func receive(_ promises: [DropReader.Promise]) {
        guard !promises.isEmpty else { return }
        // AppKit wants one destination for all promises of a drag.
        let inbox = staging.appending(path: "Inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? fm.createDirectory(at: inbox, withIntermediateDirectories: true)
        for promise in promises {
            let stamp = nextStamp()
            saving += 1
            var isFirst = true   // main thread; old-style promises deliver several files each
            promise.receiver.receivePromisedFiles(atDestination: inbox, options: [:], operationQueue: work) { [self] url, error in
                let result = Result { try write(url, error, from: promise, stamp) }
                DispatchQueue.main.async {
                    self.finish(result, url.lastPathComponent, countsDown: isFirst)
                    isFirst = false
                }
            }
        }
    }

    /// The delivered file or, if the other app let us down, whatever else it had offered.
    func write(_ url: URL, _ error: Error?, from promise: DropReader.Promise, _ stamp: Date) throws -> Item {
        if error == nil, fm.fileExists(atPath: url.path) { return try write(.received(url, source: promise.source), stamp) }
        guard let fallback = promise.fallback else { throw error ?? Failure.nothingReceived }
        return try write(fallback, stamp)
    }

    private func finish(_ result: Result<Item, Error>, _ name: String, countsDown: Bool = true) {
        if countsDown { saving -= 1 }
        switch result {
        case .success(let item): items.insert(item, at: items.firstIndex { $0.created < item.created } ?? items.endIndex)
        case .failure(let error): failures.append((name, error))
        }
        onChange()
        if saving == 0, !failures.isEmpty {
            let report = failures
            failures = []
            onFailures(report)
        }
    }

    /// Strictly increasing, so several things dropped at once keep their order.
    private func nextStamp() -> Date {
        lastStamp = max(Date(), lastStamp.addingTimeInterval(0.001))
        return lastStamp
    }

    /// Runs off the main thread.
    private func write(_ dropped: Dropped, _ stamp: Date, _ id: UUID = UUID(), _ progress: Progress = Progress()) throws -> Item {
        let draft = staging.appending(path: id.uuidString, directoryHint: .isDirectory)
        let content = draft.appending(path: "Content", directoryHint: .isDirectory)
        try fm.createDirectory(at: content, withIntermediateDirectories: true)
        do {
            var item: Item
            switch dropped {
            case .file(let url):
                let source = try original(of: url)
                item = Item(id: id, created: stamp, kind: .file, title: source.lastPathComponent, file: source.lastPathComponent)
                try copy(source, to: content.appending(path: source.lastPathComponent))
            case .received(let url, let source):
                item = Item(id: id, created: stamp, kind: .file, title: url.lastPathComponent, file: url.lastPathComponent, url: source)
                try fm.moveItem(at: url, to: content.appending(path: url.lastPathComponent))
            case .data(let representations, let title, let source):
                item = Item(id: id, created: stamp, kind: .file, title: title, url: source)
                for (index, representation) in representations.enumerated() {
                    let base = index == 0 ? title : "\(title) \(index + 1)"
                    let suffix = UTType(representation.type)?.preferredFilenameExtension.map { ".\($0)" } ?? ""
                    let name = base.replacingOccurrences(of: "/", with: "-") + suffix
                    try representation.data.write(to: content.appending(path: name))
                    if index == 0 { item.file = name }
                }
            case .link(let url, let title):
                item = Item(id: id, created: stamp, kind: .link, title: title ?? url.host() ?? url.absoluteString, url: url.absoluteString)
            case .post(let dragged):
                let post = try posts.save(dragged, in: content, progress: progress)
                item = Item(id: id, created: stamp, kind: .link, title: String(post.headline.prefix(200)), file: post.main.media.lazy.compactMap(\.file).first,
                            url: post.url, snippet: String(post.main.text.prefix(600)), post: post.site.rawValue)
            case .text(let text, let rich):
                item = Item(id: id, created: stamp, kind: .text, title: dropped.name, file: "Text.txt", snippet: String(text.prefix(600)))
                try Data(text.utf8).write(to: content.appending(path: "Text.txt"))
                if let rich, let name = rich.preferredFilename {
                    try rich.write(to: content.appending(path: name), originalContentsURL: nil)
                }
            case .color(let color):
                guard let c = color.usingColorSpace(.sRGB) else { throw CocoaError(.featureUnsupported) }
                item = Item(id: id, created: stamp, kind: .color, title: dropped.name,
                            color: [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map(Double.init))
            }
            if let file = item.file,
               let values = try? content.appending(path: file).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true {
                item.bytes = values.fileSize.map(Int64.init)
            }
            try JSONEncoder().encode(item).write(to: draft.appending(path: "item.json"))
            try fm.moveItem(at: draft, to: folder(of: item))
            return item
        } catch {
            try? fm.removeItem(at: draft)
            throw error
        }
    }

    /// Follows aliases and symbolic links: saving only the pointer would lose the thing itself.
    private func original(of url: URL) throws -> URL {
        var source = url
        if try url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true {
            source = try URL(resolvingAliasFileAt: url, options: .withoutUI)
        }
        let inside = staging.resolvingSymlinksInPath().path + "/"
        if inside.hasPrefix(source.resolvingSymlinksInPath().path + "/") { throw Failure.containsLibrary }
        return source
    }

    /// A clone on APFS: instant, and it takes no extra space until either side changes. Coordinating lets
    /// iCloud download the file first.
    private func copy(_ source: URL, to destination: URL) throws {
        var coordination: NSError?
        var copying: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordination) { url in
            copying = Result { try FileManager.default.copyItem(at: url, to: destination) }
        }
        if let coordination { throw coordination }
        try copying.get()
    }

    // MARK: Deleting

    /// Moves items to the Trash, each as a folder with the item's name.
    func delete(_ ids: Set<UUID>) {
        var failed: [(name: String, error: Error)] = []
        for item in items where ids.contains(item.id) {
            let holder = deleting.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            let safe = item.title.map { "/:".contains($0) ? "-" : $0 }.prefix(80).trimmingPrefix(while: { $0 == "." })
            let named = holder.appending(path: safe.isEmpty ? "Item" : String(safe), directoryHint: .isDirectory)
            do {
                try fm.createDirectory(at: holder, withIntermediateDirectories: true)
                try fm.moveItem(at: folder(of: item), to: named)
                do { try discard(named) } catch {
                    try fm.moveItem(at: named, to: folder(of: item))
                    throw error
                }
                items.removeAll { $0.id == item.id }
            } catch { failed.append((item.title, error)) }
            rmdir(holder.path)   // only goes if empty
        }
        onChange()
        if !failed.isEmpty { onFailures(failed) }
    }

    /// Calls back on the main thread once nothing is being written.
    var isWriting: Bool { work.operationCount > 0 }
    func whenWritten(_ done: @escaping () -> Void) {
        DispatchQueue.global().async { self.work.waitUntilAllOperationsAreFinished(); DispatchQueue.main.async(execute: done) }
    }
}
