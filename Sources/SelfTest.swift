import AppKit
import AVFoundation
import CoreAudio
import Quartz
import UniformTypeIdentifiers

/// `--selftest <folder>`: saves one of each kind of thing through the real drop path into a throwaway library
/// in <folder>, checks what reached the disk, draws the window to PNGs, writes result.txt, and quits.
/// Never touches the real library or the Trash.
final class SelfTest: NSObject, NSFilePromiseProviderDelegate {
    static var requestedFolder: URL? {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--selftest"), arguments.indices.contains(flag + 1) else { return nil }
        return URL(filePath: arguments[flag + 1], directoryHint: .isDirectory)
    }

    private let folder: URL, root: URL, samples: URL
    private var lines: [String] = []
    private var failed = 0
    private var controller: ItemsWindowController?
    private let fm = FileManager.default
    private let promiseQueue = OperationQueue()

    init(folder: URL) {
        self.folder = folder
        root = folder.appending(path: "Library", directoryHint: .isDirectory)
        samples = folder.appending(path: "Samples", directoryHint: .isDirectory)
    }

    func run() {
        Task { @MainActor in
            do { try await steps() } catch { check(false, "stopped: \(error)") }
            let skipped = lines.count { $0.hasPrefix("skip") }
            lines.append(failed == 0 ? "ALL PASS (\(lines.count - skipped)\(skipped > 0 ? ", \(skipped) skipped" : ""))" : "\(failed) FAILED")
            try? lines.joined(separator: "\n").write(to: folder.appending(path: "result.txt"), atomically: true, encoding: .utf8)
            exit(failed == 0 ? 0 : 1)
        }
    }

    private func check(_ ok: Bool, _ what: String) {
        lines.append((ok ? "ok    " : "FAIL  ") + what)
        FileHandle.standardError.write(Data((lines.last! + "\n").utf8))   // for when it crashes
        if !ok { failed += 1 }
    }

