import AppKit
import Foundation

/// `save page.json folder`: does with a dragged page what the app does, and says what Reader would show, as JSON.
@main enum Save {
    static func main() throws {
        let page = try JSONDecoder().decode(Page.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))), folder = URL(fileURLWithPath: CommandLine.arguments[2])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = try PageSaver(Downloads()).save(page, in: folder)
        var kinds: [String: Int] = [:], words: [String] = [], codeInARow = 0, codes = 0
        func paragraph(_ one: Page.Paragraph) {
            let kind = switch one.kind { case .body: one.marker != nil ? "list" : one.quotes > 0 ? "quote" : "text"; case .heading: "heading"; case .caption: "caption"; case .code: "code" }
            kinds[kind, default: 0] += 1
            codes = kind == "code" && !one.text.dropLast().contains("\n") ? codes + 1 : 0; codeInARow = max(codeInARow, codes)
            words.append(one.text)
        }
        func count(_ blocks: [Page.Block]) {
            for block in blocks {
                switch block {
                case .paragraph(let one): paragraph(one)
                case .table(let rows, _): kinds["table", default: 0] += 1; rows.joined().forEach { $0.paragraphs.forEach { words.append($0.text) } }
                case .divider: kinds["divider", default: 0] += 1
                case .miniatures: kinds["miniatures", default: 0] += 1
                case .media: kinds["media", default: 0] += 1
                case .person(_, _, let about, _, _): kinds["person", default: 0] += 1; count(about)
                case .box(let inner, _): kinds["box", default: 0] += 1; count(inner)
                }
            }
        }
        count(saved.blocks)
        let said: [String: Any] = ["title": saved.title, "kinds": kinds, "codeInARow": codeInARow, "text": words.joined(separator: "\n"), "photos": saved.media.filter { $0.kind == .photo }.count,
                                   "missing": saved.media.filter { $0.kind == .photo && $0.file == nil }.count, "pages": saved.leaves.count, "missed": Downloads.notes.missed, "slow": Downloads.notes.slow]
        print(String(decoding: try JSONSerialization.data(withJSONObject: said), as: UTF8.self))
    }
}
