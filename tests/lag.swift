import AppKit
// Trial only: how closely a drag from the browser follows the pointer.
final class Spot: NSView {
    var seen = CGPoint.zero, calls = 0
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { print("  entered; types \(s.draggingPasteboard.types?.map(\.rawValue) ?? [])  image \(s.draggedImage?.size ?? .zero)"); return .copy }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { calls += 1; seen = window!.convertPoint(toScreen: s.draggingLocation); return .copy }
}
@main enum Lag {
    static func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
    static func send(_ t: CGEventType, _ p: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap) }
    static func list() -> [[String: Any]] { CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] }
    static func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! NSDictionary)! }
    static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let spot = Spot(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let top = NSScreen.screens[0].frame.height
        let window = NSWindow(contentRect: CGRect(x: 600, y: top - 400, width: 300, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .systemGreen; spot.registerForDraggedTypes([.URL, .string]); window.contentView = spot; window.level = .floating; window.orderFrontRegardless()
        Thread.detachNewThread { run(spot, top) }
        app.run()
    }
    static func run(_ spot: Spot, _ top: CGFloat) {
        let a = CommandLine.arguments, browser = Process()
        browser.executableURL = URL(filePath: a[1])
        browser.arguments = ["--user-data-dir=\(a[3])/profile", "--load-extension=\(a[2])", "--disable-extensions-except=\(a[2])", "--host-resolver-rules=MAP x.com 127.0.0.1:8443", "--ignore-certificate-errors", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--test-type", "--window-position=0,60", "--window-size=500,600", "--app=https://x.com/ada/status/1000"]
        browser.standardError = FileHandle.nullDevice
        try! browser.run(); pause(8)
        func find() -> CGRect? { list().filter { ($0[kCGWindowOwnerPID as String] as? pid_t == browser.processIdentifier || ($0[kCGWindowOwnerName as String] as? String ?? "").contains("Helium")) && $0[kCGWindowLayer as String] as? Int == 0 && rect($0).width >= 400 }.map(rect).first }
        for _ in 0..<40 where find() == nil { pause(1) }
        pause(4)
        guard let web = find() else { print("no browser; running \(browser.isRunning)"); for w in list() { print(w[kCGWindowOwnerName as String] ?? "", w[kCGWindowLayer as String] ?? "", rect(w)) }; exit(1) }
        func shot(_ n: String) { let p = Process(); p.executableURL = URL(filePath: "/bin/sh"); p.arguments = ["-c", "screencapture -x \(a[3])/s.png; sips -Z 900 -s format jpeg \(a[3])/s.png --out \(a[3])/s.jpg >/dev/null; echo SHOT \(n); base64 -i \(a[3])/s.jpg; echo ENDSHOT"]; try? p.run(); p.waitUntilExit() }
        NSWorkspace.shared.runningApplications.first { $0.processIdentifier == browser.processIdentifier }?.activate()
        let calm = CGPoint(x: web.midX, y: web.midY); send(.mouseMoved, calm); send(.leftMouseDown, calm); send(.leftMouseUp, calm); pause(1); shot("start")
        print("screen", NSScreen.screens[0].frame, "web", web)
        let inner = web.minY + 28, height = web.height - 28
        for (name, y) in [("Gist's handle", 0.5), ("a plain handle", 0.12)] {
            let start = CGPoint(x: web.maxX - 27, y: inner + height * y)
            for (place, middle) in [("the browser", CGPoint(x: 250, y: 360)), ("another app", CGPoint(x: 750, y: 250)), ("the desktop", CGPoint(x: 750, y: 600))] {
                send(.mouseMoved, start); pause(0.4)
                let before = Set(list().compactMap { $0[kCGWindowNumber as String] as? Int })
                send(.leftMouseDown, start); pause(0.15)
                for s in 1...30 { let p = CGFloat(s) / 30; send(.leftMouseDragged, CGPoint(x: start.x + (middle.x + 80 - start.x) * p, y: start.y + (middle.y - start.y) * p)); pause(0.016) }
                pause(0.5)
                print("\(name) over \(place)")
                if place != "the desktop" { shot("\(name.prefix(1))-\(place.suffix(3))") }
                let new = list().filter { !before.contains($0[kCGWindowNumber as String] as? Int ?? 0) }
                for w in new { print("  new window: \(w[kCGWindowOwnerName as String] ?? "") layer \(w[kCGWindowLayer as String] ?? "") \(rect(w))") }
                let id = new.last?[kCGWindowNumber as String] as? Int
                let offset: CGPoint? = new.last.map { let r = rect($0); return CGPoint(x: r.minX - middle.x - 80, y: r.minY - middle.y) }
                spot.calls = 0
                var picture: [Double] = [], receiver: [Double] = []
                if place == "another app" || place == "the desktop" { let s = Process(); s.executableURL = URL(filePath: "/usr/bin/sample"); s.arguments = ["\(browser.processIdentifier)", "2", "-file", "\(a[3])/s.txt"]; s.standardOutput = FileHandle.nullDevice; s.standardError = FileHandle.nullDevice; try? s.run() }
                let began = Date(); var n = 0
                while Date().timeIntervalSince(began) < 4 {
                    let t = Date().timeIntervalSince(began) * 3
                    let at = CGPoint(x: middle.x + 80 * cos(t), y: middle.y + 80 * sin(t))
                    send(.leftMouseDragged, at); n += 1; pause(0.012)
                    if n % 8 == 0, let id, let offset, let w = (CGWindowListCreateDescriptionFromArray([UnsafeRawPointer(bitPattern: id)] as CFArray) as? [[String: Any]])?.first ?? list().first(where: { $0[kCGWindowNumber as String] as? Int == id }) {
                        let r = rect(w); picture.append(hypot(r.minX - offset.x - at.x, r.minY - offset.y - at.y))
                    }
                    if place == "another app" { receiver.append(hypot(spot.seen.x - at.x, top - spot.seen.y - at.y)) }
                }
                func say(_ v: [Double]) -> String { let s = v.sorted(); return s.isEmpty ? "-" : "middle \(Int(s[s.count / 2])) worst \(Int(s.last!)) (\(s.count))" }
                print("  moves \(n)  picture behind, points: \(say(picture))   app told: \(spot.calls) times, behind: \(say(receiver))")
                let end = CGPoint(x: middle.x, y: middle.y); let let0 = Date(); send(.leftMouseUp, end)
                send(.mouseMoved, CGPoint(x: end.x + 1, y: end.y))
                pause(1.5); _ = let0
                let ps = Process(); ps.executableURL = URL(filePath: "/bin/sh"); ps.arguments = ["-c", "ps -Aro %cpu,comm | head -6; [ -f \(a[3])/s.txt ] && sed -n '/Sort by top/,/Binary Images/p' \(a[3])/s.txt | head -14; rm -f \(a[3])/s.txt"]; try? ps.run(); ps.waitUntilExit()
                fflush(stdout)
            }
        }
        browser.terminate(); print("TRIAL done"); fflush(stdout); exit(1)
    }
}