    @MainActor private func steps() async throws {
        try fm.createDirectory(at: samples, withIntermediateDirectories: true)
        let web = URLSessionConfiguration.ephemeral
        web.protocolClasses = [PretendWeb.self]
        let library = try Library(root: root, downloads: Downloads(web)) { try FileManager.default.removeItem(at: $0) }
        var problems: [(name: String, error: Error)] = []
        controller = ItemsWindowController(library: library)
        controller?.window?.contentView?.layoutSubtreeIfNeeded()
        try draw("empty", dark: false)
        library.onFailures = { problems += $0 }
        Stills.session = URLSession(configuration: web)

        /// Drops one thing and returns what was saved for it.
        func drop(_ name: String, expecting count: Int = 1, _ fill: (NSPasteboard) -> Void) async -> [Item] {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.clearContents()
            fill(board)
            let before = Set(library.items.map(\.id))
            guard library.save(from: board) else { check(count == 0, "\(name): nothing readable"); return [] }
            for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            let new = library.items.filter { !before.contains($0.id) }
            check(new.count == count && library.saving == 0, "\(name): saved \(new.count) of \(count)")
            return new
        }
        func raw(_ pairs: [(String, Data)]) -> (NSPasteboard) -> Void {
            { board in
                let item = NSPasteboardItem()
                for (type, data) in pairs { item.setData(data, forType: .init(type)) }
                board.writeObjects([item])
            }
        }
        func sameBytes(_ item: Item?, _ data: Data) -> Bool {
            item.flatMap(library.fileURL).flatMap { try? Data(contentsOf: $0) } == data
        }

        callChecks()
        try drawCalls()

        // Files
        let png = Self.photo()
        let pdf = Self.pdf()
        let files: [(String, Data)] = [
            ("Sunset.png", png), ("Invoice.pdf", pdf), ("Notes été 日本.txt", Data("Bonjour".utf8)),
            ("data.unknownext", Data([0, 1, 2, 255])), ("no extension", Data("x".utf8)), ("empty.dat", Data()),
        ]
        for (name, data) in files {
            let url = samples.appending(path: name)
            try data.write(to: url)
            let saved = await drop("file \(name)") { $0.writeObjects([url as NSURL]) }
            check(sameBytes(saved.first, data) && saved.first?.title == name, "file \(name): same bytes and name")
            check((try? Data(contentsOf: url)) == data, "file \(name): original untouched")
        }

        let project = samples.appending(path: "Project", directoryHint: .isDirectory)
        try fm.createDirectory(at: project.appending(path: "Inner"), withIntermediateDirectories: true)
        try Data("deep".utf8).write(to: project.appending(path: "Inner/deep.txt"))
        let savedFolder = await drop("folder") { $0.writeObjects([project as NSURL]) }
        let deep = savedFolder.first.flatMap(library.fileURL)?.appending(path: "Inner/deep.txt")
        check(deep.flatMap { try? Data(contentsOf: $0) } == Data("deep".utf8), "folder: contents saved too")

        let link = samples.appending(path: "Shortcut to invoice")
        try fm.createSymbolicLink(at: link, withDestinationURL: samples.appending(path: "Invoice.pdf"))
        let followed = await drop("symbolic link") { $0.writeObjects([link as NSURL]) }
        check(sameBytes(followed.first, pdf), "symbolic link: saved the real file")

        let several = await drop("three files at once", expecting: 3) { board in
            board.writeObjects(files.prefix(3).map { samples.appending(path: $0.0) as NSURL })
        }
        check(several.map(\.title) == files.prefix(3).map(\.0).reversed(), "three files at once: order kept")

        if UserDefaults.standard.string(forKey: "Only") == "tiles" { return try tileChecks() }
        try tileChecks()
        if UserDefaults.standard.string(forKey: "Only") == "panel" { return await captureChecks(library) }   // `-Only panel`: quickly, while working on it

        // Things with no file
        let page = await drop("web link", raw([("public.url", Data("https://www.example.com/article?id=1".utf8)),
                                               ("public.url-name", Data("An article worth keeping".utf8)),
                                               ("public.utf8-plain-text", Data("https://www.example.com/article?id=1".utf8))]))
        check(page.first?.kind == .link && page.first?.title == "An article worth keeping"
              && page.first?.url == "https://www.example.com/article?id=1", "web link: address and title")
        let typed = await drop("address as text", raw([("public.utf8-plain-text", Data("https://apple.com\n".utf8))]))
        check(typed.first?.kind == .link, "address as text: becomes a link")
        let quote = "Everything should be made as simple as possible.\n\nA longer second paragraph follows here so the tile has some lines of text to show, the way a real quote dragged from an article would."
        let rtf = try NSAttributedString(string: quote, attributes: [.font: NSFont.boldSystemFont(ofSize: 12)])
            .data(from: NSRange(location: 0, length: (quote as NSString).length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let text = await drop("formatted text", raw([("public.rtf", rtf), ("public.utf8-plain-text", Data(quote.utf8))]))
        check(text.first?.kind == .text && sameBytes(text.first, Data(quote.utf8)), "formatted text: words saved")
        let rich = text.first.flatMap(library.fileURL)?.deletingLastPathComponent().appending(path: "Text.rtf")
        check(rich.flatMap { try? Data(contentsOf: $0) } == rtf, "formatted text: formatting saved")
        let color = await drop("color") { $0.writeObjects([NSColor(srgbRed: 1, green: 0.584, blue: 0, alpha: 1)]) }
        check(color.first?.kind == .color && color.first?.title == "#FF9500", "color: \(color.first?.title ?? "none")")
        let image = await drop("image data", raw([("public.png", png)]))
        check(sameBytes(image.first, png), "image data: same bytes")
        let card = Data("BEGIN:VCARD\nVERSION:3.0\nFN:Ada Lovelace\nEND:VCARD".utf8)
        let contact = await drop("contact", raw([("public.vcard", card)]))
        check(sameBytes(contact.first, card) && contact.first?.file?.hasSuffix(".vcf") == true, "contact: saved as \(contact.first?.file ?? "none")")
        let odd = await drop("unknown type", raw([("com.example.made-up", Data([9, 8, 7]))]))
        check(sameBytes(odd.first, Data([9, 8, 7])), "unknown type: same bytes")
        let mixed = await drop("file, link and color together", expecting: 3) { board in
            board.writeObjects([samples.appending(path: "Invoice.pdf") as NSURL, NSURL(string: "https://github.com/x/y")!, NSColor.systemTeal])
        }
        check(Set(mixed.map(\.kind)) == [.file, .link, .color], "file, link and color together: right kinds")

        // Dragged out again: what other apps receive, read back through the drop path
        func dragOut(_ name: String, _ item: Item?) async -> Item? {
            guard let writer = item.flatMap(library.pasteboardWriter) else { check(false, "\(name) dragged out: nothing offered"); return nil }
            return await drop("\(name) dragged out") { $0.writeObjects([writer]) }.first
        }
        check(sameBytes(await dragOut("image", image.first), png), "image dragged out: same bytes")
        let pageOut = await dragOut("web link", page.first)
        check(pageOut?.kind == .link && pageOut?.url == page.first?.url && pageOut?.title == page.first?.title, "web link dragged out: address and title")
        let textOut = await dragOut("formatted text", text.first)
        let richOut = textOut.flatMap(library.fileURL)?.deletingLastPathComponent().appending(path: "Text.rtf")
        check(sameBytes(textOut, Data(quote.utf8)) && richOut.flatMap { try? Data(contentsOf: $0) } == rtf, "formatted text dragged out: words and formatting")
        let colorOut = await dragOut("color", color.first)
        check(colorOut?.kind == .color && colorOut?.title == "#FF9500", "color dragged out: same color")
        if let textOut, let file = library.fileURL(of: textOut) {
            try Data("Edited".utf8).write(to: file)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
            let edited = library.pasteboardWriter(for: textOut) as? NSPasteboardItem
            check(edited?.string(forType: .string) == "Edited" && edited?.types.contains(.rtf) == false, "edited text dragged out: new words, old formatting left out")
        }

        // A file the other app writes on demand, as Photos, Mail and browsers do. AppKit hands it over only during
        // a real drag, so this covers everything around that one call, in a library of its own.
        let board = NSPasteboard.withUniqueName()
        let picture = NSPasteboardItem()
        picture.setData(Data("https://example.com/photo".utf8), forType: .URL)
        let provider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
        board.clearContents()
        board.writeObjects([provider, picture])
        let read = DropReader(board)
        check(read.promises.count == 1 && read.ready.count == 1, "promised file: told apart from the link beside it")
        if let promise = read.promises.first {
            let second = try Library(root: folder.appending(path: "Promises"))
            let arrived = samples.appending(path: "Promised photo.png")
            try png.write(to: arrived)
            let item = try second.write(arrived, nil, from: promise, Date())
            check((try? Data(contentsOf: second.fileURL(of: item)!)) == png && !fm.fileExists(atPath: arrived.path),
                  "promised file: moved in, same bytes")
            let backup = DropReader.Promise(receiver: promise.receiver, source: nil, fallback: read.ready.first)
            let instead = try second.write(arrived, CocoaError(.fileNoSuchFile), from: backup, Date())
            check(instead.kind == .link, "promised file that never comes: keeps the link instead")
            check((try? second.write(arrived, nil, from: promise, Date())) == nil, "promised file that never comes, nothing else offered: reported")
        }

        // Posts, as the browser extension puts them into a drag. The web is made up: PretendWeb below.
        func postDrag(_ json: String, _ link: String) -> (NSPasteboard) -> Void {
            raw([("public.url", Data(link.utf8)), ("org.chromium.web-custom-data", Self.customData(["text/other": "odd", "application/x-gist-post": json]))])
        }
        PretendWeb.photo = png
        let address = "https://www.reddit.com/r/aww/comments/abc12/a_cat/"
        func person(_ name: String, _ text: String, _ media: String = "") -> String {
            #"{"author":{"name":"\#(name)","handle":"","picture":null,"file":"../../item.json"},"text":"\#(text)","created":1798452000000,"likes":7,"media":[\#(media)]}"#
        }
        let media = [("photo", "https://i.redd.it/one.png"), ("video", "https://www.redgifs.com/watch/happycat"), ("photo", "https://i.redd.it/gone.png"),
                     ("photo", "https://192.168.1.1/private.png")].map { #"{"kind":"\#($0)","url":"\#($1)","file":"../../item.json"}"# }.joined(separator: ",")
        let replies = (1...25).map { person("u/reader\($0)", "Comment \($0)") }.joined(separator: ",")
        let json = #"{"site":"reddit","url":"\#(address)","title":"A cat","place":"r/aww","main":\#(person("u/ada", "Look 🐈", media)),"reposts":null,"replyCount":77,"quote":null,"replies":[\#(replies)]}"#
        let posted = await drop("post", postDrag(json, address)).first
        let post = posted.flatMap(library.post)
        check(posted?.kind == .link && posted?.title == "A cat" && posted?.url == address && post?.main.text == "Look 🐈", "post: title, address, text")
        check(sameBytes(posted, png), "post: photo saved, and it's the tile's picture")
        let clip = post?.main.media.first { $0.kind == .video }?.file
        check(clip.flatMap { try? Data(contentsOf: library.content(of: posted!).appending(path: $0)) } == PretendWeb.video, "post: Redgifs video saved")
        check(PretendWeb.asked.contains("h.mp4") && PretendWeb.passes == 2, "post: Redgifs refused the first pass and the large file; a new pass and the smaller one worked")
        check(post?.main.media[2].problem == "i.redd.it answered 404", "post: says why a photo is missing")
        PretendWeb.goneIsBack = true
        let completed: Post? = await withCheckedContinuation { back in library.complete(posted!) { back.resume(returning: $0) } }
        check(completed.flatMap { $0.main.media[2].file }.flatMap { try? Data(contentsOf: library.content(of: posted!).appending(path: $0)) } == png
              && completed?.main.media[0].file == post?.main.media[0].file && library.post(of: posted!) == completed, "post: Try Again gets what was missing and keeps the rest")
        check(post?.main.media.count == 3 && post?.main.media[2].file == nil, "post: a photo that's gone is marked; one from elsewhere isn't even asked for")
        check(post?.replies.count == 25 && post?.replies.last?.text == "Comment 25" && post?.replies[0].author.file == nil, "post: as many comments as the page gave")
        check(PretendWeb.asked.allSatisfy { $0.hasSuffix("redd.it") || $0.hasSuffix("redgifs.com") || $0 == "h.mp4" }, "post: only its own files were asked for")

        // A video that exists only as a stream, as on X; and what the post's window and tiles show
        PretendWeb.stream = folder.appending(path: "Stream")
        func tweet(_ video: String) -> String {
            #"{"site":"x","url":"https://x.com/ada/status/5","title":null,"place":null,"main":{"author":{"name":"Ada","handle":"@ada","picture":null},"text":"Hi @bob","created":1798452000000,"likes":7,"views":9,"url":"https://evil.example/","media":[{"kind":"video","url":"\#(video)","still":"https://pbs.twimg.com/still.jpg"}]},"reposts":1,"replyCount":2,"quote":null,"replies":[{"author":{"name":"Bob","handle":"@bob","picture":null},"text":"Yes","created":null,"likes":1,"reposts":2,"replyCount":3,"views":4,"url":"https://x.com/bob/status/6","media":[]}]}"#
        }
        let streamed = await drop("post with a stream", postDrag(tweet("https://video.twimg.com/amplify_video/5/pl/main.m3u8?tag=1"), "https://x.com/ada/status/5")).first
        let tweeted = streamed.flatMap(library.post), film = tweeted?.main.media.first
        check(film?.file?.hasSuffix(".mp4") == true && film?.width == 160 && film?.height == 90, "post with a stream: one file, the largest version (\(film?.problem ?? "no problem"))")
        if let streamed, let file = film?.file {
            let joined = AVURLAsset(url: library.content(of: streamed).appending(path: file))
            let seconds = try await joined.load(.duration).seconds, pictures = try await joined.loadTracks(withMediaType: .video).count, sounds = try await joined.loadTracks(withMediaType: .audio).count
            check(abs(seconds - 6) < 0.3 && pictures == 1 && sounds == 1, "post with a stream: all of it, with sound (\(seconds) seconds, \(pictures) + \(sounds) tracks)")
            let last = try? await AVAssetImageGenerator(asset: joined).image(at: CMTime(seconds: 5.5, preferredTimescale: 600)).image
            check(last?.width == 160, "post with a stream: plays to its end")
        }
        check(tweeted?.main.url == nil && tweeted?.replies.first?.url == "https://x.com/bob/status/6" && tweeted?.replies.first?.views == 4 && tweeted?.replies.first?.reposts == 2,
              "post: a reply's address and numbers; an address elsewhere is refused")
        let unloaded = await drop("post whose video wasn't loaded", postDrag(tweet("https://video.twimg.com/5"), "https://x.com/ada/status/5")).first
        check(unloaded.flatMap(library.post)?.main.media.first?.problem?.contains("Play it there") == true, "post whose video wasn't loaded: says what to do")
        func links(_ text: String, _ site: Post.Site) -> [String] {
            var found: [String] = []
            Post.linked(text, site).enumerateAttribute(.link, in: NSRange(location: 0, length: (text as NSString).length)) { value, _, _ in if let url = value as? URL { found.append(url.absoluteString) } }
            return found
        }
        check(links("Hi @bob, #cats at https://example.com/@x or a@b.com", .x) == ["https://x.com/bob", "https://x.com/hashtag/cats", "https://example.com/@x", "mailto:a@b.com"], "post: names, hashtags and addresses are links (\(links("Hi @bob, #cats at https://example.com/@x or a@b.com", .x)))")
        check(Post.Entry(author: .init(name: "", handle: ""), text: "Cats: https://t.co/a1 https://t.co/b2", media: []).shownText == "Cats:", "post: X's hidden links at the end aren't shown")
        check(links("See r/aww and /u/ada-1, and/or w/o", .reddit) == ["https://www.reddit.com/r/aww", "https://www.reddit.com/user/ada-1"], "post: subreddits and people are links")
        check(post?.main.author.page?.absoluteString == "https://www.reddit.com/user/ada" && tweeted?.main.author.page?.absoluteString == "https://x.com/ada", "post: its author's page")

        // While something hovers, and while it's being saved
        let hover = NSPasteboard.withUniqueName()
        defer { hover.releaseGlobally() }
        hover.clearContents()
        postDrag(tweet("https://video.twimg.com/slow/5/pl/main.m3u8"), "https://x.com/ada/status/5")(hover)
        let shownAbove = DropReader(hover).arrivals
        check(shownAbove.count == 1 && shownAbove[0].item.title == "Hi @bob" && shownAbove[0].web?.absoluteString == "https://pbs.twimg.com/still.jpg", "hovering: the post is known")
        if let list = controller?.window?.contentViewController as? ItemsViewController {
            func tiles() -> Int { list.grid.numberOfItems(inSection: 0) }
            let without = tiles()
            list.hover(hover)
            try await Task.sleep(for: .milliseconds(700))
            check(tiles() == without + 1 && (list.grid.item(at: IndexPath(item: 0, section: 0)) as? ItemTile)?.view.toolTip == "https://x.com/ada/status/5", "hovering: shown first in the library, where it would land")
            try draw("hovering", dark: true)
            list.hover(nil)
            try await Task.sleep(for: .milliseconds(500))
            check(tiles() == without && library.items.count == without, "hovering: gone when it leaves, nothing saved")
        }
        PretendWeb.slow = true
        let count = library.items.count
        let known = UUID()
        check(library.save(from: hover, as: [known]) && library.arriving.first?.item.id == known && library.arriving.count == 1 && library.items.count == count, "saving: shown before it's there")
        for _ in 0..<100 where (library.arriving.first?.progress?.fractionCompleted ?? 0) < 0.25 { try await Task.sleep(for: .milliseconds(50)) }
        let part = library.arriving.first?.progress?.fractionCompleted ?? 0
        check(part >= 0.25 && part < 1, "saving: its progress is known (\(part))")
        try await Task.sleep(for: .milliseconds(400))
        try draw("saving", dark: true)
        PretendWeb.slow = false
        for _ in 0..<500 where library.saving > 0 { try await Task.sleep(for: .milliseconds(20)) }
        check(library.arriving.isEmpty && library.items.count == count + 1 && library.items.contains { $0.id == known }, "saving: then it's an item")

        // Web pages, as the extension describes them
        func pageDrag(_ json: String, _ link: String) -> (NSPasteboard) -> Void {
            raw([("public.url", Data(link.utf8)), ("org.chromium.web-custom-data", Self.customData(["application/x-gist-page": json]))])
        }
        func pageJSON(_ address: String, _ content: String, _ media: [String]) -> String {
            #"{"version":1,"url":"\#(address)","title":"A walk","site":"The Site","author":"Ada","published":1798452000000,"picture":null,"language":"en","rightToLeft":false,"titleInside":false,"content":[\#(content)],"media":[\#(media.map { #"{"kind":"photo","url":"\#($0)","file":"../../item.json"}"# }.joined(separator: ","))],"unread":0}"#
        }
        let walk = "https://site.example/article", words = #"{"t":"p","c":["Fish & <b>chips</b> ",{"t":"a","h":"https://site.example/more","c":["more"]},{"t":"a","h":"javascript:alert(1)","c":["bad"]}]},{"t":"script","c":["alert(1)"]},{"t":"media","m":0,"a":"A tree"},{"t":"media","m":1},{"t":"media","m":2}"#
        PretendWeb.goneIsBack = false
        let walked = await drop("web page", pageDrag(pageJSON(walk, words, ["https://site.example/tree.png", "https://site.example/gone.png", "https://router.local/x.png"]), walk)).first
        let walkPage = walked.flatMap(library.page)
        let walkHTML = walked.flatMap { try? String(contentsOf: library.content(of: $0).appending(path: "Page.html"), encoding: .utf8) } ?? ""
        check(walked?.kind == .link && walked?.url == walk && walked?.title == "A walk" && walked?.page == "page" && sameBytes(walked, png), "web page: title, address, and its first picture is the tile's")
        check(walkHTML.contains("Fish &amp; &lt;b&gt;chips&lt;/b&gt;") && walkHTML.contains("<a href=\"https://site.example/more\">more</a>") && !walkHTML.contains("javascript:") && !walkHTML.contains("<script"), "web page: words and links; nothing that could run")
        check(walkHTML.contains("src=\"Pictures/001.png\"") && walkPage?.missing == 2 && walkHTML.contains("site.example answered 404"), "web page: its picture beside it, and why another is missing")
        check(!PretendWeb.asked.contains("router.local"), "web page: nothing on the owner's own network is asked for")
        if let page = walkPage, let walked {   // drawn with macOS's own parts
            let view = PageView(page, folder: library.content(of: walked)), words = view.texts.map(\.string).joined(separator: "\n")
            check(words.contains("A walk") && words.contains("Fish & <b>chips</b> more") && words.contains("answered 404"), "Reader: title, words, and what is missing")
            let links = view.texts.compactMap(\.textStorage).flatMap { text in
                var found: [String] = []
                text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { link, _, _ in if let link = link as? URL { found.append(link.absoluteString) } }
                return found
            }
            check(links.contains("https://site.example/more") && !links.contains { $0.hasPrefix("javascript") }, "Reader: links, but none that run something")
            let sheet = #"[{"t":"table","c":[{"t":"tr","c":[{"t":"th","c":["Day"]},{"t":"th","c":["Way"]}]},{"t":"tr","c":[{"t":"td","c":["Monday"]},{"t":"td","c":["12 km"]}]}]},{"t":"ol","c":[{"t":"li","c":[" One ",{"t":"ul","c":[{"t":"li","c":["Inner"]}]}]},{"t":"li","c":["Two"]}]},{"t":"pre","c":["a\n  b"]}]"#
            var other = page
            other.content = (try? JSONDecoder().decode([Page.Node].self, from: Data(sheet.utf8))) ?? []
            let second = PageView(other, folder: library.content(of: walked)), text = second.texts.map(\.string)
            check(text.contains { $0.contains("Day\nWay\nMonday\n12 km\n1.\tOne\n•\tInner\n2.\tTwo") } && text.contains("a\u{2028}  b"), "Reader: a table, lists in lists, code (\(text))")
            check(second.texts.allSatisfy { $0.frame.height > 5 && $0.frame.width > 100 }, "Reader: everything has its place")
            check(second.documentView!.frame.height >= second.contentSize.height, "Reader: the whole page can be scrolled")
            let styled = #"[{"t":"h1","c":["Big"]},{"t":"h2","c":["Less"]},{"t":"h3","c":["Least"]},{"t":"p","c":["Plain ",{"t":"strong","c":["bold "]},{"t":"em","c":["leaning ",{"t":"strong","c":["both "]}]},{"t":"code","c":["code "]},{"t":"small","c":["small "]},{"t":"sup","c":["2"]}]},{"t":"blockquote","c":[{"t":"p","c":["Said"]}]},{"t":"pre","c":["let a = 1"]}]"#
            other.content = (try? JSONDecoder().decode([Page.Node].self, from: Data(styled.utf8))) ?? []
            let third = PageView(other, folder: library.content(of: walked)), all = third.texts.map(\.string).joined()
            check(["Big", "leaning both", "code", "let a = 1"].allSatisfy(all.contains), "Reader: a page with every style (\(all.count))")
            for (name, one) in [("words", view), ("a table and lists", second), ("every style", third)] { let fonts = Self.fonts(in: one); check(Self.areApples(fonts), "Reader: Apple's SF for all of it: \(name) (\(fonts.sorted()))") }
        } else { check(false, "Reader: a page to show") }

        PretendWeb.goneIsBack = true
        let mended: Page? = await withCheckedContinuation { back in library.complete(page: walked!) { back.resume(returning: $0) } }
        check(mended?.missing == 1 && fm.fileExists(atPath: library.content(of: walked!).appending(path: "Pictures/002.png").path) && library.page(of: walked!)?.missing == 1, "web page: Try Again gets what was missing")

        // A page without words, such as a map: only its own look
        let map = #"{"version":1,"url":"https://site.example/map","title":"Map","site":"S","content":[],"media":[],"original":{"html":"<h1>Map</h1>","root":[],"body":[],"sheets":[],"shadows":[],"files":[],"sprites":[],"fonts":[],"loaded":[],"width":900}}"#
        let bare = await drop("a page without words", pageDrag(map, "https://site.example/map")).first
        check(bare.flatMap { library.page(of: $0) }?.originalWidth == 900, "own look: a page that has only that")

        // Fonts as real sites describe them: names with signs left out, ranges with question marks, a format only Internet Explorer reads first
        let typeset = Original(html: "", root: [], body: [], sheets: [.init(url: nil, css: #"@font-face{font-family:Sans\ 3;src:url(a.eot);src:url(a.eot?x)format("eot"),url(a.woff)format("woff");unicode-range:u+00??,u+0131}@font-face{font-family:Sans\ 3;src:url(b.woff2);unicode-range:u+04??}"#)],
                           shadows: [], files: [], sprites: [], fonts: [.init(family: "\"Sans 3\"", weight: "400", style: "normal", range: "U+0-FF, U+131")], loaded: [], width: 800, quirks: nil)
        let fonts = await typeset.dressed(title: "Fonts", at: "https://site.example/", file: { "Original/" + $0.lastPathComponent }, text: { _ in nil })
        check(fonts.contains("Original/a.woff\"") && !fonts.contains("Original/a.eot") && !fonts.contains("Original/b.woff2"), "own look: the right file of a font (\(fonts.suffix(500)))")

        // The same page with its own look: styles that name other styles, a font in use and one not, an icon, a part with its own styles
        let looks = #","original":{"html":"<h1 class='a'>Own look</h1><img src='gist:0'><svg><g>gist-use:0#cat;</g></svg><script>document.title='ran'</script><x-box><template shadowrootmode='open'><style>gist-sheets:0</style><b>Inside</b></template></x-box>","root":[["class","dark"],["onclick","alert(1)"]],"body":[],"sheets":[{"url":"https://site.example/look/one.css"},{"css":"b { color: red }</style><script>1</script>"}],"shadows":[[{"css":"b { color: rgb(7, 8, 9) }"}]],"files":["https://site.example/tree.png"],"sprites":["https://site.example/look/icons.svg"],"fonts":[{"family":"\"Fine\"","weight":"400","style":"normal","range":"U+0-FF"}],"loaded":["https://site.example/look/back.png"],"width":1000}}"#
        let dressed = await drop("own look", pageDrag(String(pageJSON(walk, words, ["https://site.example/tree.png"]).dropLast()) + looks, walk)).first
        if let dressed, let page = library.page(of: dressed) {
            let place = library.content(of: dressed), html = (try? String(contentsOf: place.appending(path: Original.fileName), encoding: .utf8)) ?? ""
            let files = (try? fm.contentsOfDirectory(atPath: place.appending(path: Original.folder).path))?.sorted() ?? []
            check(page.originalWidth == 1000 && page.original == nil && files.count == 2 && files.contains { $0.hasSuffix(".woff2") }, "own look: its font and picture beside it, once, and only those in use (\(files))")
            check(!html.contains("<script>document") && !html.contains("</style><script") && !html.contains("onclick") && !html.contains("https://") && html.contains("default-src 'none'"), "own look: nothing that runs or asks for something")
            let window = PageWindowController(page, folder: place, complete: { $0(nil); return Progress() }, onClose: {})
            window.show(original: true)
            window.showWindow(nil)
            for _ in 0..<200 where !window.isShown { try await Task.sleep(for: .milliseconds(50)) }
            try await Task.sleep(for: .milliseconds(300))
            func ask(_ script: String) async -> String { (try? await window.web.evaluateJavaScript(script)).map { "\($0)" } ?? "nothing" }
            let seen = await ask("[getComputedStyle(document.querySelector('h1')).color, getComputedStyle(document.querySelector('x-box').shadowRoot.querySelector('b')).color, document.images[0].naturalWidth > 0, document.querySelectorAll('svg svg path').length, document.title].join(' | ')")
            check(seen == "rgb(1, 2, 3) | rgb(7, 8, 9) | true | 1 | A walk", "own look: drawn with its styles, picture and icon (\(seen))")
            check(window.window!.frame.width >= min(1000, NSScreen.main?.visibleFrame.width ?? 1000), "own look: as wide as it was in the browser")
            window.show(original: false)
            check(!window.isOriginal && window.window?.contentView === window.reader && window.reader?.texts.first?.string == "A walk", "own look: and back to Reader")
            window.close()
        } else { check(false, "own look: saved") }
        let own = await drop("post with its own look", postDrag(String(tweet("https://video.twimg.com/amplify_video/5/pl/main.m3u8?tag=1").dropLast()) + looks, "https://x.com/ada/status/5")).first
        if let own, let saved = library.post(of: own) { try await postChecks(saved, library.content(of: own)) } else { check(false, "post with its own look: saved") }

        func comic(_ name: String, _ count: Int) -> String {
            let leaves = (1...count).map { #"{"page":"https://site.example/\#(name)/\#($0)/","small":"https://site.example/small/\#($0)t.png"}"# }.joined(separator: ",")
            let links = (1...count).map { "<a href='https://site.example/\(name)/\($0)/'>\($0)</a>" }.joined()
            return String(pageJSON("https://site.example/\(name)/", #"{"t":"p","c":["By Ada"]},{"t":"div","c":[{"t":"gallery","direct":false,"items":[\#(leaves)]}]}"#, []).dropLast())
                + #","original":{"html":"<h1>Comic</h1>\#(links)<p style='height:3000px'></p>","root":[],"body":[],"sheets":[],"shadows":[],"files":[],"sprites":[],"fonts":[],"loaded":[],"width":900}}"#
        }
        for name in ["comic", "scripted"] {   // the picture is on each page; or all are listed for its scripts
            let read = await drop("comic, \(name)", pageDrag(comic(name, 6), "https://site.example/\(name)/")).first
            let leaves = read.flatMap(library.page)?.leaves ?? []
            check(leaves.map { $0.picture?.url ?? "" } == (1...6).map { "https://site.example/big/\(name)\($0).png" } && leaves.allSatisfy { $0.picture?.file != nil && $0.miniature?.file != nil },
                  "comic, \(name): the right picture behind each miniature (\(leaves.compactMap { $0.picture?.problem }.first ?? "no problem"))")
            guard let read, name == "comic", let page = library.page(of: read) else { continue }
            check(read.page == "comic" && (read.bytes ?? 0) > Int64(png.count) * 12, "comic: known as one, with its whole size")
            let window = PageWindowController(page, folder: library.content(of: read), complete: { $0(nil); return Progress() }, onClose: {})
            window.showWindow(nil)
            for _ in 0..<200 where !window.isShown { try await Task.sleep(for: .milliseconds(50)) }
            let view = window.reader!
            check(view.pictures.count == 12 && view.comicPages.count == 6, "comic: opens with its miniatures and pages (\(view.pictures.count), \(view.comicPages.count))")
            for _ in 0..<100 where !view.pictures.prefix(6).allSatisfy(\.isLoaded) { try await Task.sleep(for: .milliseconds(50)) }
            check(view.pictures.prefix(6).allSatisfy(\.isLoaded), "comic: its pictures come from the saved copy")
            view.pictures[3].action?()
            let at = view.comicPages[3].convert(CGPoint.zero, to: view.documentView).y - view.contentView.bounds.minY
            check(at >= 0 && at < view.contentSize.height && view.contentView.bounds.minY > 0, "comic: a click on a miniature goes to its page (\(at))")
            func press(_ code: UInt16, _ sign: String) {
                guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.window!.windowNumber, context: nil, characters: sign, charactersIgnoringModifiers: sign, isARepeat: false, keyCode: code) else { return }
                window.window?.sendEvent(key)
            }
            let there = view.contentView.bounds.minY
            press(124, String(UnicodeScalar(NSRightArrowFunctionKey)!))
            let next = view.contentView.bounds.minY
            press(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!))
            check(next > there && abs(view.contentView.bounds.minY - there) < 1, "comic: → and ← go between its pages (\(there), \(next), \(view.contentView.bounds.minY))")
            view.scroll(to: 0)
            press(49, " ")
            for _ in 0..<40 where view.contentView.bounds.minY == 0 { try await Task.sleep(for: .milliseconds(50)) }
            check(view.contentView.bounds.minY > 0, "Reader: space scrolls")
            // In its site's own look, a miniature opens the saved page too, not the site
            window.show(original: true)
            for _ in 0..<200 where !window.isShown { try await Task.sleep(for: .milliseconds(50)) }
            _ = try? await window.web.evaluateJavaScript("window.scrollTo(0, 400); document.querySelectorAll('a')[3].click(); 1")
            for _ in 0..<100 where window.leaves == nil { try await Task.sleep(for: .milliseconds(50)) }
            if let pages = window.leaves {
                func top(_ index: Int) -> CGFloat { pages.comicPages[index].convert(CGPoint.zero, to: pages.documentView).y - pages.contentView.bounds.minY }
                let first = top(3)
                check(window.window?.contentView === pages && pages.pictures.count == 6 && first >= 0 && first < pages.contentSize.height, "comic, own look: a miniature opens its saved page (\(first))")
                for _ in 0..<100 where !pages.comicPages[3].isLoaded { try await Task.sleep(for: .milliseconds(50)) }
                check(pages.comicPages[3].isLoaded, "comic, own look: the page is there to see")
                check(window.window?.toolbar?.items.first?.label == "Back", "comic, own look: a button back")
                let before = pages.contentView.bounds.minY
                press(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!))
                check(pages.contentView.bounds.minY < before, "comic, own look: ← goes to the page before (\(before), \(pages.contentView.bounds.minY))")
                press(53, "\u{1b}")
                try await Task.sleep(for: .milliseconds(300))
                let scrolled = (try? await window.web.evaluateJavaScript("window.scrollY")).map { "\($0)" } ?? "nothing"
                check(window.leaves == nil && window.isOriginal && window.window?.contentView === window.web && scrolled == "400" && window.window?.toolbar?.items.contains { $0.label == "Back" } == false,
                      "comic, own look: esc goes back to where it was (\(scrolled))")
            } else { check(false, "comic, own look: a miniature opens its saved page") }
            window.close()
        }
        check(Set(PretendWeb.referers) .isSuperset(of: ["https://site.example/comic/", "https://site.example/comic/2/"]), "comic: its pictures are asked for as from its pages")

        let span = ItemsGrid.all(from: IndexPath(item: 5, section: 0), to: IndexPath(item: 2, section: 0))
        check(span == Set((2...5).map { IndexPath(item: $0, section: 0) }), "⇧-click: everything between, backwards too")

        // Miniatures on several pages, opened at the second; the first fails at first
        let leavesOfTwo = (4...6).map { #"{"page":"https://site.example/comic/\#($0)/","small":"https://site.example/small/\#($0)t.png"}"# }.joined(separator: ",")
        let parted = pageJSON("https://site.example/long/?p=2", #"{"t":"gallery","direct":false,"items":[\#(leavesOfTwo)],"more":["https://site.example/long/?p=1","https://site.example/long/?p=3","https://elsewhere.example/long/"]}"#, [])
        PretendWeb.goneIsBack = false
        let partly = await drop("comic on several pages", pageDrag(parted, "https://site.example/long/?p=2")).first
        check(partly.flatMap(library.page)?.leaves.map { $0.picture?.url ?? "" } == (4...9).map { "https://site.example/big/comic\($0).png" } && partly.flatMap(library.page)?.more.count == 1, "comic on several pages: all in order; a page that failed is remembered")
        PretendWeb.goneIsBack = true
        let full: Page? = await withCheckedContinuation { back in library.complete(page: partly!) { back.resume(returning: $0) } }
        check(full?.leaves.map { $0.picture?.url ?? "" } == (1...9).map { "https://site.example/big/comic\($0).png" } && full?.missing == 0 && Set(full?.leaves.compactMap { $0.picture?.file } ?? []).count == 9, "comic on several pages: Try Again gets the rest (\(full?.leaves.count ?? 0), \(full?.missing ?? -1) missing)")

        // Large ones are only saved after a yes
        var questions: [(Int64, Bool)] = []
        let large = pageJSON(walk, #"{"t":"media","m":0},{"t":"media","m":1},{"t":"media","m":2},{"t":"media","m":3},{"t":"media","m":4},{"t":"media","m":5}"#, (1...6).map { "https://site.example/large/\($0).png" })
        library.onQuestion = { questions.append(($1, $2)); $3(false) }
        _ = await drop("large page, answered no", expecting: 0, pageDrag(large, walk))
        check(questions.count == 1 && questions[0].0 > 10_000_000, "large page: asked once, with its size (\(questions.map(\.0)))")
        library.onQuestion = { questions.append(($1, $2)); $3(true) }
        let kept = await drop("large page, answered yes", pageDrag(large, walk)).first
        check(questions.count == 2 && kept.flatMap(library.page)?.missing == 0, "large page: whole after a yes")
        library.onQuestion = { _, _, _, _ in questions.append((0, false)) }
        _ = library.save(from: { let board = NSPasteboard.withUniqueName(); board.clearContents(); pageDrag(large, walk)(board); return board }())
        for _ in 0..<200 where questions.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        let before = library.items.count
        library.declineAll()
        for _ in 0..<500 where library.saving > 0 { try await Task.sleep(for: .milliseconds(10)) }
        check(library.saving == 0 && library.items.count == before, "large page: quitting without an answer saves nothing and doesn't hang")

        let relinked = await dragOut("post", posted)
        check(relinked?.kind == .link && relinked?.url == address && relinked?.post == nil, "post dragged out: its link")
        let fake = await drop("post from another site", postDrag(json.replacingOccurrences(of: "www.reddit.com", with: "evil.example"), address))
        check(fake.first?.post == nil && fake.first?.url == address, "post from another site: only the link")
        let broken = await drop("post that can't be read", postDrag("{", address))
        check(broken.first?.post == nil && broken.first?.url == address, "post that can't be read: only the link")
        check(Post.customData(Data([1, 2, 3])).isEmpty && Post.customData(Data(repeating: 255, count: 40)).isEmpty, "damaged drag data: ignored")

        // Refusals
        _ = await drop("empty drag", expecting: 0) { _ in }
        problems = []
        _ = await drop("folder holding the library", expecting: 0) { $0.writeObjects([folder as NSURL]) }
        check(problems.count == 1, "folder holding the library: refused with a message")
        let left = try fm.contentsOfDirectory(atPath: root.appending(path: "Staging").path).filter { !$0.hasPrefix("Inbox") }
        check(left.isEmpty, "nothing half-saved left behind")

        // Quit and reopen
        let reopened = try Library(root: root)
        check(reopened.items == library.items && !library.items.isEmpty, "reopen: all \(library.items.count) items still there, same order")
        check(reopened.items.allSatisfy { $0.file == nil || fm.fileExists(atPath: reopened.fileURL(of: $0)!.path) }, "reopen: every file present")

        // The library's folder: readable names, changes from outside, moving
        func settle(_ done: () -> Bool) async { for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(50)) } }
        let names = try fm.contentsOfDirectory(atPath: library.itemsFolder.path)
        check(names.contains { $0.contains("Sunset.png") } && names.contains { $0.contains("An article worth keeping") } && names.allSatisfy { $0.hasPrefix("20") }, "library: folders are named after their date and title")
        check(page.first.map { fm.fileExists(atPath: library.content(of: $0).appending(path: "Link.webloc").path) } == true
              && streamed.flatMap { try? String(contentsOf: library.content(of: $0).appending(path: "Post.txt"), encoding: .utf8) }?.contains("Hi @bob") == true, "library: links and posts can be read without the app")
        let outside = library.items[1], outsideFolder = library.content(of: outside).deletingLastPathComponent(), aside = samples.appending(path: "Aside")
        try fm.moveItem(at: outsideFolder, to: aside)
        await settle { !library.items.contains(outside) }
        check(!library.items.contains(outside), "library: an item removed in Finder or on another Mac disappears")
        try fm.moveItem(at: aside, to: outsideFolder.deletingLastPathComponent().appending(path: "Renamed in Finder"))
        await settle { library.items.contains(outside) }
        check(library.items.contains(outside) && library.items[1] == outside && library.content(of: outside).path.contains("Renamed in Finder"), "library: one that arrives appears in its place, whatever its folder is called")
        try fm.copyItem(at: library.itemsFolder.appending(path: "Renamed in Finder"), to: library.itemsFolder.appending(path: "Renamed in Finder 2"))
        let doubled = try Library(root: folder.appending(path: "Doubled"), folder: library.itemsFolder)
        check(doubled.items == library.items, "library: a folder copied in Finder isn't shown twice")
        try fm.removeItem(at: library.itemsFolder.appending(path: "Renamed in Finder 2"))

        let drive = folder.appending(path: "Drive", directoryHint: .isDirectory)
        try fm.createDirectory(at: drive.appending(path: "Other things"), withIntermediateDirectories: true)
        let place = try LibraryFolder.place(in: drive)
        check(place.deletingLastPathComponent().path == drive.path, "library: gets a folder of its own where other things are")
        let wasThere = library.items, oldFolder = library.itemsFolder
        let moved: Result<URL, Error> = await withCheckedContinuation { back in library.move(to: place) { back.resume(returning: $0) } }
        check((try? moved.get()) == oldFolder && library.items == wasThere && library.itemsFolder == place, "library moved: everything is in the new folder")
        let movedFiles = library.items.compactMap(library.fileURL)
        check(movedFiles.allSatisfy { fm.fileExists(atPath: $0.path) }, "library moved: every file came along")
        check(movedFiles.allSatisfy { $0.path.hasPrefix(place.path) }, "library moved: the files in the new folder are used (\(movedFiles.first { !$0.path.hasPrefix(place.path) }?.path ?? "all"))")
        check(try LibraryFolder.read(oldFolder).count == wasThere.count, "library moved: the old folder is untouched")
        let after = await drop("text after the move") { $0.setString("Saved in the new place", forType: .string) }
        check(after.first.map { library.fileURL(of: $0)!.path.hasPrefix(place.path) } == true, "library moved: new things are saved there")
        check(try LibraryFolder.place(in: drive) == place && (try? LibraryFolder.place(in: drive, app: "someone.else")) == nil, "library: found again there, and refused to another version of the app")
        let again = try Library(root: folder.appending(path: "Second Mac"), folder: place)
        check(again.items == library.items, "library: a second Mac sees the same items")
        check((try? Library(root: folder.appending(path: "Third"), folder: folder.appending(path: "Not there"))) == nil, "library: a missing folder is reported, not replaced")

        // Added with the keys: links to files, and where things come from
        await captureChecks(library)
        try await kindChecks(library, Downloads(web))

        // Finding
        if let items = controller?.items {
            let ticket = await drop("picture with words", raw([("public.png", Self.photo(saying: "Boarding pass Lisbon"))])).first
            let start = Date()
            for _ in 0..<2400 where items.isReading { try await Task.sleep(for: .milliseconds(50)) }   // a new build's first time takes macOS about a minute
            check(!items.isReading, "search: everything was read (\(Int(Date().timeIntervalSince(start))) s)")
            /// What the window shows for this.
            func found(_ query: String) async -> [Item] {
                items.query = ""
                items.query = query
                try? await Task.sleep(for: .milliseconds(300))
                return items.shown
            }
            check(await found("simple possible").first?.kind == .text, "search: words in a text, in any order")
            check(await found("INVOICE 0042").contains { $0.title == "Invoice.pdf" }, "search: words in a PDF")
            check(await found("fish chips").contains { $0.id == walked?.id }, "search: words in a web page")
            check(await found("reader20").contains { $0.id == posted?.id }, "search: someone who answered a post")
            let seen = ticket.flatMap(library.fileURL).map(Search.look)
            let isBlind = seen?.words.isEmpty == true && seen?.problem != nil
            if isBlind, let problem = seen?.problem {   // GitHub's Macs are virtual, and macOS can't read pictures there
                lines.append("skip  search: words in a picture: this Mac can't read pictures (\(problem))")
            } else {
                check(await found("lisbon").map(\.id) == [ticket?.id].compactMap { $0 }, "search: words in a picture (\(seen.map { "\($0)" } ?? "no file"))")
            }
            check(await found("ete").first?.title == "Notes été 日本.txt", "search: without accents")
            check(await found("日本").first?.title == "Notes été 日本.txt", "search: in Japanese")
            check(await found("deep.txt").contains { $0.title == "Project" }, "search: a file in a folder")
            check(await found("nvoice").isEmpty, "search: not the middle of a word")
            check(await found("invoice").first?.title.hasPrefix("Invoice") == true, "search: what has it in its title comes first")
            check(await found("zucchini").map(\.title) == ["Moved.txt"], "search: words in a linked file")
            check(await found("zzzz").isEmpty, "search: nothing found")
            try draw("search-nothing", dark: false)
            _ = await found("invoice")
            try await Task.sleep(for: .seconds(1))   // previews
            try draw("search", dark: true)
            let new = await drop("text saved while searching") { $0.setString("Quite another thing", forType: .string) }.first
            items.query = ""
            check(items.shown.first?.id == new?.id && items.shown.count == library.items.count, "search: ended, everything is there again")
            for _ in 0..<200 where items.isReading { try await Task.sleep(for: .milliseconds(50)) }
            let kept = try fm.contentsOfDirectory(atPath: library.searchFolder.path).count
            check(kept == library.items.count, "search: remembers \(kept) of \(library.items.count) items, outside the library's folder")
            let second = Search(folder: library.searchFolder), began = Date()
            second.update(library.items.map { Search.Source(item: $0, content: library.content(of: $0)) })
            while second.isReading { try await Task.sleep(for: .milliseconds(5)) }
            if !isBlind { check(Date().timeIntervalSince(began) < 1, "search: nothing is read twice (\(Int(Date().timeIntervalSince(began) * 1000)) ms after reopening)") }   // pictures that couldn't be read are tried again
        }

        // Looks
        try await Task.sleep(for: .seconds(2))   // previews
        try draw("light", dark: false)
        try draw("dark", dark: true)

        let gone = library.items[0]
        library.delete([gone.id])
        let afterDelete = try Library(root: folder.appending(path: "After"), folder: library.itemsFolder)
        check(!library.items.contains(gone) && afterDelete.items == library.items, "delete: gone, the rest intact")
        if let items = controller?.items { try await folderChecks(library, items); try await previewChecks(library, items); try await cutChecks(library) }
    }

    // MARK: A post's window

    @MainActor private func postChecks(_ saved: Post, _ content: URL) async throws {
        check(saved.originalWidth == 1000 && saved.original == nil && fm.fileExists(atPath: content.appending(path: Original.fileName).path), "post: X's own look is beside it")
        func open(_ post: Post, _ folder: URL) -> PostWindowController {
            let window = PostWindowController(post, folder: folder, complete: { $0(nil); return Progress() }, onClose: {})
            window.showWindow(nil)
            return window
        }
        func said(_ view: NSView?) -> [String] { view.map { [$0.accessibilityLabel()].compactMap { $0 } + $0.subviews.flatMap(said) } ?? [] }
        let window = open(saved, content)
        window.show(original: false)
        let says = said(window.reader)
        check(["7 likes", "1 retweets", "2 replies", "9 views"].allSatisfy(says.contains), "post: its window shows the numbers")
        check(window.window?.toolbar != nil, "post: its window has the switch for X's own look")
        window.show(original: true)
        for _ in 0..<200 where !window.own.isShown { try await Task.sleep(for: .milliseconds(50)) }
        let seen = (try? await window.own.web.evaluateJavaScript("document.querySelector('h1').textContent + getComputedStyle(document.querySelector('h1')).color")).map { "\($0)" } ?? "nothing"
        check(window.isOriginal && window.window?.contentView === window.own.web && seen == "Own lookrgb(1, 2, 3)", "post: X's own look is shown (\(seen))")
        window.show(original: false)
        check(window.reader != nil && window.window?.contentView === window.reader, "post: and back to Reader")
        window.close()

        // Several large photos and a video below each other, as cameras make them: 12 megapixels each
        let folder = samples.appending(path: "Large post"), film = saved.main.media.first?.file ?? ""
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.copyItem(at: content.appending(path: film), to: folder.appending(path: "film.mp4"))
        for (n, size) in [(4000, 3000), (3000, 4000), (4000, 3000)].enumerated() { try Self.large(size.0, size.1).write(to: folder.appending(path: "\(n).jpg")) }
        var long = saved
        long.originalWidth = nil
        long.main.media = (0..<3).map { Post.Media(kind: .photo, url: "", file: "\($0).jpg") } + [Post.Media(kind: .video, url: "", file: "film.mp4", width: 160, height: 90)]
        long.replies = (0..<20).map { _ in saved.replies[0] }
        let many = open(long, folder)
        guard let view = many.reader, let inside = many.window else { return check(false, "post with several pictures: opens") }
        check(inside.toolbar?.items.contains { $0.itemIdentifier == OriginalLook.item } == false, "post without X's own look: no switch")
        try await Task.sleep(for: .milliseconds(600))
        let places = (view.pictures as [NSView] + view.films as [NSView]).map { $0.convert($0.bounds, to: view.paper) }
        check(places.count == 4 && zip(places, places.dropFirst()).allSatisfy { $0.maxY < $1.minY } && places.allSatisfy { $0.height > 200 && $0.height <= 560 }, "post with several pictures: below each other, each fits the window (\(places.map { Int($0.height) }))")
        try draw("post", dark: false, in: inside, size: nil)
        // As a fast hand scrolls, 60 times a second. What counts is how long the app is busy each time: over 16 ms can be seen.
        /// Each step's milliseconds, and how long the app was held up after one at most.
        func scroll(_ view: NSScrollView, in window: NSWindow, _ step: () -> Void = {}) async throws -> (middle: Double, most: Double, late: Double) {
            var busy: [Double] = [], late = 0.0, top: CGFloat = 0
            while top < (view.documentView?.frame.height ?? 0) - view.contentSize.height {
                top += 40
                let start = CACurrentMediaTime()
                view.contentView.scroll(to: CGPoint(x: 0, y: min(top, view.documentView!.frame.height - view.contentSize.height)))
                view.reflectScrolledClipView(view.contentView)
                window.displayIfNeeded()
                CATransaction.flush()
                let end = CACurrentMediaTime()
                busy.append((end - start) * 1000)
                try await Task.sleep(for: .milliseconds(12))
                late = max(late, (CACurrentMediaTime() - end) * 1000 - 12)
                step()
            }
            return (busy.sorted()[busy.count / 2], busy.max()!, late)
        }
        // GitHub's Macs aren't equally fast. So first the least there can be: as many pictures and labels, and nothing else.
        let plainWindow = NSWindow(contentRect: inside.frame, styleMask: [.titled], backing: .buffered, defer: false), plain = NSScrollView(frame: view.bounds), paper = Paper()
        plainWindow.isReleasedWhenClosed = false
        plain.hasVerticalScroller = true
        paper.frame = CGRect(x: 0, y: 0, width: view.contentSize.width, height: view.paper.frame.height)
        for place in places {
            let one = NSImageView(frame: place), image = NSImage(size: CGSize(width: place.width, height: place.height), flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true }
            image.cacheMode = .always
            one.image = image
            paper.addSubview(one)
        }
        for n in 0..<80 { let label = NSTextField(labelWithString: "Label \(n)"); label.setFrameOrigin(CGPoint(x: 20 + 200 * CGFloat(n % 2), y: places[3].maxY + 40 * CGFloat(n / 2))); paper.addSubview(label) }
        plain.documentView = paper
        plainWindow.contentView = plain
        plainWindow.orderFront(nil)
        try await Task.sleep(for: .milliseconds(300))
        var least = try await scroll(plain, in: plainWindow)
        var seenPictures = Set<Int>()
        var times = try await scroll(view, in: inside) {
            for (n, picture) in view.pictures.enumerated() where picture.isLoaded && view.contentView.bounds.contains(CGPoint(x: 100, y: places[n].midY)) { seenPictures.insert(n) }
        }
        check(view.contentView.bounds.maxY >= view.paper.frame.height - 1 && seenPictures == [0, 1, 2], "post with several pictures: scrolls to its end, and every picture is there in time (\(seenPictures.count) of 3)")
        func ms(_ value: Double) -> String { String(format: "%.1f", value) }
        // Others use the same Mac, which only ever makes it slower. So when it seems slow, twice more, all pictures read anew: a slow view stays slow.
        for _ in 0..<2 where times.middle >= max(8, least.middle * 1.5 + 2) || times.most >= 100 {
            print("scrolling, once more: \(ms(times.middle)) ms, at most \(Int(times.most)); plain \(ms(least.middle))")
            view.pictures.forEach { $0.unload() }
            view.scroll(to: 0)
            try await Task.sleep(for: .seconds(1))
            least = try await scroll(plain, in: plainWindow)
            times = try await scroll(view, in: inside)
        }
        plainWindow.close()
        check(times.middle < max(8, least.middle * 1.5 + 2) && times.most < 100, "post with several pictures: scrolling is smooth (mostly \(ms(times.middle)) ms a step, at most \(Int(times.most)); the app then held up for at most \(Int(times.late)) ms. With nothing but pictures and labels, this Mac takes \(ms(least.middle)), at most \(Int(least.most)))")
        view.scroll(to: places[3].minY - 60)
        try await Task.sleep(for: .milliseconds(800))
        try draw("post-film", dark: true, in: inside, size: nil)
        let before = view.contentView.bounds.minY
        view.update(long)
        check(view.contentView.bounds.minY == before, "post: stays where it is when something missing has arrived")
        many.close()
    }

    /// A photo with much to unpack.
    private static func large(_ width: Int, _ height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32)!
        let bytes = rep.bitmapData!
        for y in 0..<height {
            let row = bytes + y * width * 4
            memset(row, Int32(60 + y * 160 / height), width * 4)
            for x in stride(from: 0, to: width, by: 7) { row[x * 4] = UInt8(truncatingIfNeeded: x &* 31 &+ y &* 17) }
            for x in 0..<width { row[x * 4 + 3] = 255 }
        }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])!
    }

    // MARK: Folders and hiding

    @MainActor private func folderChecks(_ library: Library, _ items: ItemsViewController) async throws {
        func settle() async { try? await Task.sleep(for: .milliseconds(400)) }
        func again(_ name: String) throws -> Library { try Library(root: folder.appending(path: name), folder: library.itemsFolder) }
        func tile(_ id: UUID) -> ItemTile? {
            guard let index = items.shown.firstIndex(where: { $0.id == id }) else { return nil }
            let path = IndexPath(item: index, section: 0)
            items.grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
            items.grid.layoutSubtreeIfNeeded()
            return items.grid.item(at: path) as? ItemTile
        }
        func view(_ id: UUID) -> TileView? { tile(id)?.view as? TileView }
        let before = items.shown.map(\.id), pictured = library.items.filter { $0.file?.hasSuffix(".png") == true || $0.page != nil }
        guard pictured.count > 4 else { return check(false, "folders: enough to put in") }
        let three = Array(pictured.prefix(3)), ids = three.map(\.id)
        guard let trip = library.makeFolder(of: ids, named: "Trip") else { return check(false, "folder: made") }
        await settle()
        let expected = before.flatMap { $0 == ids[0] ? [trip, $0] : [$0] }
        check(items.shown.map(\.id) == expected, "folder: in the place of the newest in it; All still has everything")
        check(view(trip)?.detail.stringValue == "Folder · 3 items" && view(trip).map { if case .folder(let inside) = $0.card.content { inside.count == 3 } else { false } } == true, "folder: a stack that says how many are in it (\(view(trip)?.detail.stringValue ?? "no tile"))")
        try await Task.sleep(for: .seconds(1))   // previews
        try draw("folder", dark: false)
        let second = try again("Folders 1")
        check(second.items == library.items && second.entries(of: trip).map(\.id) == ids, "folder: the same after reopening and on another Mac")

        library.put([pictured[3].id], in: trip)
        check(library.entries(of: trip).count == 4, "folder: one more goes in")
        library.put([pictured[3].id], in: nil)
        check(items.shown.map(\.id) == expected && library.entries(of: trip).map(\.id) == ids, "folder: and out")

        // Folders in folders
        let outline = controller!.sidebar.outline
        func rows() -> [String] { (0..<outline.numberOfRows).map { row in String(repeating: "-", count: outline.level(forRow: row)) + ((outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? "?") } }
        if let other = library.makeFolder(of: [ids[0]], named: "Other", in: trip), let deep = library.makeFolder(of: [ids[1]], named: "Deep", in: other) {
            check(library.places[ids[0]] == other && library.entries(of: trip).map(\.id) == [other, ids[2]], "folder: an item is in one folder at a time")
            check(library.folderTree.map(\.folder.id) == [trip, other, deep] && library.folderTree.map(\.depth) == [0, 1, 2] && library.above(ids[1]) == [deep, other, trip], "folders in folders, as deep as you like")
            check(items.shown.map(\.id) == expected, "folders in folders: All has every item, and only the outermost folder")
            library.put([trip], in: deep)
            library.put([trip], in: trip)
            check(library.folderTree.map(\.depth) == [0, 1, 2] && !library.canPut(other, in: deep), "a folder doesn't go into itself, nor into one in it")
            check(try again("Folders 4").folderTree.map(\.folder.id) == [trip, other, deep], "folders in folders: the same after reopening")
            await settle()
            check(rows() == ["All", "Trip"], "sidebar: All, and the folders (\(rows()))")
            items.go(to: deep)
            await settle()
            check(rows() == ["All", "Trip", "-Other", "--Deep"] && outline.selectedRow == 3 && items.shown.map(\.id) == [ids[1]], "sidebar: shows where the open folder is (\(rows()), \(outline.selectedRow))")
            try draw("sidebar", dark: false)
            try draw("sidebar-dark", dark: true)
            outline.selectRowIndexes([1], byExtendingSelection: false)
            check(items.inside == trip && Set(items.shown.map(\.id)) == [other, ids[2]], "sidebar: choosing a folder opens it")
            library.hide([trip], true)
            await settle()
            check((0..<4).map { (outline.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.isHidden } == [false, true, true, true], "sidebar: a hidden folder's name is blurred, and those in it")
            check(view(ids[2])?.isVeiled == false, "hidden folder: open, what is in it can be seen")
            items.go(to: nil)
            await settle()
            check(ids.allSatisfy { view($0)?.isVeiled == true } && view(pictured[3].id)?.isVeiled == false, "hidden folder: what is in it is blurred in All, however deep")
            try draw("sidebar-hidden", dark: false)
            library.hide([trip], false)
            library.delete([other])
            check(library.places[deep] == trip && library.places[ids[0]] == trip && library.places[ids[1]] == deep, "a folder in a folder deleted: what was in it is in the one around it")
            library.moveUp([ids[1]])
            check(library.places[ids[1]] == trip, "out of a folder: into the one around it")

            // What two Macs can do to each other
            let record = library.content(of: library.items.first { $0.id == deep }!).deletingLastPathComponent().appending(path: "item.json"), kept = try Data(contentsOf: record)
            var looped = try JSONDecoder().decode(Item.self, from: kept)
            looped.entries = [trip]
            try JSONEncoder().encode(looped).write(to: record)
            let knot = try again("Folders 5")
            check(Set(knot.folderTree.map(\.folder.id)) == [trip, deep], "two folders in each other: both can still be reached")
            try kept.write(to: record)
            library.delete([deep])
        } else { check(false, "folders in folders: made") }
        library.rename(trip, "Lisbon")
        check(try again("Folders 2").items.first { $0.id == trip }?.title == "Lisbon" && view(trip)?.name.stringValue == "Lisbon", "folder: renamed")
        library.save([.text("Straight into the folder", rich: nil)], into: trip)
        for _ in 0..<500 where library.saving > 0 { try await Task.sleep(for: .milliseconds(10)) }
        let straight = library.items.first { $0.title == "Straight into the folder" }
        check(straight.map { library.places[$0.id] == trip } == true && items.shown.contains { $0.id == straight?.id }, "folder: what was dropped on it is in it, and in All")

        // Inside it
        if let index = items.shown.firstIndex(where: { $0.id == trip }) { items.grid.onOpen(IndexPath(item: index, section: 0)) }
        await settle()
        check(items.inside == trip && Set(items.shown.map(\.id)) == Set(ids + [straight?.id].compactMap { $0 }) && controller?.window?.title == "Lisbon", "folder: opens, and the window has its name")
        try draw("folder-open", dark: true)
        items.grid.onEscape()
        check(items.inside == nil && items.shown.map(\.id).filter { $0 != straight?.id } == expected && controller?.window?.title != "Lisbon", "folder: esc leads back")

        // How much is left of a page of text, and of a picture that is black on one side and white on the other
        func range(_ draw: () -> Void) -> Int {
            let size = CGSize(width: 200, height: 150)
            guard let image = Blur.picture(size, strength: 90, fill: .white, isClosed: true, film: .systemGray.withAlphaComponent(0.35), draw)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 255 }
            let rep = NSBitmapImageRep(cgImage: image), all = (0..<rep.pixelsWide).flatMap { x in (0..<rep.pixelsHigh).map { y in Int((rep.colorAt(x: x, y: y)?.redComponent ?? 0) * 255) } }
            return (all.max() ?? 255) - (all.min() ?? 0)
        }
        let words = range { NSColor.black.setFill(); for y in stride(from: 10, to: 80, by: 14) { CGRect(x: 10, y: CGFloat(y), width: 120, height: 9).fill() } }
        let halves = range { NSColor.black.setFill(); CGRect(x: 0, y: 0, width: 100, height: 150).fill() }
        check(words < 30 && halves < 120, "the blur: only a soft mix of colours is left (\(words), \(halves) of 255)")

        // Hiding
        let secret = pictured[3], record = library.content(of: secret).deletingLastPathComponent().appending(path: "item.json")
        func date() -> Date? { (try? fm.attributesOfItem(atPath: record.path))?[.modificationDate] as? Date }
        let old = date()
        func choose(_ id: UUID) { if let index = items.shown.firstIndex(where: { $0.id == id }) { items.grid.deselectAll(nil); items.grid.selectItems(at: [IndexPath(item: index, section: 0)], scrollPosition: []) } }
        func chosen() -> [UUID] { items.grid.selectionIndexPaths.map { items.shown[$0.item].id } }
        choose(secret.id)
        library.hide([secret.id], true)
        await settle()
        check(chosen() == [secret.id] && tile(secret.id)?.isSelected == true, "hidden: still selected, to show it again")
        library.put([pictured[4].id], in: trip)
        await settle()
        check(chosen() == [secret.id], "what is selected stays so when other things move")
        library.put([pictured[4].id], in: nil)
        await settle()
        check(view(secret.id)?.isVeiled == true && view(secret.id)?.name.isHidden == true && view(secret.id)?.detail.isHidden == true, "hidden: its tile is blurred, its words too")
        check(view(secret.id)?.toolTip == nil && view(secret.id)?.accessibilityLabel() == "Hidden item", "hidden: nothing says what it is")
        check(try again("Folders 3").items.first { $0.id == secret.id }?.isHidden == true, "hidden: stays hidden after reopening")
        check(date().flatMap { now in old.map { abs(now.timeIntervalSince($0)) < 0.1 } } == true, "hidden: its record keeps its date, by which edited texts are known")
        let all = items.shown, text = all.first { $0.kind == .text }, color = all.first { $0.kind == .color }, link = all.first { $0.kind == .link && $0.post == nil && $0.page == nil }
        let some = [text, color, link].compactMap { $0?.id }
        library.hide(some + [trip], true)
        await settle()
        check(view(trip)?.accessibilityLabel() == "Hidden folder", "hidden: a folder too")
        /// The sharpest edge in what its card really shows, of 255: the eye sees what the marks don't tell.
        func edge(_ id: UUID?) -> Int? {
            guard let card = id.flatMap({ view($0) })?.card, let image = card.bitmapImageRepForCachingDisplay(in: card.bounds) else { return nil }
            card.cacheDisplay(in: card.bounds, to: image)
            func grey(_ x: Int, _ y: Int) -> Int? { image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map { Int(($0.redComponent + $0.greenComponent + $0.blueComponent) * 85) } }
            var most = 0
            for y in stride(from: image.pixelsHigh / 10, to: image.pixelsHigh * 9 / 10, by: 3) {
                var last: Int?
                for x in image.pixelsWide / 10..<image.pixelsWide * 9 / 10 {
                    let now = grey(x, y)
                    if let now, let last { most = max(most, abs(now - last)) }
                    last = now
                }
            }
            return most
        }
        let veiled = items.shown.filter { view($0.id)?.isVeiled == true }, open = items.shown.first { $0.kind == .text && view($0.id)?.isVeiled == false }
        let edges = veiled.compactMap { edge($0.id) }, plain = edge(open?.id) ?? 0
        check(edges.count >= 5 && edges.allSatisfy { $0 < 8 } && plain > 40, "hidden: nothing on the tiles themselves can be made out (\(edges), a shown text \(plain))")
        check(straight.flatMap { view($0.id) }?.isVeiled == true, "hidden: what is in a hidden folder is blurred in All")
        try draw("hidden", dark: false)
        try draw("hidden-dark", dark: true)
        items.query = "straight folder"
        await settle()
        check(straight.flatMap { view($0.id) }?.isVeiled == true, "hidden: what is in a hidden folder is blurred when it's found")
        library.hide(some + [trip, secret.id], false)
        await settle()
        check(straight.flatMap { view($0.id) }?.isVeiled == false, "shown again: everything can be seen")
        items.query = "lisbon"
        await settle()
        check(items.shown.contains { $0.id == trip }, "search: finds folders by their name")
        items.query = ""
        await settle()
        check(view(secret.id)?.name.isHidden == false && view(secret.id)?.toolTip != nil && library.items.allSatisfy { !$0.isHidden }, "shown again: with its words")

        library.delete([trip])
        check(items.shown.filter { $0.id != straight?.id }.map(\.id) == before && library.items.contains { $0.id == straight?.id }, "folder deleted: what was in it is where it was")
    }

    // MARK: Notes, what is added at once, and the preview

    /// Taking parts out of pages, posts, texts and things added at once, and putting them back.
    @MainActor private func cutChecks(_ library: Library) async throws {
        func settle(_ ms: Int = 500) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func now(_ id: UUID) -> Item? { library.items.first { $0.id == id } }
        /// Before each step: what is undone at once usually ends with the click or key it began with. Here there are none.
        func next(_ window: NSWindow?) {
            guard let manager = window?.undoManager else { return }
            while manager.groupingLevel > 0 { manager.endUndoGrouping() }
            manager.beginUndoGrouping()   // ended by `undo`, or here
        }
        let calm = Dust.isCalm
        Dust.isCalm = { false }   // on GitHub's Macs nothing moves
        defer { Dust.isCalm = calm }
        func add(_ things: [Dropped]) async -> [Item] {
            let before = Set(library.items.map(\.id))
            library.save(things, together: Extras())
            for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            return library.items.filter { !before.contains($0.id) }
        }
        let content = #"[{"t":"div","k":2,"c":["Loose words ",{"t":"strong","k":9,"c":["here"]},{"t":"p","k":3,"c":["One"]},{"t":"p","k":4,"c":["Two and more"]},{"t":"ul","k":10,"c":[{"t":"li","k":11,"c":["Apples"]},{"t":"li","k":12,"c":["Pears"]}]},{"t":"div","k":5,"c":[{"t":"p","k":6,"c":["Deep"]}]},{"t":"p","k":7,"c":["Last"]}]}]"#
        let html = #"<main data-gist="1"><div data-gist="2">Loose words <strong data-gist="9">here</strong><p data-gist="3" style="height:60px">One</p><p data-gist="4">Two and more</p><ul data-gist="10"><li data-gist="11">Apples</li><li data-gist="12">Pears</li></ul><div data-gist="5" style="border:1px solid red"><p data-gist="6" style="height:60px">Deep</p></div><p data-gist="7">Last</p></div></main>"#
        func page(_ content: String, _ html: String, _ name: String) throws -> Page {
            let original = String(decoding: try JSONEncoder().encode(html), as: UTF8.self)
            return try JSONDecoder().decode(Page.self, from: Data(#"{"version":1,"url":"https://site.example/\#(name)","title":"\#(name)","site":"S","titleInside":true,"content":\#(content),"media":[],"original":{"html":\#(original),"root":[],"body":[],"sheets":[],"shadows":[],"files":[],"sprites":[],"fonts":[],"loaded":[],"width":700}}"#.utf8))
        }
        guard let saved = await add([.page(try page(content, html, "Cut"))]).first, let whole = library.page(of: saved) else { return check(false, "parts: a page to take them out of") }
        let window = PageWindowController(whole, folder: library.content(of: saved), cut: nil, keep: { library.cut($0, of: saved.id) }, complete: { $0(nil); return Progress() }, onClose: {})
        window.show(original: false)
        window.showWindow(nil)
        await settle()
        func words() -> String { window.reader?.texts.map(\.string).joined(separator: "\n") ?? "none" }
        /// Where these words are, in the reader.
        func place(_ part: String, in view: PartsView? = nil) -> CGPoint? {
            guard let view = view ?? window.reader else { return nil }
            func all(_ one: NSView) -> [Words] { (one as? Words).map { [$0] } ?? one.subviews.flatMap(all) }
            for text in all(view.whole) {
                let range = (text.string as NSString).range(of: part)
                guard range.length > 0, let manager = text.layoutManager, let container = text.textContainer else { continue }
                let rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
                return view.convert(CGPoint(x: rect.midX, y: rect.midY), from: text)
            }
            return nil
        }
        check(window.window?.toolbar?.items.contains { $0.itemIdentifier == Cutter.button } == true, "parts: a button for it")
        window.removeParts(nil)
        check(window.cutter.isOn && window.window?.subtitle == Cutter.says && window.window?.firstResponder === window.cutter.layer, "parts: the window says what to do")
        let height = window.reader?.whole.frame.height ?? 0
        next(window.window)
        if let point = place("One"), let layer = window.cutter.layer {
            layer.take(at: point)
            await settle(100)
            next(window.window)
            let dust = Dust.last
            check(dust != nil && dust?.superview === layer, "Reader: the part turns to dust")
            try draw("cut-closing", dark: false, in: window.window, size: nil)
            await settle(1500)
            check((dust?.drawn ?? 0) > 5 && dust?.superview == nil && layer.subviews.count == 1 && window.reader?.subviews.contains { $0 is Closing } == false, "Reader: then it's gone, and so is the dust (\(dust?.drawn ?? 0) pictures)")
        }
        check(!words().contains("One") && words().contains("Two and more") && (window.reader?.whole.frame.height ?? 0) < height, "Reader: a paragraph taken out, and the page is shorter (\(height), \(window.reader?.whole.frame.height ?? 0))")
        check(now(saved.id)?.cut == [["3"]] && library.page(of: saved)?.plainText.contains("One") == true, "Reader: remembered, and nothing is deleted (\(now(saved.id)?.cut ?? []))")
        if let point = place("Loose"), let layer = window.cutter.layer { layer.take(at: point); await settle(300); next(window.window) }
        check(now(saved.id)?.cut?.last == ["words:2:Loose words here"] && !words().contains("Loose") && words().contains("Two and more"), "Reader: words that stand between other parts (\(now(saved.id)?.cut?.last ?? []))")
        if let point = place("Apples"), let layer = window.cutter.layer { layer.take(at: point); await settle(300); next(window.window) }
        check(!words().contains("Apples") && words().contains("•\tPears"), "Reader: one line of a list (\(words()))")

        // The same in the site's own look, and the other way round
        func ask(_ script: String) async -> String { (try? await window.web.evaluateJavaScript(script)).map { "\($0)" } ?? "nothing" }
        func tall(_ part: Int) async -> Double { Double(await ask("document.querySelector('[data-gist=\"\(part)\"]').getBoundingClientRect().height")) ?? -1 }
        window.show(original: true)
        for _ in 0..<200 where !window.isShown { try await Task.sleep(for: .milliseconds(50)) }
        await settle()
        let gone = (await tall(3), await tall(11), await tall(9), await tall(4), await tall(12))
        check(gone.0 == 0 && gone.1 == 0 && gone.2 == 0 && gone.3 > 5 && gone.4 > 5, "own look: the same parts are gone (\(gone))")
        check(window.cutter.isOn && window.cutter.layer?.superview === window.web, "own look: still choosing")
        let long = Double(await ask("document.querySelector('main').getBoundingClientRect().height")) ?? 0
        let deep = (await ask("(r => r.left + r.width / 2 + ' ' + (r.top + r.height / 2))(document.querySelector('[data-gist=\"6\"]').getBoundingClientRect())")).split(separator: " ").compactMap { Double($0) }
        if deep.count == 2, let layer = window.cutter.layer {
            layer.take(at: CGPoint(x: deep[0] * window.web.pageZoom, y: deep[1] * window.web.pageZoom))
            await settle(1800)
        }
        let short = Double(await ask("document.querySelector('main').getBoundingClientRect().height")) ?? 0
        check(now(saved.id)?.cut?.count == 4 && now(saved.id)?.cut?.last?.contains("6") == true, "own look: a part taken out (\(now(saved.id)?.cut?.last ?? []))")
        check(short <= long - 60 && short > 0, "own look: the page closes up (\(long), \(short))")
        window.show(original: false)
        await settle()
        check(!words().contains("Deep") && words().contains("Last"), "Reader: that part is gone there too (\(words()))")
        window.window?.undoManager?.undo()
        await settle(200)
        check(words().contains("Deep") && !words().contains("Apples") && now(saved.id)?.cut?.count == 3, "⌘Z puts the last one back")
        window.window?.undoManager?.redo()
        await settle(200)
        check(!words().contains("Deep"), "⇧⌘Z takes it out again")
        next(window.window)
        window.restoreParts(nil)
        await settle(200)
        check(["Loose words here", "One", "Apples", "Deep"].allSatisfy(words().contains) && now(saved.id)?.cut == nil, "Restore All puts everything back")
        window.cutter.layer?.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        check(!window.cutter.isOn && window.cutter.layer == nil && window.window?.subtitle == "S", "esc: done")
        window.close()

        // Saved before every part had a number: each look by itself
        func bare(_ text: String, _ pattern: String) -> String { text.replacingOccurrences(of: pattern, with: "", options: .regularExpression) }
        if let old = await add([.page(try page(bare(content, #","k":\d+"#), bare(html, #" data-gist="\d+""#), "Old"))]).first, let whole = library.page(of: old) {
            let view = PageView(whole, folder: library.content(of: old))
            view.layoutSubtreeIfNeeded()
            var found: CutPart?
            if let point = place("Two and", in: view) { view.part(at: point) { found = $0 } }
            view.show(without: [found?.names ?? []])
            let text = view.texts.map(\.string).joined()
            check(found != nil && !text.contains("Two and") && text.contains("One") && text.contains("Deep"), "a page saved before parts had numbers: they can be taken out too (\(found?.names ?? []))")
        } else { check(false, "a page saved before parts had numbers") }

        // A comic's pages, in both looks
        func leaf(_ n: Int) -> Page.Leaf { Page.Leaf(page: "https://site.example/c/\(n)/", small: nil, picture: Post.Media(kind: .photo, url: "", file: "x.png"), miniature: nil) }
        var comic = whole
        comic.content = (try? JSONDecoder().decode([Page.Node].self, from: Data(#"[{"t":"p","k":1,"c":["By Ada"]},{"t":"gallery","items":[]}]"#.utf8))) ?? []
        comic.leaves = (1...4).map(leaf)
        let pages = PageView(comic, without: [["page:https://site.example/c/2/"]], folder: library.content(of: saved))
        check(pages.comicPages.count == 3 && pages.pictures.count == 6, "a comic: a page taken out, and its miniature (\(pages.comicPages.count), \(pages.pictures.count))")

        // A post
        func entry(_ n: Int, _ text: String, _ media: [Post.Media] = []) -> Post.Entry { Post.Entry(author: .init(name: "Ada", handle: "@ada"), text: text, media: media, url: "https://x.com/ada/status/\(n)") }
        let photo = Post.Media(kind: .photo, url: "https://site.example/a.png", width: 200, height: 100)
        let post = Post(site: .x, url: "https://x.com/ada/status/1", main: entry(1, "The post", [photo, photo]), quote: entry(2, "The quoted one"), replies: [entry(3, "First answer"), entry(4, "Second answer")])
        let view = PostView(post, folder: library.content(of: saved)) {}
        let fonts = Self.fonts(in: view)
        check(Self.areApples(fonts), "post: Apple's SF for all of it (\(fonts.sorted()))")
        func said() -> String { func all(_ one: NSView) -> [String] { (one as? Words).map { [$0.string] } ?? one.subviews.flatMap(all) }; return all(view.whole).joined(separator: "|") }
        view.layoutSubtreeIfNeeded()
        var names: [String] = []
        if let point = place("First answer", in: view) {
            view.part(at: point) { names += $0?.names ?? [] }
            view.part(at: CGPoint(x: point.x, y: point.y - 30)) { names += $0?.names ?? [] }
        }
        check(names == ["text:3", "post:3"], "a post: an answer's words, or the whole answer (\(names))")
        let before = said()
        view.show(without: [["post:3"], ["media:1:2"], ["post:2"]])
        let after = said()
        check(before.contains("First answer") && !after.contains("First answer") && !after.contains("quoted") && after.contains("Second answer") && after.contains("The post"), "a post: an answer and the quoted one taken out (\(after))")
        check(after.components(separatedBy: "couldn").count == before.components(separatedBy: "couldn").count, "a post: nothing said that isn't so")
        view.show(without: [["text:1"]])
        check(!said().contains("The post") && said().contains("First answer"), "a post: only its words")

        // A text: passages
        let rich = NSMutableAttributedString(string: "Apples are red. Pears are green. Plums are blue.", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 13), range: NSRange(location: 0, length: 6))
        let wrapper = FileWrapper(regularFileWithContents: rich.rtf(from: NSRange(location: 0, length: rich.length)) ?? Data())
        wrapper.preferredFilename = "Text.rtf"
        guard let text = await add([.text(rich.string, rich: wrapper)]).first, let controller else { return check(false, "a text to take a passage out of") }
        let main = library.content(of: text), file = main.appending(path: "Text.txt")
        func plain() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "none" }
        let preview = PreviewWindowController(library: library)
        let onChange = library.onChange
        library.onChange = { onChange(); preview.refresh() }
        defer { library.onChange = onChange; preview.window?.close() }
        _ = controller
        preview.show(text.id, among: [text.id])
        await settle()
        func shown() -> PreviewText? {
            func look(_ view: NSView) -> PreviewText? { view as? PreviewText ?? view.subviews.lazy.compactMap(look).first }
            return preview.window?.contentView.flatMap(look)
        }
        preview.removeParts(nil)
        next(preview.window)
        shown()?.setSelectedRange((rich.string as NSString).range(of: "Apples are red. "))
        if let delete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: preview.window?.windowNumber ?? 0, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51) { preview.window?.sendEvent(delete) }
        await settle(200)
        let bold = (try? NSAttributedString(url: main.appending(path: "Text.rtf"), options: [:], documentAttributes: nil))?.string
        check(plain() == "Pears are green. Plums are blue." && bold == plain() && shown()?.string == plain(), "a text: a passage taken out, in both its versions (\(plain()))")
        check(now(text.id)?.title == "Pears are green. Plums are blue." && now(text.id)?.cut != nil && fm.fileExists(atPath: main.deletingLastPathComponent().appending(path: "Whole/Text.txt").path), "a text: its tile follows, and how it was is kept")
        let board = now(text.id).flatMap(library.pasteboardWriter) as? NSPasteboardItem
        check(board?.types.contains(.rtf) == true && board?.string(forType: .string) == plain(), "a text: dragged out as it is now, still formatted")
        shown()?.setSelectedRange((plain() as NSString).range(of: " Plums are blue."))
        next(preview.window)
        shown()?.cutSelection()
        check(plain() == "Pears are green.", "a text: and another one")
        preview.window?.undoManager?.undo()
        check(plain() == "Pears are green. Plums are blue." && shown()?.string == plain(), "a text: ⌘Z puts it back (\(plain()))")
        preview.window?.undoManager?.undo()
        check(plain() == rich.string && now(text.id)?.cut == nil && now(text.id)?.title == text.title && !fm.fileExists(atPath: main.deletingLastPathComponent().appending(path: "Whole").path), "a text: and then it's whole again (\(plain()))")
        preview.window?.undoManager?.redo()
        check(plain() == "Pears are green. Plums are blue.", "a text: ⇧⌘Z")
        next(preview.window)
        preview.restoreParts(nil)
        check(plain() == rich.string && shown()?.string == rich.string, "a text: Restore All")
        try draw("cut-text", dark: false, in: preview.window, size: nil)

        // Things added at once
        let some = await add([.text("Keep me", rich: nil), .text("Not me", rich: nil), .text("Me neither", rich: nil)])
        if let group = some.first(where: \.isGroup), let unwanted = some.first(where: { $0.title == "Not me" }) {
            preview.show(group.id, among: [group.id])
            await settle()
            func grid(_ view: NSView) -> ItemsGrid? { view as? ItemsGrid ?? view.subviews.lazy.compactMap(grid).first }
            let order = library.entries(of: group.id).reversed().map(\.id), at = order.firstIndex(of: unwanted.id)
            if let at { preview.window?.contentView.flatMap(grid)?.selectItems(at: [IndexPath(item: at, section: 0)], scrollPosition: []) }
            preview.removeParts(nil)
            await settle(200)
            check(now(unwanted.id) == nil && library.entries(of: group.id).count == 2 && preview.window?.contentView.flatMap(grid)?.numberOfItems(inSection: 0) == 2, "several at once: one of them deleted, the others stay together")
        } else { check(false, "several at once: to delete one of them") }

        // In the preview, a page's parts too
        preview.show(saved.id, among: [saved.id])
        await settle()
        preview.removeParts(nil)
        check(preview.cutter?.isOn == true && preview.cutter?.layer != nil, "the preview: parts can be taken out there as well")
    }

    @MainActor private func previewChecks(_ library: Library, _ items: ItemsViewController) async throws {
        func settle(_ ms: Int = 400) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func again(_ name: String) throws -> Library { try Library(root: folder.appending(path: name), folder: library.itemsFolder) }
        func add(_ things: [Dropped], into place: UUID? = nil, _ extras: Extras) async -> [Item] {
            let before = Set(library.items.map(\.id))
            library.save(things, into: place, together: extras)
            for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            return library.items.filter { !before.contains($0.id) }
        }
        func home(_ item: Item) -> URL { library.content(of: item).deletingLastPathComponent() }
        guard let screen = NSBitmapImageRep(data: Self.photo(saying: "Screen"))?.cgImage else { return check(false, "a picture of the screen") }
        let from = Item.From(app: "Mail", bundle: "com.apple.mail", window: "Inbox", address: nil)

        // Nothing that came along is lost
        let words = await add([.text("Persimmons are ripe", rich: nil)], Extras(note: "For the cake", from: from, screenshot: screen, raw: [("public.utf8-plain-text.txt", Data("Persimmons are ripe".utf8)), ("com.example.odd", Data([1, 2, 3]))])).first
        check(words?.note == "For the cake" && words?.from == from, "saved with a note, and where it was")
        check(words.flatMap(library.screenshot).flatMap { NSImage(contentsOf: $0) } != nil, "saved with a picture of the screen")
        check(words.map { (try? fm.contentsOfDirectory(atPath: home($0).appending(path: "Raw").path)) ?? [] } == ["com.example.odd"], "what else was on the clipboard is kept, but nothing twice")
        let odd = await { () async -> Item? in
            let board = NSPasteboard.withUniqueName(), item = NSPasteboardItem(), before = Set(library.items.map(\.id))
            defer { board.releaseGlobally() }
            item.setString("https://site.example/raw", forType: .URL)
            item.setData(Data("odd".utf8), forType: .init("com.example.clip"))
            item.setData(Self.customData(["application/x-gist-raw": #"{"Page source.txt":"<html>all of it"}"#, "application/x-gist-page": "{}", "text/site-own": "its own"]), forType: Post.pasteboardType)
            board.clearContents()
            board.writeObjects([item])
            library.save(from: board)
            for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            return library.items.first { !before.contains($0.id) }
        }()
        let raw = odd.map { home($0).appending(path: "Raw") }, kept = raw.map { Set((try? fm.contentsOfDirectory(atPath: $0.path)) ?? []) } ?? []
        check(kept.isSuperset(of: ["com.example.clip", "Page source.txt", "text-site-own"]) && !kept.contains { $0.contains("gist") } && sameContent(raw?.appending(path: "Page source.txt"), Data("<html>all of it".utf8)), "a drag's own types and the page's source are kept (\(kept.sorted()))")

        // Several at once
        let shown = items.shown.count
        let three = await add([.text("First of three", rich: nil), .color(.systemTeal), .linked(samples.appending(path: "Invoice.pdf"))], Extras(note: "A cluster", from: from, screenshot: screen))
        guard let group = three.first(where: \.isGroup) else { return check(false, "several at once: one entry") }
        await settle()
        check(three.count == 4 && library.entries(of: group.id).count == 3 && group.title == "First of three and 2 more" && group.note == "A cluster", "several at once: one entry, with the note of them all (\(group.title))")
        check(items.shown.count == shown + 1 && items.shown.first?.id == group.id && !library.folderTree.contains { $0.folder.id == group.id }, "several at once: one tile, and no folder in the sidebar")
        check(try again("Group").items.first { $0.id == group.id }?.entries?.count == 3, "several at once: the same after reopening")
        if let box = library.makeFolder(of: [group.id], named: "Box") {
            check(library.entries(of: box).map(\.id) == [group.id] && library.entries(of: group.id).count == 3 && !library.canPut(box, in: group.id), "several at once: they go into a folder together, and no folder into them")
            library.delete([box])
            check(library.items.contains { $0.id == group.id } && library.entries(of: group.id).count == 3, "several at once: still together when that folder is gone")
        } else { check(false, "several at once: into a folder") }

        // The preview
        guard let first = items.shown.firstIndex(where: { $0.id == group.id }) else { return check(false, "several at once: a tile to open") }
        items.grid.onOpen(IndexPath(item: first, section: 0))
        await settle(800)
        guard let window = items.previewing, let side = window.contentViewController.map({ ($0 as? NSSplitViewController)?.splitViewItems.last?.viewController as? PreviewSide }) ?? nil else { return check(false, "double-click: the preview") }
        func sees<V: NSView>(_ kind: V.Type, in view: NSView? = nil) -> V? {
            let view = view ?? window.window?.contentView
            return view as? V ?? view?.subviews.lazy.compactMap { sees(kind, in: $0) }.first
        }
        func key(_ code: UInt16, _ sign: String) {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.window?.windowNumber ?? 0, context: nil, characters: sign, charactersIgnoringModifiers: sign, isARepeat: false, keyCode: code) { window.window?.sendEvent(event) }
        }
        check(window.item?.id == group.id && sees(ItemsGrid.self)?.numberOfItems(inSection: 0) == 3 && side.notes.map(\.stringValue) == ["A cluster"], "several at once: shown together, with their note")
        check(side.facts.contains { $0.value == "Mail" } && side.facts.contains { $0.value == "Inbox" }, "the preview: where it was")
        try draw("preview-group", dark: false, in: window.window, size: nil)
        try draw("preview-group-dark", dark: true, in: window.window, size: nil)
        sees(ItemsGrid.self)?.onOpen(IndexPath(item: 0, section: 0))
        await settle()
        check(window.item?.title == "First of three" && sees(NSTextView.self)?.string == "First of three" && side.notes.map(\.stringValue) == ["A cluster", ""], "one of them: by itself, with the note of them all and its own")
        try draw("preview-one", dark: false, in: window.window, size: nil)
        key(124, "\u{f703}")
        check(window.item?.kind == .color && sees(PreviewColor.self) != nil, "→: the next of them")
        key(124, "\u{f703}")
        await settle(1500)
        check(window.item?.title == "Invoice.pdf" && sees(QLPreviewView.self) != nil, "→: and the next, as macOS shows it")
        try draw("preview-file", dark: false, in: window.window, size: nil)
        key(124, "\u{f703}")
        check(window.item?.title == "Invoice.pdf", "→: none after the last")
        side.notes.last?.stringValue = "Pay by Friday"
        key(53, "\u{1b}")
        check(window.item?.id == group.id && library.items.first { $0.title == "Invoice.pdf" && $0.linked != nil && library.group(of: $0.id) == group.id }?.note == "Pay by Friday", "esc: back to all of them, and the note is saved")
        side.onScreen(true)
        check(window.isScreen && sees(QLPreviewView.self) != nil, "the screenshot, large")
        side.onScreen(false)
        key(49, " ")
        await settle()
        check(window.window?.isVisible == false && window.item == nil, "space closes it")

        // Every kind has something to show
        for item in library.items where !item.isFolder {
            items.grid.deselectAll(nil)
            window.show(item.id, among: [item.id])
            let isThere = switch item.kind {
            case .folder: sees(ItemsGrid.self) != nil
            case .text: sees(NSTextView.self) != nil || library.existingFile(of: item) == nil
            case .color: sees(PreviewColor.self) != nil
            case .file: sees(QLPreviewView.self) != nil || library.existingFile(of: item) == nil && sees(PreviewWords.self) != nil
            case .link: item.post != nil || item.page != nil ? sees(PartsView.self) != nil || sees(Fitted.self) != nil : sees(PreviewWords.self) != nil
            }
            if !isThere { check(false, "the preview of “\(item.title)” (\(item.kind))") }
        }
        check(true, "the preview shows all \(library.items.count { !$0.isFolder }) items")
        if let page = library.items.first(where: { $0.page != nil && library.page(of: $0)?.content.isEmpty == false }) {
            window.show(page.id, among: [page.id])
            await settle(1000)
            try draw("preview-page", dark: false, in: window.window, size: nil)
        }
        window.window?.close()
        check(words.flatMap(library.place).map { fm.fileExists(atPath: $0.path) } == true && odd.flatMap(library.place).map { fm.fileExists(atPath: $0.path) } == true, "Show in Finder: a file to show for a text, and a folder for a link")

        // Found by its note, and gone together
        for _ in 0..<1200 where items.isReading { try await Task.sleep(for: .milliseconds(50)) }
        for (query, id) in [("cake", words?.id), ("cluster", group.id), ("friday", nil)] {
            items.query = query
            await settle()
            check(id == nil ? items.shown.first?.title == "Invoice.pdf" : items.shown.contains { $0.id == id }, "search: found by its note, “\(query)”")
        }
        items.query = ""
        await settle()
        let all = library.items.count
        library.delete([group.id])
        check(library.items.count == all - 4, "several at once: deleted together")
        library.delete(Set([words?.id, odd?.id].compactMap { $0 }))
    }

    // MARK: Adding from other apps (the keys, the copying and the panel itself: tests/mouse.swift)

    @MainActor private func captureChecks(_ library: Library) async {
        func add(_ things: [Dropped], from source: String? = nil) async -> Item? {
            let before = Set(library.items.map(\.id))
            library.save(things, from: source)
            for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            return library.items.first { !before.contains($0.id) }
        }
        check(Capture.areKeys(0x180178) && !Capture.areKeys(0x180138) && !Capture.areKeys(0x1a017a), "keys: both ⌘ and both ⌥, not three of them, not with ⇧")

        let place = samples.appending(path: "Kept here.txt"), words = Data("Zucchini and other things".utf8)
        try? words.write(to: place)
        let linked = await add([.linked(place)])
        let alias = linked.map { library.content(of: $0).appending(path: "Kept here.txt") }
        check((try? alias?.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true, "link to a file: the library has an alias, not a copy")
        check(linked.flatMap(library.fileURL)?.resolvingSymlinksInPath().path == place.resolvingSymlinksInPath().path && sameContent(linked.flatMap(library.fileURL), words), "link to a file: opens the original")
        check((linked.flatMap(library.pasteboardWriter) as? NSURL)?.lastPathComponent == "Kept here.txt", "link to a file: dragged out, it's the original")
        let elsewhere = samples.appending(path: "Moved.txt")
        try? fm.moveItem(at: place, to: elsewhere)
        check(linked.flatMap(library.fileURL)?.lastPathComponent == "Moved.txt", "link to a file: found after it was renamed")
        try? fm.moveItem(at: elsewhere, to: samples.appending(path: "Away"))
        try? fm.moveItem(at: samples.appending(path: "Away"), to: elsewhere)
        let folderLink = await add([.linked(samples.appending(path: "Project"))])
        check(folderLink.flatMap(library.fileURL)?.lastPathComponent == "Project", "link to a folder")
        if let linked, let folderLink {
            library.delete([linked.id, folderLink.id])
            check(fm.fileExists(atPath: elsewhere.path) && fm.fileExists(atPath: samples.appending(path: "Project/Inner/deep.txt").path), "link to a file: deleting it leaves the original")
        }
        _ = await add([.linked(elsewhere)])
        let short = samples.appending(path: "Gone soon.txt")
        try? words.write(to: short)
        let lost = await add([.linked(short)])
        try? fm.removeItem(at: short)
        check(lost.map { library.fileURL(of: $0) == nil && library.existingFile(of: $0) == nil } == true, "link to a file: says so when the original is gone")
        if let lost { library.delete([lost.id]) }

        let quote = await add([.text("From a report", rich: nil)], from: place.absoluteString)
        check(quote?.url == place.absoluteString && quote?.origin == "Kept here.txt", "text from a document: remembers which")
        check(Capture.stays(URL.homeDirectory.appending(path: "Documents/a.txt")) && !Capture.stays(FileManager.default.temporaryDirectory.appending(path: "a.png"))
              && !Capture.stays(URL.libraryDirectory.appending(path: "Containers/a.png")) && Capture.stays(URL.libraryDirectory.appending(path: "Mobile Documents/com~apple~CloudDocs/a.png")), "files that apps put somewhere for a while are copied")
        check(Capture.pictures(in: #"<meta charset='utf-8'><img src="https://a.example/x.png?a=1&amp;b=2" alt=""><p><IMG class=y src="https://a.example/z.jpg"><img src="http://192.168.1.1/p.png">"#).map(\.absoluteString)
              == ["https://a.example/x.png?a=1&b=2", "https://a.example/z.jpg"], "selected pictures of a web page")
        check(Place.address(written: "example.com/a?b=1")?.absoluteString == "https://example.com/a?b=1" && Place.address(written: "http://a.example")?.scheme == "http"
              && Place.address(written: "two words") == nil && Place.address(written: "word") == nil && Place.address(written: "chrome://settings") == nil, "what an address bar says")
        let sunset = samples.appending(path: "Sunset.png")
        check(Capture.isWhole(Self.photo(), of: sunset) && !Capture.isWhole(Self.photo(), of: samples.appending(path: "Invoice.pdf")), "a copied picture and the file it's from")
        // The panel: into a folder, and gone again
        if let inbox = library.makeFolder(of: [], named: "Inbox") {
            let overlay = CaptureOverlay()
            var said: CaptureOverlay.Answer?
            overlay.wait()
            check(overlay.window.isVisible && !overlay.model.isShown, "the panel: nothing to see until something is found")
            overlay.ask(Capture.Found(things: [.text("For the inbox", rich: nil)]), folders: library.folderTree) { said = $0 }
            check(overlay.model.isShown && overlay.model.folders.map(\.folder.id) == [inbox] && overlay.model.folder == nil, "the panel: materializes, and offers the folders")
            let delete = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.window.windowNumber, context: nil,
                                          characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)
            check(delete.map(overlay.window.performKeyEquivalent) == true && overlay.isAsking, "the panel: ⌘⌫ doesn't reach the library behind it")
            overlay.model.folder = inbox
            overlay.accept()
            if case .add(let added)? = said {
                let ids = added.ids
                library.save([.text("For the inbox", rich: nil)], as: ids, into: added.folder)
                for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
                check(library.entries(of: inbox).map(\.title) == ["For the inbox"], "the panel: adds to the chosen folder")
                library.delete(Set(ids))
            } else { check(false, "the panel: adds to the chosen folder") }
            check(!overlay.model.isShown, "the panel: dissolves")
            try? await Task.sleep(for: .milliseconds(700))
            check(!overlay.window.isVisible, "the panel: gone")
            // Typed the moment it opens, again and again, also while the one before still dissolves
            var typed: [String] = []
            for round in 0..<12 {
                overlay.wait()
                if round % 3 == 0 { try? await Task.sleep(for: .milliseconds(200)) }
                overlay.ask(Capture.Found(things: [.text("For the inbox", rich: nil)]), folders: []) { said = $0 }
                for (key, code) in [("7", UInt16(26)), ("8", 28)] {
                    if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.window.windowNumber, context: nil,
                                                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) { overlay.window.sendEvent(event) }
                }
                for _ in 0..<160 where overlay.model.words != "78" { try? await Task.sleep(for: .milliseconds(10)) }
                if round % 4 == 1 { try? await Task.sleep(for: .milliseconds(600)) }
                typed.append((overlay.window.firstResponder as? NSTextView)?.string == "78" ? overlay.model.words : "no cursor, " + overlay.model.words)
                overlay.model.cancel()
            }
            check(typed.allSatisfy { $0 == "78" }, "the panel: a note can be typed the moment it opens, 12 times (\(Set(typed).sorted()))")
            overlay.wait()
            overlay.ask(Capture.Found(things: [.text("For the inbox", rich: nil)]), folders: []) { said = $0 }
            try? await Task.sleep(for: .milliseconds(300))
            func field(_ view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(field).first }
            let low = overlay.window.contentView.flatMap(field)?.frame.height ?? 0
            overlay.model.words = Array(repeating: "A line of a long note", count: 9).joined(separator: "\n")
            try? await Task.sleep(for: .milliseconds(300))
            let high = overlay.window.contentView.flatMap(field)?.frame.height ?? 0
            check(low > 10 && low < 25 && high > low * 3.5 && high < low * 4.5, "the panel: the note grows to four lines (\(low), \(high))")
            overlay.model.cancel()
            try? await Task.sleep(for: .milliseconds(700))
            library.delete([inbox])
        } else { check(false, "the panel: a folder to add to") }
        try? await panelChecks(library)
        check(CaptureOverlay.note(for: Capture.Found(things: [.text("Three short words", rich: nil)])) == "3 words"
              && CaptureOverlay.note(for: Capture.Found(things: [.linked(sunset), .linked(elsewhere)])) == "2 items, as links to the originals"
              && CaptureOverlay.note(for: Capture.Found()).hasPrefix("Nothing to add"), "what the panel says")
    }
    /// The panel: all of what is added, downloaded while it asks, and another number of answers.
    @MainActor private func panelChecks(_ library: Library) async throws {
        func pages(_ change: (Int) -> Bool) async -> Bool { for n in 0..<300 { if change(n) { return true }; try? await Task.sleep(for: .milliseconds(20)) }; return false }
        let staging = library.searchFolder.deletingLastPathComponent().appending(path: "Staging")
        func person(_ n: Int, _ text: String, _ media: [String] = []) -> Post.Entry {
            Post.Entry(author: .init(name: "Reader \(n)", handle: "@reader\(n)", picture: "https://pbs.twimg.com/profile_images/\(n)/a.png"), text: text, created: 1_798_452_000_000, likes: n, media: media.map { Post.Media(kind: .photo, url: $0) },
                       reposts: 1, replyCount: 2, views: 300, url: "https://x.com/reader\(n)/status/\(7000 + n)")
        }
        func post(_ answers: Int) -> Post {
            Post(site: .x, url: "https://x.com/ada/status/7000", main: person(0, "A walk in the hills: two pictures, and what people say about them.", ["https://pbs.twimg.com/media/first.png", "https://pbs.twimg.com/media/wait.png"]), reposts: 12, replyCount: 1204,
                 replies: (1...max(answers, 1)).prefix(answers).map { person($0, "Answer number \($0), with a few words more so that it looks like one.") })
        }
        let overlay = CaptureOverlay()
        overlay.isTested = true
        var said: CaptureOverlay.Answer?, asked: [Int] = []
        overlay.onCount = { asked.append($0) }
        let screen = CGContext(data: nil, width: 1424, height: 854, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue).flatMap { context -> CGImage? in
            context.setFillColor(NSColor.systemTeal.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1424, height: 854))
            return context.makeImage()
        }
        func found(_ thing: Dropped, _ more: Bool) -> Capture.Found {
            var found = Capture.Found(things: [thing], from: Item.From(app: "Helium"), screens: Task { Screens.Taken(app: screen, screen: screen) }, canMore: more)
            found.draft = library.draft(thing)
            return found
        }
        func settle() async { overlay.window.contentView?.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(700)) }
        func view<Kind: NSView>(_ kind: Kind.Type) -> Kind? {
            func look(_ view: NSView) -> Kind? { view as? Kind ?? view.subviews.lazy.compactMap(look).first }
            return overlay.window.contentView.flatMap(look)
        }

        PretendWeb.slow = true
        overlay.wait()
        let first = found(.post(post(20)), true), draft = first.draft
        overlay.ask(first) { said = $0 }
        check(await pages { _ in if case .post(let now)? = draft?.shown { now.entries.contains { $0.author.file != nil } } else { false } }, "the panel: what is there of a post shows before all of it is")
        await settle()
        let coming = view(PostView.self)
        check(coming != nil && coming!.frame.width == 480 && view(Coming.self) != nil && view(NSProgressIndicator.self) != nil, "the panel: the whole post, as wide as the panel, with its progress (\(coming?.frame.size ?? .zero))")
        try draw("panel-coming", dark: true, in: overlay.window, size: nil)
        func widest(_ view: NSView) -> CGFloat { max(view is NSControl ? view.convert(view.alignmentRect(forFrame: view.bounds), to: nil).maxX : 0, view.subviews.map(widest).max() ?? 0) }
        check(overlay.window.contentView.map { abs(widest($0) - (80 + 18 + 480)) <= 1 } == true, "the panel: everything ends where the post does (\(overlay.window.contentView.map(widest) ?? 0))")
        check(overlay.model.wants == 20 && overlay.model.has == 20 && overlay.model.all == 1204, "the panel: how many answers there are")
        PretendWeb.slow = false
        check(await pages { _ in draft?.isDone == true }, "the panel: all of it is there")
        await settle()
        check(view(Coming.self) == nil && coming?.pictures.count == 23, "the panel: then its pictures are too (\(coming?.pictures.count ?? 0))")
        try draw("panel", dark: true, in: overlay.window, size: nil)
        try draw("panel-light", dark: false, in: overlay.window, size: nil)

        overlay.model.wants = 0
        overlay.model.count()
        check(asked == [0] && overlay.model.loading == 0, "the panel: none at all is a number too (\(asked))")
        var none = first
        none.things = [.post(post(0))]
        overlay.update(none)
        check(overlay.model.has == 0 && overlay.model.wants == 0 && overlay.model.trouble == nil && overlay.model.canMore, "the panel: then it has none")
        await settle()
        try draw("panel-none", dark: true, in: overlay.window, size: nil)
        overlay.update(first)
        asked = []

        overlay.model.wants = 45
        overlay.accept()   // before it was asked for
        check(asked == [45] && overlay.isAsking && overlay.model.loading == 0, "the panel: adds only once the number just typed is there (\(asked))")
        overlay.tell(33)
        await settle()
        try draw("panel-loading", dark: true, in: overlay.window, size: nil)
        let files = Set((try? FileManager.default.contentsOfDirectory(atPath: draft!.folder.path)) ?? [])
        var more = first
        more.things = [.post(post(45))]
        draft?.want(more.things[0])
        overlay.update(more)
        if case .add(let added)? = said {
            library.save(more.things, as: added.ids, together: Extras(note: nil, from: nil), draft: draft)
            for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            let item = library.items.first { $0.id == draft?.id }, saved = item.flatMap(library.post)
            check(saved?.replies.count == 45 && saved?.entries.allSatisfy { $0.author.file != nil && $0.media.allSatisfy { $0.file != nil } } == true, "the panel: then it's added with all 45, and their pictures (\(saved?.replies.count ?? 0))")
            let now = Set(item.map(library.content).flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? [])
            check(files.count > 20 && files.isSubset(of: now), "the panel: what was there isn't downloaded again (\(files.count), \(now.count))")
            check(!FileManager.default.fileExists(atPath: draft!.folder.path), "the panel: it was moved into the library, not copied")
            if let item { library.delete([item.id]) }
        } else { check(false, "the panel: then it's added") }
        try? await Task.sleep(for: .milliseconds(700))

        // Fewer, by typing; then not at all
        (said, asked) = (nil, [])
        overlay.wait()
        let second = found(.post(post(20)), true)
        overlay.ask(second) { said = $0 }
        check(await pages { _ in second.draft?.isDone == true }, "the panel: a post again")
        await settle()
        func number(_ view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable && $0.accessibilityLabel() == "How many" ? $0 : nil } ?? view.subviews.lazy.compactMap(number).first }
        if let field = overlay.window.contentView.flatMap(number) {
            try? await Task.sleep(for: .milliseconds(1100))   // at first, what is typed goes to the note; a click ends that
            overlay.window.makeFirstResponder(field)
            func type(_ key: String, _ code: UInt16) {
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.window.windowNumber, context: nil,
                                 characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code).map(overlay.window.sendEvent)
            }
            type("x", 7); type("5", 23)
            check(field.stringValue == "5" && overlay.model.wants == 5, "the panel: another number, only digits (\(field.stringValue), \(overlay.model.wants))")
            try? await Task.sleep(for: .milliseconds(100))
            type("\r", 36)
            check(asked == [5] && overlay.isAsking, "the panel: ⏎ after a number asks for so many, and adds nothing yet (\(asked))")
        } else { check(false, "the panel: a field for the number") }
        var fewer = second
        fewer.things = [.post(post(5))]
        second.draft?.want(fewer.things[0])
        overlay.update(fewer)
        check(await pages { _ in second.draft?.isDone == true } && (try? FileManager.default.contentsOfDirectory(atPath: second.draft!.folder.path))?.count == 9, "the panel: pictures of answers that aren't wanted any more are deleted")
        overlay.update(nil)
        await settle()
        check(overlay.model.trouble != nil && overlay.isAsking, "the panel: says so when the page doesn't answer")
        overlay.model.cancel()
        if case .cancel? = said { second.draft?.drop() }
        check(await pages { _ in !FileManager.default.fileExists(atPath: second.draft!.folder.deletingLastPathComponent().path) }, "the panel: what isn't added is deleted")
        try? await Task.sleep(for: .milliseconds(700))

        // Other things
        for (name, thing) in [("text", Dropped.text(Array(repeating: "Several words of a selected text, as long as it may be.", count: 4).joined(separator: " "), rich: nil)), ("picture", .data([("public.png", Self.photo())], title: "Image", source: nil)), ("link", .link(URL(string: "https://example.com/a")!, title: "An example"))] {
            overlay.wait()
            overlay.ask(found(thing, false)) { said = $0 }
            await settle()
            if name == "text" { for _ in 0..<40 where (view(PartsView.self)?.frame.height ?? 999) >= 200 { try? await Task.sleep(for: .milliseconds(50)) } }   // on a busy Mac, the one before is still fading
            try draw("panel-\(name)", dark: true, in: overlay.window, size: nil)
            if name == "text" { check((view(PartsView.self)?.frame.width ?? 0) == 480 && (view(PartsView.self)?.frame.height ?? 999) < 200, "the panel: a text as wide as the panel, and only as high as it is (\(view(PartsView.self)?.frame.size ?? .zero))") }
            overlay.model.cancel()
            try? await Task.sleep(for: .milliseconds(700))
        }
        try await sizeChecks(library, overlay, found, post(20))
        check((try? FileManager.default.contentsOfDirectory(atPath: staging.path))?.isEmpty == true, "the panel: nothing is left behind")

        let window = CGRect(x: 8, y: 38, width: 1424, height: 854), bar = CGRect(x: 8, y: 38, width: 1424, height: 80), dialog = CGRect(x: 400, y: 200, width: 500, height: 300)
        check(Screens.front([bar, window], focused: window) == 1 && Screens.front([bar, window], focused: nil) == 1 && Screens.front([dialog, window], focused: dialog) == 0 && Screens.front([window, window], focused: nil) == 0 && Screens.front([], focused: window) == nil,
              "a screenshot: of the window in use, not of a browser's bar over it")
        let pairs = Post.customData(Post.customData([("application/x-gist-more", "100"), ("odd", "é🐈")]))
        check(pairs == ["application/x-gist-more": "100", "odd": "é🐈"], "what Gist tells a page can be read")
    }

    /// Every kind of tile, as a picture to look at, and that none of them draws outside of its place.
    @MainActor private func tileChecks() throws {
        func picture(_ size: CGSize, _ hue: CGFloat) -> Picture {
            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let colors = [NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor, NSColor(hue: hue + 0.12, saturation: 0.8, brightness: 0.55, alpha: 1).cgColor] as CFArray
            context.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors, locations: nil)!, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            context.setFillColor(.init(red: 1, green: 1, blue: 1, alpha: 0.8))
            context.fillEllipse(in: CGRect(x: size.width * 0.6, y: size.height * 0.55, width: min(size.width, size.height) * 0.25, height: min(size.width, size.height) * 0.25))
            return Picture(image: context.makeImage()!)
        }
        func page(_ size: CGSize) -> Picture {
            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(.white)
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(gray: 0.45, alpha: 1)
            for n in 0..<18 { context.fill(CGRect(x: size.width * 0.12, y: size.height * (0.9 - CGFloat(n) * 0.045), width: size.width * (n % 5 == 4 ? 0.4 : 0.76), height: size.height * (n == 0 ? 0.03 : 0.012))) }
            return Picture(image: context.makeImage()!)
        }
        let wide = CGSize(width: 640, height: 400), face = picture(CGSize(width: 80, height: 80), 0.05), words = "Having coffee with the people who made the thing you use every day is a strange and wonderful experience. You should try it, if only once in your life."
        var post = PostFace(site: .x, name: "Ada Lovelace", handle: "@ada", title: nil, text: words, likes: 12_345, replies: 89, avatar: face)
        let plain = post
        post.media = [picture(wide, 0.55)]
        let one = post
        post.media = [picture(wide, 0.3), picture(wide, 0.8)]
        post.isVideo = true
        let reddit = PostFace(site: .reddit, name: "r/macapps", handle: "u/someone_there", title: "I made an app that keeps everything in one place", text: "It took me a while.", likes: 820, replies: 140)
        let text = Art.text("Milk, eggs, a loaf of bread, and the good olive oil.\n\nAsk about the plums on Friday."), pdf = Art.document(page(CGSize(width: 420, height: 594)), "PDF"), photo = Art.photo(picture(wide, 0.6)), browser = Art.browser(host: "example.com", picture(wide, 0.1), title: "A walk", text: words)
        let all: [(String, Art)] = [("post", .post(plain)), ("post, picture", .post(one)), ("post, two, video", .post(post)), ("post on Reddit", .post(reddit)), ("only a picture", .post(PostFace(site: .x, name: "Ada", handle: "@ada", title: nil, text: "", avatar: face, media: [picture(wide, 0.9)]))),
            ("photo", photo), ("high photo", .photo(picture(CGSize(width: 300, height: 500), 0.4))), ("long picture", .photo(picture(CGSize(width: 200, height: 3000), 0.4))), ("film", .film(picture(wide, 0.7))), ("high film", .film(picture(CGSize(width: 270, height: 480), 0.15))),
            ("sound", .sound(nil)), ("sound with cover", .sound(picture(CGSize(width: 300, height: 300), 0.95))), ("PDF", pdf), ("lying document", .document(page(CGSize(width: 640, height: 400)), "KEY")), ("text", text),
            ("link", .link(title: "example.com", address: "a/long/address?of=something")), ("web page", browser), ("page without picture", .browser(host: "news.example", nil, title: "What the town decided", text: words)), ("comic", .book(picture(CGSize(width: 400, height: 560), 0.02), title: "Episode 1")), ("comic, no cover", .book(nil, title: "The Night Train")),
            ("YouTube", .screen(picture(wide, 0.5))), ("colour", .color(.systemTeal)), ("folder", .folder([photo, pdf, text])), ("folder of one", .folder([.post(one)])), ("empty folder", .folder([])),
            ("at once", .pile([browser, photo, pdf])), ("two at once", .pile([.post(plain), photo])), ("nothing", .empty)]
        for (name, size) in [("small", CGSize(width: 184, height: 138)), ("large", CGSize(width: 280, height: 210))] {
            for dark in [false, true] {
                let columns = 7, gap: CGFloat = 20, whole = CGSize(width: CGFloat(columns) * (size.width + gap) + gap, height: CGFloat((all.count + columns - 1) / columns) * (size.height + 2 * gap) + gap)
                let context = CGContext(data: nil, width: Int(whole.width), height: Int(whole.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.translateBy(x: 0, y: whole.height)
                context.scaleBy(x: 1, y: -1)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill()
                    CGRect(origin: .zero, size: whole).fill()
                    for (index, (label, art)) in all.enumerated() {
                        let box = CGRect(x: gap + CGFloat(index % columns) * (size.width + gap), y: gap + CGFloat(index / columns) * (size.height + 2 * gap), width: size.width, height: size.height)
                        art.draw(in: box.insetBy(dx: 2, dy: 2))
                        (label as NSString).draw(at: CGPoint(x: box.minX, y: box.maxY + 3), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
                        if dark, !box.insetBy(dx: -7, dy: -7).contains(art.outline(in: box.insetBy(dx: 2, dy: 2)).bounds) { check(false, "a tile of “\(label)” stays in its place") }
                    }
                }
                NSGraphicsContext.restoreGraphicsState()
                try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: folder.appending(path: "tiles-\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        check(true, "tiles: \(all.count) kinds drawn")
        // What the library itself makes of a file
        let start = Date()
        for _ in 0..<40 { _ = Blur.picture(CGSize(width: 184, height: 138), strength: 1) { for (_, art) in all.prefix(5) { art.draw(in: CGRect(x: 0, y: 0, width: 184, height: 138)) } } }
        let each = Date().timeIntervalSince(start) / 200
        check(each < 0.008, "tiles: a post is drawn in \(String(format: "%.1f", each * 1000)) ms")
    }

    /// The panel in every size, with everything in it; what is dropped on it; and only the link of a page.
    @MainActor private func sizeChecks(_ library: Library, _ overlay: CaptureOverlay, _ found: (Dropped, Bool) -> Capture.Found, _ post: Post) async throws {
        var said: CaptureOverlay.Answer?
        let words = Array(repeating: "Several words of a selected text, as long as it may be.", count: 60).joined(separator: " ")
        func settle(_ time: Int = 60) async { overlay.window.contentView?.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(time)); overlay.window.contentView?.layoutSubtreeIfNeeded() }
        func gone() async { overlay.model.cancel(); try? await Task.sleep(for: .milliseconds(650)) }
        func controls(_ view: NSView) -> [CGRect] { view.isHidden || view is PartsView || view is NSScroller ? [] : view is NSControl ? [view.convert(view.alignmentRect(forFrame: view.bounds), to: nil)] : view.subviews.flatMap(controls) }
        func text(_ board: NSPasteboard, _ things: [NSPasteboardWriting]) -> NSPasteboard { board.clearContents(); board.writeObjects(things); return board }
        let board = NSPasteboard.withUniqueName(), file = samples.appending(path: "Sunset.png")
        defer { board.releaseGlobally() }
        let kinds: [(String, Dropped, Bool)] = [("post", .post(post), true), ("post from an older extension", .post(post), false), ("text", .text(words, rich: nil), false), ("picture", .data([("public.png", Self.photo())], title: "Image", source: nil), false),
                                                ("link", .link(URL(string: "https://example.com/a")!, title: "An example"), false)]
        for (name, thing, more) in kinds {
            overlay.wait()
            let one = found(thing, more)
            defer { one.draft?.drop() }
            overlay.ask(one) { said = $0 }
            await settle(1000)
            let top = overlay.window.frame.maxY
            var wrong: [String] = []
            for width in [440, 480, 560, 700, 900] as [CGFloat] {
                for height in [200, 300, 420, 560] as [CGFloat] {
                    for attachments in [0, 1, 6] {
                        overlay.model.attached = []
                        if attachments > 0 { _ = overlay.attach(text(board, (0..<attachments).map { _ in file as NSURL })) }
                        overlay.model.words = attachments == 6 ? "One\nTwo\nThree\nFour\nFive" : ""
                        // As a hand does: from the corner at the right, or the one at the left
                        let high = height, isLeft = attachments == 1, from = CGPoint(x: 500, y: 500), before = overlay.model.width
                        overlay.grab([isLeft ? .left : .right, .bottom], at: from)
                        let tall = min(overlay.model.tallest, max(overlay.model.thingHeight, 200))
                        overlay.pull(to: CGPoint(x: from.x + (isLeft ? before - width : width - before), y: from.y + tall - height))
                        overlay.release()
                        for _ in 0..<40 { await settle(10); if abs(overlay.model.glass.width - width - 36) < 0.1, abs(overlay.model.thingHeight - high) < 0.1 || name != "post" && name != "text" { break } }
                        let glass = overlay.model.glass, all = overlay.window.contentView.map(controls) ?? [], room = CGRect(x: glass.minX + 18, y: 0, width: width, height: overlay.window.frame.height)
                        let shown = CGRect(x: glass.minX, y: overlay.window.frame.height - glass.maxY, width: glass.width, height: glass.height)
                        func note(_ what: String) { wrong.append("\(Int(width))×\(Int(height)) with \(attachments): \(what)") }
                        if abs(glass.width - width - 36) > 1 { note("as wide as \(glass.width)") }
                        if !CGRect(origin: .zero, size: overlay.window.frame.size).insetBy(dx: 20, dy: 20).contains(shown) { note("out of the window \(shown)") }
                        if all.count < 2 { note("only \(all.count) controls") }
                        for one in all where one.minX < room.minX - 1 || one.maxX > room.maxX + 1 || !shown.insetBy(dx: 0, dy: 17).contains(one) { note("sticks out \(one)") }
                        for (index, one) in all.enumerated() { for other in all.dropFirst(index + 1) where one.insetBy(dx: 1, dy: 1).intersects(other.insetBy(dx: 1, dy: 1)) { note("overlap \(one) \(other)") } }
                        if overlay.window.frame.maxY != top { note("the top moved") }
                        if name.hasSuffix("older extension"), width == 480, height == 420, attachments == 0 { try draw("panel-older", dark: true, in: overlay.window, size: nil) }
                        if name == "post", width == 440 || width == 700, height == 200 || height == 560, attachments != 1 { try draw("size-\(Int(width))-\(Int(height))-\(attachments)", dark: true, in: overlay.window, size: nil) }
                    }
                }
            }
            check(wrong.isEmpty, "the panel: 60 sizes of a \(name), all in its place (\(wrong.prefix(4).joined(separator: "; ")), \(wrong.count))")
            overlay.grab([.right], at: .zero); overlay.pull(to: CGPoint(x: -5000, y: 0)); overlay.release()
            overlay.grab([.bottom], at: .zero); overlay.pull(to: CGPoint(x: 0, y: 5000)); overlay.release()
            check(overlay.model.width == 440 && overlay.model.tallest == 200, "the panel: not smaller than it can be read")
            await gone()
        }

        // Dropped on it, while another window has the keyboard
        overlay.wait()
        let first = found(.post(post), true)
        overlay.ask(first) { said = $0 }
        said = nil
        overlay.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        check(overlay.isAsking && said == nil, "the panel: stays when another window is clicked")
        let away = samples.appending(path: "For a while.txt")
        try? Data("Only here for now".utf8).write(to: away)
        check(overlay.attach(text(board, [file as NSURL, away as NSURL])) && overlay.attach(text(board, ["A dropped sentence" as NSString])) && overlay.model.attached.count == 3, "the panel: what is dropped on it is attached")
        check(overlay.edges(at: .zero).isEmpty, "the panel: outside of it is no edge")
        await settle(500)
        let glass = overlay.model.glass, high = overlay.window.frame.height
        check(overlay.edges(at: CGPoint(x: glass.minX + 2, y: high - glass.midY)) == .left && overlay.edges(at: CGPoint(x: glass.maxX - 3, y: high - glass.maxY + 3)) == [.right, .bottom]
              && overlay.edges(at: CGPoint(x: glass.midX, y: high - glass.maxY + 3)) == .bottom && overlay.edges(at: CGPoint(x: glass.midX, y: high - glass.midY)).isEmpty && overlay.edges(at: CGPoint(x: glass.midX, y: high - glass.minY - 3)).isEmpty, "the panel: its edges")
        try draw("panel-attached", dark: true, in: overlay.window, size: nil)
        overlay.model.remove(overlay.model.attached[1].id)
        overlay.model.words = "With a picture"
        let capture = Capture(library: library) { _ in }, before = Set(library.items.map(\.id))
        overlay.accept()
        if case .add(let added)? = said {
            await capture.save(first, added)
            for _ in 0..<800 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            let new = library.items.filter { !before.contains($0.id) }, group = new.first { $0.isGroup }
            check(new.count == 4 && group?.note == "With a picture" && group?.entries?.count == 3 && Set(new.map(\.title)).isSuperset(of: ["Sunset.png", "A dropped sentence"]) && new.contains { $0.post == "x" }, "the panel: the post and what was dropped are added as one (\(new.map(\.title)))")
            check(new.first { $0.title == "A dropped sentence" }?.url == nil, "the panel: what was dropped isn't said to be from the page")
            if let group { library.delete([group.id]) }
        } else { check(false, "the panel: adds with what was dropped") }
        try? await Task.sleep(for: .milliseconds(650))

        // Only the link
        overlay.wait()
        let second = found(.post(post), true), known = Set(library.items.map(\.id))
        overlay.ask(second) { said = $0 }
        said = nil
        overlay.model.isLink = true
        await settle(500)
        try draw("panel-only-link", dark: true, in: overlay.window, size: nil)
        overlay.accept()
        if case .add(let added)? = said {
            await capture.save(second, added)
            for _ in 0..<800 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            let new = library.items.filter { !known.contains($0.id) }
            check(new.count == 1 && new[0].kind == .link && new[0].post == nil && new[0].url == post.url && new[0].title == post.headline, "the panel: only the link of a post (\(new.map(\.title)))")
            check(new.map({ (try? FileManager.default.subpathsOfDirectory(atPath: library.content(of: $0).path))?.count }) == [1], "the panel: and nothing else of it")
            library.delete(Set(new.map(\.id)))
        } else { check(false, "the panel: only the link") }
        try? await Task.sleep(for: .milliseconds(650))
        if UserDefaults.standard.bool(forKey: "Hand") { await handChecks(overlay, found(.post(post), true)) }
    }

    /// With the real pointer, so only when asked for (`-Hand YES`) and while nobody uses the Mac: some seconds.
    @MainActor private func handChecks(_ overlay: CaptureOverlay, _ found: Capture.Found) async {
        final class Source: NSView, NSDraggingSource {
            var file: URL?
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
            override func mouseDown(with event: NSEvent) {}
            override func mouseDragged(with event: NSEvent) {
                let item = NSDraggingItem(pasteboardWriter: file! as NSURL)
                item.setDraggingFrame(CGRect(origin: convert(event.locationInWindow, from: nil), size: CGSize(width: 32, height: 32)), contents: NSWorkspace.shared.icon(forFile: file!.path))
                beginDraggingSession(with: [item], event: event, source: self)
            }
            func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        }
        let high = NSScreen.screens[0].frame.height, start = CGEvent(source: nil)?.location ?? .zero
        func send(_ type: CGEventType, _ point: CGPoint) async {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: point.x, y: high - point.y), mouseButton: .left)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(25))
        }
        func drag(_ from: CGPoint, _ to: CGPoint) async {
            await send(.mouseMoved, from); await send(.mouseMoved, from); await send(.leftMouseDown, from)
            for n in 1...12 { await send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * CGFloat(n) / 12, y: from.y + (to.y - from.y) * CGFloat(n) / 12)) }
            await send(.leftMouseUp, to)
            try? await Task.sleep(for: .milliseconds(350))
        }
        overlay.wait()
        overlay.ask(found) { _ in }
        try? await Task.sleep(for: .milliseconds(900))
        /// A point of the glass, from its top left, on the screen.
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: overlay.window.frame.minX + overlay.model.glass.minX + x, y: overlay.window.frame.maxY - overlay.model.glass.minY - y) }
        var before = overlay.window.frame
        await drag(at(200, 8), at(140, 48))
        check(abs(overlay.window.frame.minX - before.minX + 60) < 4 && abs(overlay.window.frame.minY - before.minY + 40) < 4, "by hand: the panel is dragged by its top (\(before.origin), \(overlay.window.frame.origin))")
        before = overlay.window.frame
        let wide = overlay.model.width, glass = overlay.model.glass
        await drag(at(glass.width - 3, 150), at(glass.width + 77, 150))
        check(abs(overlay.model.width - wide - 80) < 4 && overlay.window.frame.minX == before.minX, "by hand: wider by its right edge (\(wide), \(overlay.model.width))")
        let tall = overlay.model.tallest
        await drag(at(250, overlay.model.glass.height - 3), at(250, overlay.model.glass.height - 103))
        check(abs(overlay.model.tallest - tall + 100) < 4 && overlay.window.frame.maxY == before.maxY, "by hand: lower by its bottom edge (\(tall), \(overlay.model.tallest))")
        let source = Source(frame: CGRect(x: 0, y: 0, width: 120, height: 90)), window = NSWindow(contentRect: source.frame, styleMask: [.titled], backing: .buffered, defer: false)
        source.file = samples.appending(path: "Sunset.png")
        window.isReleasedWhenClosed = false
        window.level = .modalPanel
        window.contentView = source
        window.setFrameOrigin(CGPoint(x: 20, y: 80))
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(400))
        for (name, x, y) in [("the post", 200.0, 120.0), ("the note", 200.0, overlay.model.tallest + 45)] as [(String, CGFloat, CGFloat)] {
            let had = overlay.model.attached.count
            await drag(CGPoint(x: window.frame.midX, y: window.frame.minY + 40), at(x, y))
            check(overlay.isAsking && overlay.model.attached.count == had + 1 && overlay.model.words.isEmpty, "by hand: a file dropped on \(name) is attached (\(overlay.model.attached.count), \(overlay.model.words))")
        }
        window.close()
        overlay.model.cancel()
        found.draft?.drop()
        await send(.mouseMoved, CGPoint(x: start.x, y: high - start.y))
        try? await Task.sleep(for: .milliseconds(650))
    }

    /// What many apps put on the clipboard, with the types they use (recorded on GitHub's Mac, or as they document it), and what must become of it.
    @MainActor private func kindChecks(_ library: Library, _ downloads: Downloads) async throws {
        let capture = Capture(library: library, downloads: downloads) { _ in }
        func saved(_ items: [[(String, Data)]]) async -> (items: [Item], found: Capture.Found) {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.clearContents()
            board.writeObjects(items.map { pairs in
                let item = NSPasteboardItem()
                for (type, data) in pairs { item.setData(data, forType: .init(type)) }
                return item
            })
            let found = await capture.read(board, [:]), before = Set(library.items.map(\.id))
            library.save(found.things, from: found.source)
            for _ in 0..<500 where library.saving > 0 { try? await Task.sleep(for: .milliseconds(10)) }
            return (library.items.filter { !before.contains($0.id) }.reversed(), found)   // in the order they were in
        }
        func text(_ string: String) -> (String, Data) { ("public.utf8-plain-text", Data(string.utf8)) }
        /// One thing in, one item out: its kind, its title, and the bytes of its file.
        func one(_ name: String, _ pairs: [(String, Data)], _ kind: Item.Kind, _ title: String?, file: String? = nil, _ bytes: Data? = nil, url: String? = nil) async {
            let got = await saved([pairs]).items, item = got.first
            let isRight = got.count == 1 && item?.kind == kind && (title == nil || item?.title == title) && (file == nil || item?.file == file) && (url == nil || item?.url == url)
            check(isRight && (bytes == nil || sameContent(item.flatMap(library.fileURL), bytes!)),
                  "from \(name)\(isRight ? "" : ": \(got.map { "\($0.kind) “\($0.title)” \($0.file ?? "") \($0.url ?? "")" })")")
        }
        let png = Self.photo(), pdf = Self.pdf(), bits = Data([1, 2, 3, 4]), odd = Data("bplist00".utf8)
        let page = Data("<p>One</p>".utf8), rtf = Data(#"{\rtf1\ansi One}"#.utf8)

        // Contacts, events, messages, sound: the thing itself, not the words beside it
        let card = Data("BEGIN:VCARD\nVERSION:3.0\nFN:Ada Lovelace\nEND:VCARD".utf8), event = Data("BEGIN:VCALENDAR\nEND:VCALENDAR".utf8), mail = Data("From: ada@example.com\nSubject: Hello\n\nHi".utf8)
        await one("a contacts app: the card, not only the name", [text("Ada Lovelace"), ("public.vcard", card)], .file, "Ada Lovelace", file: "Ada Lovelace.vcf", card)
        await one("a calendar app: the event", [text("Lunch\nTomorrow"), ("com.apple.ical.ics", event)], .file, "Lunch", file: "Lunch.ics", event)
        await one("a mail app: the message", [text("Hello"), ("com.apple.mail.email", mail)], .file, "Hello", file: "Hello.eml", mail)
        await one("a sound editor", [("public.mp3", bits), text("Take 3")], .file, "Take 3", file: "Take 3.mp3", bits)
        await one("a video editor", [("com.apple.quicktime-movie", bits)], .file, nil, bits)
        await one("Calendar: what the event is, and its link", [("com.apple.calendar.pasteboard.event", odd), text("Lunch with Ada\nScheduled: Dec 31, 2026 at 12:00 PM to 1:00 PM"), ("public.rtf", rtf), ("public.url", Data("ical://occurrence/B27E?method=show".utf8))],
                  .text, "Lunch with Ada", url: "ical://occurrence/B27E?method=show")

        // Links that open in other apps
        for link in ["mailto:ada@example.com", "tel:+15550100", "obsidian://open?vault=Notes&file=A", "things:///show?id=abc", "magnet:?xt=urn:btih:abc", "ftp://example.com/a"] { await one("text that is only \(link.prefix { $0 != ":" }):", [text(link)], .link, nil, url: link) }
        for words in ["Note: buy pears", "std::vector", "a://", "12:30", "TODO:", "C:/Files/a.txt", "http://", "key:value"] { await one("text that is no link: \(words)", [text(words)], .text, words) }
        await one("a task app: its title and link", [("public.url", Data("things:///show?id=abc".utf8)), text("Buy pears")], .link, "Buy pears", url: "things:///show?id=abc")
        let font = URL(filePath: "/System/Library/Fonts/Helvetica.ttc")
        await one("Font Book: the font’s file", [text(font.absoluteString + "#postscript-name=Helvetica")], .file, "Helvetica.ttc")

        // Pictures and drawings
        func image(_ type: String) -> Data {
            let data = NSMutableData()
            guard let picture = NSBitmapImageRep(data: png)?.cgImage, let writer = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return bits }
            CGImageDestinationAddImage(writer, picture, nil)
            return CGImageDestinationFinalize(writer) ? data as Data : bits
        }
        let drawing = Data("<svg xmlns='http://www.w3.org/2000/svg' width='200' height='100'><rect width='200' height='100' fill='teal'/></svg>".utf8)
        for (type, ending, data) in [("public.jpeg", "jpeg", image("public.jpeg")), ("public.heic", "heic", image("public.heic")), ("com.compuserve.gif", "gif", image("com.compuserve.gif")),
                                     ("com.adobe.photoshop-image", "psd", image("com.adobe.photoshop-image")), ("public.tiff", "tiff", image("public.tiff")), ("public.svg-image", "svg", drawing), ("org.webmproject.webp", "webp", bits)] {
            await one("an image: \(ending)\(data == bits ? ", unreadable" : "")", [(type, data)], .file, "Image", file: "Image.\(ending)", data)
        }
        await one("Preview: a picture in two versions", [("public.tiff", image("public.tiff")), ("public.png", png)], .file, "Image", file: "Image.png", png)
        await one("a drawing app: PDF before what only it understands", [("com.example.drawing", odd), ("com.adobe.pdf", pdf)], .file, nil, pdf)
        let photos = samples.appending(path: "Some.photoslibrary/resources"), small = photos.appending(path: "3067A89C_4_5005_c.jpeg")
        try fm.createDirectory(at: photos, withIntermediateDirectories: true)
        try bits.write(to: small)
        await one("Photos: the picture, not the name of its file in there", [("public.jpeg", png), ("public.file-url", Data(small.absoluteString.utf8))], .file, "Image", png)

        // Words, with what each app adds
        await one("Notes", [("com.apple.notes.richtext", odd), ("public.rtf", rtf), text("One")], .text, "One")
        await one("a spreadsheet: its cells as text, not as a picture", [text("One\t2\nThree\t4"), ("public.html", page), ("public.rtf", rtf), ("com.adobe.pdf", pdf), ("public.png", png)], .text, "One\t2")
        await one("a chart of a spreadsheet", [("com.apple.iwork.tsp-native", odd), ("public.png", png), ("com.adobe.pdf", pdf)], .file, "Image", png)
        await one("Calculator", [text("36"), ("com.apple.Calculator.expression", Data("12*3".utf8))], .text, "36")
        await one("a code editor", [text("  let a = 1\n  let b = 2"), ("public.html", page), ("vscode-editor-data", odd)], .text, "let a = 1", Data("  let a = 1\n  let b = 2".utf8))
        let began = Date()
        await one("words of every kind", [text("👩‍👩‍👧 שלום مرحبا 中文 é")], .text, "👩‍👩‍👧 שלום مرحبا 中文 é", Data("👩‍👩‍👧 שלום مرحبا 中文 é".utf8))
        let long = Data(String(repeating: "Many words. ", count: 500_000).utf8)
        await one("a text of 6 MB, whole", [("public.utf8-plain-text", long)], .text, nil, long)
        check(Date().timeIntervalSince(began) < 3, "from a text of 6 MB: soon (\(Int(Date().timeIntervalSince(began) * 1000)) ms)")
        await one("a title that can’t be a file name", [text("a/b:c\\d"), ("public.vcard", card)], .file, "a/b:c\\d", card)

        // Pictures among words
        let mixed = NSMutableAttributedString(string: "Before. "), wrapper = FileWrapper(regularFileWithContents: png)
        wrapper.preferredFilename = "Tree.png"
        mixed.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper)))
        let only = mixed.attributedSubstring(from: NSRange(location: 8, length: 1))
        mixed.append(NSAttributedString(string: " After."))
        func rtfd(_ string: NSAttributedString) -> Data { string.rtfd(from: NSRange(location: 0, length: string.length)) ?? Data() }
        let both = await saved([[("com.apple.flat-rtfd", rtfd(mixed)), text(mixed.string)]]).items
        check(both.map(\.kind) == [.text, .file] && both.last?.title == "Tree" && sameContent(both.last.flatMap(library.fileURL), png) && both.first?.snippet?.contains("\u{fffc}") == false, "from a document: words, and the picture among them (\(both.map(\.title)))")
        await one("a document: only a picture", [("com.apple.flat-rtfd", rtfd(only)), text(only.string)], .file, "Tree", file: "Tree.png", png)

        PretendWeb.photo = png
        func html(_ names: String...) -> (String, Data) { ("public.html", Data(names.map { "<img src=\"https://site.example/\($0)\">" }.joined(separator: "<p>x</p>").utf8)) }
        var web = await saved([[text("Some words"), html("tree.png", "missing"), ("org.chromium.source-url", Data("https://site.example/walk".utf8))]])
        check(web.items.map(\.kind) == [.text, .file] && web.items.first?.url == "https://site.example/walk" && sameContent(web.items.last.flatMap(library.fileURL), png), "from a web page: words, their page, and the picture among them (\(web.items.map(\.title)))")
        web = await saved([[html("tree.png", "big/two.png")]])
        check(web.items.count == 2 && web.items.allSatisfy { $0.kind == .file && $0.url?.hasPrefix("https://site.example/") == true }, "from a web page: two pictures, and where they are from")
        web = await saved([[html("missing"), ("public.png", png)]])
        check(web.items.count == 1 && sameContent(web.items.first.flatMap(library.fileURL), png), "from a web page: a picture that can’t be downloaded, as it was copied")

        web = await saved([[("public.url", Data("https://site.example/tree.png".utf8)), ("public.url-name", Data("tree.png".utf8)), text("https://site.example/tree.png")]])
        check(web.items.count == 1 && web.items.first?.kind == .file && sameContent(web.items.first.flatMap(library.fileURL), png), "from Safari: a picture, not only its address")
        web = await saved([[("com.apple.webarchive", odd), ("com.apple.flat-rtfd", rtfd(mixed)), html("tree.png"), text(mixed.string)]])
        check(web.items.map(\.kind) == [.text, .file], "from Safari: words, and the picture among them once (\(web.items.map(\.title)))")

        // Several at once, and nothing at all
        let several = await saved([[text("One")], [("public.url", Data("https://example.com/a".utf8))], [("public.png", png)], [("com.example.made-up", bits)]]).items
        check(several.map(\.kind) == [.text, .link, .file, .file], "four different things at once (\(several.map(\.kind)))")
        let none = await saved([[text("")]])
        check(none.items.isEmpty && none.found.things.isEmpty, "an empty text: nothing to add")
    }
    private func sameContent(_ file: URL?, _ data: Data) -> Bool { file.flatMap { try? Data(contentsOf: $0) } == data }

    // MARK: Calls (never touches the Mac's real sound: made-up samples and decisions only)

    private func callChecks() {
        /// Runs constant samples through a mixer and returns the last output frame.
        func mix(_ mixer: Mixer, media: Float, call: Float?, channels: Int = 2, frames: Int = 48000) -> [Float] {
            func list(_ values: [(Float, Int)]) -> UnsafeMutableAudioBufferListPointer {
                let list = AudioBufferList.allocate(maximumBuffers: values.count)
                for (i, (value, channels)) in values.enumerated() {
                    let data = UnsafeMutablePointer<Float>.allocate(capacity: frames * channels)
                    data.initialize(repeating: value, count: frames * channels)
                    list[i] = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(frames * channels * 4), mData: data)
                }
                return list
            }
            let input = list([(media, 2)] + (call.map { [($0, 2)] } ?? [])), output = list([(9, channels)])
            defer { for l in [input, output] { l.forEach { $0.mData?.deallocate() }; free(l.unsafeMutablePointer) } }
            mixer.process(input: input, output: output)
            let out = output[0].mData!.assumingMemoryBound(to: Float.self)
            return (0..<channels).map { out[(frames - 1) * channels + $0] }
        }
        func near(_ got: [Float], _ want: Float) -> Bool { got.allSatisfy { abs($0 - want) < 0.002 } }
        func mixer(voice: Float = 1) -> Mixer { let m = Mixer(); m.silent = false; m.callGain = voice; return m }

        check(near(mix(mixer(), media: 0.25, call: nil), 0.25), "calls: other sound passes through unchanged")
        check(near(mix(mixer(), media: 0.25, call: 0.25), 0.5), "calls: voice and other sound are added")
        check(near(mix(mixer(voice: 2), media: 0.1, call: 0.2), 0.5), "calls: the voice slider changes only the voice")
        check(near(mix(mixer(voice: 2), media: 0.9, call: 0.9), Mixer.ceiling), "calls: loud plus loud never distorts")
        check(near(mix(mixer(), media: 0.25, call: 0.25, channels: 1), 0.5), "calls: one-channel earbuds")
        let listening = Mixer()
        check(near(mix(listening, media: 0, call: nil), 0) && !listening.heard, "calls: listening to silence hears nothing")
        check(near(mix(listening, media: 0.3, call: nil), 0) && listening.heard, "calls: listening hears sound and plays none")

        check(CallAudio.calls(before: [], now: [(1, true, true), (2, true, false), (3, false, true)]) == [1],
              "calls: recording and playing is a call; dictation and music aren't")
        check(CallAudio.calls(before: [1], now: [(1, true, false)]) == [1], "calls: a quiet moment doesn't end the call")
        check(CallAudio.calls(before: [1], now: [(1, false, true)]).isEmpty, "calls: ends when the app stops recording")
        check(CA.displayName("Discord Helper (Renderer)", bundle: "") == "Discord" && CA.displayName("\u{200E}WhatsApp", bundle: "") == "WhatsApp"
              && CA.displayName("\u{200E}", bundle: "net.whatsapp.WhatsApp") == "WhatsApp", "calls: app names")
        check(Bundle.main.object(forInfoDictionaryKey: "NSAudioCaptureUsageDescription") != nil, "calls: permission text present")
    }

