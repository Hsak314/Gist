import AppKit
import PDFKit
import Vision

/// Finds saved things by what is in them: their words, the words in their pictures, and what the pictures show. Everything is read on
/// this Mac, once per item, and remembered beside the library's own files, never in the owner's folder: another Mac reads for itself.
/// `update`, `find` and the callback belong to the main thread.
final class Search {
    /// What was read in one item.
    struct Entry: Codable {
        var version = Search.version
        /// When its main file last changed, so an edited text is read again.
        var changed: Date?
        var words: String
        /// What its pictures show, as macOS names it.
        var shows: [String] = []
        /// Why macOS couldn't read a picture. It's tried again after the next start.
        var problem: String?
    }
    static let version = 1

    /// More became known: a search that is open may find more.
    var onChange: () -> Void = {}
    private(set) var isReading = false

    private let folder: URL
    private let reading = DispatchQueue(label: "search.read", qos: .utility)      // one at a time: never in the way
    private let finding = DispatchQueue(label: "search.find", qos: .userInitiated)
    private var known: [UUID: Known] = [:]
    private var waiting: [UUID: Source] = [:]
    private var latest = 0

    /// An entry, ready to be searched.
    private struct Known {
        let changed: Date?
        let title: [UInt8], words: [UInt8], shows: [UInt8], said: String
        init(_ entry: Entry, _ item: Item) {
            changed = entry.changed
            said = Search.said(item)
            title = Search.plain(item.title)
            words = Search.plain(said + "\n" + entry.words)
            shows = Search.plain(entry.shows.joined(separator: "\n"))
        }
    }
    /// What its record says. This may change while its file doesn't.
    private static func said(_ item: Item) -> String { [item.title, item.note, item.from?.app, item.from?.window].compactMap { $0 }.joined(separator: "\n") }
    /// All that reading one needs, so that the library isn't asked from elsewhere.
    struct Source { let item: Item, content: URL }

    init(folder: URL) { self.folder = folder }

    // MARK: Reading

    /// Reads what is new or changed, and forgets what is gone.
    func update(_ sources: [Source]) {
        let ids = Set(sources.map(\.item.id))
        for id in known.keys where !ids.contains(id) { known[id] = nil }
        waiting = Dictionary(uniqueKeysWithValues: sources.map { ($0.item.id, $0) })
        guard !isReading else { return }
        isReading = true
        reading.async { [self] in readAll(sources) }
    }

