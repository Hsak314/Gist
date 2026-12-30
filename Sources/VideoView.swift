import AVKit

/// A video with its controls: play, position, sound, speed, picture in picture. Not AVPlayerView: inside a post its scrubber couldn't be
/// dragged, it kept the scrolling for itself, and its AirPlay button first searches the network.
final class VideoView: NSView {
    let player: AVPlayer
    let position = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let picture = AVPlayerLayer()
    private let bar = NSVisualEffectView()
    private let time = NSTextField(labelWithString: "0:00")
    private let play = NSButton(), sound = NSButton(), speed = NSButton(), small = NSButton()
    private var pip: AVPictureInPictureController?
    private var watches: [NSKeyValueObservation] = [], clock: Any?
    private var length = 0.0, isSeeking = false, wanted: Double?, wasPlaying = false, isDragging = false

    init(file: URL) {
        player = AVPlayer(url: file)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .black
        picture.player = player
        layer?.addSublayer(picture)
        player.allowsExternalPlayback = false
        player.actionAtItemEnd = .pause

        bar.material = .hudWindow
        bar.blendingMode = .withinWindow
        bar.state = .active
        bar.appearance = NSAppearance(named: .darkAqua)
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 10
        bar.layer?.cornerCurve = .continuous
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        position.target = self
        position.action = #selector(moved)
        position.isContinuous = true
        position.setAccessibilityLabel("Position")
        for (button, symbol, label, action) in [(play, "play.fill", "Play", #selector(togglePlay)), (sound, "speaker.wave.2.fill", "Sound", #selector(toggleSound)),
                                                (speed, "gauge.with.needle", "Speed", #selector(chooseSpeed)), (small, "pip.enter", "Picture in Picture", #selector(togglePip))] {
            button.isBordered = false
            button.target = self
            button.action = action
            button.toolTip = label
            Self.show(symbol, label, on: button)
        }
        let row = NSStackView(views: [play, position, time, sound, speed])
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pip = AVPictureInPictureController(playerLayer: picture)
            row.addArrangedSubview(small)
        }
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        position.setContentHuggingPriority(.init(1), for: .horizontal)
        bar.addSubview(row)
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        let sides = [bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)]
        sides.forEach { $0.priority = .defaultHigh }   // the view has no size yet at first
        NSLayoutConstraint.activate(sides + [bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8), bar.heightAnchor.constraint(equalToConstant: 36),
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor), row.trailingAnchor.constraint(equalTo: bar.trailingAnchor), row.centerYAnchor.constraint(equalTo: bar.centerYAnchor)])

        watches = [player.observe(\.timeControlStatus) { [weak self] _, _ in DispatchQueue.main.async { self?.showState() } }]
        clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] in self?.show($0.seconds) }
        Task { @MainActor [weak self] in
            guard let asset = self?.player.currentItem?.asset, let seconds = try? await asset.load(.duration).seconds, seconds.isFinite else { return }
            self?.length = seconds
            self?.show(self?.player.currentTime().seconds ?? 0)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func stop() {
        pip?.stopPictureInPicture()
        player.pause()
        if let clock { player.removeTimeObserver(clock) }
        clock = nil
        watches = []
        picture.player = nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }

    // The bar shows while the pointer is over the video, and while it isn't playing.
    private var isOver = false { didSet { showState() } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { isOver = true }
    override func mouseExited(with event: NSEvent) { isOver = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if !bar.frame.contains(convert(event.locationInWindow, from: nil)) { togglePlay() } }

    private static func show(_ symbol: String, _ label: String, on button: NSButton) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        button.imagePosition = .imageOnly
    }
    private func showState() {
        let isPlaying = player.timeControlStatus != .paused
        Self.show(isPlaying ? "pause.fill" : "play.fill", isPlaying ? "Pause" : "Play", on: play)
        bar.isHidden = isPlaying && !isOver && !isDragging
    }
    private func show(_ seconds: Double) {
        guard length > 0, seconds.isFinite else { return }
        if !isDragging && !isSeeking { position.doubleValue = seconds / length }
        func clock(_ s: Double) -> String { let s = Int(s.rounded(.down)); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
        time.stringValue = "\(clock(isDragging ? position.doubleValue * length : seconds)) / \(clock(length))"
    }

    @objc private func togglePlay() {
        if player.timeControlStatus != .paused { return player.pause() }
        if length > 0, player.currentTime().seconds >= length - 0.1 { player.seek(to: .zero) }
        player.play()
    }

    /// Follows the knob: pauses while it's dragged, and asks for the next picture only once the last one is there.
    @objc private func moved() {
        let isDown = [.leftMouseDown, .leftMouseDragged].contains(NSApp.currentEvent?.type)
        if isDown, !isDragging {
            isDragging = true
            wasPlaying = player.timeControlStatus != .paused
            player.pause()
            waitForLetGo()
        }
        wanted = position.doubleValue * length
        seek()
        show(player.currentTime().seconds)
    }
    /// A slider doesn't say when the knob is let go.
    private func waitForLetGo() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            if NSEvent.pressedMouseButtons & 1 == 1 { return waitForLetGo() }
            isDragging = false
            if wasPlaying { player.play() }
            showState()
        }
    }
    private func seek() {
        guard !isSeeking, let target = wanted, length > 0 else { return }
        wanted = nil
        isSeeking = true
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isSeeking = false
                if self.wanted != nil { self.seek() } else { self.show(self.player.currentTime().seconds) }
            }
        }
    }

    @objc private func toggleSound() {
        player.isMuted.toggle()
        Self.show(player.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", "Sound", on: sound)
    }
    @objc private func chooseSpeed() {
        let menu = NSMenu()
        for rate in [0.5, 1, 1.25, 1.5, 2] as [Float] {
            let item = menu.addItem(withTitle: "\(rate.formatted())×", action: #selector(setSpeed(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = rate
            item.state = player.defaultRate == rate ? .on : .off
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: speed.bounds.height + 4), in: speed)
    }
    @objc private func setSpeed(_ item: NSMenuItem) {
        guard let rate = item.representedObject as? Float else { return }
        player.defaultRate = rate
        if player.timeControlStatus != .paused { player.rate = rate }
    }
    @objc private func togglePip() {
        guard let pip else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }
}
