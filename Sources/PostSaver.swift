import AVFoundation
import UniformTypeIdentifiers

/// Downloads a post's photos and videos. Only the files themselves, without cookies: never a page of X or Reddit.
final class PostSaver {
    private struct Refused: LocalizedError {
        var why: String, forGood = false
        var errorDescription: String? { why }
    }
    private let session: URLSession

    init(_ configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        configuration.httpAdditionalHeaders = ["User-Agent": Self.browser]
        session = URLSession(configuration: configuration)
    }
    /// Redgifs ties its files to the browser that asked for them.
    private static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15"

    /// Puts everything it can get, and post.json, in `folder`. What can't be downloaded has no file name; saving again tries only that.
    /// `progress` fills up meanwhile. Not for the main thread.
    func save(_ post: Post, in folder: URL, progress: Progress = Progress()) throws -> Post {
        var post = post
        let entries = [post.main] + (post.quote.map { [$0] } ?? []) + post.replies
        var wanted: [(url: String, kind: Post.Media.Kind)] = []
        for one in entries.flatMap({ $0.media.filter { $0.file == nil }.map { ($0.url, $0.kind) } })
            + entries.compactMap({ $0.author.file == nil ? $0.author.picture.map { ($0, .photo) } : nil })
        where !wanted.contains(where: { $0.url == one.0 }) { wanted.append(one) }

        let round = entries.contains { $0.author.file != nil || $0.media.contains { $0.file != nil || $0.problem != nil } } ? "\(UUID().uuidString.prefix(4))-" : ""
        var got: [String: Post.Media] = [:]
        let lock = NSLock(), all = DispatchGroup()
        progress.totalUnitCount = max(1, wanted.reduce(0) { $0 + ($1.kind == .video ? 20 : 1) })
        for (index, one) in wanted.enumerated() {
            all.enter()
            let part = Progress(totalUnitCount: 1000)
            progress.addChild(part, withPendingUnitCount: one.kind == .video ? 20 : 1)
            Task.detached { [self] in
                let media = await patiently(one.url, one.kind, as: "\(round)\(index + 1)", in: folder, part)
                part.completedUnitCount = part.totalUnitCount
                lock.withLock { got[one.url] = media }
                all.leave()
            }
        }
        all.wait()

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

    /// Three tries, unless it's gone for good. Never fails: says why instead.
    private func patiently(_ address: String, _ kind: Post.Media.Kind, as name: String, in folder: URL, _ progress: Progress) async -> Post.Media {
        var why = ""
        for wait in [0, 1, 4] {
            try? await Task.sleep(for: .seconds(wait))
            do {
                guard let page = URL(string: address) else { throw Refused(why: "Not an address", forGood: true) }
                if page.host() == "video.twimg.com", page.pathExtension.isEmpty {   // the extension saw the video but none of its files
                    throw Refused(why: "The browser hadn’t loaded it yet. Play it there for a moment, then drag the post again.", forGood: true)
                }
                // Each try asks Redgifs for a new pass: a pass is tied to the network address that asked for it, and a Mac can have two.
                let sources = page.host() == "www.redgifs.com" ? try await redgifs(page.lastPathComponent) : [page]
                for (index, source) in sources.enumerated() {
                    do { return try await download(source, for: address, kind, as: name, in: folder, progress) }
                    catch where index < sources.count - 1 { why = error.localizedDescription }
                }
            } catch {
                why = error.localizedDescription
                if (error as? Refused)?.forGood == true || error is Stream.Unreadable { break }
            }
        }
        return Post.Media(kind: kind, url: address, problem: why)
    }

    private static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0, host = response.url?.host() ?? "the server"
        if status != 200 { throw Refused(why: "\(host) answered \(status)", forGood: status == 404 || status == 410) }
    }

    private func download(_ source: URL, for address: String, _ kind: Post.Media.Kind, as name: String, in folder: URL, _ progress: Progress) async throws -> Post.Media {
        if source.pathExtension == "m3u8" {
            let file = "\(name).mp4", saved = folder.appending(path: file)
            try? FileManager.default.removeItem(at: saved)   // half of an earlier try
            try await Stream { [session] url in
                let (data, response) = try await session.data(from: url)
                try Self.check(response)
                return data
            }.save(source, to: saved, progress: progress)
            return await Self.measured(Post.Media(kind: kind, url: address, file: file), saved)
        }
        let (temporary, response) = try await session.download(from: source, delegate: Watcher(progress))
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Self.check(response)
        guard let mime = response.mimeType, mime.hasPrefix(kind == .video ? "video/" : "image/") else {
            throw Refused(why: "\(source.host() ?? "The server") sent no \(kind.rawValue) but \(response.mimeType ?? "something unknown")")
        }
        let file = "\(name).\(UTType(mimeType: mime)?.preferredFilenameExtension ?? (kind == .video ? "mp4" : "jpg"))"
        let saved = folder.appending(path: file)
        try FileManager.default.moveItem(at: temporary, to: saved)
        return await Self.measured(Post.Media(kind: kind, url: address, file: file), saved)
    }

    /// Passes on how far a download is.
    private final class Watcher: NSObject, URLSessionTaskDelegate {
        private let progress: Progress
        private var watch: NSKeyValueObservation?
        init(_ progress: Progress) { self.progress = progress }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            watch = task.progress.observe(\.fractionCompleted) { [progress] now, _ in   // never backwards when a try starts over
                progress.completedUnitCount = max(progress.completedUnitCount, Int64(now.fractionCompleted * Double(progress.totalUnitCount) * 0.99))
            }
        }
    }

    private static func measured(_ media: Post.Media, _ saved: URL) async -> Post.Media {
        var media = media
        if media.kind == .video, let track = try? await AVURLAsset(url: saved).loadTracks(withMediaType: .video).first,
           let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) {
            let shown = CGRect(origin: .zero, size: size).applying(turn)
            media.width = shown.width; media.height = shown.height
        }
        return media
    }

    /// Redgifs gives anyone a pass for the day, and with it the addresses of the video, the best first.
    private func redgifs(_ id: String) async throws -> [URL] {
        struct Pass: Decodable { let token: String }
        struct Answer: Decodable { struct Gif: Decodable { let urls: [String: String?] }; let gif: Gif }
        func ask<T: Decodable>(_ path: String, _ pass: String? = nil) async throws -> T {
            var request = URLRequest(url: URL(string: "https://api.redgifs.com/v2/")!.appending(path: path))
            if let pass { request.setValue("Bearer \(pass)", forHTTPHeaderField: "Authorization") }
            let (data, response) = try await session.data(for: request)
            try Self.check(response)
            return try JSONDecoder().decode(T.self, from: data)
        }
        let pass: Pass = try await ask("auth/temporary")
        let answer: Answer = try await ask("gifs/\(id.lowercased())", pass.token)
        let found = ["hd", "sd"].compactMap { answer.gif.urls[$0] ?? nil }.compactMap { URL(string: $0) }.filter { $0.scheme == "https" }
        if found.isEmpty { throw Refused(why: "Redgifs gave no address for it") }
        return found
    }
}
