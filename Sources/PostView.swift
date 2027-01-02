import AppKit

/// A saved post, drawn with macOS's own parts (Parts.swift): who, what, its pictures and videos below each other, and what people answered.
/// Everything in it comes from the saved copy, so it needs no network.
final class PostView: PartsView {
    private var post: Post
    /// What was taken out.
    private var gone: Set<String>
    private let retry: () -> Void
    /// It's still being downloaded: what isn't there isn't missing.
    private var isComing: Bool
    private var missing: [Missing] = []
    override var above: CGFloat { 20 }
    private static let tallest: CGFloat = 560

    init(_ post: Post, without cut: [[String]] = [], folder: URL, isComing: Bool = false, retry: @escaping () -> Void) {
        self.post = post
        self.isComing = isComing
        gone = Set(cut.joined())
        self.retry = retry
        super.init(folder: folder, size: CGSize(width: 600, height: 760))
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Something that was missing has arrived. What is being read stays where it is.
    func update(_ post: Post, isComing: Bool = false) {
        let top = contentView.bounds.minY
        self.post = post
        self.isComing = isComing
        forget()
        build()
        scroll(to: top)
    }
    func show(trying progress: Progress) { missing.forEach { $0.running = progress } }

    override func rebuild(without cut: [[String]]) {
        gone = Set(cut.joined())
        build()
    }
    private func build() {
        var parts: [Part] = []
        missing = []
        func isGone(_ entry: Post.Entry) -> Bool { Post.key(entry.url).map { gone.contains("post:\($0)") } ?? false }
        if let place = post.place { parts.append(text(NSAttributedString(string: place, attributes: [.link: Post.reddit(place) as Any]), .body, .semibold)) }
        parts.append(entry(post.main, title: post.title, page: post.url, isMain: true))
        if let quote = post.quote, !isGone(quote) { parts.append(name(Quote(entry(quote, page: quote.url, isQuote: true), quote.url.flatMap(URL.init)), Post.key(quote.url).map { "post:\($0)" })) }
        let button = URL(string: post.url).map { url in Press("Open Original") { NSWorkspace.shared.open(url) } }
        parts.append(Row(counts(likes: post.main.likes, reposts: post.reposts, replies: post.replyCount, views: post.main.views), gap: 18, right: button))
        parts.append(Line())
        for reply in post.replies where !isGone(reply) {
            parts.append(name(entry(reply, page: reply.url, hasCounts: true), Post.key(reply.url).map { "post:\($0)" }))
            parts.append(Line())
        }
        if post.replies.isEmpty { parts.append(text(NSAttributedString(string: post.site == .x ? "No replies were saved." : "No comments were saved."), .body, color: .secondaryLabelColor)) }
        show(parts, gap: 14)
    }

    /// The post itself, the one it quotes, or a reply.
    private func entry(_ entry: Post.Entry, title: String? = nil, page: String?, isMain: Bool = false, isQuote: Bool = false, hasCounts: Bool = false) -> Part {
        let side: CGFloat = isMain ? 40 : 28
        let face = entry.author.file.map { picture(Post.Media(kind: .photo, url: "", file: $0), nil, corner: side / 2) }
        face?.fills = true
        let date = entry.created.map { Date(timeIntervalSince1970: $0 / 1000).formatted(Date.FormatStyle(date: .abbreviated, time: isMain ? .shortened : .omitted, locale: english)) }
        var parts: [Part] = [Header(entry.author, face, side: side, date, page.flatMap(URL.init))]
        if let title { parts.append(text(NSAttributedString(string: title), .title2, .bold)) }
        let key = Post.key(entry.url ?? (isMain ? post.url : nil))
        if !entry.shownText.isEmpty, key.map({ !gone.contains("text:\($0)") }) ?? true {
            // The post itself is what one came for: from 20 points on, macOS draws its font in the closer cut made for titles.
            let words = text(Post.linked(entry.shownText, post.site), size: !isMain ? 14 : title != nil ? 15 : entry.shownText.count <= 200 ? 20 : 17)
            words.givesWay = isQuote   // selectable text would keep the click that opens the quoted post
            parts.append(name(words, key.map { "text:\($0)" }))
        }
        for (index, one) in entry.media.enumerated() {
            let called = key.map { "media:\($0):\(index + 1)" }
            if called.map({ !gone.contains($0) }) ?? true { parts.append(name(media(one), called)) }
        }
        if hasCounts {
            let counts = counts(likes: entry.likes, reposts: entry.reposts, replies: entry.replyCount, views: entry.views)
            if !counts.isEmpty { parts.append(Row(counts, gap: 14)) }
        }
        let all = Below()
        all.gap = 8
        all.parts = parts
        return all
    }
    private func media(_ media: Post.Media) -> Part {
        guard let file = media.file, FileManager.default.fileExists(atPath: folder.appending(path: file).path) else {
            if isComing, media.problem == nil { return Coming(media, tallest: Self.tallest) }
            let note = Missing(media, retry)
            missing.append(note)
            return note
        }
        return media.kind == .photo ? picture(media, nil, corner: 10, tallest: Self.tallest) : film(media, tallest: Self.tallest)
    }
    private func text(_ text: NSAttributedString, _ style: NSFont.TextStyle, _ weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> Words {
        self.text(text, size: NSFont.preferredFont(forTextStyle: style).pointSize, weight, color: color)
    }
    private func text(_ text: NSAttributedString, size: CGFloat, _ weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> Words {
        let styled = NSMutableAttributedString(attributedString: text), all = NSRange(location: 0, length: text.length), shape = NSMutableParagraphStyle()
        shape.lineSpacing = 1
        styled.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: shape], range: all)
        return Words(styled)
    }
    private func counts(likes: Int?, reposts: Int?, replies: Int?, views: Int?) -> [Tag] {
        let isX = post.site == .x
        return [(likes, isX ? "heart" : "arrowshape.up", isX ? "likes" : "upvotes"), (reposts, "repeat", "retweets"), (replies, "bubble.right", isX ? "replies" : "comments"), (views, "chart.bar.xaxis", "views")]
            .compactMap { number, symbol, what in number.map { Tag(symbol, $0.formatted(.number.notation(.compactName).locale(english)), says: "\($0.formatted(.number.locale(english))) \(what)") } }
    }
}

/// As the rest of the app, whatever language the Mac is in.
private let english = Locale(identifier: "en_US")

/// A symbol and a few words.
private final class Tag: NSView {
    private let symbol = NSImageView(), label: NSTextField
    init(_ name: String, _ text: String, says: String? = nil) {
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        symbol.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        symbol.contentTintColor = .secondaryLabelColor
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = .secondaryLabelColor
        toolTip = says
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(says ?? text)
        label.sizeToFit()
        let image = symbol.image?.size ?? .zero, words = label.frame.size, height = max(image.height, words.height).rounded(.up)
        symbol.frame = CGRect(x: 0, y: ((height - image.height) / 2).rounded(), width: image.width.rounded(.up), height: image.height)
        label.frame = CGRect(x: symbol.frame.maxX + 4, y: ((height - words.height) / 2).rounded(), width: words.width.rounded(.up), height: words.height)
        setFrameSize(CGSize(width: label.frame.maxX, height: height))
        addSubview(symbol)
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
}

private final class Press: NSButton {
    private let press: () -> Void
    init(_ title: String, _ press: @escaping () -> Void) {
        self.press = press
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        target = self
        action = #selector(go)
        sizeToFit()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func go() { press() }
}

/// Small things beside each other, and something at the right end.
private final class Row: NSView, Part {
    private let left: [NSView], right: NSView?, gap: CGFloat
    init(_ left: [NSView], gap: CGFloat, right: NSView? = nil) {
        self.left = left
        self.right = right
        self.gap = gap
        super.init(frame: .zero)
        (left + [right].compactMap { $0 }).forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    func height(for width: CGFloat) -> CGFloat { subviews.map(\.frame.height).max() ?? 0 }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        var x: CGFloat = 0
        for view in left {
            view.setFrameOrigin(CGPoint(x: x, y: ((size.height - view.frame.height) / 2).rounded()))
            x += view.frame.width + gap
        }
        right?.setFrameOrigin(CGPoint(x: size.width - right!.frame.width, y: ((size.height - right!.frame.height) / 2).rounded()))
    }
}

/// Something that opens a page in the browser when it's clicked.
private class Opens: NSView {
    let url: URL?
    init(_ url: URL?, says: String) {
        self.url = url
        super.init(frame: .zero)
        toolTip = url?.absoluteString
        setAccessibilityElement(true)
        setAccessibilityRole(url == nil ? .staticText : .link)
        setAccessibilityLabel(says)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { url != nil && super.hitTest(point) != nil ? self : super.hitTest(point) }
    override func mouseDown(with event: NSEvent) { if url == nil { super.mouseDown(with: event) } }
    override func mouseUp(with event: NSEvent) {
        guard let url, bounds.contains(convert(event.locationInWindow, from: nil)) else { return super.mouseUp(with: event) }
        NSWorkspace.shared.open(url)
    }
    override func accessibilityPerformPress() -> Bool { url.map { NSWorkspace.shared.open($0) } ?? false }
    override func resetCursorRects() { if url != nil { addCursorRect(bounds, cursor: .pointingHand) } }
}

/// Who and when.
private final class Header: NSView, Part {
    private let side: CGFloat, who: Opens, when: Opens?
    private let face: NSView, name: NSTextField, handle: NSTextField?, natural: CGFloat, isNobody: Bool

