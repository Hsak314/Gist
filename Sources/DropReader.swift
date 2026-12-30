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
        for item in pasteboard.pasteboardItems ?? [] {
            let color = item.types.contains(.color) ? colors.popFirst() : nil
            let receiver = item.types.contains { Self.promiseTypes.contains($0.rawValue) } ? receivers.popFirst() : nil
            if let post = Post(item) {
                ready.append(.post(post))
            } else if let page = Page(item) {
                ready.append(.page(page))
            } else if let file = Self.existingFile(item) {
                ready.append(.file(file))
            } else if let receiver, !Self.promisesOnlyABookmark(item) {
                promises.append(Promise(receiver: receiver, source: Self.webURL(item)?.absoluteString, fallback: Self.contents(of: item, color: color, orAnything: false)))
            } else if let contents = Self.contents(of: item, color: color) {
                ready.append(contents)
            }
        }
    }

    private static func existingFile(_ item: NSPasteboardItem) -> URL? {
        for type in [NSPasteboard.PasteboardType.fileURL, .URL] {
            guard let string = item.string(forType: type), let url = URL(string: string), url.isFileURL else { continue }
            let path = (url as NSURL).filePathURL ?? url   // file-reference URLs carry an id, not a name
            if FileManager.default.fileExists(atPath: path.path) { return path }
        }
        return nil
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

    /// The item's own contents, richest meaning first: link, colour, text, picture, then anything at all.
    private static func contents(of item: NSPasteboardItem, color: NSColor?, orAnything: Bool = true) -> Dropped? {
        let text = item.string(forType: .string)
        if let url = webURL(item) {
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
        let images = item.types.filter { UTType($0.rawValue)?.conforms(to: .image) == true }
        if let type = images.first(where: { $0 != .tiff }) ?? images.first, let data = item.data(forType: type) {
            return .data([(type.rawValue, data)], title: "Image", source: nil)
        }
        // Not beside a promise, where the rest is only the promise's own bookkeeping.
        guard orAnything else { return nil }
        let everything = item.types.compactMap { type in
            item.data(forType: type).flatMap { $0.isEmpty ? nil : (type: type.rawValue, data: $0) }
        }
        guard let first = everything.first else { return nil }
        let title = UTType(first.type)?.localizedDescription ?? "Item"
        return .data(everything, title: title.prefix(1).uppercased() + title.dropFirst(), source: nil)
    }

    /// Text that is nothing but one web address.
    private static func linkOnly(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, let url = URL(string: trimmed),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return nil }
        return url
    }

    private static func richText(_ item: NSPasteboardItem) -> FileWrapper? {
        if let data = item.data(forType: .rtfd), let string = NSAttributedString(rtfd: data, documentAttributes: nil),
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
