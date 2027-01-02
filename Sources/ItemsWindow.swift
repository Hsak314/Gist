import AppKit

/// The one window: the folders in the sidebar, beside them what is in the open one, newest first. All of it accepts drops.
final class ItemsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate {
    let items: ItemsViewController, sidebar: SidebarViewController
    private let split = NSSplitViewController()
    private let searchItem = NSSearchToolbarItem(itemIdentifier: .init("Search"))
    private let backItem = NSToolbarItem(itemIdentifier: .init("Back"))

    init(library: Library) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1060, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "All"
        let toolbar = NSToolbar(identifier: "Items")
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.toolbar?.allowsUserCustomization = false
        window.animationBehavior = .documentWindow
        window.isReleasedWhenClosed = false
        items = ItemsViewController(library: library)
        sidebar = SidebarViewController(library: library, items: items)
        let side = NSSplitViewItem(sidebarWithViewController: sidebar), main = NSSplitViewItem(viewController: items)
        side.minimumThickness = 160
        side.maximumThickness = 400
        main.minimumThickness = 380
        side.collapseBehavior = .preferResizingSiblingsWithFixedSplitView   // the window stays as large as it is
        split.addSplitViewItem(side)
        split.addSplitViewItem(main)
        window.contentViewController = split
        window.setContentSize(CGSize(width: 1060, height: 600))
        window.contentMinSize = CGSize(width: 560, height: 320)
        window.center()
        super.init(window: window)
        window.delegate = self
        window.setFrameAutosaveName("Items")
        split.splitView.setPosition(200, ofDividerAt: 0)
        split.splitView.autosaveName = "Folders"   // from now on as the owner leaves it
        toolbar.delegate = self
        searchItem.searchField.delegate = self
        searchItem.searchField.placeholderString = "Search"
        backItem.label = "Back"
        backItem.toolTip = "Out of this folder"
        backItem.image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")
        backItem.isBordered = true
        backItem.isNavigational = true
        backItem.target = items
        backItem.action = #selector(ItemsViewController.goBack(_:))
        backItem.isHidden = true
        items.onMove = { [weak self] folder in
            self?.backItem.isHidden = folder == nil
            self?.window?.title = folder?.title ?? "All"
        }
        items.onReload = { [weak self] in self?.sidebar.reload() }
        items.onName = { [weak self] id in
            self?.split.splitViewItems.first?.isCollapsed = false
            self?.sidebar.startNaming(id)
        }
        sidebar.reload()
        items.onSearchEnd = { [weak self] in self?.endSearch() }
        for (index, id) in Self.toolbarItems.enumerated() { toolbar.insertItem(withItemIdentifier: id, at: index) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private static let callsItem = NSToolbarItem.Identifier("Calls")
    private static let folderItem = NSToolbarItem.Identifier("NewFolder")
    private static let toolbarItems = [.toggleSidebar, .sidebarTrackingSeparator, NSToolbarItem.Identifier("Back"), .flexibleSpace, folderItem, callsItem, .init("Search")]
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        if id == searchItem.itemIdentifier { return searchItem }
        if id == backItem.itemIdentifier { return backItem }
        if id == Self.folderItem {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "New Folder"
            item.toolTip = "Make a folder, in the open one"
            item.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "New Folder")
            item.isBordered = true
            item.target = items
            item.action = #selector(ItemsViewController.addFolder(_:))
            return item
        }
        guard id == Self.callsItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = "Calls"
        item.toolTip = "Sound during calls"
        item.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "Calls")
        item.isBordered = true
        item.action = #selector(AppDelegate.showCalls(_:))   // found through the responder chain
        return item
    }

    // MARK: Searching

    @objc func find(_ sender: Any?) { searchItem.beginSearchInteraction() }
    func controlTextDidChange(_ notification: Notification) { items.query = searchItem.searchField.stringValue }
    func searchFieldDidEndSearching(_ sender: NSSearchField) { items.query = sender.stringValue }   // its ✕, or esc
    /// ⏎ and ↓ go on to what was found.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveDown(_:))].contains(selector), !textView.hasMarkedText() else { return false }
        items.selectFirst()
        return true
    }
    private func endSearch() {
        searchItem.searchField.stringValue = ""
        searchItem.endSearchInteraction()
        items.query = ""
    }

    /// Hidden rather than closed: same native animation, and the Dock icon brings it straight back.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}

