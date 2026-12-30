import AVFoundation
import UniformTypeIdentifiers

/// Downloads pictures, videos and sounds. Only the files themselves, without cookies.
final class Downloads {
    struct Refused: LocalizedError {
        var why: String, forGood = false
        var errorDescription: String? { why }
    }
    /// What all files of one save have in common.
    struct Terms {
        var allowance = Allowance()
        /// The page they are on. Many sites give their pictures only to visitors of it.
        var page: URL?
        /// Pages can name any address, so only public ones are asked. Not needed where the addresses are known.
        var onlyPublic = false
        /// So a long comic doesn't ask for all its pages at once.
        let gate = Gate(8)
    }
    let session: URLSession

    init(_ configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 3600
        configuration.httpShouldSetCookies = false
        configuration.httpAdditionalHeaders = ["User-Agent": Self.browser]
        session = URLSession(configuration: configuration)
    }
    /// Redgifs ties its files to the browser that asked for them.
    private static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15"

    /// Three tries, unless it's gone for good. Never fails: says why instead.
    func patiently(_ address: String, _ kind: Post.Media.Kind, as name: String, in folder: URL, _ progress: Progress, _ terms: Terms) async -> Post.Media {
        await terms.gate.enter()
        defer { Task { await terms.gate.leave() } }
        var why = ""
        for wait in [0, 1, 4] {
            try? await Task.sleep(for: .seconds(wait))
            do {
                try await terms.allowance.turn()
                guard let page = URL(string: address) else { throw Refused(why: "Not an address", forGood: true) }
                if page.host() == "video.twimg.com", page.pathExtension.isEmpty {   // the extension saw the video but none of its files
                    throw Refused(why: "The browser hadn’t loaded it yet. Play it there for a moment, then drag the post again.", forGood: true)
                }
                // Each try asks Redgifs for a new pass: a pass is tied to the network address that asked for it, and a Mac can have two.
                let sources = page.host() == "www.redgifs.com" ? try await redgifs(page.lastPathComponent) : [page]
                for (index, source) in sources.enumerated() {
                    do { return try await download(source, for: address, kind, as: name, in: folder, progress, terms) }
                    catch where index < sources.count - 1 { why = error.localizedDescription }
                }
            } catch {
                why = error.localizedDescription
                if (error as? Refused)?.forGood == true || error is Stream.Unreadable || terms.allowance.isDeclined { break }
            }
        }
        return Post.Media(kind: kind, url: address, problem: why)
    }

