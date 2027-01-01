import SwiftUI

/// Floats over whatever is in front, shows what would be added, and asks. The other app stays in front, and gets the keyboard back.
/// The window is there before and after; what is seen is the glass, which materializes in it and dissolves again.
@MainActor final class CaptureOverlay: NSObject, NSWindowDelegate {
    enum Answer { case add(Added), show, cancel }
    /// Under these ids, into this folder, with this note and this picture of the screen.
    struct Added { var ids: [UUID], folder: UUID?, note: String?, screen: Screens.Choice }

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
        /// A button that asks macOS for it.
        var canAllow = false
        var allow: () -> Void = {}
        var accept: () -> Void = {}
        var cancel: () -> Void = {}
    }

    let model = Model()
    private var answer: ((Answer) -> Void)?, isAlready = false, turn = 0, staysOpen = false
    /// Of the screen, when there is nothing else to add.
    var picture: NSImage?
    private lazy var panel: KeyPanel = {
        let panel = KeyPanel(contentRect: CGRect(x: 0, y: 0, width: 640, height: 600), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        panel.contentView = host
        return panel
    }()
    var window: NSWindow { panel }

    var isAsking: Bool { answer != nil }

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
            panel.setFrameOrigin(CGPoint(x: (area.midX - panel.frame.width / 2).rounded(), y: (area.midY - panel.frame.height / 2 + area.height * 0.06).rounded()))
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
            var arrival = thing.arrival(UUID(), now.addingTimeInterval(Double(index) / 1000))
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
    }

    func accept() { finish(isAlready ? .show : .add(added)) }
    private var added: Added {
        let words = model.words.trimmingCharacters(in: .whitespacesAndNewlines)
        return Added(ids: model.arrivals.map(\.item.id), folder: model.folder, note: words.isEmpty ? nil : words, screen: model.screen)
    }

    private func finish(_ said: Answer) {
        guard let answer else { return }
        self.answer = nil
        staysOpen = false
        turn += 1
        vanish()
        answer(said)
    }
    /// A click elsewhere, or another app.
    func windowDidResignKey(_ notification: Notification) { if !staysOpen { finish(.cancel) } }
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
        case .post(let post): return [count(post.main.media.count, "picture or video", "pictures and videos"), count(post.replies.count, "reply", "replies")].compactMap { $0 }.joined(separator: ", ")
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
    var onReturn: () -> Void = {}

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

struct CaptureView: View {
    @Bindable var model: CaptureOverlay.Model
    private static let most = 3

    /// The spinner and the panel are two glasses: one dissolves while the other materializes in its place. One that grew out of the other would
    /// have its words beside it on the way. Only in a container does glass materialize; elsewhere SwiftUI just fades it.
    var body: some View {
        ZStack {
            GlassEffectContainer { if model.isShown, model.isWaiting { ProgressView().controlSize(.small).padding(18).modifier(Pane()) } }
            GlassEffectContainer { if model.isShown, !model.isWaiting { content.modifier(Pane()) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private struct Pane: ViewModifier {
        func body(content: Content) -> some View { content.glassEffect(.regular, in: .rect(cornerRadius: 26)).glassEffectTransition(.materialize) }
    }

    private var content: some View {
        VStack(spacing: 14) {
            if model.arrivals.isEmpty {
                Text(model.note).foregroundStyle(.secondary)
                if model.canAllow { allowing }
            } else {
                tiles
                if model.action == "Add" {
                    NewNote(words: $model.words)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 9))
                    if model.canAllow { HStack { allowing; Spacer() } } else if let screens = model.screens { screen(screens) }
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
        .padding(18)
        .frame(width: model.arrivals.isEmpty ? nil : 460)
    }

    private var allowing: some View {
        Button("Keep a Screenshot Too…", systemImage: "camera.viewfinder", action: model.allow)
            .help("macOS asks first: \(AppDelegate.appName) needs Screen Recording to see what is on the screen. It never records.")
    }

    /// What was on the screen: the app, all of it, or not kept.
    @ViewBuilder private func screen(_ screens: Screens.Taken) -> some View {
        let picture = model.screen == .app ? screens.app ?? screens.screen : model.screen == .screen ? screens.screen ?? screens.app : nil
        if screens.app != nil || screens.screen != nil {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    if let picture { Image(decorative: picture, scale: 1).resizable().interpolation(.high).scaledToFit().clipShape(.rect(cornerRadius: 4)).padding(2) }
                    else { Image(systemName: "camera.metering.none").foregroundStyle(.secondary) }
                }
                .frame(width: 76, height: 48)
                Text("Screenshot").font(.callout).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 8)
                Picker("Screenshot", selection: $model.screen) {
                    if screens.app != nil { Text(model.app).tag(Screens.Choice.app) }
                    if screens.screen != nil { Text("Full Screen").tag(Screens.Choice.screen) }
                    if !model.isScreen { Text("None").tag(Screens.Choice.none) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        }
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
        let more = model.arrivals.count - Self.most
        return more > 0 ? "\(model.note). \(more) more not shown" : model.note
    }

    private var tiles: some View {
        let shown = model.arrivals.prefix(Self.most), width: CGFloat = shown.count == 1 ? 280 : 132
        return HStack(alignment: .top, spacing: 14) {
            ForEach(shown, id: \.item.id) { arrival in
                Tile(arrival: seen(arrival)).frame(width: width, height: ItemTile.height(for: width)).id(model.isScreen ? model.screen : .none)
            }
        }
    }

    /// A screenshot changes with the choice.
    private func seen(_ arrival: Arrival) -> Arrival {
        var arrival = arrival
        if model.isScreen, let picture = model.screen == .screen ? model.screens?.screen : model.screens?.app { arrival.image = NSImage(cgImage: picture, size: .zero) }
        return arrival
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
