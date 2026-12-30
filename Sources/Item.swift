import AppKit
import UniformTypeIdentifiers

/// One saved thing. Lives on disk as Items/<id>/item.json, with whatever was dropped in Items/<id>/Content/.
struct Item: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case file, link, text, color }

    let id: UUID
    let created: Date
    let kind: Kind
    var title: String
    /// Main file inside Content/. Nil for links and colours, which fit in this record.
    var file: String?
    /// The link itself, or where a dragged file came from on the web.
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

    var nsColor: NSColor {
        let c = (color ?? [0, 0, 0, 1]).map { CGFloat($0) }
        return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: c[3])
    }
}

/// A dropped thing, read off the pasteboard and ready to be written to disk.
enum Dropped {
    /// Someone else's file or folder: copied.
    case file(URL)
    /// A file another app just wrote for us: moved.
    case received(URL, source: String?)
    /// Raw data with no file behind it, most faithful representation first.
    case data([(type: String, data: Data)], title: String, source: String?)
    case link(URL, title: String?)
    case post(Post)
    case page(Page)
    case text(String, rich: FileWrapper?)
    case color(NSColor)

    var name: String {
        switch self {
        case .file(let url), .received(let url, _): url.lastPathComponent
        case .data(_, let title, _): title
        case .link(let url, let title): title ?? url.absoluteString
        case .post(let post): post.headline
        case .page(let page): page.title
        case .text(let text, _): Dropped.firstLine(of: text) ?? "Text"
        case .color(let color): Dropped.hex(color)
        }
    }

    static func firstLine(of text: String) -> String? {
        text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
            .map { String($0.prefix(120)) }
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
