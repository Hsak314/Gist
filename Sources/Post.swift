import AppKit

/// A post from X or Reddit, as extension/post.js puts it into a drag. Saved as Content/post.json beside its media.
struct Post: Codable, Hashable {
    enum Site: String, Codable { case x, reddit }

    struct Author: Codable, Hashable {
        var name: String, handle: String
        var picture: String?
        var file: String?
        /// Their page on X or Reddit; a subreddit's too.
        var page: URL? {
            if handle.wholeMatch(of: #/@\w{1,15}/#) != nil { return URL(string: "https://x.com/\(handle.dropFirst())") }
            return Post.reddit(name)
        }
    }
    struct Media: Codable, Hashable {
        enum Kind: String, Codable { case photo, video, audio }
        var kind: Kind
        var url: String
        /// A still picture of a video, on the web.
        var still: String?
        /// Its name in Content/. Nil if it couldn't be downloaded.
        var file: String?
        var width: Double?, height: Double?
        /// Why it couldn't be downloaded.
        var problem: String?
    }
    struct Entry: Codable, Hashable {
        var author: Author
        var text: String
        /// Milliseconds since 1970.
        var created: Double?
        var likes: Int?
        var media: [Media]
        var reposts: Int?, replyCount: Int?, views: Int?
        /// Without X's hidden link to the post's own picture, which posts saved before 2026-12-31 can end with.
        var shownText: String { text.replacing(#/(\s*https://t\.co/\w+)+\s*$/#, with: "") }
        /// The post or reply itself on the web.
        var url: String?
    }

    var site: Site
    var url: String
    var title: String?
    /// The subreddit.
    var place: String?
    var main: Entry
    var reposts: Int?
    var replyCount: Int?
    var quote: Entry?
    var replies: [Entry]
    /// The post in X's own look, while it's on its way to `Original.html`. After that, how wide it was.
    var original: Original?, originalWidth: Double?

    /// The post, the one it quotes, and the answers.
    var entries: [Entry] { [main] + (quote.map { [$0] } ?? []) + replies }
    /// To read without this app.
    var plainText: String {
        func part(_ entry: Entry) -> String {
            let who = [entry.author.name, entry.author.handle].filter { !$0.isEmpty }.joined(separator: " ")
            let when = entry.created.map { Date(timeIntervalSince1970: $0 / 1000).formatted(.iso8601.year().month().day()) }
            let counts = [("likes", entry.likes), ("reposts", entry.reposts), ("replies", entry.replyCount), ("views", entry.views)].compactMap { name, n in n.map { "\($0) \(name)" } }.joined(separator: ", ")
            return [([who] + (when.map { [$0] } ?? [])).joined(separator: ", "), entry.shownText, entry.media.compactMap(\.file).joined(separator: ", "), counts].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        var parts = [[place, title, url].compactMap { $0 }.joined(separator: "\n"), part(main)]
        if let quote { parts.append("Quoted: " + part(quote)) }
        return (parts + replies.map(part)).joined(separator: "\n\n") + "\n"
    }

    static let mostReplies = 2000
    static let fileName = "post.json"
    /// The page of `r/…` or `u/…`.
    static func reddit(_ name: String) -> URL? {
        guard let parts = name.wholeMatch(of: #/(r|u|user)/([\w-]{1,40})/#) else { return nil }
        return URL(string: "https://www.reddit.com/\(parts.1 == "r" ? "r" : "user")/\(parts.2)")
    }
    /// Pictures that show what is coming, before it is here.
    var preview: URL? {
        ([main] + (quote.map { [$0] } ?? [])).flatMap(\.media).lazy.compactMap { $0.kind == .photo ? $0.url : $0.still }.first
            .flatMap { URL(string: $0.replacing("name=orig", with: "name=small")) }
    }
    var headline: String { title ?? Dropped.firstLine(of: main.text) ?? "Post by \(main.author.name)" }
}

// MARK: Links

extension Post {
    /// Web addresses, and the names and hashtags that are links on the site too.
    static func linked(_ text: String, _ site: Site) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text), all = NSRange(location: 0, length: string.length)
        let names = try? NSRegularExpression(pattern: site == .x ? "(?<![\\w@/.])[@#]\\w+" : "(?<![\\w/.])/?[ru]/[\\w-]+")
        for match in names?.matches(in: text, range: all) ?? [] {
            let name = (text as NSString).substring(with: match.range)
            let url = switch name.first {
            case "@": URL(string: "https://x.com/\(name.dropFirst())")
            case "#": URL(string: "https://x.com/hashtag")?.appending(path: String(name.dropFirst()))
            default: reddit(String(name.trimmingPrefix("/")))
            }
            if let url { string.addAttribute(.link, value: url, range: match.range) }
        }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: text, range: all) ?? [] {
            if let url = match.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { string.addAttribute(.link, value: url, range: match.range) }
        }
        return string
    }
}

// MARK: Reading it from a drag

extension Post {
    /// Where Chromium browsers put what a page adds to a drag.
    static let pasteboardType = NSPasteboard.PasteboardType("org.chromium.web-custom-data")
    private static let webType = "application/x-gist-post"

