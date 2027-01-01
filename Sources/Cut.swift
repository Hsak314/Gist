import AppKit
import WebKit

// Taking parts out of what was saved. Nothing is deleted: the item's record says what isn't shown (`Item.cut`), and it can be put back. One
// step is a list of names, the part itself first: "17" is the part of the page with that number, in both looks, and "words:17:…" the words
// between its other parts that begin like this; "post:<id>", "text:<id>" and "media:<id>:<n>" belong to a post; "page:<address>" is a page
// of a comic. Of a text, the file itself changes, and how it was stays beside it (Library.cut).

/// A part under the pointer: its place, and its names.
struct CutPart: Equatable { var rect: CGRect, names: [String] }

/// What parts can be taken out of. Points and places are in its own coordinates.
protocol Cuttable: NSView {
    func part(at point: CGPoint, then: @escaping (CutPart?) -> Void)
    func picture(of rect: CGRect, then: @escaping (CGImage?) -> Void)
}

/// Of one saved page or post, in one window: what was taken out, and the buttons for it.
final class Cutter: NSObject {
    private(set) var cut: [[String]], isOn = false
    private let keep: ([[String]]) -> Void
    private weak var window: NSWindow?
    /// What is shown now, and how to show it without these. Just now it was this part, if any: its gap closes.
    var view: () -> Cuttable? = { nil }, show: ([[String]], CutPart?) -> Void = { _, _ in }
    /// Turned on or off, or something was taken out.
    var changed: () -> Void = {}
    private(set) var layer: CutLayer?

    init(_ cut: [[String]]?, in window: NSWindow?, keep: @escaping ([[String]]) -> Void) {
        self.cut = cut ?? []
        self.window = window
        self.keep = keep
    }
    /// Something else is shown from now on.
    func end() {
        turn(on: false)
        window?.undoManager?.removeAllActions(withTarget: self)
    }
    func turn(on: Bool) {
        isOn = on && view() != nil
        if isOn { Dust.prepare() }
        place()
        changed()
    }
    /// Over what is shown now.
    func place() {
        let had = layer.map { window?.firstResponder === $0 } ?? false
        layer?.removeFromSuperview()
        layer = nil
        guard isOn, let below = view() else {
            if had, let below = view() { window?.makeFirstResponder(below) }
            return
        }
        let new = CutLayer(over: below, onCut: { [weak self] in self?.take($0) }, onDone: { [weak self] in self?.turn(on: false) })
        below.addSubview(new)
        layer = new
        window?.makeFirstResponder(new)
    }
    private func take(_ part: CutPart) { change(to: cut + [part.names], part) }
    func restoreAll() { if !cut.isEmpty { change(to: []) } }
    private func change(to new: [[String]], _ part: CutPart? = nil) {
        let old = cut
        window?.undoManager?.registerUndo(withTarget: self) { $0.change(to: old) }
        window?.undoManager?.setActionName(new.count == old.count + 1 ? "Remove Part" : "Restore Parts")
        cut = new
        keep(new)
        show(new, part)
        changed()
    }

    // MARK: Its buttons

    static let button = NSToolbarItem.Identifier("Cut"), restore = NSToolbarItem.Identifier("Restore"), says = "Click what you want to remove, esc when done"
    static func item(_ id: NSToolbarItem.Identifier, _ target: AnyObject) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id), isCut = id == button
        item.label = isCut ? "Remove Parts" : "Restore All"
        item.toolTip = isCut ? "Remove parts you don’t need. They can be restored" : "Show everything that was removed again"
        item.image = NSImage(systemSymbolName: isCut ? "eraser" : "arrow.uturn.backward", accessibilityDescription: item.label)
        item.isBordered = true
        item.target = target
        item.action = isCut ? #selector(CutButtons.removeParts) : #selector(CutButtons.restoreParts)
        item.autovalidates = false
        item.isHidden = !isCut
        return item
    }
    static func arrange(_ toolbar: NSToolbar?, isOn: Bool, hasCut: Bool) {
        for item in toolbar?.items ?? [] {
            if item.itemIdentifier == button { item.style = isOn ? .prominent : .plain } else if item.itemIdentifier == restore { item.isHidden = !isOn || !hasCut }
        }
    }
}
@objc protocol CutButtons {
    func removeParts(_ sender: Any?)
    func restoreParts(_ sender: Any?)
}

