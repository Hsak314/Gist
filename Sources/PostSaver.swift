import Foundation

/// Downloads a post's photos and videos. Only the files themselves, without cookies: never a page of X or Reddit.
final class PostSaver {
    private let downloads: Downloads
    init(_ downloads: Downloads) { self.downloads = downloads }

    /// Puts everything it can get, and post.json, in `folder`. What can't be downloaded has no file name; saving again tries only that.
    /// `progress` fills up meanwhile, and `partly` gets what is there so far, now and then. Not for the main thread.
    func save(_ post: Post, in folder: URL, progress: Progress = Progress(), allowance: Allowance = Allowance(), partly: ((Post) -> Void)? = nil) throws -> Post {
        var post = post
        let entries = post.entries
        var wanted: [(url: String, kind: Post.Media.Kind)] = []
        for one in entries.flatMap({ $0.media.filter { $0.file == nil }.map { ($0.url, $0.kind) } })
            + entries.compactMap({ $0.author.file == nil ? $0.author.picture.map { ($0, .photo) } : nil })
        where !wanted.contains(where: { $0.url == one.0 }) { wanted.append(one) }

        let round = entries.contains { $0.author.file != nil || $0.media.contains { $0.file != nil || $0.problem != nil } } ? "\(UUID().uuidString.prefix(4))-" : ""
        var got: [String: Post.Media] = [:]
        let lock = NSLock(), all = DispatchGroup(), terms = Downloads.Terms(allowance: allowance)
        allowance.expect(photos: wanted.filter { $0.kind == .photo }.count)
        let dressing = Progress(totalUnitCount: 1), looks: Int64 = post.original == nil ? 0 : 5
        progress.totalUnitCount = max(1, wanted.reduce(0) { $0 + ($1.kind == .video ? 20 : 1) } + looks)
        if looks > 0 { progress.addChild(dressing, withPendingUnitCount: looks) }
        let bare = post
        var tells = false, isOver = false   // tells: soon
        for (index, one) in wanted.enumerated() {
            all.enter()
            let part = Progress(totalUnitCount: 1000)
            progress.addChild(part, withPendingUnitCount: one.kind == .video ? 20 : 1)
            Task.detached { [self] in
                let media = await downloads.patiently(one.url, one.kind, as: "\(round)\(index + 1)", in: folder, part, terms)
                part.completedUnitCount = part.totalUnitCount
                let isFirst = lock.withLock { () -> Bool in
                    got[one.url] = media
                    defer { tells = true }
                    return !tells
                }
                if let partly, isFirst {   // with what comes right after it
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
                        lock.withLock {   // never after all of it
                            tells = false
                            if !isOver { partly(Self.filled(bare, got)) }
                        }
                    }
                }
                all.leave()
            }
        }
        all.wait()
        lock.withLock { isOver = true }
        if var look = post.original {
            // Its pictures are there already, larger than the page showed them.
            let here = Dictionary(got.compactMap { url, media in URL(string: url).flatMap { link in media.file.map { (Self.picture(link), $0) } } }, uniquingKeysWith: { first, _ in first })
            try FileManager.default.createDirectory(at: folder.appending(path: Original.folder), withIntermediateDirectories: true)
            let dressed = DispatchSemaphore(value: 0), count = Count(), old = look, page = post.url, title = post.headline
            let open = Downloads.Terms(allowance: allowance, page: URL(string: page), onlyPublic: true)
            var html = ""
            Task.detached { [downloads] in
                html = await old.dressed(title: title, at: page, file: { url in
                    if let file = here[Self.picture(url)] { return file }
                    return await downloads.part(url, as: "\(Original.folder)/\(String(format: "%03d", count.next()))", in: folder, open)
                }, text: { url in try? await downloads.text(url, open) })
                dressed.signal()
            }
            dressed.wait()
            dressing.completedUnitCount = 1
            look.html = html
            try Data(look.html.utf8).write(to: folder.appending(path: Original.fileName))
            post.originalWidth = look.width
            post.original = nil
        }
        try allowance.settle()

        post = Self.filled(post, got)
        try JSONEncoder().encode(post).write(to: folder.appending(path: Post.fileName))
        return post
    }
    /// With the files that were downloaded.
    private static func filled(_ post: Post, _ got: [String: Post.Media]) -> Post {
        var post = post
        func fill(_ entry: inout Post.Entry) {
            entry.media = entry.media.map { old in
                guard old.file == nil, var new = got[old.url] else { return old }
                new.still = old.still
                return new
            }
            entry.author.file = entry.author.file ?? entry.author.picture.flatMap { got[$0]?.file }
        }
        fill(&post.main)
        if var quote = post.quote { fill(&quote); post.quote = quote }
        for index in post.replies.indices { fill(&post.replies[index]) }
        return post
    }
    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var last = 0
        func next() -> Int { lock.withLock { last += 1; return last } }
    }
    /// The same picture in any size: X's addresses differ only in what comes after its name.
    private static func picture(_ url: URL) -> String {
        url.host() == "pbs.twimg.com" && url.path.hasPrefix("/media/") ? url.deletingPathExtension().path : url.absoluteString
    }
}
