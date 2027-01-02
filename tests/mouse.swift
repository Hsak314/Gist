import AppKit
import AVFoundation
import WebKit

/// Opens Bin with four saved items, then drags them into this program's window and double-clicks them, with real mouse
/// events, and drags a post into it from a browser with the extension. Run by run.sh:
///   mouse <Bin's app> <its library folder> <Chromium> <extension folder> <temporary folder> blocked | panel | window
///   mouse letter: an app for mail with an open message, and nothing else
/// blocked: the keys, while Bin has no Accessibility. panel: adding from other apps with them. window: everything else.
@main
enum Mouse {
    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.last == "letter" {
            app.setActivationPolicy(.regular)
            let window = NSWindow(contentRect: CGRect(x: 60, y: 120, width: 700, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false), web = WKWebView(frame: .zero)
            window.title = "Inbox"
            window.contentView = web
            web.loadHTMLString("<h1>Plums on Friday</h1><p>Hello <b>Bob</b>, the plums are <a href='https://example.com'>ripe</a>.</p><p>Ada</p>", baseURL: nil)
            window.makeKeyAndOrderFront(nil)
            // As browsers have: a nearly empty window over their own
            let over = NSWindow(contentRect: CGRect(x: 60, y: 440, width: 700, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
            over.backgroundColor = .clear
            over.isOpaque = false
            over.ignoresMouseEvents = true
            window.addChildWindow(over, ordered: .above)
            app.activate(ignoringOtherApps: true)
            return withExtendedLifetime(window) { app.run() }
        }
        app.setActivationPolicy(.accessory)
        let test = Test(app: URL(filePath: CommandLine.arguments[1]), library: URL(filePath: CommandLine.arguments[2]))
        Thread.detachNewThread { CommandLine.arguments.last == "blocked" ? test.blocked() : test.run(CommandLine.arguments.last == "panel") }
        withExtendedLifetime(test) { app.run() }
    }
}

/// Another app's window: remembers what is dropped on it, and a text can be dragged out of it.
final class Receiver: NSView, NSDraggingSource {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: "From elsewhere" as NSString)
        item.setDraggingFrame(CGRect(origin: convert(event.locationInWindow, from: nil), size: CGSize(width: 40, height: 20)), contents: NSImage(systemSymbolName: "doc", accessibilityDescription: nil))
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    struct Drop { var files: [String] = [], links: [String] = [], texts: [String] = [], names: [String] = [], colors = 0, onlyCopy = false }
    var last: Drop?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        var drop = Drop(onlyCopy: sender.draggingSourceOperationMask == .copy)
        for item in sender.draggingPasteboard.pasteboardItems ?? [] {
            if let file = item.string(forType: .fileURL).flatMap(URL.init(string:)) {
                drop.names.append(file.lastPathComponent)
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
    var process: pid_t = 0     // Bin's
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
    /// As a hand does: over there, a moment's rest, then the press.
    func move(to point: CGPoint) {
        let from = CGEvent(source: nil)?.location ?? point
        for step in 1...6 {
            let part = CGFloat(step) / 6
            send(.mouseMoved, CGPoint(x: from.x + (point.x - from.x) * part, y: from.y + (point.y - from.y) * part))
        }
        pause(0.2)
    }
    func click(_ point: CGPoint, times: Int64 = 1, _ flags: CGEventFlags = []) {
        move(to: point)
        for n in 1...times { clicks = n; send(.leftMouseDown, point, flags); send(.leftMouseUp, point, flags) }
        clicks = 1
        pause(0.7)   // so the next click isn't taken for part of this one
    }
    func drag(from start: CGPoint, to end: CGPoint, steps: Int = 20, over: () -> Void = {}) {
        move(to: start)
        send(.leftMouseDown, start)
        pause(0.1)
        for step in 1...steps {
            let part = CGFloat(step) / CGFloat(steps)
            send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
        }
        pause(0.5)
        over()
        send(.leftMouseUp, end)
        // A hand never holds still. With a pointer that does, macOS sometimes finishes the drag only at its next movement.
        for by in [1.0, 2, 1, 0] { send(.mouseMoved, CGPoint(x: end.x + by, y: end.y)) }
        pause(1)
    }
    /// The middle of the picture of a tile; four in a row.
    func tile(_ index: Int) -> CGPoint { CGPoint(x: bin.minX + 118 + 214 * CGFloat(index % 4), y: bin.minY + 130 + 223 * CGFloat(index / 4)) }

    func dropped(from index: Int) -> Receiver.Drop? {
        DispatchQueue.main.sync { receiver.last = nil }
        drag(from: tile(index), to: target)
        let began = Date()
        _ = until(5) { DispatchQueue.main.sync { receiver.last != nil } }
        let drop = DispatchQueue.main.sync { receiver.last }
        if drop == nil { print("      nothing was dropped from tile \(index); the pointer is at \(CGEvent(source: nil)?.location ?? .zero)"); shot("no-drop", bin)
        } else if Date().timeIntervalSince(began) > 0.2 { print("      a late drop from tile \(index): \(Date().timeIntervalSince(began)) seconds") }
        return drop
    }

    func press(_ key: CGKeyCode, _ flags: CGEventFlags, rest: Double = 0.7) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)!
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
        pause(rest)
    }

    /// Films part of the screen, and prints one picture with every frame in which something changed, as an animation is over before a picture is taken.
    func film(_ name: String, _ area: CGRect, _ steps: () -> Void) -> Int {
        let file = CommandLine.arguments[5] + "/\(name).mov", capture = Process()
        capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
        capture.arguments = ["-v", "-x", "-V5", file]
        try? capture.run()
        pause(1.5)
        steps()
        capture.waitUntilExit()
        let film = AVURLAsset(url: URL(filePath: file)), frames = AVAssetImageGenerator(asset: film)
        (frames.requestedTimeToleranceBefore, frames.requestedTimeToleranceAfter) = (.zero, .zero)
        var last = Data(), kept: [CGImage] = []
        for n in 0..<300 where kept.count < 48 {
            guard let whole = try? frames.copyCGImage(at: CMTime(value: CMTimeValue(n), timescale: 60), actualTime: nil) else { continue }
            let scale = CGFloat(whole.width) / NSScreen.screens[0].frame.width
            guard let part = whole.cropping(to: CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)),
                  let small = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { continue }
            small.draw(part, in: CGRect(x: 0, y: 0, width: 64, height: 48))
            let now = Data(bytes: small.data!, count: 64 * 48)
            if last.isEmpty || zip(now, last).contains(where: { abs(Int($0) - Int($1)) > 5 }) { kept.append(part); last = now }
        }
        let wide = 300, high = Int(300 * area.height / area.width), rows = (kept.count + 5) / 6
        guard rows > 0, let sheet = CGContext(data: nil, width: wide * 6, height: high * rows, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { print("no film of \(name)"); return 0 }
        for (n, one) in kept.enumerated() { sheet.draw(one, in: CGRect(x: n % 6 * wide, y: (rows - 1 - n / 6) * high, width: wide - 4, height: high - 4)) }
        if let data = NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) {
            print("SHOT \(name)\n\(data.base64EncodedString(options: .lineLength76Characters))\nENDSHOT")
        }
        // How much of its darkest picture is black: the page is light, and what moves over it must not hide it.
        black = kept.map { one in
            guard let small = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 1 }
            small.draw(one, in: CGRect(x: 0, y: 0, width: 64, height: 48))
            return Double(Data(bytes: small.data!, count: 64 * 48).filter { $0 < 24 }.count) / (64 * 48)
        }.max() ?? 1
        return kept.count
    }
    var black = 0.0

    /// Prints a picture of part of the screen, for whoever reads the log to look at (base64, between SHOT and ENDSHOT).
    /// A part of an app's windows, as macOS describes it to those who can't see: its place, once it's there.
    func part(_ pid: pid_t, _ seconds: Double = 10, _ fits: @escaping (_ role: String, _ words: [String]) -> Bool) -> CGRect? {
        func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
            var value: AnyObject?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func look(_ element: AXUIElement, _ depth: Int) -> AXUIElement? {
            guard depth < 40 else { return nil }
            if fits(value(element, kAXRoleAttribute) as? String ?? "", [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap { value(element, $0) as? String }) { return element }
            for one in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { if let found = look(one, depth + 1) { return found } }
            return nil
        }
        var found: CGRect?
        _ = until(seconds) {
            guard let windows = value(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement], let one = windows.lazy.compactMap({ look($0, 0) }).first else { return false }
            var place = CGPoint.zero, size = CGSize.zero
            guard let at = value(one, kAXPositionAttribute), let large = value(one, kAXSizeAttribute) else { return false }
            AXValueGetValue(at as! AXValue, .cgPoint, &place)
            AXValueGetValue(large as! AXValue, .cgSize, &size)
            found = CGRect(origin: place, size: size)
            return true
        }
        return found
    }
    @discardableResult func shot(_ name: String, _ area: CGRect) -> Data? {
        let file = CommandLine.arguments[5] + "/\(name).jpg", capture = Process()
        capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-t", "jpg", "-R\(Int(area.minX)),\(Int(area.minY)),\(Int(area.width)),\(Int(area.height))", file]
        try? capture.run(); capture.waitUntilExit()
        guard let data = try? Data(contentsOf: URL(filePath: file)) else { print("no picture of \(name)"); return nil }
        print("SHOT \(name)\n\(data.base64EncodedString(options: .lineLength76Characters))\nENDSHOT")
        return data
    }

    // MARK: Steps

    /// A post with everything in it: photo, video, a missing photo, a quote, replies.
    func savePost(_ index: Int) throws {
        try save(index, ["kind": "link", "title": "A post", "url": "https://x.com/ada/status/1", "post": "x", "file": "1.png", "snippet": "A post"])
        let folder = try FileManager.default.contentsOfDirectory(at: items, includingPropertiesForKeys: nil)
            .first { (try? String(contentsOf: $0.appending(path: "item.json"), encoding: .utf8))?.contains("A post") == true }!.appending(path: "Content")
        func entry(_ name: String, _ text: String, _ media: [[String: Any]] = []) -> [String: Any] {
            ["author": ["name": name, "handle": "@" + name.lowercased()], "text": text, "created": 1_798_452_000_000, "likes": 1234, "media": media]
        }
        let media: [[String: Any]] = [["kind": "photo", "url": "https://pbs.twimg.com/1", "file": "1.png"], ["kind": "photo", "url": "https://pbs.twimg.com/2"],
                                      ["kind": "video", "url": "https://video.twimg.com/3", "file": "3.mp4", "width": 320, "height": 240]]
        let post: [String: Any] = ["site": "x", "url": "https://x.com/ada/status/1", "main": entry("Ada", "A post with a link, https://example.com, and more words so that it needs a second line.", media),
                                   "quote": entry("Bob", "The quoted post"), "reposts": 5678, "replyCount": 90, "replies": (1...20).map { entry("Reader\($0)", "Reply \($0)") }]
        try JSONSerialization.data(withJSONObject: post).write(to: folder.appending(path: "post.json"))
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        NSGradient(colors: [.systemIndigo, .systemOrange])!.draw(in: CGRect(x: 0, y: 0, width: 800, height: 400), angle: 45)
        NSGraphicsContext.current = nil
        try picture.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "1.png"))
        try film(folder.appending(path: "3.mp4"))
    }
    /// A post that is only a video, one with a single full picture as many on the web; it gets brighter from beginning to end.
    func saveFilm(_ index: Int) throws {
        try save(index, ["kind": "link", "title": "A film", "url": "https://x.com/ada/status/2", "post": "x"])
        let folder = try FileManager.default.contentsOfDirectory(at: items, includingPropertiesForKeys: nil)
            .first { (try? String(contentsOf: $0.appending(path: "item.json"), encoding: .utf8))?.contains("A film") == true }!.appending(path: "Content")
        try FileManager.default.copyItem(at: URL(filePath: CommandLine.arguments[4]).appending(path: "../tests/sparse.mp4"), to: folder.appending(path: "1.mp4"))
        let post: [String: Any] = ["site": "x", "url": "https://x.com/ada/status/2", "replies": [Any](), "main": ["author": ["name": "Ada", "handle": "@ada"], "text": "",
                                   "media": [["kind": "video", "url": "https://video.twimg.com/1", "file": "1.mp4", "width": 320, "height": 180]]] as [String: Any]]
        try JSONSerialization.data(withJSONObject: post).write(to: folder.appending(path: "post.json"))
    }
    /// A post with three photos below each other, more than fit in its window.
    func savePhotos(_ index: Int) throws {
        try save(index, ["kind": "link", "title": "Three photos", "url": "https://x.com/ada/status/3", "post": "x", "file": "1.png"])
        let folder = records("Three photos")[0].folder.appending(path: "Content")
        for (n, colors) in [[NSColor.systemRed, .systemYellow], [.systemGreen, .systemBlue], [.systemPurple, .systemPink]].enumerated() {
            let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 1200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
            NSGradient(colors: colors)!.draw(in: CGRect(x: 0, y: 0, width: 1600, height: 1200), angle: 90)
            NSGraphicsContext.current = nil
            try picture.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "\(n + 1).png"))
        }
        let post: [String: Any] = ["site": "x", "url": "https://x.com/ada/status/3", "replies": [Any](), "main": ["author": ["name": "Ada", "handle": "@ada"], "text": "Three photos",
                                   "media": (1...3).map { ["kind": "photo", "url": "https://pbs.twimg.com/\($0)", "file": "\($0).png"] }] as [String: Any]]
        try JSONSerialization.data(withJSONObject: post).write(to: folder.appending(path: "post.json"))
    }
    /// A saved web page with some of everything.
    func savePage(_ index: Int) throws {
        try save(index, ["kind": "link", "title": "A walk", "url": "https://site.example/walk", "page": "page"])
        let folder = try FileManager.default.contentsOfDirectory(at: items, includingPropertiesForKeys: nil)
            .first { (try? String(contentsOf: $0.appending(path: "item.json"), encoding: .utf8))?.contains("A walk") == true }!.appending(path: "Content")
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        NSGradient(colors: [.systemTeal, .systemPurple])!.draw(in: CGRect(x: 0, y: 0, width: 900, height: 300), angle: 45)
        NSGraphicsContext.current = nil
        try picture.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "tree.png"))
        let words = "Many words follow here, and they say something about the walk. "
        let page = #"{"version":1,"url":"https://site.example/walk","title":"A walk","site":"The Site","author":"Ada","published":1798452000000,"content":[{"t":"media","m":0,"a":"A tree"},{"t":"p","c":["\#(words)\#(words)See ",{"t":"a","h":"https://site.example/more","c":["another page"]}," and ",{"t":"strong","c":["bold"]}," or ",{"t":"em","c":["slanted"]}," words, or ",{"t":"code","c":["code()"]},"."]},{"t":"h2","c":["What to bring"]},{"t":"ul","c":[{"t":"li","c":["Shoes. \#(words)\#(words)"]},{"t":"li","c":["Water",{"t":"ol","c":[{"t":"li","c":["Cold"]},{"t":"li","c":["Warm"]}]}]}]},{"t":"blockquote","c":[{"t":"p","c":["\#(words)\#(words)"]}]},{"t":"pre","c":["let a = 1\nlet b = 2"]},{"t":"table","c":[{"t":"tr","c":[{"t":"th","c":["Day"]},{"t":"th","c":["Distance"]}]},{"t":"tr","c":[{"t":"td","c":["Monday"]},{"t":"td","c":["12 km"]}]}]},{"t":"div","s":"person","c":[{"t":"media","m":0},{"t":"div","s":"name","c":[{"t":"strong","c":["Bob"]},{"t":"p","c":["A comment. \#(words)"]}]},{"t":"div","s":"button","c":[{"t":"a","h":"https://site.example/bob","c":["Subscribe"]}]}]},{"t":"media","m":1}],"media":[{"kind":"photo","url":"https://site.example/tree.png","file":"tree.png"},{"kind":"photo","url":"https://site.example/gone.png","problem":"site.example answered 404"}],"originalWidth":820}"#
        try Data("""
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'"><style>body { margin: 0; font: 20px Georgia; background: #f4efe4 } div { margin: 20px; padding: 20px; height: 140px; background: #b3422f; color: #fff } p { margin: 20px }</style></head>
        <body><main data-gist="1"><h1 data-gist="5" style="margin: 20px; font-size: 24px; height: 30px">A walk</h1><div data-gist="7"><b data-gist="8">Subscribe to our newsletter!</b> You will not regret it.</div><p data-gist="9">Here the walk begins.</p><p data-gist="10">And here it ends.</p></main></body></html>
        """.utf8).write(to: folder.appending(path: "Original.html"))
        try Data(page.utf8).write(to: folder.appending(path: "page.json"))
    }
    func film(_ file: URL) throws {
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for n in 0..<30 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!), Int32(80 + n * 4), CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            while !input.isReadyForMoreMediaData { pause(0.01) }
            frames.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 15))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
    }
    /// What Bin saved for the post that came from the browser.
    func arrived() -> (item: [String: Any], post: [String: Any])? {
        func read(_ url: URL) -> [String: Any]? { (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        for folder in (try? FileManager.default.contentsOfDirectory(at: items, includingPropertiesForKeys: nil)) ?? [] {
            if let item = read(folder.appending(path: "item.json")), item["url"] as? String == "https://x.com/ada/status/1000" {
                return (item, read(folder.appending(path: "Content/post.json")) ?? [:])
            }
        }
        return nil
    }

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

    // MARK: Adding from other apps

    /// Both ⌘ and both ⌥ keys, pressed and let go one after the other, as fingers do.
    func pressKeys() {
        let keys: [(CGKeyCode, UInt64)] = [(55, 0x100008), (54, 0x100010), (58, 0x80020), (61, 0x80040)]
        var held: Set<Int> = []
        func tell(_ index: Int, _ down: Bool) {
            if down { held.insert(index) } else { held.remove(index) }
            let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: keys[index].0, keyDown: down)!
            event.type = .flagsChanged
            event.flags = CGEventFlags(rawValue: held.reduce(0x100) { $0 | keys[$1].1 })
            event.post(tap: .cghidEventTap)
            pause(0.02)
        }
        for index in keys.indices { tell(index, true) }
        for index in keys.indices { tell(index, false) }
    }
    /// The saved records with these words in them.
    func records(_ words: String) -> [(item: [String: Any], folder: URL)] {
        ((try? FileManager.default.contentsOfDirectory(at: items, includingPropertiesForKeys: nil)) ?? []).compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: "item.json")), String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/").contains(words),
                  let item = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return (item, folder)
        }
    }

    func capture(_ pid: pid_t) {
        func panel() -> CGRect? { windows(of: pid).first { $0.width == 640 && $0.height == 720 } }
        func front(_ id: String) -> Bool { until { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id } } }
        func open(_ file: URL) { DispatchQueue.main.sync { NSWorkspace.shared.open([file], withApplicationAt: URL(filePath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration()) }; pause(2) }
        /// Presses the keys and waits for the panel and what it found.
        func ask(_ name: String) {
            pressKeys()
            check(until(5) { panel() != nil }, "the keys, \(name): the panel opens")
            pause(2)
            shot("capture-\(name)", CGRect(x: 0, y: 0, width: 1100, height: 760))
        }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Capture test"), report = folder.appending(path: "Report.txt"), notes = folder.appending(path: "Notes.txt")
        let board = NSPasteboard.general
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("Pears are in season".utf8).write(to: report)
            try Data("Something else".utf8).write(to: notes)
        } catch { return check(false, "files to capture: \(error)") }
        board.clearContents()
        board.setString("Mine", forType: .string)

        DispatchQueue.main.sync { _ = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate() }
        check(front("com.apple.finder"), "Finder is in front, without a window")
        pressKeys()   // the first time, macOS asks by itself whether Bin may see the screen
        pause(3)
        shot("capture-macos-asks", CGRect(x: 0, y: 0, width: 1100, height: 760))
        press(36, [])   // Allow
        pause(2)
        press(53, [])
        check(front("com.apple.finder") && until(3) { panel() == nil }, "after macOS's own question, Finder is in front again")
        ask("screen")
        press(36, [])
        check(until { !records("Screenshot of Finder").isEmpty }, "the keys, and nothing to add: what is on the screen")
        let screen = records("Screenshot of Finder").first, drawn = screen.flatMap { one in (one.item["file"] as? String).flatMap { NSImage(contentsOf: one.folder.appending(path: "Content/\($0)")) } }
        check(screen?.item["kind"] as? String == "file" && (drawn?.size.width ?? 0) >= 800, "a screenshot by itself is a picture like any other (\(drawn?.size ?? .zero))")

        open(report)
        check(front("com.apple.TextEdit"), "TextEdit is in front")
        press(0, .maskCommand)   // ⌘A
        let frames = film("glass", CGRect(x: 220, y: 60, width: 584, height: 620)) {
            pressKeys()
            _ = until(5) { panel() != nil }
            pause(1.5)
            press(53, [])   // esc
        }
        check(frames > 6, "the keys: the panel materializes, and dissolves (\(frames) frames)")
        check(until(3) { panel() == nil }, "the keys, then esc: gone")
        ask("text")
        check(board.string(forType: .string) == "Mine", "the keys: the clipboard is as it was (\(board.string(forType: .string) ?? "empty"))")
        press(53, [])   // esc
        check(until(3) { panel() == nil } && records("Pears are in season").isEmpty, "the keys, then esc: nothing is added")
        check(front("com.apple.TextEdit"), "the keys, then esc: the other app is still in front")
        ask("text-again")
        for key: CGKeyCode in [26, 28] { press(key, [], rest: 0.1) }   // 78: digits aren't corrected
        shot("capture-note", CGRect(x: 0, y: 0, width: 1100, height: 760))
        press(36, [])   // ⏎
        check(until { !records("Pears are in season").isEmpty }, "the keys, then ⏎: the selected text is added")
        let text = records("Pears are in season").first?.item
        check(text?["kind"] as? String == "text" && (text?["url"] as? String)?.hasSuffix("/Report.txt") == true, "the keys: a text remembers its document (\(text?["url"] ?? "nothing"))")

        let whence = text?["from"] as? [String: Any]
        check(text?["note"] as? String == "78", "the panel: a note can be typed at once (\(text?["note"] ?? "none"))")
        check(whence?["app"] as? String == "TextEdit" && (whence?["window"] as? String)?.hasPrefix("Report") == true, "the keys: the app and its window are remembered (\(whence ?? [:]))")
        let picture = records("Pears are in season").first.flatMap { one in (one.item["screenshot"] as? String).flatMap { NSImage(contentsOf: one.folder.appending(path: $0)) } }
        check((picture?.size.width ?? 0) > 200, "the keys: a picture of the app is kept beside it (\(picture?.size ?? .zero))")

        open(notes)
        ask("document")
        pressKeys()   // the same keys again
        check(until { !records("Notes.txt").isEmpty }, "the keys twice, nothing selected: the open document is added")
        let link = records("Notes.txt").first { $0.item["linked"] != nil }
        check(link?.item["linked"] as? String == notes.path, "the keys: a document is a link to the original (\(link?.item["linked"] ?? "no link"))")

        let mixed = folder.appending(path: "Mixed.rtfd"), words = NSMutableAttributedString(string: "Plums with a picture. ")
        let wrapper = FileWrapper(regularFileWithContents: NSImage(systemSymbolName: "leaf", accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 200, weight: .regular))!.tiffRepresentation!)
        wrapper.preferredFilename = "Leaf.tiff"
        words.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper)))
        try? words.rtfdFileWrapper(from: NSRange(location: 0, length: words.length))?.write(to: mixed, originalContentsURL: nil)
        open(mixed)
        press(0, .maskCommand)
        pressKeys()
        pause(1)
        press(36, [])   // too early, or not: TextEdit takes up to 3 seconds for its first picture
        if records("Plums with a picture").isEmpty {
            pause(5)
            shot("capture-words-and-picture", CGRect(x: 0, y: 0, width: 1100, height: 760))
            press(36, [])
        }
        check(until { !records("Plums with a picture").isEmpty && !records("Leaf").isEmpty }, "the keys: words, and the picture among them")

        DispatchQueue.main.sync { NSWorkspace.shared.activateFileViewerSelecting([report, notes]) }
        check(front("com.apple.finder"), "Finder is in front")
        pause(2)
        ask("files")
        press(36, [])
        check(until { records("\(report.path)").contains { $0.item["linked"] != nil } && records("Notes.txt").count { $0.item["linked"] != nil } == 2 }, "the keys, then ⏎: two files selected in Finder are added, as links")
        check(records("\"together\":true").contains { ($0.item["entries"] as? [Any])?.count == 2 && ($0.item["from"] as? [String: Any])?["app"] as? String == "Finder" }, "two files at once are one entry with both in it")
        let one = records(report.path).first { $0.item["linked"] != nil }
        let kept = one.flatMap { try? URL(resolvingAliasFileAt: $0.folder.appending(path: "Content/Report.txt")) }
        check(kept?.resolvingSymlinksInPath().path == report.path, "a link to a file: the alias in the library leads to it (\(kept?.path ?? "nowhere"))")
        DispatchQueue.main.sync { NSWorkspace.shared.activateFileViewerSelecting([report]) }
        pause(2)
        let before = saved
        ask("already")
        press(36, [])
        pause(1)
        let isFront = front(Bundle(url: app)?.bundleIdentifier ?? "")
        check(isFront, "a file that is already there: Bin comes to the front (\(DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none" }))")
        check(saved == before, "a file that is already there: not added again (\(before), then \(saved))")
        shot("already-shown", CGRect(x: 0, y: 0, width: 1100, height: 760))

        let browser = Process()
        browser.executableURL = URL(filePath: CommandLine.arguments[3])
        browser.arguments = ["--user-data-dir=\(CommandLine.arguments[5])/profile", "--load-extension=\(CommandLine.arguments[4])", "--disable-extensions-except=\(CommandLine.arguments[4])",
                             "--host-resolver-rules=MAP x.com 127.0.0.1:8443", "--ignore-certificate-errors", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--test-type",
                             "--window-position=0,60", "--window-size=700,600", "https://x.com/ada/status/1000"]
        browser.standardError = FileHandle.nullDevice
        try? browser.run()
        var web: CGRect?
        check(until(30) { web = windows(of: browser.processIdentifier).first { $0.width >= 400 && $0.height > 400 }; return web != nil }, "a browser opens again")
        pause(4)
        if let web {
            click(CGPoint(x: web.midX, y: web.maxY - 60))
            let post = "https://x.com/ada/status/1000", had = records(post).count
            /// ⏎ counts only once the panel shows something, which takes a slow browser seconds.
            func add(_ isThere: () -> Bool) -> Bool { until(20) { if isThere() { return true }; press(36, []); return isThere() } }
            ask("page")
            check(add { records(post).count == had + 1 }, "the keys in a browser: the page is added")
            let newest = records(post).max { ($0.item["created"] as? Double ?? 0) < ($1.item["created"] as? Double ?? 0) }
            check(newest?.item["post"] as? String == "x", "the keys in a browser: the post itself, not only its link")
            func answers(_ one: (item: [String: Any], folder: URL)?) -> Int? {
                guard let data = one.flatMap({ try? Data(contentsOf: $0.folder.appending(path: "Content/post.json")) }) else { return nil }
                return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).flatMap { ($0["replies"] as? [Any])?.count }
            }
            check(answers(newest) == 20, "the keys in a browser: with 20 answers (\(answers(newest) ?? -1))")
            // Another number of them, typed while the panel is there
            ask("more")
            let field = part(pid, 15) { role, words in role == kAXTextFieldRole && words.contains("20") }
            check(field != nil, "the panel: a field for how many answers (\(field ?? .zero))")
            if let field {
                click(CGPoint(x: field.midX, y: field.midY))
                press(0, .maskCommand)
                for key: CGKeyCode in [19, 23] { press(key, [], rest: 0.1) }   // 25
                press(36, [])
                pause(1)
                shot("capture-more-asked", CGRect(x: 0, y: 0, width: 1100, height: 760))
                check(panel() != nil && records(post).count == had + 1, "⏎ after a new number asks for them, and adds nothing yet")
                press(36, [])   // once: again would add it with those that are there so far
                check(until(25) { records(post).count == had + 2 }, "then ⏎ adds the post, once they are there")
                let largest = records(post).max { ($0.item["created"] as? Double ?? 0) < ($1.item["created"] as? Double ?? 0) }
                check(until { answers(largest) == 25 }, "with as many answers as were asked for (\(answers(largest) ?? -1))")
            } else { press(53, []) }
            press(0, .maskCommand)
            ask("selection")
            check(add { records("Dec 28").contains { $0.item["kind"] as? String == "text" && ($0.item["url"] as? String)?.hasPrefix("https://x.com/") == true } }, "the keys in a browser: selected words, and the page they are from")
            let raw = (try? FileManager.default.contentsOfDirectory(atPath: records("Dec 28").first { $0.item["kind"] as? String == "text" }?.folder.appending(path: "Raw").path ?? "")) ?? []
            check(!raw.isEmpty, "the keys in a browser: what else it gave along is kept (\(raw))")
            let data = newest.flatMap { try? Data(contentsOf: $0.folder.appending(path: "Raw/Post data.json")) }
            check((data?.count ?? 0) > 1000, "the keys in a browser: the post's data as the site sent it is kept (\(data?.count ?? 0) bytes)")
            check(board.string(forType: .string) == "Mine", "the keys: after all this, the clipboard is as it was")
        }
        browser.terminate()

        let mail = folder.appending(path: "Letters.app"), inside = mail.appending(path: "Contents/MacOS"), facts: [String: Any] = ["CFBundleIdentifier": "local.gist.letters", "CFBundleName": "Letters", "CFBundleExecutable": "Letters",
            "CFBundlePackageType": "APPL", "CFBundleURLTypes": [["CFBundleURLName": "Mail", "CFBundleURLSchemes": ["mailto"]]]]
        try? FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: Bundle.main.executableURL!, to: inside.appending(path: "Letters"))
        try? PropertyListSerialization.data(fromPropertyList: facts, format: .xml, options: 0).write(to: mail.appending(path: "Contents/Info.plist"))
        for (tool, words) in [("/usr/bin/codesign", ["-s", "-", "--force", mail.path]), ("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", mail.path]), ("/usr/bin/open", [mail.path, "--args", "letter"])] {
            let one = Process()
            one.executableURL = URL(filePath: tool)
            one.arguments = words
            try? one.run()
            one.waitUntilExit()
        }
        check(front("local.gist.letters"), "an app for mail is in front")
        let letters = DispatchQueue.main.sync { NSRunningApplication.runningApplications(withBundleIdentifier: "local.gist.letters").first?.processIdentifier ?? 0 }
        check(part(letters, 40) { $1.contains("Ada") } != nil, "its message is there to read")
        pause(0.5)
        ask("email")
        press(36, [])
        check(until { !records("Plums on Friday").isEmpty }, "the keys in an app for mail, nothing selected: the open message is added")
        let email = records("Plums on Friday").first
        let message = email.flatMap { one in (one.item["file"] as? String).flatMap { try? String(contentsOf: one.folder.appending(path: "Content/\($0)"), encoding: .utf8) } }
        check(message == "Plums on Friday\nHello Bob, the plums are ripe.\nAda" && email?.item["screenshot"] != nil, "its words, line by line, and a picture of it (\(message ?? "none"))")
        let seen = email.flatMap { one in (one.item["screenshot"] as? String).flatMap { NSImage(contentsOf: one.folder.appending(path: $0)) } }
        check((seen?.size.height ?? 0) > 350, "the picture is of its window, not of the empty one over it (\(seen?.size ?? .zero))")
        NSRunningApplication.runningApplications(withBundleIdentifier: "local.gist.letters").forEach { $0.terminate() }

        // Last, as it changes the document
        open(report)
        _ = front("com.apple.TextEdit")
        press(0, .maskCommand)
        ask("leaving")
        press(36, [], rest: 0.05)   // ⏎
        let isLeaving = panel() != nil
        press(26, [])   // and at once a 7, while the panel dissolves; digits aren't corrected
        func typed() -> String {
            guard let edit = DispatchQueue.main.sync(execute: { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first?.processIdentifier }) else { return "no TextEdit" }
            var field: CFTypeRef?, value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(edit), kAXFocusedUIElementAttribute as CFString, &field) == .success, let field else { return "nothing focused" }
            AXUIElementCopyAttributeValue(field as! AXUIElement, kAXValueAttribute as CFString, &value)
            return value as? String ?? "nothing"
        }
        check(isLeaving && until(3) { typed() == "7" }, "typing right after ⏎, while it dissolves: the other app gets it (\(isLeaving), \(typed()))")
        pause(1)
        press(0, .maskCommand)
        press(28, [])
        check(until(3) { typed() == "8" }, "after that, keys with and without ⌘ go to the other app (\(typed()))")
        open(notes)
        press(0, .maskCommand)
        ask("leaving-again")
        press(36, [], rest: 0.05)
        press(7, .maskCommand)   // ⌘X
        check(until(3) { typed().isEmpty }, "⌘X right after ⏎: the other app gets that too (\(typed()))")
    }

    /// There are now: the post from the browser, the letter, the post, the film, the page, the three photos.
    func folders() {
        func folder() -> [String: Any]? { records("\"kind\":\"folder\"").first?.item }
        func inside() -> [String] { folder()?["entries"] as? [String] ?? [] }
        func id(_ words: String) -> String { records(words).first?.item["id"] as? String ?? "none" }
        drag(from: tile(2), to: tile(1)) { shot("folder-aim", bin) }
        check(until { Set(inside()) == [id("Letter.txt"), id("A post")] }, "drag an item onto another: a folder of both (\(inside().count))")
        shot("folder-name", bin)
        for key: CGKeyCode in [17, 15, 34, 35] { press(key, []) }   // trip
        press(36, [])
        check(until { folder()?["title"] as? String == "trip" }, "its name can be typed at once (\(folder()?["title"] ?? "no title"))")
        drag(from: tile(5), to: tile(1))   // All still has the two as well; the Colors panel covers the next one
        check(until { inside().count == 3 && inside().contains(id("A walk")) }, "drag an item onto a folder: it goes in")
        pause(1)
        shot("folder", bin)
        click(tile(1), times: 2)
        pause(1)
        shot("folder-open", bin)
        check(dropped(from: 0)?.files == ["Dear Bin"], "double-click a folder: what is in it, and it can be dragged out")
        click(tile(0))
        press(53, [])   // esc
        pause(1)
        drag(from: target, to: tile(2)) { shot("folder-drop", bin) }   // one further: it is shown first while it hovers
        check(until { inside().count == 4 && inside().contains(id("From elsewhere")) }, "esc leads back, and something from another app can be dropped on the folder")
        click(CGPoint(x: bin.midX, y: bin.minY + 20))   // the other app was in front
        sidebar()
        click(tile(3))
        press(37, .maskCommand)   // ⌘L
        check(until { folder()?["hidden"] as? Bool == true }, "⌘L hides it")
        click(tile(0))
        press(37, .maskCommand)
        pause(1)
        shot("hidden", bin)
        press(37, .maskCommand)
        click(tile(3))
        press(37, .maskCommand)
        check(until { folder()?["hidden"] == nil && records("\"hidden\"").isEmpty }, "⌘L again shows it")
        let all = saved
        press(51, .maskCommand)   // ⌘⌫
        pause(1)
        shot("folder-delete", bin)
        press(36, [])
        check(until { folder() == nil } && saved == all - 1, "⌘⌫ and ⏎: only the folder is deleted (\(all), then \(saved))")
        pause(1)
    }

    /// The middle of a row of the sidebar, as macOS's own screen reader finds it.
    func row(_ name: String) -> CGPoint? {
        func get<T>(_ element: AXUIElement, _ what: String) -> T? { var found: CFTypeRef?; return AXUIElementCopyAttributeValue(element, what as CFString, &found) == .success ? found as? T : nil }
        func kids(_ element: AXUIElement) -> [AXUIElement] { get(element, kAXChildrenAttribute) ?? [] }
        func find(_ element: AXUIElement, _ depth: Int, _ fits: (AXUIElement) -> Bool) -> AXUIElement? {
            if fits(element) { return element }
            guard depth > 0 else { return nil }
            for kid in kids(element) { if let found = find(kid, depth - 1, fits) { return found } }
            return nil
        }
        let all: [AXUIElement] = get(AXUIElementCreateApplication(process), kAXWindowsAttribute) ?? []
        guard let list = all.lazy.compactMap({ find($0, 7) { get($0, kAXRoleAttribute) == kAXOutlineRole } }).first else { print("      no sidebar; trusted: \(AXIsProcessTrusted()), windows: \(all.count)"); return nil }
        let rows: [AXUIElement] = get(list, kAXRowsAttribute) ?? []
        guard let row = rows.first(where: { find($0, 4) { get($0, kAXValueAttribute) == name || get($0, kAXDescriptionAttribute) == name } != nil }) else { print("      no row \(name) among \(rows.count)"); return nil }
        var place = CGPoint.zero, size = CGSize.zero
        if let value: AXValue = get(row, kAXPositionAttribute) { AXValueGetValue(value, .cgPoint, &place) }
        if let value: AXValue = get(row, kAXSizeAttribute) { AXValueGetValue(value, .cgSize, &size) }
        return CGPoint(x: place.x + size.width / 2, y: place.y + size.height / 2)
    }

    func sidebar() {
        func folder(_ name: String) -> [String: Any]? { records("\"kind\":\"folder\"").first { $0.item["title"] as? String == name }?.item }
        func inside(_ name: String) -> [String] { folder(name)?["entries"] as? [String] ?? [] }
        func type(_ keys: [CGKeyCode]) { for key in keys { press(key, []) }; press(36, []); pause(0.5) }
        press(1, [.maskCommand, .maskControl])   // ⌃⌘S
        pause(1.5)
        shot("sidebar", bin)
        guard let trip = row("trip"), let all = row("All") else { check(false, "⌃⌘S: the sidebar shows All and the folder"); press(1, [.maskCommand, .maskControl]); pause(1); return }
        check(all.y < trip.y && trip.x < bin.minX + 260, "⌃⌘S: the sidebar shows All and the folder (\(all), \(trip))")
        click(trip)
        press(45, [.maskCommand, .maskShift])   // ⇧⌘N
        pause(0.7)
        type([2, 14, 14, 35])   // deep
        let deep = folder("deep")?["id"] as? String ?? "none"
        check(until { inside("trip").contains(deep) }, "⇧⌘N in the sidebar: a folder in the folder, and its name can be typed")
        shot("sidebar-nested", bin)
        if let from = row("deep") { drag(from: from, to: all) { shot("sidebar-aim", bin) } }
        check(until { !inside("trip").contains(deep) }, "drag a folder onto All: out of the other")
        if let to = row("trip") { click(to) }   // another one is selected: a slow pull was only a click then
        if let from = row("deep"), let to = row("trip") { drag(from: from, to: to) { shot("sidebar-near", bin) } }
        check(until { inside("trip").contains(deep) }, "drag a folder slowly onto the next one: into it")
        if let to = row("deep") { drag(from: target, to: to) { shot("sidebar-drop", bin) } }
        check(until { inside("deep").count == 1 }, "something from another app can be dropped on a folder in the sidebar")
        click(CGPoint(x: bin.midX, y: bin.minY + 20))
        if let to = row("All") { click(to) }
        let first = CGPoint(x: bin.minX + 320, y: bin.minY + 130)
        if let to = row("trip") { drag(from: first, to: to) }   // the one just dropped
        check(until { inside("deep").isEmpty && inside("trip").count == 6 }, "drag an item from All onto a folder in the sidebar: into it (\(inside("trip").count))")
        if let to = row("deep") { click(to); press(51, .maskCommand) }   // ⌘⌫, without a question: it's empty
        check(until { folder("deep") == nil } && inside("trip").count >= 5, "⌘⌫ in the sidebar: the folder is deleted")
        if let to = row("All") { click(to) }
        press(1, [.maskCommand, .maskControl])
        pause(1.5)
    }

    /// Without Accessibility, Bin says that that is what's missing, and not that there is nothing to add.
    func blocked() {
        var process: NSRunningApplication?
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { opened, _ in DispatchQueue.main.async { process = opened } }
        func shown() -> [CGRect] { DispatchQueue.main.sync { process?.processIdentifier }.map(windows) ?? [] }
        func front() -> String? { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.bundleIdentifier } }
        guard until(30, { shown().contains { $0.width > 700 } }) else { check(false, "Bin's window appears"); finish() }
        pause(2)
        DispatchQueue.main.sync { _ = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate() }   // without a window, which would cover Bin later
        check(until { front() == "com.apple.finder" }, "the keys without Accessibility: Finder is in front")
        pause(1)
        let before = shown().count
        pressKeys()
        check(until(5) { shown().count == before + 1 && front() == Bundle(url: app)?.bundleIdentifier }, "the keys without Accessibility: Bin comes to the front and says something")
        check(!shown().contains { $0.width == 640 && $0.height == 720 }, "the keys without Accessibility: not that there is nothing to add")
        pause(1)
        shot("blocked", CGRect(x: 0, y: 0, width: 1100, height: 760))
        press(53, [])   // esc
        check(until(3) { shown().count == before }, "the keys without Accessibility, then esc: it's gone")
        finish()
    }

    func run(_ isPanel: Bool) {
        do {
            try save(0, ["kind": "file", "title": "Letter.txt"], file: "Letter.txt", "Dear Bin")
            try save(1, ["kind": "text", "title": "A quote", "snippet": "A quote"], file: "Text.txt", "A quote")
            try save(2, ["kind": "link", "title": "An article", "url": "https://example.com/a"])
            try save(3, ["kind": "color", "title": "#FF9500", "color": [1, 0.584, 0, 1]])
            try savePost(4)
            try savePage(200)
            try savePhotos(300)
            try saveFilm(100)   // seconds older than now: the last one, though making the post before it takes a while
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
        self.process = pid() ?? 0
        shot("opened", bin)
        if isPanel {
            press(45, [.maskCommand, .maskShift])   // ⇧⌘N, for the panel to offer
            pause(1)
            press(36, [])
            check(until { records("\"kind\":\"folder\"").count == 1 }, "⇧⌘N: a folder")
            capture(self.process)
            check(kill(self.process, 0) == 0, "Bin is still running")
            finish()
        }
        press(1, [.maskCommand, .maskControl])   // ⌃⌘S: without the sidebar there are four tiles beside each other
        pause(1.5)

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

        DispatchQueue.main.sync { _ = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate() }
        check(until { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" } }, "another app is in front")
        check(dropped(from: 0)?.files == ["Dear Bin"], "drag with another app in front: works at the first try")

        click(tile(0))
        click(tile(1), .maskCommand)
        let both = dropped(from: 0)
        check(both?.files == ["Dear Bin"] && both?.texts == ["A quote"], "drag two selected items at once")

        drag(from: tile(0), to: CGPoint(x: bin.minX + 200, y: bin.maxY - 100))
        check(saved == 8, "drop an item back on Bin: not saved twice, nothing lost (\(saved) of 8)")
        check(!running("com.apple.TextEdit"), "dragging and single clicks open nothing")

        shot("window", bin)
        func others() -> [CGRect] { pid().map { windows(of: $0).filter { $0.width > 500 && $0 != self.bin } } ?? [] }
        click(tile(0))
        press(49, [])   // space
        check(until { others().count == 1 }, "space: the preview opens")
        pause(1.5)
        if let view = others().first {
            shot("preview", view)
            click(CGPoint(x: view.maxX - 130, y: view.minY + 110))
            for key: CGKeyCode in [26, 49, 28] { press(key, [], rest: 0.1) }
            press(53, [])   // esc: done writing
            check(until { records("Letter.txt").first?.item["note"] as? String == "7 8" }, "a note can be written beside it, with a space (\(records("Letter.txt").first?.item["note"] ?? "none"))")
            press(124, [])   // →
            pause(0.5)
            shot("preview-next", view)
            press(49, [])
        }
        check(until { others().isEmpty }, "space closes it")
        check(!running("com.apple.TextEdit"), "looking at a file opens no other app")
        press(3, .maskCommand)   // ⌘F
        for key: CGKeyCode in [12, 32, 31, 17, 14] { press(key, []) }   // quote
        pause(1)
        shot("search", bin)
        check(dropped(from: 0)?.texts == ["A quote"], "⌘F and a word: what was found comes first and can be dragged out")
        click(tile(0))   // after a drop, macOS sometimes leaves the other app in front, and it gets the keys
        press(53, [])   // esc, while the keyboard belongs to the tiles
        pause(1)
        shot("search-ended", bin)
        check(dropped(from: 0)?.files == ["Dear Bin"], "esc after a click on what was found: everything is there again")
        press(3, .maskCommand)
        for key: CGKeyCode in [12, 32, 31, 17, 14] { press(key, []) }
        press(53, [])   // esc in the field
        pause(1)
        shot("search-ended-in-field", bin)
        check(dropped(from: 0)?.files == ["Dear Bin"], "esc in the search field: everything is there again")
        click(tile(4), times: 2)
        var view: CGRect?
        check(until { view = pid().flatMap { windows(of: $0).first { $0.width == 600 && $0.height > 500 } }; return view != nil }, "double-click a post: its own view opens")
        pause(1.5)
        if let view {
            shot("post", view)
            func front() -> String? { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.bundleIdentifier } }
            let before = front()
            click(CGPoint(x: view.minX + 80, y: view.minY + 92))
            check(until(20) { front() != before }, "click the author's name: a browser opens (\(front() ?? "none"))")
            pause(2)
            DispatchQueue.main.sync { _ = process?.activate(); NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
            check(until { front() == before }, "the app is in front again")
            pause(1)
            let middle = CGPoint(x: view.midX, y: view.midY)
            send(.mouseMoved, middle)
            var pictures: [Data?] = []   // the first scroll ends with the pointer over the video
            for part in 1...4 {
                for _ in 0..<12 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -150, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); pause(0.03) }
                pause(1)
                pictures.append(shot("post-scrolled-\(part)", view))
            }
            check(pictures[0] != nil && pictures[1] != nil && pictures[0] != pictures[1], "its view scrolls on over a video")
        }
        press(13, .maskCommand)   // ⌘W
        check(pid().map { windows(of: $0).contains { $0.width == 600 && $0.height > 500 } } == false, "its view closes")

        click(CGPoint(x: bin.midX, y: bin.minY + 20))
        click(tile(5), times: 2)
        var filmView: CGRect?
        check(until { filmView = pid().flatMap { windows(of: $0).first { $0.width == 600 && $0.height > 500 } }; return filmView != nil }, "a post with a film opens")
        pause(2)
        if let view = filmView {
            func brightness() -> CGFloat {   // of the middle of the film
                shot("film", view).flatMap(NSBitmapImageRep.init(data:)).flatMap { $0.colorAt(x: $0.pixelsWide / 2, y: $0.pixelsHigh * 220 / Int(view.height))?.usingColorSpace(.deviceRGB)?.redComponent } ?? 0
            }
            let top = part(self.process, 5) { role, _ in role == kAXScrollAreaRole }?.minY ?? view.minY + 32   // below the buttons
            let line = top + 68 + 315 - 24, from = CGPoint(x: view.minX + 132, y: line)
            move(to: CGPoint(x: view.midX, y: view.minY + 220))
            let before = brightness()
            move(to: from)
            send(.leftMouseDown, from)
            for step in 1...20 { send(.leftMouseDragged, CGPoint(x: from.x + 10 * CGFloat(step), y: line)) }
            send(.leftMouseUp, CGPoint(x: from.x + 200, y: line))
            pause(1.5)
            let after = brightness()
            check(after > before + 0.2, "drag the film's scrubber: it goes there and stays (\(before), then \(after))")
        }
        /// Drags what is at a place in an open window into the other app.
        func dragged(from point: CGPoint) -> Receiver.Drop? {
            DispatchQueue.main.sync { receiver.last = nil }
            drag(from: point, to: target)
            _ = until(5) { DispatchQueue.main.sync { receiver.last != nil } }
            return DispatchQueue.main.sync { receiver.last }
        }
        if let view = filmView {
            let film = dragged(from: CGPoint(x: view.minX + 150, y: view.minY + 220))
            check(film?.names == ["1.mp4"] && film?.onlyCopy == true, "drag a video out of an open post: its file, as a copy (\(film?.names ?? ["nothing"]))")
            click(CGPoint(x: view.midX, y: view.minY + 20))   // the drop brought the other app to the front
        }
        press(13, .maskCommand)

        click(CGPoint(x: bin.midX, y: bin.minY + 20))
        click(tile(6), times: 2)
        var pageView: CGRect?
        check(until { pageView = pid().flatMap { windows(of: $0).first { $0.width == 820 && $0 != self.bin } }; return pageView != nil }, "double-click a saved page: it opens")
        pause(1.5)
        if let view = pageView {
            shot("page", view)
            let picture = dragged(from: CGPoint(x: view.midX - 200, y: view.minY + 250))
            check(picture?.names == ["tree.png"] && picture?.onlyCopy == true, "drag a picture out of an open page: its file, as a copy (\(picture?.names ?? ["nothing"]))")
            send(.mouseMoved, CGPoint(x: view.midX, y: view.midY))
            for _ in 0..<12 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -150, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); pause(0.03) }
            pause(1)
            shot("page-end", view)
            click(CGPoint(x: view.midX, y: view.minY + 20))
            for _ in 0..<14 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 300, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); pause(0.03) }
            pause(1)

            // Taking parts out of it, in both looks
            func button(_ name: String) -> CGPoint? { part(self.process, 5) { role, words in [kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole].contains(role) && words.contains(name) }.map { CGPoint(x: $0.midX, y: $0.midY) } }
            func cuts() -> Int { (records("A walk").first?.item["cut"] as? [Any])?.count ?? 0 }
            if let eraser = button("Remove Parts") { click(eraser) } else { check(false, "a page: a button to remove parts") }
            pause(0.7)
            let words = CGPoint(x: view.midX - 100, y: view.minY + 470)
            move(to: CGPoint(x: words.x, y: words.y - 6)); move(to: words)
            pause(0.5)
            shot("cut-hover", view)
            let frames = film("dust", CGRect(x: view.minX, y: view.minY, width: view.width, height: min(view.height, 700))) { click(words) }
            check(until(5) { cuts() == 1 }, "a page: a click takes a part out (\(cuts()))")
            check(frames > 12, "a page: it turns to dust, and the gap closes (\(frames) frames)")
            check(black < 0.05, "a page: it shows through the dust (\(black))")
            press(6, .maskCommand)   // ⌘Z
            check(until(5) { records("A walk").first?.item["cut"] == nil }, "a page: ⌘Z puts it back")
            if let original = button("Original") { click(original) } else { check(false, "a page: the site's own look") }
            pause(2)
            move(to: CGPoint(x: words.x, y: view.minY + 190)); move(to: CGPoint(x: words.x, y: view.minY + 200))
            pause(0.7)
            shot("cut-hover-original", view)
            let more = film("dust-original", CGRect(x: view.minX, y: view.minY, width: view.width, height: min(view.height, 500))) { click(CGPoint(x: words.x, y: view.minY + 200)) }
            check(until(5) { (records("A walk").first?.item["cut"] as? [[String]])?.first?.first == "7" }, "a page in its site's own look: a click takes a part out (\(records("A walk").first?.item["cut"] ?? "nothing"))")
            check(more > 8, "a page in its site's own look: dust there too (\(more) frames)")
            check(black < 0.05, "a page in its site's own look: it shows through as well (\(black))")
            shot("cut-original", view)
            if let restore = button("Restore All") { click(restore) } else { check(false, "a page: Restore All") }
            check(until(5) { records("A walk").first?.item["cut"] == nil }, "a page: Restore All puts everything back")
            press(53, [])
            if let reader = button("Reader") { click(reader) }
            pause(0.5)
            click(CGPoint(x: view.midX, y: view.minY + 20))
        }
        press(13, .maskCommand)

        click(CGPoint(x: bin.midX, y: bin.minY + 20))
        click(tile(7), times: 2)
        var photosView: CGRect?
        check(until { photosView = pid().flatMap { windows(of: $0).first { $0.width == 600 && $0.height > 500 } }; return photosView != nil }, "a post with three photos opens")
        pause(1.5)
        if let view = photosView {
            move(to: CGPoint(x: view.midX, y: view.midY))   // over the first photo, and then over each that comes there
            var pictures = [shot("photos", view)]
            for part in 1...2 {
                for _ in 0..<12 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -33, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap); pause(0.016) }
                pause(0.5)
                pictures.append(shot("photos-\(part)", view))
            }
            check(zip(pictures, pictures.dropFirst()).allSatisfy { $0 != nil && $0 != $1 }, "a post with three photos scrolls with the pointer over them")
        }
        press(13, .maskCommand)
        let left = pid().map { windows(of: $0).filter { $0.height > 300 }.count } ?? 0
        check(left == 1, "⌘W closes them again (\(left) windows)")

        let browser = Process()
        browser.executableURL = URL(filePath: CommandLine.arguments[3])
        browser.arguments = ["--user-data-dir=\(CommandLine.arguments[5])/profile", "--load-extension=\(CommandLine.arguments[4])", "--disable-extensions-except=\(CommandLine.arguments[4])",
                             "--host-resolver-rules=MAP x.com 127.0.0.1:8443", "--ignore-certificate-errors", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--test-type",   // the last one: no warning bars, which would move the page
                            
                             "--window-position=0,60", "--window-size=500,600", "--app=https://x.com/ada/status/1000"]
        browser.standardError = FileHandle.nullDevice
        try? browser.run()
        var web: CGRect?
        check(until(30) { web = windows(of: browser.processIdentifier).first { $0.width >= 400 && $0.height > 400 }; return web != nil }, "a browser opens with the extension")
        pause(4)
        if let web {
            shot("browser", web.union(bin))
            drag(from: CGPoint(x: web.maxX - 14, y: web.minY + 28 + (web.height - 28) / 2), to: CGPoint(x: bin.maxX - 60, y: bin.minY + 300)) { pause(0.5); shot("hovering", bin) }
            check(until(40) { arrived() != nil }, "drag a post from the browser: saved")
            let got = arrived(), main = got?.post["main"] as? [String: Any]
            check(got?.item["post"] as? String == "x" && main?["text"] as? String == "Cats & dogs, see https://example.com/cats", "drag a post from the browser: the post itself came along")
            check((got?.post["replies"] as? [Any])?.count == 20 && main?["likes"] as? Int == 12345 && got?.post["reposts"] as? Int == 678, "drag a post from the browser: 20 replies, likes, retweets")
        }
        browser.terminate()
        pause(1)
        click(CGPoint(x: bin.midX, y: bin.minY + 20))   // back to Bin, by its title bar

        // The new post is first now, so the others moved on by one. Colour first: the others bring another app to the front.
        let before = pid().map { windows(of: $0).count } ?? 0
        click(tile(4), times: 2)
        check(until { (pid().map { windows(of: $0).count } ?? 0) > before }, "double-click a color: it is shown")
        press(49, [])
        check(until { (pid().map { windows(of: $0).count } ?? 0) == before }, "space closes that too")
        func savedFolders() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: items.path))?.filter { FileManager.default.fileExists(atPath: items.appending(path: $0 + "/item.json").path) } ?? []) }
        let all = savedFolders()
        click(tile(4)); click(tile(2), .maskShift); shot("range", bin)
        press(51, .maskCommand)   // ⌘⌫
        check(until { savedFolders().count == all.count - 3 }, "⇧-click, then ⌘⌫: the three from one to the other are deleted (\(all.count), then \(savedFolders().count))")
        folders()
        click(tile(3), times: 2)
        check(until { others().count == 1 } && !running("com.apple.TextEdit"), "double-click a file: it is shown in Bin")
        press(31, .maskCommand)   // ⌘O
        check(until(30) { running("com.apple.TextEdit") }, "⌘O: TextEdit opens it")
        check(pid().map { kill($0, 0) == 0 } == true, "Bin is still running")
        finish()
    }
}
