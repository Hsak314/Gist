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
    private var isArriving = false, loads: [Task<Void, Never>] = []
    private final class Kept { let art: Art; init(_ art: Art) { self.art = art } }
    private static let arts: NSCache<NSUUID, Kept> = {
        let cache = NSCache<NSUUID, Kept>()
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
        stopLoading()
        representedObject = nil
        isTarget = false
        tile.alphaValue = 1
        tile.stopNaming()
    }

    /// Something that isn't saved yet: hovering, or on its way with its progress.
    func show(_ arrival: Arrival) {
        show(arrival.item, file: arrival.file, content: nil, progress: arrival.progress)
        isArriving = true
        tile.isHovering = arrival.progress == nil
        let id = arrival.item.id
        func put(_ picture: Picture?) {
            if var post = arrival.post {
                if let picture { post.media = [picture] }
                name(after: post)
                tile.card.content = .post(post)
            } else if let picture { tile.card.content = arrival.item.page == nil ? .photo(picture) : Self.art(ofPage: arrival.item, picture) }
        }
        put(arrival.image?.cgImage(forProposedRect: nil, context: nil, hints: nil).map(Picture.init))
        if let web = arrival.web {
            Stills.get(web) { [weak self] picture in
                guard let self, representedObject as? UUID == id, isArriving else { return }
                put(picture)
            }
        }
    }

    /// The same outside the library, as something to look at.
    func preview(_ arrival: Arrival) {
        show(arrival)
        tile.isHovering = false
    }

    /// `inside`: for a folder, its first entries. `isVeiled`: blurred, also when only its folder is hidden.
    func show(_ item: Item, file: URL?, content: URL?, progress: Progress? = nil, inside: [Inside] = [], count: Int = 0, isVeiled: Bool = false) {
        let isNew = representedObject as? UUID != item.id
        stopLoading()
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
        guard item.kind == .folder else {
            return load(item, file, content, isNew) { [weak self] art in
                if case .post(let post) = art { self?.name(after: post) }
                self?.tile.card.content = art
            }
        }
        var arts = inside.map { _ in Art.empty }
        func put() { tile.card.content = item.isGroup ? .pile(arts) : .folder(arts) }
        put()
        for (index, one) in inside.enumerated() where !one.item.isHidden && !isVeiled {
            if one.item.kind == .folder { arts[index] = .folder([]); continue }
            load(one.item, one.file, one.content, true) { arts[index] = $0; put() }
        }
        put()
    }
    struct Inside { let item: Item, file: URL?, content: URL }

    /// A post's own words are on its tile already: below it is who wrote it.
    private func name(after post: PostFace) { if !post.name.isEmpty { tile.name.stringValue = post.name } }

    private static func type(of file: URL?) -> UTType? { file.flatMap { try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType } }

    // MARK: What it looks like

    private func stopLoading() { loads.forEach { $0.cancel() }; loads = [] }

    /// Gives what is known at once, and then the picture of it. `isNew`: else what it showed while it was being saved stays until that is there.
    private func load(_ item: Item, _ file: URL?, _ content: URL?, _ isNew: Bool, _ show: @escaping (Art) -> Void) {
        if let kept = Self.arts.object(forKey: item.id as NSUUID) { return show(kept.art) }
        let scale = view.window?.backingScaleFactor ?? 2
        func later(_ make: @escaping @Sendable () async -> Art?) {
            loads.append(Task { @MainActor in
                let art = await Task.detached(priority: .userInitiated, operation: make).value
                guard !Task.isCancelled, let art else { return }
                Self.arts.setObject(Kept(art), forKey: item.id as NSUUID)
                show(art)
            })
        }
        switch item.kind {
        case .text: show(.text(item.snippet ?? ""))
        case .color: show(.color(item.nsColor))
        case .folder: show(.folder([]))
        case .link where item.post != nil:
            if isNew { show(.post(PostFace(site: Post.Site(rawValue: item.post!) ?? .x, name: "", handle: "", title: nil, text: item.snippet ?? item.title))) }
            guard let content else { return }
            later { await PostFace.read(content, scale).map(Art.post) }
        case .link where item.page != nil:
            if isNew { show(Self.art(ofPage: item, nil)) }
            guard let file, LibraryFolder.isHere(file) else { return }
            later { await Thumbnail.of(file, scale).map { Self.art(ofPage: item, $0) } }
        case .link:
            let url = item.url.flatMap(URL.init), host = url?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
            show(.link(title: host ?? item.url ?? "", address: url.map { String(($0.path() + ($0.query().map { "?\($0)" } ?? "")).drop { $0 == "/" }) } ?? ""))
        case .file:
            guard let file else { return show(.empty) }
            let type = Self.type(of: file)
            func icon(_ image: NSImage) -> Art? {
                var box = CGRect(x: 0, y: 0, width: 256, height: 256)
                return image.cgImage(forProposedRect: &box, context: nil, hints: nil).map { .icon(Picture(image: $0)) }
            }
            // Only in iCloud so far: opening it downloads it, looking at the library doesn't.
            guard LibraryFolder.isHere(file) else { return show(icon(NSWorkspace.shared.icon(for: type ?? .data)) ?? .empty) }
            if isNew { show(type?.conforms(to: .movie) == true ? .film(nil) : type?.conforms(to: .audio) == true ? .sound(nil) : .empty) }
            // Folders and apps are recognised by their icon; everything else may have a preview.
            let isFolder = type?.conforms(to: .folder) == true || type?.conforms(to: .application) == true, ending = file.pathExtension.count > 7 ? "" : file.pathExtension.uppercased()
            later {
                let picture = isFolder ? nil : await Thumbnail.of(file, scale)
                if type?.conforms(to: .audio) == true { return .sound(picture) }
                if type?.conforms(to: .movie) == true { return .film(picture) }
                guard let picture else { return icon(NSWorkspace.shared.icon(forFile: file.path)) }
                return type?.conforms(to: .image) == true ? .photo(picture) : .document(picture, ending)
            }
        }
    }
    nonisolated private static func art(ofPage item: Item, _ picture: Picture?) -> Art {
        let host = item.url.flatMap(URL.init)?.host() ?? "", plain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if item.page == Page.Kind.comic.rawValue { return .book(picture, title: item.title) }
        if plain == "youtube.com" || plain == "m.youtube.com" { return .screen(picture) }
        return .browser(host: plain, picture, title: item.title, text: item.snippet ?? "")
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
}

