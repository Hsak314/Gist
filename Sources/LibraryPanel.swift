import AppKit

/// Says where the library is, and moves it.
enum LibraryPanel {
    static func show(_ library: Library) {
        let folder = library.itemsFolder, drive = LibraryFolder.iCloudDrive
        let isInDrive = drive.map { folder.path.hasPrefix($0.path + "/") } ?? false
        let alert = NSAlert()
        alert.messageText = isInDrive ? "Your library is in iCloud Drive." : LibraryFolder.chosen == nil ? "Your library is only on this Mac." : "Your library is in “\(folder.lastPathComponent)”."
        alert.informativeText = "\(readable(folder))\n\nEvery item is a folder with ordinary files. Moving copies everything, checks it, and leaves the old folder until you say so."
        var actions: [() -> Void] = []
        func add(_ title: String, _ action: @escaping () -> Void) { alert.addButton(withTitle: title); actions.append(action) }
        if let drive, !isInDrive { add("Move to iCloud Drive") { move(library, to: drive) } }
        add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
        add("Move Elsewhere…") { choose().map { move(library, to: $0) } }
        add("Cancel") {}
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        let answer = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if actions.indices.contains(answer) { actions[answer]() }
    }

    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose a folder for the library."
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func readable(_ folder: URL) -> String {
        let path = (folder.path as NSString).abbreviatingWithTildeInPath
        return path.replacingOccurrences(of: "~/Library/Mobile Documents/com~apple~CloudDocs", with: "iCloud Drive")
    }

    private static func move(_ library: Library, to folder: URL) {
        let place: URL
        do { place = try LibraryFolder.place(in: folder) } catch { NSAlert(error: error).runModal(); return }
        library.move(to: place) { result in
            // After the change has reached the window.
            DispatchQueue.main.async {
                switch result {
                case .failure(let error):
                    let alert = NSAlert(error: error)
                    alert.messageText = "The library stays where it was."
                    alert.runModal()
                case .success(let old):
                    LibraryFolder.chosen = place
                    let alert = NSAlert()
                    alert.messageText = "Your library is now in “\(readable(place))”."
                    alert.informativeText = "The old copy is still in “\(readable(old))”. Nothing uses it any more."
                    alert.addButton(withTitle: "Keep Old Copy")
                    alert.addButton(withTitle: "Move Old Copy to Trash")
                    if alert.runModal() == .alertSecondButtonReturn {
                        do { try FileManager.default.trashItem(at: old, resultingItemURL: nil) } catch { NSAlert(error: error).runModal() }
                    }
                }
            }
        }
    }
}
