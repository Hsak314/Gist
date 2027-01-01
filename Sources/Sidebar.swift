import AppKit

/// All, and below it the folders, in each other as deep as the owner likes. A click shows what is in one, and anything can be dropped on them.
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate, NSMenuItemValidation, NSTextFieldDelegate {
    /// A row. Without a folder: All.
    private final class Node: NSObject {
        let id: UUID?
        var folder: Item?, isVeiled = false, inside: [Node] = []
        init(_ id: UUID?) { self.id = id }
    }
    private struct Row: Equatable { let id: UUID, title: String, depth: Int, isVeiled: Bool }

    private let library: Library, items: ItemsViewController
    let outline = FolderList()
    private let all = Node(nil)
    private var nodes: [UUID: Node] = [:], tops: [Node] = [], rows: [Row] = []
    private var current: UUID?, isReloading = false, dragged: [UUID] = [], pointed: Node?
    private var naming: (id: UUID, field: NSTextField)?

    init(library: Library, items: ItemsViewController) {
        self.library = library
        self.items = items
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let column = NSTableColumn(identifier: .init("Folder"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.allowsEmptySelection = false
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked(_:))
        outline.onDelete = { [unowned self] in delete(nil) }
        outline.onEscape = { [unowned self] in items.leave() }
        outline.onPress = { [unowned self] row in
            isReloading = true   // it opens when the button is let go, not before
            outline.selectRowIndexes([row], byExtendingSelection: false)
            isReloading = false
        }
        outline.onPressed = { [unowned self] in reload() }   // after a drag, what is open is the selected one again
        outline.registerForDraggedTypes(DropReader.acceptedTypes + [Library.folderType])
        outline.setDraggingSourceOperationMask(.every, forLocal: true)
        outline.setDraggingSourceOperationMask([], forLocal: false)
        outline.setAccessibilityLabel("Folders")
        let menu = NSMenu()
        (ItemsViewController.actions + [ItemsViewController.deleting]).forEach { $0.target = self; menu.addItem($0) }
        menu.delegate = self
        outline.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        view = scroll
        reload()
    }

    // MARK: What it shows

    private static let opened = "Open Folders"
    private var open: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.opened) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.opened) }
    }

    func reload() {
        guard isViewLoaded, naming == nil else { return }   // after naming it's done anyway
        isReloading = true
        defer { isReloading = false }
        let tree = library.folderTree
        let now = tree.map { one in Row(id: one.folder.id, title: one.folder.title, depth: one.depth, isVeiled: isVeiled(one.folder)) }
        if now != rows || outline.numberOfRows == 0 {
            rows = now
            var known: [UUID: Node] = [:], line: [Node] = []
            tops = []
            for (folder, depth) in tree {
                let node = nodes[folder.id] ?? Node(folder.id)
                (node.folder, node.isVeiled, node.inside) = (folder, isVeiled(folder), [])
                known[folder.id] = node
                line = Array(line.prefix(depth))
                if let parent = line.last { parent.inside.append(node) } else { tops.append(node) }
                line.append(node)
            }
            nodes = known
            outline.reloadData()
            let open = open
            for one in tree where open.contains(one.folder.id.uuidString) { outline.expandItem(nodes[one.folder.id]) }   // each after the one it's in
        }
        let isNew = current != items.inside
        current = items.inside
        if isNew, let current { reveal(current) }
        let row = outline.row(forItem: node(current))
        if row >= 0, outline.selectedRow != row { outline.selectRowIndexes([row], byExtendingSelection: false) }
    }
    private func isVeiled(_ folder: Item) -> Bool { folder.isHidden || library.above(folder.id).contains { above in library.items.first { $0.id == above }?.isHidden == true } }
    private func node(_ id: UUID?) -> Node { id.flatMap { nodes[$0] } ?? all }
    /// Opens the folders around one.
    private func reveal(_ id: UUID) { for one in library.above(id).reversed() { outline.expandItem(nodes[one]) } }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? Node)?.inside.count ?? tops.count + 1 }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? Node)?.inside[index] ?? (index == 0 ? all : tops[index - 1]) }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.inside.isEmpty == false }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let cell = outlineView.makeView(withIdentifier: FolderCell.id, owner: nil) as? FolderCell ?? FolderCell()
        cell.show(node.folder?.title ?? "All", symbol: node.id == nil ? "tray.full" : "folder", isVeiled: node.isVeiled)
        return cell
    }
    func outlineViewItemDidExpand(_ notification: Notification) { note(notification) { open.insert($0) } }
    func outlineViewItemDidCollapse(_ notification: Notification) { note(notification) { open.remove($0) } }
    private func note(_ notification: Notification, _ change: (String) -> Void) {
        guard !isReloading, let id = (notification.userInfo?["NSObject"] as? Node)?.id else { return }
        change(id.uuidString)
    }

    // MARK: Going there

    func outlineViewSelectionDidChange(_ notification: Notification) { if !isReloading { clicked(nil) } }
    @objc private func clicked(_ sender: Any?) {
        guard naming == nil, outline.selectedRow >= 0, let node = outline.item(atRow: outline.selectedRow) as? Node else { return }
        items.go(to: node.id, focus: false)
    }

    // MARK: Dropping on them

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? { (item as? Node)?.folder.flatMap(library.pasteboardWriter) }
    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
        dragged = draggedItems.compactMap { ($0 as? Node)?.id }
    }
    /// Of a drag from this app: what is in it.
    private func own(_ info: NSDraggingInfo) -> [UUID]? {
        switch info.draggingSource as AnyObject? {
        case let source? where source === outline: dragged
        case let source? where source === items.grid: items.dragged
        default: nil
        }
    }
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let node = item as? Node ?? all
        outline.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)   // the order is by name: nothing goes between two
        if let own = own(info) { return own.contains { library.canPut($0, in: node.id) && library.places[$0] != node.id } ? .generic : [] }
        guard info.draggingSource == nil else { return [] }
        return [.copy, .generic, .link].first { info.draggingSourceOperationMask.contains($0) } ?? []
    }
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        let folder = (item as? Node)?.id
        guard let own = own(info) else { return items.save(from: info.draggingPasteboard, into: folder) }
        DispatchQueue.main.async { [library] in library.put(own, in: folder) }   // after the drop has returned
        return true
    }

    // MARK: Naming

    /// Lets the owner type a name in the list.
    func startNaming(_ id: UUID) {
        reload()
        reveal(id)
        let row = outline.row(forItem: nodes[id])
        guard naming == nil, row >= 0, nodes[id]?.isVeiled == false else { return }
        outline.scrollRowToVisible(row)
        guard let field = (outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? FolderCell)?.textField else { return }
        naming = (id, field)
        field.delegate = self
        field.isEditable = true
        view.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }
    private func stopNaming(_ keeps: Bool) {
        guard let (id, field) = naming else { return }
        naming = nil
        let new = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), before = nodes[id]?.folder?.title ?? ""
        field.abortEditing()
        field.isEditable = false
        field.stringValue = before
        if keeps, !new.isEmpty, new != before { library.rename(id, new) } else { reload() }
        if view.window?.firstResponder === view.window { view.window?.makeFirstResponder(outline) }
    }
    func controlTextDidEndEditing(_ notification: Notification) { stopNaming(true) }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        stopNaming(false)
        return true
    }

    // MARK: The menu, and the menu bar while the keys go here

    func menuWillOpen(_ menu: NSMenu) { pointed = outline.clickedRow < 0 ? all : outline.item(atRow: outline.clickedRow) as? Node }
    func menuDidClose(_ menu: NSMenu) { DispatchQueue.main.async { self.pointed = nil } }   // what was chosen comes after this
    /// The folder that was right-clicked, or else the one that's open. Nil: All.
    private var chosen: Item? { (pointed ?? node(current)).folder }

    @objc func newFolder(_ sender: Any?) { if let id = library.makeFolder(of: [], in: chosen?.id) { startNaming(id) } }
    @objc func renameFolder(_ sender: Any?) { if let chosen { startNaming(chosen.id) } }
    @objc func moveOut(_ sender: Any?) { if let chosen { library.moveUp([chosen.id]) } }
    @objc func hideOrShow(_ sender: Any?) { if let chosen { library.hide([chosen.id], !chosen.isHidden) } }
    @objc func delete(_ sender: Any?) { if let chosen { items.askToDelete([chosen.id]) } }
    @objc func goBack(_ sender: Any?) { items.goBack(sender) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let chosen = chosen
        let isPossible = switch menuItem.action {
        case #selector(newFolder(_:)): true
        case #selector(goBack(_:)): items.inside != nil
        case #selector(renameFolder(_:)): chosen.map { node($0.id).isVeiled == false } ?? false
        case #selector(moveOut(_:)): chosen.map { library.places[$0.id] != nil } ?? false
        default: chosen != nil
        }
        if menuItem.action == #selector(newFolder(_:)) { menuItem.title = chosen == nil ? "New Folder" : "New Folder Inside" }
        if menuItem.action == #selector(hideOrShow(_:)) { ItemsViewController.name(menuItem, isBack: chosen?.isHidden == true) }
        if menuItem.menu === outline.menu { menuItem.isHidden = !isPossible }
        return isPossible
    }
}

