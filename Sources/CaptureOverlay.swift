import AVKit
import QuickLookThumbnailing
import SwiftUI

/// Floats over whatever is in front, shows what would be added, and asks. The other app stays in front, and gets the keyboard back.
/// The window is there before and after; what is seen is the glass, which materializes in it and dissolves again.
@MainActor final class CaptureOverlay: NSObject, NSWindowDelegate {
    enum Answer { case add(Added), show, cancel }
    /// Under these ids, into this folder, with this note and this picture of the screen.
    struct Added {
        var ids: [UUID], folder: UUID?, note: String?, screen: Screens.Choice
        /// Only the address of a page or post.
        var isLink = false
        /// What was dropped on the panel. The last of `ids` are theirs. `inbox`: where other apps wrote some of it.
        var attached: [Attached] = [], inbox: URL?
    }

    @Observable final class Model {
        var arrivals: [Arrival] = []
        var note = ""
        var action = "Add"
        var isWaiting = true
        var isShown = false
        /// Where it can go, and where it will.
        var folders: [(folder: Item, depth: Int)] = []
        var folder: UUID?
        /// What the owner writes about it.
        var words = ""
        /// What was on the screen. Nil until it's there, or if macOS doesn't let Gist see it.
        var screens: Screens.Taken?
        var screen = Screens.Choice.app
        var app = "App"
        /// The picture itself is what would be added.
        var isScreen = false
        /// The pictures are on their way.
        var awaitsScreens = false
        /// What is downloaded meanwhile, and a number that changes with what is there of it.
        var draft: Draft?
        var step = 0
        /// All of a text.
        var text: String?
        var isPost: Bool { if case .post? = draft?.shown { true } else { false } }
        var isReplies: Bool { if case .post(let post)? = draft?.shown { post.site == .x } else { false } }
        /// How wide everything in the panel is, and how high the thing itself may be. The owner changes both by dragging the panel's edges.
        var width = CaptureOverlay.usual.width
        var tallest = CaptureOverlay.usual.height
        /// Where the glass is, in the window, from its top.
        @ObservationIgnored var glass = CGRect.zero
        @ObservationIgnored var thingHeight: CGFloat = 0
        /// Only the address, not all of the page or post.
        var isLink = false
        var canLink: Bool { draft != nil }
        /// What was dropped on the panel, and whether something is over it now.
        var attached: [Attached] = []
        var isAimed = false
        var remove: (UUID) -> Void = { _ in }
        /// Answers to a post, or comments: whether the page can load more, how many are wanted, how many there are and could be.
        var canMore = false
        var wants = 20
        var has = 0
        var all: Int?
        /// So many of them so far, while the page loads them.
        var loading: Int?
        /// The number that the page last had its try at, or why it didn't.
        var tried: Int?
        var trouble: String?
        /// They're added as soon as they're there.
        var isAdding = false
        var count: () -> Void = {}
        /// A button that asks macOS for it.
        var canAllow = false
        var allow: () -> Void = {}
        var accept: () -> Void = {}
        var cancel: () -> Void = {}
    }