/// Lies over a page while parts are being chosen: outlines the one under the pointer, and a click takes it out. Scrolling goes on below.
final class CutLayer: NSView {
    private unowned let below: Cuttable
    private let onCut: (CutPart) -> Void, onDone: () -> Void, outline = NSView()
    private(set) var found: CutPart?
    private var asked = 0, isBusy = false

    init(over below: Cuttable, onCut: @escaping (CutPart) -> Void, onDone: @escaping () -> Void) {
        self.below = below
        self.onCut = onCut
        self.onDone = onDone
        super.init(frame: below.bounds)
        autoresizingMask = [.width, .height]
        outline.wantsLayer = true
        outline.layer?.cornerRadius = 8
        outline.layer?.cornerCurve = .continuous
        outline.layer?.borderWidth = 2
        outline.isHidden = true
        addSubview(outline)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Click a part to remove it")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseMoved(with event: NSEvent) { look(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { show(nil) }
    override func scrollWheel(with event: NSEvent) {
        show(nil)
        below.scrollWheel(with: event)
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { onDone() } else { below.keyDown(with: event) } }

    private func look(at point: CGPoint, then: @escaping (CutPart?) -> Void = { _ in }) {
        asked += 1
        let turn = asked
        below.part(at: below.convert(point, from: self)) { [weak self] part in
            guard let self, turn == asked else { return }
            show(part)
            then(part)
        }
    }
    private func show(_ part: CutPart?) {
        found = part
        outline.isHidden = part == nil
        guard let part else { return asked += 1 }   // an answer on its way is too late
        outline.frame = convert(part.rect, from: below).insetBy(dx: -4, dy: -4)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            outline.layer?.borderColor = NSColor.controlAccentColor.cgColor
            outline.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { take(at: convert(event.locationInWindow, from: nil)) }
    func take(at point: CGPoint) {
        guard !isBusy else { return }
        look(at: point) { [weak self] part in
            guard let self, let part else { return }
            isBusy = true
            show(nil)
            let seen = part.rect.intersection(below.bounds)
            guard !seen.isNull, seen.width > 1, seen.height > 1 else { isBusy = false; return onCut(part) }
            below.picture(of: seen) { [weak self] picture in
                guard let self else { return }
                isBusy = false
                if let picture { Dust.blow(picture, from: convert(seen, from: below), in: self) }
                onCut(part)
            }
        }
    }
}

/// What was around a part that is gone moves to where it now is: up by so many points, or down if it's less than none, over `rect` of the view.
final class Closing: NSView {
    @discardableResult init?(_ picture: CGImage?, over rect: CGRect, by distance: CGFloat, in view: NSView, above: NSView, _ ground: NSColor) {
        guard let picture, abs(distance) > 1, rect.height > 1, !Dust.isCalm() else { return nil }
        super.init(frame: rect)
        wantsLayer = true
        layer?.masksToBounds = true
        view.effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = ground.cgColor }
        let moving = NSImageView(frame: CGRect(x: 0, y: max(min(distance, rect.height), -rect.height), width: rect.width, height: rect.height))
        moving.imageScaling = .scaleAxesIndependently
        moving.image = NSImage(cgImage: picture, size: rect.size)
        addSubview(moving)
        view.addSubview(self, positioned: .above, relativeTo: above)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
            NSAnimationContext.runAnimationGroup({
                $0.duration = 0.4
                $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
                moving.animator().setFrameOrigin(.zero)
            }) { self.removeFromSuperview() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension NSView {
    /// What it shows there, scrolled as it is. Not films while they play.
    func picture(at rect: CGRect) -> CGImage? {
        guard let map = bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        cacheDisplay(in: rect, to: map)
        return map.cgImage
    }
}

// MARK: Without what was taken out

extension Page {
    /// What has no number gets one here, always the same: pages saved before extension 2.8, and what the extension put together itself.
    private func numbered() -> Page {
        var page = self, next = 2_000_000
        func number(_ nodes: inout [Node]) {
            for index in nodes.indices where nodes[index].text == nil {
                if nodes[index].k == nil { nodes[index].k = next; next += 1 }
                if var inner = nodes[index].c { number(&inner); nodes[index].c = inner }
            }
        }
        number(&page.content)
        return page
    }
    /// Inline kinds: words of one line.
    static let inline: Set = ["a", "strong", "em", "code", "sub", "sup", "span", "br"]
    /// How words between other parts are called: by how they begin.
    static func start(_ text: String) -> String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)) }

    func without(_ cut: [[String]]) -> Page {
        var page = numbered()
        let gone = Set(cut.joined())
        guard !gone.isEmpty else { return page }
        func words(_ node: Node) -> String { node.text ?? (node.t == "br" ? " " : (node.c ?? []).map(words).joined()) }
        // What has nothing left in it goes too, so that no gap stays.
        func isEmpty(_ nodes: [Node]) -> Bool { nodes.allSatisfy { one in one.text.map { $0.allSatisfy(\.isWhitespace) } ?? (one.t == "br" || one.t != "media" && one.t != "gallery" && one.t != "hr" && isEmpty(one.c ?? [])) } }
        func keep(_ nodes: [Node], in k: Int?) -> [Node] {
            var all: [Node] = [], line: [Node] = []
            func end() {
                if let k, !line.isEmpty, gone.contains("words:\(k):\(Page.start(line.map(words).joined()))") { line = [] }
                all += line
                line = []
            }
            for node in nodes {
                if node.text != nil { line.append(node); continue }
                if let k = node.k, gone.contains("\(k)") { if !Page.inline.contains(node.t) { end() }; continue }
                var node = node
                if let inside = node.c {
                    node.c = keep(inside, in: Page.inline.contains(node.t) ? nil : node.k)
                    if isEmpty(node.c!), !isEmpty(inside) { if !Page.inline.contains(node.t) { end() }; continue }
                }
                if Page.inline.contains(node.t) { line.append(node) } else { end(); all.append(node) }
            }
            end()
            return all
        }
        page.content = keep(page.content, in: nil)
        let leaves = page.leaves.filter { !gone.contains("page:\($0.page)") }
        if leaves.count != page.leaves.count { page.leaves = leaves }
        return page
    }
}

extension Post {
    /// What a post, an answer or a quoted one is called in both looks: on X its number.
    static func key(_ url: String?) -> String? { url?.split(separator: "?")[0].split(separator: "/").last.map(String.init) }
}

// MARK: The site's own look

/// Reaches the parts of a page in its own look. The page's scripts stay off; this one is the app's, in a world of its own.
extension WKWebView: Cuttable {
    private static let cutWorld = WKContentWorld.world(name: "gist")
    /// For when the page opens: without these from the start.
    static func cutting(_ cut: [[String]]) -> WKUserScript {
        let all = (try? JSONEncoder().encode(cut)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return WKUserScript(source: cutSource + "\ngist.show(\(all));", injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: cutWorld)
    }
    private func run(_ words: String, _ facts: [String: Any], then: @escaping (Any?) -> Void = { _ in }) {
        evaluateJavaScript(Self.cutSource + "\nnull", in: nil, in: Self.cutWorld) { [weak self] _ in   // does nothing where it is already
            guard let self else { return then(nil) }
            callAsyncJavaScript(words, arguments: facts, in: nil, in: Self.cutWorld) { result in then(try? result.get()) }
        }
    }
    func part(at point: CGPoint, then: @escaping (CutPart?) -> Void) {
        let zoom = pageZoom
        run("return gist.at(x, y)", ["x": point.x / zoom, "y": point.y / zoom]) { found in
            guard let found = found as? [String: Any], let box = (found["box"] as? [NSNumber])?.map(\.doubleValue), box.count == 4, let names = found["names"] as? [String] else { return then(nil) }
            then(CutPart(rect: CGRect(x: box[0] * zoom, y: box[1] * zoom, width: box[2] * zoom, height: box[3] * zoom), names: names))
        }
    }
    func picture(of rect: CGRect, then: @escaping (CGImage?) -> Void) {
        let settings = WKSnapshotConfiguration()
        settings.rect = rect
        settings.afterScreenUpdates = false
        takeSnapshot(with: settings) { image, _ in then(image?.cgImage(forProposedRect: nil, context: nil, hints: nil)) }
    }
    /// Closes the gap of a part that was just taken out, or shows it all anew.
    func show(_ cut: [[String]], closing names: [String]? = nil) {
        run(names == nil ? "gist.show(cut)" : "gist.close(names, cut, calm)", ["cut": cut, "names": names ?? [], "calm": Dust.isCalm()])
    }

    private static let cutSource = #"""
    var gist = globalThis.gist || (() => {
      const roots = [document], all = new Map();   // parts with parts of their own hidden in them, as browsers allow
      const walk = root => { for (const e of root.querySelectorAll('*')) { if (e.shadowRoot) { roots.push(e.shadowRoot); walk(e.shadowRoot); } } };
      walk(document);
      const parts = roots.flatMap(r => [...r.querySelectorAll('*')]).filter(e => !e.closest('head'));
      // Saved before every part had a number: now they get some, always the same.
      if (!parts.some(e => e.dataset?.gist)) parts.forEach((e, i) => e.setAttribute('data-gist', 1_000_000 + i));
      for (const e of parts) if (e.getAttribute('data-gist')) all.set(e.getAttribute('data-gist'), e);
      const up = e => e.parentElement ?? (e.getRootNode().host ?? null);
      const status = e => [...e.querySelectorAll('a[href*="/status/"]')].filter(a => a.querySelector('time') || a.closest('time')).map(a => a.href.match(/\/status\/(\d+)/)?.[1]).find(Boolean) ?? [...e.querySelectorAll('a[href*="/status/"]')].map(a => a.href.match(/\/status\/(\d+)\/?$/)?.[1]).find(Boolean);
      const SAID = '[data-testid="tweetText"]', shots = a => [...a.querySelectorAll('[data-testid="tweetPhoto"], [data-testid="videoPlayer"]')].filter((e, i, list) => !list.some(o => o !== e && o.contains(e)));
      // Words between other parts, as Gist's own look has them (`Page.start`): they get a box of their own.
      const line = (e, start) => {
        let run = [];
        for (const node of [...e.childNodes, null]) {
          if (node && (node.nodeType === 3 || node.nodeType === 1 && /^(inline|contents|ruby)/.test(getComputedStyle(node).display))) { run.push(node); continue; }
          if (run.length && run.map(r => r.textContent).join('').replace(/\s+/g, ' ').trim().startsWith(start) && start) { const box = document.createElement('span'); run[0].before(box); box.append(...run); return [box]; }
          run = [];
        }
        return [];
      };
      const find = name => {
        if (/^\d+$/.test(name)) return all.get(name) ? [all.get(name)] : [];
        const [kind, id, n] = name.split(':');
        if (kind === 'page') return [...document.querySelectorAll('a[href]')].filter(a => a.href === name.slice(5));
        if (kind === 'words') return all.has(id) ? line(all.get(id), name.slice(7 + id.length)) : [];
        if (kind === 'post') return [...document.querySelectorAll('article')].filter(a => status(a) === id);
        if (kind === 'media') return [...document.querySelectorAll('article')].filter(a => status(a) === id).slice(0, 1).flatMap(a => shots(a).slice(n - 1, n));
        if (kind === 'text') return [...document.querySelectorAll('article')].filter(a => status(a) === id).slice(0, 1).flatMap(a => [...a.querySelectorAll(SAID)].slice(0, 1));
        return [];
      };
      const SEEN = 'img, svg, video, canvas, iframe, input, select, textarea, button, object, hr';
      const isEmpty = e => !e.innerText?.trim() && ![...e.querySelectorAll(SEEN)].some(x => { const r = x.getBoundingClientRect(); return r.width > 1 && r.height > 1; }) && !e.shadowRoot;
      let hidden = [];
      const hide = e => { if (hidden.some(h => h.e === e)) return; hidden.push({ e, was: e.getAttribute('style') }); e.style.setProperty('display', 'none', 'important'); };
      const fold = e => { hide(e); for (let p = up(e); p && p !== document.body && p !== document.documentElement && isEmpty(p); p = up(p)) hide(p); };
      const show = cut => {
        for (const { e, was } of hidden.reverse()) if (was === null) e.removeAttribute('style'); else e.setAttribute('style', was);
        hidden = [];
        for (const step of cut) for (const e of /^\d+$/.test(step[0]) && all.has(step[0]) ? [all.get(step[0])] : step.flatMap(find)) fold(e);
      };
      // The one in front there, as large as looks like one thing: not a word of a line, but not the whole page either.
      const at = (x, y) => {
        let e = document.elementFromPoint(x, y);
        while (e?.shadowRoot) { const inner = e.shadowRoot.elementFromPoint(x, y); if (!inner || inner === e) break; e = inner; }
        while (e && !e.getAttribute('data-gist')) e = up(e);
        const box = e => e.getBoundingClientRect();
        for (let p; e && (p = up(e)) && p !== document.body && p !== document.documentElement;) {
          const a = box(e), b = box(p), same = Math.abs(a.width - b.width) <= 8 && Math.abs(a.height - b.height) <= 8;
          if (!/^(inline|contents|ruby)/.test(getComputedStyle(e).display) && !(e instanceof SVGElement) && !same && (a.width >= 24 || a.height >= 24)) break;
          e = p;
        }
        if (!e || e === document.body || e === document.documentElement || !e.getAttribute('data-gist')) return null;
        const r = box(e);
        if (r.width * r.height > innerWidth * innerHeight * 0.9 && r.height > document.documentElement.scrollHeight * 0.8) return null;
        const inside = [...e.querySelectorAll('[data-gist]')].map(i => i.getAttribute('data-gist')), names = [e.getAttribute('data-gist'), ...inside];
        for (const a of e.matches('article') ? [e] : e.querySelectorAll('article')) { const id = status(a); if (id) names.push(`post:${id}`); }
        const around = e.closest('article'), id = around && status(around);
        if (id && around !== e) {
          if (around.querySelector(SAID) && e.contains(around.querySelector(SAID))) names.push(`text:${id}`);
          shots(around).forEach((s, i) => { if (e.contains(s) || s.contains(e)) names.push(`media:${id}:${i + 1}`); });
        }
        for (const a of e.matches('a[href]') ? [e] : e.querySelectorAll('a[href]')) if (a.querySelector('img')) names.push(`page:${a.href}`);
        return { box: [r.left, r.top, r.width, r.height], names };
      };
      const close = (names, cut, calm) => {
        const gone = all.get(names[0]) ? [all.get(names[0])] : names.flatMap(find);
        if (calm || gone.length !== 1) return show(cut);
        const [e] = gone, s = getComputedStyle(e), parent = up(e), r = e.getBoundingClientRect(), p = parent && getComputedStyle(parent);
        if (!parent || /^(table|inline)/.test(s.display) || p.display.includes('flex') && p.flexDirection.startsWith('row') || p.display.includes('grid')) { e.style.visibility = 'hidden'; setTimeout(() => show(cut), 350); return; }
        const was = e.getAttribute('style');
        e.style.visibility = 'hidden'; e.style.overflow = 'hidden'; e.style.boxSizing = 'border-box'; e.style.minHeight = '0';
        const from = { height: `${r.height}px`, marginTop: s.marginTop, marginBottom: s.marginBottom, paddingTop: s.paddingTop, paddingBottom: s.paddingBottom };
        const move = e.animate([from, { height: '0px', marginTop: '0px', marginBottom: '0px', paddingTop: '0px', paddingBottom: '0px' }], { duration: 380, delay: 220, easing: 'cubic-bezier(.3, 0, .2, 1)', fill: 'both' });
        move.onfinish = () => { move.cancel(); if (was === null) e.removeAttribute('style'); else e.setAttribute('style', was); show(cut); };
      };
      return { at, show, close };
    })();
    """#
}