    init(_ author: Post.Author, _ picture: SavedPicture?, side: CGFloat, _ date: String?, _ page: URL?) {
        self.side = side
        who = Opens(author.page, says: "\(author.name) \(author.handle)")
        func label(_ text: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = font
            label.textColor = color
            label.lineBreakMode = .byTruncatingTail
            label.sizeToFit()
            return label
        }
        let small = NSFont.preferredFont(forTextStyle: .callout)
        name = label(author.name, .systemFont(ofSize: side > 30 ? 15 : 13, weight: .semibold), .labelColor)
        handle = author.handle.isEmpty ? nil : label(author.handle, small, .secondaryLabelColor)
        if let picture { face = picture } else {
            let image = NSImageView()
            image.image = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: side, weight: .regular))
            image.contentTintColor = .tertiaryLabelColor
            image.imageScaling = .scaleProportionallyUpOrDown
            face = image
        }
        isNobody = picture == nil
        natural = max(name.frame.width, handle?.frame.width ?? 0)
        when = date.map { text in
            let opens = Opens(page, says: text), words = label(text, small, .secondaryLabelColor)
            opens.addSubview(words)
            opens.setFrameSize(words.frame.size)
            return opens
        }
        super.init(frame: .zero)
        ([face, name] + [handle].compactMap { $0 }).forEach { who.addSubview($0) }
        addSubview(who)
        if let when { addSubview(when) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var words: CGFloat { name.frame.height + (handle.map { $0.frame.height + 1 } ?? 0) }
    func height(for width: CGFloat) -> CGFloat { max(side, words) }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        when?.setFrameOrigin(CGPoint(x: size.width - when!.frame.width, y: 0))
        let room = max(40, size.width - side - 8 - (when.map { $0.frame.width + 12 } ?? 0))
        let widest = min(room, natural)
        who.frame = CGRect(x: 0, y: 0, width: side + 6 + widest, height: size.height)
        face.frame = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: isNobody ? -side * 0.09 : 0, dy: isNobody ? -side * 0.09 : 0)   // symbols have a margin
        name.frame = CGRect(x: side + 6, y: 0, width: widest, height: name.frame.height)
        handle?.frame = CGRect(x: side + 6, y: name.frame.maxY + 1, width: widest, height: handle!.frame.height)
    }
}

/// The quoted post: all of it opens that post, except for what does something else.
private final class Quote: NSView, Part {
    private let inside: Part, url: URL?
    init(_ inside: Part, _ url: URL?) {
        self.inside = inside
        self.url = url
        super.init(frame: .zero)
        addSubview(inside)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    func height(for width: CGFloat) -> CGFloat { inside.height(for: width - 24) + 24 }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        inside.frame = CGRect(x: 12, y: 12, width: size.width - 24, height: size.height - 24)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10).stroke()
    }
    override func mouseDown(with event: NSEvent) { if url == nil { super.mouseDown(with: event) } }
    override func mouseUp(with event: NSEvent) {
        guard let url, bounds.contains(convert(event.locationInWindow, from: nil)) else { return super.mouseUp(with: event) }
        NSWorkspace.shared.open(url)
    }
    override func resetCursorRects() { if url != nil { addCursorRect(bounds, cursor: .pointingHand) } }
}

/// In place of a picture or video that couldn't be downloaded.
private final class Missing: NSView, Part {
    private let title: Tag, problem: Words?, again: Press, bar = NSProgressIndicator()
    /// Of downloading it again.
    var running: Progress? {
        didSet {
            bar.observedProgress = running
            bar.isHidden = running == nil
            again.isHidden = running != nil
            if running != nil { bar.startAnimation(nil) }
        }
    }
    init(_ media: Post.Media, _ retry: @escaping () -> Void) {
        title = Tag("exclamationmark.triangle", "This \(media.kind == .photo ? "photo" : "video") couldn’t be downloaded.")
        again = Press("Try Again", retry)
        let shape = NSMutableParagraphStyle()
        shape.alignment = .center
        problem = media.problem.flatMap { $0.isEmpty ? nil : Words(NSAttributedString(string: $0, attributes: [.font: NSFont.preferredFont(forTextStyle: .callout), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: shape])) }
        super.init(frame: .zero)
        bar.style = .bar
        bar.isHidden = true
        ([title, again, bar] + [problem].compactMap { $0 }).forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func height(for width: CGFloat) -> CGFloat { 12 + title.frame.height + 6 + (problem.map { $0.height(for: width - 24) + 6 } ?? 0) + again.frame.height + 12 }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        title.setFrameOrigin(CGPoint(x: ((size.width - title.frame.width) / 2).rounded(), y: 12))
        problem?.frame = CGRect(x: 12, y: title.frame.maxY + 6, width: size.width - 24, height: problem!.height(for: size.width - 24))
        again.setFrameOrigin(CGPoint(x: ((size.width - again.frame.width) / 2).rounded(), y: size.height - 12 - again.frame.height))
        let wide = min(240, size.width - 24)
        bar.frame = CGRect(x: ((size.width - wide) / 2).rounded(), y: again.frame.midY - 8, width: wide, height: 16)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.tertiarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
    }
}
