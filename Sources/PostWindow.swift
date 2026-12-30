import AVKit
import SwiftUI

/// The special view of a saved post. Everything in it comes from the saved copy, so it needs no network.
final class PostWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void

    init(_ post: Post, folder: URL, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let window = PostWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = post.site == .x ? "Post on X" : post.place ?? "Post on Reddit"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PostView(post: post, folder: folder))
        window.contentMinSize = CGSize(width: 380, height: 300)
        window.setContentSize(CGSize(width: 600, height: 760))
        window.center()
        super.init(window: window)
        window.delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil   // stops its videos
        onClose()
    }
}

/// The parts of a video player keep the scrolling over them for themselves, so a post would be stuck at its first video.
private final class PostWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let content = contentView, let parent = content.superview {
            var view = content.hitTest(parent.convert(event.locationInWindow, from: nil))
            while let part = view, !(part is AVPlayerView) { view = part.superview }
            var chain: [String] = [], up = content.hitTest(parent.convert(event.locationInWindow, from: nil))
            while let part = up { chain.append(String(describing: type(of: part))); up = part.superview }
            let line = "at \(event.locationInWindow) delta \(event.scrollingDeltaY) scroller \(String(describing: view?.enclosingScrollView.map { type(of: $0) })) chain \(chain.joined(separator: " < "))\n"
            if let h = FileHandle(forWritingAtPath: "/tmp/gist-scroll.txt") { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() } else { try? line.write(toFile: "/tmp/gist-scroll.txt", atomically: false, encoding: .utf8) }
            if let scroller = view?.enclosingScrollView { return scroller.scrollWheel(with: event) }
        }
        super.sendEvent(event)
    }
}

struct PostView: View {
    let post: Post
    let folder: URL

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                EntryView(entry: post.main, title: post.title, folder: folder, isMain: true)
                if let quote = post.quote {
                    EntryView(entry: quote, folder: folder).padding(12)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                }
                HStack(spacing: 18) {
                    count(post.main.likes, post.site == .x ? "heart" : "arrow.up", post.site == .x ? "likes" : "upvotes")
                    count(post.reposts, "arrow.2.squarepath", "retweets")
                    count(post.replyCount, "bubble", post.site == .x ? "replies" : "comments")
                    Spacer()
                    if let url = URL(string: post.url) { Button("Open Original") { NSWorkspace.shared.open(url) } }
                }
                Divider()
                ForEach(Array(post.replies.enumerated()), id: \.offset) { _, reply in
                    EntryView(entry: reply, folder: folder, likes: post.site == .x ? "heart" : "arrow.up")
                    Divider()
                }
                if post.replies.isEmpty {
                    Text(post.site == .x ? "No replies were saved." : "No comments were saved.").foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func count(_ number: Int?, _ symbol: String, _ what: String) -> some View {
        if let number {
            Label(number.formatted(.number.notation(.compactName)), systemImage: symbol)
                .foregroundStyle(.secondary).help("\(number.formatted()) \(what)").accessibilityLabel("\(number) \(what)")
        }
    }
}

/// The post itself, the one it quotes, or a reply.
private struct EntryView: View {
    let entry: Post.Entry
    var title: String?
    let folder: URL
    var isMain = false
    var likes: String?   // its symbol, where the number isn't shown elsewhere

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                face
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.author.name).fontWeight(.semibold)
                    if !entry.author.handle.isEmpty { Text(entry.author.handle).font(.callout).foregroundStyle(.secondary) }
                }
                Spacer()
                if let created = entry.created {
                    Text(Date(timeIntervalSince1970: created / 1000).formatted(date: .abbreviated, time: isMain ? .shortened : .omitted))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let title { Text(title).font(.title2.bold()).textSelection(.enabled) }
            if !entry.text.isEmpty { Text(Self.linked(entry.text)).font(isMain ? .title3 : .body).textSelection(.enabled) }
            ForEach(Array(entry.media.enumerated()), id: \.offset) { _, media in MediaView(media: media, folder: folder) }
            if let likes, let number = entry.likes {
                Label(number.formatted(.number.notation(.compactName)), systemImage: likes).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var face: some View {
        let side: CGFloat = isMain ? 40 : 28
        if let file = entry.author.file, let image = NSImage(contentsOf: folder.appending(path: file)) {
            Image(nsImage: image).resizable().scaledToFill().frame(width: side, height: side).clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary).frame(width: side, height: side)
        }
    }

    private static func linked(_ text: String) -> AttributedString {
        let string = NSMutableAttributedString(string: text)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for match in detector?.matches(in: text, range: NSRange(location: 0, length: string.length)) ?? [] {
            if let url = match.url { string.addAttribute(.link, value: url, range: match.range) }
        }
        return AttributedString(string)
    }
}

private struct MediaView: View {
    let media: Post.Media
    let folder: URL

    var body: some View {
        Group {
            if let file = media.file.map({ folder.appending(path: $0) }), FileManager.default.fileExists(atPath: file.path) {
                if media.kind == .video {
                    Player(file: file).aspectRatio((media.width ?? 16) / max(media.height ?? 9, 1), contentMode: .fit)
                } else if let image = NSImage(contentsOf: file) {
                    Photo(image: image).aspectRatio(max(image.size.width, 1) / max(image.size.height, 1), contentMode: .fit)
                }
            } else {
                Label("This \(media.kind == .video ? "video" : "photo") couldn’t be downloaded.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity).background(.quaternary)
            }
        }
        .frame(maxHeight: 560)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// An image view of AppKit's, because it plays animated pictures.
private struct Photo: NSViewRepresentable {
    let image: NSImage
    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView(image: image)
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            view.setContentCompressionResistancePriority(.init(1), for: axis)
            view.setContentHuggingPriority(.init(1), for: axis)
        }
        return view
    }
    func updateNSView(_ view: NSImageView, context: Context) {}
}

private struct Player: NSViewRepresentable {
    let file: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = AVPlayer(url: file)
        view.controlsStyle = .inline
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player?.pause(); view.player = nil }
}