    let model = Model()
    /// Another number of answers is wanted.
    var onCount: (Int) -> Void = { _ in }
    private var asked = 0
    private var answer: ((Answer) -> Void)?, isAlready = false, turn = 0, staysOpen = false
    /// Around the glass, for its shadow and for how it materializes; below it, for everything that isn't the thing itself.
    static let margin = CGSize(width: 80, height: 40), below: CGFloat = 480, inset: CGFloat = 18
    static let usual = CGSize(width: 480, height: 420), least = CGSize(width: 440, height: 200)
    private static func size(_ width: CGFloat, _ tallest: CGFloat) -> CGSize { CGSize(width: width + 2 * (inset + margin.width), height: margin.height + tallest + below) }
    /// Of the screen, when there is nothing else to add.
    var picture: NSImage?
    private lazy var panel: KeyPanel = {
        let panel = KeyPanel(contentRect: CGRect(origin: .zero, size: Self.size(Self.usual.width, Self.usual.height)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Add"
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false   // the glass has its own
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.onReturn = { [weak self] in self?.accept() }
        let host = NSHostingView(rootView: CaptureView(model: model))
        host.sizingOptions = []
        host.frame.size = panel.frame.size
        let area = DropArea(host)
        area.canDrop = { [weak self] in self.map { $0.isAsking && !$0.isAlready } ?? false }
        area.onAim = { [weak self] in self?.model.isAimed = $0 }
        area.onDrop = { [weak self] in self?.attach($0) ?? false }
        panel.contentView = area
        panel.acceptsMouseMovedEvents = true
        panel.onMouse = { [weak self] in self?.mouse($0) ?? false }
        return panel
    }()
    var window: NSWindow { panel }

    var isAsking: Bool { answer != nil }
    var isTested = false   // by the self-test, while someone uses the Mac

    private func animate(_ change: () -> Void) {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .bouncy(duration: 0.45, extraBounce: 0.05), change)
    }
    private func vanish() {
        panel.start = .infinity
        panel.isLeaving = true
        panel.stopWriting()
        animate { model.isShown = false }
        let now = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.55)) { [self] in
            if now == turn { panel.orderOut(nil) }
        }
    }

    /// Something is being looked for. The keyboard still belongs to the other app, which is about to copy.
    func wait() {
        turn += 1
        panel.start = .infinity
        panel.isLeaving = false
        model.isShown = false
        model.arrivals = []
        model.note = ""
        model.isWaiting = true
        picture = nil
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let last = isTested ? nil : UserDefaults.standard.array(forKey: Self.sizeKey) as? [Double], most = Self.most(in: area)
            model.width = min(max(last?.first.map { CGFloat($0) } ?? Self.usual.width, Self.least.width), most.width)
            model.tallest = min(max(last?.last.map { CGFloat($0) } ?? Self.usual.height, Self.least.height), most.height)
            // The top stays where it is, whatever comes in below it.
            let top = area.maxY - max(16, (area.height - model.tallest - 264) / 2), size = Self.size(model.width, model.tallest)
            panel.setFrame(CGRect(x: (area.midX - size.width / 2).rounded(), y: (top + Self.margin.height - size.height).rounded(), width: size.width, height: size.height), display: false)
        }
        panel.orderFrontRegardless()
        // Most things are found before a spinner could be seen.
        let now = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [self] in if now == turn, model.isWaiting { animate { model.isShown = true } } }
    }

    /// The copy is made: from here on, keys aren't for the other app, where ⏎ would replace what is selected.
    func hold() { panel.makeKeyAndOrderFront(nil) }

    func ask(_ found: Capture.Found, folders: [(folder: Item, depth: Int)] = [], then: @escaping (Answer) -> Void) {
        turn += 1
        fillScreens(found)
        animate { fill(found, folders); model.isShown = true }
        guard !found.things.isEmpty else {
            let now = turn
            then(.cancel)
            DispatchQueue.main.asyncAfter(deadline: .now() + (model.canAllow ? 6 : 2.5)) { [self] in if now == turn { vanish() } }
            return
        }
        answer = then
        panel.start = ProcessInfo.processInfo.systemUptime
        panel.makeKeyAndOrderFront(nil)
        if !isAlready { panel.startWriting() }
    }
    private func fillScreens(_ found: Capture.Found) {
        model.words = ""
        model.screen = .app
        model.screens = nil
        model.awaitsScreens = found.already == nil && found.screens != nil && !found.things.isEmpty
        model.app = found.from?.app ?? "App"
        model.isScreen = found.isScreen
        model.canAllow = found.refusal == nil && found.already == nil && !Screens.isAllowed
        model.allow = { [weak self] in
            self?.staysOpen = true   // macOS's question takes the keyboard
            CGRequestScreenCaptureAccess()
        }
        guard found.already == nil, let screens = found.screens else { return }
        let now = turn
        staysOpen = true   // the first time, and then monthly, macOS asks the owner about the screen, and takes the keyboard for that
        Task {
            let taken = await screens.value
            guard now == turn else { return }
            model.screens = taken
            model.awaitsScreens = false
            guard staysOpen else { return }
            staysOpen = false   // macOS has its answer
            if isAsking { panel.makeKeyAndOrderFront(nil) }
        }
    }
    private func fill(_ found: Capture.Found, _ folders: [(folder: Item, depth: Int)]) {
        model.isWaiting = false
        model.note = found.refusal ?? Self.note(for: found)
        let now = Date()
        model.arrivals = found.things.enumerated().map { index, thing in
            var arrival = thing.arrival(found.draft?.id ?? UUID(), now.addingTimeInterval(Double(index) / 1000))
            if arrival.item.url == nil, arrival.item.linked == nil { arrival.item.url = found.source }   // as it will be saved
            if found.isScreen { arrival.image = picture }
            return arrival
        }
        isAlready = found.already != nil
        model.folders = isAlready ? [] : folders
        model.folder = nil
        model.action = isAlready ? "Show" : "Add"
        model.accept = { [weak self] in self?.accept() }
        model.cancel = { [weak self] in self?.finish(.cancel) }
        model.draft = found.draft
        model.text = if case .text(let text, _, _)? = found.things.first { text } else { nil }
        found.draft?.onChange = { [weak self] in self?.model.step += 1 }
        (model.isLink, model.attached, model.isAimed, inbox) = (false, [], false, nil)
        model.remove = { [weak self] id in
            self?.model.attached.removeAll { $0.id == id }
            self?.addIfComplete()
        }
        (model.canMore, model.loading, model.tried, model.trouble, model.isAdding) = (found.canMore, nil, nil, nil, false)
        count(found)
        asked = model.has
        model.wants = asked
        model.count = { [weak self] in self?.askForMore() }
    }

    // MARK: More answers

    private func count(_ found: Capture.Found) {
        switch found.things.first {
        case .post(let post): (model.has, model.all) = (post.replies.count, post.replyCount)
        case .page(let page): (model.has, model.all) = (page.replies?.count ?? 0, page.replies?.all)
        default: (model.has, model.all) = (0, nil)
        }
        if let all = model.all, all < model.has { model.all = nil }   // not a number that can be read
    }
    private func askForMore() {
        guard isAsking, model.canMore, model.wants != asked else { return }
        asked = model.wants
        (model.loading, model.trouble) = (0, nil)
        onCount(asked)
    }
    /// So many are there.
    func tell(_ count: Int) { if model.loading != nil { model.loading = count } }
    /// The page gave what was asked for. Nil: it didn't answer.
    func update(_ found: Capture.Found?) {
        guard isAsking else { return }
        model.loading = nil
        if let found {
            count(found)
            model.tried = asked
            model.note = Self.note(for: found)
            if let thing = found.things.first, let old = model.arrivals.first { model.arrivals = [thing.arrival(old.item.id, old.item.created)] }
            model.step += 1
        } else { model.trouble = "The page didn’t answer. Is it still open in front?" }
        if found == nil { model.isAdding = false }
        addIfComplete()
    }

    func accept() {
        if !isAlready, isAsking {
            if !model.isLink { askForMore() }   // a number that was only just typed
            if isComing, !model.isAdding { return model.isAdding = true }   // again: with what there is
        }
        finish(isAlready ? .show : .add(added))
    }
    private var isComing: Bool { model.loading != nil && !model.isLink || model.attached.contains { $0.thing == nil } }
    private func addIfComplete() { if model.isAdding, !isComing { finish(.add(added)) } }
    private var added: Added {
        let words = model.words.trimmingCharacters(in: .whitespacesAndNewlines), attached = model.attached.filter { $0.thing != nil }
        return Added(ids: model.arrivals.map(\.item.id) + attached.map(\.id), folder: model.folder, note: words.isEmpty ? nil : words, screen: model.screen, isLink: model.isLink, attached: attached, inbox: inbox)
    }

    // MARK: Attachments

    private var inbox: URL?
    private let deliveries = OperationQueue()
    /// What is dropped comes along. Files of the owner's stay where they are, as with what was selected.
    func attach(_ board: NSPasteboard) -> Bool {
        let drop = DropReader(board), extras = drop.extras(of: board), arrivals = drop.arrivals
        guard isAsking, !arrivals.isEmpty else { return false }
        for (index, thing) in drop.ready.enumerated() {
            let kept: Dropped = if case .file(let file) = thing, Capture.stays(file) { .linked(file) } else { thing }
            model.attached.append(Attached(thing: kept, extras: extras.indices.contains(index) ? extras[index] : Extras(), arrival: kept.arrival(arrivals[index].item.id, arrivals[index].item.created)))
        }
        if !drop.promises.isEmpty {   // files that the other app only writes now
            let folder = inbox ?? FileManager.default.temporaryDirectory.appending(path: "Dropped-\(UUID().uuidString)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            inbox = folder
            for (promise, arrival) in zip(drop.promises, arrivals.dropFirst(drop.ready.count)) {
                model.attached.append(Attached(thing: nil, arrival: arrival))
                promise.receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: deliveries) { url, error in
                    let thing: Dropped? = error == nil && FileManager.default.fileExists(atPath: url.path) ? .received(url, source: promise.source) : promise.fallback
                    DispatchQueue.main.async { [weak self] in self?.came(thing, for: arrival) }
                }
            }
        }
        panel.makeKeyAndOrderFront(nil)   // ⏎ is for the panel again
        return true
    }
    private func came(_ thing: Dropped?, for arrival: Arrival) {
        let index = model.attached.firstIndex { $0.id == arrival.item.id && $0.thing == nil }
        if let thing {
            let one = Attached(thing: thing, arrival: thing.arrival(index == nil ? UUID() : arrival.item.id, arrival.item.created))
            if let index { model.attached[index] = one } else if isAsking, inbox != nil { model.attached.append(one) }   // some write several files
        } else if let index { model.attached.remove(at: index) }
        addIfComplete()
    }

    // MARK: Its size

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), bottom = Edges(rawValue: 4)
    }
    private static let sizeKey = "Add Panel Size"
    private static func most(in area: CGRect) -> CGSize { CGSize(width: max(least.width, area.width - 2 * inset - 40), height: max(least.height, area.height - 300)) }
    private struct Grip { var edges: Edges, mouse: CGPoint, frame: CGRect, width: CGFloat, height: CGFloat }
    private var grip: Grip?, hasCursor = false

    /// The edges of the glass at a point of the window. The corners reach further; the top only moves the panel.
    func edges(at point: CGPoint) -> Edges {
        guard isAsking, !model.isWaiting else { return [] }
        let glass = model.glass, x = point.x, y = panel.frame.height - point.y, near: CGFloat = 7, corner: CGFloat = 20
        guard glass.insetBy(dx: -4, dy: -4).contains(CGPoint(x: x, y: y)) else { return [] }
        let isLow = y > glass.maxY - corner
        var edges: Edges = []
        if x < glass.minX + near || isLow && x < glass.minX + corner { edges.insert(.left) } else if x > glass.maxX - near || isLow && x > glass.maxX - corner { edges.insert(.right) }
        if y > glass.maxY - near || isLow && !edges.isEmpty { edges.insert(.bottom) }
        return edges
    }
    private func mouse(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            let edges = edges(at: event.locationInWindow)
            guard !edges.isEmpty else { return false }
            panel.makeKey()
            grab(edges, at: panel.convertPoint(toScreen: event.locationInWindow))
        case .leftMouseDragged where grip != nil: pull(to: NSEvent.mouseLocation)
        case .leftMouseUp where grip != nil: release()
        case .mouseMoved:
            let edges = edges(at: event.locationInWindow)
            guard !edges.isEmpty else { if hasCursor { hasCursor = false; NSCursor.arrow.set() }; return false }
            hasCursor = true
            let place: NSCursor.FrameResizePosition = edges.contains(.bottom) ? edges.contains(.left) ? .bottomLeft : edges.contains(.right) ? .bottomRight : .bottom : edges.contains(.left) ? .left : .right
            NSCursor.frameResize(position: place, directions: .all).set()
        default: return false
        }
        return true
    }
    func grab(_ edges: Edges, at mouse: CGPoint) {
        grip = Grip(edges: edges, mouse: mouse, frame: panel.frame, width: model.width, height: min(model.tallest, max(model.thingHeight, Self.least.height)))
    }
    func pull(to mouse: CGPoint) {
        guard let grip else { return }
        let most = Self.most(in: (panel.screen ?? .main)?.visibleFrame ?? grip.frame), dx = mouse.x - grip.mouse.x, dy = grip.mouse.y - mouse.y
        var now = Transaction()   // it follows the pointer, and doesn't swing after it
        now.disablesAnimations = true
        withTransaction(now) {
            if grip.edges.contains(.left) || grip.edges.contains(.right) { model.width = min(max(grip.width + (grip.edges.contains(.right) ? dx : -dx), Self.least.width), most.width).rounded() }
            if grip.edges.contains(.bottom) { model.tallest = min(max(grip.height + dy, Self.least.height), most.height).rounded() }
        }
        // The top stays, and the side that isn't held.
        let size = Self.size(model.width, model.tallest), x = grip.edges.contains(.left) ? grip.frame.maxX - size.width : grip.frame.minX
        panel.setFrame(CGRect(x: x, y: grip.frame.maxY - size.height, width: size.width, height: size.height), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
    }
    func release() {
        grip = nil
        if !isTested { UserDefaults.standard.set([Double(model.width), Double(model.tallest)], forKey: Self.sizeKey) }
    }
    private let editor = PanelEditor(frame: .zero)
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        editor.isFieldEditor = true
        editor.allowsUndo = true
        return editor
    }

    private func finish(_ said: Answer) {
        guard let answer else { return }
        self.answer = nil
        (staysOpen, grip) = (false, nil)
        if case .cancel = said, let inbox { try? FileManager.default.removeItem(at: inbox) }
        inbox = nil
        turn += 1
        vanish()
        answer(said)
    }
    /// A click elsewhere, or another app. It stays, so that things can be fetched from there and dropped on it (the owner); only what merely says something goes.
    func windowDidResignKey(_ notification: Notification) { if isAlready, !staysOpen, !isTested { finish(.cancel) } }
    /// The keys again: yes, if the panel has the keyboard. After a click elsewhere it only gets it back.
    func confirm() { if panel.isKeyWindow { accept() } else { panel.makeKeyAndOrderFront(nil) } }
    func windowDidBecomeKey(_ notification: Notification) { if model.canAllow { staysOpen = false } }

    /// What the tiles don't say.
    static func note(for found: Capture.Found) -> String {
        guard let first = found.things.first else { return "Nothing to add here. Select something, or open a page or a document." }
        if found.isScreen { return "Nothing was selected, and there is no page or document: this is what was on the screen" }
        if found.already != nil { return "Already in \(AppDelegate.appName)." }
        let links = found.things.count { if case .linked = $0 { true } else { false } }
        if found.things.count > 1 { return "\(found.things.count) items" + (links == found.things.count ? ", as links to the originals" : links > 0 ? ", \(links) as links to the originals" : "") }
        func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n.formatted(.number.locale(Locale(identifier: "en")))) \(many)" }
        switch first {
        case .linked(let file): return "Link to the original in “\(FileManager.default.displayName(atPath: file.deletingLastPathComponent().path))”"
        case .file: return "A copy, because the original is only there for now"
        case .page(let page):
            return [count(page.plainText.split(whereSeparator: \.isWhitespace).count, "word", "words"), count(page.media.count + page.leaves.count, "picture or video", "pictures and videos")].compactMap { $0 }.joined(separator: ", ")
        case .post(let post): return [post.site == .x ? "Post on X" : "Post on Reddit", count(post.main.media.count, "picture or video", "pictures and videos")].compactMap { $0 }.joined(separator: ", ")
        case .text(let text, _, _): return count(text.split(whereSeparator: \.isWhitespace).count, "word", "words") ?? ""
        case .link: return found.onlyLink ?? ""
        case .data, .received, .color: return ""
        }
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// When there was something to see. Keys pressed before that say yes to nothing.
    var start: TimeInterval = .infinity
    /// Answered, and dissolving. What is typed now is for the other app.
    var isLeaving = false
    private func isForOther(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, isLeaving, !event.isARepeat, let key = event.cgEvent else { return false }
        orderOut(nil)
        key.post(tap: .cgSessionEventTap)
        return true
    }
    var onReturn: () -> Void = {}, onMouse: (NSEvent) -> Bool = { _ in false }

    // The cursor goes into the note as soon as there is one. SwiftUI's own way (`focused`) sometimes didn't, and what was typed was lost.
    /// The newest one: that of the time before may still be dissolving.
    weak var note: NSTextField?
    private var until: TimeInterval = 0, held: [NSEvent] = [], isPassing = false, isLooking = false
    private var isStarting: Bool { ProcessInfo.processInfo.systemUptime < until }
    private var isWriting: Bool { note?.currentEditor().map { $0 === firstResponder } ?? false }
    /// For a moment: it isn't there at once.
    func startWriting() {
        held = []
        note?.stringValue = ""   // opened again at once, it's the same one, with what was written before
        until = ProcessInfo.processInfo.systemUptime + 1.5
        if !isLooking { isLooking = true; look() }
    }
    func stopWriting() { (until, held) = (0, []) }
    private func look() {
        guard isStarting else { (held, isLooking) = ([], false); return }
        if !isWriting, let note, note.window === self { makeFirstResponder(note) }
        if isWriting {
            isPassing = true
            while !held.isEmpty, isStarting { sendEvent(held.removeFirst()) }
            isPassing = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.look() }
    }
    /// Typed before the cursor is there: it waits. Not esc, and not ⏎ by itself. Who goes elsewhere isn't called back.
    private func waits(_ event: NSEvent) -> Bool {
        guard isStarting, !isPassing else { return false }
        if event.type == .leftMouseDown || event.type == .keyDown && event.keyCode == 48 { stopWriting(); return false }
        guard event.type == .keyDown, event.keyCode != 53, !held.isEmpty || !isWriting && ![36, 76].contains(event.keyCode) else { return false }
        held.append(event)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if isForOther(event) || event.type == .keyDown && event.timestamp < start || waits(event) { return }
        if onMouse(event) || PostWindow.scrolls(event, in: self) { return }
        // ⏎ after another number asks for so many first.
        if event.type == .keyDown, [36, 76].contains(event.keyCode), let text = firstResponder as? NSTextView, let number = text.delegate as? NewNumber.Field, number.enter() { return }
        // ⏎ adds, also while a note is being written; with ⇧ or ⌥ it's a new line there.
        if event.type == .keyDown, [36, 76].contains(event.keyCode), let text = firstResponder as? NSTextView, text.isEditable, !text.hasMarkedText() {
            if event.modifierFlags.isDisjoint(with: [.shift, .option]) { onReturn() } else { text.insertNewlineIgnoringFieldEditor(nil) }
            return
        }
        super.sendEvent(event)
    }
    /// Keys with ⌘ come here first, and then to the menu bar, which would change what is selected in the library behind: ⌘⌫ would delete it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        isForOther(event) || event.timestamp < start || edits(event) || super.performKeyEquivalent(with: event) || event.modifierFlags.contains(.command)
    }
    /// The menu bar would do this for the note.
    private func edits(_ event: NSEvent) -> Bool {
        guard let text = firstResponder as? NSTextView, text.isEditable, event.type == .keyDown else { return false }
        switch (event.charactersIgnoringModifiers, event.modifierFlags.intersection([.command, .shift, .option, .control])) {
        case ("x", .command): text.cut(nil)
        case ("c", .command): text.copy(nil)
        case ("v", .command): text.pasteAsPlainText(nil)
        case ("a", .command): text.selectAll(nil)
        case ("z", .command): text.undoManager?.undo()
        case ("Z", [.command, .shift]), ("z", [.command, .shift]): text.undoManager?.redo()
        default: return false
        }
        return true
    }
}

