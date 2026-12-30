import AppKit
import Foundation

// Stands in for Sources/Downloads.swift on Linux: the same interface, with curl. As there: no cookies, the same browser name, the page as referer.
final class Downloads {
    struct Terms { var allowance = Allowance(); var page: URL?; var onlyPublic = false; let gate = Gate(12) }
    struct Refused: LocalizedError { var why: String; var errorDescription: String? { why } }
    static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15"

    /// For the report: what didn't come, and what took over 5 s.
    static let notes = Notes()
    final class Notes: @unchecked Sendable { private let lock = NSLock(); private(set) var missed: [String] = [], slow: [String] = []
        func odd(_ url: URL, _ data: Data) { lock.lock(); missed.append("unknown(\(String(decoding: data.prefix(12), as: UTF8.self).filter { $0.isLetter })):\(url.absoluteString.prefix(110))"); lock.unlock() }
        func add(_ url: URL, _ seconds: Double, _ code: Int32) { lock.lock(); defer { lock.unlock() }
            if code != 0 { missed.append("\(code):\(url.absoluteString.prefix(110))") }; if seconds > 5 { slow.append("\(Int(seconds))s:\(url.absoluteString.prefix(80))") } } }
    private func fetch(_ url: URL, _ terms: Terms) async -> Data? {
        await terms.gate.enter()
        defer { Task { await terms.gate.leave() } }
        return await withCheckedContinuation { back in
            DispatchQueue.global().async {
                let start = Date(), curl = Process(), out = Pipe()
                curl.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                curl.arguments = ["-sfL", "--retry", "2", "--compressed", "--proto", "=https,http", "-m", "20", "--max-filesize", "100000000", "-A", Self.browser, "-e", terms.page?.absoluteString ?? "", "--url", url.absoluteString]
                curl.standardOutput = out
                curl.standardError = FileHandle.nullDevice
                guard (try? curl.run()) != nil else { return back.resume(returning: nil) }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                curl.waitUntilExit()
                Self.notes.add(url, Date().timeIntervalSince(start), curl.terminationStatus)
                back.resume(returning: curl.terminationStatus == 0 && !data.isEmpty ? data : nil)
            }
        }
    }
    static func kind(_ data: Data) -> String? {
        let start = data.prefix(12)
        func has(_ bytes: [UInt8], at: Int = 0) -> Bool { start.count >= at + bytes.count && Array(start.dropFirst(at).prefix(bytes.count)) == bytes }
        if has([0xFF, 0xD8]) { return "jpg" }; if has([0x89, 0x50, 0x4E, 0x47]) { return "png" }; if has(Array("GIF8".utf8)) { return "gif" }
        if has(Array("WEBP".utf8), at: 8) { return "webp" }; if has(Array("ftypavif".utf8), at: 4) { return "avif" }; if has(Array("ftyp".utf8), at: 4) { return "mp4" }
        if has(Array("wOF2".utf8)) { return "woff2" }; if has(Array("wOFF".utf8)) { return "woff" }; if has(Array("OTTO".utf8)) { return "otf" }; if has([0, 1, 0, 0]) { return "ttf" }
        if has([0, 0, 1, 0]) { return "ico" }
        return data.prefix(2000).range(of: Data("<svg".utf8)) != nil ? "svg" : nil
    }
    func text(_ url: URL, _ terms: Terms) async throws -> String {
        guard let data = await fetch(url, terms) else { throw Refused(why: "\(url.host ?? "") didn't answer") }
        return String(decoding: data, as: UTF8.self)
    }
    func part(_ url: URL, as name: String, in folder: URL, _ terms: Terms) async -> String? {
        guard let data = await fetch(url, terms), let kind = Self.kind(data) else { if let data = await fetch(url, terms) { Self.notes.odd(url, data) }; return nil }
        return (try? data.write(to: folder.appendingPathComponent("\(name).\(kind)"))) == nil ? nil : "\(name).\(kind)"
    }
    func patiently(_ address: String, _ kind: Post.Media.Kind, as name: String, in folder: URL, _ progress: Progress, _ terms: Terms) async -> Post.Media {
        if kind != .photo { return Post.Media(kind: kind, url: address, problem: "Not downloaded in this test.") }   // large, and says nothing about the page
        guard let url = URL(string: address), let file = await part(url, as: name, in: folder, terms) else { return Post.Media(kind: kind, url: address, problem: "\(URL(string: address)?.host ?? "") didn't answer") }
        return Post.Media(kind: kind, url: address, file: file)
    }
    static func isPublic(_ url: URL) -> Bool { url.host?.contains(".") == true }
}

/// Linux's own isn't made for several threads at once, as Apple's is, and crashes now and then.
final class Progress: @unchecked Sendable {
    private let lock = NSLock()
    private var whole: Int64, done: Int64 = 0
    init(totalUnitCount: Int64) { whole = totalUnitCount }
    var totalUnitCount: Int64 { get { lock.lock(); defer { lock.unlock() }; return whole } set { lock.lock(); whole = newValue; lock.unlock() } }
    var completedUnitCount: Int64 { get { lock.lock(); defer { lock.unlock() }; return done } set { lock.lock(); done = newValue; lock.unlock() } }
    func addChild(_ child: Progress, withPendingUnitCount: Int64) {}
}
