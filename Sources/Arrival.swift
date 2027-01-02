import AppKit
import UniformTypeIdentifiers

/// Something hovering over the window or being saved: what its tile can already show.
struct Arrival {
    var item: Item
    /// Where it is now.
    var file: URL?
    var image: NSImage?
    /// It's a post.
    var post: PostFace?
    /// A picture of it on the web.
    var web: URL?
    /// Nil while it only hovers.
    var progress: Progress?
}

extension Dropped {
    func arrival(_ id: UUID = UUID(), _ created: Date = Date()) -> Arrival {
        func item(_ kind: Item.Kind, _ title: String) -> Item { Item(id: id, created: created, kind: kind, title: title) }
        switch self {
        case .file(let url), .received(let url, _):
            return Arrival(item: item(.file, url.lastPathComponent), file: url)
        case .linked(let url):
            var link = item(.file, url.lastPathComponent)
            link.linked = url.path
            return Arrival(item: link, file: url)
        case .data(let representations, let title, _):
            return Arrival(item: item(.file, title), image: representations.first.flatMap { NSImage(data: $0.data) })
        case .link(let url, let title):
            var link = item(.link, title ?? url.host() ?? url.absoluteString)
            link.url = url.absoluteString
            return Arrival(item: link)
        case .post(let post):
            var link = item(.link, String(post.headline.prefix(200)))
            link.url = post.url
            link.post = post.site.rawValue
            link.snippet = String(post.main.text.prefix(600))
            return Arrival(item: link, post: PostFace(post), web: post.preview)
        case .page(let page):
            var link = item(.link, page.title)
            link.url = page.url
            link.page = page.kind.rawValue
            link.snippet = String(page.plainText.prefix(600))
            return Arrival(item: link, web: page.preview)
        case .text(let text, _, let source):
            var words = item(.text, name)
            words.url = source
            words.snippet = String(text.prefix(600))
            return Arrival(item: words)
        case .color(let color):
            var paint = item(.color, name)
            if let c = color.usingColorSpace(.sRGB) { paint.color = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map(Double.init) }
            return Arrival(item: paint)
        }
    }
}

extension DropReader {
    var arrivals: [Arrival] {
        let now = Date()   // the last one first, as when they're saved
        return ready.enumerated().map { $1.arrival(UUID(), now.addingTimeInterval(Double($0) / 1000)) } + promises.map { promise in   // the file doesn't exist yet
            let type = promise.receiver.fileTypes.first.flatMap { UTType($0) ?? UTType(filenameExtension: $0) } ?? .data
            let title = type.localizedDescription.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "File"
            return Arrival(item: Item(id: UUID(), created: now, kind: .file, title: title), image: NSWorkspace.shared.icon(for: type))
        }
    }
}

/// The still pictures of posts that are on their way. No cookies, nothing kept.
enum Stills {
    static var session = URLSession(configuration: .ephemeral)
    private static let kept: NSCache<NSURL, Picture> = { let cache = NSCache<NSURL, Picture>(); cache.countLimit = 20; return cache }()

    /// Answers on the main thread, at once if it has it.
    static func get(_ url: URL, then: @escaping (Picture) -> Void) {
        if let picture = kept.object(forKey: url as NSURL) { return then(picture) }
        session.dataTask(with: url) { data, _, _ in
            guard let image = data.flatMap(NSImage.init(data:))?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let picture = Picture(image: image)
            DispatchQueue.main.async { kept.setObject(picture, forKey: url as NSURL); then(picture) }
        }.resume()
    }
}