/// What the owner writes about it: one line, and up to four as it grows.
private struct NewNote: NSViewRepresentable {
    @Binding var words: String

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? KeyPanel)?.note = self
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var words: Binding<String>
        init(_ words: Binding<String>) { self.words = words }
        func controlTextDidChange(_ notification: Notification) { (notification.object as? NSTextField).map { words.wrappedValue = $0.stringValue } }
    }
    func makeCoordinator() -> Coordinator { Coordinator($words) }
    func makeNSView(context: Context) -> Field {
        let field = Field(string: words)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .preferredFont(forTextStyle: .body)
        field.placeholderString = "Add a note"
        field.setAccessibilityLabel("Note")
        field.lineBreakMode = .byWordWrapping
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.cell?.usesSingleLineMode = false
        field.delegate = context.coordinator
        return field
    }
    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.words = $words
        if field.stringValue != words { field.stringValue = words }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: Field, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 20, let font = field.font else { return nil }
        func height(_ text: String) -> CGFloat {   // the field keeps two points at either side
            (text as NSString).boundingRect(with: CGSize(width: width - 4, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height.rounded(.up)
        }
        return CGSize(width: width, height: min(height(words.hasSuffix("\n") || words.isEmpty ? words + "A" : words), height("A\nA\nA\nA")))
    }
}

