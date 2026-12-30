import Foundation

/// Downloads a post's photos and videos. Only the files themselves, without cookies: never a page of X or Reddit.
final class PostSaver {
    private let downloads: Downloads
    init(_ downloads: Downloads) { self.downloads = downloads }

    /// Puts everything it can get, and post.json, in `folder`. What can't be downloaded has no file name; saving again tries only that.
    /// `progress` fills up meanwhile. Not for the main thread.
    func save(_ post: Post, in folder: URL, progress: Progress = Progress(), allowance: Allowance = Allowance()) throws -> Post {
        var post = post
        let entries = [post.main] + (post.quote.map { [$0] } ?? []) + post.replies
        var wanted: [(url: String, kind: Post.Media.Kind)] = []
        for one in entries.flatMap({ $0.media.filter { $0.file == nil }.map { ($0.url, $0.kind) } })
            + entries.compactMap({ $0.author.file == nil ? $0.author.picture.map { ($0, .photo) } : nil })
        where !wanted.contains(where: { $0.url == one.0 }) { wanted.append(one) }

        let round = entries.contains { $0.author.file != nil || $0.media.contains { $0.file != nil || $0.problem != nil } } ? "\(UUID().uuidString.prefix(4))-" : ""
        var got: [String: Post.Media] = [:]
        let lock = NSLock(), all = DispatchGroup(), terms = Downloads.Terms(allowance: allowance)
        allowance.expect(photos: wanted.filter { $0.kind == .photo }.count)
        progress.totalUnitCount = max(1, wanted.reduce(0) { $0 + ($1.kind == .video ? 20 : 1) })
        for (index, one) in wanted.enumerated() {
            all.enter()
            let part = Progress(totalUnitCount: 1000)
            progress.addChild(part, withPendingUnitCount: one.kind == .video ? 20 : 1)
            Task.detached { [self] in
                let media = await downloads.patiently(one.url, one.kind, as: "\(round)\(index + 1)", in: folder, part, terms)
                part.completedUnitCount = part.totalUnitCount
                lock.withLock { got[one.url] = media }
                all.leave()
            }
        }
        all.wait()
        if allowance.isDeclined { throw Allowance.Declined() }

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
        try JSONEncoder().encode(post).write(to: folder.appending(path: Post.fileName))
        return post
    }
}