final class ItemsViewController: NSViewController, NSMenuItemValidation, NSMenuDelegate, NSCollectionViewDelegate {
    private let library: Library
    let grid = ItemsGrid()
    private let empty = EmptyView()
    private var source: NSCollectionViewDiffableDataSource<Int, UUID>!
    private var byID: [UUID: Item] = [:]   // the saved ones
    private var arriving: [UUID: Arrival] = [:]   // and what only hovers
    private var hovering: [Arrival] = []
    private var postWindows: [UUID: NSWindowController] = [:]   // of posts and pages
    private let search: Search
    private var found: [UUID]?   // while something is looked for: the best first
    var onSearchEnd: () -> Void = {}
    /// The open folder. Nil: everything, whatever folder it's in, and the folders that aren't in another.
    private(set) var inside: UUID?
    var onMove: (Item?) -> Void = { _ in }
    /// Something may be different; a folder without a tile here is to be named.
    var onReload: () -> Void = {}, onName: (UUID) -> Void = { _ in }
    /// What is looked for. Only spaces: nothing.
    var query = "" { didSet { if query != oldValue { look() } } }

    init(library: Library) {
        self.library = library
        search = Search(folder: library.searchFolder)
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
        Self.actions.forEach(menu.addItem)
        let move = NSMenuItem(title: "Move to Folder", action: nil, keyEquivalent: "")
        move.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        move.submenu = NSMenu()
        menu.insertItem(move, at: 4)   // after New Folder
        menu.addItem(Self.deleting)
        menu.delegate = self
        menu.addItem(withTitle: "Show Original", action: #selector(showOriginal(_:)), keyEquivalent: "").image =
            NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: nil)
        menu.items.forEach { $0.target = self }   // also while the keys go to the sidebar
        grid.menu = menu
        grid.delegate = self
        grid.setDraggingSourceOperationMask(.every, forLocal: true)    // onto another tile
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)   // never a move: the saved item stays
        grid.onOpen = { [unowned self] in open($0) }
        grid.onSpace = { [unowned self] in preview(nil) }
        grid.onEscape = { [unowned self] in leave() }   // also when a result was clicked, not only in the field

        source = NSCollectionViewDiffableDataSource(collectionView: grid) { [unowned self] grid, path, id in
            let tile = grid.makeItem(withIdentifier: ItemTile.id, for: path) as! ItemTile
            fill(tile, id)
            return tile
        }

