import AppKit
import UniformTypeIdentifiers

/// One saved thing. Lives on disk as Items/<id>/item.json, with whatever was dropped in Items/<id>/Content/.
struct Item: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case file, link, text, color, folder }

    let id: UUID
    let created: Date
    let kind: Kind
    var title: String
    /// Main file inside Content/. Nil for links and colours, which fit in this record.
    var file: String?
    /// The link itself, or where a file or text came from: a web address, or the document it was selected in.
    var url: String?
    /// Opening lines of a text item, for its tile. The whole text is in Content/.
    var snippet: String?
    /// sRGB red, green, blue, alpha.
    var color: [Double]?
    var bytes: Int64?
    /// The site of a link saved with its whole post (Post.swift). `file` is then its first photo or video.
    var post: String?
    /// The kind of a saved web page (Page.swift). `file` is then its first picture.
    var page: String?
    /// A file that stays where it is: its path. `file` is then an alias to it, which also finds it after it was moved or renamed.
    var linked: String?
    /// What is in a folder. The entries themselves know nothing of it, so moving any number of them writes one file. Some may be gone, or not
    /// here yet from another Mac: they're never cleaned up.
    var entries: [UUID]?
    /// Shown blurred. Only so that nobody reads along: everything can still be opened.
    var hidden: Bool?
    var isHidden: Bool { hidden == true }
    /// What the owner wrote about it.
    var note: String?
    /// Where it was when it was added with the keys.
    var from: From?
    /// A picture of the screen at that moment, beside Content/.
    var screenshot: String?
    /// Several things added at once. They're `entries`, as in a folder, but shown and opened as one; note, `from` and screenshot are of them all.
    var together: Bool?
    /// What was taken out of a page or post, step by step (Cut.swift). For a text only that something was: how it was is in Whole/.
    var cut: [[String]]?
    var isGroup: Bool { kind == .folder && together == true }
    /// One that the owner made.
    var isFolder: Bool { kind == .folder && together != true }

    struct From: Codable, Hashable {
        var app: String?, bundle: String?
        /// The title of its window, and what was open there: a web page or a document.
        var window: String?, address: String?
    }
    /// For menus, which can't be blurred.
    var shownTitle: String { isHidden ? "Hidden Folder" : title }

    /// In short, where a text came from: the site or the document.
    var origin: String? {
        guard kind != .link, let url = url.flatMap(URL.init(string:)) else { return nil }
        return url.isFileURL ? url.lastPathComponent : url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    var nsColor: NSColor {
        let c = (color ?? [0, 0, 0, 1]).map { CGFloat($0) }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
    }
}

/// A dropped thing, read off the pasteboard and ready to be written to disk.
enum Dropped {
    /// Someone else's file or folder: copied.
    case file(URL)
    /// The same, but it stays where it is, and only a link to it is saved.
    case linked(URL)
    /// A file another app just wrote for us: moved.
    case received(URL, source: String?)
    /// Raw data with no file behind it, most faithful representation first.
    case data([(type: String, data: Data)], title: String, source: String?)
    case link(URL, title: String?)
    case post(Post)
    case page(Page)
    /// `source`: what it describes, as an event in Calendar.
    case text(String, rich: FileWrapper?, source: String? = nil)
    case color(NSColor)

    var name: String {
        switch self {
        case .file(let url), .linked(let url), .received(let url, _): url.lastPathComponent
        case .data(_, let title, _): title
        case .link(let url, let title): title ?? url.absoluteString
        case .post(let post): post.headline
        case .page(let page): page.title
        case .text(let text, _, _): Dropped.firstLine(of: text) ?? "Text"
        case .color(let color): Dropped.hex(color)
        }
    }

    /// Of a page or post, only where it is.
    var link: Dropped? {
        switch self {
        case .post(let post): URL(string: post.url).map { .link($0, title: String(post.headline.prefix(200))) }
        case .page(let page): URL(string: page.url).map { .link($0, title: page.title) }
        default: nil
        }
    }

    static func firstLine(of text: String) -> String? {
        // Not all of it is looked at: it may be a whole book.
        let line = text.drop(while: \.isWhitespace).prefix(120).prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }

    static func hex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "Color" }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent]
            .map { Int(($0 * 255).rounded()).clamped(to: 0...255) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
