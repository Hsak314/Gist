import AppKit
import UniformTypeIdentifiers

/// Turns a pasteboard into things to save, one per pasteboard item. Reads synchronously: the drag's
/// pasteboard may change as soon as the drop returns.
struct DropReader {
    /// A file the other app writes only once we ask. `fallback` is what else it offered.
    struct Promise {
        let receiver: NSFilePromiseReceiver
        let source: String?
        let fallback: Dropped?
    }

    private(set) var ready: [Dropped] = []
    private(set) var promises: [Promise] = []
    /// Of each of `ready`: which item of the pasteboard it's from, for the first one of an item.
    private var owners: [Int?] = []

    /// Everything a drag can carry. The abstract types cover whatever conforms to them; the rest are
    /// types that don't declare a conformance.
    static let acceptedTypes: [NSPasteboard.PasteboardType] = {
        let abstract: [UTType] = [.item, .data, .content, .compositeContent, .url, .fileURL, .text, .image,
                                  .audiovisualContent, .archive, .contact, .calendarEvent, .message]
        let concrete: [NSPasteboard.PasteboardType] = [
            .fileURL, .URL, .string, .rtf, .rtfd, .html, .tabularText, .png, .tiff, .pdf, .color, .sound, .font,
            .multipleTextSelection, .init("com.apple.webarchive"), .init("public.url-name"),
        ]
        let promised = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        return abstract.map { NSPasteboard.PasteboardType($0.identifier) } + concrete + promised
    }()

    private static let promiseTypes = Set(NSFilePromiseReceiver.readableDraggedTypes)
    private static let promisedContentType = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")

    init(_ pasteboard: NSPasteboard) {
        // Receivers and colours come back in order, one per item that carries one.
        var receivers = (pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? [])[...]
        var colors = (pasteboard.readObjects(forClasses: [NSColor.self]) as? [NSColor] ?? [])[...]
        for (index, item) in (pasteboard.pasteboardItems ?? []).enumerated() {
            var isFile = false   // that is all there is to it
            defer { if owners.count < ready.count { owners += [isFile ? nil : index] + [Int?](repeating: nil, count: ready.count - owners.count - 1) } }
            let color = item.types.contains(.color) ? colors.popFirst() : nil
            let receiver = item.types.contains { Self.promiseTypes.contains($0.rawValue) } ? receivers.popFirst() : nil
            if let post = Post(item) {
                ready.append(.post(post))
            } else if let page = Page(item) {
                ready.append(.page(page))
            } else if let file = Self.existingFile(item) {
                ready.append(.file(file))
                isFile = true
            } else if let receiver, !Self.promisesOnlyABookmark(item) {
                promises.append(Promise(receiver: receiver, source: Self.webURL(item)?.absoluteString, fallback: Self.contents(of: item, color: color, orAnything: false)))
            } else {
                let pictures = Self.pictures(in: item)
                if let contents = Self.contents(of: item, color: color, hasPictures: !pictures.isEmpty) { ready.append(contents) }
                ready += pictures
            }
        }
    }

    // MARK: Everything else it says

    /// For each of `ready`. Read only for saving: some apps take their time with each type.
    func extras(of pasteboard: NSPasteboard) -> [Extras] {
        let items = pasteboard.pasteboardItems ?? []
        return owners.map { owner in Extras(raw: owner.flatMap { items.indices.contains($0) ? Self.raw(items[$0]) : nil } ?? []) }
    }
    private static let mostRaw = 60 << 20
    /// Every type as the other app gave it, as a file each. Not those that make an app write files, nor what macOS only converted.
    static func raw(_ item: NSPasteboardItem) -> [(name: String, data: Data)] {
        guard !item.types.contains(where: { promiseTypes.contains($0.rawValue) }) else { return [] }
        let hasPicture = item.types.contains { isImage($0) && $0 != .tiff }
        var all: [(name: String, data: Data)] = [], size = 0
        func add(_ name: String, _ type: String, _ data: Data) {
            guard !data.isEmpty, size + data.count <= mostRaw else { return }
            size += data.count
            let plain = String(name.map { "/:\\".contains($0) || $0.isNewline ? "-" : $0 }.prefix(120)), ending = UTType(type)?.preferredFilenameExtension.map { ".\($0)" } ?? ""
            all.append((all.contains { $0.name == plain + ending } ? "\(plain) \(all.count + 1)\(ending)" : plain + ending, data))
        }
        for type in item.types where !(type == .tiff && hasPicture) && type != .fileURL {
            guard let data = item.data(forType: type) else { continue }
            guard type == Post.pasteboardType else { add(type.rawValue, type.rawValue, data); continue }
            for (name, value) in Post.customData(data).sorted(by: { $0.key < $1.key }) {   // what the page itself added
                if name == "application/x-gist-raw" {   // the extension's: names and contents
                    for (file, text) in ((try? JSONDecoder().decode([String: String].self, from: Data(value.utf8))) ?? [:]).sorted(by: { $0.key < $1.key }) { add(file, "", Data(text.utf8)) }
                } else if !name.hasPrefix("application/x-gist-") { add(name, name, Data(value.utf8)) }
            }
        }
        return all
    }

