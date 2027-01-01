import AppKit

/// Where the library is, and what makes its folder readable without this app. Local by default; the owner can move it, for example to
/// iCloud Drive. Every item is written elsewhere first and arrives there once, whole, so a synced folder uploads it once.
enum LibraryFolder {
    enum Failure: LocalizedError {
        case otherApp(String), notWhole(String), inside, notHere
        var errorDescription: String? {
            switch self {
            case .otherApp(let id): "This folder is the library of another version of the app (\(id)). Each version keeps its own."
            case .notWhole(let name): "“\(name)” didn’t arrive whole, so nothing was changed."
            case .notHere: "Some items are still only in iCloud. They’re being downloaded now; try again when they’re here."
            case .inside: "A library can’t be moved into itself."
            }
        }
    }

    private static let key = "LibraryFolder"
    private static let marker = ".gist-library.json"
    static var app: String { Bundle.main.bundleIdentifier ?? "local.gist.mac" }
    /// Its folder's name where the owner chose a place that already has other things in it.
    static var name: String { app.hasSuffix(".dev") ? "Gist Dev" : "Gist" }

    /// The chosen folder. Nil: the local one.
    static var chosen: URL? {
        get { UserDefaults.standard.string(forKey: key).map { URL(filePath: $0, directoryHint: .isDirectory) } }
        set { UserDefaults.standard.set(newValue?.path, forKey: key) }
    }
    static var iCloudDrive: URL? {
        let drive = URL.libraryDirectory.appending(path: "Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: drive.path) ? drive : nil
    }

    /// The folder itself if it's empty or already a library, else one of its own in it.
    static func place(in folder: URL, app: String = app) throws -> URL {
        if let owner = owner(of: folder) {
            guard owner == app else { throw Failure.otherApp(owner) }
            return folder
        }
        let others = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { !$0.hasPrefix(".") } ?? []
        if others.isEmpty { return folder }
        let own = folder.appending(path: name, directoryHint: .isDirectory)
        if let owner = owner(of: own), owner != app { throw Failure.otherApp(owner) }
        return own
    }
    private static func owner(of folder: URL) -> String? {
        guard let data = try? Data(contentsOf: folder.appending(path: marker)) else { return nil }
        return (try? JSONDecoder().decode([String: String].self, from: data))?["app"]
    }

    static func prepare(_ folder: URL, app: String = app) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard owner(of: folder) == nil else { return }
        try JSONEncoder().encode(["app": app, "format": "1"]).write(to: folder.appending(path: marker))
        try Data("""
        Everything saved in Gist, one folder per item. All of it can be opened, copied and kept without Gist.

        Content     the saved thing itself: pictures, videos, texts and pages as ordinary files, or an alias to a file elsewhere
        item.json   its title, date, kind, web address and your note; for a folder made in Gist, the ids of what is in it
        Screenshot  what was on the screen when it was added, if that was kept
        Raw         everything else the other app or web page gave along, as it came

        Deleting an item's folder deletes the item. Folders can be renamed.

        """.utf8).write(to: folder.appending(path: "About this folder.txt"))
    }

