import Foundation

/// A saved page as a list of what is drawn below each other. PageView draws it.
extension Page {
    struct Piece: Equatable {
        var text: String
        var isBold = false, isItalic = false, isCode = false, isSmall = false
        /// 1 above the line, -1 below it.
        var raise = 0
        var link: String?
    }
    struct Paragraph {
        enum Kind: Equatable { case body, heading(Int), caption, code }
        var kind = Kind.body, pieces: [Piece] = []
        /// How deep in lists and quotes; what stands before it in a list.
        var indent = 0, quotes = 0, marker: String?
        /// What it's called when it's taken out (Cut.swift).
        var part: String?
        var text: String { pieces.map(\.text).joined() }
    }
    struct Cell { var isHeading: Bool, paragraphs: [Paragraph] }
    enum Block {
        case paragraph(Paragraph), table([[Cell]], part: String?), divider(part: String?), miniatures
        case media(Int, description: String?, link: String?, part: String?)
        case person(picture: Int?, link: String?, about: [Block], button: Piece?, part: String?)
        case box([Block], part: String?)
    }

    var blocks: [Block] { Blocks.read(content, media) }

    /// An address that may be opened.
    static func opens(_ address: String?) -> String? {
        guard let address, let scheme = URL(string: address)?.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return address
    }

    private struct Blocks {
        struct Place { var piece = Piece(text: ""), kind = Paragraph.Kind.body, indent = 0, quotes = 0, part: String? }
        let media: [Post.Media]
        var done: [Block] = [], now = Paragraph(), marker: String?

        static func read(_ nodes: [Node], _ media: [Post.Media], _ place: Place = Place()) -> [Block] {
            var reader = Blocks(media: media)
            reader.read(nodes, place)
            reader.end()
            return reader.done
        }