/// How many answers: only digits.
private struct NewNumber: NSViewRepresentable {
    @Binding var number: Int
    /// It's this one, now.
    let enter: () -> Void
    static let most = 2000

    final class Field: NSTextField, NSTextFieldDelegate {
        var number: Binding<Int>?, done: () -> Void = {}
        private var before = 0
        func controlTextDidBeginEditing(_ notification: Notification) { before = number?.wrappedValue ?? 0 }
        func controlTextDidChange(_ notification: Notification) {
            let digits = String(stringValue.filter(\.isASCII).filter(\.isNumber).prefix(4))
            if digits != stringValue { stringValue = digits }
            if let new = Int(digits) { number?.wrappedValue = min(new, NewNumber.most) }
        }
        func controlTextDidEndEditing(_ notification: Notification) { integerValue = number?.wrappedValue ?? 0 }
        /// Whether that changed anything.
        func enter() -> Bool {
            let isNew = before != number?.wrappedValue
            before = number?.wrappedValue ?? 0
            done()
            currentEditor()?.selectAll(nil)
            return isNew
        }
    }
    func makeNSView(context: Context) -> Field {
        let field = Field(string: String(number))
        field.delegate = field
        field.alignment = .right
        field.bezelStyle = .roundedBezel
        field.setAccessibilityLabel("How many")
        return field
    }
    func updateNSView(_ field: Field, context: Context) {
        field.number = $number
        field.done = enter
        if field.integerValue != number || field.stringValue.isEmpty, field.currentEditor() == nil || !field.stringValue.isEmpty { field.integerValue = number }
    }
}

