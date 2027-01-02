import AppKit

/// A web page as extension/page.js describes it: only what belongs to it. Saved as Content/page.json, its files beside it, and
/// Content/Page.html, which shows all of it in any browser without the network.
struct Page: Codable {
    enum Kind: String {
        case page, comic
        var name: String { self == .page ? "Web page" : "Comic" }
    }

    /// Text, or a part of the page like in HTML: only the kinds below are ever shown.
    struct Node: Codable {
        var text: String?
        var t = "", c: [Node]?
        /// A link's address; a picture's place in `media`, and its description.
        var h: String?, m: Int?, a: String?
        /// How it's shown: one of `styles`.
        var s: String?
        /// Miniatures.
        var direct: Bool?, items: [Leaf]?
        /// Pages with the rest of them, until they have been read.
        var more: [String]?
        /// The number of this part of the page, the same as `data-gist` in its own look.
        var k: Int?

        private enum Key: CodingKey { case t, c, h, m, a, s, direct, items, more, k }
        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) { self.text = text; return }
            let box = try decoder.container(keyedBy: Key.self)
            t = try box.decode(String.self, forKey: .t)
            c = try box.decodeIfPresent([Node].self, forKey: .c)
            h = try box.decodeIfPresent(String.self, forKey: .h)
            m = try box.decodeIfPresent(Int.self, forKey: .m)
            a = try box.decodeIfPresent(String.self, forKey: .a)
            s = try box.decodeIfPresent(String.self, forKey: .s)
            direct = try box.decodeIfPresent(Bool.self, forKey: .direct)
            items = try box.decodeIfPresent([Leaf].self, forKey: .items)
            more = try box.decodeIfPresent([String].self, forKey: .more)
            k = try box.decodeIfPresent(Int.self, forKey: .k)
        }
        func encode(to encoder: Encoder) throws {
            if let text {
                var box = encoder.singleValueContainer()
                return try box.encode(text)
            }
            var box = encoder.container(keyedBy: Key.self)
            try box.encode(t, forKey: .t)
            try box.encodeIfPresent(c, forKey: .c)
            try box.encodeIfPresent(h, forKey: .h)
            try box.encodeIfPresent(m, forKey: .m)
            try box.encodeIfPresent(a, forKey: .a)
            try box.encodeIfPresent(s, forKey: .s)
            try box.encodeIfPresent(direct, forKey: .direct)
            try box.encodeIfPresent(items, forKey: .items)
            try box.encodeIfPresent(more, forKey: .more)
            try box.encodeIfPresent(k, forKey: .k)
        }
    }
    /// One page of a comic: its miniature, and the address behind it, which is the picture itself (`direct`) or a page with it.
    struct Leaf: Codable {
        var page: String
        var small: String?
        var picture: Post.Media?, miniature: Post.Media?
    }

    var url: String, title: String, site: String
    var author: String?
    /// Milliseconds since 1970.
    var published: Double?
    /// The picture the site gives for itself.
    var picture: String?
    var language: String?
    var rightToLeft: Bool?, titleInside: Bool?
    var content: [Node]
    var media: [Post.Media]
    /// Pictures the browser hadn't loaded, so that nothing is known about them.
    var unread: Int?
    /// The comments below it that came along, and how many there are on the site.
    var replies: Replies?
    struct Replies: Codable { var count: Int, all: Int? }
    /// Its own look, until it's saved; then only how wide it was.
    var original: Original?, originalWidth: Double?

    static let mostLeaves = 2000
    static let fileName = "page.json", shown = "Page.html"

    // MARK: What is in it

    var leaves: [Leaf] {
        get { Self.gallery(in: content)?.items ?? [] }
        set { _ = Self.change(&content) { $0.items = newValue } }
    }
    var more: [String] {
        get { Self.gallery(in: content)?.more ?? [] }
        set { _ = Self.change(&content) { $0.more = newValue.isEmpty ? nil : newValue } }
    }
    var isDirect: Bool { Self.gallery(in: content)?.direct == true }
    private static func gallery(in nodes: [Node]) -> Node? {
        for node in nodes {
            if node.t == "gallery" { return node }
            if let found = node.c.flatMap(gallery) { return found }
        }
        return nil
    }
    private static func change(_ nodes: inout [Node], _ body: (inout Node) -> Void) -> Bool {
        for index in nodes.indices {
            if nodes[index].t == "gallery" { body(&nodes[index]); return true }
            if var inner = nodes[index].c, change(&inner, body) { nodes[index].c = inner; return true }
        }
        return false
    }

    /// Several pictures and hardly a word: a chapter with all its pages below each other.
    private var isStrip: Bool {
        let photos = media.filter { $0.kind == .photo }.count
        return photos >= 4 && plainText.count < 150 * photos
    }
    var kind: Kind { !leaves.isEmpty || isStrip ? .comic : .page }
    /// For its tile.
    var cover: String? { leaves.lazy.compactMap { $0.picture?.file ?? $0.miniature?.file }.first ?? media.lazy.filter { $0.kind == .photo }.compactMap(\.file).first }
    var preview: URL? {
        [leaves.first?.small, media.first { $0.kind == .photo }.map { $0.still ?? $0.url }, picture].lazy.compactMap { $0 }.compactMap(URL.init).first(where: Downloads.isPublic)
    }
    var missing: Int { more.count + media.filter { $0.file == nil }.count + leaves.filter { $0.picture?.file == nil }.count }

    private static let blocks: Set = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "pre", "tr", "figure", "figcaption", "br", "dt", "dd"]
    /// Its words, to read and search without this app.
    var plainText: String {
        func read(_ nodes: [Node]) -> String {
            nodes.map { node in
                if let text = node.text { return text }
                let inside = read(node.c ?? [])
                return Self.blocks.contains(node.t) ? "\n\(inside)\n" : node.t == "td" || node.t == "th" ? "\(inside)\t" : inside
            }.joined()
        }
        return read(content).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: Showing it

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    private static func link(_ address: String?) -> String? {
        guard let address, let scheme = URL(string: address)?.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return escape(address)
    }
    private static let shownKinds: Set = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote", "pre", "code", "em", "strong", "table", "thead", "tbody",
                                          "tr", "td", "th", "figure", "figcaption", "sub", "sup", "dl", "dt", "dd", "span"]
    /// Someone with a picture, their name, small print, a box, a button.
    private static let styles: Set = ["person", "name", "small", "box", "button"]

    private static func tag(_ media: Post.Media, _ description: String? = nil) -> String {
        guard let file = media.file else {
            let what = [Post.Media.Kind.photo: "picture", .video: "video", .audio: "sound"][media.kind]!
            return "<span class=\"missing\">This \(what) couldn’t be downloaded. \(escape(media.problem ?? "")) \(link(media.url).map { "<a href=\"\($0)\">See it on the site</a>" } ?? "")</span>"
        }
        let size = media.width.flatMap { w in media.height.map { " width=\"\(Int(w))\" height=\"\(Int($0))\"" } } ?? "", source = escape(file)
        return switch media.kind {
        case .photo: "<img src=\"\(source)\"\(size) alt=\"\(escape(description ?? ""))\" loading=\"lazy\">"
        case .video: "<video src=\"\(source)\"\(size) controls preload=\"metadata\"></video>"
        case .audio: "<audio src=\"\(source)\" controls preload=\"metadata\"></audio>"
        }
    }

    /// Made only of the kinds of parts above, so nothing in it can run or load anything.
    var html: String {
        let leaves = leaves
        func show(_ nodes: [Node]) -> String {
            nodes.map { node -> String in
                if let text = node.text { return Self.escape(text) }
                let inside = show(node.c ?? [])
                switch node.t {
                case "br", "hr": return "<\(node.t)>"
                case "a": return Self.link(node.h).map { "<a href=\"\($0)\">\(inside)</a>" } ?? inside
                case "media": return node.m.flatMap { media.indices.contains($0) ? Self.tag(media[$0], node.a) : nil } ?? ""
                case "gallery":
                    return "<nav class=\"miniatures\">" + leaves.enumerated().map { index, leaf in
                        let small = leaf.miniature?.file != nil ? leaf.miniature : leaf.picture?.file != nil ? leaf.picture : nil
                        return "<a href=\"#page\(index + 1)\">\(small.map { Self.tag($0, "Page \(index + 1)") } ?? "<b>\(index + 1)</b>")</a>"
                    }.joined() + "</nav>"
                default:
                    let style = node.s.flatMap { Self.styles.contains($0) ? " class=\"\($0)\"" : nil } ?? ""
                    return Self.shownKinds.contains(node.t) ? "<\(node.t)\(style)>\(inside)</\(node.t)>" : inside
                }
            }.joined()
        }
        // A click on a page goes to the next one.
        let pages = leaves.isEmpty ? "" : "<section class=\"pages\">" + leaves.enumerated().map { index, leaf in
            guard let picture = leaf.picture, picture.file != nil else {
                return "<div id=\"page\(index + 1)\">\(Self.tag(Post.Media(kind: .photo, url: leaf.page, problem: "Page \(index + 1). \(leaf.picture?.problem ?? "")")))</div>"
            }
            return "<a id=\"page\(index + 1)\" href=\"#\(index + 1 < leaves.count ? "page\(index + 2)" : "top")\">\(Self.tag(picture, "Page \(index + 1)"))</a>"
        }.joined() + "</section>"
        let date = published.map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .long, time: .omitted) }
        let facts = [Self.link(url).map { "<a href=\"\($0)\">\(Self.escape(site))</a>" }, author.map(Self.escape), date.map(Self.escape)].compactMap { $0 }.joined(separator: " · ")
        let isFilm = content.contains { $0.s == "person" }   // who made it and when is in it already
        let rest = more.isEmpty ? "" : "<p class=\"missing\">\(more.count) further pages of miniatures couldn’t be read, so some of this comic is missing. Try Again, or save those pages by themselves.</p>"
        let lost = (unread ?? 0) > 0 ? "<p class=\"missing\">\(unread!) pictures weren’t loaded in the browser when this was saved. To have them, scroll to the end of the page there and save it again.</p>" : ""
        return """
        <!DOCTYPE html>
        <html lang="\(Self.escape(language ?? ""))"\(rightToLeft == true ? " dir=\"rtl\"" : "")>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(Self.escape(title))</title>
        <style>
        \(Self.style)
        </style>
        </head>
        <body class="\(isStrip && leaves.isEmpty ? "strip" : "")" id="top">
        <header>\(titleInside == true ? "" : "<h1>\(Self.escape(title))</h1>")\(isFilm ? "" : "<p class=\"facts\">\(facts)</p>")</header>
        <main>\(show(content))</main>
        \(rest)\(lost)\(pages)
        </body>
        </html>

        """
    }
    private static let style = """
    :root { color-scheme: light dark; }
    body { font: 17px/1.55 -apple-system, system-ui, sans-serif; max-width: 700px; margin: 0 auto; padding: 24px 20px 60px; overflow-wrap: break-word; }
    h1, h2, h3, h4 { line-height: 1.25; } h1 { font-size: 1.8em; margin: .4em 0; }
    div { margin: .5em 0; } a { color: light-dark(#0066cc, #5eaaff); text-decoration: none; } a:hover { text-decoration: underline; }
    img, video { max-width: 100%; height: auto; border-radius: 8px; } audio { width: 100%; }
    hr { border: 0; border-top: 1px solid color-mix(in srgb, CanvasText 15%, Canvas); margin: 1.5em 0; }
    .person { display: flex; gap: 12px; align-items: flex-start; margin: 18px 0; } .person > img { width: 40px; height: 40px; border-radius: 50%; flex: none; }
    .name { flex: 1; min-width: 0; margin: 0; line-height: 1.4; } .name p { margin: .25em 0; } .name strong a { color: inherit; }
    .small { color: GrayText; font-size: .82em; margin: 0; }
    .button a { display: block; padding: 7px 16px; border-radius: 99px; font-size: .88em; font-weight: 600; color: Canvas; background: CanvasText; white-space: nowrap; } .button { margin: 0; align-self: center; }
    .box { padding: 12px 16px; border-radius: 12px; background: color-mix(in srgb, CanvasText 6%, Canvas); font-size: .92em; } .box p { margin: .7em 0; } .box p:first-child { margin-top: 0; } .box p:last-child { margin-bottom: 0; }
    figure { margin: 1.2em 0; } figcaption, .facts, .missing { color: GrayText; font-size: .88em; }
    .missing { display: block; padding: 14px; border: 1px solid; border-radius: 8px; }
    pre { overflow-x: auto; padding: 12px; background: color-mix(in srgb, CanvasText 7%, Canvas); border-radius: 8px; } pre, code { font: .88em ui-monospace, monospace; }
    blockquote { margin-inline: 0; padding-inline-start: 16px; border-inline-start: 3px solid GrayText; }
    table { display: block; overflow-x: auto; border-collapse: collapse; } td, th { border: 1px solid color-mix(in srgb, CanvasText 20%, Canvas); padding: 5px 9px; text-align: start; vertical-align: top; }
    .strip main div, .strip main figure { margin: 0; } .strip main img { display: block; margin: 0 auto; border-radius: 0; }
    .miniatures { display: grid; grid-template-columns: repeat(auto-fill, minmax(130px, 1fr)); gap: 12px; margin: 1.2em 0; align-items: center; justify-items: center; }
    .miniatures b { display: block; padding: 40px 0; }
    .pages > * { display: block; margin: 0 0 14px; scroll-margin-top: 8px; } .pages img { display: block; margin: 0 auto; border-radius: 0; }
    """

    /// Inline kinds: words of one line.
    static let inline: Set = ["a", "strong", "em", "code", "sub", "sup", "span", "br"]
    /// How words between other parts are called: by how they begin.
    static func start(_ text: String) -> String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)) }
}

