import AppKit
import UniformTypeIdentifiers

/// What is saved beside a thing.
struct Extras {
    var note: String?, from: Item.From?
    var screenshot: CGImage?
    /// Everything else the other app or the page gave along, for what may be made of it one day: names and contents of files.
    var raw: [(name: String, data: Data)] = []
}

/// The saved items. One folder per item, built in Staging/ and moved into Items/ in a single step, so an
/// item is either fully saved or not there. `items` and the callbacks belong to the main thread.
final class Library {
    enum Failure: LocalizedError {
        case containsLibrary, nothingReceived, originalGone
        var errorDescription: String? {
            switch self {
            case .containsLibrary: "This folder contains the app’s own library, so it can’t be saved inside it."
            case .nothingReceived: "The other app didn’t hand over the file."
            case .originalGone: "Only a link to this file was saved. The file itself was deleted, or its disk isn’t connected."
            }
        }
    }

    private(set) var items: [Item] = [] { didSet { findPlaces() } }   // newest first
    /// The folder an item is in.
    private(set) var places: [UUID: UUID] = [:]
    private var folderIDs: Set<UUID> = [], groups: Set<UUID> = []
    /// The things added at once that this is one of.
    func group(of id: UUID) -> UUID? { places[id].flatMap { groups.contains($0) ? $0 : nil } }
    private(set) var saving = 0
    private(set) var arriving: [Arrival] = []   // being saved, already to be shown
    var onChange: () -> Void = {}
    var onFailures: ([(name: String, error: Error)]) -> Void = { _ in }

    /// What Search has read. Always on this Mac, also when the items are in iCloud Drive.
    let searchFolder: URL
    private let staging: URL
    private let deleting: URL   // never cleaned up on its own: a failed delete may leave an item here
    private let discard: (URL) throws -> Void
    private let posts: PostSaver, pages: PageSaver
    /// Asks whether something this large should be saved: its name, its size, whether it's more than that. Answered on the main thread.
    var onQuestion: (String, Int64, Bool, @escaping (Bool) -> Void) -> Void = { $3(true) }
    private var questions: [UUID: (Bool) -> Void] = [:]
    private let work = OperationQueue()
    private var failures: [(name: String, error: Error)] = []
    private var lastStamp = Date.distantPast
    private var fm: FileManager { .default }

