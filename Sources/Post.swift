import AppKit

/// A post from X or Reddit, as extension/post.js puts it into a drag. Saved as Content/post.json beside its media.
struct Post: Codable, Hashable {
    enum Site: String, Codable { case x, reddit }

    struct Author: Codable, Hashable {
        var name: String, handle: String
        var picture: String?
        var file: String?
    }
    struct Media: Codable, Hashable {
        enum Kind: String, Codable { case photo, video }
        var kind: Kind
        var url: String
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

    static let mostReplies = 20
    static let fileName = "post.json"
    var headline: String { title ?? Dropped.firstLine(of: main.text) ?? "Post by \(main.author.name)" }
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
        guard let host = Self.host(url), site == .x ? host == "x.com" : host == "www.reddit.com" else { return nil }
        func clean(_ entry: Entry) -> Entry {
            var entry = entry
            entry.text = String(entry.text.prefix(50_000))
            entry.author.file = nil
            if let picture = entry.author.picture, Self.host(picture) != "pbs.twimg.com" { entry.author.picture = nil }
            entry.media = entry.media.filter { Self.host($0.url).map(Self.mediaHosts.contains) == true }.prefix(40).map { Media(kind: $0.kind, url: $0.url) }
            return entry
        }
        var post = self
        post.main = clean(main)
        post.quote = quote.map(clean)
        post.replies = replies.prefix(Self.mostReplies).map(clean)
        return post
    }

    private static let mediaHosts: Set = ["pbs.twimg.com", "video.twimg.com", "i.redd.it", "external-preview.redd.it", "packaged-media.redd.it",
                                          "v.redd.it", "www.redgifs.com"]
    private static func host(_ string: String) -> String? {
        URL(string: string).flatMap { $0.scheme == "https" ? $0.host()?.lowercased() : nil }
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
