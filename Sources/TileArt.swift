import AppKit

final class Picture {
    let image: CGImage
    init(image: CGImage) { self.image = image }
    var size: CGSize { CGSize(width: max(image.width, 1), height: max(image.height, 1)) }
}

/// A post, as much of it as a tile shows.
struct PostFace {
    var site: Post.Site, name: String, handle: String, title: String?, text: String
    var likes: Int?, replies: Int?, isVideo = false
    var avatar: Picture?, media: [Picture] = []
}

/// The thing itself, drawn so that its outline alone says what it is: a post is a speech bubble, a web page a window of a browser, a comic a book,
/// a text a sheet of paper, a video a strip of film. `draw` and `outline` are for a flipped view.
enum Art {
    case empty
    case photo(Picture), film(Picture?), sound(Picture?), icon(Picture)
    /// A document: its first page, and what kind it is (“PDF”).
    case document(Picture, String)
    case text(String), color(NSColor)
    case link(title: String, address: String)
    case post(PostFace)
    case browser(host: String, Picture?, title: String, text: String)
    case book(Picture?, title: String)
    /// A video on a site.
    case screen(Picture?)
    indirect case folder([Art])
    /// Things that were added at once.
    indirect case pile([Art])

    // MARK: Colours

    private static func color(_ light: NSColor, _ dark: NSColor) -> NSColor { NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light } }
    private static let paper = color(.white, NSColor(white: 0.21, alpha: 1)), bar = color(NSColor(white: 0.93, alpha: 1), NSColor(white: 0.29, alpha: 1))
    private static let fold = color(NSColor(white: 0.86, alpha: 1), NSColor(white: 0.36, alpha: 1)), edge = color(NSColor(white: 0, alpha: 0.16), NSColor(white: 1, alpha: 0.16))
    private static let front = color(NSColor(srgbRed: 0.47, green: 0.77, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.27, green: 0.58, blue: 0.85, alpha: 1))
    private static let back = color(NSColor(srgbRed: 0.31, green: 0.63, blue: 0.90, alpha: 1), NSColor(srgbRed: 0.18, green: 0.43, blue: 0.67, alpha: 1))

    // MARK: Shapes

    private static func fit(_ size: CGSize, in box: CGRect) -> CGRect {
        let scale = min(box.width / size.width, box.height / size.height), width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
        return CGRect(x: (box.midX - width / 2).rounded(), y: (box.midY - height / 2).rounded(), width: width, height: height)
    }
    /// How much room it takes of what it's given.
    func place(in box: CGRect) -> CGRect {
        switch self {
        case .photo(let picture):
            let size = picture.size, odd = CGSize(width: min(size.width, size.height * 4), height: min(size.height, size.width * 3))   // a very long one shows only its middle
            return Self.fit(odd, in: box)
        case .film(let picture):
            let size = picture?.size ?? CGSize(width: 16, height: 9), inner = Self.fit(size, in: box.insetBy(dx: Self.holes, dy: 0))
            return inner.insetBy(dx: -Self.holes, dy: 0)
        case .screen: return Self.fit(CGSize(width: 16, height: 9), in: box)
        case .sound, .color: return Self.fit(CGSize(width: 1, height: 1), in: box)
        case .icon: return Self.fit(CGSize(width: 1, height: 1), in: box.insetBy(dx: 0, dy: box.height * 0.08))
        case .document(let picture, _): return Self.fit(CGSize(width: picture.size.width, height: min(picture.size.height, picture.size.width * 1.6)), in: box)
        case .text: return Self.fit(CGSize(width: 1.14, height: 1), in: box)
        case .book: return Self.fit(CGSize(width: 0.72, height: 1), in: box)
        case .link: let height = min(54, box.height); return CGRect(x: box.minX, y: (box.midY - height / 2).rounded(), width: box.width, height: height)
        case .empty, .post, .browser, .folder, .pile: return box
        }
    }
    private static let holes: CGFloat = 13, corner: CGFloat = 17, tail: CGFloat = 10

    private static func round(_ rect: CGRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) }
    /// A sheet of paper, its upper right corner folded.
    private static func sheet(_ rect: CGRect) -> NSBezierPath {
        let path = NSBezierPath(), r: CGFloat = 4
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.line(to: CGPoint(x: rect.maxX - corner, y: rect.minY))
        path.line(to: CGPoint(x: rect.maxX, y: rect.minY + corner))
        path.appendArc(from: CGPoint(x: rect.maxX, y: rect.maxY), to: CGPoint(x: rect.minX, y: rect.maxY), radius: r)
        path.appendArc(from: CGPoint(x: rect.minX, y: rect.maxY), to: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        path.appendArc(from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        path.close()
        return path
    }
    private static func bubble(_ rect: CGRect) -> NSBezierPath {
        let path = NSBezierPath(), r: CGFloat = 15, low = rect.maxY - tail, x = rect.minX + 22
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.appendArc(from: CGPoint(x: rect.maxX, y: rect.minY), to: CGPoint(x: rect.maxX, y: low), radius: r)
        path.appendArc(from: CGPoint(x: rect.maxX, y: low), to: CGPoint(x: x, y: low), radius: r)
        path.line(to: CGPoint(x: x + 15, y: low))
        path.curve(to: CGPoint(x: x - 3, y: rect.maxY), controlPoint1: CGPoint(x: x + 11, y: low + 6), controlPoint2: CGPoint(x: x + 4, y: rect.maxY - 1))
        path.curve(to: CGPoint(x: x, y: low), controlPoint1: CGPoint(x: x + 1, y: rect.maxY - 3), controlPoint2: CGPoint(x: x + 1, y: low + 4))
        path.appendArc(from: CGPoint(x: rect.minX, y: low), to: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        path.appendArc(from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        path.close()
        return path
    }
    private static func folder(_ rect: CGRect) -> NSBezierPath {
        let path = NSBezierPath(), r: CGFloat = 9, tab = rect.width * 0.38, step: CGFloat = 11
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.line(to: CGPoint(x: rect.minX + tab - 8, y: rect.minY))
        path.curve(to: CGPoint(x: rect.minX + tab + 10, y: rect.minY + step), controlPoint1: CGPoint(x: rect.minX + tab, y: rect.minY), controlPoint2: CGPoint(x: rect.minX + tab + 2, y: rect.minY + step))
        path.appendArc(from: CGPoint(x: rect.maxX, y: rect.minY + step), to: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        path.appendArc(from: CGPoint(x: rect.maxX, y: rect.maxY), to: CGPoint(x: rect.minX, y: rect.maxY), radius: r)
        path.appendArc(from: CGPoint(x: rect.minX, y: rect.maxY), to: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        path.appendArc(from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        path.close()
        return path
    }
    /// Its outline: for the line around it, and around the one that is selected.
    func outline(in box: CGRect) -> NSBezierPath {
        let rect = place(in: box)
        switch self {
        case .empty: return Self.round(rect, 10)
        case .photo: return Self.round(rect, 5)
        case .film: return Self.round(rect, 4)
        case .sound, .color: return NSBezierPath(ovalIn: rect)
        case .icon: return Self.round(rect.insetBy(dx: -4, dy: -4), 12)
        case .document, .text: return Self.sheet(rect)
        case .link: return Self.round(rect, rect.height / 2)
        case .post: return Self.bubble(rect)
        case .browser: return Self.round(rect, 9)
        case .book: return Self.round(rect, 4)
        case .screen: return Self.round(rect, 12)
        case .folder: return Self.folder(rect)
        case .pile: return Self.round(rect, 10)
        }
    }

    // MARK: Drawing

    private static func clipped(to path: NSBezierPath, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }
    /// Fills the place, cut where it's too large: at the sides evenly, of a high one more of the lower part.
    private static func fill(_ picture: Picture, _ rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext, rect.width > 0, rect.height > 0 else { return }
        let scale = max(rect.width / picture.size.width, rect.height / picture.size.height), size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        let place = CGRect(x: rect.midX - size.width / 2, y: rect.minY - (size.height - rect.height) * 0.3, width: size.width, height: size.height)
        context.saveGState()
        context.clip(to: rect)
        context.interpolationQuality = .high
        context.translateBy(x: place.minX, y: place.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(picture.image, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
    }
    private static func symbol(_ name: String, _ size: CGFloat, _ color: NSColor, at middle: CGPoint, weight: NSFont.Weight = .semibold) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))) else { return }
        image.draw(in: CGRect(x: middle.x - image.size.width / 2, y: middle.y - image.size.height / 2, width: image.size.width, height: image.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    @discardableResult private static func words(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ color: NSColor = .labelColor, in rect: CGRect, lines: Bool = false, centred: Bool = false) -> CGFloat {
        guard rect.width > 4, rect.height > 4 else { return 0 }
        let shape = NSMutableParagraphStyle()
        shape.lineBreakMode = lines ? .byWordWrapping : .byTruncatingTail
        if centred { shape.alignment = .center }
        let font = NSFont.systemFont(ofSize: size, weight: weight), string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: shape])
        let line = (font.ascender - font.descender + font.leading).rounded(.up)
        let height = lines ? (rect.height / line).rounded(.down) * line : line   // whole lines only
        guard height > 0 else { return 0 }
        let needed = lines ? min(height, string.boundingRect(with: CGSize(width: rect.width, height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]).height.rounded(.up)) : line
        string.draw(with: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return needed
    }
    /// A short text is written larger, as large as it fits.
    private static func size(of text: String, in size: CGSize, most: CGFloat) -> CGFloat {
        guard text.utf16.count < 200 else { return 11 }
        for large in stride(from: most, to: 11, by: -1) {
            let high = (text as NSString).boundingRect(with: CGSize(width: size.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, attributes: [.font: NSFont.systemFont(ofSize: large)]).height
            if high < size.height - large * 0.6 { return large }
        }
        return 11
    }
    private static func play(at middle: CGPoint, _ color: NSColor = NSColor(white: 0, alpha: 0.55), size: CGFloat = 32) {
        color.setFill()
        NSBezierPath(ovalIn: CGRect(x: middle.x - size / 2, y: middle.y - size / 2, width: size, height: size)).fill()
        symbol("play.fill", size * 0.42, .white, at: CGPoint(x: middle.x + size * 0.03, y: middle.y))
    }
    private static func corner(of rect: CGRect) {
        let path = NSBezierPath()
        path.move(to: CGPoint(x: rect.maxX - corner, y: rect.minY))
        path.line(to: CGPoint(x: rect.maxX - corner, y: rect.minY + corner - 3))
        path.appendArc(from: CGPoint(x: rect.maxX - corner, y: rect.minY + corner), to: CGPoint(x: rect.maxX, y: rect.minY + corner), radius: 3)
        path.line(to: CGPoint(x: rect.maxX, y: rect.minY + corner))
        path.close()
        fold.setFill()
        path.fill()
        edge.setStroke()
        path.stroke()
    }

    func draw(in box: CGRect) {
        let rect = place(in: box), shape = outline(in: box)
        switch self {
        case .empty:
            NSColor.quaternarySystemFill.setFill()
            shape.fill()
        case .photo(let picture): Self.clipped(to: shape) { Self.fill(picture, rect) }
        case .film(let picture):
            NSColor(white: 0.09, alpha: 1).setFill()
            shape.fill()
            let inner = rect.insetBy(dx: Self.holes, dy: 0)
            if let picture { Self.fill(picture, inner) } else { Self.symbol("film", 26, .white.withAlphaComponent(0.5), at: CGPoint(x: rect.midX, y: rect.midY)) }
            NSColor(white: 0.93, alpha: 0.9).setFill()
            let count = max(3, Int(rect.height / 13)), step = rect.height / CGFloat(count)
            for n in 0..<count { for x in [rect.minX + 3.5, rect.maxX - 9.5] { Self.round(CGRect(x: x, y: rect.minY + step * (CGFloat(n) + 0.5) - 3.5, width: 6, height: 7), 1.5).fill() } }
            if picture != nil { Self.play(at: CGPoint(x: rect.midX, y: rect.midY)) }
        case .sound(let picture):
            Self.color(NSColor(white: 0.11, alpha: 1), .black).setFill()
            shape.fill()
            NSColor(white: 1, alpha: 0.09).setStroke()
            for n in 1...5 { NSBezierPath(ovalIn: rect.insetBy(dx: rect.width * 0.045 * CGFloat(n), dy: rect.width * 0.045 * CGFloat(n))).stroke() }
            let middle = rect.insetBy(dx: rect.width * 0.27, dy: rect.width * 0.27), label = NSBezierPath(ovalIn: middle)
            NSColor.systemPink.setFill()
            label.fill()
            if let picture { Self.clipped(to: label) { Self.fill(picture, middle) } } else { Self.symbol("waveform", rect.width * 0.17, .white, at: CGPoint(x: rect.midX, y: rect.midY)) }
        case .icon(let picture): Self.fill(picture, rect)
        case .document(let picture, let kind):
            NSColor.white.setFill()
            shape.fill()
            Self.clipped(to: shape) { Self.fill(picture, rect) }
            Self.corner(of: rect)
            guard !kind.isEmpty else { break }
            let size = (kind as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .bold)])
            let badge = CGRect(x: rect.minX - min(8, rect.minX - box.minX), y: rect.maxY - 26, width: size.width + 12, height: 17)
            Self.tint(kind).setFill()
            Self.round(badge, 4).fill()
            Self.words(kind, 10, .bold, .white, in: CGRect(x: badge.minX + 6, y: badge.minY + 2, width: size.width + 4, height: 14))
        case .text(let text):
            Self.paper.setFill()
            shape.fill()
            Self.corner(of: rect)
            // Beside the folded corner the lines are shorter; below it they have all of the width.
            let room = CGRect(x: rect.minX + 12, y: rect.minY + 15, width: rect.width - 24, height: rect.height - 24)
            Self.words(text, Self.size(of: text, in: room.size, most: 15), in: room, lines: true)
        case .color(let color):
            color.setFill()
            shape.fill()
        case .link(let title, let address):
            Self.paper.setFill()
            shape.fill()
            let round = CGRect(x: rect.minX + 7, y: rect.minY + 7, width: rect.height - 14, height: rect.height - 14), x = round.maxX + 9, width = rect.maxX - x - 18
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: round).fill()
            Self.symbol("link", round.width * 0.4, .white, at: CGPoint(x: round.midX, y: round.midY))
            Self.words(title, 12, .semibold, in: CGRect(x: x, y: rect.midY - (address.isEmpty ? 8 : 15), width: width, height: 16))
            Self.words(address, 10, .regular, .secondaryLabelColor, in: CGRect(x: x, y: rect.midY + 1, width: width, height: 14))
        case .post(let post): Self.draw(post, in: rect, shape)
        case .browser(let host, let picture, let title, let text):
            Self.paper.setFill()
            shape.fill()
            let top = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 19), body = CGRect(x: rect.minX, y: top.maxY, width: rect.width, height: rect.height - top.height)
            Self.clipped(to: shape) {
                Self.bar.setFill()
                top.fill()
                if let picture { Self.fill(picture, body) }
            }
            for (n, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                color.setFill()
                NSBezierPath(ovalIn: CGRect(x: top.minX + 8 + CGFloat(n) * 9, y: top.midY - 3, width: 6, height: 6)).fill()
            }
            let field = CGRect(x: top.minX + 40, y: top.minY + 3.5, width: top.width - 50, height: 12)
            Self.paper.setFill()
            Self.round(field, 6).fill()
            Self.words(host, 8.5, .medium, .secondaryLabelColor, in: field.insetBy(dx: 6, dy: 0.5), centred: true)
            guard picture == nil else { break }
            let high = Self.words(title, 12, .bold, in: CGRect(x: body.minX + 12, y: body.minY + 9, width: body.width - 24, height: 32), lines: true)
            Self.words(text, 10, .regular, .secondaryLabelColor, in: CGRect(x: body.minX + 12, y: body.minY + 13 + high, width: body.width - 24, height: body.height - high - 20), lines: true)
        case .book(let picture, let title):
            // The pages show at the side
            for n in [4, 2] as [CGFloat] { (n == 4 ? Self.fold : Self.paper).setFill(); let pages = Self.round(rect.offsetBy(dx: n, dy: 0).insetBy(dx: 0, dy: 2), 3); pages.fill(); Self.edge.setStroke(); pages.lineWidth = 0.5; pages.stroke() }
            Self.back.setFill()
            shape.fill()
            Self.clipped(to: shape) {
                if let picture { Self.fill(picture, rect) } else { Self.words(title, 12, .bold, .white, in: rect.insetBy(dx: 14, dy: 14), lines: true) }
                NSColor(white: 0, alpha: 0.28).setFill()
                CGRect(x: rect.minX, y: rect.minY, width: 5, height: rect.height).fill(using: .sourceOver)
                NSColor(white: 1, alpha: 0.22).setFill()
                CGRect(x: rect.minX + 5, y: rect.minY, width: 1.5, height: rect.height).fill(using: .sourceOver)
            }
        case .screen(let picture):
            NSColor(white: 0.09, alpha: 1).setFill()
            shape.fill()
            if let picture { Self.clipped(to: shape) { Self.fill(picture, rect) } }
            let badge = CGRect(x: rect.midX - 21, y: rect.midY - 15, width: 42, height: 30)
            NSColor(srgbRed: 0.93, green: 0.11, blue: 0.14, alpha: 1).setFill()
            Self.round(badge, 9).fill()
            Self.symbol("play.fill", 14, .white, at: CGPoint(x: badge.midX + 1, y: badge.midY))
        case .folder(let inside):
            Self.back.setFill()
            shape.fill()
            // What is in it looks out at the top.
            let high = rect.height * 0.62
            for (n, art) in inside.prefix(3).enumerated().reversed() {
                let width = rect.width * 0.5, x = inside.count == 1 ? rect.midX : rect.minX + rect.width * ([0.5, 0.29, 0.71][n])
                Self.turned([0, -5, 5][inside.count == 1 ? 0 : n], around: CGPoint(x: x, y: rect.midY)) { art.drawSmall(in: CGRect(x: x - width / 2, y: rect.minY + (n == 0 ? 15 : 20), width: width, height: high), low: true) }
            }
            let front = Self.round(CGRect(x: rect.minX, y: rect.minY + rect.height * 0.5, width: rect.width, height: rect.height * 0.5), 9)
            Self.front.setFill()
            front.fill()
            NSColor(white: 1, alpha: 0.25).setStroke()
            front.lineWidth = 1
            front.stroke()
        case .pile(let inside):
            let all = Array(inside.prefix(3))
            for (n, art) in all.enumerated().reversed() {
                let width = rect.width * 0.76, height = rect.height * 0.8, x = rect.midX + rect.width * [-0.1, 0.1, 0.0][n], y = rect.midY + rect.height * [0.08, -0.05, -0.09][n]
                Self.turned([-3, 5, -8][n], around: CGPoint(x: x, y: y)) { art.drawSmall(in: CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)) }
            }
        }
        switch self {
        case .icon, .pile, .folder, .empty: break
        default:
            Self.edge.setStroke()
            shape.lineWidth = 1
            shape.stroke()
        }
    }
    /// One of several: as large as it would be by itself, made smaller, so its words keep their place. `low`: what there is of it starts at the top.
    private func drawSmall(in box: CGRect, low: Bool = false) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let scale: CGFloat = 0.62, whole = CGRect(x: 0, y: 0, width: box.width / scale, height: box.height / scale), up = low ? place(in: whole).minY : 0
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor(white: 0, alpha: 0.3).cgColor)
        context.translateBy(x: box.minX, y: box.minY)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: -up)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        draw(in: whole)
        context.endTransparencyLayer()
        context.restoreGState()
    }
    private static func turned(_ degrees: CGFloat, around middle: CGPoint, _ draw: () -> Void) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: middle.x, y: middle.y)
        context.rotate(by: degrees * .pi / 180)
        context.translateBy(x: -middle.x, y: -middle.y)
        draw()
        context.restoreGState()
    }
    private static func tint(_ kind: String) -> NSColor {
        switch kind {
        case "PDF": NSColor(srgbRed: 0.86, green: 0.20, blue: 0.18, alpha: 1)
        case "DOC", "DOCX", "PAGES", "RTF", "RTFD", "ODT": NSColor(srgbRed: 0.16, green: 0.40, blue: 0.80, alpha: 1)
        case "XLS", "XLSX", "NUMBERS", "CSV", "ODS": NSColor(srgbRed: 0.13, green: 0.55, blue: 0.30, alpha: 1)
        case "PPT", "PPTX", "KEY", "ODP": NSColor(srgbRed: 0.85, green: 0.42, blue: 0.12, alpha: 1)
        default: NSColor(white: 0.42, alpha: 1)
        }
    }

    /// Who, what they say, what it shows, and how many liked it.
    private static func draw(_ post: PostFace, in rect: CGRect, _ shape: NSBezierPath) {
        paper.setFill()
        shape.fill()
        let low = rect.maxY - tail, left = rect.minX + 11, width = rect.width - 22, face = CGRect(x: left, y: rect.minY + 10, width: 26, height: 26), ring = NSBezierPath(ovalIn: face)
        NSColor.tertiarySystemFill.setFill()
        ring.fill()
        if let avatar = post.avatar { clipped(to: ring) { fill(avatar, face) } } else { words(String(post.name.trimmingPrefix(#/[ru]\//#).prefix(1)).uppercased(), 13, .semibold, .secondaryLabelColor, in: CGRect(x: face.minX, y: face.minY + 5, width: face.width, height: 17), centred: true) }
        let mark = CGRect(x: rect.maxX - 27, y: face.minY, width: 16, height: 16)
        if post.site == .x { words("𝕏", 14, .bold, in: mark.insetBy(dx: -2, dy: -1), centred: true) } else {
            NSColor(srgbRed: 1, green: 0.27, blue: 0, alpha: 1).setFill()
            NSBezierPath(ovalIn: mark).fill()
            words("r/", 9, .heavy, .white, in: CGRect(x: mark.minX, y: mark.minY + 2, width: mark.width, height: 13), centred: true)
        }
        let beside = mark.minX - face.maxX - 11
        words(post.name, 11, .semibold, in: CGRect(x: face.maxX + 7, y: face.minY - (post.handle.isEmpty ? -6 : 1), width: beside, height: 15))
        words(post.handle, 9.5, .regular, .secondaryLabelColor, in: CGRect(x: face.maxX + 7, y: face.minY + 13, width: beside, height: 13))

        var top = face.maxY + 6, bottom = low - 8
        let text = post.text.trimmingCharacters(in: .whitespacesAndNewlines), hasWords = !text.isEmpty || post.title != nil
        if let first = post.media.first {
            let height = ((low - top) * (hasWords ? 0.62 : 1)).rounded(), strip = CGRect(x: rect.minX, y: low - height, width: rect.width, height: height), count = min(post.media.count, 3)
            clipped(to: shape) {   // up to the edges of the bubble, and its tail
                let each = (rect.width - CGFloat(count - 1) * 2) / CGFloat(count)
                for n in 0..<count { fill(post.media[n], CGRect(x: strip.minX + CGFloat(n) * (each + 2), y: strip.minY, width: each, height: n == 0 ? height + tail : height)) }
            }
            _ = first
            if post.isVideo { play(at: CGPoint(x: strip.midX, y: strip.midY), size: 28) }
            bottom = strip.minY - 4
        } else {
            var x = left
            for (name, count) in [("heart.fill", post.likes), ("bubble.right.fill", post.replies)] {
                guard let count, count > 0 else { continue }
                let said = count.formatted(.number.notation(.compactName).locale(Locale(identifier: "en"))), wide = (said as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium)]).width
                symbol(name, 8.5, name == "heart.fill" ? .systemPink : .secondaryLabelColor, at: CGPoint(x: x + 5, y: low - 14))
                words(said, 10, .medium, .secondaryLabelColor, in: CGRect(x: x + 13, y: low - 20.5, width: wide + 3, height: 13))
                x += wide + 25
            }
            if x > left { bottom = low - 24 }
        }
        if let title = post.title { top += words(title, 11.5, .semibold, in: CGRect(x: left, y: top, width: width, height: min(bottom - top, post.media.isEmpty ? 44 : 60)), lines: true) + 2 }
        if !text.isEmpty { words(text, post.title == nil && post.media.isEmpty ? size(of: text, in: CGSize(width: width, height: bottom - top), most: 16) : 11, .regular, post.title == nil ? .labelColor : .secondaryLabelColor, in: CGRect(x: left, y: top, width: width, height: bottom - top), lines: true) }
    }
}
