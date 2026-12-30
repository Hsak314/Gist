import AVKit
import SwiftUI

/// The special view of a saved post. Everything in it comes from the saved copy, so it needs no network.
final class PostWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void

    private let folder: URL
    private let complete: (@escaping (Post?) -> Void) -> Progress

    init(_ post: Post, folder: URL, complete: @escaping (@escaping (Post?) -> Void) -> Progress, onClose: @escaping () -> Void) {
        self.folder = folder
        self.complete = complete
        self.onClose = onClose
        let window = PostWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = post.site == .x ? "Post on X" : post.place ?? "Post on Reddit"
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: 380, height: 300)
        window.setContentSize(CGSize(width: 600, height: 760))
        window.center()
        super.init(window: window)
        window.delegate = self
        show(post)
    }

    private func show(_ post: Post, trying: Progress? = nil) {
        let retry = Retry(running: trying) { [weak self] in
            guard let self else { return }
            show(post, trying: complete { [weak self] done in self?.show(done ?? post) })
        }
        let view = PostView(post: post, folder: folder, retry: retry)
        if let host = window?.contentView as? NSHostingView<PostView> { host.rootView = view } else if !closed { window?.contentView = NSHostingView(rootView: view) }
    }
    private var closed = false

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        closed = true
        window?.contentView = nil   // stops its videos
        onClose()
    }
}

/// The parts of a video player keep the scrolling over them for themselves, so a post would be stuck at its first video.
final class PostWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, let content = contentView, let parent = content.superview {
            var view = content.hitTest(parent.convert(event.locationInWindow, from: nil))
            while let part = view, !(part is AVPlayerView) { view = part.superview }
            if let scroller = view?.enclosingScrollView { return scroller.scrollWheel(with: event) }
        }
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

/// Downloading again what is missing.
struct Retry {
    var running: Progress?
    var start: () -> Void = {}
}

struct PostView: View {
    let post: Post
    let folder: URL
    var retry = Retry()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let place = post.place { Opens(Post.reddit(place)) { Text(place).fontWeight(.semibold).foregroundStyle(.tint) } }
                EntryView(entry: post.main, site: post.site, title: post.title, page: post.url, folder: folder, isMain: true, retry: retry)
                if let quote = post.quote {
                    EntryView(entry: quote, site: post.site, page: quote.url, folder: folder, isQuote: true, retry: retry).padding(12)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                        .contentShape(Rectangle())   // the whole box opens it, except for what does something else
                        .onTapGesture { if let url = quote.url.flatMap(URL.init) { NSWorkspace.shared.open(url) } }
                        .pointerStyle(quote.url == nil ? .default : .link)
                }
                HStack(spacing: 18) {
                    Counts(site: post.site, likes: post.main.likes, reposts: post.reposts, replies: post.replyCount, views: post.main.views)
                    Spacer()
                    if let url = URL(string: post.url) { Button("Open Original") { NSWorkspace.shared.open(url) } }
                }
                Divider()
                ForEach(Array(post.replies.enumerated()), id: \.offset) { _, reply in
                    EntryView(entry: reply, site: post.site, page: reply.url, folder: folder, hasCounts: true, retry: retry)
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
}

/// Something that opens a page in the browser when it's clicked.
private struct Opens<Label: View>: View {
    let url: URL?
    @ViewBuilder let label: Label
    init(_ url: URL?, @ViewBuilder label: () -> Label) { self.url = url; self.label = label() }

    var body: some View {
        if let url {
            Button { NSWorkspace.shared.open(url) } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.plain).pointerStyle(.link).help(url.absoluteString)
        } else { label }
    }
}

private struct Counts: View {
    let site: Post.Site
    let likes: Int?, reposts: Int?, replies: Int?, views: Int?

    var body: some View {
        count(likes, site == .x ? "heart" : "arrow.up", site == .x ? "likes" : "upvotes")
        count(reposts, "arrow.2.squarepath", "retweets")
        count(replies, "bubble", site == .x ? "replies" : "comments")
        count(views, "chart.bar", "views")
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
    let site: Post.Site
    var title: String?
    var page: String?
    let folder: URL
    var isMain = false
    var isQuote = false
    var hasCounts = false   // the main post's are under everything
    let retry: Retry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Opens(entry.author.page) {
                    HStack(spacing: 8) {
                        face
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.author.name).fontWeight(.semibold)
                            if !entry.author.handle.isEmpty { Text(entry.author.handle).font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                }
                Spacer()
                if let created = entry.created {
                    Opens(page.flatMap(URL.init)) {
                        Text(Date(timeIntervalSince1970: created / 1000).formatted(date: .abbreviated, time: isMain ? .shortened : .omitted))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if let title { Text(title).font(.title2.bold()).textSelection(.enabled) }
            if !entry.shownText.isEmpty {
                let text = Text(AttributedString(Post.linked(entry.shownText, site))).font(isMain ? .title3 : .body)
                if isQuote { text } else { text.textSelection(.enabled) }   // selectable text would keep the click that opens the quoted post
            }
            ForEach(Array(entry.media.enumerated()), id: \.offset) { _, media in MediaView(media: media, folder: folder, retry: retry) }
            if hasCounts {
                HStack(spacing: 14) { Counts(site: site, likes: entry.likes, reposts: entry.reposts, replies: entry.replyCount, views: entry.views) }.font(.callout)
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
}

private struct MediaView: View {
    let media: Post.Media
    let folder: URL
    let retry: Retry

    var body: some View {
        Group {
            if let file = media.file.map({ folder.appending(path: $0) }), FileManager.default.fileExists(atPath: file.path) {
                if media.kind == .video {
                    Player(file: file).aspectRatio((media.width ?? 16) / max(media.height ?? 9, 1), contentMode: .fit)
                } else if let image = NSImage(contentsOf: file) {
                    Photo(image: image, file: file).aspectRatio(max(image.size.width, 1) / max(image.size.height, 1), contentMode: .fit)
                }
            } else {
                VStack(spacing: 6) {
                    Label("This \(media.kind == .video ? "video" : "photo") couldn’t be downloaded.", systemImage: "exclamationmark.triangle")
                    if let problem = media.problem, !problem.isEmpty { Text(problem).font(.callout).multilineTextAlignment(.center).textSelection(.enabled) }
                    if let running = retry.running { ProgressView(running).labelsHidden().frame(maxWidth: 240) } else { Button("Try Again", action: retry.start) }
                }
                .foregroundStyle(.secondary).padding(12).frame(maxWidth: .infinity).background(.quaternary)
            }
        }
        .frame(maxHeight: 560)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private final class FileImage: NSImageView, HoldsFile {
    let file: URL
    var dragPicture: NSImage? { image }
    init(_ file: URL) {
        self.file = file
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// An image view of AppKit's, because it plays animated pictures.
private struct Photo: NSViewRepresentable {
    let image: NSImage, file: URL
    func makeNSView(context: Context) -> NSImageView {
        let view = FileImage(file)
        view.image = image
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

private struct Player: NSViewRepresentable {
    let file: URL
    func makeNSView(context: Context) -> AVPlayerView {
        AVPlayerView.saved(file)
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player?.pause(); view.player = nil }
}
