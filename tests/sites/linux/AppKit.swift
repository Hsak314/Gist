// Stands in for what the page code uses of AppKit, so that it can be compiled on Linux. Does nothing by itself.
@_exported import Foundation
@_exported import FoundationNetworking
public typealias CGFloat = Foundation.CGFloat
public class NSPasteboard { public struct PasteboardType: Hashable { public init(_ s: String) {} } }
public class NSPasteboardItem { public var custom: Data?; public init() {}; public func data(forType: NSPasteboard.PasteboardType) -> Data? { custom } }
public class NSColor { public init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {}
  public enum Space { case sRGB }; public func usingColorSpace(_: Space) -> NSColor? { self }
  public var redComponent: CGFloat = 0, greenComponent: CGFloat = 0, blueComponent: CGFloat = 0, alphaComponent: CGFloat = 0 }
public struct Key: Hashable {}
extension NSAttributedString.Key { public static let link = NSAttributedString.Key("link") }
public class NSDataDetector { public init(types: UInt64) throws {}; public func matches(in: String, range: NSRange) -> [NSTextCheckingResult] { [] } }
extension NSTextCheckingResult { public var url: URL? { nil } }
public func autoreleasepool() {}
public class FileWrapper {}
