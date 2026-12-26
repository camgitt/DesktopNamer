import AppKit
import QuartzCore

// A label's geometry is fixed for its lifetime. Redrawing in black into
// the ink layer uses exactly the same fonts, baselines and truncation.
@MainActor
final class TabButton: NSButton {
    let item: StripLayout.Item
    private let selection: StripSelection
    var over = false { didSet { if oldValue != over { needsDisplay = true } } }
    var plain = false
    var pressure: ((CGPoint) -> Void)?
    private var active: Bool { item.position == selection.position }

    init(item: StripLayout.Item, maxWidth: CGFloat, selection: StripSelection) {
        self.item = item
        self.selection = selection
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let measured = ceil((item.name as NSString).size(withAttributes: [.font: font]).width) + 3
        super.init(frame: CGRect(x: 0, y: 0, width: 35 + min(max(42, measured), maxWidth), height: 24))
        title = ""
        isBordered = false
        isEnabled = item.key != nil
        setButtonType(.momentaryChange)
        target = self
        action = #selector(choose)
    }

    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if active, let superview { pressure?(superview.convert(event.locationInWindow, from: nil)) }
        super.mouseDown(with: event)
    }
    @objc private func choose() { selection.choose(item) }
    private var shortcut: String { DesktopTab.shortcut(from: selection.position, to: item.position) }

    func refresh(plain: Bool) {
        self.plain = plain
        let help = selection.direct() ? "Switch to \(item.name)" : "Press \(shortcut) for \(item.name)"
        let label = active ? "Options for \(item.name)" : (isEnabled ? help : "Use Control and the arrow keys")
        if toolTip != label {
            toolTip = label
            setAccessibilityLabel(label)
        }
        needsDisplay = true
    }

    func drawLabel(at origin: CGPoint, silver: Bool) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingMiddle
        let color: NSColor = silver ? .black : .labelColor
        func draw(_ text: String, font: NSFont, x: CGFloat, width: CGFloat, opacity: CGFloat = 1) {
            let h = ceil(font.ascender - font.descender + font.leading)
            let box = CGRect(x: origin.x + x, y: origin.y + floor((24 - h) / 2), width: width, height: h + 1)
            (text as NSString).draw(in: box, withAttributes: [
                .font: font, .foregroundColor: color.withAlphaComponent(opacity), .paragraphStyle: style
            ])
        }
        let digit = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let rounded = digit.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 10) }
        draw(String(item.position), font: rounded ?? digit, x: 5, width: 16, opacity: active || silver ? 1 : 0.72)
        let hint = !active && item.key != nil && selection.hint == item.key
        draw(hint ? shortcut : item.name, font: .systemFont(ofSize: 12, weight: active ? .semibold : .medium),
             x: 26, width: bounds.width - 35)
    }

    override func draw(_ dirtyRect: NSRect) {
        let pending = item.key != nil && selection.pending == item.key
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        if active && plain {
            NSColor.controlBackgroundColor.setFill()
            path.fill()
            NSColor.labelColor.withAlphaComponent(0.55).setStroke()
            path.stroke()
        } else if !active && (over || pending || isHighlighted) {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.14 : (pending ? 0.075 : 0.045)).setFill()
            path.fill()
        }
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        shadow.shadowColor = dark ? NSColor.black.withAlphaComponent(0.6) : NSColor.white.withAlphaComponent(0.72)
        shadow.shadowBlurRadius = 1
        shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        shadow.set()
        drawLabel(at: .zero, silver: false)
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
final class AddButton: NSButton {
    var add: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        target = self
        action = #selector(choose)
        isBordered = false
        title = ""
        image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        imagePosition = .imageOnly
        setButtonType(.momentaryChange)
        contentTintColor = .labelColor
        toolTip = "New desktop"
        setAccessibilityLabel("New desktop")
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func choose() { add?() }
}

// This clock belongs to the visible transfer. A cache callback, a layout
// update or a long wait for the first display tick must not spend its time.
private struct VisiblePour {
    private let simulation: Pour
    private var elapsed: TimeInterval = 0
    private var lastTick: TimeInterval?
    var body: Pool { simulation.sample(at: elapsed) }

    init(from source: Pool, to destination: CGRect, in size: CGSize) {
        simulation = Pour(from: source, to: destination, in: size, start: 0)
    }

    mutating func pause() { lastTick = nil }