    private static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0, host = response.url?.host() ?? "the server"
        if status != 200 { throw Refused(why: "\(host) answered \(status)", forGood: status == 404 || status == 410) }
    }

    /// Never this Mac or something on the owner's own network.
    static func isPublic(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased(), host.contains("."), !host.contains(":"), !host.hasSuffix(".") else { return false }
        return host.contains(where: \.isLetter) && !["local", "localhost", "internal", "lan", "home", "arpa"].contains(host.split(separator: ".").last.map(String.init) ?? "")
    }
    /// macOS only allows encrypted connections.
    private func request(_ url: URL, _ terms: Terms) throws -> URLRequest {
        if terms.onlyPublic, !Self.isPublic(url) { throw Refused(why: "Its address isn’t a public one", forGood: true) }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        if parts?.scheme == "http" { parts?.scheme = "https" }
        var request = URLRequest(url: parts?.url ?? url)
        if let page = terms.page { request.setValue(page.absoluteString, forHTTPHeaderField: "Referer") }
        return request
    }

    /// A page's own text, for finding the picture on it.
    func text(_ url: URL, _ terms: Terms) async throws -> String {
        await terms.gate.enter()
        defer { Task { await terms.gate.leave() } }
        for wait in [0, 1, 4] {
            try await Task.sleep(for: .seconds(wait))
            try await terms.allowance.turn()
            do {
                let (data, response) = try await session.data(for: request(url, terms), delegate: Watcher(Progress(), terms, nil))
                try Self.check(response)
                guard data.count < 20_000_000 else { throw Refused(why: "The page is too large", forGood: true) }
                return String(decoding: data, as: UTF8.self)
            } catch { if (error as? Refused)?.forGood == true || wait == 4 { throw error } }
        }
        throw URLError(.unknown)
    }

    /// A picture or font that a page's own look needs. Nothing, when it can't be had: the page then shows without it.
    func part(_ url: URL, as name: String, in folder: URL, _ terms: Terms) async -> String? {
        await terms.gate.enter()
        defer { Task { await terms.gate.leave() } }
        for wait in [0, 1] {
            try? await Task.sleep(for: .seconds(wait))
            guard (try? await terms.allowance.turn()) != nil, let ask = try? request(url, terms) else { return nil }
            guard let (data, response) = try? await session.data(for: ask, delegate: Watcher(Progress(), terms, nil)), (try? Self.check(response)) != nil else { continue }
            let mime = response.mimeType ?? "", start = data.prefix(4)
            let font = [Data("wOF2".utf8): "woff2", Data("wOFF".utf8): "woff", Data("OTTO".utf8): "otf", Data([0, 1, 0, 0]): "ttf", Data("true".utf8): "ttf"][Data(start)]
            guard let type = font ?? (mime.hasPrefix("image/") ? UTType(mimeType: mime)?.preferredFilenameExtension : nil) else { return nil }
            terms.allowance.report(name, got: Int64(data.count), whole: Int64(data.count), isPhoto: false)
            return (try? data.write(to: folder.appending(path: "\(name).\(type)"))) == nil ? nil : "\(name).\(type)"
        }
        return nil
    }

    private func download(_ source: URL, for address: String, _ kind: Post.Media.Kind, as name: String, in folder: URL, _ progress: Progress, _ terms: Terms) async throws -> Post.Media {
        if source.pathExtension == "m3u8" {
            let file = "\(name).mp4", saved = folder.appending(path: file)
            try? FileManager.default.removeItem(at: saved)   // half of an earlier try
            let sum = Sum()
            try await Stream { [self] url in
                try await terms.allowance.turn()
                let (data, response) = try await session.data(for: request(url, terms), delegate: Watcher(Progress(), terms, nil))
                try Self.check(response)
                let got = sum.add(data.count), part = progress.fractionCompleted
                terms.allowance.report(name, got: got, whole: part > 0.02 ? Int64(Double(got) / part) : nil, isPhoto: false)
                return data
            }.save(source, to: saved, progress: progress)
            return await Self.measured(Post.Media(kind: kind, url: address, file: file), saved)
        }
        let (temporary, response) = try await session.download(for: request(source, terms), delegate: Watcher(progress, terms, (name, kind == .photo)))
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Self.check(response)
        let mime = response.mimeType ?? "", usual = [Post.Media.Kind.photo: ("image/", "jpg"), .video: ("video/", "mp4"), .audio: ("audio/", "mp3")][kind]!
        var type = mime.hasPrefix(usual.0) ? UTType(mimeType: mime) : nil
        if !mime.hasPrefix(usual.0) {   // some servers don't say what their files are; pictures can be recognised
            if kind == .photo { type = CGImageSourceCreateWithURL(temporary as CFURL, nil).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) } }
            else if ["application/octet-stream", "binary/octet-stream"].contains(mime) { type = UTType(filenameExtension: source.pathExtension) }
            guard type != nil else { throw Refused(why: "\(source.host() ?? "The server") sent no \(kind.rawValue) but \(mime.isEmpty ? "something unknown" : mime)") }
        }
        let file = "\(name).\(type?.preferredFilenameExtension ?? usual.1)"
        let saved = folder.appending(path: file)
        try? FileManager.default.removeItem(at: saved)
        try FileManager.default.moveItem(at: temporary, to: saved)
        return await Self.measured(Post.Media(kind: kind, url: address, file: file), saved)
    }

    private final class Sum {
        private let lock = NSLock()
        private var sum: Int64 = 0
        func add(_ count: Int) -> Int64 { lock.withLock { sum += Int64(count); return sum } }
    }

    /// Passes on how far a download is and how large it gets, and refuses to be sent on to somewhere private.
    private final class Watcher: NSObject, URLSessionTaskDelegate {
        private let progress: Progress, terms: Terms, name: (String, isPhoto: Bool)?
        private var watches: [NSKeyValueObservation] = []
        init(_ progress: Progress, _ terms: Terms, _ name: (String, Bool)?) { self.progress = progress; self.terms = terms; self.name = name.map { ($0.0, isPhoto: $0.1) } }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            watches.append(task.progress.observe(\.fractionCompleted) { [progress] now, _ in   // never backwards when a try starts over
                progress.completedUnitCount = max(progress.completedUnitCount, Int64(now.fractionCompleted * Double(progress.totalUnitCount) * 0.99))
            })
            guard let name else { return }
            watches.append(task.observe(\.countOfBytesReceived) { [terms] task, _ in
                terms.allowance.report(name.0, got: task.countOfBytesReceived, whole: task.countOfBytesExpectedToReceive, isPhoto: name.isPhoto && !name.0.hasPrefix("Miniatures/"), task: task)
            })
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) { terms.allowance.done(task) }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            terms.onlyPublic && request.url.map(Downloads.isPublic) != true ? nil : request
        }
    }

    private static func measured(_ media: Post.Media, _ saved: URL) async -> Post.Media {
        var media = media
        if media.kind == .video, let track = try? await AVURLAsset(url: saved).loadTracks(withMediaType: .video).first,
           let (size, turn) = try? await track.load(.naturalSize, .preferredTransform) {
            let shown = CGRect(origin: .zero, size: size).applying(turn)
            media.width = shown.width; media.height = shown.height
        }
        if media.kind == .photo, let picture = CGImageSourceCreateWithURL(saved as CFURL, nil), let facts = CGImageSourceCopyPropertiesAtIndex(picture, 0, nil) as? [CFString: Any],
           let width = facts[kCGImagePropertyPixelWidth] as? Double, let height = facts[kCGImagePropertyPixelHeight] as? Double {
            let turned = (facts[kCGImagePropertyOrientation] as? Int ?? 1) > 4
            media.width = turned ? height : width; media.height = turned ? width : height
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