/// What macOS shows of a file, small.
enum Thumbnail {
    static func of(_ file: URL, _ scale: CGFloat, size: CGFloat = 320) async -> Picture? {
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: size, height: size), scale: scale, representationTypes: .thumbnail)
        return (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)).map { Picture(image: $0.cgImage) }
    }
}

extension PostFace {
    /// Of `post.json`, all but the answers.
    private struct Short: Decodable { var site: Post.Site, title: String?, place: String?, main: Post.Entry, replyCount: Int? }

    init(_ post: Post) { self.init(Short(site: post.site, title: post.title, place: post.place, main: post.main, replyCount: post.replyCount)) }
    private init(_ post: Short) {
        let who = post.main.author, isPlace = post.site == .reddit && post.place != nil
        self.init(site: post.site, name: isPlace ? post.place! : who.name, handle: isPlace ? who.name : who.handle, title: post.title, text: post.main.shownText,
                  likes: post.main.likes, replies: post.replyCount ?? post.main.replyCount, isVideo: post.main.media.first?.kind == .video)
    }
    static func read(_ content: URL, _ scale: CGFloat) async -> PostFace? {
        guard let data = try? Data(contentsOf: content.appending(path: Post.fileName)), let post = try? JSONDecoder().decode(Short.self, from: data) else { return nil }
        var face = PostFace(post)
        func file(_ name: String?) -> URL? { name.map { content.appending(path: $0) }.flatMap { LibraryFolder.isHere($0) ? $0 : nil } }
        if let picture = file(post.main.author.file) { face.avatar = await Thumbnail.of(picture, scale, size: 40) }
        for media in post.main.media.filter({ $0.kind != .audio }).prefix(3) { if let one = file(media.file), let picture = await Thumbnail.of(one, scale) { face.media.append(picture) } }
        return face
    }
}

final class TileView: NSView, NSTextFieldDelegate {
    let card = CardView()
    /// Instead of its words (the card blurs itself).
    private let veil = NSImageView()
    var isVeiled = false {
        didSet {
            card.isVeiled = isVeiled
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
        card.frame = CGRect(x: 0, y: 0, width: bounds.width, height: ItemTile.cardHeight(for: bounds.width))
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

/// The thing on a tile, in the shape of its kind (TileArt.swift).
final class CardView: NSView {
    var content: Art = .empty { didSet { needsDisplay = true } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    /// Blurred beyond recognition, and then all have the same shape. A picture of its own, not a filter: that would be missing from the picture that is dragged.
    var isVeiled = false { didSet { if isVeiled != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ size: NSSize) { if size != frame.size { needsDisplay = true }; super.setFrameSize(size) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsDisplay = true }

    override func draw(_ dirty: NSRect) {
        let box = bounds.insetBy(dx: 2, dy: 2), all = NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10)
        guard box.width > 20, box.height > 20 else { return }
        if isVeiled {
            NSGraphicsContext.saveGraphicsState()
            all.addClip()
            Blur.picture(bounds.size, strength: max(bounds.width, bounds.height) * 0.45, fill: .quaternarySystemFill, isClosed: true, film: .systemGray.withAlphaComponent(0.35)) { content.draw(in: box) }?
                .draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        } else { content.draw(in: box) }
        guard isSelected else { return }
        let line = isVeiled ? all : content.outline(in: box)
        NSColor.controlAccentColor.setStroke()
        line.lineWidth = 3
        line.lineJoinStyle = .round
        line.stroke()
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
