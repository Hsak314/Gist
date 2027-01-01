import AppKit
import WebKit

/// A saved page, from its saved copy only, in one of two looks: PageView, or the site's own. Links open in the browser.
final class PageWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private var page: Page
    private let folder: URL
    private let complete: (@escaping (Page?) -> Void) -> Progress
    private let onClose: () -> Void
    /// Gist's own look, while it's shown.
    private(set) var reader: PageView?
    private var trying: Progress?
    /// Once everything is there to see.
    var isShown: Bool { !isOriginal || own.isShown }
    /// The page itself: only for its own look.
    private lazy var own = OriginalLook(folder)
    var web: WKWebView { own.web }

    init(_ page: Page, folder: URL, complete: @escaping (@escaping (Page?) -> Void) -> Progress, onClose: @escaping () -> Void) {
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
        let toolbar = NSToolbar(identifier: "Page")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        window.toolbar = toolbar
        window.toolbarStyle = .unified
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
        if isOriginal {
            window?.contentView = web
            own.load()
        } else {
            let view = PageView(page, folder: folder)
            reader = view
            window?.contentView = view
        }
        window?.makeFirstResponder(window?.contentView)
    }
    func show(original: Bool) {
        isOriginal = original && hasOriginal
        if isOriginal, let window, let width = page.originalWidth { OriginalLook.widen(window, to: width) }
        (window?.toolbar?.items.first { $0.itemIdentifier == Self.looks } as? NSToolbarItemGroup)?.selectedIndex = isOriginal ? 1 : 0
        load()
    }
    @objc private func look(_ sender: NSToolbarItemGroup) {
        UserDefaults.standard.set(sender.selectedIndex == 1, forKey: Self.choice)
        show(original: sender.selectedIndex == 1)
    }

    func windowWillClose(_ notification: Notification) {
        reader?.stop()
        window?.contentView = nil
        onClose()
    }

    // MARK: Its buttons

    private static let original = NSToolbarItem.Identifier("Original"), again = NSToolbarItem.Identifier("Again"), looks = OriginalLook.item
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace] + (hasOriginal ? [Self.looks] : []) + (page.missing > 0 ? [Self.again] : []) + [Self.original] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, Self.looks, Self.again, Self.original] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        if id == Self.looks { return OriginalLook.choice(isOriginal, self, #selector(look)) }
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
