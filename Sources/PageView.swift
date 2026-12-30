import AppKit
import AVKit
import ImageIO

// A saved page drawn with macOS's own parts: text, pictures and players, no web page. Each part knows its height for a width, and the
// page puts them below each other.

protocol Part: NSView { func height(for width: CGFloat) -> CGFloat }

/// The whole page, scrolling.
final class PageView: NSScrollView {
    private let folder: URL, page: Page
    private let whole = Below(), paper = Paper()
    private(set) var pictures: [SavedPicture] = [], texts: [Words] = [], comicPages: [SavedPicture] = []
    private var films: [Film] = [], places: [CGRect] = []
    static let widest: CGFloat = 680

    init(_ page: Page, folder: URL) {
        self.page = page
        self.folder = folder
        super.init(frame: CGRect(x: 0, y: 0, width: 820, height: 760))
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        hasVerticalScroller = true
        documentView = paper
        paper.addSubview(whole)
        build()
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Its parts

    private func build() {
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
        for (index, leaf) in page.leaves.enumerated() {
            guard let picture = leaf.picture, picture.file != nil else {
                parts.append(note("Page \(index + 1) couldn’t be downloaded. \(leaf.picture?.problem ?? "")", Page.opens(leaf.page)))
                continue
            }
            let place = comicPages.count, one = self.picture(picture, "Page \(index + 1)", corner: 0)
            one.action = { [weak self] in self?.turn(to: place + 1) }
            comicPages.append(one)
            parts.append(one)
        }
        if page.kind == .comic, page.leaves.isEmpty { comicPages = pictures }
        whole.gap = 16
        whole.parts = parts
        width = 0   // tile() has run already, without them
        tile()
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
            case .divider: flush(); parts.append(Line())
            case .box(let inner): flush(); parts.append(Box(self.parts(inner)))
            case .miniatures: flush(); parts.append(miniatures())
            case .media(let index, let description, let link): flush(); parts.append(media(page.media[index], description, link))
            case .person(let picture, let link, let about, let button):
                flush()
                let face = picture.map { page.media[$0] }.flatMap { $0.file == nil ? nil : self.picture($0, nil, corner: 20) }
                face?.fills = true
                if let face, let link { face.action = { Self.open(link) } }
                parts.append(Person(face, self.parts(about), button))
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
    private func picture(_ media: Post.Media, _ description: String?, corner: CGFloat) -> SavedPicture {
        let part = SavedPicture(folder.appending(path: media.file ?? ""), media, description, corner: corner)
        pictures.append(part)
        return part
    }
    private func media(_ media: Post.Media, _ description: String?, _ link: String?) -> Part {
        guard let file = media.file else {
            let what = [Post.Media.Kind.photo: "picture", .video: "video", .audio: "sound"][media.kind]!
            return note("This \(what) couldn’t be downloaded. \(media.problem ?? "")", Page.opens(media.url))
        }
        if media.kind == .photo {
            let part = picture(media, description, corner: page.kind == .comic ? 0 : 10)
            if let link { part.action = { Self.open(link) } }
            return part
        }
        let film = Film(folder.appending(path: file), media)
        films.append(film)
        return film
    }
    private func miniatures() -> Part {
        var place = 0
        return Grid(page.leaves.enumerated().map { index, leaf in
            let small = leaf.miniature?.file != nil ? leaf.miniature : leaf.picture?.file != nil ? leaf.picture : nil
            let at = place
            if leaf.picture?.file != nil { place += 1 }
            guard let small else { return words([Page.Paragraph(kind: .heading(3), pieces: [Page.Piece(text: "\(index + 1)")])]) }
            let part = picture(small, "Page \(index + 1)", corner: 4)
            if leaf.picture?.file != nil { part.action = { [weak self] in self?.turn(to: at) } }
            return part
        })
    }
    static func open(_ address: String) { if let url = Page.opens(address).flatMap(URL.init) { NSWorkspace.shared.open(url) } }

    // MARK: Placing them

    private var width: CGFloat = 0
    override func tile() {
        super.tile()
        guard contentSize.width != width, contentSize.width > 60 else { return }
        // What is at the top stays there.
        let top = contentView.bounds.minY - whole.frame.minY, at = whole.parts.last { $0.frame.minY <= top }
        let into = at.map { $0.frame.height > 0 ? (top - $0.frame.minY) / $0.frame.height : 0 }
        width = contentSize.width
        let column = min(Self.widest, width - 40), height = whole.height(for: column)
        paper.setFrameSize(CGSize(width: width, height: max(height + 72, contentSize.height)))
        whole.frame = CGRect(x: ((width - column) / 2).rounded(), y: 24, width: column, height: height)
        places = pictures.map { $0.convert($0.bounds, to: paper) }
        if let at, let into, top > 0 { scroll(to: whole.frame.minY + at.frame.minY + into * at.frame.height) }
        scrolled()
    }
    private func scroll(to y: CGFloat) {
        contentView.scroll(to: CGPoint(x: 0, y: max(0, min(y, paper.frame.height - contentSize.height))))
        reflectScrolledClipView(contentView)
    }
    /// Only pictures near what is seen are kept open: a comic can have a thousand.
    @objc private func scrolled() {
        let seen = contentView.bounds, near = seen.insetBy(dx: 0, dy: -seen.height * 1.5), far = seen.insetBy(dx: 0, dy: -seen.height * 4)
        for (picture, place) in zip(pictures, places) {
            if place.intersects(near) { picture.load() } else if !place.intersects(far) { picture.unload() }
        }
        for film in films where film.convert(film.bounds, to: paper).intersects(near) { film.load() }
    }
    func stop() { films.forEach { $0.stop() } }

    // MARK: Going from page to page

    func turn(to index: Int) {
        guard comicPages.indices.contains(index) else { return scroll(to: 0) }
        scroll(to: comicPages[index].convert(CGPoint.zero, to: paper).y - 8)
    }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        switch event.specialKey {
        case .rightArrow? where plain && !comicPages.isEmpty, .leftArrow? where plain && !comicPages.isEmpty:
            let top = contentView.bounds.minY + 12, at = comicPages.lastIndex { $0.convert(CGPoint.zero, to: paper).y <= top } ?? -1
            let next = at + (event.specialKey == .rightArrow ? 1 : -1)
            if next < 0 { scroll(to: 0) } else if next < comicPages.count { turn(to: next) }
        default:
            guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
            if event.modifierFlags.contains(.shift) { pageUp(nil) } else { pageDown(nil) }
        }
    }
}

private final class Paper: NSView { override var isFlipped: Bool { true } }

/// Parts below each other.
final class Below: NSView, Part {
    var gap: CGFloat = 12
    var parts: [Part] = [] { didSet { oldValue.forEach { $0.removeFromSuperview() }; parts.forEach { addSubview($0) } } }
    override var isFlipped: Bool { true }