/// ⌫ and esc, as in the grid. And a folder can be dragged at any speed: of a row that isn't selected, AppKit takes a slow pull for a click.
final class FolderList: NSOutlineView {
    var onDelete: () -> Void = {}, onEscape: () -> Void = {}, onPress: (Int) -> Void = { _ in }, onPressed: () -> Void = {}
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        func pressed() -> Int? {   // on its name, not on the triangle
            let row = row(at: point)
            return row >= 0 && !isRowSelected(row) && frameOfCell(atColumn: 0, row: row).contains(point) ? row : nil
        }
        guard event.clickCount == 1, !event.modifierFlags.contains(.control), pressed() != nil else { return super.mouseDown(with: event) }
        window?.makeFirstResponder(self)   // ends the typing of a name, which can move the rows
        if let row = pressed() { onPress(row) }
        super.mouseDown(with: event)       // returns when the button is let go or a drag begins
        onPressed()
    }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{7f}", event.modifierFlags.isDisjoint(with: [.command, .shift, .control, .option]) { onDelete()
        } else if event.charactersIgnoringModifiers == "\u{1b}" { onEscape()
        } else { super.keyDown(with: event) }
    }
}

private final class FolderCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("FolderCell")
    private let veil = NSImageView()

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        let name = NSTextField(labelWithString: ""), symbol = NSImageView()
        name.lineBreakMode = .byTruncatingTail
        name.cell?.sendsActionOnEndEditing = true
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        veil.imageScaling = .scaleNone
        for part in [symbol, name, veil] { part.translatesAutoresizingMaskIntoConstraints = false; addSubview(part) }
        (textField, imageView) = (name, symbol)
        NSLayoutConstraint.activate([
            symbol.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), symbol.centerYAnchor.constraint(equalTo: centerYAnchor), symbol.widthAnchor.constraint(equalToConstant: 20),
            name.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 6), name.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            veil.leadingAnchor.constraint(equalTo: name.leadingAnchor), veil.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ title: String, symbol: String, isVeiled: Bool) {
        textField?.stringValue = title
        textField?.isHidden = isVeiled
        imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        veil.isHidden = !isVeiled
        setAccessibilityLabel(isVeiled ? "Hidden folder" : title)
        drawVeil()
    }
    private func drawVeil() {
        guard !veil.isHidden else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance { veil.image = Blur.words(CGSize(width: 96, height: 28), [CGRect(x: 8, y: 10, width: 76, height: 8)]) }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        drawVeil()
    }
}
