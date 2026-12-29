import AppKit

/// Opens Bin with four saved items, then drags them into this program's window and double-clicks them, with real mouse
/// events. Run by run.sh:  mouse <Bin's app> <its library folder>
@main
enum Mouse {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let test = Test(app: URL(filePath: CommandLine.arguments[1]), library: URL(filePath: CommandLine.arguments[2]))
        Thread.detachNewThread { test.run() }
        withExtendedLifetime(test) { app.run() }
    }
}

/// Another app's window: remembers what is dropped on it.
final class Receiver: NSView {
    struct Drop { var files: [String] = [], links: [String] = [], texts: [String] = [], colors = 0, onlyCopy = false }
    var last: Drop?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        var drop = Drop(onlyCopy: sender.draggingSourceOperationMask == .copy)
        for item in sender.draggingPasteboard.pasteboardItems ?? [] {
            if let file = item.string(forType: .fileURL).flatMap(URL.init(string:)) {
                drop.files.append((try? String(contentsOf: file, encoding: .utf8)) ?? "unreadable")
            } else if let link = item.string(forType: .URL) { drop.links.append(link)
            } else if let text = item.string(forType: .string) { drop.texts.append(text)
            } else if item.types.contains(.color) { drop.colors += 1 }
        }
        last = drop
        return true
    }
}

final class Test {
    let app: URL, items: URL
    var failed = 0, count = 0
    var bin = CGRect.zero      // Bin's window; the origin is the top left of the screen
    var target = CGPoint.zero  // the middle of the receiver
    let receiver = Receiver(frame: CGRect(x: 0, y: 0, width: 200, height: 120))
    var window: NSWindow!

    init(app: URL, library: URL) { self.app = app; items = library.appending(path: "Items") }

    func check(_ ok: Bool, _ what: String) {
        count += 1
        if !ok { failed += 1 }
        print((ok ? "ok    " : "FAIL  ") + what)
    }
    func finish() -> Never {
        print(failed == 0 ? "ALL PASS (\(count))" : "\(failed) of \(count) FAILED")
        fflush(stdout)
        exit(failed == 0 ? 0 : 1)
    }
    func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
    func until(_ seconds: Double = 10, _ ready: () -> Bool) -> Bool {
        for _ in 0..<Int(seconds * 10) { if ready() { return true }; pause(0.1) }
        return ready()
    }

    // MARK: Mouse

