import AppKit
import ApplicationServices
import UniformTypeIdentifiers

/// Adds what is in front, in any app, with both ⌘ and both ⌥ keys: what is selected, or else the open web page or document. It copies, as ⌘C
/// does, because that works everywhere, and puts back what was on the clipboard. Files stay where they are: a link to them is saved.
/// Needs Accessibility, which macOS asks for reading another app's window and for pressing ⌘C in it. The keys are noticed without it.
@MainActor final class Capture {
    /// What would be added.
    struct Found {
        var things: [Dropped] = []
        /// Where a text or picture was selected.
        var source: String?
        var from: Item.From?
        /// What else the other app gave along, for each of its things.
        var extras: [Extras] = []
        /// What was on the screen, once it's there.
        var screens: Task<Screens.Taken, Never>?
        /// There was nothing else to add.
        var isScreen = false
        /// Already saved: a link to this file.
        var already: UUID?
        /// It's a web page, but only its address could be had: what the panel says about it.
        var onlyLink: String?
        /// Pictures downloaded for this.
        var temporary: URL?
        var refusal: String?
        /// What is downloaded of it while the panel asks.
        var draft: Draft?
        /// It's a post or page with answers or comments, and the page can load more.
        var canMore = false
    }

    private let library: Library, show: (UUID) -> Void
    private let overlay = CaptureOverlay()
    private let downloads: Downloads
    private var monitors: [Any] = [], isHeld = false, work: Task<Void, Never>?
    /// What the panel shows, and how many answers it wants of it.
    private var current: Found?, wanted: Int?, more: Task<Void, Never>?

    init(library: Library, downloads: Downloads = Downloads(), show: @escaping (UUID) -> Void) {
        self.library = library
        self.downloads = downloads
        self.show = show
    }

    // MARK: The keys

