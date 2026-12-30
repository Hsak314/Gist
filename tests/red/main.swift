import Foundation
// statuses only
let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15"
final class Watch: NSObject, URLSessionTaskDelegate {
    func urlSession(_ s: URLSession, task: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
        for t in m.transactionMetrics { print("   net", t.networkProtocolName ?? "?", (t.remoteAddress ?? "?").contains(":") ? "v6" : "v4", "UA ok", t.request.value(forHTTPHeaderField: "User-Agent") == ua, "auth", t.request.value(forHTTPHeaderField: "Authorization") != nil, (t.response as? HTTPURLResponse)?.statusCode ?? 0) }
    }
}
let c = URLSessionConfiguration.ephemeral; c.httpAdditionalHeaders = ["User-Agent": ua]
let s = URLSession(configuration: c, delegate: Watch(), delegateQueue: nil)
func get(_ u: String, _ pass: String? = nil) async -> Data {
    var r = URLRequest(url: URL(string: u)!); if let pass { r.setValue("Bearer \(pass)", forHTTPHeaderField: "Authorization") }
    do { let (d, a) = try await s.data(for: r); print("  ", (a as! HTTPURLResponse).statusCode, a.mimeType ?? "-", d.count); return d } catch { print("   error", error); return Data() }
}
struct Pass: Decodable { let token: String }
struct Answer: Decodable { struct Gif: Decodable { let urls: [String: String?] }; let gif: Gif }
print("pass"); let p = await get("https://api.redgifs.com/v2/auth/temporary")
let token = (try? JSONDecoder().decode(Pass.self, from: p).token) ?? ""; print("token", token.count)
print("list"); let l = await get("https://api.redgifs.com/v2/gifs/search?order=trending&count=8", token)
let ids = (((try? JSONSerialization.jsonObject(with: l)) as? [String: Any])?["gifs"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.prefix(3)
for id in ids {
    print("gif"); let d = await get("https://api.redgifs.com/v2/gifs/\(id.lowercased())", token)
    do { let a = try JSONDecoder().decode(Answer.self, from: d); print("   decoded", a.gif.urls.keys.sorted())
        if let u = a.gif.urls["sd"] ?? nil { _ = await get(u) } } catch { print("   decode", error) }
    let e = #"{"author":{"name":"a","handle":""},"text":"","media":[{"kind":"video","url":"https://www.redgifs.com/watch/\#(id.lowercased())"}]}"#
    let post = try JSONDecoder().decode(Post.self, from: Data(#"{"site":"reddit","url":"https://www.reddit.com/x","main":\#(e),"replies":[]}"#.utf8))
    let f = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString); try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
    let done = await Task.detached { try? PostSaver().save(post, in: f) }.value
    print("GIST", done?.main.media.first?.file ?? "FAILED", done?.main.media.first?.width ?? 0)
}
