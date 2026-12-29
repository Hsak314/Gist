import AppKit

/// The small "Calls" window: two switches, the caller's volume, and what is happening right now.
final class CallsPanelController: NSWindowController {
    private let calls: CallAudio
    private let fullVolume = NSSwitch(), macMicrophone = NSSwitch()
    private let statusLabel = CallsPanelController.detail("")
    private let voice = NSSlider(value: 1, minValue: 0.5, maxValue: 2, target: nil, action: nil)
    private let voiceValue = NSTextField(labelWithString: "100%")
    private let action = NSButton(title: "", target: nil, action: nil)
    private static let width: CGFloat = 380, margin: CGFloat = 20

    init(calls: CallAudio) {
        self.calls = calls
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: Self.width, height: 200),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Calls"
        panel.hidesOnDeactivate = false          // stays while you're in the call app
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        super.init(window: panel)

        for (control, selector) in [(fullVolume, #selector(toggleFullVolume)), (macMicrophone, #selector(toggleMicrophone)),
                                    (voice, #selector(moveVoice)), (action, #selector(act))] as [(NSControl, Selector)] {
            control.target = self
            control.action = selector
        }
        action.controlSize = .small
        voice.isContinuous = true
        voiceValue.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        voiceValue.textColor = .secondaryLabelColor
        voiceValue.alignment = .right
        voiceValue.widthAnchor.constraint(equalToConstant: 44).isActive = true
        fullVolume.setAccessibilityLabel("Keep everything at full volume")
        macMicrophone.setAccessibilityLabel("Use the Mac’s microphone")
        voice.setAccessibilityLabel("Caller’s voice")

        let voiceRow = NSStackView(views: [NSTextField(labelWithString: "Caller’s voice"), voice, voiceValue])
        let line = NSBox(); line.boxType = .separator
        let rows: [NSView] = [
            row("Keep everything at full volume", statusLabel, fullVolume),
            action, voiceRow, line,
            row("Use the Mac’s microphone", Self.detail("Bluetooth earbuds sound muffled while their own microphone is on. This keeps them clear."), macMicrophone),
        ]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: Self.margin, left: Self.margin, bottom: Self.margin, right: Self.margin)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in rows where view !== action { view.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.margin).isActive = true }
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
                                     stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor)])
        panel.contentView = content
        refresh()
        panel.center()
        panel.setFrameAutosaveName("Calls")
        calls.onChange = { [weak self] in self?.refresh() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func showWindow(_ sender: Any?) {
        refresh()
        super.showWindow(sender)
    }

    private static func detail(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width - 2 * margin - 60
        return label
    }

    private func row(_ title: String, _ detail: NSTextField, _ control: NSSwitch) -> NSView {
        let texts = NSStackView(views: [NSTextField(labelWithString: title), detail])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 3
        texts.setHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [texts, control])
        row.alignment = .top
        row.distribution = .fill
        return row
    }

    // MARK: Showing

    private func refresh() {
        fullVolume.state = calls.fullVolume ? .on : .off
        macMicrophone.state = calls.useMacMicrophone ? .on : .off
        voice.floatValue = calls.voice
        show(calls.status)
    }

    func show(_ status: CallAudio.Status) {
        statusLabel.stringValue = Self.words(for: status)
        voiceValue.stringValue = "\(Int((voice.floatValue * 100).rounded()))%"
        voice.isEnabled = status != .off
        action.isHidden = status != .noPermission
        action.title = "Open Settings…"
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let old = window.frame
        window.setContentSize(CGSize(width: Self.width, height: content.fittingSize.height))
        window.setFrameTopLeftPoint(CGPoint(x: old.minX, y: old.maxY))   // grows downwards
    }

    static func words(for status: CallAudio.Status) -> String {
        let name = AppDelegate.appName
        switch status {
        case .off: return "macOS turns other sound down during calls. This stops it."
        case .ready: return "Ready for your next call."
        case .checking: return "Checking that \(name) can hear your Mac. Play any sound to finish."
        case .noPermission: return "\(name) hears only silence, so it changed nothing. Allow it under Screen & System Audio Recording."
        case .needsEarbuds: return "You’re on a call, but this only works with Bluetooth or plug-in earbuds."
        case .working(let app): return "On a call in \(app). Everything stays at full volume."
        case .refused(let app): return "\(app) wouldn’t switch outputs, so macOS still controls the volume for this call."
        case .failed(let why): return why
        }
    }

    // MARK: Actions

    @objc private func toggleFullVolume() { calls.fullVolume = fullVolume.state == .on; refresh() }
    @objc private func toggleMicrophone() { calls.useMacMicrophone = macMicrophone.state == .on }
    @objc private func moveVoice() {
        if abs(voice.floatValue - 1) < 0.04 { voice.floatValue = 1 }   // easy to get back to normal
        calls.voice = voice.floatValue
        voiceValue.stringValue = "\(Int((voice.floatValue * 100).rounded()))%"
    }
    @objc private func act() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        calls.check()
    }
}
