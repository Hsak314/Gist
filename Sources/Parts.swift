import AppKit
import AVKit
import ImageIO

// What a saved page (PageView) and a saved post (PostView) are drawn with: macOS's own text, pictures and players. Each part knows its
// height for a width, and they're put below each other.

protocol Part: NSView { func height(for width: CGFloat) -> CGFloat }

/// Parts below each other in a column, scrolling. Every height is known before anything is drawn, so the scroll bar never jumps.
class PartsView: NSScrollView {
    let folder: URL
    let whole = Below(), paper = Paper()
    private(set) var pictures: [SavedPicture] = [], films: [Film] = []
    private var places: [CGRect] = [], filmPlaces: [CGRect] = []
    /// Room above the first part.
    var above: CGFloat { 24 }
    var below: CGFloat { 48 }
    static let widest: CGFloat = 680

    init(folder: URL, size: CGSize) {
        self.folder = folder
        super.init(frame: CGRect(origin: .zero, size: size))
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        hasVerticalScroller = true
        documentView = paper
        paper.addSubview(whole)
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Shows these instead of what was there.
    func show(_ parts: [Part], gap: CGFloat) {
        whole.gap = gap
        whole.parts = parts
        (width, full) = (0, .zero)   // tile() has run already, without them
        tile()
    }
    func forget() {
        stop()
        (pictures, films, named) = ([], [], [])
    }

    // MARK: Taking parts out (Cut.swift)

    private var named: [(part: Part, name: String)] = []
    /// What it's called when it's taken out.
    @discardableResult func name(_ part: Part, _ name: String?) -> Part {
        if let name { named.append((part, name)) }
        return part
    }
    /// Puts its parts together again, without these.
    func rebuild(without cut: [[String]]) {}
    /// `closing`: the part that was just taken out, before.
    func show(without cut: [[String]], closing part: CutPart? = nil) {
        let top = contentView.bounds.minY, height = whole.frame.height
        let open = Dictionary(pictures.compactMap { one in one.dragPicture.map { (one.file, $0) } } + films.compactMap { one in one.dragPicture.map { (one.file, $0) } }, uniquingKeysWith: { first, _ in first })
        forget()
        rebuild(without: cut)
        pictures.forEach { one in open[one.file].map(one.show) }   // at once, without opening them again
        films.forEach { one in open[one.file].map(one.show) }
        if top > 0 { scroll(to: top) }
        layoutSubtreeIfNeeded()
        guard let part else { return }
        // What is below comes up. At the end of the page there isn't enough of it, and what is above comes down.
        // They part where the lower end of it is now: the space between two parts isn't the same everywhere, and nothing may be cut in two.
        let down = top - contentView.bounds.minY, up = height - whole.frame.height - down, width = contentView.frame.width, edge = min(max(part.rect.maxY - up, 0), bounds.height)
        let above = CGRect(x: 0, y: 0, width: width, height: edge), below = CGRect(x: 0, y: edge, width: width, height: bounds.height - edge)
        let pictures = (down > 1 ? picture(at: above) : nil, picture(at: below))   // both before either lies over the page
        Closing(pictures.0, over: above, by: -down, in: self, above: contentView, backgroundColor)
        Closing(pictures.1, over: below, by: up, in: self, above: contentView, backgroundColor)
    }

    func picture(_ media: Post.Media, _ description: String?, corner: CGFloat, tallest: CGFloat = .infinity) -> SavedPicture {
        let part = SavedPicture(folder.appending(path: media.file ?? ""), media, description, corner: corner, tallest: tallest)
        pictures.append(part)
        return part
    }
    func film(_ media: Post.Media, tallest: CGFloat = 620) -> Film {
        let film = Film(folder.appending(path: media.file ?? ""), media, tallest: tallest)
        films.append(film)
        return film
    }

    // MARK: Placing them

    private var width: CGFloat = 0
    private(set) var full = CGSize.zero   // how high everything is in all of its width
    private func column(in width: CGFloat) -> CGFloat { min(Self.widest, width - 40) }
    override func tile() {
        // A scroll bar that always shows takes room, so only where there is something to scroll. AppKit's own way of hiding it can go back and forth:
        // without it pictures are larger, and then it's needed.
        if bounds.width > 60 {
            if full.width != bounds.width {
                full = CGSize(width: bounds.width, height: whole.height(for: column(in: bounds.width)) + above + below)
                width = 0   // measuring left the texts arranged for that
            }
            if hasVerticalScroller != (full.height > bounds.height) { hasVerticalScroller.toggle() }
        }
        super.tile()
        guard contentSize.width != width, contentSize.width > 60 else { return }
        // What is at the top stays there.
        let top = contentView.bounds.minY - whole.frame.minY, at = whole.parts.last { $0.frame.minY <= top }
        let into = at.map { $0.frame.height > 0 ? (top - $0.frame.minY) / $0.frame.height : 0 }
        width = contentSize.width
        let column = column(in: width), height = whole.height(for: column)
        paper.setFrameSize(CGSize(width: width, height: max(height + above + below, contentSize.height)))
        whole.frame = CGRect(x: ((width - column) / 2).rounded(), y: above, width: column, height: height)
        places = pictures.map { $0.convert($0.bounds, to: paper) }
        filmPlaces = films.map { $0.convert($0.bounds, to: paper) }
        if let at, let into, top > 0 { scroll(to: whole.frame.minY + at.frame.minY + into * at.frame.height) }
        scrolled()
    }
    func scroll(to y: CGFloat) {
        contentView.scroll(to: CGPoint(x: 0, y: max(0, min(y, paper.frame.height - contentSize.height))))
        reflectScrolledClipView(contentView)
    }
    /// Only pictures near what is seen are kept open: a comic can have a thousand.
    @objc private func scrolled() {
        let seen = contentView.bounds, near = seen.insetBy(dx: 0, dy: -seen.height * 1.5), far = seen.insetBy(dx: 0, dy: -seen.height * 4)
        for (picture, place) in zip(pictures, places) {
            if place.intersects(near) { picture.load() } else if !place.intersects(far) { picture.unload() }
        }
        guard !films.isEmpty else { return }
        for (film, place) in zip(films, filmPlaces) where place.intersects(near) { film.loadStill() }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rested), object: nil)
        perform(#selector(rested), with: nil, afterDelay: 0.15, inModes: [.common])
    }
    /// macOS's player takes long to make, so never while it scrolls. Until then, its first picture is there.
    @objc private func rested() {
        let seen = contentView.bounds
        for (film, place) in zip(films, filmPlaces) where place.intersects(seen) { film.load() }
    }
    func stop() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        films.forEach { $0.stop() }
    }

    override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
        if event.modifierFlags.contains(.shift) { pageUp(nil) } else { pageDown(nil) }
    }
}