    private static func existingFile(_ item: NSPasteboardItem) -> URL? {
        for type in [NSPasteboard.PasteboardType.fileURL, .URL] {
            guard let string = item.string(forType: type), let url = URL(string: string), url.isFileURL else { continue }
            let path = (url as NSURL).filePathURL ?? url   // file-reference URLs carry an id, not a name
            // Photos hands over the picture, and where its own small version of it lies.
            if path.path.contains(".photoslibrary/"), item.types.contains(where: isImage) { return nil }
            if FileManager.default.fileExists(atPath: path.path) { return path }
        }
        // Font Book writes the address of a font as text.
        if let text = item.string(forType: .string), text.hasPrefix("file:///"), !text.contains(where: \.isWhitespace), let url = URL(string: text), FileManager.default.fileExists(atPath: url.path) {
            return URL(filePath: url.path)
        }
        return nil
    }
    private static func isImage(_ type: NSPasteboard.PasteboardType) -> Bool { UTType(type.rawValue)?.conforms(to: .image) == true }

    /// TextEdit gives its formatted text, pictures included, only when it's asked a second time, the first time after up to 3 seconds.
    private static func formatted(_ item: NSPasteboardItem) -> Data? {
        guard item.types.contains(.rtfd) else { return nil }
        for _ in 0..<3 { if let data = item.data(forType: .rtfd), !data.isEmpty { return data } }
        return nil
    }

    /// Pictures and files that lie between the words of a formatted text.
    private static func pictures(in item: NSPasteboardItem) -> [Dropped] {
        guard let data = formatted(item), let string = NSAttributedString(rtfd: data, documentAttributes: nil) else { return [] }
        var found: [Dropped] = []
        let isWeb = item.types.contains(.html) || item.types.contains(.init("com.apple.webarchive")), hasWords = string.string.contains { !$0.isWhitespace && $0 != "\u{fffc}" }
        string.enumerateAttribute(.attachment, in: NSRange(location: 0, length: string.length)) { value, _, _ in
            guard let wrapper = (value as? NSTextAttachment)?.fileWrapper, wrapper.isRegularFile, let data = wrapper.regularFileContents, !data.isEmpty else { return }
            if isWeb, hasWords, isIcon(CGImageSourceCreateWithData(data as CFData, nil)) { return }
            let name = (wrapper.preferredFilename ?? "Image") as NSString
            found.append(.data([(UTType(filenameExtension: name.pathExtension)?.identifier ?? "public.data", data)], title: name.deletingPathExtension, source: nil))
        }
        return found
    }

    /// Browsers can promise a .webloc for a dragged link; the link itself is worth more.
    private static func promisesOnlyABookmark(_ item: NSPasteboardItem) -> Bool {
        item.string(forType: promisedContentType) == "com.apple.web-internet-location" && webURL(item) != nil
    }