    init?(_ item: NSPasteboardItem) {
        guard let data = item.data(forType: Self.pasteboardType), let json = Self.customData(data)[Self.webType],
              let post = try? JSONDecoder().decode(Post.self, from: Data(json.utf8)), let checked = post.checked() else { return nil }
        self = checked
    }

    /// Any web page can make such a drag. So: only posts of these sites, and only files from where they keep theirs.
    private func checked() -> Post? {
        let home = site == .x ? "x.com" : "www.reddit.com"
        guard Self.host(url) == home else { return nil }
        func clean(_ entry: Entry) -> Entry {
            var entry = entry
            entry.text = String(entry.text.prefix(50_000))
            entry.author.file = nil
            if let picture = entry.author.picture, Self.host(picture) != "pbs.twimg.com" { entry.author.picture = nil }
            entry.media = entry.media.filter { Self.host($0.url).map(Self.mediaHosts.contains) == true }.prefix(40).map { media in
                Media(kind: media.kind, url: media.url, still: media.still.flatMap { Self.host($0).map(Self.stillHosts.contains) == true ? $0 : nil })
            }
            if let url = entry.url, Self.host(url) != home { entry.url = nil }
            return entry
        }
        var post = self
        post.main = clean(main)
        post.quote = quote.map(clean)
        post.replies = replies.prefix(Self.mostReplies).map(clean)
        post.originalWidth = nil
        if let look = original, look.html.utf8.count > 12_000_000 || look.files.count > 2000 { post.original = nil }
        return post
    }

    private static let mediaHosts: Set = ["pbs.twimg.com", "video.twimg.com", "i.redd.it", "external-preview.redd.it", "packaged-media.redd.it",
                                          "v.redd.it", "www.redgifs.com"]
    private static let stillHosts: Set = ["pbs.twimg.com", "i.redd.it", "preview.redd.it", "external-preview.redd.it"]
    private static func host(_ string: String) -> String? {
        URL(string: string).flatMap { $0.scheme == "https" ? $0.host()?.lowercased() : nil }
    }

    static func customData(_ pairs: [(type: String, value: String)]) -> Data {
        func number(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }
        func string(_ text: String) -> Data {
            let units = Array(text.utf16)
            let bytes = units.reduce(into: Data()) { data, unit in withUnsafeBytes(of: unit.littleEndian) { data.append(contentsOf: $0) } }
            return number(units.count) + bytes + Data(count: units.count % 2 * 2)
        }
        let data = pairs.reduce(number(pairs.count)) { $0 + string($1.type) + string($1.value) }
        return number(data.count) + data
    }
    /// Chromium's own format: the size, the number of pairs, then type and value as lengths and UTF-16, padded to 4 bytes.
    static func customData(_ data: Data) -> [String: String] {
        let bytes = [UInt8](data)
        var at = 4
        func number() -> Int? {
            guard at + 4 <= bytes.count else { return nil }
            defer { at += 4 }
            return (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        func string() -> String? {
            guard let length = number(), length <= (bytes.count - at) / 2 else { return nil }
            defer { at += (length * 2 + 3) / 4 * 4 }
            return String(decoding: (0..<length).map { UInt16(bytes[at + $0 * 2]) | UInt16(bytes[at + $0 * 2 + 1]) << 8 }, as: UTF16.self)
        }
        var pairs: [String: String] = [:]
        guard let count = number() else { return [:] }
        for _ in 0..<min(count, 100) {
            guard let type = string(), let value = string() else { break }
            pairs[type] = value
        }
        return pairs
    }
}
