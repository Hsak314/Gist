import AppKit

// A saved page drawn with macOS's own parts (Parts.swift), no web page.

/// The whole page, scrolling; or only a comic's pages, opened from its site's own look.
final class PageView: PartsView {
    private var all: Page
    /// It's still being downloaded: what isn't there isn't missing.
    private var isComing: Bool
    /// Without what was taken out.
    private var page: Page
    private(set) var texts: [Words] = [], comicPages: [SavedPicture] = []
    private let onBack: (() -> Void)?

    /// `onBack`: only its pages, and where esc or ⌘[ leads from them.
    init(_ page: Page, without cut: [[String]] = [], folder: URL, isComing: Bool = false, onBack: (() -> Void)? = nil) {
        self.isComing = isComing
        all = page
        self.page = page.without(cut)
        self.onBack = onBack
        super.init(folder: folder, size: CGSize(width: 820, height: 760))
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// More of it is there. What is being read stays where it is.
    func update(_ page: Page, isComing: Bool) {
        let top = contentView.bounds.minY
        (all, self.isComing) = (page, isComing)
        forget()
        rebuild(without: [])
        scroll(to: top)
    }

    // MARK: Its parts

    override func rebuild(without cut: [[String]]) {
        page = all.without(cut)
        (texts, comicPages) = ([], [])
        build()
    }
    private func build() {
        show((onBack == nil ? self.parts() : []) + leaves(), gap: 16)
        if page.kind == .comic, page.leaves.isEmpty { comicPages = pictures }
    }
    private func parts() -> [Part] {
        var parts: [Part] = []
        if page.titleInside != true { parts.append(words([Page.Paragraph(kind: .heading(0), pieces: [Page.Piece(text: page.title)])])) }
        let isFilm = page.content.contains { $0.s == "person" }   // who made it and when is in it already
        if !isFilm {
            var facts = [Page.Piece(text: page.site, link: Page.opens(page.url))]
            if let author = page.author { facts.append(Page.Piece(text: " · \(author)")) }
            if let date = page.published { facts.append(Page.Piece(text: " · " + Date(timeIntervalSince1970: date / 1000).formatted(date: .long, time: .omitted))) }
            parts.append(words([Page.Paragraph(kind: .caption, pieces: facts)]))
        }
        parts += self.parts(page.blocks)
        if !page.more.isEmpty { parts.append(note("\(page.more.count) further pages of miniatures couldn’t be read, so some of this comic is missing. Try Again, or save those pages by themselves.")) }
        if let unread = page.unread, unread > 0 { parts.append(note("\(unread) pictures weren’t loaded in the browser when this was saved. To have them, scroll to the end of the page there and save it again.")) }
        return parts
    }
    private func leaves() -> [Part] {
        var parts: [Part] = []
        for (index, leaf) in page.leaves.enumerated() {
            guard let picture = leaf.picture, picture.file != nil else {
                if isComing, leaf.picture?.problem == nil { parts.append(Coming(Post.Media(kind: .photo, url: "", width: 2, height: 3))); continue }
                parts.append(note("Page \(index + 1) couldn’t be downloaded. \(leaf.picture?.problem ?? "")", Page.opens(leaf.page)))
                continue
            }
            let place = comicPages.count, one = self.picture(picture, "Page \(index + 1)", corner: 0)
            name(one, "page:\(leaf.page)")
            one.action = { [weak self] in self?.turn(to: place + 1) }
            comicPages.append(one)
            parts.append(one)
        }
        return parts
    }

    private func parts(_ blocks: [Page.Block]) -> [Part] {
        var parts: [Part] = [], text: [Page.Block] = [], isQuote = false
        func flush() {
            if !text.isEmpty { parts.append(isQuote ? Box([words(text)], isQuote: true) : words(text)) }
            text = []
        }
        for block in blocks {
            switch block {
            case .paragraph(let one) where one.kind == .code:
                flush()
                parts.append(Box([words([one])]))
            case .paragraph(let one):
                if (one.quotes > 0) != isQuote { flush() }
                isQuote = one.quotes > 0
                text.append(block)
            case .table:
                if isQuote { flush() }
                isQuote = false
                text.append(block)
            case .divider(let part): flush(); parts.append(name(Line(), part))
            case .box(let inner, let part): flush(); parts.append(name(Box(self.parts(inner)), part))
            case .miniatures: flush(); parts.append(miniatures())
            case .media(let index, let description, let link, let part): flush(); parts.append(name(media(page.media[index], description, link), part))
            case .person(let picture, let link, let about, let button, let part):
                flush()
                let face = picture.map { page.media[$0] }.flatMap { $0.file == nil ? nil : self.picture($0, nil, corner: 20) }
                face?.fills = true
                if let face, let link { face.action = { Self.open(link) } }
                parts.append(name(Person(face, self.parts(about), button), part))
            }
        }
        flush()
        return parts
    }
    private func words(_ paragraphs: [Page.Paragraph]) -> Words { words(paragraphs.map(Page.Block.paragraph)) }
    private func words(_ blocks: [Page.Block]) -> Words {
        let part = Words(Styled.text(blocks, isRightToLeft: page.rightToLeft == true))
        part.isRightToLeft = page.rightToLeft == true
        texts.append(part)
        return part
    }
    private func note(_ text: String, _ link: String? = nil) -> Part {
        Box([words([Page.Paragraph(kind: .caption, pieces: [Page.Piece(text: text)] + (link.map { [Page.Piece(text: " "), Page.Piece(text: "See it on the site", link: $0)] } ?? []))])])
    }
    private func media(_ media: Post.Media, _ description: String?, _ link: String?) -> Part {
        guard media.file != nil else {
            if isComing, media.problem == nil { return Coming(media) }
            let what = [Post.Media.Kind.photo: "picture", .video: "video", .audio: "sound"][media.kind]!
            return note("This \(what) couldn’t be downloaded. \(media.problem ?? "")", Page.opens(media.url))
        }
        if media.kind == .photo {
            let part = picture(media, description, corner: page.kind == .comic ? 0 : 10)
            if let link { part.action = { Self.open(link) } }
            return part
        }
        return film(media)
    }
    private func miniatures() -> Part {
        var place = 0
        return Grid(page.leaves.enumerated().map { index, leaf in
            let small = leaf.miniature?.file != nil ? leaf.miniature : leaf.picture?.file != nil ? leaf.picture : nil
            let at = place
            if leaf.picture?.file != nil { place += 1 }
            if small == nil, isComing { return Coming(Post.Media(kind: .photo, url: "", width: 2, height: 3)) }
            guard let small else { return words([Page.Paragraph(kind: .heading(3), pieces: [Page.Piece(text: "\(index + 1)")])]) }
            let part = picture(small, "Page \(index + 1)", corner: 4)
            name(part, "page:\(leaf.page)")
            if leaf.picture?.file != nil { part.action = { [weak self] in self?.turn(to: at) } }
            return part
        })
    }
    static func open(_ address: String) { if let url = Page.opens(address).flatMap(URL.init) { NSWorkspace.shared.open(url) } }

    // MARK: Going from page to page

    func turn(to index: Int) {
        guard comicPages.indices.contains(index) else { return scroll(to: 0) }
        scroll(to: comicPages[index].convert(CGPoint.zero, to: paper).y - 8)
    }
    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        if let onBack, plain, event.keyCode == 53 { return onBack() }   // esc
        switch event.specialKey {
        case .rightArrow? where plain && !comicPages.isEmpty, .leftArrow? where plain && !comicPages.isEmpty:
            let top = contentView.bounds.minY + 12, at = comicPages.lastIndex { $0.convert(CGPoint.zero, to: paper).y <= top } ?? -1
            let next = at + (event.specialKey == .rightArrow ? 1 : -1)
            if next < 0 { scroll(to: 0) } else if next < comicPages.count { turn(to: next) }
        default: super.keyDown(with: event)
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let onBack, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "[" else { return super.performKeyEquivalent(with: event) }
        onBack()
        return true
    }
}

/// Someone's picture, beside it their name and what they say, and at the end a button.
private final class Person: NSView, Part {
    private let face: SavedPicture?, about = Below(), button: LinkButton?
    init(_ face: SavedPicture?, _ parts: [Part], _ button: Page.Piece?) {
        self.face = face
        self.button = button.flatMap { piece in Page.opens(piece.link).map { LinkButton(piece.text, $0) } }
        super.init(frame: .zero)
        about.gap = 6
        about.parts = parts
        addSubview(about)
        if let face { addSubview(face) }
        if let button = self.button { addSubview(button) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private var left: CGFloat { face == nil ? 0 : 52 }
    private var right: CGFloat { button.map { $0.fittingSize.width + 12 } ?? 0 }
    func height(for width: CGFloat) -> CGFloat { max(face == nil ? 0 : 40, about.height(for: max(60, width - left - right))) }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        let width = max(60, size.width - left - right)
        about.frame = CGRect(x: left, y: 0, width: width, height: about.height(for: width))
        face?.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        if let button {
            let fit = button.fittingSize
            button.frame = CGRect(x: size.width - fit.width, y: ((size.height - fit.height) / 2).rounded(), width: fit.width, height: fit.height)
        }
    }
}
private final class LinkButton: NSButton {
    private let address: String
    init(_ title: String, _ address: String) {
        self.address = address
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        controlSize = .large
        toolTip = address
        target = self
        action = #selector(open)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func open() { PageView.open(address) }
}

/// A comic's miniatures.
private final class Grid: NSView, Part {
    private let parts: [Part]
    init(_ parts: [Part]) {
        self.parts = parts
        super.init(frame: .zero)
        parts.forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    @discardableResult private func arrange(_ width: CGFloat, places: Bool) -> CGFloat {
        let gap: CGFloat = 12, columns = max(1, Int((width + gap) / (130 + gap))), side = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        var y: CGFloat = 0
        for start in stride(from: 0, to: parts.count, by: columns) {
            let row = parts[start..<min(start + columns, parts.count)], heights = row.map { $0.height(for: side) }, tallest = heights.max() ?? 0
            if places {
                for (index, part) in row.enumerated() {
                    part.frame = CGRect(x: CGFloat(index) * (side + gap), y: y + (tallest - heights[index]) / 2, width: side, height: heights[index])
                }
            }
            y += tallest + gap
        }
        return max(0, y - gap)
    }
    func height(for width: CGFloat) -> CGFloat { arrange(width, places: false) }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        arrange(size.width, places: true)
    }
}

private enum Styled {
    static func text(_ blocks: [Page.Block], isRightToLeft: Bool) -> NSAttributedString {
        let text = NSMutableAttributedString(string: "")
        for (index, block) in blocks.enumerated() {
            switch block {
            case .paragraph(let one):
                let start = text.length
                text.append(paragraph(one, isRightToLeft))
                if let part = one.part { text.addAttribute(.cutPart, value: part, range: NSRange(location: start, length: text.length - start)) }
                if index < blocks.count - 1, text.length > 0 {
                    let facts = text.attributes(at: text.length - 1, effectiveRange: nil)
                    var kept: [NSAttributedString.Key: Any] = [:]
                    for key in [NSAttributedString.Key.paragraphStyle, .font] { kept[key] = facts[key] }
                    text.append(NSAttributedString(string: "\n", attributes: kept))
                }
            case .table(let rows, let part):
                let start = text.length
                text.append(table(rows, isRightToLeft))
                if let part { text.addAttribute(.cutPart, value: part, range: NSRange(location: start, length: text.length - start)) }
            default: break
            }
        }
        return text
    }