    var clicks: Int64 = 1
    func send(_ type: CGEventType, _ point: CGPoint, _ flags: CGEventFlags = []) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
        event.setIntegerValueField(.mouseEventClickState, value: clicks)
        event.flags = flags
        event.post(tap: .cghidEventTap)
        pause(0.05)
    }
    func click(_ point: CGPoint, times: Int64 = 1, _ flags: CGEventFlags = []) {
        send(.mouseMoved, point)
        for n in 1...times { clicks = n; send(.leftMouseDown, point, flags); send(.leftMouseUp, point, flags) }
        clicks = 1
        pause(0.7)   // so the next click isn't taken for part of this one
    }
    func drag(from start: CGPoint, to end: CGPoint) {
        send(.mouseMoved, start)
        send(.leftMouseDown, start)
        for step in 1...20 {
            let part = CGFloat(step) / 20
            send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
        }
        pause(0.5)
        send(.leftMouseUp, end)
        pause(1)
    }
    /// The middle of the picture of tile 0...3, in the first row.
    func tile(_ index: Int) -> CGPoint { CGPoint(x: bin.minX + 118 + 214 * CGFloat(index), y: bin.minY + 130) }

    func dropped(from index: Int) -> Receiver.Drop? {
        DispatchQueue.main.sync { receiver.last = nil }
        drag(from: tile(index), to: target)
        return DispatchQueue.main.sync { receiver.last }
    }

    // MARK: Steps

    func save(_ index: Int, _ fields: [String: Any], file: String? = nil, _ words: String = "") throws {
        let id = UUID().uuidString, folder = items.appending(path: id)
        try FileManager.default.createDirectory(at: folder.appending(path: "Content"), withIntermediateDirectories: true)
        var record = fields
        record["id"] = id
        record["created"] = Date().timeIntervalSinceReferenceDate - Double(index)   // newest first
        if let file { record["file"] = file; try Data(words.utf8).write(to: folder.appending(path: "Content/\(file)")) }
        try JSONSerialization.data(withJSONObject: record).write(to: folder.appending(path: "item.json"))
    }
    var saved: Int { (try? FileManager.default.contentsOfDirectory(atPath: items.path).filter { !$0.hasPrefix(".") }.count) ?? 0 }
    func running(_ id: String) -> Bool {
        DispatchQueue.main.sync { !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty }
    }
    func windows(of pid: pid_t) -> [CGRect] {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
    }

    func run() {
        do {
            try save(0, ["kind": "file", "title": "Letter.txt"], file: "Letter.txt", "Dear Bin")
            try save(1, ["kind": "text", "title": "A quote", "snippet": "A quote"], file: "Text.txt", "A quote")
            try save(2, ["kind": "link", "title": "An article", "url": "https://example.com/a"])
            try save(3, ["kind": "color", "title": "#FF9500", "color": [1, 0.584, 0, 1]])
        } catch { check(false, "library prepared: \(error)"); finish() }
        check(CGPreflightPostEventAccess(), "this Mac allows a simulated mouse")

        var process: NSRunningApplication?
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { opened, error in
            if let error { print("Bin didn't open: \(error)") }
            DispatchQueue.main.async { process = opened }
        }
        func pid() -> pid_t? { DispatchQueue.main.sync { process?.processIdentifier } }
        func big() -> CGRect? { pid().flatMap { windows(of: $0).first { $0.width > 700 && $0.height > 400 } } }
        guard until(30, { big() != nil }) else { check(false, "Bin's window appears"); finish() }
        pause(2)   // opening animation and previews
        bin = big()!
        check(true, "Bin opens (\(bin))")

        DispatchQueue.main.sync {
            let top = NSScreen.screens[0].frame.height
            let frame = CGRect(x: bin.maxX - 230, y: top - bin.maxY + 30, width: 200, height: 120)
            window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = .floating
            window.backgroundColor = .systemGreen
            receiver.registerForDraggedTypes([.fileURL, .URL, .string, .color])
            window.contentView = receiver
            window.orderFrontRegardless()
            target = CGPoint(x: frame.midX, y: top - frame.midY)
        }
        pause(0.5)

        let file = dropped(from: 0)
        check(file?.files == ["Dear Bin"], "drag a file into another app: it can read it")
        check(file?.onlyCopy == true, "drag a file into another app: a copy, never a move")
        check(dropped(from: 1)?.texts == ["A quote"], "drag a text into another app")
        check(dropped(from: 2)?.links == ["https://example.com/a"], "drag a link into another app")
        check(dropped(from: 3)?.colors == 1, "drag a color into another app")

        click(tile(0))
        click(tile(1), .maskCommand)
        let both = dropped(from: 0)
        check(both?.files == ["Dear Bin"] && both?.texts == ["A quote"], "drag two selected items at once")

        drag(from: tile(0), to: CGPoint(x: bin.minX + 200, y: bin.maxY - 100))
        check(saved == 4, "drop an item back on Bin: not saved twice, nothing lost (\(saved) of 4)")
        check(!running("com.apple.TextEdit"), "dragging and single clicks open nothing")

        // Colour first: the others bring another app to the front.
        let before = pid().map { windows(of: $0).count } ?? 0
        click(tile(3), times: 2)
        check(until { (pid().map { windows(of: $0).count } ?? 0) > before }, "double-click a color: the Colors panel opens")
        click(tile(0), times: 2)
        check(until(30) { running("com.apple.TextEdit") }, "double-click a file: TextEdit opens")
        check(pid().map { kill($0, 0) == 0 } == true, "Bin is still running")
        finish()
    }
}
