import AVFoundation
import UniformTypeIdentifiers

/// Downloads a post's photos and videos. Only the files themselves, without cookies: never a page of X or Reddit.
final class PostSaver {
    private struct Refused: Error {}
    private let session: URLSession

    init(_ configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        configuration.httpAdditionalHeaders = ["User-Agent": Self.browser]
        session = URLSession(configuration: configuration)
    }
    /// Redgifs ties its files to the browser that asked for them.
    private static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15"

    /// Puts everything it can get, and post.json, in `folder`. What can't be downloaded has no file name. Not for the main thread.
    func save(_ post: Post, in folder: URL) throws -> Post {
        var post = post
        let entries = [post.main] + (post.quote.map { [$0] } ?? []) + post.replies
        var wanted: [(url: String, kind: Post.Media.Kind)] = []
        for one in entries.flatMap({ $0.media.map { ($0.url, $0.kind) } }) + entries.compactMap({ $0.author.picture.map { ($0, .photo) } })
        where !wanted.contains(where: { $0.url == one.0 }) { wanted.append(one) }

        var got: [String: Post.Media] = [:]
        let lock = NSLock(), all = DispatchGroup()
        for (index, one) in wanted.enumerated() {
            all.enter()
            Task.detached { [self] in
                let media = try? await download(one.url, one.kind, as: "\(index + 1)", in: folder)
                lock.withLock { got[one.url] = media }
                all.leave()
            }
        }
        all.wait()

        func fill(_ entry: inout Post.Entry) {
            entry.media = entry.media.map { got[$0.url] ?? $0 }
            entry.author.file = entry.author.picture.flatMap { got[$0]?.file }
        }
        fill(&post.main)
        if var quote = post.quote { fill(&quote); post.quote = quote }
        for index in post.replies.indices { fill(&post.replies[index]) }
        try JSONEncoder().encode(post).write(to: folder.appending(path: Post.fileName))
        return post
    }

    private func download(_ address: String, _ kind: Post.Media.Kind, as name: String, in folder: URL) async throws -> Post.Media {
        guard let page = URL(string: address) else { throw Refused() }
        let request = page.host() == "www.redgifs.com" ? try await redgifs(page.lastPathComponent) : URLRequest(url: page)
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let mime = response.mimeType,
              mime.hasPrefix(kind == .video ? "video/" : "image/") else { throw Refused() }
        let file = "\(name).\(UTType(mimeType: mime)?.preferredFilenameExtension ?? (kind == .video ? "mp4" : "jpg"))"
        let saved = folder.appending(path: file)
        try FileManager.default.moveItem(at: temporary, to: saved)
        var media = Post.Media(kind: kind, url: address, file: file)
        if kind == .video, let track = try? await AVURLAsset(url: saved).loadTracks(withMediaType: .video).first,
           let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) {
            let shown = CGRect(origin: .zero, size: size).applying(turn)
            media.width = shown.width; media.height = shown.height
        }
        return media
    }

    /// Redgifs gives anyone a pass for the day, and with it the address of the video.
    private func redgifs(_ id: String) async throws -> URLRequest {
        struct Pass: Decodable { let token: String }
        struct Answer: Decodable { struct Gif: Decodable { let urls: [String: String?] }; let gif: Gif }
        func ask<T: Decodable>(_ path: String, _ pass: String? = nil) async throws -> T {
            var request = URLRequest(url: URL(string: "https://api.redgifs.com/v2/")!.appending(path: path))
            if let pass { request.setValue("Bearer \(pass)", forHTTPHeaderField: "Authorization") }
            return try JSONDecoder().decode(T.self, from: await session.data(for: request).0)
        }
        let pass: Pass = try await ask("auth/temporary")
        let answer: Answer = try await ask("gifs/\(id.lowercased())", pass.token)
        guard let url = ["hd", "sd"].lazy.compactMap({ answer.gif.urls[$0] ?? nil }).first.flatMap(URL.init), url.scheme == "https" else { throw Refused() }
        return URLRequest(url: url)
    }
}