    func start() {
        // macOS says when Accessibility changes. Listening starts anew then.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.listen() } }
        }
        listen()
        if !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: "ToldAboutCapture") {
            UserDefaults.standard.set(true, forKey: "ToldAboutCapture")
            explain()
        }
    }

    private func listen() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = [NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in MainActor.assumeIsolated { self?.keysChanged(event) } },
                    NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in MainActor.assumeIsolated { self?.keysChanged(event) }; return event }].compactMap { $0 }
    }

    /// macOS's own bits for left and right ⌘, left and right ⌥.
    static let keys: UInt = 0x8 | 0x10 | 0x20 | 0x40
    static func areKeys(_ flags: UInt) -> Bool { flags & keys == keys && NSEvent.ModifierFlags(rawValue: flags).isDisjoint(with: [.shift, .control]) }

    private func keysChanged(_ event: NSEvent) {
        let flags = event.modifierFlags.rawValue
        if flags & Self.keys == 0 { isHeld = false }
        guard Self.areKeys(flags), !isHeld else { return }
        isHeld = true
        if overlay.isAsking { return overlay.confirm() }   // the same keys again: yes
        begin()
    }

    /// Says how it works, and helps with the permission. `isBlocked`: the keys were pressed without it.
    func explain(isBlocked: Bool = false) {
        guard NSApp.modalWindow == nil else { return }
        let alert = NSAlert(), isOn = AXIsProcessTrusted()
        alert.messageText = isBlocked ? "\(AppDelegate.appName) can’t see other apps yet" : "Add anything, from any app"
        alert.informativeText = isBlocked ? "To add what is selected or open in another app, turn on \(AppDelegate.appName) in System Settings › Privacy & Security › Accessibility. It may ask for an administrator’s password." : """
        Press both ⌘ and both ⌥ keys at the same time. \(AppDelegate.appName) shows what it would add: what is selected, or else the web page or document in front. ⏎ or the same keys add it, esc doesn’t.

        Files stay where they are: \(AppDelegate.appName) keeps a link to the original. It works while \(AppDelegate.appName) is open.
        """ + (isOn ? "" : "\n\nmacOS allows this only with Accessibility turned on for \(AppDelegate.appName), in System Settings › Privacy & Security. It may ask for an administrator’s password.")
        alert.addButton(withTitle: isOn ? "OK" : "Turn On…")
        if !isOn { alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}" }
        if isBlocked {   // another app is in front
            NSApp.activate(ignoringOtherApps: true)
            alert.window.level = .modalPanel
        }
        if alert.runModal() == .alertFirstButtonReturn, !isOn {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
    }

    // MARK: Adding

    private func begin() {
        guard work == nil, let app = NSWorkspace.shared.frontmostApplication, app != .current else { return }
        // Both versions may be open: the one being tested answers.
        let id = Bundle.main.bundleIdentifier ?? ""
        if !id.hasSuffix(".dev"), !NSRunningApplication.runningApplications(withBundleIdentifier: id + ".dev").isEmpty { return }
        guard AXIsProcessTrusted() else { return explain(isBlocked: true) }   // it would find nothing, whatever is in front
        overlay.wait()
        work = Task { [self] in
            let id = app.processIdentifier, screens = Task { await Screens.take(of: id) }   // now, before the panel is there
            var found = await look(in: app)
            if found.refusal == nil, Screens.isAllowed {
                found.screens = screens
                if found.things.isEmpty {
                    let taken = await screens.value
                    if let picture = taken.app ?? taken.screen {
                        found.isScreen = true
                        found.things = [.data([], title: "Screenshot of \(found.from?.app ?? "the screen")", source: found.source)]
                        overlay.picture = NSImage(cgImage: picture, size: .zero)
                    }
                }
            }
            work = nil
            if found.things.count == 1, let thing = found.things.first { found.draft = library.draft(thing) }
            (current, wanted) = (found, nil)
            overlay.onCount = { [weak self] in self?.ask(for: $0, of: id) }
            overlay.ask(found, folders: library.folderTree) { [self] answer in
                let found = current ?? found
                current = nil
                Task {
                    switch answer {
                    case .add(let added): await save(found, added)
                    case .show: if let id = found.already { show(id) }
                    case .cancel: found.draft?.drop()
                    }
                    var folders = [found.temporary]
                    if case .add(let added) = answer { folders.append(added.inbox) }
                    for folder in folders.compactMap(\.self) { library.whenWritten { try? FileManager.default.removeItem(at: folder) } }   // saving moves the files out of it
                }
            }
        }
    }

    /// The screenshot is taken and written while the panel is gone already.
    func save(_ found: Found, _ added: CaptureOverlay.Added) async {
        let taken = await found.screens?.value, picture = added.screen == .app ? taken?.app ?? taken?.screen : added.screen == .screen ? taken?.screen ?? taken?.app : nil
        var things = found.things, all = Extras(note: added.note, from: found.from, screenshot: found.isScreen ? nil : picture)
        if found.isScreen {
            guard let picture, let data = await Task.detached(operation: { try? Screens.data(picture, .png) }).value else { return }
            things = [.data([(UTType.png.identifier, data)], title: things[0].name, source: found.source)]
        }
        var extras = things.indices.map { found.extras.indices.contains($0) ? found.extras[$0] : Extras() }, draft = found.draft
        var ids = added.ids
        if added.isLink, let link = things.first?.link {   // nothing else of it
            (things, extras, ids[0]) = ([link], [Extras()], UUID())   // where its own would lie is being deleted
            draft?.drop()
            draft = nil
        }
        let own = things.count
        things += added.attached.compactMap(\.thing)
        extras += added.attached.map(\.extras)
        if things.count == 1 { all.raw = extras[0].raw }
        library.save(things, as: ids, from: found.source, ofFirst: own, into: added.folder, with: things.count > 1 ? extras : [], together: all, draft: draft)
    }

    private func look(in app: NSRunningApplication) async -> Found {
        let place = await Place.of(app)
        var found = place.copies == false ? Found() : await copied(place)   // some apps beep when there is nothing to copy
        if found.things.isEmpty, found.refusal == nil {
            if let document = place.document { found.things = [.file(document)] }
            else if place.web == nil, let words = await Place.message(in: app) { found.things = [.text(words, rich: nil)] }
            else if let web = place.web { found.things = [.link(web, title: place.title)]; found.onlyLink = "Only the link: the Gist extension didn’t answer. Reload the extension, then the page" }
        }
        if found.source == nil { found.source = place.web?.absoluteString }
        found.from = Item.From(app: app.localizedName, bundle: app.bundleIdentifier, window: place.title, address: (place.web ?? place.document)?.absoluteString ?? found.source)
        if let document = place.document {
            found.source = document.absoluteString
            if case .data(let copies, _, _)? = found.things.first, found.things.count == 1, copies.contains(where: { Self.isWhole($0.data, of: document) }) { (found.things, found.extras) = ([.file(document)], []) }
        }
        found.things = found.things.map { if case .file(let file) = $0, Self.stays(file) { .linked(file) } else { $0 } }
        if found.things.count == 1, case .linked(let file)? = found.things.first {
            let path = file.resolvingSymlinksInPath().path
            found.already = library.items.first { $0.linked.map { URL(filePath: $0).resolvingSymlinksInPath().path } == path || library.content(of: $0).appending(path: $0.file ?? "").resolvingSymlinksInPath().path == path }?.id
        }
        return found
    }

    /// Whether a file is somewhere the owner keeps it. Not where apps put theirs for a while: a link to those would soon lead nowhere.
    static func stays(_ file: URL) -> Bool {
        let path = file.resolvingSymlinksInPath().path, library = URL.libraryDirectory.path + "/"
        if ["/private/", "/var/", "/tmp/"].contains(where: path.hasPrefix) || path.contains("/.Trash/") || path.contains(".photoslibrary/") { return false }
        return !path.hasPrefix(library) || ["Mobile Documents/", "CloudStorage/"].contains { path.hasPrefix(library + $0) }
    }

    /// A picture copied out of the file it is in, all of it.
    static func isWhole(_ data: Data, of file: URL) -> Bool {
        func size(_ source: CGImageSource?) -> [Int]? {
            guard let source, CGImageSourceGetCount(source) == 1, let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
            return [facts[kCGImagePropertyPixelWidth], facts[kCGImagePropertyPixelHeight]].compactMap { $0 as? Int }.sorted()   // it may lie on its side in the file
        }
        guard let copy = size(CGImageSourceCreateWithData(data as CFData, nil)), copy.count == 2 else { return false }
        return copy == size(CGImageSourceCreateWithURL(file as CFURL, nil))
    }

    // MARK: More answers

    private func ask(for count: Int, of app: pid_t) {
        wanted = count
        guard more == nil else { return }   // it sees that
        more = Task { [self] in
            while let count = wanted {
                wanted = nil
                let new = await answers(count, of: app)
                guard wanted == nil, overlay.isAsking, var found = current else { continue }
                if let new, new.things.count == 1, let thing = new.things.first, Self.isSame(thing, found.things.first) {
                    (found.things, found.extras) = (new.things, new.extras)
                    found.draft?.want(thing)
                    current = found
                    overlay.update(found)
                } else { overlay.update(nil) }
            }
            more = nil
        }
    }
    private static func isSame(_ new: Dropped, _ old: Dropped?) -> Bool {
        switch (new, old) {
        case (.post(let new), .post(let old)): new.url == old.url
        case (.page(let new), .page(let old)): new.url == old.url
        default: false
        }
    }
    /// The browser still has its page in front, though the panel has the keyboard. So these keys go to that app only: a paste with the number,
    /// then copies until the page has them all. What was on the clipboard is back after each.
    private func answers(_ count: Int, of app: pid_t) async -> Found? {
        let board = NSPasteboard.general
        var kept = Self.content(of: board), last = board.changeCount, heard = Date()
        func putBack() { Self.restore(kept, to: board); last = board.changeCount }
        board.clearContents()
        board.setData(Post.customData([(Self.moreType, String(count))]), forType: Post.pasteboardType)
        Self.press(9, in: app)
        try? await Task.sleep(for: .milliseconds(300))
        putBack()
        while wanted == nil, overlay.isAsking {
            if board.changeCount != last { kept = Self.content(of: board) }   // the owner copied something meanwhile
            let before = board.changeCount, end = Date().addingTimeInterval(3)
            Self.press(8, in: app)
            while board.changeCount == before, Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
            guard board.changeCount != before else {
                if Date().timeIntervalSince(heard) > 8 { return nil }
                continue
            }
            for _ in 0..<20 where board.pasteboardItems?.first?.types.isEmpty != false { try? await Task.sleep(for: .milliseconds(10)) }
            try? await Task.sleep(for: .milliseconds(40))
            let page = board.pasteboardItems?.first?.data(forType: Post.pasteboardType).map(Post.customData) ?? [:]
            heard = Date()
            if page[Self.wait] == nil {
                let found = await read(board, page)
                putBack()
                return found
            }
            page[Self.countType].flatMap { Int($0) }.map(overlay.tell)
            putBack()
            for _ in 0..<6 where wanted == nil && overlay.isAsking { try? await Task.sleep(for: .milliseconds(100)) }
        }
        return nil
    }

    // MARK: Copying

    private static let moreType = "application/x-gist-more", countType = "application/x-gist-count"
    private static func content(of board: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] { (board.pasteboardItems ?? []).map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } } }
    private static let wait = "application/x-gist-wait", title = "application/x-gist-title", concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private func copied(_ place: Place) async -> Found {
        // The keys are still down. Most apps go by the copy's own keys, but not all.
        for _ in 0..<50 where !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: [.maskCommand, .maskAlternate]) { try? await Task.sleep(for: .milliseconds(10)) }
        let board = NSPasteboard.general, before = board.changeCount
        let kept = Self.content(of: board)
        defer { if board.changeCount != before { Self.restore(kept, to: board) } else { undoLate(kept, on: board, before) } }
        let end = Date().addingTimeInterval(12)
        var found = Found(), limit = place.copies == true ? 3 : place.web != nil ? 2.5 : 0.8   // a busy browser is slow
        while Date() < end {
            let count = board.changeCount
            Self.press(8)
            let last = Date().addingTimeInterval(limit)
            while board.changeCount == count, Date() < last { try? await Task.sleep(for: .milliseconds(10)) }
            guard board.changeCount != count else { break }
            // Apps first empty it and then fill it.
            for _ in 0..<20 where board.pasteboardItems?.first?.types.isEmpty != false { try? await Task.sleep(for: .milliseconds(10)) }
            try? await Task.sleep(for: .milliseconds(40))
            let first = board.pasteboardItems?.first, page = first?.data(forType: Post.pasteboardType).map(Post.customData) ?? [:]
            if first?.types.contains(Self.concealed) == true { return Found(refusal: "This is a password, so it isn’t saved.") }
            if page[Self.wait] == nil { overlay.hold() }   // an app may take seconds to hand over a picture
            found = await read(board, page)
            guard page[Self.wait] != nil else { break }   // the extension is still putting the page together; so far there's its link
            limit = max(1, end.timeIntervalSinceNow)
            try? await Task.sleep(for: .milliseconds(150))
        }
        return found
    }

    func read(_ board: NSPasteboard, _ page: [String: String]) async -> Found {
        var found = Found()
        let first = board.pasteboardItems?.first, drop = DropReader(board)
        found.source = first?.string(forType: .init("org.chromium.source-url"))
        found.things = drop.ready + drop.promises.compactMap(\.fallback)   // only a drag makes the other app write its files
        found.extras = drop.extras(of: board)
        found.canMore = page[Self.moreType] != nil
        if case .link(let url, nil)? = found.things.first, page[Self.title] != nil {   // the extension's, without the page
            found.things = [.link(url, title: page[Self.title].flatMap(Dropped.firstLine))]
            found.onlyLink = "Only the link"   // as on a timeline, with the pointer on no post
        }
        // Pictures of a web page: only their addresses are in what it copies, or a smaller version.
        guard board.pasteboardItems?.count == 1, found.things.count < 2, let first else { return found }   // Safari's are among its words already
        var pictures = first.string(forType: .html).map(Self.pictures) ?? []
        // Safari copies a picture as its address.
        if pictures.isEmpty, first.types.contains(.URL), case .link(let url, _)? = found.things.first, Downloads.isPublic(url), UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true { pictures = [url] }
        guard !pictures.isEmpty else { return found }
        let hasWords = if case .text? = found.things.first { true } else { false }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Capture-\(UUID().uuidString)", directoryHint: .isDirectory)
        let files = await downloaded(pictures, in: folder, icons: !hasWords)
        found.temporary = folder
        if hasWords { found.things += files.compactMap(\.self) }
        else if files.contains(where: { $0 != nil }) || !found.things.contains(where: { if case .data = $0 { true } else { false } }) {
            found.things = zip(pictures, files).map { $1 ?? .link($0, title: nil) }
        }   // else the copied picture itself will do
        return found
    }

    /// The addresses of selected pictures.
    static func pictures(in html: String) -> [URL] {
        var seen: Set<URL> = []
        return html.matches(of: #/<img\b[^>]*?\ssrc="([^"]+)"/#.ignoresCase()).compactMap { URL(string: $0.1.replacingOccurrences(of: "&amp;", with: "&")) }
            .filter { Downloads.isPublic($0) && seen.insert($0).inserted }.prefix(20).map { $0 }
    }

    /// In the same order; nil where there was none, or only an icon.
    private func downloaded(_ pictures: [URL], in folder: URL, icons: Bool) async -> [Dropped?] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var names: Set<String> = []
        let wanted = pictures.map { url in
            var name = String(url.deletingPathExtension().lastPathComponent.map { "/:".contains($0) ? "-" : $0 }.prefix(60)).trimmingCharacters(in: ["."])
            if name.isEmpty { name = "Picture" }
            while !names.insert(name).inserted { name += " \(names.count)" }
            return (url, name)
        }
        return await withTaskGroup(of: (Int, Dropped?).self) { [downloads] group in
            for (index, (url, name)) in wanted.enumerated() {
                group.addTask {
                    let media = await downloads.patiently(url.absoluteString, .photo, as: name, in: folder, Progress(totalUnitCount: 100), Downloads.Terms(onlyPublic: true))
                    guard let file = media.file.map({ folder.appending(path: $0) }) else { return (index, nil) }
                    if !icons, DropReader.isIcon(CGImageSourceCreateWithURL(file as CFURL, nil)) { return (index, nil) }
                    return (index, .received(file, source: url.absoluteString))
                }
            }
            var found = [Dropped?](repeating: nil, count: wanted.count)
            for await (index, thing) in group { found[index] = thing }
            return found
        }
    }

    /// The other app may still answer after Gist gave up. While the panel asks, nobody else copies.
    private func undoLate(_ kept: [[(NSPasteboard.PasteboardType, Data)]], on board: NSPasteboard, _ before: Int) {
        Task {
            for n in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                if board.changeCount != before { return Self.restore(kept, to: board) }
                if n > 2, !overlay.isAsking { return }
            }
        }
    }

    /// As it was. Marked, so that apps that keep a history of the clipboard don't list it again.
    private static func restore(_ kept: [[(NSPasteboard.PasteboardType, Data)]], to board: NSPasteboard) {
        board.clearContents()
        let items = kept.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        guard !items.isEmpty else { return }
        items[0].setString("", forType: .init("org.nspasteboard.TransientType"))
        board.writeObjects(items)
    }

    /// ⌘ and this key (8 is C, 9 is V), with no others, whatever is held down. `app`: only there, whatever has the keyboard.
    private static func press(_ key: CGKeyCode, in app: pid_t? = nil) {
        let source = CGEventSource(stateID: .privateState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand
            if let app { event?.postToPid(app) } else { event?.post(tap: .cghidEventTap) }
        }
    }
}

