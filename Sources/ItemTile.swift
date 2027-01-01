import AppKit
import CoreImage
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// One saved item: a card showing the thing itself, its name, and what it is.
final class ItemTile: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("ItemTile")

    static func height(for width: CGFloat) -> CGFloat { cardHeight(for: width) + 8 + nameHeight + 2 + detailHeight }
    fileprivate static func cardHeight(for width: CGFloat) -> CGFloat { (width * 0.75).rounded() }
    fileprivate static let nameHeight: CGFloat = 32
    fileprivate static let detailHeight: CGFloat = 14

    private var tile: TileView { view as! TileView }
    private var requests: [QLThumbnailGenerator.Request] = []
    private var isArriving = false
    private static let pictures: NSCache<NSUUID, Picture> = {
        let cache = NSCache<NSUUID, Picture>()
        cache.countLimit = 300
        return cache
    }()

    override func loadView() { view = TileView() }

    override var isSelected: Bool { didSet { showSelection() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { showSelection() } }

    /// Something is about to be dropped into it.
    var isTarget = false { didSet { if isTarget != oldValue { showSelection() } } }

    private func showSelection() {
        tile.card.isSelected = isTarget || highlightState == .forSelection || (isSelected && highlightState != .forDeselection)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        requests.forEach(QLThumbnailGenerator.shared.cancel)
        requests = []
        representedObject = nil
        isTarget = false
        tile.alphaValue = 1
        tile.stopNaming()
    }

    /// Something that isn't saved yet: hovering, or on its way with its progress.
    func show(_ arrival: Arrival) {
        show(arrival.item, file: arrival.file, progress: arrival.progress)
        isArriving = true
        tile.isHovering = arrival.progress == nil
        let id = arrival.item.id
        if let image = arrival.image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            tile.card.content = .picture(Picture(image: image, style: .page))
        } else if let web = arrival.web {
            Stills.get(web) { [weak self] picture in
                guard let self, representedObject as? UUID == id, isArriving else { return }
                tile.card.content = .picture(picture)
            }
        }
    }

    /// The same outside the library, as something to look at.
    func preview(_ arrival: Arrival) {
        show(arrival)
        tile.isHovering = false
    }

    /// `inside`: for a folder, its first entries. `isVeiled`: blurred, also when only its folder is hidden.
    func show(_ item: Item, file: URL?, progress: Progress? = nil, inside: [Inside] = [], count: Int = 0, isVeiled: Bool = false) {
        representedObject = item.id
        tile.progress = progress
        tile.isHovering = false
        isArriving = false
        let type = Self.type(of: file)
        tile.name.stringValue = item.title
        tile.detail.stringValue = item.isGroup ? "\(count) items" : item.kind == .folder ? (count == 0 ? "Folder · Empty" : "Folder · \(count) \(count == 1 ? "item" : "items")")
            : item.linked != nil && file == nil ? "Original not found" : Self.detail(item, type)
        if item.note != nil { tile.detail.stringValue += " · Note" }
        // Nothing that says what it is where it can be read or heard by accident.
        tile.toolTip = isVeiled ? nil : item.note ?? item.url ?? item.title
        tile.setAccessibilityLabel(isVeiled ? "Hidden \(item.kind == .folder ? "folder" : "item")" : "\(item.title), \(tile.detail.stringValue)")
        tile.isVeiled = isVeiled
        tile.behind = item.kind == .folder ? 2 : 0   // also with fewer in it: that's how a folder is recognised
        tile.isStack = item.kind == .folder
        guard item.kind == .folder else { return fill(tile.card, item, file, isVeiled: isVeiled) }
        for (index, card) in ([tile.card] + tile.back).enumerated() {
            if inside.indices.contains(index) { fill(card, inside[index].item, inside[index].file, isVeiled: isVeiled || inside[index].item.isHidden); continue }
            card.shown = nil
            card.isVeiled = isVeiled
            card.content = index == 0 ? .emptyFolder : .empty
        }
    }
    struct Inside { let item: Item, file: URL? }

    private static func type(of file: URL?) -> UTType? { file.flatMap { try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType } }

    /// Shows the thing itself on a card.
    private func fill(_ card: CardView, _ item: Item, _ file: URL?, isVeiled: Bool) {
        let isNew = card.shown != item.id, type = Self.type(of: file)
        card.shown = item.id
        card.isVeiled = isVeiled
        switch item.kind {
        case .link where item.post != nil || item.page != nil:
            if let file { showPicture(card, item, file, type, isNew) } else { card.content = .text(item.snippet.flatMap { $0.isEmpty ? nil : $0 } ?? item.title) }
        case .link: card.content = .link(host: item.url.flatMap(URL.init)?.host() ?? item.url ?? "")
        case .text: card.content = .text(item.snippet ?? "")
        case .color: card.content = .color(item.nsColor)
        case .file: if let file { showPicture(card, item, file, type, isNew) } else { card.content = .empty }
        case .folder: card.content = .emptyFolder
        }
    }

    /// Lets the owner type a new name in the tile. `done` gets it, or nil if it stays.
    func rename(_ done: @escaping (String?) -> Void) { tile.startNaming(done) }

    /// The tile itself follows the pointer. AppKit's own version only knows items made of its standard image and text views.
    override var draggingImageComponents: [NSDraggingImageComponent] {
        guard let image = tile.picture() else { return super.draggingImageComponents }
        let component = NSDraggingImageComponent(key: .icon)
        component.contents = image
        component.frame = tile.bounds
        return [component]
    }

    private static func detail(_ item: Item, _ type: UTType?) -> String {
        switch item.kind {
        case .link where item.page != nil:
            let kind = item.page.flatMap(Page.Kind.init)?.name ?? "Web page"
            return item.bytes.map { "\(kind) · \($0.formatted(.byteCount(style: .file).locale(Locale(identifier: "en"))))" } ?? kind
        case .link: return item.post.map { $0 == Post.Site.x.rawValue ? "Post on X" : "Post on Reddit" } ?? "Link"
        case .text: return item.origin.map { "Text · \($0)" } ?? "Text"
        case .color: return "Color"
        case .folder: return "Folder"
        case .file:
            let kind = type?.localizedDescription.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "File"
            if item.linked != nil { return "Link · \(kind)" }
            return item.bytes.map { "\(kind) · \($0.formatted(.byteCount(style: .file).locale(Locale(identifier: "en"))))" } ?? kind
        }
    }

    private func showPicture(_ card: CardView, _ item: Item, _ file: URL, _ type: UTType?, _ isNew: Bool) {
        if let picture = Self.pictures.object(forKey: item.id as NSUUID) {
            card.content = .picture(picture)
            return
        }
        if isNew { card.content = .empty }   // else what it showed while it was being saved stays until the picture is ready
        guard LibraryFolder.isHere(file) else {   // only in iCloud so far: opening it downloads it, looking at the library doesn't
            var box = CGRect(x: 0, y: 0, width: 128, height: 128)
            if let icon = NSWorkspace.shared.icon(for: type ?? .data).cgImage(forProposedRect: &box, context: nil, hints: nil) { card.content = .picture(Picture(image: icon, style: .icon)) }
            return
        }
        // Folders and apps are recognised by their icon; everything else may have a preview.
        let isFolder = type?.conforms(to: .folder) == true || type?.conforms(to: .application) == true
        if isFolder { return showIcon(card, item, file) }
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 320, height: 320),
                                                   scale: view.window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        requests.append(request)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self, weak card] thumbnail, _ in
            DispatchQueue.main.async {
                guard let self, let card, card.shown == item.id else { return }
                guard let image = thumbnail?.cgImage else { return self.showIcon(card, item, file) }
                let fills = type?.conforms(to: .image) == true || type?.conforms(to: .movie) == true
                self.keep(Picture(image: image, style: fills ? .fill : .page), for: item, on: card)
            }
        }
    }

    private func showIcon(_ card: CardView, _ item: Item, _ file: URL) {
        var box = CGRect(x: 0, y: 0, width: 128, height: 128)
        guard let icon = NSWorkspace.shared.icon(forFile: file.path).cgImage(forProposedRect: &box, context: nil, hints: nil) else { return }
        keep(Picture(image: icon, style: .icon), for: item, on: card)
    }

    private func keep(_ picture: Picture, for item: Item, on card: CardView) {
        Self.pictures.setObject(picture, forKey: item.id as NSUUID)
        card.content = .picture(picture)
    }
}