    func height(for width: CGFloat) -> CGFloat {
        guard !parts.isEmpty else { return 0 }
        return parts.reduce(0) { $0 + $1.height(for: width) } + gap * CGFloat(parts.count - 1)
    }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        var y: CGFloat = 0
        for part in parts {
            let height = part.height(for: size.width)
            part.frame = CGRect(x: 0, y: y, width: size.width, height: height)
            y += height + gap
        }
    }
}

/// Parts on a shaded ground, or a quote, with a line beside it.
private final class Box: NSView, Part {
    private let inside = Below(), isQuote: Bool
    init(_ parts: [Part], isQuote: Bool = false) {
        self.isQuote = isQuote
        super.init(frame: .zero)
        inside.parts = parts
        addSubview(inside)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    func height(for width: CGFloat) -> CGFloat { isQuote ? inside.height(for: width - 18) : inside.height(for: width - 32) + 26 }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        inside.frame = isQuote ? CGRect(x: isRight ? 0 : 18, y: 0, width: size.width - 18, height: size.height) : CGRect(x: 16, y: 13, width: size.width - 32, height: size.height - 26)
    }
    private var isRight: Bool { (inside.parts.first as? Words)?.isRightToLeft == true }
    override func draw(_ dirtyRect: NSRect) {
        if isQuote {
            NSColor.tertiaryLabelColor.setFill()
            return NSBezierPath(roundedRect: CGRect(x: isRight ? bounds.width - 3 : 0, y: 0, width: 3, height: bounds.height), xRadius: 1.5, yRadius: 1.5).fill()
        }
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
    }
}

private final class Line: NSView, Part {
    func height(for width: CGFloat) -> CGFloat { 9 }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: 0, y: 4, width: bounds.width, height: 1).fill()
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

/// A picture, open only while it's near what is seen.
final class SavedPicture: NSView, Part, HoldsFile {
    let file: URL
    var dragPicture: NSImage? { view.image }
    private let size: CGSize, view = NSImageView(), corner: CGFloat
    var action: (() -> Void)? { didSet { window?.invalidateCursorRects(for: self) } }
    /// Cut to fill its place.
    var fills = false
    private var isOpen = false, count = 0
    var isLoaded: Bool { view.image != nil }