    @MainActor private func drawCalls() throws {
        let panel = CallsPanelController(calls: CallAudio())   // never started, so its switches do nothing here
        for (name, status) in [("off", CallAudio.Status.off), ("working", .working(app: "Claude Duet")), ("no-permission", .noPermission)] {
            panel.show(status)
            try draw("calls-\(name)", dark: name == "working", in: panel.window, size: nil)
        }
    }

    // MARK: Drawing

    @MainActor private func draw(_ name: String, dark: Bool) throws {
        try draw(name, dark: dark, in: controller?.window, size: CGSize(width: 900, height: 860))
    }

    @MainActor private func draw(_ name: String, dark: Bool, in window: NSWindow?, size: CGSize?) throws {
        guard let window, let view = window.contentView else { return }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if let size { window.setContentSize(size) }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        guard let layer = view.layer, let context = CGContext(
            data: nil, width: Int(view.bounds.width * 2), height: Int(view.bounds.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        window.effectiveAppearanceDraw { context.setFillColor(NSColor.windowBackgroundColor.cgColor) }
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: 2, y: 2)
        if layer.contentsAreFlipped() { context.translateBy(x: 0, y: view.bounds.height); context.scaleBy(x: 1, y: -1) }
        layer.render(in: context)
        let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "window-\(name).png"))
    }

    /// The families of every letter in it. Not of signs and emoji, for which macOS takes others by itself.
    @MainActor private static func fonts(in view: NSView) -> Set<String> {
        var all = Set(view.subviews.flatMap { fonts(in: $0) })
        if let words = (view as? NSTextView)?.textStorage {
            words.enumerateAttribute(.font, in: NSRange(location: 0, length: words.length)) { font, range, _ in
                if (words.string as NSString).substring(with: range).contains(where: \.isLetter) { all.insert((font as? NSFont)?.familyName ?? "none") }
            }
        } else if let label = view as? NSTextField, label.stringValue.contains(where: \.isLetter) { all.insert(label.font?.familyName ?? "none") }
        return all
    }
    private static func areApples(_ fonts: Set<String>) -> Bool {
        !fonts.isEmpty && fonts.isSubset(of: [NSFont.systemFont(ofSize: 13).familyName!, NSFont.monospacedSystemFont(ofSize: 13, weight: .regular).familyName!])
    }

    /// What Chromium writes for a page's own types.
    private static func customData(_ pairs: [String: String]) -> Data {
        func number(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(n >> (8 * $0) & 255) } }
        func string(_ s: String) -> [UInt8] {
            let bytes = s.utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
            return number(s.utf16.count) + bytes + [UInt8](repeating: 0, count: (4 - bytes.count % 4) % 4)
        }
        let body = number(pairs.count) + pairs.flatMap { string($0.key) + string($0.value) }
        return Data(number(body.count) + body)
    }

    private static func photo(saying words: String = "") -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGradient(colors: [.systemIndigo, .systemPink, .systemOrange])!.draw(in: CGRect(x: 0, y: 0, width: 1200, height: 800), angle: 270)
        NSColor.systemYellow.setFill()
        NSBezierPath(ovalIn: CGRect(x: 480, y: 160, width: 240, height: 240)).fill()
        (words as NSString).draw(at: CGPoint(x: 120, y: 560), withAttributes: [.font: NSFont.systemFont(ofSize: 80, weight: .bold), .foregroundColor: NSColor.white])
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private static func pdf() -> Data {
        let view = NSTextView(frame: CGRect(x: 0, y: 0, width: 595, height: 842))
        view.textContainerInset = CGSize(width: 50, height: 60)
        view.string = "INVOICE 0042\n\n" + String(repeating: "One line of an ordinary document, long enough to wrap.\n", count: 24)
        view.font = .systemFont(ofSize: 16)
        return view.dataWithPDF(inside: view.bounds)
    }

    // MARK: Promised file

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String { "Promised photo.png" }
    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { promiseQueue }
    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        do { try Self.photo().write(to: url); completionHandler(nil) } catch { completionHandler(error) }
    }
}

