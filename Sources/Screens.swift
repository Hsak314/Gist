import AppKit
import ApplicationServices
import ScreenCaptureKit
import UniformTypeIdentifiers

/// What was on the screen when something was added: the window in front, and all of the screen it was on. Taken before the panel is there,
/// kept only if the owner says so. Needs Screen Recording, which is asked for only with a button.
enum Screens {
    struct Taken { var app: CGImage?, screen: CGImage? }
    enum Choice: Hashable { case app, screen, none }

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    static func take(of app: pid_t) async -> Taken {
        guard isAllowed, let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return Taken() }
        // Of that app's windows in their order, which only this list has.
        let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? [])
            .filter { $0[kCGWindowOwnerPID] as? pid_t == app && $0[kCGWindowLayer] as? Int == 0 }.compactMap { $0[kCGWindowNumber] as? CGWindowID }
        let windows = order.compactMap { id in all.windows.first { $0.windowID == id && $0.frame.width > 100 && $0.frame.height > 60 } }
        let window = front(windows.map(\.frame), focused: focused(in: app)).map { windows[$0] }
        let display = all.displays.max { a, b in
            func shared(_ display: SCDisplay) -> CGFloat { window.map { let part = $0.frame.intersection(display.frame); return part.isNull ? 0 : part.width * part.height } ?? (display.displayID == CGMainDisplayID() ? 1 : 0) }
            return shared(a) < shared(b)
        }
        let own = all.applications.filter { $0.processID == getpid() }
        async let one = picture(window.map { SCContentFilter(desktopIndependentWindow: $0) })
        async let whole = picture(display.map { SCContentFilter(display: $0, excludingApplications: own, exceptingWindows: []) })
        return await Taken(app: one, screen: whole)
    }
    /// Which of them is the one in use. Browsers put windows of their own over theirs, for hidden toolbars and the address of a link: they are in
    /// front, and nearly empty. So the one the app says has the keyboard, or else the first that isn't much smaller than the largest.
    static func front(_ frames: [CGRect], focused: CGRect?) -> Int? {
        func far(_ a: CGRect, _ b: CGRect) -> CGFloat { abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) }
        if let focused, let nearest = frames.indices.min(by: { far(frames[$0], focused) < far(frames[$1], focused) }), far(frames[nearest], focused) < 20 { return nearest }
        let largest = frames.map { $0.width * $0.height }.max() ?? 0
        return frames.firstIndex { $0.width * $0.height >= largest * 0.3 }
    }
    private static func focused(in app: pid_t) -> CGRect? {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.5)
        func value(_ element: AXUIElement, _ name: String) -> AnyObject? { var value: AnyObject?; return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil }
        guard let window = value(element, kAXFocusedWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID(),
              let place = value(window as! AXUIElement, kAXPositionAttribute), let size = value(window as! AXUIElement, kAXSizeAttribute) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(place as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
    private static func picture(_ filter: SCContentFilter?) async -> CGImage? {
        guard let filter else { return nil }
        let settings = SCStreamConfiguration(), scale = CGFloat(filter.pointPixelScale)
        settings.width = Int(filter.contentRect.width * scale)
        settings.height = Int(filter.contentRect.height * scale)
        settings.showsCursor = false
        settings.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings)
    }

    /// HEIC beside something else: a tenth of the size. PNG where it's the thing itself, which any app and site takes.
    static func data(_ picture: CGImage, _ type: UTType) throws -> Data {
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(writer, picture, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
