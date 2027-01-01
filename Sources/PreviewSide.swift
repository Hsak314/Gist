import AppKit

/// Beside a preview: the notes, which are written here, and what is known about where the thing is from.
final class PreviewSide: NSViewController, NSTextFieldDelegate {
    var onNote: (String, UUID) -> Void = { _, _ in }
    /// Shows the screenshot large, or the thing again.
    var onScreen: (Bool) -> Void = { _ in }
    var onDone: () -> Void = {}
    private let stack = NSStackView(), scroll = NSScrollView()
    private(set) var notes: [NoteField] = []
    private(set) var facts: [(name: String, value: String)] = []

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 20, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let paper = Paper()
        paper.translatesAutoresizingMaskIntoConstraints = false
        paper.addSubview(stack)
        scroll.documentView = paper
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: paper.topAnchor), stack.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
                                     stack.leadingAnchor.constraint(equalTo: paper.leadingAnchor), stack.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
                                     paper.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), paper.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                                     paper.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)])
        view = scroll
    }

    /// `group`: the things added at once that this is one of, and how many they are.
    func show(_ item: Item, in group: Item?, count: Int, file: URL?, screenshot: URL?, isScreen: Bool) {
        _ = view
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        (notes, facts) = ([], [])
        if let group { addNote(group, "Notes on All \(count)", "Add a note to all of them") }
        addNote(item, group == nil ? "Notes" : "Notes on This One", "Add a note")

        let whole = group ?? item, from = item.from ?? whole.from
        heading("Details")
        fact("Added", item.created.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "en"))))
        if let app = from?.app { fact("In", app) }
        if let window = from?.window, !window.isEmpty, window != item.title { fact("Window", window) }
        if let address = (item.url ?? from?.address).flatMap(URL.init(string:)) {
            fact(address.isFileURL ? "Document" : "Address", address.isFileURL ? address.lastPathComponent : address.absoluteString, link: address)
        }
        if item.linked != nil { fact("Original", file?.path(percentEncoded: false) ?? "Not found") }
        if let bytes = item.bytes { fact("Size", bytes.formatted(.byteCount(style: .file).locale(Locale(identifier: "en")))) }

        guard let screenshot, let image = NSImage(contentsOf: screenshot) else { return }
        heading("Screenshot")
        let button = NSButton(image: image, target: self, action: #selector(pressScreen))
        button.isBordered = false
        button.imageScaling = .scaleProportionallyUpOrDown
        button.setButtonType(.momentaryChange)
        button.tag = isScreen ? 1 : 0
        button.toolTip = isScreen ? "Show what was added again" : "Show it large"
        button.setAccessibilityLabel("Screenshot")
        wide(button)
        button.heightAnchor.constraint(equalTo: button.widthAnchor, multiplier: min(1.6, image.size.height / max(image.size.width, 1))).isActive = true
    }
    @objc private func pressScreen(_ sender: NSButton) { onScreen(sender.tag == 0) }

    private func wide(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
    }
    private func heading(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        if let last = stack.arrangedSubviews.last { stack.setCustomSpacing(20, after: last) }
        stack.addArrangedSubview(label)
    }
    private func fact(_ name: String, _ value: String, link: URL? = nil) {
        facts.append((name, value))
        let title = NSTextField(labelWithString: name), text = link == nil || link?.isFileURL == true ? NSTextField(wrappingLabelWithString: value) : LinkLabel(value, link!)
        title.font = .systemFont(ofSize: 11)
        title.textColor = .secondaryLabelColor
        text.font = .systemFont(ofSize: 12)
        text.maximumNumberOfLines = 4
        text.lineBreakMode = .byCharWrapping
        text.cell?.truncatesLastVisibleLine = true
        text.isSelectable = link == nil || link?.isFileURL == true
        text.toolTip = value
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        wide(title)
        stack.setCustomSpacing(1, after: title)
        wide(text)
    }

    // MARK: Notes

    private func addNote(_ item: Item, _ title: String, _ hint: String) {
        heading(title)
        let field = NoteField(item.id, item.note ?? "", hint)
        field.delegate = self
        notes.append(field)
        wide(field)
    }
    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NoteField else { return }
        field.invalidateIntrinsicContentSize()
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        perform(#selector(keep), with: nil, afterDelay: 0.8)
    }
    func controlTextDidEndEditing(_ notification: Notification) { keep() }
    /// Writes what has changed.
    @objc func keep() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        for field in notes where field.stringValue != field.kept {
            field.kept = field.stringValue
            onNote(field.stringValue, field.id)
        }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): textView.insertNewlineIgnoringFieldEditor(nil)   // esc, or a click elsewhere, ends it
        case #selector(NSResponder.cancelOperation(_:)): onDone()
        default: return false
        }
        return true
    }
}

/// As high as what is written in it.
final class NoteField: NSTextField {
    let id: UUID
    var kept: String
    init(_ id: UUID, _ text: String, _ hint: String) {
        self.id = id
        kept = text
        super.init(frame: .zero)
        stringValue = text
        placeholderString = hint
        isEditable = true
        isSelectable = true
        isBezeled = true
        bezelStyle = .roundedBezel
        font = .systemFont(ofSize: 13)
        cell?.wraps = true
        cell?.isScrollable = false
        cell?.usesSingleLineMode = false
        lineBreakMode = .byWordWrapping
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize {
        guard let cell, bounds.width > 20 else { return CGSize(width: NSView.noIntrinsicMetric, height: 60) }
        return CGSize(width: NSView.noIntrinsicMetric, height: max(60, cell.cellSize(forBounds: CGRect(x: 0, y: 0, width: bounds.width, height: 10_000)).height))
    }
    private var width: CGFloat = 0
    override func layout() {
        super.layout()
        if width != bounds.width { width = bounds.width; invalidateIntrinsicContentSize() }
    }
}

final class LinkLabel: NSTextField {
    private let link: URL
    init(_ text: String, _ link: URL) {
        self.link = link
        super.init(frame: .zero)
        stringValue = text
        isEditable = false
        isBezeled = false
        drawsBackground = false
        cell?.wraps = true
        textColor = .linkColor
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)), ["http", "https", "mailto"].contains(link.scheme?.lowercased()) { NSWorkspace.shared.open(link) } }
    override func mouseDown(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