    private func readAll(_ sources: [Source]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let had = DispatchQueue.main.sync { known.mapValues { ($0.changed, $0.said) } }
        var told = Date(), withPictures: [(Source, Date?)] = []
        func tell(_ source: Source, _ entry: Entry) {
            let ready = Known(entry, source.item)
            DispatchQueue.main.async { [self] in
                if waiting[source.item.id] != nil { known[source.item.id] = ready }
                if told.timeIntervalSinceNow < -0.5 { told = Date(); onChange() }
            }
        }
        func keep(_ source: Source, _ entry: Entry) {
            try? JSONEncoder().encode(entry).write(to: folder.appending(path: "\(source.item.id.uuidString).json"), options: .atomic)
            tell(source, entry)
        }
        // First all words. Pictures take longer, and the first time macOS needs about a minute to get ready for them.
        for source in sources {
            autoreleasepool {
                let id = source.item.id, changed = Self.changed(source)
                if let before = had[id], before == (changed, Self.said(source.item)) { return }
                if let entry = (try? Data(contentsOf: folder.appending(path: "\(id.uuidString).json"))).flatMap({ try? JSONDecoder().decode(Entry.self, from: $0) }),
                   entry.version == Self.version, entry.changed == changed && entry.problem == nil || Self.isGone(source) { return tell(source, entry) }
                guard let read = Self.read(source, changed, pictures: false) else { return }   // still only in iCloud: another time
                if read.hasPictures { withPictures.append((source, changed)); tell(source, read.entry) } else { keep(source, read.entry) }
            }
        }
        for (source, changed) in withPictures {
            autoreleasepool { if let read = Self.read(source, changed, pictures: true) { keep(source, read.entry) } }
        }
        let names = Set(sources.map { "\($0.item.id.uuidString).json" })
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".json") && !names.contains(name) {
            try? fm.removeItem(at: folder.appending(path: name))
        }
        DispatchQueue.main.async { [self] in
            isReading = false
            onChange()
            let now = Array(waiting.values)
            if Set(now.map(\.item)) != Set(sources.map(\.item)) { update(now) }   // more was saved meanwhile
        }
    }

    /// The original of a link to a file, not here now: what was read before still counts.
    private static func isGone(_ source: Source) -> Bool {
        source.item.linked.map { LibraryFolder.original(source.content.appending(path: source.item.file ?? ""), $0) == nil } ?? false
    }
    private static func changed(_ source: Source) -> Date? {
        let name = source.item.post != nil ? Post.fileName : source.item.page != nil ? Page.fileName : source.item.file   // these change when something missing arrives
        let kept = name.map { source.content.appending(path: $0) } ?? source.content, file = source.item.linked.flatMap { LibraryFolder.original(kept, $0) } ?? kept
        return (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static let mostWords = 200_000, mostPictures = 6

    /// Nil if a file isn't on this Mac yet.
    static func read(_ source: Source, _ changed: Date?, pictures look: Bool) -> (entry: Entry, hasPictures: Bool)? {
        let item = source.item, content = source.content
        func text(_ name: String) -> String? { try? String(contentsOf: content.appending(path: name), encoding: .utf8) }
        var words = [item.url, item.snippet].compactMap { $0 }, pictures: [URL] = []
        if isGone(source) { return nil }
        let kept = item.file.map { content.appending(path: $0) }
        let main = item.linked.flatMap { path in kept.map { LibraryFolder.original($0, path) ?? $0 } } ?? kept
        if let main, !FileManager.default.fileExists(atPath: main.path) || !LibraryFolder.isHere(main) { return nil }
        if item.post != nil {
            guard let data = try? Data(contentsOf: content.appending(path: Post.fileName)), let post = try? JSONDecoder().decode(Post.self, from: data) else { return nil }
            words.append(post.plainText)
            pictures = ([post.main] + (post.quote.map { [$0] } ?? [])).flatMap(\.media).filter { $0.kind == .photo }.compactMap(\.file).map { content.appending(path: $0) }
        } else if item.page != nil {
            guard let data = try? Data(contentsOf: content.appending(path: Page.fileName)), let page = try? JSONDecoder().decode(Page.self, from: data) else { return nil }
            words += [page.site, page.author ?? "", page.plainText]
            pictures = (page.leaves.compactMap { $0.picture?.file } + page.media.filter { $0.kind == .photo }.compactMap(\.file)).map { content.appending(path: $0) }
        } else if item.kind == .color {
            words.append(item.nsColor.accessibilityName)
        } else if let main {
            let type = (try? main.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            if type?.conforms(to: .image) == true { pictures = [main] }
            else if type?.conforms(to: .pdf) == true { words.append(PDFDocument(url: main)?.string ?? "") }
            else if type?.conforms(to: .plainText) == true || type?.conforms(to: .sourceCode) == true || type?.conforms(to: .json) == true || type?.conforms(to: .xml) == true { words.append((try? String(contentsOf: main, encoding: .utf8)) ?? "") }
            else if type?.conforms(to: .rtf) == true || type?.conforms(to: .rtfd) == true || type?.identifier == "org.openxmlformats.wordprocessingml.document" {   // not HTML: reading that loads what it names
                words.append((try? NSAttributedString(url: main, options: [:], documentAttributes: nil))?.string ?? "")
            } else if type?.conforms(to: .folder) == true {
                var names: [String] = []   // stops there: a linked folder can hold any number
                for case let name as String in FileManager.default.enumerator(atPath: main.path) ?? NSEnumerator() { names.append(name); if names.count == 500 { break } }
                words.append(names.joined(separator: "\n"))
            }
            words.append(type?.localizedDescription ?? "")
        }
        var shows: [String] = [], problem: String?
        for picture in pictures.prefix(look ? mostPictures : 0) where LibraryFolder.isHere(picture) {
            let seen = Self.look(picture)
            words.append(seen.words)
            problem = problem ?? seen.problem
            shows += seen.shows.filter { !shows.contains($0) }
        }
        return (Entry(changed: changed, words: String(words.joined(separator: "\n").prefix(mostWords)), shows: shows, problem: problem), !pictures.isEmpty)
    }

    /// The words in a picture, and what it shows.
    static func look(_ picture: URL) -> (words: String, shows: [String], problem: String?) {
        let letters = VNRecognizeTextRequest(), things = VNClassifyImageRequest()
        letters.automaticallyDetectsLanguage = true
        var problem: String?
        for request in [letters, things] {   // each by itself, so that one that fails doesn't take the other along
            do { try VNImageRequestHandler(url: picture).perform([request]) } catch { problem = "\(type(of: request)): \(error.localizedDescription)" }
        }
        let words = (letters.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        // As sure as Apple suggests for finding: hardly anything wrong, though not everything.
        let shows = (things.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.9) }.map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        return (words, shows, problem)
    }

    // MARK: Finding

    /// Without capitals and accents.
    static func plain(_ text: String) -> [UInt8] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8)
    }

    /// Nobody waits for an answer any more.
    func cancel() { latest += 1 }

    /// The best first, answered on the main thread, unless something else was looked for meanwhile. What hasn't been read yet is found by its title.
    func find(_ query: String, in items: [Item], then: @escaping ([UUID]) -> Void) {
        latest += 1
        let turn = latest, known = known
        finding.async {
            let words = Self.plain(query).split { !Self.isLetter($0) }.map(Array.init)
            let found = items.enumerated().compactMap { place, item -> (id: UUID, score: Int, place: Int)? in
                let entry = known[item.id] ?? Known(Entry(changed: nil, words: item.snippet ?? ""), item)
                var score = 0
                for word in words {
                    if Self.has(entry.title, word) { score += 4 } else if Self.has(entry.words, word) { score += 2 } else if Self.has(entry.shows, word) { score += 1 } else { return nil }
                }
                return (item.id, score, place)
            }
            let ids = found.sorted { ($1.score, $0.place) < ($0.score, $1.place) }.map(\.id)   // equally good: newest first
            DispatchQueue.main.async { if turn == self.latest { then(ids) } }
        }
    }

    /// Letters and numbers; everything outside ASCII counts as a letter.
    private static func isLetter(_ byte: UInt8) -> Bool { byte >= 0x80 || (0x30...0x39).contains(byte) || (0x61...0x7a).contains(byte) || (0x41...0x5a).contains(byte) }

    /// Whether a word starts with this one. In scripts without spaces: whether it occurs.
    static func has(_ text: [UInt8], _ word: [UInt8]) -> Bool {
        guard !word.isEmpty, text.count >= word.count else { return false }
        return text.withUnsafeBufferPointer { text in
            word.withUnsafeBufferPointer { word in
                var start = 0
                while start + word.count <= text.count, let hit = memmem(text.baseAddress! + start, text.count - start, word.baseAddress!, word.count) {
                    let at = UnsafePointer(hit.assumingMemoryBound(to: UInt8.self)) - text.baseAddress!
                    if at == 0 || !isLetter(text[at - 1]) || word[0] >= 0x80 { return true }
                    start = at + 1
                }
                return false
            }
        }
    }
}