/// What macOS says about the window in front.
struct Place {
    var title: String?
    /// The file or folder it shows.
    var document: URL?
    var web: URL?
    /// Whether the app says there is something to copy. Nil: it can't be relied on.
    var copies: Bool?

    static func of(_ app: NSRunningApplication) async -> Place {
        let pid = app.processIdentifier, id = app.bundleIdentifier ?? "", name = app.localizedName ?? ""
        let browsers = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier })
        return await Task.detached(priority: .userInitiated) {   // the other app may be slow to answer
            AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
            var place = Place()
            let element = AXUIElementCreateApplication(pid)
            if let window = part(element, kAXFocusedWindowAttribute) ?? part(element, kAXMainWindowAttribute) {
                place.title = (value(window, kAXTitleAttribute) as? String).map { $0.hasSuffix(" - \(name)") ? String($0.dropLast(name.count + 3)) : $0 }
                let shown = (value(window, kAXDocumentAttribute) as? String).flatMap(URL.init(string:))
                if let shown, shown.isFileURL, FileManager.default.fileExists(atPath: shown.path) { place.document = shown.standardizedFileURL }
                if browsers.contains(id) { place.web = shown.flatMap(address) ?? address(in: window) }
            }
            if id.hasPrefix("com.apple.") { place.copies = canCopy(element) }
            return place
        }.value
    }

    private static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private static func part(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        value(element, name).flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }
    private static func parts(_ element: AXUIElement) -> [AXUIElement] { value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

    /// Whether Copy in the menus can be chosen. Found by its key, whatever its name is.
    private static func canCopy(_ app: AXUIElement) -> Bool? {
        guard let bar = part(app, kAXMenuBarAttribute) else { return nil }
        let menus = parts(bar)
        for index in [3, 2, 4] + menus.indices.filter({ $0 < 2 || $0 > 4 }) where menus.indices.contains(index) {   // Edit is the fourth nearly everywhere
            for item in parts(menus[index]).flatMap(parts) where value(item, kAXMenuItemCmdCharAttribute) as? String == "C" && value(item, kAXMenuItemCmdModifiersAttribute) as? Int == 0 {
                return value(item, kAXEnabledAttribute) as? Bool
            }
        }
        return nil
    }

    /// The words of the message open in an app for mail, which shows it as a web page. With nothing selected, the message is what's meant.
    static func message(in app: NSRunningApplication) async -> String? {
        let pid = app.processIdentifier, place = app.bundleURL?.standardizedFileURL
        func opens(_ address: String) -> Bool { NSWorkspace.shared.urlsForApplications(toOpen: URL(string: address)!).contains { $0.standardizedFileURL == place } }
        guard place != nil, opens("mailto:a@example.com"), !opens("https://example.com") else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let element = AXUIElementCreateApplication(pid), end = Date().addingTimeInterval(2)
            guard let window = part(element, kAXFocusedWindowAttribute) ?? part(element, kAXMainWindowAttribute) else { return nil }
            var lines: [String] = [], line = "", length = 0
            func close() {
                let words = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !words.isEmpty { lines.append(words) }
                line = ""
            }
            func read(_ element: AXUIElement, _ isInside: Bool, _ depth: Int) {
                guard depth < 80, length < 500_000, Date() < end else { return }
                let role = value(element, kAXRoleAttribute) as? String ?? "", isInside = isInside || role == "AXWebArea"
                if role == kAXStaticTextRole {
                    guard isInside, let words = value(element, kAXValueAttribute) as? String else { return }
                    line += words
                    length += words.count
                    return
                }
                let isLine = role != "AXLink"   // links stand among the words of a line, the rest are paragraphs
                if isInside, isLine { close() }
                for one in parts(element) { read(one, isInside, depth + 1) }
                if isInside, isLine { close() }
            }
            read(window, false, 0)
            close()
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }.value
    }

    private static func address(_ url: URL) -> URL? { ["http", "https"].contains(url.scheme?.lowercased()) && url.host() != nil ? url : nil }
    /// What the address bar says, or the page itself where the browser tells.
    private static func address(in window: AXUIElement) -> URL? {
        var waiting = [window], bar: URL?
        let end = Date().addingTimeInterval(1)
        for _ in 0..<500 where !waiting.isEmpty && Date() < end {
            let element = waiting.removeFirst(), role = value(element, kAXRoleAttribute) as? String
            if role == "AXWebArea" {
                if let url = (value(element, kAXURLAttribute) as? URL).flatMap(address) { return url }
                continue
            }
            if bar == nil, role == kAXTextFieldRole || role == kAXComboBoxRole, let text = value(element, kAXValueAttribute) as? String { bar = address(written: text) }
            waiting += parts(element)
        }
        return bar
    }
    /// Browsers leave out https:// in their address bar.
    static func address(written text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.contains(" "), let url = URL(string: text.contains("://") ? text : "https://\(text)").flatMap(address), url.host()?.contains(".") == true || url.host() == "localhost" else { return nil }
        return url
    }
}
