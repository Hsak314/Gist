import AppKit
import WebKit

/// A saved page, from its saved copy only: Page.html with scripts switched off. Links open in the browser.
final class PageWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, WKNavigationDelegate {
    private var page: Page
    private let folder: URL
    private let complete: (@escaping (Page?) -> Void) -> Progress
    private let onClose: () -> Void
    let web: WKWebView
    private var trying: Progress?
    /// Once everything is there to see.
    private(set) var isShown = false

    init(_ page: Page, folder: URL, complete: @escaping (@escaping (Page?) -> Void) -> Progress, onClose: @escaping () -> Void) {
        self.page = page
        self.folder = folder
        self.complete = complete
        self.onClose = onClose
        let settings = WKWebViewConfiguration()
        settings.defaultWebpagePreferences.allowsContentJavaScript = false
        settings.websiteDataStore = .nonPersistent()
        settings.userContentController.addUserScript(WKUserScript(source: Self.arrows, injectionTime: .atDocumentEnd, forMainFrameOnly: true))   // ours, not the page's
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 820, height: 820), configuration: settings)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 820, height: 820), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = page.title
        window.subtitle = page.site
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: 380, height: 300)
        window.contentView = web
        window.center()
        super.init(window: window)
        window.delegate = self
        web.navigationDelegate = self
        let toolbar = NSToolbar(identifier: "Page")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        window.initialFirstResponder = web
        show(original: UserDefaults.standard.bool(forKey: Self.choice))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The page in its own look, or in Gist's. The one used last is used for the next page too.
    private static let choice = "Original Look"
    private var hasOriginal: Bool { page.originalWidth != nil }
    private(set) var isOriginal = false
    private var file: URL { folder.appending(path: isOriginal ? Original.fileName : Page.shown) }

    private func load() {
        isShown = false
        web.loadFileURL(file, allowingReadAccessTo: folder)
    }
    func show(original: Bool) {
        isOriginal = original && hasOriginal
        if isOriginal, let window, let width = page.originalWidth, let screen = (window.screen ?? NSScreen.main)?.visibleFrame, window.frame.width < min(width, screen.width) {
            var frame = window.frame   // as wide as it was in the browser, as sites arrange themselves by that
            frame.size.width = min(width, screen.width)
            frame.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
            window.setFrame(frame, display: true, animate: window.isVisible)
        }
        (window?.toolbar?.items.first { $0.itemIdentifier == Self.looks } as? NSToolbarItemGroup)?.selectedIndex = isOriginal ? 1 : 0
        load()
    }
    @objc private func look(_ sender: NSToolbarItemGroup) {
        UserDefaults.standard.set(sender.selectedIndex == 1, forKey: Self.choice)
        show(original: sender.selectedIndex == 1)
    }

    /// Left and right go from page to page of a comic.
    private static let arrows = """
    document.addEventListener('keydown', event => {
      const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key], pages = [...document.querySelectorAll('.pages > *, .strip main img')];
      if (!step || !pages.length || event.metaKey || event.altKey || event.ctrlKey) return;
      const at = pages.findLastIndex(page => page.getBoundingClientRect().top <= 12), next = pages[at + step];
      if (next) next.scrollIntoView(); else if (step < 0) scrollTo(0, 0);
      event.preventDefault();
    });
    """

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if url.isFileURL { return url.path == file.path ? .allow : .cancel }
        if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) }
        return .cancel
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isShown = true }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil   // stops its videos
        onClose()
    }

    // MARK: Its buttons

    private static let original = NSToolbarItem.Identifier("Original"), again = NSToolbarItem.Identifier("Again"), looks = NSToolbarItem.Identifier("Look")
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace] + (hasOriginal ? [Self.looks] : []) + (page.missing > 0 ? [Self.again] : []) + [Self.original] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, Self.looks, Self.again, Self.original] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        if id == Self.looks {
            let group = NSToolbarItemGroup(itemIdentifier: id, titles: ["Reader", "Original"], selectionMode: .selectOne, labels: ["Reader", "Original"], target: self, action: #selector(look))
            group.selectedIndex = isOriginal ? 1 : 0
            group.label = "Look"
            group.toolTip = "Only what there is to read and see, or the page as its site shows it"
            return group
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
