import AppKit
import WebKit

/// A saved page, from its saved copy only, in one of two looks: PageView, or the site's own. Links open in the browser.
final class PageWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, CutButtons {
    private var page: Page
    private let folder: URL
    private let complete: (@escaping (Page?) -> Void) -> Progress
    private let onClose: () -> Void
    /// Gist's own look, while it's shown.
    private(set) var reader: PageView?
    /// A comic's saved pages, while they're open over its site's own look.
    private(set) var leaves: PageView?
    private var trying: Progress?
    /// Once everything is there to see.
    var isShown: Bool { !isOriginal || own.isShown }
    /// The page itself: only for its own look.
    private lazy var own = OriginalLook(folder, without: cutter.cut)
    private(set) var cutter: Cutter!
    var web: WKWebView { own.web }

    /// `cut`: what was taken out; `keep` remembers what is.
    init(_ page: Page, folder: URL, cut: [[String]]? = nil, keep: @escaping ([[String]]) -> Void = { _ in }, complete: @escaping (@escaping (Page?) -> Void) -> Progress, onClose: @escaping () -> Void) {
        self.page = page
        self.folder = folder
        self.complete = complete
        self.onClose = onClose
        let window = PostWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 820), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                backing: .buffered, defer: false)
        window.title = page.title
        window.subtitle = page.site
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: 380, height: 300)
        window.center()
        super.init(window: window)
        window.delegate = self
        cutter = Cutter(cut, in: window, keep: keep)
        cutter.view = { [weak self] in self.flatMap { $0.leaves ?? $0.reader ?? ($0.isOriginal ? $0.web : nil) } }
        cutter.show = { [weak self] cut, part in
            guard let self else { return }
            (leaves ?? reader)?.show(without: cut, closing: part)
            if isOriginal { own.show(without: cut, closing: leaves == nil ? part : nil) }
        }
        cutter.changed = { [weak self] in
            guard let self, let window = self.window else { return }
            Cutter.arrange(window.toolbar, isOn: cutter.isOn, hasCut: !cutter.cut.isEmpty)
            window.subtitle = cutter.isOn ? Cutter.says : self.page.site
        }
        let toolbar = NSToolbar(identifier: "Page")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        own.opensSaved = { [weak self] in self?.turn(to: $0) ?? false }
        show(original: UserDefaults.standard.bool(forKey: Self.choice) || page.content.isEmpty)   // nothing for Reader: a map, a drawing app
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The page in its own look, or in Gist's. The one used last is used for the next page too.
    private static let choice = "Original Look"
    private var hasOriginal: Bool { page.originalWidth != nil }
    private(set) var isOriginal = false

    private func load() {
        reader?.stop()
        reader = nil
        close(leaves)
        if isOriginal {
            window?.contentView = web
            own.load()
        } else {
            let view = PageView(page, without: cutter.cut, folder: folder)
            reader = view
            window?.contentView = view
        }
        window?.makeFirstResponder(window?.contentView)
        cutter.place()
    }
    @objc func removeParts(_ sender: Any?) { cutter.turn(on: !cutter.isOn) }
    @objc func restoreParts(_ sender: Any?) { cutter.restoreAll() }
    func show(original: Bool) {
        isOriginal = original && hasOriginal
        if isOriginal, let window, let width = page.originalWidth { OriginalLook.widen(window, to: width) }
        (window?.toolbar?.items.first { $0.itemIdentifier == Self.looks } as? NSToolbarItemGroup)?.selectedIndex = isOriginal ? 1 : 0
        load()
    }

    // MARK: A comic's pages from its own look

    /// A miniature there leads to a page on the site. That page is saved, so it's shown from here, with the others below it.
    private func turn(to address: URL) -> Bool {
        func plain(_ text: String) -> String { String(text.prefix { $0 != "#" }) }
        let all = page.without(cutter.cut).leaves
        guard isOriginal, let index = all.firstIndex(where: { plain($0.page) == plain(address.absoluteString) }), all[index].picture?.file != nil else { return false }
        let view = PageView(page, without: cutter.cut, folder: folder) { [weak self] in self?.goBack(nil) }
        leaves = view
        window?.contentView = view
        window?.layoutIfNeeded()
        view.turn(to: all[..<index].count { $0.picture?.file != nil })
        window?.makeFirstResponder(view)
        window?.toolbar?.insertItem(withItemIdentifier: Self.back, at: 0)
        cutter.place()
        return true
    }
    /// To the site's own look, where it was.
    @objc func goBack(_ sender: Any?) {
        guard let view = leaves else { return }
        close(view)
        window?.contentView = web
        window?.makeFirstResponder(web)
        cutter.place()
    }
    private func close(_ view: PageView?) {
        guard let view else { return }
        view.stop()
        leaves = nil
        if let toolbar = window?.toolbar, let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == Self.back }) { toolbar.removeItem(at: index) }
    }

    @objc private func look(_ sender: NSToolbarItemGroup) {
        UserDefaults.standard.set(sender.selectedIndex == 1, forKey: Self.choice)
        show(original: sender.selectedIndex == 1)
    }

    func windowWillClose(_ notification: Notification) {
        reader?.stop()
        leaves?.stop()
        window?.contentView = nil
        onClose()
    }

    // MARK: Its buttons

    private static let original = NSToolbarItem.Identifier("Original"), again = NSToolbarItem.Identifier("Again"), back = NSToolbarItem.Identifier("Back"), looks = OriginalLook.item
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace] + (hasOriginal ? [Self.looks] : []) + [Cutter.restore, Cutter.button] + (page.missing > 0 ? [Self.again] : []) + [Self.original] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, Self.back, Self.looks, Cutter.restore, Cutter.button, Self.again, Self.original] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        if id == Self.looks { return OriginalLook.choice(isOriginal, self, #selector(look)) }
        if id == Cutter.button || id == Cutter.restore { return Cutter.item(id, self) }
        if id == Self.back {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Back"
            item.toolTip = "Back to the comic’s own page (esc)"
            item.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: item.label)
            item.isBordered = true
            item.isNavigational = true
            item.target = self
            item.action = #selector(goBack)
            return item
        }
        let item = NSToolbarItem(itemIdentifier: id), isAgain = id == Self.again
        item.label = isAgain ? "Try Again" : "Open Original"
        item.toolTip = isAgain ? "Download the \(page.missing) missing files again" : "Open the page on its site"
        item.image = NSImage(systemSymbolName: isAgain ? "arrow.clockwise" : "safari", accessibilityDescription: item.label)
        item.isBordered = true
        item.target = self
        item.action = isAgain ? #selector(tryAgain) : #selector(openOriginal)
        item.autovalidates = !isAgain
        return item
    }

    @objc private func openOriginal() { if let url = URL(string: page.url) { NSWorkspace.shared.open(url) } }

    @objc private func tryAgain() {
        guard trying == nil else { return }
        window?.subtitle = "Downloading…"
        trying = complete { [weak self] done in
            guard let self else { return }
            trying = nil
            if let done { page = done }
            window?.subtitle = page.missing == 0 ? page.site : "\(page.missing) still missing"
            if page.missing == 0, let toolbar = window?.toolbar, let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == Self.again }) { toolbar.removeItem(at: index) }
            load()
        }
    }
}