        grid.identify = { [unowned self] in source.itemIdentifier(for: $0) }
        grid.find = { [unowned self] in source.indexPath(for: $0) }

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let drop = DropView(content: scroll, empty: empty, onHover: { [unowned self] in hover($0) }) { [unowned self] pasteboard in
            save(from: pasteboard, into: target ?? (found == nil ? inside : nil))
        }
        drop.isOwn = { [unowned self] in $0 as AnyObject? === grid }
        drop.onAim = { [unowned self] in aim($0, own: $1) }
        drop.onOwnDrop = { [unowned self] in dropOwn() }
        view = drop
    }

    func save(from pasteboard: NSPasteboard, into folder: UUID?) -> Bool {
        let ids = hovering.map(\.item.id)
        hovering = []
        aim(nil)
        let saved = library.save(from: pasteboard, as: ids, into: folder)
        if saved, found != nil { onSearchEnd() }   // or what was just saved would vanish
        if !saved { reload(animated: true); explainEmptyDrop() }
        return saved
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        library.onChange = { [weak self] in self?.changed() }
        search.onChange = { [weak self] in if self?.found != nil { self?.look() } }
        library.onFailures = { [weak self] in self?.explain($0) }
        library.onQuestion = { [weak self] in self?.ask($0, $1, $2, $3) }
        reload(animated: false)
        read()
    }

    // MARK: Searching

    private var lastRead: [Item] = [], lastFolder: URL?
    var isReading: Bool { search.isReading }
    /// What the window shows, in order.
    var shown: [Item] { source.snapshot().itemIdentifiers.compactMap { byID[$0] } }
    private func changed() {
        reload(animated: true)
        read()
        previewing?.refresh()
    }
    /// Lets Search read what is new.
    private func read() {
        guard library.items != lastRead || library.itemsFolder != lastFolder else { return }   // progress of a save, not a new item
        (lastRead, lastFolder) = (library.items, library.itemsFolder)
        search.update(lastRead.filter { !$0.isFolder }.map { Search.Source(item: $0, content: library.content(of: $0)) })
        if found != nil { look() }
    }
    private func look() {
        guard !query.allSatisfy(\.isWhitespace) else {
            search.cancel()
            found = nil
            return reload(animated: true)
        }
        search.find(query, in: library.items) { [weak self] ids in
            guard let self else { return }
            let isNew = found != ids
            found = ids
            reload(animated: true)
            if isNew, let top = grid.enclosingScrollView { grid.scroll(CGPoint(x: 0, y: -top.contentInsets.top)) }
        }
    }
    func selectFirst() {
        guard grid.numberOfItems(inSection: 0) > 0 else { return }
        if grid.selectionIndexPaths.isEmpty { grid.selectItems(at: [IndexPath(item: 0, section: 0)], scrollPosition: .nearestHorizontalEdge) }
        view.window?.makeFirstResponder(grid)
    }

    static func layout() -> NSCollectionViewLayout {
        NSCollectionViewCompositionalLayout { _, environment in
            let margin: CGFloat = 20, gap: CGFloat = 18, smallest: CGFloat = 184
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
        let before = arriving
        if let inside, byID[inside]?.isFolder != true { self.inside = nil }   // it was deleted
        let folder = inside.flatMap { byID[$0] }
        if shownFolder != folder { shownFolder = folder; onMove(folder) }
        let coming = hovering + library.arriving.filter { library.group(of: $0.item.id) == nil }.filter { found != nil || inside == nil || library.places[$0.item.id] == inside }
        arriving = Dictionary(uniqueKeysWithValues: coming.map { ($0.item.id, $0) })
        var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
        snapshot.appendSections([0])
        if let found {
            snapshot.appendItems(hovering.map(\.item.id) + found.filter { byID[$0] != nil })
        } else {
            // All has everything, but of folders only the outermost; what was added at once is one tile.
            let here = library.items.filter { library.places[$0.id] == inside || inside == nil && !$0.isFolder && library.group(of: $0.id) == nil }
            snapshot.appendItems((here + coming.map(\.item)).sorted { $0.created > $1.created }.map(\.id))
        }
        let moves = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let was = source.snapshot()
        if was.sectionIdentifiers != snapshot.sectionIdentifiers || was.itemIdentifiers != snapshot.itemIdentifiers {
            let chosen = grid.selectionIndexPaths.compactMap { source.itemIdentifier(for: $0) }
            source.apply(snapshot, animatingDifferences: moves)
            // Without animation, AppKit forgets what was selected.
            let lost = Set(chosen.compactMap { source.indexPath(for: $0) }).subtracting(grid.selectionIndexPaths)
            if !lost.isEmpty { grid.selectItems(at: lost, scrollPosition: []) }
        }
        // What has arrived keeps its tile. One that was renamed or hidden, or a folder with other things in it, is shown anew.
        let now = Dictionary(uniqueKeysWithValues: snapshot.itemIdentifiers.compactMap { id in byID[id].map { (id, look(of: $0)) } }), old = looks
        looks = now
        for id in Set(before.keys.filter { byID[$0] != nil || arriving[$0] != nil }).union(now.keys.filter { old[$0] != nil && old[$0] != now[$0] }) {
            if let path = source.indexPath(for: id), let tile = grid.item(at: path) as? ItemTile { fill(tile, id) }
        }
        empty.isHidden = snapshot.numberOfItems > 0
        empty.show(noResults: found != nil && !library.items.isEmpty, inFolder: inside != nil)
        view.window?.subtitle = library.saving == 0 ? "" : library.saving == 1 ? "Saving…" : "Saving \(library.saving) items…"
        onReload()
    }

    /// Shows what hovers over the window in the place where it would land: first.
    func hover(_ pasteboard: NSPasteboard?) {
        let now = pasteboard.map { DropReader($0).arrivals } ?? []
        guard !now.isEmpty || !hovering.isEmpty else { return }
        hovering = now
        reload(animated: true)
        if !now.isEmpty, let top = grid.enclosingScrollView {
            grid.scroll(CGPoint(x: 0, y: -top.contentInsets.top))
        }
    }

    private func fill(_ tile: ItemTile, _ id: UUID) {
        if let item = byID[id] {
            let look = look(of: item)
            tile.show(item, file: library.fileURL(of: item), content: library.content(of: item), inside: look.first.map { ItemTile.Inside(item: $0, file: library.fileURL(of: $0), content: library.content(of: $0)) }, count: look.count, isVeiled: look.isVeiled)
        } else if let arrival = arriving[id] { tile.show(arrival) }
        tile.isTarget = id == target
    }

    /// All that its tile shows.
    private struct Look: Equatable { var item: Item, first: [Item] = [], count = 0, isVeiled = false }
    private var looks: [UUID: Look] = [:], shownFolder: Item?
    private func look(of item: Item) -> Look {
        // Something in a hidden folder is as hidden as the folder, unless that one is open.
        let isVeiled = item.isHidden || library.above(item.id).prefix { $0 != inside || found != nil }.contains { byID[$0]?.isHidden == true }
        guard item.kind == .folder else { return Look(item: item, isVeiled: isVeiled) }
        let all = item.isGroup ? library.entries(of: item.id).reversed() : library.entries(of: item.id)   // what was added at once in its order
        return Look(item: item, first: Array(all.prefix(3)), count: all.count, isVeiled: isVeiled)
    }

    // MARK: Folders and hiding

    private var scrolled: [UUID?: CGPoint] = [:]   // how far down each was
    /// Shows a folder, or with nil everything. `focus`: the keys go to what is in it.
    func go(to folder: UUID?, focus: Bool = true, returning: Bool = false) {
        if found != nil { onSearchEnd() }
        guard folder != inside else { return }
        scrolled[inside] = grid.enclosingScrollView?.contentView.bounds.origin
        inside = folder
        grid.deselectAll(nil)
        reload(animated: false)
        if let top = grid.enclosingScrollView {
            view.layoutSubtreeIfNeeded()
            grid.scroll(returning ? scrolled[folder] ?? .zero : CGPoint(x: 0, y: -top.contentInsets.top))
        }
        if focus { view.window?.makeFirstResponder(grid) }
    }
    /// esc: out of a search, or else out of the folder.
    func leave() { if found != nil { onSearchEnd() } else { goBack(nil) } }
    @objc func goBack(_ sender: Any?) {
        if found != nil { onSearchEnd() }
        guard let was = inside else { return }
        go(to: library.places[was], returning: true)
        if let path = source.indexPath(for: was) { grid.selectItems(at: [path], scrollPosition: []) }
    }

    private var selected: [Item] { grid.selectionIndexPaths.sorted().compactMap(item(at:)) }

    /// What is dragged, and the tile it would go into.
    private(set) var dragged: [UUID] = []
    private var target: UUID?
    /// Over a folder, anything goes into it. Over another item, one of ours makes a folder of both. False: nothing would happen here.
    @discardableResult private func aim(_ point: NSPoint?, own: Bool = false) -> Bool {
        var new: UUID?
        if let point, let path = grid.indexPathForItem(at: grid.convert(point, from: nil)), let item = item(at: path) {
            let fits = item.kind == .folder ? !own || dragged.contains { library.canPut($0, in: item.id) && library.places[$0] != item.id }
                : own && found == nil && !dragged.contains { $0 == item.id || byID[$0]?.kind == .folder }
            if fits { new = item.id }
        }
        if new != target {
            let old = target
            target = new
            for id in [old, new].compactMap({ $0 }) { (source.indexPath(for: id).flatMap(grid.item(at:)) as? ItemTile)?.isTarget = id == new }
        }
        // What hovers goes into the folder then, not into its own place. That place stays, or the folder would move away from under the pointer.
        for one in hovering { (source.indexPath(for: one.item.id).flatMap(grid.item(at:)) as? ItemTile)?.view.alphaValue = target == nil ? 1 : 0 }
        return target != nil
    }
    private func dropOwn() -> Bool {
        guard let target, let item = byID[target] else { return false }
        let ids = dragged
        aim(nil)
        // After the drop has returned.
        DispatchQueue.main.async { [self] in
            if item.kind == .folder { library.put(ids, in: target) } else { makeFolder([target] + ids, in: library.places[target]) }
        }
        return true
    }

    private func makeFolder(_ ids: [UUID], in parent: UUID?) {
        guard let id = library.makeFolder(of: ids, in: parent) else { return }
        view.layoutSubtreeIfNeeded()
        guard let path = source.indexPath(for: id) else { return onName(id) }
        grid.deselectAll(nil)
        grid.selectItems(at: [path], scrollPosition: .nearestHorizontalEdge)
        DispatchQueue.main.async { [self] in startNaming(id) }   // it has its tile then
    }
    private func startNaming(_ id: UUID) {
        guard let path = source.indexPath(for: id), let tile = grid.item(at: path) as? ItemTile else { return }
        tile.rename { [weak self] name in
            guard let self else { return }
            if let name { library.rename(id, name) }
            if view.window?.firstResponder === view.window { view.window?.makeFirstResponder(grid) }
        }
    }

    @objc func newFolder(_ sender: Any?) { makeFolder(selected.map(\.id), in: inside) }
    /// An empty one, whatever is selected.
    @objc func addFolder(_ sender: Any?) { makeFolder([], in: found == nil ? inside : nil) }
    @objc func renameFolder(_ sender: Any?) { if let folder = selected.first { startNaming(folder.id) } }
    @objc func moveOut(_ sender: Any?) { library.moveUp(selected.map(\.id)) }
    @objc private func moveIn(_ sender: NSMenuItem) { if let folder = sender.representedObject as? UUID { library.put(selected.map(\.id), in: folder) } }
    @objc func hideOrShow(_ sender: Any?) {
        let all = selected
        library.hide(all.map(\.id), !all.allSatisfy(\.isHidden))
    }

    /// For the menu of a tile and the menu bar.
    static var actions: [NSMenuItem] {
        [("Quick Look", #selector(preview(_:)), "y", [.command], "eye"), ("Open", #selector(openSelected(_:)), "o", [.command], "arrow.up.forward.square"),
         ("Show in Finder", #selector(showInFinder(_:)), "r", [.command], "finder"),
         ("New Folder", #selector(newFolder(_:)), "n", [.command, .shift], "folder.badge.plus"), ("Rename", #selector(renameFolder(_:)), "", [], "pencil"),
         ("Move Out of Folder", #selector(moveOut(_:)), "", [], "arrow.up.folder"), ("Hide", #selector(hideOrShow(_:)), "l", [.command], "eye.slash")]
            .map { (title: String, action: Selector, key: String, with: NSEvent.ModifierFlags, symbol: String) in
                let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
                item.keyEquivalentModifierMask = with
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                return item
            }
    }
    static var deleting: NSMenuItem {
        let item = NSMenuItem(title: "Delete", action: #selector(delete(_:)), keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        return item
    }
    static func name(_ menuItem: NSMenuItem, isBack: Bool) {
        menuItem.title = isBack ? "Unhide" : "Hide"
        menuItem.image = NSImage(systemSymbolName: isBack ? "eye" : "eye.slash", accessibilityDescription: nil)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let move = menu.items.first(where: { $0.submenu != nil }), let list = move.submenu else { return }
        list.removeAllItems()
        for (folder, depth) in library.folderTree {
            let item = list.addItem(withTitle: folder.shownTitle, action: #selector(moveIn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = folder.id
            item.indentationLevel = depth
        }
        move.isHidden = !list.items.contains { isPossible($0) }
    }

    // MARK: Opening and dragging out

    private func item(at path: IndexPath) -> Item? { source.itemIdentifier(for: path).flatMap { byID[$0] } }

    /// A double-click: a folder opens, pages and posts have their own window, a link leads to the browser, and everything else is shown.
    private func open(_ path: IndexPath) {
        guard let item = item(at: path) else { return }
        if item.isGroup || [.file, .text, .color].contains(item.kind) { look(at: item.id) } else { open(item) }
    }

    private(set) var previewing: PreviewWindowController?
    private func look(at id: UUID, among some: [UUID]? = nil) {
        let window = previewing ?? PreviewWindowController(library: library)
        previewing = window
        window.onOpen = { [weak self] in self?.open($0) }
        window.onFinder = { [weak self] in self?.reveal(inFinder: [$0]) }
        window.show(id, among: some ?? shown.filter { !$0.isFolder }.map(\.id))
    }
    /// Of several selected things, the arrows go through those.
    @objc func preview(_ sender: Any?) {
        let all = selected.filter { !$0.isFolder }.map(\.id)
        if let first = all.first { look(at: first, among: all.count > 1 ? all : nil) }
    }
    @objc func openSelected(_ sender: Any?) { selected.forEach(open) }
    @objc func showInFinder(_ sender: Any?) { reveal(inFinder: selected.filter { $0.kind != .folder }) }
    private func reveal(inFinder items: [Item]) {
        let files = items.compactMap(library.place)
        if let lost = items.first(where: { library.place(of: $0) == nil }), files.isEmpty { return explain([(lost.title, lost.linked == nil ? CocoaError(.fileNoSuchFile) : Library.Failure.originalGone)]) }
        NSWorkspace.shared.activateFileViewerSelecting(files)
    }

    /// Opens the saved copy itself, so edits made in the other app are kept here.
    private func open(_ item: Item) {
        switch item.kind {
        case .file, .text:
            guard let file = library.existingFile(of: item) else {
                return explain([(item.title, item.linked == nil ? CocoaError(.fileNoSuchFile) : Library.Failure.originalGone)])
            }
            NSWorkspace.shared.open(file, configuration: NSWorkspace.OpenConfiguration())   // macOS itself says so if no app can open it
        case .link:
            if let post = library.post(of: item) { return show(post, of: item) }
            if let page = library.page(of: item) { return show(page, of: item) }
            if let url = item.url.flatMap(URL.init) { NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) }
        case .color:
            NSColorPanel.shared.color = item.nsColor
            NSColorPanel.shared.orderFront(nil)
        case .folder:
            if item.isGroup { look(at: item.id) } else { go(to: item.id) }
        }
    }

    private func show(_ post: Post, of item: Item) {
        let window = postWindows[item.id] ?? PostWindowController(post, folder: library.content(of: item), cut: item.cut, keep: { [library] in library.cut($0, of: item.id) }, complete: { [library] in library.complete(item, then: $0) },
                                                                 onClose: { [weak self] in self?.postWindows[item.id] = nil })
        postWindows[item.id] = window
        window.showWindow(nil)
    }

    private func show(_ page: Page, of item: Item) {
        let window = postWindows[item.id] ?? PageWindowController(page, folder: library.content(of: item), cut: item.cut, keep: { [library] in library.cut($0, of: item.id) }, complete: { [library] in library.complete(page: item, then: $0) },
                                                                  onClose: { [weak self] in self?.postWindows[item.id] = nil })
        postWindows[item.id] = window
        window.showWindow(nil)
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        item(at: indexPath).flatMap(library.pasteboardWriter)
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                        forItemsAt indexPaths: Set<IndexPath>) {
        grid.dragBegan = true
        dragged = indexPaths.compactMap { item(at: $0)?.id }
    }

    /// Where an item came from: the document in Finder, or the web page.
    private var original: (item: Item, place: URL)? {
        guard grid.selectionIndexPaths.count == 1, let item = grid.selectionIndexPaths.first.flatMap(item(at:)), item.kind != .link, item.linked == nil else { return nil }
        guard let place = item.url.flatMap(URL.init(string:)), place.isFileURL || ["http", "https"].contains(place.scheme) else { return nil }
        return (item, place)
    }
    @objc private func showOriginal(_ sender: Any?) {
        guard let (item, place) = original else { return }
        guard place.isFileURL else { NSWorkspace.shared.open(place); return }
        guard FileManager.default.fileExists(atPath: place.path) else { return explain([(item.title, CocoaError(.fileNoSuchFile))]) }
        NSWorkspace.shared.activateFileViewerSelecting([place])
    }

    /// Selects one that is saved, for Capture.
    func reveal(_ id: UUID) {
        let id = library.group(of: id) ?? id
        if found != nil { onSearchEnd() }
        if let inside, library.places[id] != inside { go(to: nil) }
        guard let path = source.indexPath(for: id) else { return }
        grid.deselectAll(nil)
        grid.selectItems(at: [path], scrollPosition: .centeredVertically)
        view.window?.makeFirstResponder(grid)
    }

    // MARK: Deleting

    @objc func delete(_ sender: Any?) { askToDelete(Set(grid.selectionIndexPaths.compactMap { source.itemIdentifier(for: $0) })) }
    func askToDelete(_ ids: Set<UUID>) {
        let folders = ids.filter { byID[$0]?.isFolder == true }, left = library.items.filter { !ids.contains($0.id) && library.group(of: $0.id) == nil && !folders.isDisjoint(with: library.above($0.id)) }.map(\.id)
        guard !left.isEmpty, let window = view.window else { return remove(ids) }
        let alert = NSAlert(), count = left.count == 1 ? "1 item" : "\(left.count) items"
        alert.messageText = folders.count == 1 ? "This folder has \(count) in it." : "These folders have \(count) in them."
        alert.informativeText = "If you delete only the folder, what is in it stays. What you delete goes to the Trash."
        alert.addButton(withTitle: "Delete Only the Folder\(folders.count == 1 ? "" : "s")")
        alert.addButton(withTitle: "Delete Everything").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] answer in
            if answer == .alertFirstButtonReturn { self?.remove(ids) } else if answer == .alertSecondButtonReturn { self?.remove(ids.union(left)) }
        }
    }
    private func remove(_ ids: Set<UUID>) {
        for id in ids { postWindows[id]?.close() }
        library.delete(ids)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let isPossible = isPossible(menuItem)
        // A tile's own menu has only what can be done with it.
        if menuItem.menu === grid.menu, menuItem.action != #selector(showOriginal(_:)) { menuItem.isHidden = !isPossible }
        return isPossible
    }
    private func isPossible(_ menuItem: NSMenuItem) -> Bool {
        let all = selected
        switch menuItem.action {
        case #selector(newFolder(_:)):
            menuItem.title = all.isEmpty ? "New Folder" : "New Folder with Selection"
            return found == nil
        case #selector(moveIn(_:)):
            guard let folder = menuItem.representedObject as? UUID else { return false }
            return all.contains { library.canPut($0.id, in: folder) && library.places[$0.id] != folder }
        case #selector(preview(_:)): return all.contains { !$0.isFolder }
        case #selector(openSelected(_:)): return !all.isEmpty && !all.contains(where: \.isGroup) && (all.count == 1 || !all.contains { $0.kind == .folder })
        case #selector(showInFinder(_:)): return all.contains { $0.kind != .folder }
        case #selector(renameFolder(_:)): return all.count == 1 && all[0].kind == .folder && !all[0].isHidden
        case #selector(moveOut(_:)): return all.contains { library.places[$0.id] != nil }
        case #selector(hideOrShow(_:)):
            Self.name(menuItem, isBack: !all.isEmpty && all.allSatisfy(\.isHidden))
            return !all.isEmpty
        case #selector(goBack(_:)): return inside != nil
        default: break
        }
        if menuItem.action == #selector(showOriginal(_:)) {
            menuItem.isHidden = original == nil
            menuItem.title = original?.place.isFileURL == false ? "Open Web Page" : "Show Its Document in Finder"
        }
        return menuItem.action != #selector(delete(_:)) || !grid.selectionIndexPaths.isEmpty
    }

    // MARK: Problems and questions

    private func ask(_ name: String, _ bytes: Int64, _ atLeast: Bool, _ answer: @escaping (Bool) -> Void) {
        let size = bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "en")))
        let alert = NSAlert()
        alert.messageText = atLeast ? "This is large: about \(size) or more. Save it?" : "This is large: \(size). Save it?"
        alert.informativeText = "“\(name)” waits until you decide."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don’t Save").keyEquivalent = "\u{1b}"
        surface()
        if let window = view.window, window.isVisible {
            alert.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
        } else { answer(alert.runModal() == .alertFirstButtonReturn) }
    }

    /// Another app is in front after a capture: the window comes up over it, without taking the keyboard.
    private func surface() {
        guard !NSApp.isActive, SelfTest.requestedFolder == nil else { return }
        view.window?.orderFrontRegardless()
        NSApp.requestUserAttention(.informationalRequest)
    }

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
            surface()
            if let window = view.window, window.isVisible { alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }
}

