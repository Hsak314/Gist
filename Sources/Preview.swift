import AppKit
import Quartz
import WebKit

/// Like Quick Look, in Gist: the saved thing itself, and beside it the owner's notes and where it's from. Things added at once are shown
/// together first, and then one by one. Space or esc closes it, the arrows go on to the next one.
final class PreviewWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, CutButtons {
    private let library: Library
    /// Opens it in its own app, and shows it in Finder.
    var onOpen: (Item) -> Void = { _ in }, onFinder: (Item) -> Void = { _ in }
    private var all: [UUID] = []
    private(set) var item: Item?
    /// The screenshot instead of the thing.
    private(set) var isScreen = false
    /// Of the page or post that is shown.
    private(set) var cutter: Cutter?
    /// It's from here that the item just changed.
    private var isCutting = false
    private let split = NSSplitViewController(), main = PreviewMain(), side = PreviewSide()

    init(library: Library) {
        self.library = library
        let window = PreviewWindow(contentRect: CGRect(x: 0, y: 0, width: 960, height: 640), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let toolbar = NSToolbar(identifier: "Preview")
        toolbar.displayMode = .iconOnly
        let left = NSSplitViewItem(viewController: main), right = NSSplitViewItem(inspectorWithViewController: side)
        left.minimumThickness = 320
        right.minimumThickness = 220
        right.maximumThickness = 380
        right.canCollapse = true
        split.addSplitViewItem(left)
        split.addSplitViewItem(right)
        window.contentViewController = split
        window.setContentSize(CGSize(width: 960, height: 640))
        window.contentMinSize = CGSize(width: 560, height: 340)
        window.center()
        super.init(window: window)
        window.delegate = self
        toolbar.delegate = self   // before the window has it, or it stays empty
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.setFrameUsingName("Preview")
        window.setFrameAutosaveName("Preview")
        window.onKey = { [weak self] in self?.press($0) ?? false }
        side.onNote = { [weak self] in self?.library.note($0, on: $1) }
        side.onScreen = { [weak self] in self?.showScreen($0) }
        side.onDone = { [weak self] in self?.focus() }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: What is shown

    /// `among`: what the arrows go through.
    func show(_ id: UUID, among all: [UUID]) {
        self.all = all.contains(id) ? all : [id]
        go(to: id)
        window?.makeKeyAndOrderFront(nil)
        focus()
    }
    private func find(_ id: UUID) -> Item? { library.items.first { $0.id == id } }
    /// The things added with this one, in the order they were in.
    private func together(_ group: UUID) -> [Item] { library.entries(of: group).reversed() }

    private func go(to id: UUID) {
        side.keep()
        guard let now = find(id) else { return }
        item = now
        isScreen = false
        fill()
    }
    /// The saved things may have changed: deleted, or a note written.
    func refresh() {
        guard let old = item, window?.isVisible == true, !isCutting else { return }
        guard let now = find(old.id) else {
            if let group = all.first(where: { find($0)?.entries?.contains(old.id) == true }) { return go(to: group) }
            window?.close()
            return
        }
        func plain(_ item: Item) -> Item { var item = item; (item.note, item.hidden) = (nil, nil); return item }
        item = now
        if plain(old) != plain(now) { fill() }
    }

    private func fill() {
        guard let item, let window else { return }
        cutter?.end()
        cutter = nil
        window.undoManager?.removeAllActions(withTarget: self)
        main.isCutting = false
        let group = library.group(of: item.id).flatMap(find), whole = group ?? item
        window.title = item.title
        let row = steps, place = row.firstIndex(of: item.id)
        plainSubtitle = item.isGroup ? "\(library.entries(of: item.id).count) items" : group != nil ? "\((place ?? 0) + 1) of \(row.count)" : ""
        window.subtitle = plainSubtitle
        main.onCut = { [weak self] in self?.cut(to: $0, from: $1) }
        main.show(isScreen ? library.screenshot(of: item) ?? library.screenshot(of: whole) : nil, item, library, entries: item.isGroup ? together(item.id) : []) { [weak self] in self?.go(to: $0); self?.focus() }
        side.show(item, in: group, count: group.map { library.entries(of: $0.id).count } ?? 0, file: library.place(of: item), screenshot: library.screenshot(of: item) ?? library.screenshot(of: whole), isScreen: isScreen)
        if main.cuttable != nil {
            let new = Cutter(item.cut, in: window) { [weak self] parts in self?.change { $0.cut(parts, of: item.id) } }
            new.view = { [weak self] in self?.main.cuttable }
            new.show = { [weak self] in self?.main.show(without: $0, closing: $1) }
            new.changed = { [weak self] in self?.arrange() }
            cutter = new
        }
        arrange()
    }
    private var plainSubtitle = ""
    private func change(_ edit: (Library) -> Void) {
        isCutting = true
        defer { isCutting = false }
        edit(library)
        item = item.flatMap { find($0.id) }
    }

    // MARK: Taking parts out

    @objc func removeParts(_ sender: Any?) {
        if item?.isGroup == true { return delete(sender) }
        if let cutter { return cutter.turn(on: !cutter.isOn) }
        guard let words = main.words else { return }
        if words.selectedRange().length > 0 { main.isCutting = true; words.cutSelection() } else { main.isCutting.toggle() }
        arrange()
        focus()
    }
    @objc func restoreParts(_ sender: Any?) {
        if let cutter { return cutter.restoreAll() }
        guard let words = main.words, item?.cut != nil else { return }
        let before = words.attributedString().copy() as! NSAttributedString
        restoreText(before)
    }
    /// Passages of a saved text. ⌘Z puts them back one by one.
    private func cut(to text: NSAttributedString, from old: NSAttributedString) {
        guard let item, let words = main.words else { return }
        let wasWhole = item.cut == nil
        change { $0.cut(to: text, isRich: words.isRich, of: item.id) }
        window?.undoManager?.registerUndo(withTarget: self) { me in
            if wasWhole { me.restoreText(text) } else { me.main.words?.show(old); me.cut(to: old, from: text) }
        }
        window?.undoManager?.setActionName("Remove Passage")
        window?.title = self.item?.title ?? item.title
        arrange()
    }
    private func restoreText(_ before: NSAttributedString) {
        guard let item else { return }
        change { $0.restoreText(of: item.id) }
        if let file = library.existingFile(of: item) { main.words?.load(file) }
        window?.undoManager?.registerUndo(withTarget: self) { me in
            guard let now = me.main.words?.attributedString().copy() as? NSAttributedString else { return }
            me.main.words?.show(before)
            me.cut(to: before, from: now)
        }
        window?.undoManager?.setActionName("Restore Parts")
        window?.title = self.item?.title ?? item.title
        arrange()
    }
    /// Of things added at once: the selected ones go to the Trash.
    @objc func delete(_ sender: Any?) {
        guard let item, item.isGroup, let some = main.grid?.selected, !some.isEmpty else { return }
        change { $0.delete(Set(some)) }
        if library.entries(of: item.id).isEmpty { change { $0.delete([item.id]) }; window?.close() } else { fill(); focus() }
    }
    private func showScreen(_ on: Bool) {
        side.keep()
        isScreen = on
        fill()
        focus()
    }
    private func focus() { window?.makeFirstResponder(main.keys) }

    // MARK: Going on

    /// In a group its things, else what is beside it in the library.
    private var steps: [UUID] { item.flatMap { library.group(of: $0.id) }.map { together($0).map(\.id) } ?? all.filter { find($0) != nil } }
    private func next(_ by: Int) -> UUID? {
        guard let item, let at = steps.firstIndex(of: item.id), steps.indices.contains(at + by) else { return nil }
        return steps[at + by]
    }
    @objc private func step(_ sender: NSToolbarItemGroup) { if let id = next(sender.selectedIndex == 0 ? -1 : 1) { go(to: id); focus() } }
    /// To all that was added with it.
    @objc func goBack(_ sender: Any?) { if let group = item.flatMap({ library.group(of: $0.id) }) { go(to: group); focus() } }
    @objc func openSelected(_ sender: Any?) { if let item { onOpen(item) } }
    @objc func showInFinder(_ sender: Any?) { if let item { onFinder(item) } }

    /// The same key as the one that opens it.
    @objc func preview(_ sender: Any?) { window?.performClose(nil) }

    private func press(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if cutter?.isOn == true { return false }   // the layer takes them
        switch event.keyCode {
        case 53 where main.isCutting: main.isCutting = false; arrange()
        case 51 where item?.isGroup == true, 117 where item?.isGroup == true: delete(nil)
        case 49: window?.performClose(nil)   // space
        case 53: if isScreen { showScreen(false) } else if item.flatMap({ library.group(of: $0.id) }) != nil { goBack(nil) } else { window?.performClose(nil) }
        case 123 where item?.isGroup != true, 124 where item?.isGroup != true:
            if let id = next(event.keyCode == 123 ? -1 : 1) { go(to: id); focus() }
        default: return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        side.keep()
        cutter?.end()
        cutter = nil
        window?.undoManager?.removeAllActions(withTarget: self)
        main.clear()
        item = nil
    }

    // MARK: Its buttons

    private static let back = NSToolbarItem.Identifier("Back"), steps = NSToolbarItem.Identifier("Steps"), open = NSToolbarItem.Identifier("Open"), finder = NSToolbarItem.Identifier("Finder")
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.back, Self.steps, .flexibleSpace, Cutter.restore, Cutter.button, Self.open, Self.finder, .inspectorTrackingSeparator, .flexibleSpace, .toggleInspector] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        func image(_ name: String, _ says: String) -> NSImage { NSImage(systemSymbolName: name, accessibilityDescription: says) ?? NSImage() }
        if id == Self.steps {
            let group = NSToolbarItemGroup(itemIdentifier: id, images: [image("chevron.left", "Previous"), image("chevron.right", "Next")], selectionMode: .momentary, labels: ["Previous", "Next"], target: self, action: #selector(step))
            group.label = "Previous and Next"
            group.isNavigational = true
            group.autovalidates = false
            group.subitems.forEach { $0.autovalidates = false }
            return group
        }
        if id == Cutter.button || id == Cutter.restore { return Cutter.item(id, self) }
        let item = NSToolbarItem(itemIdentifier: id)
        item.isBordered = true
        item.target = self
        item.autovalidates = false
        switch id {
        case Self.back: (item.label, item.image, item.action, item.toolTip) = ("All", image("square.grid.2x2", "All that was added together"), #selector(goBack), "All that was added together (esc)")
            item.isNavigational = true
        case Self.open: (item.label, item.title, item.action) = ("Open", "Open", #selector(openSelected))
        case Self.finder: (item.label, item.image, item.action, item.toolTip) = ("Show in Finder", image("folder", "Show in Finder"), #selector(showInFinder), "Show in Finder")
        default: return nil
        }
        return item
    }
    private func arrange() {
        guard let item else { return }
        let isOn = cutter?.isOn == true || main.isCutting
        Cutter.arrange(window?.toolbar, isOn: isOn, hasCut: item.cut != nil)
        window?.subtitle = !isOn ? plainSubtitle : cutter != nil ? Cutter.says : "Select what you want to remove, then ⌫. Esc when done"
        for button in window?.toolbar?.items ?? [] {
            switch button.itemIdentifier {
            case Cutter.button: button.isHidden = isScreen || !(item.isGroup || cutter != nil || main.words != nil)
            case Self.back: button.isHidden = library.group(of: item.id) == nil
            case Self.steps:
                button.isHidden = steps.count < 2
                let both = (button as? NSToolbarItemGroup)?.subitems ?? []
                for (part, by) in zip(both, [-1, 1]) { part.isEnabled = next(by) != nil }
            case Self.open:
                button.isHidden = item.isGroup
                button.title = Self.opens(item, library.existingFile(of: item))
            case Self.finder: button.isHidden = library.place(of: item) == nil
            default: break
            }
        }
    }
    /// As Quick Look says it.
    static func opens(_ item: Item, _ file: URL?) -> String {
        switch item.kind {
        case .file, .text:
            guard let file, let app = NSWorkspace.shared.urlForApplication(toOpen: file) else { return "Open" }
            return "Open with \(FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: ""))"
        case .link where item.page != nil || item.post != nil: return "Open in Its Own Window"
        case .link: return "Open Link"
        case .color: return "Show in Colors"
        case .folder: return "Open"
        }
    }
}

/// Takes the keys that Quick Look takes, unless something is being written.
final class PreviewWindow: PostWindow {
    var onKey: (NSEvent) -> Bool = { _ in false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, (firstResponder as? NSText)?.isEditable != true, onKey(event) { return }
        super.sendEvent(event)
    }
}

// MARK: The thing itself

final class PreviewMain: NSViewController {
    private var shown: NSView?, stop: () -> Void = {}
    private var own: OriginalLook?
    /// What parts can be taken out of, a saved text, or things added at once.
    private(set) var cuttable: Cuttable?, words: PreviewText?, grid: PreviewGrid?
    /// Passages of the text are being taken out.
    var isCutting = false { didSet { words?.isCutting = isCutting } }
    var onCut: (NSAttributedString, NSAttributedString) -> Void = { _, _ in }
    func show(without cut: [[String]], closing part: CutPart?) {
        (cuttable as? PartsView)?.show(without: cut, closing: part)
        own?.show(without: cut, closing: part)
    }
    /// What gets the keys.
    private(set) var keys: NSView?

    override func loadView() { view = NSView(); view.wantsLayer = true }

    func clear() {
        stop()
        stop = {}
        shown?.removeFromSuperview()
        (shown, own, keys) = (nil, nil, nil)
        (cuttable, words, grid) = (nil, nil, nil)
    }
    /// `picture`: a screenshot, to be shown instead.
    func show(_ picture: URL?, _ item: Item, _ library: Library, entries: [Item], open: @escaping (UUID) -> Void) {
        clear()
        let new = picture.map(look) ?? make(item, library, entries, open)
        shown = new
        if keys == nil { keys = new }
        new.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(new)
        let isPage = new is NSScrollView   // it goes on under the toolbar
        NSLayoutConstraint.activate([new.topAnchor.constraint(equalTo: isPage ? view.topAnchor : view.safeAreaLayoutGuide.topAnchor), new.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                                     new.leadingAnchor.constraint(equalTo: view.leadingAnchor), new.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)])
    }

    private func make(_ item: Item, _ library: Library, _ entries: [Item], _ open: @escaping (UUID) -> Void) -> NSView {
        switch item.kind {
        case .folder:
            let grid = PreviewGrid(entries, library, open)
            keys = grid.grid
            self.grid = grid   // the grid doesn't keep what fills it
            return grid.scroll
        case .color: return PreviewColor(item)
        case .text:
            guard let file = library.existingFile(of: item) else { return PreviewWords("doc.questionmark", item.title, "Its file is gone.") }
            let text = PreviewText(file)
            text.onCut = { [weak self] in self?.onCut($0, $1) }
            (words, keys) = (text, text)
            return text.scroll
        case .file:
            guard let file = library.existingFile(of: item) else { return PreviewWords("doc.questionmark", item.title, item.linked == nil ? "Its file is gone." : Library.Failure.originalGone.errorDescription ?? "") }
            return look(file)
        case .link:
            let folder = library.content(of: item)
            if let post = library.post(of: item) {
                if let width = post.originalWidth, UserDefaults.standard.bool(forKey: "Original Look of Posts") { return original(folder, width, item.cut) }
                let view = PostView(post, without: item.cut ?? [], folder: folder) {}
                stop = { [weak view] in view?.stop() }
                cuttable = view
                return view
            }
            if let page = library.page(of: item) {
                if let width = page.originalWidth, UserDefaults.standard.bool(forKey: "Original Look") || page.content.isEmpty { return original(folder, width, item.cut) }
                let view = PageView(page, without: item.cut ?? [], folder: folder)
                stop = { [weak view] in view?.stop() }
                cuttable = view
                return view
            }
            return PreviewWords("link", item.title, item.url ?? "")
        }
    }
    private func original(_ folder: URL, _ width: Double, _ cut: [[String]]?) -> NSView {
        let look = OriginalLook(folder)
        (own, cuttable) = (look, look.web)
        look.load(without: cut ?? [])
        keys = look.web
        return Fitted(look.web, width)
    }
    /// macOS's own preview: pictures, films, sound, documents, whatever Finder can show.
    private func look(_ file: URL) -> NSView {
        guard let view = QLPreviewView(frame: CGRect(x: 0, y: 0, width: 600, height: 600), style: .normal) else { return PreviewWords("doc", file.lastPathComponent, "") }
        view.shouldCloseWithWindow = false
        view.previewItem = file as NSURL
        stop = { [weak view] in view?.close() }
        return view
    }
}

/// A saved text. Passages of it can be taken out: select them, then ⌫.
final class PreviewText: NSTextView {
    let scroll = NSScrollView()
    private(set) var isRich = false
    var isCutting = false { didSet { insertionPointColor = .controlAccentColor; window?.invalidateCursorRects(for: self) } }
    /// What is left, and how it was before.
    var onCut: (NSAttributedString, NSAttributedString) -> Void = { _, _ in }
    private var storage: NSTextStorage?   // nothing else keeps it

    init(_ file: URL) {
        let storage = NSTextStorage(), manager = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        container.widthTracksTextView = true
        super.init(frame: CGRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        self.storage = storage
        isEditable = false
        isVerticallyResizable = true
        autoresizingMask = [.width]
        maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = CGSize(width: 20, height: 20)
        usesAdaptiveColorMappingForDarkAppearance = true
        scroll.documentView = self
        scroll.hasVerticalScroller = true
        load(file)
    }
    override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer) }
    required init?(coder: NSCoder) { fatalError() }

    /// Formatted, if it was, and not edited since.
    func load(_ file: URL) {
        let content = file.deletingLastPathComponent(), plain = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let rich = ["Text.rtfd", "Text.rtf"].lazy.map { content.appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }.flatMap { try? NSAttributedString(url: $0, options: [:], documentAttributes: nil) }
        func bare(_ text: String) -> String { text.filter { !$0.isWhitespace && $0 != "\u{fffc}" } }
        isRich = rich.map { bare($0.string) == bare(plain) } ?? false
        show(isRich ? rich! : NSAttributedString(string: plain, attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.labelColor]))
    }
    func show(_ text: NSAttributedString) { textStorage?.setAttributedString(text) }

    override func keyDown(with event: NSEvent) {
        if isCutting, [51, 117].contains(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .control, .option]) { cutSelection() } else { super.keyDown(with: event) }
    }
    func cutSelection() {
        let range = selectedRange(), old = attributedString().copy() as! NSAttributedString
        guard range.length > 0, let storage = textStorage, let manager = layoutManager, let container = textContainer else { return }
        // Only the words themselves fly off, not what stands beside them on the same lines.
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), origin = textContainerOrigin, height = frame.height
        let rect = manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: origin.x, dy: origin.y).intersection(visibleRect)
        var picture: CGImage?
        if rect.width > 1, rect.height > 1, let map = bitmapImageRepForCachingDisplay(in: rect), let context = NSGraphicsContext(bitmapImageRep: map) {
            setSelectedRange(NSRange(location: range.location, length: 0))
            NSGraphicsContext.saveGraphicsState()
            let flipped = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
            NSGraphicsContext.current = flipped
            flipped.cgContext.translateBy(x: 0, y: rect.height)
            flipped.cgContext.scaleBy(x: 1, y: -1)
            effectiveAppearance.performAsCurrentDrawingAppearance { manager.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: origin.x - rect.minX, y: origin.y - rect.minY)) }
            NSGraphicsContext.restoreGraphicsState()
            picture = map.cgImage
        }
        let top = scroll.contentView.bounds.minY
        storage.deleteCharacters(in: range)
        setSelectedRange(NSRange(location: min(range.location, storage.length), length: 0))
        manager.ensureLayout(for: container)
        sizeToFit()
        let place = scroll.convert(rect, from: self)   // it hasn't moved: the same words above it
        if let picture {
            if scroll.contentView.bounds.minY == top {
                let below = CGRect(x: 0, y: place.minY, width: scroll.contentView.frame.width, height: scroll.bounds.height - place.minY)
                Closing(scroll.picture(at: below), over: below, by: height - frame.height, in: scroll, above: scroll.contentView, backgroundColor)
            }
            Dust.blow(picture, from: place, in: scroll)
        }
        onCut(attributedString().copy() as! NSAttributedString, old)
    }
}

