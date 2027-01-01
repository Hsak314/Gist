import AppKit

/// The reverse of `DropReader`: what a saved item gives to other apps, dragged out or opened.
extension Library {
    static let folderType = NSPasteboard.PasteboardType("local.gist.folder")

    /// What another app receives when the item is dragged to it. Nil if its file is gone.
    func pasteboardWriter(for item: Item) -> NSPasteboardWriting? {
        switch item.kind {
        case .file:
            return existingFile(of: item).map { $0 as NSURL }
        case .link:
            guard let url = item.url else { return nil }
            let out = NSPasteboardItem()
            out.setString(url, forType: .URL)
            out.setString(item.title, forType: .init("public.url-name"))
            out.setString(url, forType: .string)
            return out
        case .text:
            guard let file = existingFile(of: item), let data = try? Data(contentsOf: file) else { return nil }
            let out = NSPasteboardItem()
            addFormatting(beside: file, to: out)
            out.setString(String(decoding: data, as: UTF8.self), forType: .string)
            return out
        case .color:
            return item.nsColor
        case .folder:   // only for this app: into another folder
            let out = NSPasteboardItem()
            out.setString(item.id.uuidString, forType: Self.folderType)
            return out
        }
    }

    func existingFile(of item: Item) -> URL? {
        fileURL(of: item).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    /// The item's record is written last. If the plain text is newer than that, it was opened and edited since, and the
    /// formatted version holds the old words. (That one's own date is no help: it is from before it was written.)
    private func addFormatting(beside file: URL, to out: NSPasteboardItem) {
        func changed(_ url: URL) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        let content = file.deletingLastPathComponent()
        guard let plain = changed(file), let saved = changed(content.deletingLastPathComponent().appending(path: "item.json")),
              plain <= saved else { return }
        for (name, type) in [("Text.rtfd", NSPasteboard.PasteboardType.rtfd), ("Text.rtf", .rtf), ("Text.html", .html)] {
            let rich = content.appending(path: name)
            guard FileManager.default.fileExists(atPath: rich.path) else { continue }
            let data = type == .rtfd ? (try? FileWrapper(url: rich))?.serializedRepresentation : (try? Data(contentsOf: rich))
            if let data { out.setData(data, forType: type) }
        }
    }
}
