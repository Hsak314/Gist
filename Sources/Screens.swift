import AppKit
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
        // Of that app's windows the frontmost; only this list is in that order.
        let order = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? [])
            .filter { $0[kCGWindowOwnerPID] as? pid_t == app && $0[kCGWindowLayer] as? Int == 0 }.compactMap { $0[kCGWindowNumber] as? CGWindowID }
        let window = order.lazy.compactMap { id in all.windows.first { $0.windowID == id && $0.frame.width > 100 && $0.frame.height > 60 } }.first
        let display = all.displays.max { a, b in
            func shared(_ display: SCDisplay) -> CGFloat { window.map { let part = $0.frame.intersection(display.frame); return part.isNull ? 0 : part.width * part.height } ?? (display.displayID == CGMainDisplayID() ? 1 : 0) }
            return shared(a) < shared(b)
        }
        let own = all.applications.filter { $0.processID == getpid() }
        async let one = picture(window.map { SCContentFilter(desktopIndependentWindow: $0) })
        async let whole = picture(display.map { SCContentFilter(display: $0, excludingApplications: own, exceptingWindows: []) })
        return await Taken(app: one, screen: whole)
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