/// All of a post, page or text, as the library will show it. It only scrolls, and plays its videos.
private struct Whole: NSViewRepresentable {
    let draft: Draft?, words: String, step: Int, width: CGFloat, tallest: CGFloat

    final class Card: NSView {
        let inside: PartsView
        var height: CGFloat = 0
        init(_ inside: PartsView) {
            self.inside = inside
            super.init(frame: inside.frame)
            wantsLayer = true
            layer?.cornerRadius = 12
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = true
            inside.autoresizingMask = [.width, .height]
            addSubview(inside)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let hit = super.hitTest(point) else { return nil }
            for view in sequence(first: hit, next: \.superview) where view is NSScroller || view is AVPlayerView { return hit }
            return inside
        }
    }
    final class Text: PartsView {
        private let text: String
        override var above: CGFloat { 18 }
        override var below: CGFloat { 18 }
        init(_ text: String, _ size: CGSize) {
            self.text = text
            super.init(folder: URL(filePath: "/"), size: size)
            let shape = NSMutableParagraphStyle()
            shape.lineSpacing = 2
            show([Words(NSAttributedString(string: text, attributes: [.font: NSFont.preferredFont(forTextStyle: .title3), .foregroundColor: NSColor.labelColor, .paragraphStyle: shape]))], gap: 0)
        }
        required init?(coder: NSCoder) { fatalError() }
    }
    final class Coordinator { var step = -1, size = CGSize.zero }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> Card {
        let size = CGSize(width: width, height: tallest), view: PartsView
        (context.coordinator.step, context.coordinator.size) = (step, size)
        switch draft?.shown {
        case .post(let post): view = PostView(post, folder: draft!.folder, isComing: !draft!.isDone) {}
        case .page(let page): view = PageView(page, folder: draft!.folder, isComing: !draft!.isDone)
        default: view = Text(String(words.prefix(20_000)), size)
        }
        view.setFrameSize(size)
        view.layoutSubtreeIfNeeded()
        let card = Card(view)
        card.height = min(tallest, view.full.height)
        return card
    }
    func updateNSView(_ card: Card, context: Context) {
        let size = CGSize(width: width, height: tallest)
        if context.coordinator.size != size {
            context.coordinator.size = size
            card.setFrameSize(CGSize(width: width, height: max(card.frame.height, 1)))
            card.inside.tile()
            card.height = min(tallest, card.inside.full.height)
        }
        guard context.coordinator.step != step, let draft else { return }
        context.coordinator.step = step
        switch draft.shown {
        case .post(let post): (card.inside as? PostView)?.update(post, isComing: !draft.isDone)
        case .page(let page): (card.inside as? PageView)?.update(page, isComing: !draft.isDone)
        default: break
        }
        card.height = max(card.height, min(tallest, card.inside.full.height))   // what is below it doesn't go up and down
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView card: Card, context: Context) -> CGSize? { CGSize(width: width, height: card.height) }
    static func dismantleNSView(_ card: Card, coordinator: Coordinator) { card.inside.stop() }
}

