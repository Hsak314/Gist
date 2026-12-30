import Foundation

/// Downloads a page's files, and for a comic's miniatures the pages behind them. Without cookies, so not what needs signing in.
final class PageSaver {
    private let downloads: Downloads
    init(_ downloads: Downloads) { self.downloads = downloads }

    /// Puts everything it can get, page.json and Page.html in `folder`. What can't be downloaded has no file name; saving again tries only
    /// that. Not for the main thread.
    func save(_ page: Page, in folder: URL, progress: Progress = Progress(), allowance: Allowance = Allowance()) throws -> Page {
        var result: Result<Page, Error> = .failure(CancellationError())
        let done = DispatchSemaphore(value: 0)
        Task.detached { [self] in
            do { result = .success(try await get(page, in: folder, progress, allowance)) } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        let page = try result.get()
        try Data(page.plainText.utf8).write(to: folder.appending(path: "Page.txt"))
        try Data(page.html.utf8).write(to: folder.appending(path: Page.shown))
        try JSONEncoder().encode(page).write(to: folder.appending(path: Page.fileName))
        return page
    }

    private enum Job { case media(Int), leaf(Int), miniature(Int) }

    private func get(_ page: Page, in folder: URL, _ progress: Progress, _ allowance: Allowance) async throws -> Page {
        var page = page, leaves = page.leaves
        let home = URL(string: page.url), terms = Downloads.Terms(allowance: allowance, page: home, onlyPublic: true)
        let media = page.media.indices.filter { page.media[$0].file == nil }, pages = leaves.indices.filter { leaves[$0].picture?.file == nil }
        let small = leaves.indices.filter { leaves[$0].miniature?.file == nil && leaves[$0].small != nil }
        for (name, isNeeded) in [("Pictures", !media.isEmpty), ("Pages", !pages.isEmpty), ("Miniatures", !small.isEmpty)] where isNeeded {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        allowance.expect(photos: media.filter { page.media[$0].kind == .photo }.count + pages.count)
        let jobs = pages.map(Job.leaf) + media.map(Job.media) + small.map(Job.miniature)
        func weight(_ job: Job) -> Int64 {
            switch job {
            case .media(let n): page.media[n].kind == .photo ? 4 : 40
            case .leaf: 4
            case .miniature: 1
            }
        }
        progress.totalUnitCount = max(1, jobs.reduce(0) { $0 + weight($1) })

        let finder = pages.isEmpty || page.isDirect ? nil : await finder(leaves, terms)
        let old = page.media, isDirect = page.isDirect, all = leaves
        try await withThrowingTaskGroup(of: (Job, Post.Media).self) { group in
            for job in jobs {
                let part = Progress(totalUnitCount: 1000)
                progress.addChild(part, withPendingUnitCount: weight(job))
                group.addTask { [self] in
                    defer { part.completedUnitCount = part.totalUnitCount }
                    switch job {
                    case .media(let n):
                        let name = "Pictures/\(Self.number(n))"
                        var got = await downloads.patiently(old[n].url, old[n].kind, as: name, in: folder, part, terms)
                        if got.file == nil, old[n].kind == .photo, let still = old[n].still {   // the larger one wasn't a picture after all
                            let instead = await downloads.patiently(still, .photo, as: name, in: folder, part, terms)
                            if instead.file != nil { got = instead }
                        }
                        got.url = old[n].url
                        got.still = old[n].still
                        return (job, got)
                    case .miniature(let n):
                        return (job, await downloads.patiently(all[n].small ?? "", .photo, as: "Miniatures/\(Self.number(n))", in: folder, part, terms))
                    case .leaf(let n):
                        let address = all[n].page
                        do {
                            let picture = isDirect ? address : try await finder?.picture(of: n, address, downloads, terms) ?? ""
                            guard !picture.isEmpty else { return (job, Post.Media(kind: .photo, url: address, problem: "No picture was found on its page.")) }
                            var from = terms
                            from.page = isDirect ? home : URL(string: address)
                            return (job, await downloads.patiently(picture, .photo, as: "Pages/\(Self.number(n))", in: folder, part, from))
                        } catch { return (job, Post.Media(kind: .photo, url: address, problem: error.localizedDescription)) }
                    }
                }
            }
            for try await (job, got) in group {
                switch job {
                case .media(let n): page.media[n] = got
                case .leaf(let n): leaves[n].picture = got
                case .miniature(let n): leaves[n].miniature = got
                }
            }
        }
        if allowance.isDeclined { throw Allowance.Declined() }
        if !leaves.isEmpty { page.leaves = leaves }
        return page
    }
    private static func number(_ index: Int) -> String { String(format: "%03d", index + 1) }

    // MARK: The picture on a comic's page

    private func finder(_ leaves: [Page.Leaf], _ terms: Downloads.Terms) async -> Finder {
        var some: [Int: String] = [:]
        await withTaskGroup(of: (Int, String?).self) { group in
            for (index, leaf) in leaves.prefix(4).enumerated() {
                group.addTask { [downloads] in (index, URL(string: leaf.page) == nil ? nil : try? await downloads.text(URL(string: leaf.page)!, terms)) }
            }
            for await (index, text) in group { some[index] = text }
        }
        return Finder(leaves, some)
    }

    /// Tells the comic's picture from the rest of a page: it's the one that the other pages don't have.
    struct Finder {
        private let known: [Int: String], small: Set<String>, common: Set<String>
        /// All pictures in order, where every page lists them for its scripts.
        private var list: [String]?

        init(_ leaves: [Page.Leaf], _ known: [Int: String]) {
            self.known = known
            small = Set(leaves.compactMap(\.small))
            var times: [String: Int] = [:]
            for (index, text) in known { for url in Set(Self.pictures(in: text, at: leaves[index].page).map(\.url) + Self.addresses(in: text)) { times[url, default: 0] += 1 } }
            common = known.count < 2 ? [] : Set(times.filter { $0.value * 2 > known.count }.keys)
            func folder(_ url: String) -> String { url.lastIndex(of: "/").map { String(url[..<$0]) } ?? url }
            let smallFolders = Set(small.map(folder))
            if let first = known.min(by: { $0.key < $1.key })?.value {
                var seen: Set<String> = []
                let groups = Dictionary(grouping: Self.addresses(in: first).filter { seen.insert($0).inserted }, by: folder)
                list = groups.first { $0.value.count == leaves.count && $0.value.count > 1 && !smallFolders.contains($0.key) }?.value
            }
        }

        func picture(of index: Int, _ page: String, _ downloads: Downloads, _ terms: Downloads.Terms) async throws -> String? {
            if let list { return list[index] }
            guard let url = URL(string: page) else { return nil }
            let text = if let text = known[index] { text } else { try await downloads.text(url, terms) }
            return choose(in: text, at: page)
        }
        func choose(in text: String, at page: String) -> String? {
            let own = Self.pictures(in: text, at: page).filter { !common.contains($0.url) && !small.contains($0.url) }
            if let largest = own.max(by: { $0.area < $1.area }), largest.area > 0 { return largest.url }
            return own.first?.url ?? Self.addresses(in: text).first { !common.contains($0) && !small.contains($0) }
        }

        private static let tag = try! NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: .caseInsensitive)
        private static let attribute = try! NSRegularExpression(pattern: #"([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)
        private static let address = try! NSRegularExpression(pattern: #"https?://[^"'\s<>\\()]+?\.(?:jpe?g|png|webp|avif|gif)(?:\?[^"'\s<>\\()]*)?(?=["'\s<>\\()&]|$)"#, options: .caseInsensitive)

        /// The pictures of a page's HTML, with their size where it says so.
        static func pictures(in html: String, at page: String) -> [(url: String, area: Double)] {
            let whole = html as NSString, base = URL(string: page)
            return tag.matches(in: html, range: NSRange(location: 0, length: whole.length)).compactMap { match in
                let text = whole.substring(with: match.range), part = text as NSString
                var facts: [String: String] = [:]
                for one in attribute.matches(in: text, range: NSRange(location: 0, length: part.length)) {
                    let value = (2...4).map(one.range(at:)).first { $0.location != NSNotFound }
                    if let value { facts[part.substring(with: one.range(at: 1)).lowercased()] = part.substring(with: value).replacingOccurrences(of: "&amp;", with: "&") }
                }
                let source = ["data-src", "data-original", "data-lazy-src", "data-url", "src"].compactMap { facts[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty && !$0.hasPrefix("data:") }
                guard let source, let url = URL(string: source, relativeTo: base)?.absoluteURL, ["http", "https"].contains(url.scheme) else { return nil }
                let width = facts["width"].flatMap(Double.init) ?? 0, height = facts["height"].flatMap(Double.init) ?? 0
                return width > 0 && height > 0 && width < 100 && height < 100 ? nil : (url.absoluteString, width * height)
            }
        }
        /// Addresses of pictures anywhere in it, also in what is meant for scripts.
        static func addresses(in html: String) -> [String] {
            let text = html.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\u002F", with: "/", options: .caseInsensitive), whole = text as NSString
            return address.matches(in: text, range: NSRange(location: 0, length: whole.length)).map { whole.substring(with: $0.range).replacingOccurrences(of: "&amp;", with: "&") }
        }
    }
}