/// Double-clicking a tile opens it; right-clicking selects it first, as in Finder. Shift-clicking selects everything from the last
/// clicked tile to this one.
final class ItemsGrid: NSCollectionView {
    var onOpen: (IndexPath) -> Void = { _ in }
    var onEscape: () -> Void = {}, onSpace: () -> Void = {}
    var onReturn: (() -> Void)?
    /// Which item is at a place, and where an item is: things arrive while others are selected.
    var identify: (IndexPath) -> UUID? = { _ in nil }, find: (UUID) -> IndexPath? = { _ in nil }
    var dragBegan = false
    private var last: UUID?, range: Set<IndexPath> = []

    override func mouseDown(with event: NSEvent) {
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        dragBegan = false
        if event.modifierFlags.contains(.shift), let path {
            let start = last.flatMap(find) ?? selectionIndexPaths.min() ?? path, new = Self.all(from: start, to: path)
            // Another ⇧-click changes the range; with ⌘ what else is selected stays.
            deselectItems(at: (event.modifierFlags.contains(.command) ? range : selectionIndexPaths).subtracting(new))
            selectItems(at: new, scrollPosition: [])
            range = new
            last = identify(start)
            window?.makeFirstResponder(self)
            return
        }
        range = []
        last = path.flatMap(identify)
        super.mouseDown(with: event)   // selects, or starts a drag
        guard event.clickCount == 2, !dragBegan, let path,
              event.modifierFlags.isDisjoint(with: [.command, .shift, .control]) else { return }
        onOpen(path)
    }