    private static func webURL(_ item: NSPasteboardItem) -> URL? {
        guard let string = item.string(forType: .URL)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: string), url.scheme != nil, !url.isFileURL else { return nil }
        return url
    }

    /// Among the words of a web page, small pictures are icons.
    static func isIcon(_ source: CGImageSource?) -> Bool {
        guard let source, let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int else { return false }
        return min(width, height) < 100
    }

    /// Things that apps also describe in words, which say less.
    private static let whole: [UTType] = [.contact, .calendarEvent, .message, .audiovisualContent]

    /// The item's own contents, richest meaning first: a contact and the like, link, colour, text, picture, then anything at all.
    private static func contents(of item: NSPasteboardItem, color: NSColor?, orAnything: Bool = true, hasPictures: Bool = false) -> Dropped? {
        // Where a picture or file is in a text, macOS puts this sign.
        let text = item.string(forType: .string).map { hasPictures ? $0.replacingOccurrences(of: "\u{fffc}", with: "").trimmingCharacters(in: .whitespacesAndNewlines) : $0 }
        for type in item.types {
            guard let kind = UTType(type.rawValue), whole.contains(where: kind.conforms), kind.preferredFilenameExtension != nil, let data = item.data(forType: type), !data.isEmpty else { continue }
            return .data([(type.rawValue, data)], title: text.flatMap(Dropped.firstLine) ?? Self.title(kind), source: nil)
        }
        if let url = webURL(item) {
            // An event in Calendar: the link opens it, and the words say what it is.
            if !["http", "https"].contains(url.scheme?.lowercased()), let text, text.split(whereSeparator: \.isNewline).count > 1 { return .text(text, rich: richText(item), source: url.absoluteString) }
            let names = [item.string(forType: .init("public.url-name")), text]
            let title = names.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0 != url.absoluteString && $0 != item.string(forType: .URL) }
            return .link(url, title: title.flatMap(Dropped.firstLine))
        }
        if let color { return .color(color) }
        if let text, !text.isEmpty {
            if let url = linkOnly(text) { return .link(url, title: nil) }
            return .text(text, rich: richText(item))
        }
        if hasPictures { return nil }
        let images = item.types.filter(isImage)
        if let type = images.first(where: { $0 != .tiff }) ?? images.first, let data = item.data(forType: type) {
            return .data([(type.rawValue, data)], title: "Image", source: nil)
        }
        // Not beside a promise, where the rest is only the promise's own bookkeeping.
        guard orAnything else { return nil }
        let everything = item.types.compactMap { type in
            item.data(forType: type).flatMap { $0.isEmpty ? nil : (type: type.rawValue, data: $0) }
        }
        // What other apps can open comes before what only that app understands.
        let known = everything.filter { UTType($0.type)?.preferredFilenameExtension != nil }, sorted = known + everything.filter { UTType($0.type)?.preferredFilenameExtension == nil }
        guard let first = sorted.first else { return nil }
        return .data(sorted, title: title(UTType(first.type)), source: nil)
    }
    private static func title(_ type: UTType?) -> String {
        let title = type?.localizedDescription ?? "Item"
        return title.prefix(1).uppercased() + title.dropFirst()
    }

    /// Text that is nothing but one address: of a web page, or one that another app opens.
    private static func linkOnly(_ text: String) -> URL? {
        guard text.utf8.count < 20_000 else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme != "file" else { return nil }
        if ["http", "https"].contains(scheme) { return url.host() != nil ? url : nil }
        return ["mailto", "tel", "magnet"].contains(scheme) || scheme.count > 1 && trimmed.hasPrefix("\(url.scheme!)://") && trimmed.count > scheme.count + 3 ? url : nil
    }

    private static func richText(_ item: NSPasteboardItem) -> FileWrapper? {
        if let data = formatted(item), let string = NSAttributedString(rtfd: data, documentAttributes: nil),
           let wrapper = string.rtfdFileWrapper(from: NSRange(location: 0, length: string.length)) {
            wrapper.preferredFilename = "Text.rtfd"
            return wrapper
        }
        for (type, name) in [(NSPasteboard.PasteboardType.rtf, "Text.rtf"), (.html, "Text.html")] {
            guard let data = item.data(forType: type) else { continue }
            let wrapper = FileWrapper(regularFileWithContents: data)
            wrapper.preferredFilename = name
            return wrapper
        }
        return nil
    }
}
