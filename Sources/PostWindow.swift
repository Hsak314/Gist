import AVKit

/// A saved post, from its saved copy only, in one of two looks: PostView, or X's own. Links open in the browser.
final class PostWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, CutButtons {
    private var post: Post
    private let folder: URL
    private let complete: (@escaping (Post?) -> Void) -> Progress
    private let onClose: () -> Void
    private(set) var reader: PostView?
    private(set) lazy var own = OriginalLook(folder)
    private(set) var cutter: Cutter!
    private(set) var isOriginal = false
    private var isClosed = false

    init(_ post: Post, folder: URL, cut: [[String]]? = nil, keep: @escaping ([[String]]) -> Void = { _ in }, complete: @escaping (@escaping (Post?) -> Void) -> Progress, onClose: @escaping () -> Void) {
        self.post = post
        self.folder = folder
        self.complete = complete
        self.onClose = onClose
        let window = PostWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = post.site == .x ? "Post on X" : post.place ?? "Post on Reddit"
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: 380, height: 300)
        window.center()
        super.init(window: window)
        window.delegate = self
        cutter = Cutter(cut, in: window, keep: keep)
        cutter.view = { [weak self] in self.flatMap { $0.reader ?? ($0.isOriginal ? $0.own.web : nil) } }
        cutter.show = { [weak self] in
            self?.reader?.show(without: $0, closing: $1)
            if self?.isOriginal == true { self?.own.show(without: $0, closing: $1) }
        }
        cutter.changed = { [weak self] in
            guard let self, let window = self.window else { return }
            Cutter.arrange(window.toolbar, isOn: cutter.isOn, hasCut: !cutter.cut.isEmpty)
            window.subtitle = cutter.isOn ? Cutter.says : ""
        }
        let toolbar = NSToolbar(identifier: post.originalWidth == nil ? "Post" : "Post in Two Looks")
        toolbar.displayMode = .iconOnly
        toolbar.delegate = self
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        show(original: UserDefaults.standard.bool(forKey: Self.choice))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The look used last is used for the next post too. Pages have a choice of their own.
    private static let choice = "Original Look of Posts"
    func show(original: Bool) {
        isOriginal = original && post.originalWidth != nil
        (window?.toolbar?.items.first { $0.itemIdentifier == OriginalLook.item } as? NSToolbarItemGroup)?.selectedIndex = isOriginal ? 1 : 0
        reader?.stop()
        reader = nil
        if isOriginal {
            if let window, let width = post.originalWidth { OriginalLook.widen(window, to: width) }
            window?.contentView = own.web
            own.load(without: cutter.cut)
        } else {
            let view = PostView(post, without: cutter.cut, folder: folder) { [weak self] in self?.tryAgain() }
            reader = view
            window?.contentView = view
        }
        window?.makeFirstResponder(window?.contentView)
        cutter.place()
    }
    @objc func removeParts(_ sender: Any?) { cutter.turn(on: !cutter.isOn) }
    @objc func restoreParts(_ sender: Any?) { cutter.restoreAll() }
    @objc private func look(_ sender: NSToolbarItemGroup) {
        UserDefaults.standard.set(sender.selectedIndex == 1, forKey: Self.choice)
        show(original: sender.selectedIndex == 1)
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace] + (post.originalWidth == nil ? [] : [OriginalLook.item]) + [Cutter.restore, Cutter.button] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.flexibleSpace, OriginalLook.item, Cutter.restore, Cutter.button] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        id == OriginalLook.item ? OriginalLook.choice(isOriginal, self, #selector(look)) : Cutter.item(id, self)
    }

    private func tryAgain() {
        let progress = complete { [weak self] done in
            guard let self, !isClosed else { return }
            if let done { post = done }
            reader?.update(post)
        }
        reader?.show(trying: progress)
    }

    func windowWillClose(_ notification: Notification) {
        isClosed = true
        reader?.stop()   // its videos
        window?.contentView = nil
        onClose()
    }
}

/// The parts of a video player keep the scrolling over them for themselves, so a post would be stuck at its first video.
class PostWindow: NSWindow {
    static func scrolls(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.type == .scrollWheel, let content = window.contentView, let parent = content.superview else { return false }
        var view = content.hitTest(parent.convert(event.locationInWindow, from: nil))
        while let part = view, !(part is AVPlayerView) { view = part.superview }
        guard let scroller = view?.enclosingScrollView else { return false }
        scroller.scrollWheel(with: event)
        return true
    }
    override func sendEvent(_ event: NSEvent) {
        if Self.scrolls(event, in: self) { return }
        // A press on a picture or video becomes a drag as soon as it moves. Otherwise it goes on as the click it was.
        if event.type == .leftMouseDown, event.clickCount == 1, let content = contentView, let found = FileDrag.file(at: event.locationInWindow, in: content) {
            while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
                if next.type == .leftMouseUp {
                    super.sendEvent(event)
                    return super.sendEvent(next)
                }
                if hypot(next.locationInWindow.x - event.locationInWindow.x, next.locationInWindow.y - event.locationInWindow.y) > 4 { return FileDrag.begin(found, with: event) }
            }
        }
        super.sendEvent(event)
    }
}

/// Goes to exactly the moment asked for. macOS's player asks for "about there", which is the nearest full picture: many videos, such as
/// Redgifs', have only one, at the start, so its scrubber snapped back.
private final class ExactPlayer: AVPlayer {
    override func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) {
        super.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }
    override func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime, completionHandler: @escaping (Bool) -> Void) {
        super.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: completionHandler)
    }
}
private final class ExactItem: AVPlayerItem {
    override func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime, completionHandler: ((Bool) -> Void)? = nil) {
        super.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: completionHandler)
    }
}

extension AVPlayerView {
    /// macOS's own player for a saved file.
    static func saved(_ file: URL) -> AVPlayerView {
        let view = AVPlayerView(), player = ExactPlayer(playerItem: ExactItem(url: file))
        player.allowsExternalPlayback = false   // no AirPlay: its button first searches the network for screens
        view.player = player
        view.controlsStyle = .inline
        view.allowsPictureInPicturePlayback = true
        return view
    }
}