    mutating func advance(to time: TimeInterval) -> Bool {
        if let lastTick {
            // A stalled display link may return seconds later. Keep the
            // stretch visible even if several refresh intervals were lost.
            guard time > lastTick else { return false }
            elapsed += min(time - lastTick, 1.0 / 30)
        }
        lastTick = time
        return elapsed >= Pour.duration
    }
}

// The always-visible strip is AppKit only. A display link runs for a
// transfer, a wake, or briefly while a new idle atlas is being constructed.
@MainActor
final class StripView: NSView {
    let selection: StripSelection
    let tabs: [TabButton]
    let plus: AddButton
    let playback = PlaybackView(frame: .zero)
    private var tracking: NSTrackingArea?
    private var target: CGRect?
    private var pour: VisiblePour?
    private var pausedAt: TimeInterval?
    private(set) var lastVisibleKey: UUID?
    private var wake: Wake?
    private var clock: CADisplayLink?
    private var idle: SilverLoop?
    private var building: Task<Void, Never>?
    private var requested: SilverLoop.Key?
    private var animated = false
    private var still: (body: Pool, scale: CGFloat)?
    private var inkPosition: Int?
    private var inkHint: UUID?
    private var inkScale: CGFloat = 0
    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    var renderingLive: Bool { clock != nil }
    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { bounds.size }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(spec: StripLayout, selection: StripSelection, previous: UUID? = nil) {
        self.selection = selection
        lastVisibleKey = previous
        tabs = spec.items.map { TabButton(item: $0, maxWidth: spec.labelWidth, selection: selection) }
        let groups = stride(from: 0, to: tabs.count, by: spec.columns).map { start in
            start..<min(start + spec.columns, spec.items.count)
        }
        let buttons = tabs
        let widths = groups.map { row in row.reduce(CGFloat(-4)) { $0 + buttons[$1].frame.width + 4 } }
        let width = widths.max() ?? 0
        let height = CGFloat(4 + 28 * max(1, groups.count))
        plus = AddButton(frame: CGRect(x: 23 + width, y: height / 2 - 12, width: 20, height: 24))
        super.init(frame: CGRect(x: 0, y: 0, width: 25 + width + StripLayout.addWidth, height: height))
        wantsLayer = true
        let grip = GripView(frame: CGRect(x: 4, y: height / 2 - 12, width: 16, height: 24))
        grip.send = { [weak selection] in selection?.grip?($0) }
        addSubview(grip)
        plus.add = { [weak selection] in selection?.add?() }
        addSubview(plus)
        for (index, row) in groups.enumerated() {
            var x = 21 + floor((width - widths[index]) / 2)
            for i in row {
                let tab = tabs[i]
                tab.setFrameOrigin(CGPoint(x: x, y: CGFloat(4 + 28 * index)))
                tab.pressure = { [weak self] point in self?.disturb(point, pressed: true) }
                x += tab.frame.width + 4
                addSubview(tab)
            }
        }
        playback.frame = bounds
        addSubview(playback)
        selection.changed = { [weak self] in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refresh()
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { refresh() }
        else { stop() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refresh()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        selection.hover?(true)
        mouseMoved(with: event)
    }
    override func mouseExited(with event: NSEvent) {
        selection.hover?(false)
        for tab in tabs { tab.over = false }
    }
    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        for tab in tabs { tab.over = tab.isEnabled && tab.frame.contains(point) }
        disturb(point)
    }

    func disturb(_ point: CGPoint, pressed: Bool = false) {
        guard animated, let target, target.insetBy(dx: -24, dy: -5).contains(point) else { return }
        if !pressed && wake?.point == point { return }
        let now = CACurrentMediaTime()
        wake = Wake(point, at: now, previous: wake, pressed: pressed)
        if clock == nil { drawFrame(at: now) }
    }

    func inkImage() -> CGImage? {
        let w = Int(bounds.width * scale), h = Int(bounds.height * scale)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for tab in tabs { tab.drawLabel(at: tab.frame.origin, silver: true) }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    @objc private func refresh() {
        let ws = NSWorkspace.shared
        let plain = ws.accessibilityDisplayShouldReduceTransparency || ws.accessibilityDisplayShouldIncreaseContrast
        for tab in tabs { tab.refresh(plain: plain) }
        guard let selected = tabs.first(where: { $0.item.position == selection.position }), !plain else {
            stop()
            target = nil
            lastVisibleKey = nil
            pour = nil
            return
        }
        guard window != nil else {
            stop()
            return
        }
        let rect = selected.frame
        if inkScale != scale || inkPosition != selection.position || inkHint != selection.hint {
            guard let image = inkImage() else {
                stop()
                for tab in tabs { tab.refresh(plain: true) }
                return
            }
            playback.setInk(image, scale: scale)
            inkScale = scale
            inkPosition = selection.position
            inkHint = selection.hint
        }
        let now = CACurrentMediaTime()
        // A replacement layout can only inherit a matching desktop
        // UUID. Recompute its source in the new strip’s coordinates.
        let previous = target ?? lastVisibleKey.flatMap { key in
            tabs.first(where: { $0.item.key == key })?.frame
        }
        guard selection.exposed else {
            park(at: previous ?? rect, now)
            return
        }
        // A transiently hidden panel keeps its exact shape. After a long
        // absence discard any old in-flight motion instead of replaying it.
        if let pausedAt, now - pausedAt > 3 { pour = nil }
        pausedAt = nil
        animated = !ws.accessibilityDisplayShouldReduceMotion
        if !animated {
            pour = nil
            wake = nil
            cache(nil)
        } else {
            if let old = previous, old != rect {
                let source = pour?.body ?? Pool(old)
                pour = source == Pool(rect) ? nil : VisiblePour(from: source, to: rect, in: bounds.size)
                wake = nil
            }
            cache(SilverLoop.Key(width: rect.width, scale: scale))
        }
        lastVisibleKey = selected.item.key
        target = rect
        drawFrame(at: now)
    }

    private func cache(_ key: SilverLoop.Key?) {
        guard key != requested else { return }
        requested = key
        idle = nil
        building?.cancel()
        building = nil
        guard let key else { return }
        let delay = pour != nil
        building = Task { [weak self] in
            if delay {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let job = Task.detached(priority: .utility) { SilverLoop.build(key) }
            let result = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled, let self, self.requested == key else { return }
            // If allocation failed, use the still frame and let the next
            // refresh retry. Never spin the display link to retry a cache.
            if result == nil { self.requested = nil }
            self.idle = result
            self.building = nil
            self.drawFrame(at: CACurrentMediaTime())
        }
    }

    @objc private func advance(_ sender: CADisplayLink) {
        guard sender === clock else { return }
        render(sender.targetTimestamp)
    }

    func render(_ now: Double) {
        guard clock != nil, animated, window != nil, selection.exposed else { return }
        if pour?.advance(to: now) == true { pour = nil }
        drawFrame(at: now)
    }

    private func drawFrame(at now: TimeInterval) {
        guard let target, window != nil, selection.exposed else { return }
        still = nil
        if let wake, now - wake.start >= Wake.lifetime { self.wake = nil }
        if pour == nil && wake == nil {
            if !animated || idle != nil || building == nil {
                clock?.invalidate()
                clock = nil
            }
            if animated, let idle {
                playback.play(idle, at: target)
                return
            }
        }
        if animated && clock == nil && (pour != nil || wake != nil || building != nil) {
            let link = displayLink(target: self, selector: #selector(advance(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            clock = link
        }
        let body = pour?.body ?? Pool(target)
        if let tile = MirrorPool.draw(body, scale: scale, light: wake?.point, time: animated ? now : 0,
                                      supersample: clock == nil, wake: wake) {
            playback.show(tile)
        }
    }

    // A strip waiting on another desktop marks the tab the user is on now.
    // It then slides in with that tab lit and flows on to its own.
    func rest() {
        guard !selection.exposed, window != nil,
              let tab = tabs.first(where: { $0.item.position == selection.position }) else { return }
        pour = nil
        target = tab.frame
        lastVisibleKey = tab.item.key
        refresh()
    }

    // Swap the animated loop for one small still in the same shape. Clearing
    // it would make the highlight blink out whenever macOS briefly reports
    // the strip as hidden.
    private func park(at rect: CGRect, _ now: TimeInterval) {
        halt()
        target = rect
        let body = pour?.body ?? Pool(rect)
        if let still, still.body == body, still.scale == scale { return }
        let time = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : now
        guard let tile = MirrorPool.draw(body, scale: scale, light: nil, time: time, supersample: true) else { return }
        playback.show(tile)
        still = (body, scale)
    }

    private func halt() {
        clock?.invalidate()
        clock = nil
        wake = nil
        // Stop scheduling work and release the loop, but remember what was
        // last drawn across a Space transition or panel replacement.
        if target != nil && pausedAt == nil { pausedAt = CACurrentMediaTime() }
        pour?.pause()
        animated = false
        cache(nil)
    }

    private func stop() {
        halt()
        inkScale = 0
        still = nil
        playback.stop()
    }
}