    /// Named after the bundle id, which survives any change of the app's shown name.
    static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "local.gist.mac", directoryHint: .isDirectory)
    }

    /// `folder`: where the items are, if not in `root`, which also holds what is still being put together.
    init(root: URL = Library.defaultRoot, folder: URL? = nil, downloads: Downloads = Downloads(),
         discard: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        itemsFolder = folder ?? root.appending(path: "Items", directoryHint: .isDirectory)
        searchFolder = root.appending(path: "Search", directoryHint: .isDirectory)
        staging = root.appending(path: "Staging", directoryHint: .isDirectory)
        deleting = root.appending(path: "Deleting", directoryHint: .isDirectory)
        self.discard = discard
        posts = PostSaver(downloads)
        pages = PageSaver(downloads)
        work.maxConcurrentOperationCount = 3
        work.qualityOfService = .userInitiated
        try? fm.removeItem(at: staging)   // leftovers of a save that never finished
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        if folder == nil { try fm.createDirectory(at: itemsFolder, withIntermediateDirectories: true) }   // a chosen one that's gone is reported, not replaced
        try show(LibraryFolder.read(itemsFolder))
        watch = FolderWatch(itemsFolder) { [weak self] in self?.look() }
    }

    // MARK: The folder

    private(set) var itemsFolder: URL
    private var folders: [UUID: LibraryFolder.Found] = [:]
    private var watch: FolderWatch?
    private var changes = 0, isLooking = false, lookAgain = false
    private let looking = DispatchQueue(label: "library", qos: .utility)

    private func show(_ found: [LibraryFolder.Found]) {
        folders = Dictionary(uniqueKeysWithValues: found.map { ($0.item.id, $0) })
        items = found.map(\.item)
    }

    /// Something changed in the folder: this app itself, Finder, or another Mac through iCloud.
    func look() {
        guard !isLooking else { lookAgain = true; return }
        isLooking = true
        lookAgain = false
        let before = changes, folder = itemsFolder, known = Dictionary(folders.values.map { ($0.folder.lastPathComponent, $0) }, uniquingKeysWith: { a, _ in a })
        looking.async { [self] in
            let found = try? LibraryFolder.read(folder, known: known)
            DispatchQueue.main.async { [self] in
                isLooking = false
                if before != changes || lookAgain { return look() }   // out of date already
                guard let found, found.map(\.item) != items || found.map(\.folder.lastPathComponent) != items.compactMap({ folders[$0.id]?.folder.lastPathComponent }) else { return }
                show(found)
                onChange()
            }
        }
    }

    /// Moves everything to another folder: copies it, checks the copies, and only then uses them. The old folder stays as it is.
    /// Answers on the main thread with the old folder.
    func move(to place: URL, then: @escaping (Result<URL, Error>) -> Void) {
        saving += 1
        onChange()
        work.addBarrierBlock { [self] in   // after what is being saved now, and before what comes next
            let old = itemsFolder
            let result = Result {
                let from = old.resolvingSymlinksInPath().path, to = place.resolvingSymlinksInPath().path
                guard from != to, !to.hasPrefix(from + "/") else { throw LibraryFolder.Failure.inside }
                try LibraryFolder.prepare(place)
                for found in try LibraryFolder.readAll(old) { _ = try LibraryFolder.copy(found, to: place, by: staging) }
                return try LibraryFolder.read(place)
            }
            DispatchQueue.main.sync { [self] in
                saving -= 1
                changes += 1
                if case .success(let found) = result {
                    itemsFolder = place
                    watch = FolderWatch(place) { [weak self] in self?.look() }
                    show(found)
                }
                onChange()
                then(result.map { _ in old })
            }
        }
    }

    /// Its main file. For a link to a file, that's the original.
    func fileURL(of item: Item) -> URL? {
        let file = item.file.map { content(of: item).appending(path: $0) }
        guard let path = item.linked, let file else { return file }
        if let known = originals[item.id], fm.fileExists(atPath: known.path) { return known }
        originals[item.id] = LibraryFolder.original(file, path)
        return originals[item.id]
    }
    private var originals: [UUID: URL] = [:]
    /// What Finder shows of it: the original of a link to a file, its own file, or else its folder in the library.
    func place(of item: Item) -> URL? {
        if item.linked != nil || [.file, .text].contains(item.kind) { return fileURL(of: item).flatMap { fm.fileExists(atPath: $0.path) ? $0 : nil } }
        return folder(of: item)
    }
    func screenshot(of item: Item) -> URL? { item.screenshot.map { folder(of: item).appending(path: $0) } }
    func content(of item: Item) -> URL { folder(of: item).appending(path: "Content", directoryHint: .isDirectory) }
    func post(of item: Item) -> Post? {
        guard item.post != nil, let data = try? Data(contentsOf: content(of: item).appending(path: Post.fileName)) else { return nil }
        return try? JSONDecoder().decode(Post.self, from: data)
    }

    /// Tries again to download what a post is missing. Answers on the main thread; nil if it couldn't be saved.
    @discardableResult func complete(_ item: Item, then: @escaping (Post?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 100)
        guard let post = post(of: item) else { then(nil); return progress }
        let content = content(of: item)
        add(to: content, last: [Post.fileName], { [posts] in try posts.save(post, in: $0, progress: progress) }, then)
        return progress
    }
    @discardableResult func complete(page item: Item, then: @escaping (Page?) -> Void) -> Progress {
        let progress = Progress(totalUnitCount: 100)
        guard let page = page(of: item) else { then(nil); return progress }
        add(to: content(of: item), last: [Page.fileName, Page.shown], { [pages] in try pages.save(page, in: $0, progress: progress) }, then)
        return progress
    }
    /// Puts new files together elsewhere and then into an item, so a synced folder changes once. `last`: what mentions the others.
    private func add<Done>(to content: URL, last: [String], _ make: @escaping (URL) throws -> Done, _ then: @escaping (Done?) -> Void) {
        work.addOperation { [self] in
            let draft = staging.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            defer { try? fm.removeItem(at: draft) }
            let done = try? {
                try fm.createDirectory(at: draft, withIntermediateDirectories: true)
                let done = try make(draft)
                let paths = try fm.subpathsOfDirectory(atPath: draft.path).filter { !isFolder(draft.appending(path: $0)) }
                for path in paths.filter({ !last.contains($0) }) + last {
                    let target = content.appending(path: path)
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: draft.appending(path: path)) }
                    else { try fm.moveItem(at: draft.appending(path: path), to: target) }
                }
                return done
            }()
            DispatchQueue.main.async { then(done) }
        }
    }
    private func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    func page(of item: Item) -> Page? {
        guard item.page != nil, let data = try? Data(contentsOf: content(of: item).appending(path: Page.fileName)) else { return nil }
        return try? JSONDecoder().decode(Page.self, from: data)
    }

    private func folder(of item: Item) -> URL {
        folders[item.id]?.folder ?? itemsFolder.appending(path: LibraryFolder.name(of: item), directoryHint: .isDirectory)
    }

    // MARK: Saving

    /// Saves everything on the pasteboard. False if there was nothing readable on it. `ids`: those its previews had, to keep their tiles.
    @discardableResult
    func save(from pasteboard: NSPasteboard, as ids: [UUID] = [], into folder: UUID? = nil) -> Bool {
        let drop = DropReader(pasteboard)
        guard !drop.ready.isEmpty || !drop.promises.isEmpty else { return false }
        save(drop.ready, as: ids, into: folder, with: drop.extras(of: pasteboard))
        receive(drop.promises, into: folder)
        onChange()
        return true
    }

    /// Begins to download a post or page before anyone has said that it's to be saved. Nil: it's something else.
    func draft(_ thing: Dropped) -> Draft? {
        switch thing {
        case .post, .page: Draft(thing, in: staging, posts: posts, pages: pages)
        default: nil
        }
    }

    /// `source`: where texts and pictures among them (or among the first `own`) come from. `extras`: of each. `together`: of them all, which are then saved as one.
    /// `draft`: of the first thing, if it has one.
    func save(_ things: [Dropped], as given: [UUID] = [], from source: String? = nil, ofFirst own: Int = .max, into folder: UUID? = nil, with extras: [Extras] = [], together: Extras? = nil, draft first: Draft? = nil) {
        let ids = things.indices.map { given.indices.contains($0) ? given[$0] : UUID() }
        if let together, ids.count > 1 {
            // A folder knows what is in it before that's there.
            let group = Item(id: UUID(), created: nextStamp(), kind: .folder, title: "\(things[0].name.prefix(60).trimmingCharacters(in: CharacterSet(charactersIn: " .,;:"))) and \(ids.count - 1) more", entries: ids, together: true)
            if add(group, together), let folder { put([group.id], in: folder) }
        } else if let folder, !ids.isEmpty { put(ids, in: folder) }
        first?.accept(question(for: things.first?.name ?? ""))
        for (index, dropped) in things.enumerated() {
            let draft = index == 0 ? first : nil, stamp = nextStamp(), id = ids[index], progress = draft?.progress ?? Progress(totalUnitCount: -1)   // how long only posts can tell
            var arrival = dropped.arrival(id, stamp)
            arrival.progress = progress
            arriving.append(arrival)
            saving += 1
            work.addOperation { [self] in
                let result = Result { try write(dropped, stamp, id, progress, allowance(for: dropped.name), from: index < own ? source : nil, extras.indices.contains(index) ? extras[index] : ids.count == 1 ? together : nil, draft) }
                DispatchQueue.main.async {
                    self.arriving.removeAll { $0.item.id == id }
                    self.finish(result, dropped.name)
                    if case .failure = result { self.forget(id) }
                }
            }
        }
        onChange()
    }

    /// It didn't work out. A group that nothing came into goes too, unless it says something itself.
    private func forget(_ id: UUID) {
        guard let group = group(of: id), let item = items.first(where: { $0.id == group }) else { return }
        change(group) { $0.entries?.removeAll { $0 == id } }
        guard item.entries?.allSatisfy({ $0 == id }) != false, item.note == nil, item.screenshot == nil else { return onChange() }
        try? fm.removeItem(at: folder(of: item))
        items.removeAll { $0.id == group }
        folders[group] = nil
        changes += 1
        onChange()
    }

    private func receive(_ promises: [DropReader.Promise], into folder: UUID?) {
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
                    if let folder, case .success(let item) = result { self.put([item.id], in: folder) }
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
        case .success(let item):
            changes += 1
            guard !items.contains(where: { $0.id == item.id }) else { break }   // the folder's watch was faster
            folders[item.id] = LibraryFolder.Found(item: item, folder: folder(of: item), changed: nil)
            items.insert(item, at: items.firstIndex { $0.created < item.created } ?? items.endIndex)
        case .failure(is Allowance.Declined): break
        case .failure(let error): failures.append((name, error))
        }
        onChange()
        if saving == 0, !failures.isEmpty {
            let report = failures
            failures = []
            onFailures(report)
        }
    }

    private func allowance(for name: String) -> Allowance { Allowance(ask: question(for: name)) }
    private func question(for name: String) -> Draft.Ask {
        { bytes, atLeast, answer in
            DispatchQueue.main.async { [self] in
                let id = UUID()
                questions[id] = answer
                onQuestion(name, bytes, atLeast) { [weak self] yes in self?.questions.removeValue(forKey: id)?(yes) }
            }
        }
    }
    /// Quitting: what nobody has said yes to isn't saved.
    func declineAll() {
        let open = questions.values
        questions = [:]
        open.forEach { $0(false) }
    }

    /// Strictly increasing, so several things dropped at once keep their order.
    private func nextStamp() -> Date {
        lastStamp = max(Date(), lastStamp.addingTimeInterval(0.001))
        return lastStamp
    }

    /// Runs off the main thread.
    private func write(_ dropped: Dropped, _ stamp: Date, _ id: UUID = UUID(), _ progress: Progress = Progress(), _ allowance: Allowance = Allowance(),
                       from place: String? = nil, _ extras: Extras? = nil, _ ahead: Draft? = nil) throws -> Item {
        let draft = staging.appending(path: id.uuidString, directoryHint: .isDirectory)
        let content = draft.appending(path: "Content", directoryHint: .isDirectory)
        try fm.createDirectory(at: content, withIntermediateDirectories: true)
        do {
            var item: Item
            let ready = try ahead?.finish()   // in the same folder
            switch ready ?? dropped {
            case .file(let url):
                let source = try original(of: url)
                item = Item(id: id, created: stamp, kind: .file, title: source.lastPathComponent, file: source.lastPathComponent)
                try copy(source, to: content.appending(path: source.lastPathComponent))
            case .linked(let url):
                let source = try original(of: url)
                item = Item(id: id, created: stamp, kind: .file, title: source.lastPathComponent, file: source.lastPathComponent, linked: source.path)
                try URL.writeBookmarkData(source.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil),
                                          to: content.appending(path: source.lastPathComponent))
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
                try Self.webloc(url.absoluteString, in: content)
            case .post(let dragged):
                let post = try ready == nil ? posts.save(dragged, in: content, progress: progress, allowance: allowance) : dragged
                item = Item(id: id, created: stamp, kind: .link, title: String(post.headline.prefix(200)), file: post.main.media.lazy.compactMap(\.file).first,
                            url: post.url, snippet: String(post.main.text.prefix(600)), post: post.site.rawValue)
                try Self.webloc(post.url, in: content)
                try Data(post.plainText.utf8).write(to: content.appending(path: "Post.txt"))
            case .page(let dragged):
                let page = try ready == nil ? pages.save(dragged, in: content, progress: progress, allowance: allowance) : dragged
                item = Item(id: id, created: stamp, kind: .link, title: page.title, file: page.cover, url: page.url, snippet: String(page.plainText.prefix(600)), page: page.kind.rawValue)
                item.bytes = try fm.subpathsOfDirectory(atPath: content.path).reduce(0) { sum, path in
                    sum + Int64((try? content.appending(path: path).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                }
                try Self.webloc(page.url, in: content)
            case .text(let text, let rich, let source):
                item = Item(id: id, created: stamp, kind: .text, title: dropped.name, file: "Text.txt", url: source, snippet: String(text.prefix(600)))
                try Data(text.utf8).write(to: content.appending(path: "Text.txt"))
                if let rich, let name = rich.preferredFilename {
                    try rich.write(to: content.appending(path: name), originalContentsURL: nil)
                }
            case .color(let color):
                guard let c = color.usingColorSpace(.sRGB) else { throw CocoaError(.featureUnsupported) }
                item = Item(id: id, created: stamp, kind: .color, title: dropped.name,
                            color: [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map(Double.init))
            }
            if item.url == nil, item.linked == nil { item.url = place }
            if item.bytes == nil, item.linked == nil, let file = item.file,
               let values = try? content.appending(path: file).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true {
                item.bytes = values.fileSize.map(Int64.init)
            }
            if let extras { try add(extras, to: &item, in: draft) }
            try JSONEncoder().encode(item).write(to: draft.appending(path: "item.json"))
            try LibraryFolder.arrive(draft, at: itemsFolder.appending(path: LibraryFolder.name(of: item), directoryHint: .isDirectory))
            return item
        } catch {
            try? fm.removeItem(at: draft)
            throw error
        }
    }

    /// Writes them beside the thing itself. What is the same as one of its files isn't kept twice.
    private func add(_ extras: Extras, to item: inout Item, in draft: URL) throws {
        item.note = extras.note
        item.from = extras.from
        if let picture = extras.screenshot {
            try Screens.data(picture, .heic).write(to: draft.appending(path: "Screenshot.heic"))
            item.screenshot = "Screenshot.heic"
        }
        let content = draft.appending(path: "Content", directoryHint: .isDirectory)
        let kept = ((try? fm.contentsOfDirectory(at: content, includingPropertiesForKeys: [.fileSizeKey])) ?? []).map { (file: $0, size: (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) }
        let rest = extras.raw.filter { raw in !kept.contains { $0.size == raw.data.count && (try? Data(contentsOf: $0.file)) == raw.data } }
        guard !rest.isEmpty else { return }
        let folder = draft.appending(path: "Raw", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for raw in rest { try raw.data.write(to: folder.appending(path: raw.name)) }
    }

    /// The link as a file that opens in any browser.
    private static func webloc(_ url: String, in folder: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: ["URL": url], format: .xml, options: 0).write(to: folder.appending(path: "Link.webloc"))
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

    // MARK: Folders, hiding, names

    private func findPlaces() {
        let folders = items.filter { $0.kind == .folder }
        folderIDs = Set(folders.map(\.id))
        groups = Set(folders.filter(\.isGroup).map(\.id))
        var found = Dictionary(folders.flatMap { folder in (folder.entries ?? []).filter { $0 != folder.id }.map { ($0, folder.id) } }, uniquingKeysWith: { first, _ in first })
        // Two Macs can each have put one folder into the other. Then one of them is at the top again, or neither could be reached.
        for folder in folders {
            var seen: Set<UUID> = [], at = found[folder.id]
            while let one = at, seen.insert(one).inserted { at = found[one] }
            if seen.contains(folder.id) { found[folder.id] = nil }
        }
        places = found
    }
    /// What is in a folder, newest first. Not what is in the folders in it.
    func entries(of folder: UUID) -> [Item] { items.filter { places[$0.id] == folder } }
    /// The folders something is in, the nearest first.
    func above(_ id: UUID) -> [UUID] { Array(sequence(first: id) { self.places[$0] }.dropFirst()) }
    /// Every folder, each followed by those in it, by name; and how deep it is.
    var folderTree: [(folder: Item, depth: Int)] {
        let all = Dictionary(grouping: items.filter(\.isFolder)) { places[$0.id] }
        func below(_ parent: UUID?, _ depth: Int) -> [(folder: Item, depth: Int)] {
            (all[parent] ?? []).sorted { let order = $0.title.localizedStandardCompare($1.title); return order == .orderedSame ? $0.created < $1.created : order == .orderedAscending }
                .flatMap { [($0, depth)] + below($0.id, depth + 1) }
        }
        return below(nil, 0)
    }
    /// Not into itself, nor into a folder in it. Among things added at once, there are no folders.
    func canPut(_ id: UUID, in folder: UUID?) -> Bool { folder.map { $0 != id && !above($0).contains(id) && !(groups.contains($0) && folderIDs.contains(id)) } ?? true }

    /// Makes a folder, in the place of the newest of what goes into it. Nil if it couldn't be written. `parent`: the folder it will be in.
    @discardableResult func makeFolder(of ids: [UUID], named name: String = "New Folder", in parent: UUID? = nil) -> UUID? {
        let inside = items.filter { ids.contains($0.id) && canPut($0.id, in: parent) }
        let folder = Item(id: UUID(), created: inside.first.map { $0.created.addingTimeInterval(0.0005) } ?? nextStamp(), kind: .folder, title: name, entries: inside.map(\.id))
        guard add(folder) else { return nil }
        take(inside.map(\.id), outOfAllBut: folder.id)
        if let parent { put([folder.id], in: parent) } else { onChange() }
        return folder.id
    }
    private func add(_ folder: Item, _ extras: Extras? = nil) -> Bool {
        var folder = folder
        let draft = staging.appending(path: folder.id.uuidString, directoryHint: .isDirectory), place = itemsFolder.appending(path: LibraryFolder.name(of: folder), directoryHint: .isDirectory)
        do {
            try fm.createDirectory(at: draft, withIntermediateDirectories: true)
            if let extras { try add(extras, to: &folder, in: draft) }
            try JSONEncoder().encode(folder).write(to: draft.appending(path: "item.json"))
            try LibraryFolder.arrive(draft, at: place)
        } catch {
            try? fm.removeItem(at: draft)
            onFailures([(folder.title, error)])
            return false
        }
        folders[folder.id] = LibraryFolder.Found(item: folder, folder: place, changed: nil)
        items.insert(folder, at: items.firstIndex { $0.created < folder.created } ?? items.endIndex)
        changes += 1
        return true
    }

    /// Puts entries in a folder, or with nil out of the one they're in.
    func put(_ ids: [UUID], in folder: UUID?) {
        let ids = ids.filter { canPut($0, in: folder) }
        if let folder {
            guard let now = items.first(where: { $0.id == folder }), now.kind == .folder else { return }
            // First there, then away from where they were: if something goes wrong in between, nothing is lost.
            guard change(folder, { $0.entries = ids.filter { now.entries?.contains($0) != true } + (now.entries ?? []) }) else { return }
        }
        take(ids, outOfAllBut: folder)
        onChange()
    }
    /// Out of the folder they're in, into the one that is in.
    func moveUp(_ ids: [UUID]) {
        for (folder, some) in Dictionary(grouping: ids.filter { places[$0] != nil }, by: { places[places[$0]!] }) { put(some, in: folder) }
    }
    private func take(_ ids: [UUID], outOfAllBut folder: UUID?) {
        for other in items where other.kind == .folder && other.id != folder && other.entries?.contains(where: ids.contains) == true {
            change(other.id) { $0.entries?.removeAll(where: ids.contains) }
        }
    }
    func hide(_ ids: [UUID], _ isHidden: Bool) {
        for id in ids { change(id) { $0.hidden = isHidden ? true : nil } }
        onChange()
    }
    func rename(_ id: UUID, _ title: String) {
        change(id) { $0.title = title }
        onChange()
    }

    func note(_ text: String, on id: UUID) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        change(id) { $0.note = text.isEmpty ? nil : text }
        onChange()
    }

    /// What isn't shown of a page or post from now on. All of it stays there.
    func cut(_ parts: [[String]], of id: UUID) {
        change(id) { $0.cut = parts.isEmpty ? nil : parts }
        onChange()
    }
    private static let richTexts = ["Text.rtfd", "Text.rtf", "Text.html"]
    /// A saved text is now this. How it was stays beside it, in Whole/, until `restoreText`. `isRich`: with its formatting.
    func cut(to text: NSAttributedString, isRich: Bool, of id: UUID) {
        guard let item = items.first(where: { $0.id == id }), item.kind == .text, let name = item.file else { return }
        let content = content(of: item), whole = folder(of: item).appending(path: "Whole", directoryHint: .isDirectory)
        do {
            if !fm.fileExists(atPath: whole.path) {   // in one step, so that it's all of it or nothing
                let draft = staging.appending(path: UUID().uuidString, directoryHint: .isDirectory)
                defer { try? fm.removeItem(at: draft) }
                try fm.createDirectory(at: draft, withIntermediateDirectories: true)
                for one in [name] + Self.richTexts where fm.fileExists(atPath: content.appending(path: one).path) { try fm.copyItem(at: content.appending(path: one), to: draft.appending(path: one)) }
                try fm.moveItem(at: draft, to: whole)
            }
            let all = NSRange(location: 0, length: text.length), plain = text.string.replacingOccurrences(of: "\u{fffc}", with: "")
            for one in Self.richTexts { try? fm.removeItem(at: content.appending(path: one)) }
            if isRich {
                if text.containsAttachments { try text.rtfdFileWrapper(from: all)?.write(to: content.appending(path: "Text.rtfd"), originalContentsURL: nil) }
                else { try text.rtf(from: all)?.write(to: content.appending(path: "Text.rtf")) }
            }
            try Data(plain.utf8).write(to: content.appending(path: name), options: .atomic)
            settle(id, plain, isCut: true)
        } catch { onFailures([(item.title, error)]) }
    }
    func restoreText(of id: UUID) {
        guard let item = items.first(where: { $0.id == id }), item.kind == .text, let name = item.file else { return }
        let content = content(of: item), whole = folder(of: item).appending(path: "Whole", directoryHint: .isDirectory)
        do {
            guard fm.fileExists(atPath: whole.appending(path: name).path) else { return }
            for one in Self.richTexts { try? fm.removeItem(at: content.appending(path: one)) }
            for one in Self.richTexts where fm.fileExists(atPath: whole.appending(path: one).path) { try fm.copyItem(at: whole.appending(path: one), to: content.appending(path: one)) }
            let data = try Data(contentsOf: whole.appending(path: name))
            try data.write(to: content.appending(path: name), options: .atomic)
            settle(id, String(decoding: data, as: UTF8.self), isCut: false)
            try fm.removeItem(at: whole)
        } catch { onFailures([(item.title, error)]) }
    }
    /// Its tile, after its words changed. A name that was the first line still is.
    private func settle(_ id: UUID, _ text: String, isCut: Bool) {
        guard let item = items.first(where: { $0.id == id }), let name = item.file else { return }
        let old = item.snippet.flatMap(Dropped.firstLine) ?? "Text"
        change(id) {
            if $0.title == old { $0.title = Dropped.firstLine(of: text) ?? "Text" }
            $0.snippet = String(text.prefix(600))
            $0.bytes = Int64(text.utf8.count)
            $0.cut = isCut ? [["text"]] : nil
        }
        // Older than the record: it wasn't edited in another app (ItemWriter).
        let record = (try? fm.attributesOfItem(atPath: folder(of: item).appending(path: "item.json").path))?[.modificationDate] as? Date
        if let record { try? fm.setAttributes([.modificationDate: record.addingTimeInterval(-0.01)], ofItemAtPath: content(of: item).appending(path: name).path) }
        onChange()
    }

    /// Writes an item's record anew, in one step.
    @discardableResult private func change(_ id: UUID, _ edit: (inout Item) -> Void) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        var item = items[index]
        edit(&item)
        guard item != items[index] else { return true }
        let record = folder(of: item).appending(path: "item.json")
        do {
            let before = (try? fm.attributesOfItem(atPath: record.path))?[.modificationDate] as? Date
            try JSONEncoder().encode(item).write(to: record, options: .atomic)
            // A text newer than its record was edited since (ItemWriter). So the record stays as old as it was, and only just differs for whoever watches.
            if let before { try? fm.setAttributes([.modificationDate: before.addingTimeInterval(0.01)], ofItemAtPath: record.path) }
        } catch { onFailures([(item.title, error)]); return false }
        items[index] = item
        folders[id]?.item = item
        folders[id]?.changed = nil
        changes += 1
        return true
    }

    // MARK: Deleting

    /// Moves items to the Trash, each as a folder with the item's name. Things added at once go together.
    func delete(_ ids: Set<UUID>) {
        let ids = ids.union(items.map(\.id).filter { group(of: $0).map(ids.contains) == true })
        var failed: [(name: String, error: Error)] = []
        // What stays of a folder that goes, and the nearest folder around it that stays.
        let left = items.filter { item in !ids.contains(item.id) && places[item.id].map(ids.contains) == true }.map { ($0.id, above($0.id).first { !ids.contains($0) }) }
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
                folders[item.id] = nil
                changes += 1
            } catch { failed.append((item.title, error)) }
            rmdir(holder.path)   // only goes if empty
        }
        for (folder, some) in Dictionary(grouping: left.filter { places[$0.0] == nil }, by: \.1) where folder != nil { put(some.map(\.0), in: folder) }
        onChange()
        if !failed.isEmpty { onFailures(failed) }
    }

    /// Calls back on the main thread once nothing is being written.
    var isWriting: Bool { work.operationCount > 0 }
    func whenWritten(_ done: @escaping () -> Void) {
        DispatchQueue.global().async { self.work.waitUntilAllOperationsAreFinished(); DispatchQueue.main.async(execute: done) }
    }
}