final class Picture {
    enum Style { case fill, page, icon }
    let image: CGImage
    let style: Style
    init(image: CGImage, style: Style) { self.image = image; self.style = style }
}

final class TileView: NSView, NSTextFieldDelegate {
    let card = CardView()
    /// Behind the card of a folder: its next entries, of which the upper edges show.
    private(set) lazy var back = [CardView(), CardView()]
    var behind = 0 {
        didSet {
            guard behind != oldValue else { return }
            for (index, one) in back.enumerated() {
                if index >= behind { one.removeFromSuperview() } else if one.superview == nil { addSubview(one, positioned: .below, relativeTo: index == 0 ? card : back[0]) }
                one.isInStack = true
            }
            needsLayout = true
        }
    }
    var isStack = false { didSet { if isStack != oldValue { card.isInStack = isStack; needsLayout = true } } }
    private static let step: CGFloat = 8

    /// Instead of its words (the cards blur themselves).
    private let veil = NSImageView()
    var isVeiled = false {
        didSet {
            name.isHidden = isVeiled
            detail.isHidden = isVeiled
            veil.isHidden = !isVeiled
            needsLayout = true
        }
    }
    let name = NSTextField(wrappingLabelWithString: "")
    let detail = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    /// Not dropped yet: see-through, and outlined like a selected one.
    var isHovering = false {
        didSet {
            guard isHovering != oldValue else { return }
            card.isSelected = isHovering
            fade()
        }
    }
    private func fade() {
        card.alphaValue = isHovering || progress != nil ? 0.6 : 1
        name.alphaValue = isHovering ? 0.6 : 1
        detail.alphaValue = name.alphaValue
    }
    /// Of the saving. Nil once it's saved.
    var progress: Progress? {
        didSet {
            guard progress !== oldValue else { return }
            bar.isHidden = true
            bar.observedProgress = progress
            fade()
            guard let progress else { return bar.stopAnimation(nil) }
            // Most things are saved before a bar could be read.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.progress === progress else { return }
                bar.isHidden = false
                bar.startAnimation(nil)
            }
        }
    }

    override var isFlipped: Bool { true }

    // With another app in front, one press selects or drags at once, as in Finder, and a drag leaves this window where it is.
    // macOS asks the view under the pointer, so that has to be the tile and not one of its parts.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return isNaming && hit.isDescendant(of: name) ? hit : self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }

    init() {
        super.init(frame: .zero)
        name.font = .systemFont(ofSize: 12, weight: .medium)
        name.alignment = .center
        name.maximumNumberOfLines = 2
        name.lineBreakMode = .byWordWrapping
        name.cell?.truncatesLastVisibleLine = true
        name.isSelectable = false
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        detail.lineBreakMode = .byTruncatingTail
        bar.style = .bar
        bar.isHidden = true
        veil.imageScaling = .scaleNone
        veil.isHidden = true
        name.delegate = self
        [card, name, detail, veil, bar].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        // A stack takes the same room as a single card: the front one is a little lower for the edges behind it.
        let height = ItemTile.cardHeight(for: bounds.width), down = isStack ? Self.step * 2 : 0
        card.frame = CGRect(x: 0, y: down, width: bounds.width, height: height - down)
        for (index, one) in back.prefix(behind).enumerated() {
            let in_ = Self.step * CGFloat(index + 1)
            one.frame = CGRect(x: in_, y: down - in_, width: bounds.width - in_ * 2, height: height - down)
        }
        bar.frame = CGRect(x: 14, y: card.frame.maxY - 24, width: bounds.width - 28, height: 12)
        // The detail line follows the name, so one-line names don't leave a gap.
        let nameHeight = min(ItemTile.nameHeight, name.sizeThatFits(CGSize(width: bounds.width - 8, height: 100)).height)
        name.frame = CGRect(x: 4, y: card.frame.maxY + 8, width: bounds.width - 8, height: nameHeight)
        detail.frame = CGRect(x: 4, y: name.frame.maxY + 2, width: bounds.width - 8, height: ItemTile.detailHeight)
        if isNaming { name.frame = CGRect(x: 4, y: card.frame.maxY + 6, width: bounds.width - 8, height: 20) }
        guard isVeiled else { return }
        veil.frame = CGRect(x: 0, y: card.frame.maxY + 1, width: bounds.width, height: bounds.height - card.frame.maxY)
        let middle = bounds.width / 2
        effectiveAppearance.performAsCurrentDrawingAppearance {
            veil.image = Blur.words(veil.frame.size, [CGRect(x: middle * 0.5, y: 11, width: middle, height: 9), CGRect(x: middle * 0.7, y: 27, width: middle * 0.6, height: 7)])
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if isVeiled { needsLayout = true }
    }

    // MARK: Naming

    private var named: ((String?) -> Void)?
    private var isNaming: Bool { named != nil }
    func startNaming(_ done: @escaping (String?) -> Void) {
        guard !isVeiled, let window else { return done(nil) }
        named = done
        before = name.stringValue
        name.isEditable = true
        name.drawsBackground = true
        name.backgroundColor = .textBackgroundColor
        name.maximumNumberOfLines = 1
        needsLayout = true
        layoutSubtreeIfNeeded()
        window.makeFirstResponder(name)
        name.currentEditor()?.selectAll(nil)
    }
    private var before = ""
    func stopNaming(_ keeps: Bool = false) {
        guard let done = named else { return }
        named = nil
        let new = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        name.abortEditing()
        name.isEditable = false
        name.isSelectable = false
        name.drawsBackground = false
        name.maximumNumberOfLines = 2
        let isNew = keeps && !new.isEmpty && new != before
        name.stringValue = isNew ? new : before
        needsLayout = true
        done(isNew ? new : nil)
    }
    func controlTextDidEndEditing(_ notification: Notification) { stopNaming(true) }   // ⏎, or a click elsewhere
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        stopNaming()
        return true
    }

    /// Drawn from the layers, because the card's picture exists only there.
    func picture() -> NSImage? {
        let scale = window?.backingScaleFactor ?? 2
        guard let layer, let context = CGContext(
            data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        if layer.contentsAreFlipped() { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
        layer.render(in: context)
        return context.makeImage().map { NSImage(cgImage: $0, size: bounds.size) }
    }
}

/// The rounded picture area of a tile.
final class CardView: NSView {
    enum Content {
        case empty, emptyFolder, picture(Picture), link(host: String), text(String), color(NSColor)
    }

    var content: Content = .empty { didSet { contentChanged() } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    /// The item on it. Pictures that arrive late are for this one or for none.
    var shown: UUID?
    /// Nothing behind it shows through.
    var isInStack = false { didSet { if isInStack != oldValue { needsDisplay = true } } }
    /// Blurred beyond recognition. A picture of its own, not a filter: that would be missing from the picture that is dragged.
    var isVeiled = false { didSet { if isVeiled != oldValue { contentChanged() } } }

    private static let radius: CGFloat = 10
    private let clip = CALayer()      // holds the picture, cut to the card's corners
    private let picture = CALayer()
    private let outline = CALayer()   // above the picture
    private let symbol = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        clip.masksToBounds = true
        for layer in [clip, outline] { layer.cornerRadius = Self.radius; layer.cornerCurve = .continuous }
        clip.addSublayer(picture)
        outline.zPosition = 1
        label.isSelectable = false
        label.cell?.truncatesLastVisibleLine = true
        [symbol, label].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    private static let link = NSImage(systemSymbolName: "link", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 30, weight: .medium))
    private static let folder = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 34, weight: .regular))

    private func contentChanged() {
        symbol.isHidden = true
        label.isHidden = true
        if case .emptyFolder = content { symbol.image = Self.folder; symbol.contentTintColor = .tertiaryLabelColor } else { symbol.image = Self.link; symbol.contentTintColor = .controlAccentColor }
        switch content {
        case .emptyFolder: symbol.isHidden = false
        case .link(let host):
            symbol.isHidden = false
            label.isHidden = false
            label.stringValue = host
            label.font = .systemFont(ofSize: 11, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.alignment = .center
            label.maximumNumberOfLines = 1
        case .text(let text):
            label.isHidden = false
            label.stringValue = text
            label.font = .systemFont(ofSize: 11)
            label.textColor = .labelColor
            label.alignment = .natural
            label.maximumNumberOfLines = 0
        case .empty, .picture, .color: break
        }
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if clip.superlayer == nil { layer?.insertSublayer(clip, at: 0); layer?.addSublayer(outline) }
        clip.frame = bounds
        outline.frame = bounds
        layoutPicture()
        CATransaction.commit()
        let isEmpty = if case .emptyFolder = content { true } else { false }
        if !symbol.isHidden {
            let size = symbol.intrinsicContentSize
            symbol.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: (bounds.midY - size.height / 2 - (isEmpty ? 0 : 10)).rounded(),
                                  width: size.width, height: size.height)
            label.frame = CGRect(x: 10, y: symbol.frame.maxY + 8, width: bounds.width - 20, height: 15)
        } else {
            label.frame = bounds.insetBy(dx: 12, dy: 10)
        }
        for part in [symbol, label] { part.alphaValue = isVeiled ? 0 : 1 }
        if isVeiled { needsDisplay = true }   // what is blurred has its size now
    }

    private func layoutPicture() {
        guard case .picture(let shown) = content else { return }
        let size = CGSize(width: shown.image.width, height: shown.image.height)
        switch shown.style {
        case .fill:
            picture.contentsGravity = .resizeAspectFill
            picture.frame = bounds
        case .page:
            let room = bounds.insetBy(dx: 14, dy: 12)
            let scale = min(room.width / size.width, room.height / size.height)
            let fitted = CGSize(width: size.width * scale, height: size.height * scale)
            picture.contentsGravity = .resize
            picture.frame = CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
                                   width: fitted.width, height: fitted.height).integral
            picture.shadowPath = CGPath(rect: picture.bounds, transform: nil)
        case .icon:
            let side = min(72, bounds.height - 24)
            picture.contentsGravity = .resizeAspect
            picture.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side).integral
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var fill = NSColor.quaternarySystemFill
        picture.contents = nil
        picture.shadowOpacity = 0
        switch content {
        case .text: fill = .textBackgroundColor
        case .color(let color): fill = color
        case .picture(let shown):
            picture.contents = shown.image
            if shown.style == .page {
                picture.shadowOpacity = 0.25
                picture.shadowRadius = 2
                picture.shadowOffset = CGSize(width: 0, height: 1)
            }
        case .empty, .emptyFolder, .link: break
        }
        layer?.cornerRadius = Self.radius
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = isInStack ? NSColor.windowBackgroundColor.cgColor : nil
        clip.backgroundColor = isVeiled ? nil : fill.cgColor
        clip.contents = nil
        picture.isHidden = isVeiled
        if isVeiled, bounds.width > 1 {
            clip.contents = Blur.picture(bounds.size, strength: max(bounds.width, bounds.height) * 0.45, fill: fill, isClosed: true, film: .systemGray.withAlphaComponent(0.35)) { drawContent() }?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        outline.borderColor = (isSelected ? NSColor.controlAccentColor : .separatorColor).cgColor
        outline.borderWidth = isSelected ? 3 : 1
    }

    /// The same as the layers show, to be blurred.
    private func drawContent() {
        switch content {
        case .picture(let shown):
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            var place = picture.frame
            if shown.style != .page {   // fills its place, or fits in it
                let size = CGSize(width: shown.image.width, height: shown.image.height), ways = [place.width / size.width, place.height / size.height]
                let scale = shown.style == .fill ? ways.max()! : ways.min()!
                place = CGRect(x: place.midX - size.width * scale / 2, y: place.midY - size.height * scale / 2, width: size.width * scale, height: size.height * scale)
            }
            context.saveGState()
            context.translateBy(x: place.minX, y: place.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(shown.image, in: CGRect(origin: .zero, size: place.size))
            context.restoreGState()
        case .text: label.cell?.draw(withFrame: label.frame, in: label)
        case .link:
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: symbol.frame).fill()
            label.cell?.draw(withFrame: label.frame, in: label)
        case .emptyFolder:
            NSColor.tertiaryLabelColor.setFill()
            symbol.frame.fill()
        case .empty, .color: break
        }
    }
}

