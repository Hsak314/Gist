import AppKit
import AVKit

/// A picture or video in an open page or post, which can be dragged into any other app as its file.
protocol HoldsFile: NSView {
    var file: URL { get }
    var dragPicture: NSImage? { get }
}

/// Offers a copy, never the saved file itself: Finder would move it out of the library.
final class FileDrag: NSObject, NSDraggingSource {
    static let shared = FileDrag()
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    /// The file under the pointer, where dragging doesn't mean something else, as on a player's controls.
    static func file(at point: NSPoint, in content: NSView) -> (view: NSView, file: URL, picture: NSImage?)? {
        var view = content.superview.flatMap { content.hitTest($0.convert(point, from: nil)) }
        while let part = view {
            if let holder = part as? HoldsFile { return (part, holder.file, holder.dragPicture) }
            if let player = part as? AVPlayerView {
                guard let file = (player.player?.currentItem?.asset as? AVURLAsset)?.url else { return nil }
                let place = player.convert(point, from: nil), up = player.isFlipped ? player.bounds.height - place.y : place.y
                return up > min(70, player.bounds.height / 2) ? (player, file, nil) : nil
            }
            view = part.superview
        }
        return nil
    }

    static func begin(_ found: (view: NSView, file: URL, picture: NSImage?), with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: found.file as NSURL), picture = found.picture ?? NSWorkspace.shared.icon(forFile: found.file.path)
        let scale = min(1, 220 / max(picture.size.width, picture.size.height, 1)), size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        let at = found.view.convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), contents: picture)
        found.view.beginDraggingSession(with: [item], event: event, source: shared)
    }
}