/// A saved site as wide as it was in the browser, made smaller to fit.
final class Fitted: NSView {
    private let web: WKWebView, width: CGFloat
    init(_ web: WKWebView, _ width: Double) {
        self.web = web
        self.width = CGFloat(width)
        super.init(frame: .zero)
        addSubview(web)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        web.frame = bounds
        let zoom = min(1, max(0.25, bounds.width / max(width, 1)))
        if abs(web.pageZoom - zoom) > 0.01 { web.pageZoom = zoom }
    }
}

/// What can only be said: a link, or that something is gone.
final class PreviewWords: NSView {
    init(_ symbol: String, _ title: String, _ text: String) {
        super.init(frame: .zero)
        let picture = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 44, weight: .regular)) ?? NSImage())
        picture.contentTintColor = .tertiaryLabelColor
        let name = NSTextField(wrappingLabelWithString: title), more = NSTextField(wrappingLabelWithString: text)
        name.font = .systemFont(ofSize: 20, weight: .semibold)
        more.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [picture, name, more])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(16, after: picture)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for label in [name, more] { label.alignment = .center; label.maximumNumberOfLines = 6 }
        addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: centerXAnchor), stack.centerYAnchor.constraint(equalTo: centerYAnchor), stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -60)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
}

final class PreviewColor: NSView {
    private let color: NSColor
    init(_ item: Item) { color = item.nsColor; super.init(frame: .zero); setAccessibilityLabel(item.title) }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 32, dy: 32), xRadius: 16, yRadius: 16).fill()
    }
}