    private static func shape(_ one: Page.Paragraph, _ isRightToLeft: Bool) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = one.kind == .body ? 4 : 2
        style.paragraphSpacing = one.marker != nil || one.indent > 0 ? 6 : 12
        style.baseWritingDirection = isRightToLeft && one.kind != .code ? .rightToLeft : .natural
        let step: CGFloat = 24, indent = step * CGFloat(one.indent)
        style.headIndent = indent
        style.firstLineHeadIndent = one.marker == nil ? indent : max(0, indent - 18)
        style.tabStops = [NSTextTab(textAlignment: .natural, location: max(indent, step))]
        style.defaultTabInterval = 28
        if case .heading(let level) = one.kind {
            style.paragraphSpacingBefore = level <= 1 ? 0 : 12
            style.paragraphSpacing = 8
        }
        return style
    }

    static func paragraph(_ one: Page.Paragraph, _ isRightToLeft: Bool, isBold: Bool = false) -> NSMutableAttributedString {
        // Only macOS's own text styles, however many sizes the site had: a title, two kinds of headings, text, and small print.
        var look = NSFont.TextStyle.title3, weight = NSFont.Weight.regular, color = NSColor.labelColor
        switch one.kind {
        case .body: break
        case .heading(0), .heading(1): (look, weight) = (.largeTitle, .bold)
        case .heading(2): (look, weight) = (.title2, .bold)
        case .heading: weight = .semibold
        case .caption: (look, color) = (.callout, .secondaryLabelColor)
        case .code: look = .body
        }
        let side = NSFont.preferredFont(forTextStyle: look).pointSize
        if one.quotes > 0 { color = .secondaryLabelColor }
        let style = shape(one, isRightToLeft), text = NSMutableAttributedString(string: "")
        if let marker = one.marker {
            text.append(NSAttributedString(string: "\(marker)\t", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: side, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]))
        }
        for piece in one.pieces {
            var side = side
            if piece.isSmall { side = NSFont.preferredFont(forTextStyle: .callout).pointSize }
            if piece.raise != 0 { side *= 0.75 }
            let isCode = piece.isCode || one.kind == .code, heavy = (piece.isBold || isBold) && weight == .regular ? NSFont.Weight.semibold : weight
            var font = isCode ? NSFont.monospacedSystemFont(ofSize: one.kind == .code ? side : side * 0.88, weight: heavy) : NSFont.systemFont(ofSize: side, weight: heavy)
            if piece.isItalic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var facts: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: piece.isSmall ? NSColor.secondaryLabelColor : color, .paragraphStyle: style]
            if piece.raise != 0 { facts[.baselineOffset] = piece.raise > 0 ? side * 0.45 : -side * 0.2 }
            if let link = piece.link.flatMap(URL.init) {
                facts[.link] = link
                facts[.toolTip] = link.absoluteString
            }
            // A line of its own, not a paragraph of its own: no space between them.
            let words = piece.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\u{2028}")
            text.append(NSAttributedString(string: words, attributes: facts))
        }
        return text
    }