extension PartsView: Cuttable {
    /// The smallest there.
    func part(at point: CGPoint, then: @escaping (CutPart?) -> Void) {
        var best: CutPart?
        func look(_ rect: CGRect, _ name: String) {
            guard rect.contains(point), best.map({ rect.width * rect.height < $0.rect.width * $0.rect.height }) ?? true else { return }
            best = CutPart(rect: rect, names: [name])
        }
        for (part, name) in named { look(convert(part.bounds, from: part), name) }
        func words(_ view: NSView) {
            for one in view.subviews where convert(one.bounds, from: one).contains(point) {
                if let text = one as? Words { if let (rect, name) = text.part(at: text.convert(point, from: self)) { look(convert(rect, from: text), name) } } else { words(one) }
            }
        }
        words(whole)
        then(best)
    }
    func picture(of rect: CGRect, then: @escaping (CGImage?) -> Void) { then(picture(at: rect)) }
}
extension NSAttributedString.Key { static let cutPart = NSAttributedString.Key("GistPart") }

/// A scroll view never takes the keys itself, it gives them to what it shows. From here they come back up to it.
final class Paper: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
}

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
final class Box: NSView, Part {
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

final class Line: NSView, Part {
    func height(for width: CGFloat) -> CGFloat { 9 }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: 0, y: 4, width: bounds.width, height: 1).fill()
    }
}

/// A picture, open only while it's near what is seen.
final class SavedPicture: NSView, Part, HoldsFile {
    let file: URL
    var dragPicture: NSImage? { view.image }
    private let size: CGSize, view = NSImageView(), corner: CGFloat, tallest: CGFloat
    var action: (() -> Void)? { didSet { window?.invalidateCursorRects(for: self) } }
    /// Cut to fill its place.
    var fills = false
    private var isOpen = false, count = 0
    var isLoaded: Bool { view.image != nil }

