import Foundation

/// The page in its own look: its parts and its style sheets, as extension/page.js took them. Saved as Content/Original.html, with its fonts
/// and pictures beside it. Nothing in it can run, and it asks for nothing, in any browser: its first lines forbid both.
struct Original: Codable {
    /// An address, or what is written in it.
    struct Sheet: Codable { var url: String?, css: String? }
    struct Font: Codable { var family: String, weight: String, style: String, range: String }
    var html: String
    /// What <html> and <body> say about themselves: name and value.
    var root: [[String]], body: [[String]]
    var sheets: [Sheet]
    /// Those of parts with style sheets of their own.
    var shadows: [[Sheet]]
    /// Addresses of pictures. `gist:3` in `html` is the fourth.
    var files: [String]
    /// Files with many icons, for `gist-use:0#name;`.
    var sprites: [String]
    /// Those in use.
    var fonts: [Font]
    /// What the browser had loaded: style sheets name many fonts and pictures that no one needs.
    var loaded: [String]
    /// How wide the page was, in points.
    var width: Double
    var quirks: Bool?

    static let fileName = "Original.html", folder = "Original"

    // MARK: Putting it together

    typealias Fetch = (URL) async -> String?
    /// `file`: downloads it and answers with its place in the folder. `text`: a style sheet.
    func dressed(title: String, at page: String, file: @escaping Fetch, text: @escaping Fetch) async -> String {
        let home = URL(string: page), known = Set(loaded), listsAll = loaded.count < 240   // browsers stop noting at 250
        let places = Places(file)
<<<<<<< HEAD
=======
        let inUse = fonts.map { Face($0) }
>>>>>>> posts
        var names: [String] = []
        await places.get(files.prefix(400).compactMap(URL.init))
        for address in files.prefix(400) { names.append(await places.place(address) ?? Self.nothing) }

        func css(_ sheet: Sheet, _ depth: Int = 0) async -> String {
            var base = home, written = sheet.css ?? ""
            if let url = sheet.url.flatMap({ URL(string: $0) }) { base = url; written = await text(url) ?? "" }
            guard written.utf8.count < 8_000_000 else { return "" }
            var inside: [String: String] = [:]
            for found in Self.matches(Self.imports, written) where depth < 3 {
                if let url = URL(string: found[1], relativeTo: base)?.absoluteURL, inside[found[0]] == nil {
                    let when = found[2].trimmingCharacters(in: .whitespaces), more = await css(Sheet(url: url.absoluteString), depth + 1)
                    inside[found[0]] = when.isEmpty || when.contains("layer") || when.contains("supports") ? more : "@media \(when) {\n\(more)\n}"
                }
            }
            func address(_ found: [String]) -> String { [found[1], found[2], found[3]].first { !$0.isEmpty }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            // The fonts in use, and of the pictures those the browser loaded, where it says so.
<<<<<<< HEAD
            let faces = Self.matches(Self.face, written).filter { found in fonts.contains { Self.is($0, found[1]) } }.compactMap { Self.matches(Self.urls, $0[1]).map(address) }
            let useful = Set(faces.compactMap { list in list.first { $0.contains("woff2") } ?? list.first { !$0.hasPrefix("data:") } })
=======
            let faces = Self.matches(Self.face, written).filter { found in inUse.contains(where: Face(found[1]).is) }.compactMap { Self.matches(Self.urls, $0[1]).map(address) }
            let useful = Set(faces.compactMap { list in
                let formats = ["woff2", "woff", "otf", "ttf"].lazy.compactMap { kind in list.first { !$0.hasPrefix("data:") && $0.lowercased().contains(".\(kind)") } }
                return formats.first ?? list.first { !$0.hasPrefix("data:") && !$0.lowercased().contains(".eot") }
            })
>>>>>>> posts
            let isOwn = base?.host() == home?.host()
            let wanted = Self.matches(Self.urls, Self.replace(Self.face, written) { _ in "" }).map(address).filter { !$0.hasPrefix("data:") && !$0.hasPrefix("#") && !$0.hasPrefix("gist:") }
                .compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }.filter { known.contains($0.absoluteString) || !listsAll || !isOwn }
                .prefix(120) + useful.compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }
            await places.get(Array(wanted))
            var local: [String: String] = [:]
            for url in wanted { local[url.absoluteString] = await places.place(url.absoluteString) }
            return Self.replace(Self.either, written) { found in
                if found[0].lowercased().hasPrefix("@import") { return inside[found[0]] ?? "" }
                let one = Self.matches(Self.urls, found[0]).first.map(address) ?? ""
                if one.hasPrefix("data:") || one.hasPrefix("#") || one.hasPrefix("gist:") { return found[0] }
                return "url(\"\(URL(string: one, relativeTo: base).flatMap { local[$0.absoluteString] } ?? Self.nothing)\")"
            }
        }
        func all(_ sheets: [Sheet]) async -> [String] {
            var list: [String] = []
            for sheet in sheets.prefix(300) { list.append(await css(sheet).replacingOccurrences(of: "</", with: "<\\/")) }
            return list
        }
        let styles = await all(sheets)
        var inner: [String] = []
        for one in shadows.prefix(2000) { inner.append(await all(one).joined(separator: "\n")) }