    private static func table(_ rows: [[Page.Cell]], _ isRightToLeft: Bool) -> NSAttributedString {
        let table = NSTextTable(), text = NSMutableAttributedString(string: "")
        table.numberOfColumns = rows.map(\.count).max() ?? 1
        table.collapsesBorders = false   // when it does, macOS leaves out the last line
        table.hidesEmptyCells = false
        table.layoutAlgorithm = .automaticLayoutAlgorithm
        for (row, cells) in rows.enumerated() {
            for (column, cell) in cells.enumerated() {
                let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setWidth(1, type: .absoluteValueType, for: .border, edge: .minX)
                block.setWidth(1, type: .absoluteValueType, for: .border, edge: .minY)
                if column == cells.count - 1 { block.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxX) }
                if row == rows.count - 1 { block.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY) }
                block.setWidth(6, type: .absoluteValueType, for: .padding)
                block.setBorderColor(.separatorColor)
                if cell.isHeading { block.backgroundColor = .quaternarySystemFill }
                for var one in cell.paragraphs.isEmpty ? [Page.Paragraph(pieces: [Page.Piece(text: " ")])] : cell.paragraphs {
                    one.quotes = 0
                    let words = paragraph(one, isRightToLeft, isBold: cell.isHeading), style = shape(one, isRightToLeft)
                    words.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 14)]))
                    style.textBlocks = [block]
                    style.paragraphSpacing = 2
                    words.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: words.length))
                    words.enumerateAttribute(.font, in: NSRange(location: 0, length: words.length)) { font, range, _ in
                        if let font = font as? NSFont, one.kind == .body { words.addAttribute(.font, value: font.withSize(font.pointSize * 0.88), range: range) }
                    }
                    text.append(words)
                }
            }
        }
        return text
    }
}