/// Things added at once, as the library shows them. Double-click or ⏎ shows one; each can be dragged out.
final class PreviewGrid: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
    let grid = ItemsGrid(), scroll = NSScrollView()
    private let items: [Item], library: Library, open: (UUID) -> Void

    init(_ items: [Item], _ library: Library, _ open: @escaping (UUID) -> Void) {
        (self.items, self.library, self.open) = (items, library, open)
        super.init()
        grid.collectionViewLayout = ItemsViewController.layout()
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.backgroundColors = [.clear]
        grid.register(ItemTile.self, forItemWithIdentifier: ItemTile.id)
        grid.dataSource = self
        grid.delegate = self
        grid.setDraggingSourceOperationMask([], forLocal: true)
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.onOpen = { [weak self] in self?.show($0) }
        grid.identify = { [weak self] in self?.items[$0.item].id }
        grid.find = { [weak self] id in self?.items.firstIndex { $0.id == id }.map { IndexPath(item: $0, section: 0) } }
        grid.onReturn = { [weak self] in if let path = self?.grid.selectionIndexPaths.min() ?? (items.isEmpty ? nil : IndexPath(item: 0, section: 0)) { self?.show(path) } }
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
    }
    private func show(_ path: IndexPath) { open(items[path.item].id) }
    var selected: [UUID] { grid.selectionIndexPaths.map { items[$0.item].id } }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { items.count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tile = grid.makeItem(withIdentifier: ItemTile.id, for: indexPath) as! ItemTile, item = items[indexPath.item]
        tile.show(item, file: library.fileURL(of: item), content: library.content(of: item))
        return tile
    }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? { library.pasteboardWriter(for: items[indexPath.item]) }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) { grid.dragBegan = true }
}