    init(_ file: URL, _ media: Post.Media, _ description: String?, corner: CGFloat) {
        self.file = file
        self.corner = corner
        size = Self.measure(file) ?? CGSize(width: media.width ?? 600, height: media.height ?? 400)
        super.init(frame: .zero)
        wantsLayer = true
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel(description)
        view.wantsLayer = true
        view.layer?.cornerRadius = corner
        view.layer?.masksToBounds = true
        toolTip = description
        addSubview(view)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private static func measure(_ file: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? CGFloat, let height = facts[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else {
            return NSImage(contentsOf: file).map(\.size).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        }
        let isTurned = (facts[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
    private func fit(_ width: CGFloat) -> CGSize {
        let shown = min(width, size.width)
        return CGSize(width: shown, height: max(1, (shown * size.height / size.width).rounded()))
    }
    func height(for width: CGFloat) -> CGFloat { fit(width).height }
    override func setFrameSize(_ new: NSSize) {
        super.setFrameSize(new)
        if fills {   // as large as it has to be, its middle in the middle
            let scale = max(new.width / size.width, new.height / size.height), whole = CGSize(width: size.width * scale, height: size.height * scale)
            view.frame = CGRect(x: (new.width - whole.width) / 2, y: (new.height - whole.height) / 2, width: whole.width, height: whole.height)
            view.layer?.cornerRadius = 0
            layer?.cornerRadius = corner
            layer?.masksToBounds = true
        } else {
            let shown = fit(new.width)
            view.frame = CGRect(x: ((new.width - shown.width) / 2).rounded(), y: 0, width: shown.width, height: shown.height)
        }
    }

    func load() {
        guard !isOpen else { return }
        isOpen = true
        count += 1
        let turn = count, file = file, side = max(view.frame.width, view.frame.height) * (window?.backingScaleFactor ?? 2), shown = view.frame.size
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var image: NSImage?
            if let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) == 1,
               let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(64, side)] as CFDictionary) {
                image = NSImage(cgImage: small, size: shown)
            } else { image = NSImage(contentsOf: file) }   // moving ones, drawings
            DispatchQueue.main.async {
                guard let self, self.count == turn, self.isOpen else { return }
                self.view.image = image
            }
        }
    }
    func unload() {
        guard isOpen else { return }
        isOpen = false
        view.image = nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { action != nil && super.hitTest(point) != nil ? self : super.hitTest(point) }
    override func mouseDown(with event: NSEvent) { if action == nil { super.mouseDown(with: event) } }
    override func mouseUp(with event: NSEvent) {
        guard let action, bounds.contains(convert(event.locationInWindow, from: nil)) else { return super.mouseUp(with: event) }
        action()
    }
    override func resetCursorRects() { if action != nil { addCursorRect(bounds, cursor: .pointingHand) } }
}

/// A video or sound in macOS's own player.
private final class Film: NSView, Part {
    private let file: URL, media: Post.Media
    private var player: AVPlayerView?
    init(_ file: URL, _ media: Post.Media) {
        self.file = file
        self.media = media
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    func height(for width: CGFloat) -> CGFloat { media.kind == .audio ? 54 : min(620, (width * CGFloat((media.height ?? 9) / max(media.width ?? 16, 1))).rounded()) }
    func load() {
        guard player == nil else { return }
        let view = AVPlayerView.saved(file)
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        player = view
    }
    func stop() {
        player?.player?.pause()
        player?.player = nil
    }
}

// MARK: Text

/// Text to read and select. Selecting goes on as far as there is only text.
final class Words: NSTextView, Part, NSTextViewDelegate {
    private var known: (width: CGFloat, height: CGFloat)?
    var isRightToLeft = false

    init(_ text: NSAttributedString) {
        let storage = NSTextStorage(attributedString: text), manager = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        super.init(frame: .zero, textContainer: container)
        self.storage = storage
        isEditable = false
        isSelectable = true
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        delegate = self
    }
    override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer) }
    required init?(coder: NSCoder) { fatalError() }
    private var storage: NSTextStorage?   // nothing else keeps it

    func height(for width: CGFloat) -> CGFloat {
        if let known, known.width == width { return known.height }
        guard let container = textContainer, let manager = layoutManager else { return 0 }
        container.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        var height = manager.usedRect(for: container).height
        if manager.extraLineFragmentTextContainer != nil { height -= manager.extraLineFragmentRect.height }
        height = max(1, height.rounded(.up))
        known = (width, height)
        return height
    }
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let address = (link as? URL)?.absoluteString ?? link as? String { PageView.open(address) }
        return true
    }
}

private enum Styled {
    static func text(_ blocks: [Page.Block], isRightToLeft: Bool) -> NSAttributedString {
        let text = NSMutableAttributedString(string: "")
        for (index, block) in blocks.enumerated() {
            switch block {
            case .paragraph(let one):
                text.append(paragraph(one, isRightToLeft))
                if index < blocks.count - 1, text.length > 0 {
                    let facts = text.attributes(at: text.length - 1, effectiveRange: nil)
                    var kept: [NSAttributedString.Key: Any] = [:]
                    for key in [NSAttributedString.Key.paragraphStyle, .font] { kept[key] = facts[key] }
                    text.append(NSAttributedString(string: "\n", attributes: kept))
                }
            case .table(let rows): text.append(table(rows, isRightToLeft))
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