/// How far the download is.
private struct Bar: NSViewRepresentable {
    let progress: Progress
    func makeNSView(context: Context) -> NSProgressIndicator {
        let bar = NSProgressIndicator()
        bar.style = .bar
        bar.controlSize = .small
        bar.setAccessibilityLabel("Downloading")
        return bar
    }
    func updateNSView(_ bar: NSProgressIndicator, context: Context) {
        guard bar.observedProgress !== progress else { return }
        bar.observedProgress = progress
        bar.startAnimation(nil)
    }
}

/// A file or picture, as large as the panel is wide.
private struct Large: View {
    let arrival: Arrival, width: CGFloat, tallest: CGFloat
    @State private var picture: NSImage?
    @State private var isIcon = false

    /// As large as there is room for.
    private func size(_ picture: NSImage) -> CGSize {
        let size = picture.size, most = isIcon ? 128 : tallest - 40
        guard size.width > 0, size.height > 0 else { return CGSize(width: width, height: 200) }
        let scale = min(width / size.width, most / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let shown = arrival.image ?? picture {
                    Image(nsImage: shown).resizable().interpolation(.high).clipShape(.rect(cornerRadius: isIcon ? 0 : 8)).frame(width: size(shown).width, height: size(shown).height)
                } else { Color.clear.frame(height: 200) }
            }
            .frame(maxWidth: width)
            Text(arrival.item.title).font(.headline).lineLimit(1).truncationMode(.middle)
        }
        .task(id: arrival.item.id) {
            guard arrival.image == nil, let file = arrival.file else { return }
            let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: width, height: tallest), scale: 2, representationTypes: .thumbnail)
            if let found = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { picture = found.nsImage }
            else { isIcon = true; picture = NSWorkspace.shared.icon(forFile: file.path) }
        }
    }
}