        mutating func end() {
            defer { now = Paragraph() }
            if now.kind == .code {
                while let last = now.pieces.last, last.text.allSatisfy(\.isWhitespace) { now.pieces.removeLast() }
            } else if var last = now.pieces.popLast() {
                last.text = String(last.text.reversed().drop(while: \.isWhitespace).reversed())
                if !last.text.isEmpty { now.pieces.append(last) }
            }
            guard now.pieces.contains(where: { $0.text.contains { !$0.isWhitespace } }) else { return }
            now.marker = marker
            if let part = now.part, part.hasPrefix("words:") { now.part = part + Page.start(now.text) }
            marker = nil
            done.append(.paragraph(now))
        }
        private mutating func newLine() {
            if let last = now.pieces.last, last.text.last?.isNewline == false { now.pieces[now.pieces.count - 1].text += "\n" }
        }
        mutating func add(_ text: String, _ place: Place) {
            var text = text
            if place.kind != .code {   // as browsers do: any space is one space, and none at the start of a line
                text = text.replacing(#/[ \t\r\n\f]+/#, with: " ")
                if text.hasPrefix(" "), now.pieces.last.map({ $0.text.last?.isWhitespace == true }) ?? true { text.removeFirst() }
            }
            guard !text.isEmpty else { return }
            if now.pieces.isEmpty { (now.kind, now.indent, now.quotes, now.part) = (place.kind, place.indent, place.quotes, place.part) }
            var piece = place.piece
            piece.text = text
            if var last = now.pieces.last, { last.text = text; return last == piece }() { now.pieces[now.pieces.count - 1].text += text } else { now.pieces.append(piece) }
        }

        mutating func read(_ nodes: [Node], _ place: Place) {
            var count = 0
            for node in nodes {
                if let text = node.text { add(text, place); continue }
                let inside = node.c ?? []
                var next = place
                if node.s == "small" { next.piece.isSmall = true }
                let part = node.k.map(String.init)
                // Words beside other parts are only those words.
                if let part, !Page.inline.contains(node.t) { next.part = inside.contains { $0.text == nil && !Page.inline.contains($0.t) } ? "words:\(part):" : part }
                switch node.t {
                case "br": if !now.pieces.isEmpty { now.pieces.append(Piece(text: "\n")) }
                case "hr": end(); done.append(.divider(part: part))
                case "a": next.piece.link = Page.opens(node.h) ?? place.piece.link; read(inside, next)
                case "strong": next.piece.isBold = true; read(inside, next)
                case "em": next.piece.isItalic = true; read(inside, next)
                case "code": next.piece.isCode = true; read(inside, next)
                case "sup", "sub": next.piece.raise = node.t == "sup" ? 1 : -1; read(inside, next)
                case "media":
                    guard let m = node.m, media.indices.contains(m) else { continue }
                    end()
                    done.append(.media(m, description: node.a, link: place.piece.link, part: part))
                case "gallery": end(); done.append(.miniatures)
                case "table":
                    end()
                    table(node, next)
                case "ul", "ol":
                    end()
                    next.indent += 1
                    count = 0
                    for item in inside where item.text == nil {
                        count += 1
                        end()
                        marker = node.t == "ol" ? "\(count)." : "•"
                        read([item], next)
                        end()
                        marker = nil
                    }
                case _ where place.kind == .code:   // lines of code are often boxes of their own
                    let isLine = node.t != "span" && node.t != "pre"
                    if isLine { newLine() }
                    read(inside, next)
                    if isLine { newLine() }
                default:
                    let isInline = node.t == "span"
                    if !isInline { end() }
                    switch node.t {
                    case "h1", "h2", "h3", "h4", "h5", "h6": next.kind = .heading(Int(node.t.dropFirst())!)
                    case "blockquote": next.quotes += 1
                    case "figcaption": next.kind = .caption
                    case "pre": next.kind = .code
                    case "dt": next.piece.isBold = true
                    case "dd": next.indent += 1
                    default: break
                    }
                    if node.s == "person" { person(inside, next, part) } else if node.s == "box" { done.append(.box(Self.read(inside, media), part: part)) } else { read(inside, next) }
                    if !isInline { end() }
                }
            }
        }

        mutating func person(_ nodes: [Node], _ place: Place, _ part: String?) {
            var picture: Int?, link: String?, about: [Block] = [], button: Piece?
            for node in nodes {
                let blocks = Self.read([node], media, place)
                if picture == nil, about.isEmpty, case .media(let m, _, let address, _)? = blocks.first { (picture, link) = (m, address) }
                else if node.s == "button", case .paragraph(let words)? = blocks.first { button = words.pieces.first }
                else { about += blocks }
            }
            done.append(.person(picture: picture, link: link, about: about, button: button, part: part))
        }

        mutating func table(_ node: Node, _ place: Place) {
            var rows: [[Node]] = [], holdsMore = false
            func look(_ nodes: [Node]) { for one in nodes { if one.t == "table" || one.t == "gallery" { holdsMore = true } else { look(one.c ?? []) } } }
            func find(_ nodes: [Node]) { for one in nodes { if one.t == "tr" { rows.append((one.c ?? []).filter { $0.t == "td" || $0.t == "th" }) } else { find(one.c ?? []) } } }
            look(node.c ?? [])
            find(node.c ?? [])
            rows.removeAll(where: \.isEmpty)
            var pictures: [Block] = [], cells: [[Cell]] = [], longest = 0
            for row in rows {
                cells.append(row.map { cell in
                    var paragraphs: [Paragraph] = []
                    func take(_ blocks: [Block]) {
                        for block in blocks {
                            switch block {
                            case .paragraph(let one): paragraphs.append(one)
                            case .media: pictures.append(block)
                            case .person(_, _, let about, _, _): take(about)
                            case .box(let inner, _): take(inner)
                            default: break
                            }
                        }
                    }
                    take(Self.read(cell.c ?? [], media))
                    longest = max(longest, paragraphs.reduce(0) { $0 + $1.text.count })
                    return Cell(isHeading: cell.t == "th", paragraphs: paragraphs)
                })
            }
            // Old sites put their whole page in a table, to arrange it.
            if holdsMore || longest > 1500 || (rows.map(\.count).max() ?? 0) < 2 {
                for cell in rows.joined() { read(cell.c ?? [], place); end() }
            } else {
                done += pictures
                if cells.contains(where: { $0.contains { !$0.paragraphs.isEmpty } }) { done.append(.table(cells, part: node.k.map(String.init))) }
            }
        }
    }
}
