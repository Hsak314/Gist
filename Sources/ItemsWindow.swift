import AppKit

/// The one window: everything saved, newest first. The whole window accepts drops.
final class ItemsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    init(library: Library) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 880, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Items"
        let toolbar = NSToolbar(identifier: "Items")
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.toolbar?.allowsUserCustomization = false
        window.animationBehavior = .documentWindow
        window.isReleasedWhenClosed = false
        window.contentViewController = ItemsViewController(library: library)
        window.setContentSize(CGSize(width: 880, height: 600))
        window.contentMinSize = CGSize(width: 400, height: 320)
        window.center()
        super.init(window: window)
        window.delegate = self
        window.setFrameAutosaveName("Items")
        toolbar.delegate = self
        for (index, id) in Self.toolbarItems.enumerated() { toolbar.insertItem(withItemIdentifier: id, at: index) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private static let callsItem = NSToolbarItem.Identifier("Calls")
    private static let toolbarItems = [NSToolbarItem.Identifier.flexibleSpace, callsItem]
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        guard id == Self.callsItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = "Calls"
        item.toolTip = "Sound during calls"
        item.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "Calls")
        item.isBordered = true
        item.action = #selector(AppDelegate.showCalls(_:))   // found through the responder chain
        return item
    }

    /// Hidden rather than closed: same native animation, and the Dock icon brings it straight back.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}

final class ItemsViewController: NSViewController, NSMenuItemValidation, NSCollectionViewDelegate {
    private let library: Library
    private let grid = ItemsGrid()
    private let empty = EmptyView()
    private var source: NSCollectionViewDiffableDataSource<Int, UUID>!
    private var byID: [UUID: Item] = [:]
    private var postWindows: [UUID: PostWindowController] = [:]

    init(library: Library) {
        self.library = library
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        grid.collectionViewLayout = Self.layout()
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.backgroundColors = [.clear]
        grid.register(ItemTile.self, forItemWithIdentifier: ItemTile.id)
        let menu = NSMenu()
        menu.addItem(withTitle: "Delete", action: #selector(delete(_:)), keyEquivalent: "").image =
            NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        grid.menu = menu
        grid.delegate = self
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)   // never a move: the saved item stays
        grid.onOpen = { [unowned self] in open($0) }

        source = NSCollectionViewDiffableDataSource(collectionView: grid) { [unowned self] grid, path, id in
            let tile = grid.makeItem(withIdentifier: ItemTile.id, for: path) as! ItemTile
            if let item = byID[id] { tile.show(item, file: library.fileURL(of: item)) }
            return tile
        }

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        view = DropView(content: scroll, empty: empty) { [unowned self] pasteboard in
            let saved = library.save(from: pasteboard)
            if !saved { explainEmptyDrop() }
            return saved
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        library.onChange = { [weak self] in self?.reload(animated: true) }
        library.onFailures = { [weak self] in self?.explain($0) }
        reload(animated: false)
    }

    private static func layout() -> NSCollectionViewLayout {
        NSCollectionViewCompositionalLayout { _, environment in
            let margin: CGFloat = 20, gap: CGFloat = 18, smallest: CGFloat = 160
            let width = max(smallest, environment.container.effectiveContentSize.width - margin * 2)
            let columns = max(1, Int((width + gap) / (smallest + gap)))
            let tile = ((width - gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)
            let height = NSCollectionLayoutDimension.absolute(ItemTile.height(for: tile))
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(tile), heightDimension: height))
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: height),
                                                         subitem: item, count: columns)
            row.interItemSpacing = .fixed(gap)
            let section = NSCollectionLayoutSection(group: row)
            section.interGroupSpacing = 20
            section.contentInsets = .init(top: 12, leading: margin, bottom: 24, trailing: margin)
            return section
        }
    }

    private func reload(animated: Bool) {
        byID = Dictionary(uniqueKeysWithValues: library.items.map { ($0.id, $0) })
        var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
        snapshot.appendSections([0])
        snapshot.appendItems(library.items.map(\.id))
        let moves = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        source.apply(snapshot, animatingDifferences: moves)
        empty.isHidden = !library.items.isEmpty
        view.window?.subtitle = library.saving == 0 ? "" : library.saving == 1 ? "Saving…" : "Saving \(library.saving) items…"
    }

    // MARK: Opening and dragging out

    private func item(at path: IndexPath) -> Item? { source.itemIdentifier(for: path).flatMap { byID[$0] } }

    /// Opens the saved copy itself, so edits made in the other app are kept here.
    private func open(_ path: IndexPath) {
        guard let item = item(at: path) else { return }
        switch item.kind {
        case .file, .text:
            guard let file = library.existingFile(of: item) else {
                return explain([(item.title, CocoaError(.fileNoSuchFile))])
            }
            NSWorkspace.shared.open(file, configuration: NSWorkspace.OpenConfiguration())   // macOS itself says so if no app can open it
        case .link:
            if let post = library.post(of: item) { return show(post, of: item) }
            if let url = item.url.flatMap(URL.init) { NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) }
        case .color:
            NSColorPanel.shared.color = item.nsColor
            NSColorPanel.shared.orderFront(nil)
        }
    }

    private func show(_ post: Post, of item: Item) {
        let window = postWindows[item.id] ?? PostWindowController(post, folder: library.content(of: item)) { [weak self] in self?.postWindows[item.id] = nil }
        postWindows[item.id] = window
        window.showWindow(nil)
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let w = item(at: indexPath).flatMap(library.pasteboardWriter)
        trace("writer for \(indexPath.item): \(w == nil ? "none" : "yes")")
        return w
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                        forItemsAt indexPaths: Set<IndexPath>) {
        grid.dragBegan = true
        trace("session begins")
    }
    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        trace("session ended, operation \(operation.rawValue) at \(screenPoint)")
    }

    // MARK: Deleting

    @objc func delete(_ sender: Any?) {
        let ids = Set(grid.selectionIndexPaths.compactMap { source.itemIdentifier(for: $0) })
        for id in ids { postWindows[id]?.close() }
        library.delete(ids)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.action != #selector(delete(_:)) || !grid.selectionIndexPaths.isEmpty
    }

    // MARK: Problems

    private func explain(_ failures: [(name: String, error: Error)]) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failures.count == 1 ? "“\(failures[0].name)” had a problem." : "\(failures.count) items had a problem."
        alert.informativeText = failures.prefix(5).map { failure in
            failures.count == 1 ? failure.error.localizedDescription : "\(failure.name): \(failure.error.localizedDescription)"
        }.joined(separator: "\n")
        present(alert)
    }

    private func explainEmptyDrop() {
        let alert = NSAlert()
        alert.messageText = "Nothing was saved."
        alert.informativeText = "The other app didn’t include anything readable in that drag."
        present(alert)
    }

    private func present(_ alert: NSAlert) {
        // After the drop has returned, so the other app isn't kept waiting.
        DispatchQueue.main.async { [self] in
            if let window = view.window, window.isVisible { alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }
}

/// Double-clicking a tile opens it; right-clicking selects it first, as in Finder.
final class ItemsGrid: NSCollectionView {
    var onOpen: (IndexPath) -> Void = { _ in }
    var dragBegan = false

    override func mouseDown(with event: NSEvent) {
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        dragBegan = false
        trace("grid down, tile \(path?.item ?? -1), clicks \(event.clickCount)")
        super.mouseDown(with: event)   // selects, or starts a drag
        trace("grid down returned, dragBegan \(dragBegan)")
        guard event.clickCount == 2, !dragBegan, let path,
              event.modifierFlags.isDisjoint(with: [.command, .shift, .control]) else { return }
        onOpen(path)
    }

    override func mouseDragged(with event: NSEvent) { trace("grid dragged"); super.mouseDragged(with: event) }
    override func mouseUp(with event: NSEvent) { trace("grid up"); super.mouseUp(with: event) }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        if !selectionIndexPaths.contains(path) {
            deselectAll(nil)
            selectItems(at: [path], scrollPosition: [])
        }
        return super.menu(for: event)
    }
}

