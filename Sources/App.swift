import AppKit

@main
enum BinApp {
    @MainActor static func main() {
        let app = SelfTest.requestedFolder == nil ? NSApplication.shared : SelfTestApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var library: Library?
    private var window: ItemsWindowController?
    private let calls = CallAudio()
    private lazy var callsPanel = CallsPanelController(calls: calls)
    private var selfTest: SelfTest?
    private var capture: Capture?

    static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Bin"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.menu()
        if let folder = SelfTest.requestedFolder {
            selfTest = SelfTest(folder: folder)
            selfTest?.run()
            return
        }
        do {
            let library = try Library(folder: LibraryFolder.chosen)
            self.library = library
            window = ItemsWindowController(library: library)
            window?.showWindow(nil)
            NSApp.activate()
            calls.start()
            let capture = Capture(library: library) { [weak self] id in
                NSApp.activate(ignoringOtherApps: true)   // the other app is still in front; without this macOS may say no
                self?.window?.showWindow(nil)
                self?.window?.items.reveal(id)
            }
            self.capture = capture
            capture.start()
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "\(Self.appName) couldn’t open its library."
            if let folder = LibraryFolder.chosen {   // on a disk that isn't connected, or moved in Finder
                alert.informativeText = "It should be in “\(folder.path)”. If it was moved, choose where it is now."
                alert.addButton(withTitle: "Choose…")
                alert.addButton(withTitle: "Quit")
                if alert.runModal() == .alertFirstButtonReturn, let found = LibraryPanel.choose(), let place = try? LibraryFolder.place(in: found),
                   FileManager.default.fileExists(atPath: place.path) {
                    LibraryFolder.chosen = place
                    return applicationDidFinishLaunching(notification)
                }
            } else { alert.runModal() }
            NSApp.terminate(nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if window?.window?.isVisible != true { window?.showWindow(nil) }   // the Calls panel alone doesn't count
        return true
    }

    /// Lets files that are still being copied finish first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        library?.declineAll()
        guard let library, library.isWriting else { return .terminateNow }
        library.whenWritten { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { calls.shutdown() }

    @objc private func showLibraryFolder(_ sender: Any?) { if let library { LibraryPanel.show(library) } }
    @MainActor @objc private func explainCapture(_ sender: Any?) { capture?.explain() }
    @objc func showCalls(_ sender: Any?) { callsPanel.showWindow(sender) }
    @objc private func showItems(_ sender: Any?) { window?.showWindow(nil) }

    private static func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ build: (NSMenu) -> Void) -> NSMenu {
            let menu = NSMenu(title: title)
            build(menu)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        _ = add(appName) {
            $0.addItem(withTitle: "About \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
            $0.addItem(.separator())
            $0.addItem(withTitle: "Add From Any App…", action: #selector(explainCapture(_:)), keyEquivalent: "")
            $0.addItem(withTitle: "Library Folder…", action: #selector(showLibraryFolder(_:)), keyEquivalent: ",")
            $0.addItem(.separator())
            $0.addItem(withTitle: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            $0.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
                .keyEquivalentModifierMask = [.command, .option]
            $0.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
            $0.addItem(.separator())
            $0.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }
        _ = add("Edit") {
            $0.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            $0.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
            $0.addItem(.separator())
            for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v")] {   // for the search field
                $0.addItem(withTitle: title, action: action, keyEquivalent: key)
            }
            $0.addItem(withTitle: "Delete", action: #selector(ItemsViewController.delete(_:)), keyEquivalent: "\u{8}")
            $0.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
            $0.addItem(.separator())
            $0.addItem(withTitle: "Remove Parts", action: #selector(CutButtons.removeParts(_:)), keyEquivalent: "")
            $0.addItem(withTitle: "Restore All Parts", action: #selector(CutButtons.restoreParts(_:)), keyEquivalent: "")
            $0.addItem(.separator())
            $0.addItem(withTitle: "Find", action: #selector(ItemsWindowController.find(_:)), keyEquivalent: "f")
        }
        _ = add("Item") {
            ItemsViewController.actions.forEach($0.addItem)
            $0.addItem(.separator())
            $0.addItem(withTitle: "Out of This Folder", action: #selector(ItemsViewController.goBack(_:)), keyEquivalent: "[")
        }
        _ = add("View") {
            $0.addItem(withTitle: "Show Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s").keyEquivalentModifierMask = [.command, .control]
        }
        NSApp.windowsMenu = add("Window") {
            $0.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            $0.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            $0.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
            $0.addItem(.separator())
            $0.addItem(withTitle: "Items", action: #selector(showItems(_:)), keyEquivalent: "0")
            $0.addItem(withTitle: "Calls", action: #selector(showCalls(_:)), keyEquivalent: "1")
        }
        return bar
    }
}