    init(_ file: URL, _ media: Post.Media, _ description: String?, corner: CGFloat, tallest: CGFloat = .infinity) {
        self.file = file
        self.corner = corner
        self.tallest = tallest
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
        let shown = min(width, size.width, tallest * size.width / size.height)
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
    func show(_ image: NSImage) {
        isOpen = true
        count += 1
        view.image = image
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

/// In place of a picture or video that is on its way.
final class Coming: NSView, Part {
    private let shape: CGSize, tallest: CGFloat
    init(_ media: Post.Media, tallest: CGFloat = 620) {
        shape = media.kind == .audio ? CGSize(width: 600, height: 54) : CGSize(width: media.width ?? 16, height: media.height ?? 9)
        self.tallest = tallest
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
    func height(for width: CGFloat) -> CGFloat { max(1, min(tallest, (width * shape.height / max(shape.width, 1)).rounded())) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternarySystemFill.setFill()
        let wide = min(bounds.width, (bounds.height * shape.width / max(shape.height, 1)).rounded())
        NSBezierPath(roundedRect: CGRect(x: ((bounds.width - wide) / 2).rounded(), y: 0, width: wide, height: bounds.height), xRadius: 10, yRadius: 10).fill()
    }
}

/// A video or sound in macOS's own player.
final class Film: NSView, Part, HoldsFile {
    let file: URL
    var dragPicture: NSImage? { still.image }
    private let media: Post.Media, tallest: CGFloat, still = NSImageView()
    private var player: AVPlayerView?, stills: AVAssetImageGenerator?
    init(_ file: URL, _ media: Post.Media, tallest: CGFloat) {
        self.file = file
        self.media = media
        self.tallest = tallest
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        still.imageScaling = .scaleProportionallyUpOrDown
        still.autoresizingMask = [.width, .height]
        addSubview(still)
    }
    required init?(coder: NSCoder) { fatalError() }
    func height(for width: CGFloat) -> CGFloat { media.kind == .audio ? 54 : min(tallest, (width * CGFloat((media.height ?? 9) / max(media.width ?? 16, 1))).rounded()) }
    func show(_ image: NSImage) { still.image = image }
    /// Its first picture, until the player is there.
    func loadStill() {
        guard stills == nil, player == nil, media.kind == .video else { return }
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 1400, height: 1400)
        stills = maker
        maker.generateCGImageAsynchronously(for: .zero) { [weak self] picture, _, _ in
            guard let picture else { return }
            DispatchQueue.main.async { self?.still.image = NSImage(cgImage: picture, size: .zero) }
        }
    }
    func load() {
        guard player == nil else { return }
        let view = AVPlayerView.saved(file)
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        player = view
    }
    /// A click before the player was there.
    override func mouseUp(with event: NSEvent) {
        guard player == nil else { return super.mouseUp(with: event) }
        load()
        player?.player?.play()
    }
    func stop() {
        stills?.cancelAllCGImageGeneration()
        player?.player?.pause()
        player?.player = nil
    }
}

// MARK: Text

/// Text to read and select. Selecting goes on as far as there is only text.
final class Words: NSTextView, Part, NSTextViewDelegate {
    private var known: (width: CGFloat, height: CGFloat)?
    var isRightToLeft = false
    /// Only its links take clicks; whatever is around it gets the others.
    var givesWay = false { didSet { isSelectable = !givesWay } }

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
    /// The paragraph or table there, and what it's called when it's taken out.
    func part(at point: CGPoint) -> (rect: CGRect, name: String)? {
        guard let container = textContainer, let manager = layoutManager, let storage = textStorage, storage.length > 0 else { return nil }
        let at = min(manager.characterIndexForGlyph(at: manager.glyphIndex(for: point, in: container)), storage.length - 1)
        var range = NSRange()
        guard let name = storage.attribute(.cutPart, at: at, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) as? String else { return nil }
        var rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
        (rect.origin.x, rect.size.width) = (0, bounds.width)
        return rect.insetBy(dx: 0, dy: -3).contains(point) ? (rect, name) : nil
    }
    private func link(at point: NSPoint) -> Any? {
        guard let container = textContainer, let manager = layoutManager, manager.numberOfGlyphs > 0 else { return nil }
        let glyph = manager.glyphIndex(for: point, in: container)
        guard manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(point) else { return nil }
        return textStorage?.attribute(.link, at: manager.characterIndexForGlyph(at: glyph), effectiveRange: nil)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard givesWay, let superview else { return super.hitTest(point) }
        return link(at: convert(point, from: superview)) == nil ? nil : super.hitTest(point)
    }
    override func mouseDown(with event: NSEvent) { if !givesWay { super.mouseDown(with: event) } }
    override func mouseUp(with event: NSEvent) {
        guard givesWay else { return super.mouseUp(with: event) }
        if let link = link(at: convert(event.locationInWindow, from: nil)) { _ = textView(self, clickedOnLink: link, at: 0) }
    }
    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let address = (link as? URL)?.absoluteString ?? link as? String { PageView.open(address) }
        return true
    }
}