/// Takes drops of any type anywhere in the window and shows the standard accent outline meanwhile.
final class DropView: NSView {
    private let content: NSView
    private let empty: NSView
    private let highlight = DropHighlight()
    private let onDrop: (NSPasteboard) -> Bool

    init(content: NSView, empty: NSView, onDrop: @escaping (NSPasteboard) -> Bool) {
        self.content = content
        self.empty = empty
        self.onDrop = onDrop
        super.init(frame: .zero)
        [content, empty, highlight].forEach(addSubview)
        highlight.isHidden = true
        registerForDraggedTypes(DropReader.acceptedTypes)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        content.frame = bounds
        empty.frame = safeAreaRect
        highlight.frame = safeAreaRect.insetBy(dx: 6, dy: 6)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let operation = operation(for: sender)
        highlight.isHidden = operation.isEmpty
        return operation
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(for: sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlight.isHidden = true }
    override func draggingEnded(_ sender: NSDraggingInfo) { highlight.isHidden = true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { onDrop(sender.draggingPasteboard) }

    /// Never a move: the other app would delete its original. Nothing from this app: it is already saved.
    private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil else { return [] }
        return [.copy, .generic, .link].first { sender.draggingSourceOperationMask.contains($0) } ?? []
    }
}

final class DropHighlight: NSView {
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateLayer() {
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 3
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
    }
}

final class EmptyView: NSView {
    init() {
        super.init(frame: .zero)
        let symbol = NSImageView(image: NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 44, weight: .regular))!)
        symbol.contentTintColor = .tertiaryLabelColor
        let title = NSTextField(labelWithString: "No Items")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = .secondaryLabelColor
        let hint = NSTextField(labelWithString: "Drag anything here to save it.")
        hint.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [symbol, title, hint])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(14, after: symbol)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: centerXAnchor),
                                     stack.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }
}

func trace(_ what: String) {
    let key = NSApp.keyWindow?.title ?? "none"
    let line = String(format: "TRACE %.3f app ", Date().timeIntervalSince1970) + "\(what) active=\(NSApp.isActive) key=\(key)\n"
    let file = "/tmp/gist-trace.txt"
    if let h = FileHandle(forWritingAtPath: file) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() } else { try? line.write(toFile: file, atomically: false, encoding: .utf8) }
}