struct CaptureView: View {
    @Bindable var model: CaptureOverlay.Model
    private static let most = 3

    /// The spinner and the panel are two glasses: one dissolves while the other materializes in its place. One that grew out of the other would
    /// have its words beside it on the way. Only in a container does glass materialize; elsewhere SwiftUI just fades it.
    var body: some View {
        ZStack(alignment: .top) {
            GlassEffectContainer { if model.isShown, model.isWaiting { ProgressView().controlSize(.small).padding(18).modifier(Pane()).padding(.top, model.tallest / 2) } }
            GlassEffectContainer {
                if model.isShown, !model.isWaiting {
                    content.modifier(Pane())
                        .overlay { if model.isAimed { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 3).allowsHitTesting(false) } }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { model.glass = $0 }
                }
            }
        }
        .frame(width: model.width + 2 * CaptureOverlay.inset)
        .padding(.leading, CaptureOverlay.margin.width).padding(.top, CaptureOverlay.margin.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    private struct Pane: ViewModifier {
        func body(content: Content) -> some View { content.contentShape(.rect(cornerRadius: 26)).gesture(WindowDragGesture()).allowsWindowActivationEvents().glassEffect(.regular, in: .rect(cornerRadius: 26)).glassEffectTransition(.materialize) }
    }

    /// One below the other, all as wide as the panel: the thing itself, the note, the screenshot, the answers, the buttons.
    private var content: some View {
        VStack(spacing: 14) {
            if model.arrivals.isEmpty {
                Text(model.note).foregroundStyle(.secondary)
                if model.canAllow { allowing }
            } else {
                thing.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.thingHeight = $0 }
                if model.action == "Add" {
                    if !model.attached.isEmpty { AttachedRow(all: model.attached, remove: model.remove) }
                    NewNote(words: $model.words)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 9))
                    if model.canLink { extent }
                    if model.canAllow { HStack { allowing; Spacer() } } else { screen }
                    if !model.isLink { if model.canMore { answers.transition(.identity) } else if model.has > 0 { older.transition(.identity) } }
                }
                HStack(spacing: 8) {
                    Text(note).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 12)
                    if !model.folders.isEmpty { place }
                    Button("Cancel", action: model.cancel).keyboardShortcut(.cancelAction)
                    Button(model.action, action: model.accept).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(CaptureOverlay.inset)
        .frame(width: model.arrivals.isEmpty ? nil : model.width + 2 * CaptureOverlay.inset)
    }

    // MARK: The thing itself

