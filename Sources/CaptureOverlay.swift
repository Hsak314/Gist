import SwiftUI

/// Floats over whatever is in front, shows what would be added, and asks. The other app stays in front, and gets the keyboard back.
/// The window is there before and after; what is seen is the glass, which materializes in it and dissolves again.
@MainActor final class CaptureOverlay: NSObject, NSWindowDelegate {
    enum Answer {
        /// Under these ids, into this folder.
        case add([UUID], UUID?), show, cancel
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
        var accept: () -> Void = {}
        var cancel: () -> Void = {}
    }

    let model = Model()
    private var answer: ((Answer) -> Void)?, isAlready = false, turn = 0
    private lazy var panel: KeyPanel = {
        let panel = KeyPanel(contentRect: CGRect(x: 0, y: 0, width: 640, height: 520), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
        animate { fill(found, folders); model.isShown = true }
        guard !found.things.isEmpty else {
            let now = turn
            then(.cancel)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [self] in if now == turn { vanish() } }
            return
        }
        answer = then
        panel.start = ProcessInfo.processInfo.systemUptime
        panel.makeKeyAndOrderFront(nil)
    }
    private func fill(_ found: Capture.Found, _ folders: [(folder: Item, depth: Int)]) {
        model.isWaiting = false
        model.note = found.refusal ?? Self.note(for: found)
        let now = Date()
        model.arrivals = found.things.enumerated().map { index, thing in
            var arrival = thing.arrival(UUID(), now.addingTimeInterval(Double(index) / 1000))
            if arrival.item.url == nil, arrival.item.linked == nil { arrival.item.url = found.source }   // as it will be saved
            return arrival
        }
        isAlready = found.already != nil
        model.folders = isAlready ? [] : folders
        model.folder = nil
        model.action = isAlready ? "Show" : "Add"
        model.accept = { [weak self] in self?.accept() }
        model.cancel = { [weak self] in self?.finish(.cancel) }
    }

    func accept() { finish(isAlready ? .show : .add(model.arrivals.map(\.item.id), model.folder)) }

    private func finish(_ said: Answer) {
        guard let answer else { return }
        self.answer = nil
        turn += 1
        vanish()
        answer(said)
    }
    /// A click elsewhere, or another app.
    func windowDidResignKey(_ notification: Notification) { finish(.cancel) }

    /// What the tiles don't say.
    static func note(for found: Capture.Found) -> String {
        guard let first = found.things.first else { return "Nothing to add here. Select something, or open a page or a document." }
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
    override func sendEvent(_ event: NSEvent) {
        if isForOther(event) || event.type == .keyDown && event.timestamp < start { return }
        super.sendEvent(event)
    }
    /// Keys with ⌘ come here first, and then to the menu bar, which would change what is selected in the library behind: ⌘⌫ would delete it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        isForOther(event) || event.timestamp < start || super.performKeyEquivalent(with: event) || event.modifierFlags.contains(.command)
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
            } else {
                tiles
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
        let shown = model.arrivals.prefix(Self.most), width: CGFloat = shown.count == 1 ? 300 : 132
        return HStack(alignment: .top, spacing: 14) {
            ForEach(shown, id: \.item.id) { arrival in
                Tile(arrival: arrival).frame(width: width, height: ItemTile.height(for: width))
            }
        }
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