/// Makes things unrecognisable: only a soft mix of their colours is left. Drawn at a quarter of the size first, which alone loses every letter
/// and face, and then blurred over half of its width, so that no shape and no line of a text is left either.
enum Blur {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Instead of words: always the same, as even a blurred title tells how long it is.
    static func words(_ size: CGSize, _ lines: [CGRect]) -> NSImage? {
        picture(size, strength: 6) {
            NSColor.labelColor.withAlphaComponent(0.4).setFill()
            for line in lines { NSBezierPath(roundedRect: line, xRadius: line.height / 2, yRadius: line.height / 2).fill() }
        }
    }

    /// `strength`: in points. `isClosed`: goes on up to its edges, instead of fading out there. `film`: over all of it.
    static func picture(_ size: CGSize, strength: CGFloat, fill: NSColor? = nil, isClosed: Bool = false, film: NSColor? = nil, _ draw: () -> Void) -> NSImage? {
        let scale: CGFloat = 0.25, width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 1, height > 1, let small = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        small.interpolationQuality = .medium
        small.translateBy(x: 0, y: CGFloat(height))
        small.scaleBy(x: CGFloat(width) / size.width, y: -CGFloat(height) / size.height)   // exactly full: a half-empty edge would spread
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: small, flipped: true)
        if let fill { fill.setFill(); CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8).fill(using: .sourceOver) }
        draw()
        if let film { film.setFill(); CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8).fill(using: .sourceOver) }
        NSGraphicsContext.restoreGraphicsState()
        guard let drawn = small.makeImage() else { return nil }
        let area = CGRect(x: 0, y: 0, width: width, height: height), sharp = CIImage(cgImage: drawn)
        let soft = (isClosed ? sharp.clampedToExtent() : sharp).applyingGaussianBlur(sigma: strength * scale).cropped(to: area)
        return context.createCGImage(soft, from: area).map { NSImage(cgImage: $0, size: size) }
    }
}