        var drawings: [String] = []
        for one in sprites.prefix(20) { if let url = URL(string: one) { drawings.append(await text(url) ?? "") } else { drawings.append("") } }
        let safe = Self.replace(Self.never, html) { "<\($0[1])x-\($0[2])" }
        let drawn = Self.replace(Self.uses, safe) { found in
            guard let n = Int(found[1]), drawings.indices.contains(n), let id = found[2].removingPercentEncoding else { return "" }
            return Self.replace(Self.never, Self.icon(id, in: drawings[n])) { "<\($0[1])x-\($0[2])" }
        }
        let parts = Self.replace(Self.marks, drawn) { found in
            if let n = Int(found[2]) { return found[1].isEmpty ? (names.indices.contains(n) ? names[n] : Self.nothing) : inner.indices.contains(n) ? inner[n] : "" }
            return ""
        }
        func attributes(_ list: [[String]]) -> String {
            list.filter { $0.count == 2 && $0[0].wholeMatch(of: #/[A-Za-z][\w:.\-]*/#) != nil && !$0[0].lowercased().hasPrefix("on") }
                .map { " \($0[0])=\"\(Page.escape(Self.replace(Self.marks, $0[1]) { found in Int(found[2]).flatMap { names.indices.contains($0) ? names[$0] : nil } ?? Self.nothing }))\"" }.joined()
        }
        return """
        \(quirks == true ? "" : "<!DOCTYPE html>")
        <html\(attributes(root))>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src file: data:; font-src file: data:; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(Page.escape(title))</title>
        \(styles.map { "<style>\n\($0)\n</style>" }.joined(separator: "\n"))
        <style>html, body { overflow: visible !important; }</style>
        </head>
        <body\(attributes(body))>\(parts)</body>
        </html>

        """
    }

<<<<<<< HEAD
    /// Whether a style sheet's @font-face is this font.
    private static func `is`(_ font: Font, _ face: String) -> Bool {
        func fact(_ name: String) -> String? { matches(facts, face).last { $0[1].lowercased() == name }.map { $0[2].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } }
        func bare(_ text: String) -> String { text.filter { !"\"' ".contains($0) }.lowercased() }
        func weight(_ text: String) -> String { text == "normal" ? "400" : text == "bold" ? "700" : text }
        func first(_ range: String) -> Int? { range.lowercased().split(separator: "+").dropFirst().first.flatMap { Int($0.prefix(while: \.isHexDigit), radix: 16) } }
        guard let family = fact("font-family"), bare(family) == bare(font.family), weight(fact("font-weight") ?? "400") == weight(font.weight),
              (fact("font-style") ?? "normal") == font.style else { return false }
        return fact("unicode-range").map { first($0) == first(font.range) } ?? true
=======
    /// What tells fonts apart, of one in use or of a style sheet's @font-face. Read once each: some pages describe hundreds, with the fonts written in them.
    private struct Face {
        var family: String?, weight: String, style: String, range: String?
        init(_ font: Font) { family = Self.bare(font.family); weight = Self.weight(font.weight); style = font.style; range = font.range }
        init(_ face: String) {
            var facts: [String: String] = [:]
            for found in Original.matches(Original.facts, Original.replace(Original.urls, face) { _ in "" }) {
                facts[found[1].lowercased()] = found[2].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            family = facts["font-family"].map(Self.bare); weight = Self.weight(facts["font-weight"] ?? "400"); style = facts["font-style"] ?? "normal"; range = facts["unicode-range"]
        }
        func `is`(_ other: Face) -> Bool {
            family != nil && family == other.family && weight == other.weight && style == other.style && (range == nil || other.range == nil || Self.first(range!) == Self.first(other.range!))
        }
        /// Names can be written with signs left out: `Source Sans\\ 3`, `\\36 `.
        private static func bare(_ text: String) -> String {
            let plain = text.replacing(#/\\([0-9a-fA-F]{1,6})\s?/#) { UInt32($0.1, radix: 16).flatMap(Unicode.Scalar.init).map(String.init) ?? "" }
            return plain.filter { !"\"' \\".contains($0) }.lowercased()
        }
        private static func weight(_ text: String) -> String { text == "normal" ? "400" : text == "bold" ? "700" : text }
        private static func first(_ range: String) -> Int? { range.lowercased().split(separator: "+").dropFirst().first.flatMap { Int($0.replacing("?", with: "0").prefix(while: \.isHexDigit), radix: 16) } }
>>>>>>> posts
    }
    /// One icon out of a file with many, as a drawing of its own.
    static func icon(_ id: String, in file: String) -> String {
        let name = NSRegularExpression.escapedPattern(for: id)
        guard let pattern = try? NSRegularExpression(pattern: "<(symbol|svg|g|path)\\b([^>]*?\\sid=[\"']\(name)[\"'][^>]*?)(?:/>|>(.*?)</\\1>)", options: .dotMatchesLineSeparators),
              let found = matches(pattern, file).first else { return "" }
        if found[1] == "g" || found[1] == "path" { return found[0] }
        return "<svg\(found[2])>\(found[3])</svg>"
    }

    private static let nothing = "data:,"
    /// Each file once, whoever needs it.
    private actor Places {
        private let fetch: Fetch
        private var known: [String: String?] = [:]
        init(_ fetch: @escaping Fetch) { self.fetch = fetch }
        func place(_ address: String) -> String? { known[address] ?? nil }
        func get(_ urls: [URL]) async {
            let new = Set(urls.filter { known[$0.absoluteString] == nil })
            await withTaskGroup(of: (String, String?).self) { group in
                for url in new { group.addTask { [fetch] in (url.absoluteString, await fetch(url)) } }
                for await (address, place) in group { known[address] = .some(place) }
            }
        }
    }

    // MARK: Finding and replacing

    private static let url = #"url\(\s*(?:"([^"]*)"|'([^']*)'|([^)"']*))\s*\)"#
    private static let urls = try! NSRegularExpression(pattern: url, options: .caseInsensitive)
    private static let importing = #"@import\s+(?:url\(\s*)?["']?([^"')\s;]+)["']?\s*\)?([^;{}]*);"#
    private static let imports = try! NSRegularExpression(pattern: importing, options: .caseInsensitive)
    private static let either = try! NSRegularExpression(pattern: "\(importing)|\(url)", options: .caseInsensitive)
    private static let face = try! NSRegularExpression(pattern: #"@font-face\s*\{([^}]*)\}"#, options: .caseInsensitive)
    private static let facts = try! NSRegularExpression(pattern: #"([\w-]+)\s*:\s*([^;]+)"#)
    private static let uses = try! NSRegularExpression(pattern: #"gist-use:(\d+)#([^;<"]*);"#)
    private static let never = try! NSRegularExpression(pattern: #"<(/?)(script|iframe|frame|frameset|object|embed|applet|link|meta|base)\b"#, options: .caseInsensitive)
    private static let marks = try! NSRegularExpression(pattern: #"gist(-sheets)?:(\d+)"#)

    private static func groups(_ match: NSTextCheckingResult, _ text: NSString) -> [String] {
        (0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : text.substring(with: match.range(at: $0)) }
    }
    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> [[String]] {
        let whole = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)).map { groups($0, whole) }
    }
    private static func replace(_ pattern: NSRegularExpression, _ text: String, _ with: ([String]) -> String) -> String {
        let whole = text as NSString
        var result = "", end = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            result += whole.substring(with: NSRange(location: end, length: match.range.location - end)) + with(groups(match, whole))
            end = match.range.location + match.range.length
        }
        return result + whole.substring(from: end)
    }
}