    @ViewBuilder private var thing: some View {
        let one = model.arrivals.count == 1 ? model.arrivals.first.map(seen) : nil
        if let one, model.isLink, let url = one.item.url.flatMap(URL.init(string:)) {
            Address(title: one.item.title, url: url).frame(height: 58)
        } else if let one, one.item.kind == .link, model.draft == nil, let url = one.item.url.flatMap(URL.init(string:)) {
            Address(title: one.item.title, url: url).frame(height: 58)
        } else if let one, model.draft != nil || one.item.kind == .text {
            Whole(draft: model.draft, words: words(one), step: model.step, width: model.width, tallest: model.tallest)
                .id(one.item.id)
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator) }
                .overlay(alignment: .bottom) { if let draft = model.draft, model.step >= 0, !draft.isDone { Bar(progress: draft.progress).offset(y: 11) } }   // between it and the note
        } else if let one, one.item.kind == .file, one.image != nil || one.file != nil {
            Large(arrival: one, width: model.width, tallest: model.tallest)
        } else { tiles }
    }
    private func words(_ arrival: Arrival) -> String { model.text ?? arrival.item.snippet ?? "" }

    // MARK: What else comes along

    /// All of a page or post, or only where it is.
    private var extent: some View {
        HStack(spacing: 12) {
            Text("Save").foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Picker("Save", selection: $model.isLink) {
                Text(model.isPost ? "Whole Post" : "Whole Page").tag(false)
                Text("Only the Link").tag(true)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
    }

    private var allowing: some View {
        Button("Keep a Screenshot Too…", systemImage: "camera.viewfinder", action: model.allow)
            .help("macOS asks first: \(AppDelegate.appName) needs Screen Recording to see what is on the screen. It never records.")
    }

    /// What was on the screen: the app, all of it, or not kept.
    @ViewBuilder private var screen: some View {
        let screens = model.screens ?? Screens.Taken(), isThere = screens.app != nil || screens.screen != nil
        let picture = model.screen == .app ? screens.app ?? screens.screen : model.screen == .screen ? screens.screen ?? screens.app : nil
        if isThere || model.awaitsScreens {
            HStack(spacing: 12) {
                if !model.isScreen {   // else it's what is shown above
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quaternary)
                        .overlay {
                            if let picture { Image(decorative: picture, scale: 1).resizable().interpolation(.high).scaledToFill() }
                            else if !isThere { ProgressView().controlSize(.small) }
                            else { Image(systemName: "camera.metering.none").foregroundStyle(.secondary) }
                        }
                        .clipShape(.rect(cornerRadius: 7, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.separator) }
                        .frame(width: 88, height: 55)
                }
                ViewThatFits(in: .horizontal) { Text("Screenshot").foregroundStyle(.secondary).fixedSize(); Color.clear.frame(width: 0, height: 1) }   // in a narrow panel the picture says it
                Spacer(minLength: 0)
                Picker("Screenshot", selection: $model.screen) {
                    if !isThere || screens.app != nil { Text(model.app.count > 11 ? "Window" : model.app).tag(Screens.Choice.app) }
                    if !isThere || screens.screen != nil { Text("Full Screen").tag(Screens.Choice.screen) }
                    if !model.isScreen { Text("None").tag(Screens.Choice.none) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        }
    }

    /// How many answers come along.
    private var answers: some View {
        HStack(spacing: 8) {
            Text(model.isReplies ? "Replies" : "Comments").foregroundStyle(.secondary)
            if model.loading != nil { ProgressView().controlSize(.small).scaleEffect(0.8) }
            Text(said).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            Spacer(minLength: 8)
            NewNumber(number: $model.wants, enter: model.count).frame(width: 56)
            Stepper("How many", value: $model.wants, in: 0...NewNumber.most, step: 10).labelsHidden()
        }
        .task(id: model.wants) {   // once it has been left alone for a moment
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { model.count() }
        }
        .help("How many of them are saved. For more than the page has loaded, it scrolls down by itself for a moment.")
    }
    /// The page has answers, but what is in it is an extension from before version 3.
    private var older: some View {
        HStack(spacing: 8) {
            Text(model.isReplies ? "Replies" : "Comments").foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text("\(model.has). To choose, reload the extension and the page").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .help("How many are saved can be chosen with version 3 of the Gist extension. Reload it where your browser lists its extensions, then reload this page.")
    }
    private var said: String {
        if let loading = model.loading { return model.isAdding ? "\(loading) so far. Added when all are there" : "\(loading) so far…" }
        if let trouble = model.trouble { return trouble }
        if model.has < model.wants, model.tried == model.wants { return model.all.map { $0 > model.has ? "\(model.has) of \($0.formatted()), no more could be loaded" : "All \(model.has)" } ?? "\(model.has), no more were found" }
        return model.all.map { "of \($0.formatted())" } ?? ""
    }

    private var place: some View {
        Picker("Folder", selection: $model.folder) {
            Text("All").tag(UUID?.none)
            Divider()
            ForEach(model.folders, id: \.folder.id) { one in
                Text(String(repeating: "    ", count: one.depth) + one.folder.shownTitle).tag(Optional(one.folder.id))
            }
        }
        .labelsHidden().pickerStyle(.menu).frame(maxWidth: 150).fixedSize(horizontal: true, vertical: false)
        .help("The folder it goes into")
    }

    private var note: String {
        if model.isLink { return model.arrivals.first?.item.url.flatMap { URL(string: $0)?.host() } ?? "" }
        if model.step >= 0, let draft = model.draft, !draft.isDone, let size = draft.size { return "About \(size.formatted(.byteCount(style: .file))): the rest is downloaded once you add it" }
        let more = model.arrivals.count - Self.most
        return more > 0 ? "\(model.note). \(more) more not shown" : model.note
    }

    // MARK: Several things, links and colours

    private var tiles: some View {
        let shown = model.arrivals.prefix(Self.most), width: CGFloat = shown.count == 1 ? 280 : 132
        return HStack(alignment: .top, spacing: 14) {
            ForEach(shown, id: \.item.id) { arrival in
                Tile(arrival: arrival).frame(width: width, height: ItemTile.height(for: width))
            }
        }
    }

    /// A screenshot changes with the choice.
    private func seen(_ arrival: Arrival) -> Arrival {
        var arrival = arrival
        if model.isScreen, let picture = model.screen == .screen ? model.screens?.screen : model.screens?.app { arrival.image = NSImage(cgImage: picture, size: .zero) }
        return arrival
    }

    /// A link, over all of the width: its title and its address.
    private struct Address: NSViewRepresentable {
        let title: String, url: URL
        func makeNSView(context: Context) -> CardView { CardView() }
        func updateNSView(_ view: CardView, context: Context) { view.content = .link(title: title, address: url.absoluteString.replacing(#/^https?://(www\.)?/#, with: "")) }
    }

    /// The library's own tile: what you see is what will be there.
    private struct Tile: NSViewRepresentable {
        let arrival: Arrival
        func makeCoordinator() -> ItemTile { ItemTile() }
        func makeNSView(context: Context) -> NSView {
            let tile = context.coordinator
            tile.preview(arrival)
            return tile.view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }
}
