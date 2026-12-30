import AVFoundation

/// A video that a site offers only as a stream: an index (.m3u8) and many small pieces. Gets the pieces of the best version and joins
/// them into one ordinary file, without re-encoding.
struct Stream {
    struct Unreadable: LocalizedError {
        var errorDescription: String?
        init(_ why: String) { errorDescription = why }
    }
    /// The bytes at an address.
    let get: (URL) async throws -> Data

    struct Version { var url: URL, size: Int, sound: URL? }

    /// The best version in a main index. Nil if this is the index of the pieces themselves.
    static func best(in index: String, at address: URL) -> Version? {
        let lines = index.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var sounds: [String: URL] = [:]
        for line in lines where line.hasPrefix("#EXT-X-MEDIA:") {
            let facts = facts(of: line)
            if facts["TYPE"] == "AUDIO", let group = facts["GROUP-ID"], let url = facts["URI"].flatMap({ URL(string: $0, relativeTo: address)?.absoluteURL }) { sounds[group] = sounds[group] ?? url }
        }
        var versions: [Version] = []
        for (line, next) in zip(lines, lines.dropFirst()) where line.hasPrefix("#EXT-X-STREAM-INF:") && !next.hasPrefix("#") {
            let facts = facts(of: line)
            if let url = URL(string: next, relativeTo: address)?.absoluteURL {
                versions.append(Version(url: url, size: facts["BANDWIDTH"].flatMap { Int($0) } ?? 0, sound: facts["AUDIO"].flatMap { sounds[$0] }))
            }
        }
        return versions.max { $0.size < $1.size }
    }

    /// The pieces in order, the first of them the file's beginning.
    static func pieces(in index: String, at address: URL) throws -> [URL] {
        var first: URL?, pieces: [URL] = []
        for line in index.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("#EXT-X-MAP:") {
                guard first == nil else { throw Unreadable("The video is a kind of stream Gist can't join") }
                first = facts(of: line)["URI"].flatMap { URL(string: $0, relativeTo: address)?.absoluteURL }
            } else if line.hasPrefix("#EXT-X-BYTERANGE") || (line.hasPrefix("#EXT-X-KEY:") && facts(of: line)["METHOD"] != "NONE") {
                throw Unreadable("The video is a kind of stream Gist can't join")
            } else if !line.hasPrefix("#"), !line.isEmpty, let url = URL(string: line, relativeTo: address)?.absoluteURL { pieces.append(url) }
        }
        guard let first, !pieces.isEmpty, pieces.count < 10_000 else { throw Unreadable("The video is a kind of stream Gist can't join") }
        // An index may name any address; only the site's own server is asked.
        guard ([first] + pieces).allSatisfy({ $0.scheme == "https" && $0.host() == address.host() }) else { throw Unreadable("The video's pieces are somewhere else") }
        return [first] + pieces
    }

    private static func facts(of line: String) -> [String: String] {
        var facts: [String: String] = [:]
        for match in line.matches(of: #/([A-Z0-9-]+)=(?:"([^"]*)"|([^",]*))/#) { facts[String(match.1)] = String(match.2 ?? match.3 ?? "") }
        return facts
    }

    func save(_ address: URL, to file: URL, progress: Progress) async throws {
        func text(_ url: URL) async throws -> String { String(decoding: try await get(url), as: UTF8.self) }
        let index = try await text(address)
        var tracks: [(type: AVMediaType, pieces: [URL])] = []
        if let best = Self.best(in: index, at: address) {
            guard best.url.host() == address.host(), best.sound.map({ $0.host() == address.host() }) ?? true else { throw Unreadable("The video's pieces are somewhere else") }
            tracks.append((.video, try Self.pieces(in: try await text(best.url), at: best.url)))
            if let sound = best.sound { tracks.append((.audio, try Self.pieces(in: try await text(sound), at: sound))) }
        } else {
            tracks.append((.video, try Self.pieces(in: index, at: address)))
        }

        let work = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let total = tracks.map(\.pieces.count).reduce(0, +)
        var done = 0
        let whole = AVMutableComposition()
        var sources: [AVURLAsset] = []   // a track lives only as long as its file is open
        for (type, pieces) in tracks {
            let part = work.appending(path: "\(type.rawValue).mp4")
            FileManager.default.createFile(atPath: part.path, contents: nil)
            let out = try FileHandle(forWritingTo: part)
            defer { try? out.close() }
            for start in stride(from: 0, to: pieces.count, by: 6) {   // six at a time, written in order
                let some = Array(pieces[start..<min(start + 6, pieces.count)])
                let got = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                    for (n, url) in some.enumerated() { group.addTask { (n, try await get(url)) } }
                    var got = [Int: Data]()
                    for try await (n, data) in group { got[n] = data }
                    return got
                }
                for n in some.indices { try out.write(contentsOf: got[n]!) }
                done += some.count
                progress.completedUnitCount = max(progress.completedUnitCount, progress.totalUnitCount * Int64(done) / Int64(total + 1))
            }
            try out.close()
            let asset = AVURLAsset(url: part, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            sources.append(asset)
            for wanted in [type] + (tracks.count == 1 ? [.audio] : []) {
                for track in try await asset.loadTracks(withMediaType: wanted).prefix(1) {
                    let (range, turn) = try await track.load(.timeRange, .preferredTransform)
                    guard let copy = whole.addMutableTrack(withMediaType: wanted, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                    try copy.insertTimeRange(range, of: track, at: range.start)
                    if wanted == .video { copy.preferredTransform = turn }
                }
            }
        }
        guard !whole.tracks(withMediaType: .video).isEmpty, let export = AVAssetExportSession(asset: whole, presetName: AVAssetExportPresetPassthrough) else {
            throw Unreadable("The video's pieces couldn't be joined")
        }
        try await export.export(to: file, as: .mp4)
        withExtendedLifetime(sources) {}
    }
}