    /// `2026-12-30 The title 3F2A91`: sorted by date, and never twice the same, also when two Macs save at once.
    static func name(of item: Item) -> String {
        let day = item.created.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let title = item.title.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }.prefix(60)
        return "\(day) \(String(title).trimmingCharacters(in: .whitespaces)) \(item.id.uuidString.prefix(6))"
    }

    // MARK: Reading

    struct Found { var item: Item, folder: URL, changed: Date? }

    /// Everything in it, newest first. `known` spares reading again what hasn't changed. Never waits for iCloud: what isn't on this Mac
    /// yet is asked for, and shows up when it's there.
    static func read(_ folder: URL, known: [String: Found] = [:]) throws -> [Found] {
        let fm = FileManager.default
        var seen: Set<UUID> = []
        // By name: macOS would answer with another spelling of the path where a folder has two, as /var has.
        return try fm.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }.compactMap { name -> Found? in
            let one = folder.appending(path: name, directoryHint: .isDirectory), record = one.appending(path: "item.json")
            guard let facts = try? record.resourceValues(forKeys: [.contentModificationDateKey]) else { return nil }
            if let old = known[one.lastPathComponent], old.changed == facts.contentModificationDate { return old }
            guard isHere(record) else { try? fm.startDownloadingUbiquitousItem(at: record); return nil }
            do { return Found(item: try JSONDecoder().decode(Item.self, from: Data(contentsOf: record)), folder: one, changed: facts.contentModificationDate) }
            catch { NSLog("Unreadable item left in place: %@ (%@)", one.path, "\(error)"); return nil }
        }
        .sorted { $0.item.created > $1.item.created }
        .filter { seen.insert($0.item.id).inserted }   // a folder copied in Finder
    }

    /// False for a file that is only in iCloud so far.
    static func isHere(_ file: URL) -> Bool {
        (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus != .notDownloaded
    }

    /// Everything, for moving: refuses while something hasn't come from iCloud yet.
    static func readAll(_ folder: URL) throws -> [Found] {
        let fm = FileManager.default
        var waiting = false
        guard let all = fm.enumerator(at: folder, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey]) else { throw CocoaError(.fileReadUnknown) }
        for case let file as URL in all where !isHere(file) {
            try? fm.startDownloadingUbiquitousItem(at: file)
            waiting = true
        }
        if waiting { throw Failure.notHere }
        return try read(folder)
    }

    // MARK: Files that stay where they are

    /// The original behind a link to a file, wherever it is now. Nil if it's gone, or on a disk that isn't connected.
    static func original(_ alias: URL, _ path: String) -> URL? {
        if let found = try? URL(resolvingAliasFileAt: alias, options: [.withoutUI, .withoutMounting]), found != alias, FileManager.default.fileExists(atPath: found.path) { return found }
        return FileManager.default.fileExists(atPath: path) ? URL(filePath: path) : nil
    }

    // MARK: Moving

    /// Copies one item's folder into another library, whole or not at all. One that is already there stays.
    static func copy(_ found: Found, to library: URL, by staging: URL) throws -> URL {
        let fm = FileManager.default, target = library.appending(path: name(of: found.item), directoryHint: .isDirectory)
        if fm.fileExists(atPath: target.appending(path: "item.json").path) { return target }
        let draft = staging.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: draft) }
        try fm.copyItem(at: found.folder, to: draft)
        try arrive(draft, at: target)
        guard sizes(target) == sizes(found.folder) else { throw Failure.notWhole(found.item.title) }
        return target
    }
    /// One step on the same disk. Between disks it's copied under a hidden name first.
    static func arrive(_ draft: URL, at target: URL) throws {
        let fm = FileManager.default, library = target.deletingLastPathComponent()
        func disk(_ url: URL) -> NSObject? { (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
        if disk(draft) == disk(library) { return try fm.moveItem(at: draft, to: target) }
        let half = library.appending(path: ".\(UUID().uuidString)", directoryHint: .isDirectory)
        do { try fm.moveItem(at: draft, to: half); try fm.moveItem(at: half, to: target) } catch { try? fm.removeItem(at: half); throw error }
    }
    private static func sizes(_ folder: URL) -> [String: Int] {
        var sizes: [String: Int] = [:]
        for path in (try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? [] where !path.hasSuffix(".DS_Store") {
            let facts = try? folder.appending(path: path).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if facts?.isRegularFile == true { sizes[path] = facts?.fileSize ?? -1 }
        }
        return sizes
    }
}

/// Says when something in a folder changed. macOS calls; nothing is polled.
final class FolderWatch {
    private var stream: FSEventStreamRef?
    private let changed: () -> Void

    init(_ folder: URL, changed: @escaping () -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FolderWatch>.fromOpaque(info).takeUnretainedValue().changed()
        }, &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.5, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    deinit {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
    }
}