    /// All in one section.
    static func all(from: IndexPath, to: IndexPath) -> Set<IndexPath> {
        Set((min(from.item, to.item)...max(from.item, to.item)).map { IndexPath(item: $0, section: to.section) })
    }

    /// ⌘⌫ is in the menu, as in Finder; ⌫ alone works too.
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{7f}", event.modifierFlags.isDisjoint(with: [.command, .shift, .control, .option]), !selectionIndexPaths.isEmpty {
            NSApp.sendAction(#selector(ItemsViewController.delete(_:)), to: nil, from: self)
        } else if event.charactersIgnoringModifiers == "\u{1b}" { onEscape()
        } else if event.keyCode == 49, event.modifierFlags.isDisjoint(with: [.command, .shift, .control, .option]), !selectionIndexPaths.isEmpty { onSpace()
        } else if event.keyCode == 36, let onReturn { onReturn()
        } else { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { deselectAll(nil); return super.menu(for: event) }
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
    private let onHover: (NSPasteboard?) -> Void   // nil: no longer
    /// Whether a drag started here; where it is, and whether it would go into something there; letting go of it.
    var isOwn: (Any?) -> Bool = { _ in false }, onAim: (NSPoint?, Bool) -> Bool = { _, _ in false }, onOwnDrop: () -> Bool = { false }

    init(content: NSView, empty: NSView, onHover: @escaping (NSPasteboard?) -> Void, onDrop: @escaping (NSPasteboard) -> Bool) {
        self.content = content
        self.empty = empty
        self.onDrop = onDrop
        self.onHover = onHover
        super.init(frame: .zero)
        [content, empty, highlight].forEach(addSubview)
        highlight.isHidden = true
        registerForDraggedTypes(DropReader.acceptedTypes + [Library.folderType])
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
        if isOwn(sender.draggingSource) { return operation }
        highlight.isHidden = operation.isEmpty
        if !operation.isEmpty { onHover(sender.draggingPasteboard) }
        return operation
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(for: sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { end() }
    override func draggingEnded(_ sender: NSDraggingInfo) { end() }
    private func end() {
        highlight.isHidden = true
        _ = onAim(nil, false)
        onHover(nil)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { isOwn(sender.draggingSource) ? onOwnDrop() : onDrop(sender.draggingPasteboard) }

    /// Never a move: the other app would delete its original. Of this app only tiles, to put them in a folder: the rest is already saved.
    private func operation(for sender: NSDraggingInfo) -> NSDragOperation {
        if isOwn(sender.draggingSource) { return onAim(sender.draggingLocation, true) ? .generic : [] }
        guard sender.draggingSource == nil else { return [] }
        _ = onAim(sender.draggingLocation, false)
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
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.05).cgColor
    }
}

final class EmptyView: NSView {
    private let symbol = NSImageView(), title = NSTextField(labelWithString: ""), hint = NSTextField(labelWithString: "")

    func show(noResults: Bool, inFolder: Bool = false) {
        symbol.image = NSImage(systemSymbolName: noResults ? "magnifyingglass" : "tray.and.arrow.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 44, weight: .regular))
        title.stringValue = noResults ? "No Results" : "No Items"
        hint.stringValue = noResults ? "Check the spelling or try another word." : inFolder ? "Drag anything here to save it in this folder." : "Drag anything here to save it."
    }

    init() {
        super.init(frame: .zero)
        show(noResults: false)
        symbol.contentTintColor = .tertiaryLabelColor
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.textColor = .secondaryLabelColor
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
