import AppKit
import AVKit
import SwiftUI
// Trial only: which way of showing a video lets its scrubber be dragged.
var players: [String: AVPlayer] = [:], views: [String: AVPlayerView] = [:]
var seeks: [String] = []
final class Exact: AVPlayer {
    override func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime, completionHandler: @escaping (Bool) -> Void) {
        super.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: completionHandler) }
}
final class ExactItem: AVPlayerItem {
    override func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime, completionHandler: ((Bool) -> Void)? = nil) {
        seeks.append("item \(time.seconds) -\(toleranceBefore.seconds) +\(toleranceAfter.seconds)")
        super.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: completionHandler) }
}
func playerView(_ file: URL, _ name: String, _ changed: Bool) -> AVPlayerView {
    let v = AVPlayerView(); let p: AVPlayer = name == "exact player" ? Exact(url: file) : name == "exact item" ? AVPlayer(playerItem: ExactItem(url: file)) : AVPlayer(url: file); v.player = p; v.controlsStyle = .inline
    if changed { v.allowsPictureInPicturePlayback = true; p.allowsExternalPlayback = false }
    players[name] = p; views[name] = v; return v
}
struct Rep: NSViewRepresentable { let file: URL, name: String, changed: Bool
    func makeNSView(context: Context) -> AVPlayerView { playerView(file, name, changed) }
    func updateNSView(_ v: AVPlayerView, context: Context) {} }
struct Page: View { let file: URL, name: String, changed: Bool, clip: Bool, scroll: Bool
    var body: some View {
        let v = Rep(file: file, name: name, changed: changed).aspectRatio(16 / 9, contentMode: .fit).frame(maxHeight: 560)
        let shown = VStack { Text("Title"); if clip { v.clipShape(RoundedRectangle(cornerRadius: 10)) } else { v }; ForEach(0..<20, id: \.self) { Text("Reply \($0)") } }.padding(20)
        if scroll { ScrollView { shown } } else { shown }
    } }
@main enum Scrub {
    static func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
    static func send(_ t: CGEventType, _ p: CGPoint) { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!; e.setIntegerValueField(.mouseEventClickState, value: 1); e.post(tap: .cghidEventTap); pause(0.03) }
    static func film(_ file: URL) {
        let w = try! AVAssetWriter(outputURL: file, fileType: .mp4), i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360]), a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil)
        w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
        for n in 0..<390 { var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &b); CVPixelBufferLockBaseAddress(b!, []); memset(CVPixelBufferGetBaseAddress(b!), Int32(40 + n / 2), CVPixelBufferGetDataSize(b!)); CVPixelBufferUnlockBaseAddress(b!, [])
            while !i.isReadyForMoreMediaData { pause(0.01) }; a.append(b!, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 15)) }
        i.markAsFinished(); let d = DispatchSemaphore(value: 0); w.finishWriting { d.signal() }; d.wait()
    }
    static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        Thread.detachNewThread { run() }; app.run()
    }
    static func run() {
        let folder = CommandLine.arguments[1], file = URL(filePath: CommandLine.arguments[2])
        for (name, changed, clip, scroll, plain) in [("normal", true, true, true, false), ("exact player", true, true, true, false), ("exact item", true, true, true, false)] {
            var window: NSWindow!, box = CGRect.zero
            DispatchQueue.main.sync {
                window = NSWindow(contentRect: CGRect(x: 200, y: 100, width: 600, height: 600), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false); window.isReleasedWhenClosed = false
                window.contentView = plain ? playerView(file, name, changed) : NSHostingView(rootView: Page(file: file, name: name, changed: changed, clip: clip, scroll: scroll))
                window.makeKeyAndOrderFront(nil); NSApp.activate()
            }
            pause(2.5)
            DispatchQueue.main.sync { let v = views[name]!; let r = window.convertToScreen(v.convert(v.bounds, to: nil)); box = CGRect(x: r.minX, y: NSScreen.screens[0].frame.height - r.maxY, width: r.width, height: r.height) }
            func now() -> Double { players[name]!.currentTime().seconds }
            send(.mouseMoved, CGPoint(x: box.midX, y: box.midY)); send(.mouseMoved, CGPoint(x: box.midX + 5, y: box.midY)); pause(0.8)
            let y = box.maxY - 24, from = CGPoint(x: box.minX + 112, y: y)
            DispatchQueue.main.sync { let v = views[name]!; let p = window.convertPoint(fromScreen: NSPoint(x: box.minX + 200, y: NSScreen.screens[0].frame.height - y)); var h = window.contentView!.superview!.hitTest(p); var chain: [String] = []; while let x = h { chain.append(x.className); h = x.superview }; print("\(name): box \(box) under the scrubber: \(chain.prefix(9).joined(separator: " < "))"); _ = v }
            send(.mouseMoved, from); pause(0.2); send(.leftMouseDown, from)
            for s in 1...20 { send(.leftMouseDragged, CGPoint(x: from.x + 7 * CGFloat(s), y: y)) }
            pause(0.3); let during = now(); send(.leftMouseUp, CGPoint(x: from.x + 140, y: y)); pause(0.6)
            let dragged = now()
            let click = CGPoint(x: box.minX + 350, y: y); send(.mouseMoved, click); send(.leftMouseDown, click); send(.leftMouseUp, click); pause(0.6)
            print("RESULT \(name): during \(during), after the drag \(dragged), after a click further on \(now()); seeks \(seeks.count) \(seeks.suffix(3))")
            let c = Process(); c.executableURL = URL(filePath: "/usr/sbin/screencapture"); c.arguments = ["-x", "-t", "jpg", "-R\(Int(box.minX)),\(Int(box.minY)),\(Int(box.width)),\(Int(box.height))", folder + "/s.jpg"]; try? c.run(); c.waitUntilExit()
            if let d = try? Data(contentsOf: URL(filePath: folder + "/s.jpg")) { print("SHOT \(name)\n\(d.base64EncodedString(options: .lineLength76Characters))\nENDSHOT") }
            fflush(stdout)
            DispatchQueue.main.sync { players[name]!.pause(); window.close() }; pause(0.5)
        }
        print("TRIAL done"); fflush(stdout); exit(1)
    }
}
