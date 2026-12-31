import AppKit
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
    private var request: QLThumbnailGenerator.Request?
    private var isNew = true, isArriving = false
    private static let pictures: NSCache<NSUUID, Picture> = {
        let cache = NSCache<NSUUID, Picture>()
        cache.countLimit = 300
        return cache
    }()

    override func loadView() { view = TileView() }

    override var isSelected: Bool { didSet { showSelection() } }
    override var highlightState: NSCollectionViewItem.HighlightState { didSet { showSelection() } }

    private func showSelection() {
        tile.card.isSelected = highlightState == .forSelection || (isSelected && highlightState != .forDeselection)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
        representedObject = nil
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

    func show(_ item: Item, file: URL?, progress: Progress? = nil) {
        isNew = representedObject as? UUID != item.id
        representedObject = item.id
        tile.progress = progress
        tile.isHovering = false
        isArriving = false
        let type = file.flatMap { try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType }
        tile.name.stringValue = item.title
        tile.detail.stringValue = item.linked != nil && file == nil ? "Original not found" : Self.detail(item, type)
        tile.toolTip = item.url ?? item.title
        tile.setAccessibilityLabel("\(item.title), \(tile.detail.stringValue)")
        switch item.kind {
        case .link where item.post != nil || item.page != nil:
            if let file { showPicture(item, file, type) } else { tile.card.content = .text(item.snippet.flatMap { $0.isEmpty ? nil : $0 } ?? item.title) }
        case .link: tile.card.content = .link(host: item.url.flatMap(URL.init)?.host() ?? item.url ?? "")
        case .text: tile.card.content = .text(item.snippet ?? "")
        case .color: tile.card.content = .color(item.nsColor)
        case .file: if let file { showPicture(item, file, type) } else { tile.card.content = .empty }
        }
    }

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
        case .file:
            let kind = type?.localizedDescription.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "File"
            if item.linked != nil { return "Link · \(kind)" }
            return item.bytes.map { "\(kind) · \($0.formatted(.byteCount(style: .file).locale(Locale(identifier: "en"))))" } ?? kind
        }
    }

    private func showPicture(_ item: Item, _ file: URL, _ type: UTType?) {
        if let picture = Self.pictures.object(forKey: item.id as NSUUID) {
            tile.card.content = .picture(picture)
            return
        }
        if isNew { tile.card.content = .empty }   // else what it showed while it was being saved stays until the picture is ready
        guard LibraryFolder.isHere(file) else {   // only in iCloud so far: opening it downloads it, looking at the library doesn't
            var box = CGRect(x: 0, y: 0, width: 128, height: 128)
            if let icon = NSWorkspace.shared.icon(for: type ?? .data).cgImage(forProposedRect: &box, context: nil, hints: nil) { tile.card.content = .picture(Picture(image: icon, style: .icon)) }
            return
        }
        // Folders and apps are recognised by their icon; everything else may have a preview.
        let isFolder = type?.conforms(to: .folder) == true || type?.conforms(to: .application) == true
        if isFolder { return showIcon(item, file) }
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 320, height: 320),
                                                   scale: view.window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        self.request = request
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            DispatchQueue.main.async {
                guard let self, self.representedObject as? UUID == item.id else { return }
                guard let image = thumbnail?.cgImage else { return self.showIcon(item, file) }
                let fills = type?.conforms(to: .image) == true || type?.conforms(to: .movie) == true
                self.keep(Picture(image: image, style: fills ? .fill : .page), for: item)
            }
        }
    }

    private func showIcon(_ item: Item, _ file: URL) {
        var box = CGRect(x: 0, y: 0, width: 128, height: 128)
        guard let icon = NSWorkspace.shared.icon(forFile: file.path).cgImage(forProposedRect: &box, context: nil, hints: nil) else { return }
        keep(Picture(image: icon, style: .icon), for: item)
    }

    private func keep(_ picture: Picture, for item: Item) {
        Self.pictures.setObject(picture, forKey: item.id as NSUUID)
        tile.card.content = .picture(picture)
    }
}

final class Picture {
    enum Style { case fill, page, icon }
    let image: CGImage
    let style: Style
    init(image: CGImage, style: Style) { self.image = image; self.style = style }
}

final class TileView: NSView {
    let card = CardView()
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
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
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
        [card, name, detail, bar].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        card.frame = CGRect(x: 0, y: 0, width: bounds.width, height: ItemTile.cardHeight(for: bounds.width))
        bar.frame = CGRect(x: 14, y: card.frame.maxY - 24, width: bounds.width - 28, height: 12)
        // The detail line follows the name, so one-line names don't leave a gap.
        let nameHeight = min(ItemTile.nameHeight, name.sizeThatFits(CGSize(width: bounds.width - 8, height: 100)).height)
        name.frame = CGRect(x: 4, y: card.frame.maxY + 8, width: bounds.width - 8, height: nameHeight)
        detail.frame = CGRect(x: 4, y: name.frame.maxY + 2, width: bounds.width - 8, height: ItemTile.detailHeight)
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
        case empty, picture(Picture), link(host: String), text(String), color(NSColor)
    }

    var content: Content = .empty { didSet { contentChanged() } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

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
        symbol.image = NSImage(systemSymbolName: "link", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 30, weight: .medium))
        symbol.contentTintColor = .controlAccentColor
        label.isSelectable = false
        label.cell?.truncatesLastVisibleLine = true
        [symbol, label].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func contentChanged() {
        symbol.isHidden = true
        label.isHidden = true
        switch content {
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
        if case .link = content {
            let size = symbol.intrinsicContentSize
            symbol.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: (bounds.midY - size.height / 2 - 10).rounded(),
                                  width: size.width, height: size.height)
            label.frame = CGRect(x: 10, y: symbol.frame.maxY + 8, width: bounds.width - 20, height: 15)
        } else {
            label.frame = bounds.insetBy(dx: 12, dy: 10)
        }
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
        case .empty, .link: break
        }
        clip.backgroundColor = fill.cgColor
        outline.borderColor = (isSelected ? NSColor.controlAccentColor : .separatorColor).cgColor
        outline.borderWidth = isSelected ? 3 : 1
    }
}
