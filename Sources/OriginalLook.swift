import AppKit
import WebKit

/// A saved page or post as its site showed it (Original.html), with scripts switched off. Links open in the browser.
final class OriginalLook: NSObject, WKNavigationDelegate {
    let web: WKWebView
    private let folder: URL
    private var file: URL { folder.appending(path: Original.fileName) }
    /// Everything is there to see.
    private(set) var isShown = false
    /// Opens what a link leads to from the saved copy, if it's there. Otherwise the link opens in the browser.
    var opensSaved: ((URL) -> Bool)?

    /// What was taken out.
    private var cut: [[String]] = []

    init(_ folder: URL) {
        self.folder = folder
        let settings = WKWebViewConfiguration()
        settings.defaultWebpagePreferences.allowsContentJavaScript = false
        settings.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 820, height: 820), configuration: settings)
        super.init()
        web.navigationDelegate = self
    }
    func load(without cut: [[String]] = []) {
        self.cut = cut
        isShown = false
        web.configuration.userContentController.removeAllUserScripts()
        if !cut.isEmpty { web.configuration.userContentController.addUserScript(WKWebView.cutting(cut)) }
        web.loadFileURL(file, allowingReadAccessTo: folder)
    }

    func show(without cut: [[String]], closing part: CutPart? = nil) {
        self.cut = cut
        web.show(cut, closing: part?.names)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if url.isFileURL { return url.path == file.path ? .allow : .cancel }
        if action.navigationType == .linkActivated, opensSaved?(url) == true { return .cancel }
        if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) }
        return .cancel
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isShown = true }

    /// As wide as it was in the browser, as sites arrange themselves by that.
    static func widen(_ window: NSWindow, to width: CGFloat) {
        guard let screen = (window.screen ?? NSScreen.main)?.visibleFrame, window.frame.width < min(width, screen.width) else { return }
        var frame = window.frame
        frame.size.width = min(width, screen.width)
        frame.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
        window.setFrame(frame, display: true, animate: window.isVisible)
    }

    static let item = NSToolbarItem.Identifier("Look")
    /// The switch between Gist's look and the site's.
    static func choice(_ isOriginal: Bool, _ target: AnyObject, _ action: Selector) -> NSToolbarItemGroup {
        let group = NSToolbarItemGroup(itemIdentifier: item, titles: ["Reader", "Original"], selectionMode: .selectOne, labels: ["Reader", "Original"], target: target, action: action)
        group.selectedIndex = isOriginal ? 1 : 0
        group.label = "Look"
        group.toolTip = "Only what there is to read and see, or the page as its site shows it"
        return group
    }
}