// MARK: Reading it from a drag

extension Page {
    init?(_ item: NSPasteboardItem) {
        guard let data = item.data(forType: Post.pasteboardType), let json = Post.customData(data)["application/x-gist-page"],
              let page = try? JSONDecoder().decode(Page.self, from: Data(json.utf8)), let checked = page.checked() else { return nil }
        self = checked
    }

    /// Any web page can make such a drag: nothing in it may name files, and only public addresses are asked for anything.
    private func checked() -> Page? {
        guard URL(string: url).map(Downloads.isPublic) == true, !content.isEmpty || original != nil else { return nil }
        func clean(_ media: Post.Media) -> Post.Media { Post.Media(kind: media.kind, url: media.url, still: media.still, width: media.width, height: media.height) }
        var page = self
        page.title = String(Dropped.firstLine(of: title) ?? site)
        page.site = String(site.prefix(100))
        page.media = media.prefix(1000).map(clean)
        page.leaves = leaves.prefix(Self.mostLeaves).map { Leaf(page: $0.page, small: $0.small) }
        page.originalWidth = nil
        if let look = original, look.html.utf8.count > 12_000_000 || look.files.count > 2000 { page.original = nil }
        page.more = Array(more.filter { URL(string: $0)?.host() == URL(string: url)?.host() }.prefix(200))
        return page
    }
}