/// Stands in for Reddit's and Redgifs' servers.
final class PretendWeb: URLProtocol {
    static var photo = Data()
    static let video = Data("not really a video".utf8)
    private(set) static var asked: Set<String> = [], passes = 0
    static var goneIsBack = false, slow = false
    static var stream = URL(filePath: "/")   // a folder with the files of one
    private static let lock = NSLock()
    private(set) static var referers: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { NSObject.cancelPreviousPerformRequests(withTarget: self) }
    override func startLoading() {
        let url = request.url!
        let passes = Self.lock.withLock {
            Self.asked.insert(url.host() ?? "")
            if let from = request.value(forHTTPHeaderField: "Referer") { Self.referers.append(from) }
            if url.lastPathComponent == "h.mp4" { Self.asked.insert("h.mp4") }
            if url.lastPathComponent == "temporary" { Self.passes += 1 }
            return Self.passes
        }
        if url.host() == "video.twimg.com", let data = try? Data(contentsOf: Self.stream.appending(path: url.lastPathComponent)) {
            while Self.slow, url.lastPathComponent == "a1.m4s" { Thread.sleep(forTimeInterval: 0.05) }   // the pictures come, the sound waits
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if url.host() == "site.example" {
            let parts = url.pathComponents.dropFirst(), photo = Self.photo
            let (type, data): (String, Data)
            switch parts.first {
            case "tree.png", "big", "small": (type, data) = ("image/png", photo)
            case "gone.png" where Self.goneIsBack: (type, data) = ("application/octet-stream", photo)
            case "large": (type, data) = ("image/png", photo + Data(count: 3_000_000))
            case "look":
                switch parts.last {
                case "one.css": (type, data) = ("text/css", Data("@import 'two.css';\n@font-face { font-family: Fine; src: url(fine.woff2) format('woff2'); unicode-range: U+0000-00FF }\n@font-face { font-family: Fine; font-weight: 700; src: url(bold.woff2) }\nbody { background: url(back.png) } i { background: url(unused.png) }".utf8))
                case "two.css": (type, data) = ("text/css", Data("h1 { color: rgb(1, 2, 3) }".utf8))
                case "icons.svg": (type, data) = ("image/svg+xml", Data("<svg><symbol id='dog'></symbol><symbol id='cat' viewBox='0 0 9 9'><path d='M0 0h9v9z'/></symbol></svg>".utf8))
                case "back.png", "unused.png": (type, data) = ("image/png", photo)
                default: (type, data) = ("font/woff2", Data("wOF2 not really".utf8))
                }
            case "comic":   // also the next page's picture, a logo, and an icon
                let n = Int(parts.last ?? "") ?? 0
                (type, data) = ("text/html", Data("<img src='/logo.png' width=400 height=90><img src='/i/\(n).png' width=16 height=16><a href='/comic/\(n + 1)/'><img class=x data-src=\"/big/comic\(n).png\" src='data:image/gif;base64,R0'></a><img src='/big/comic\(n + 1).png'>".utf8))
            case "long" where url.query() != "p=1" || Self.goneIsBack:   // with a link to another comic
                let first = url.query() == "p=1" ? 1 : 7
                (type, data) = ("text/html", Data(((first..<first + 3).map { "<a class=x href='/comic/\($0)/'>\n<img src='/small/\($0)t.png'></a>" }.joined() + "<a href='/other/1/'><img src='/small/o.png'></a><a href='/comic/9/'>Last</a>").utf8))
            case "scripted": (type, data) = ("text/html", Data("<script>pages = [\((1...6).map { "\"https:\\/\\/site.example\\/big\\/scripted\($0).png\"" }.joined(separator: ","))]</script><img src='/logo.png'>".utf8))
            default: (type, data) = ("", Data())
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: type.isEmpty ? 404 : 200, httpVersion: nil, headerFields: ["Content-Type": type, "Content-Length": "\(data.count)"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        if url.host() == "pbs.twimg.com", url.path.hasPrefix("/media/") || url.path.hasPrefix("/profile_images/") {
            if Self.slow, url.lastPathComponent == "wait.png" { return perform(#selector(startLoading), with: nil, afterDelay: 0.05) }   // asleep, it would hold up the others
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.photo)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let hasPass = request.value(forHTTPHeaderField: "Authorization") == "Bearer pass"
        let (status, type, data): (Int, String, Data) = switch url.absoluteString {
        case "https://i.redd.it/one.png", "https://pbs.twimg.com/still.jpg": (200, "image/png", Self.photo)
        case "https://i.redd.it/gone.png" where Self.goneIsBack: (200, "image/png", Self.photo)
        case "https://api.redgifs.com/v2/gifs/happycat" where passes == 1: (401, "application/json", Data("{}".utf8))
        case "https://api.redgifs.com/v2/auth/temporary": (200, "application/json", Data(#"{"token":"pass"}"#.utf8))
        case "https://api.redgifs.com/v2/gifs/happycat" where hasPass:
            (200, "application/json", Data(#"{"gif":{"urls":{"sd":"https://media.redgifs.com/s.mp4","hd":"https://media.redgifs.com/h.mp4","html":null}}}"#.utf8))
        case "https://media.redgifs.com/h.mp4": (403, "text/html", Data())
        case "https://media.redgifs.com/s.mp4": (200, "video/mp4", Self.video)
        default: (404, "text/html", Data("Not found".utf8))
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Ends the test with the exception's own words; AppKit would otherwise swallow it and leave the test hanging.
final class SelfTestApplication: NSApplication {
    override func reportException(_ exception: NSException) {
        let report = ["FAIL  exception \(exception.name.rawValue): \(exception.reason ?? "")"] + exception.callStackSymbols.prefix(16) + ["1 FAILED"]
        if let folder = SelfTest.requestedFolder {
            try? report.joined(separator: "\n").write(to: folder.appending(path: "result.txt"), atomically: true, encoding: .utf8)
        }
        exit(1)
    }
}

private extension NSWindow {
    func effectiveAppearanceDraw(_ body: () -> Void) { effectiveAppearance.performAsCurrentDrawingAppearance(body) }
}
