import AppKit

// Each desktop owns its strip, just as it owns its pencil. A window shared by
// all desktops slides off screen with the old desktop, and macOS only puts it
// back once the change is over. A desktop's own strip arrives with that desktop.
@MainActor
final class DesktopStrip: NSObject {
    let key: UUID?
    let selection = StripSelection()
    private(set) var window = DesktopStrip.makeWindow()
    private(set) var view: StripView?
    var exposure: (() -> Void)?

    init(key: UUID?) {
        self.key = key
        super.init()
        observeWindow()
    }

    private static func makeWindow() -> NSPanel {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.isFloatingPanel = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.animationBehavior = .none
        window.collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true
        return window
    }

    private func observeWindow() {
        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }

    @objc private func occlusionChanged() { exposure?() }

    func install(_ view: StripView, frame: CGRect) {
        self.view = view
        attach(view, frame: frame)
    }

    func place(_ frame: CGRect) {
        if window.frame != frame { window.setFrame(frame, display: false) }
    }

    // Keep the view and its shape. Only the window shell is replaced.
    func replaceWindow() {
        guard let view else { return }
        let old = window
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: old)
        selection.exposed = false
        old.orderOut(nil)
        old.contentView = nil
        view.removeFromSuperview()
        window = Self.makeWindow()
        observeWindow()
        attach(view, frame: old.frame)
    }

    func close() {
        exposure = nil
        selection.exposed = false
        window.orderOut(nil)
    }

    private func attach(_ view: StripView, frame: CGRect) {
        let bounds = NSRect(origin: .zero, size: frame.size)
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        window.setFrame(frame, display: false)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .clear
            glass.cornerRadius = 16
            glass.contentView = view
            window.contentView = glass
        } else {
            let blur = NSVisualEffectView(frame: bounds)
            blur.material = .hudWindow
            blur.state = .active
            blur.blendingMode = .behindWindow
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 16
            blur.layer?.masksToBounds = true
            blur.addSubview(view)
            window.contentView = blur
        }
    }
}

// One group of strips and pencils for a display. Only name, order and screen
// geometry changes require a new layout. Desktop changes keep every view.
@MainActor
final class StripPanel: NSObject {
    private(set) var strips: [UUID: DesktopStrip] = [:]
    private var transient: DesktopStrip?
    private(set) var current: DesktopStrip!
    var window: NSPanel { current.window }
    var labelView: StripView? { current?.view }

    private var currentSpace: Space?
    private var presented = false
    private var check: Task<Void, Never>?
    private let order: (NSWindow) -> Void
    private let showing: (NSWindow) -> Bool
    private let exposed: (NSWindow) -> Bool
    private let visit: (UUID) -> Bool
    private let rename: (NSButton) -> Void
    private var layout: StripLayout?
    var direct: () -> Bool = { false }
    var add: () -> Void = {}
    // Clicking the current name offers more than Rename. The pencil still
    // goes straight to it.
    var options: ((NSView, NSRect) -> Void)?

    let pencils = PencilSet()
    var control: DesktopPencil { pencils.current! }
    var button: RenameButton { control.button }

    private var position: StripPosition?
    private var dragStart: CGPoint?
    private let onDrop: (StripPosition?) -> Void
    private weak var hovered: DesktopStrip?
    private var overPencil = false

    init(position: StripPosition? = nil, onDrop: @escaping (StripPosition?) -> Void = { _ in },
         order: @escaping (NSWindow) -> Void = { $0.orderFrontRegardless() },
         showing: @escaping (NSWindow) -> Bool = {
             $0.isVisible && $0.isOnActiveSpace && $0.occlusionState.contains(.visible)
         }, exposed: @escaping (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) },
         visit: @escaping (UUID) -> Bool, rename: @escaping (NSButton) -> Void) {
        self.position = position
        self.onDrop = onDrop
        self.order = order
        self.showing = showing
        self.exposed = exposed
        self.visit = visit
        self.rename = rename
        super.init()
        pencils.hover = { [weak self] inside in
            self?.overPencil = inside
            self?.updateOpacity()
        }
        pencils.rename = rename
        pencils.restore = { [weak self] sender in
            guard let self, self.pencils.current?.button === sender else { return }
            self.restoreStrip()
        }
    }

    private var all: [DesktopStrip] { Array(strips.values) + (transient.map { [$0] } ?? []) }

    private func makeStrip(_ key: UUID?) -> DesktopStrip {
        let strip = DesktopStrip(key: key)
        strip.selection.visit = visit
        strip.selection.direct = { [weak self] in self?.direct() ?? false }
        strip.selection.rename = { [weak self, weak strip] in
            // An arriving strip already marks its own tab. Its pencil only
            // becomes current once macOS confirms the change.
            guard let self, let strip, strip === self.current, let button = self.pencils.current?.button else { return }
            if let options = self.options, let view = strip.view,
               let tab = view.tabs.first(where: { $0.item.key == strip.key }) { options(view, tab.frame) }
            else { self.rename(button) }
        }
        strip.selection.add = { [weak self] in self?.add() }
        strip.selection.grip = { [weak self, weak strip] event in
            guard let self, strip === self.current else { return }
            self.handleGrip(event)
        }
        strip.selection.hover = { [weak self, weak strip] inside in
            guard let self else { return }
            if inside { self.hovered = strip }
            else if self.hovered === strip { self.hovered = nil }
            self.updateOpacity()
        }
        strip.exposure = { [weak self, weak strip] in
            guard let self, let strip else { return }
            self.refreshExposure(of: strip)
        }
        return strip
    }

    // Full-screen Spaces have no stable identity here. Give each visit its
    // own strip and remove it on the way out.
    private func strip(for space: Space?) -> DesktopStrip {
        if transient != nil, space?.key != nil || space != currentSpace {
            transient?.close()
            transient = nil
        }
        guard let key = space?.key else {
            let strip = transient ?? makeStrip(nil)
            transient = strip
            return strip
        }
        let strip = strips[key] ?? makeStrip(key)
        strips[key] = strip
        return strip
    }

    // A visible per-desktop pencil provides an independent check on the
    // strip. Only replace the shell if it is still missing after the
    // transition, or if the user explicitly invokes the pencil rescue.
    func checkAfterTransition() {
        check?.cancel()
        guard presented else { return }
        check = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, !Task.isCancelled, self.presented, !NSApp.isHidden else { return }
            self.check = nil
            self.refreshExposure(of: self.current)
            if !self.showing(self.window), let pencil = self.pencils.current, self.showing(pencil) {
                self.restoreStrip()
            }
        }
    }

    private func showStrip() {
        guard presented, !NSApp.isHidden, dragStart == nil, let layout, let view = labelView else { return }
        current.place(layout.placement(for: view.fittingSize, at: position).strip)
        window.contentView?.needsDisplay = true
        view.needsDisplay = true
        // This nonactivating panel is never a focus destination.
        order(window)
        refreshExposure(of: current)
    }

    private func restoreStrip() {
        guard presented, !NSApp.isHidden, dragStart == nil, labelView != nil else { return }
        check?.cancel()
        check = nil
        current.replaceWindow()
        updateOpacity(animated: false)
        showStrip()
    }

    // The arriving desktop's strip is visible long before macOS reports the
    // change. Let it start flowing from the old tab to its own right away.
    // Everything else, including Rename, still waits for the confirmation.
    private func refreshExposure(of strip: DesktopStrip) {
        let visible = presented && exposed(strip.window)
        if strip !== current {
            let own = layout?.items.first { $0.key == strip.key }
            if visible, let own { strip.selection.observe(position: own.position, key: own.key) }
            else { strip.selection.observe(position: currentSpace?.position, key: currentSpace?.key) }
        }
        if strip.selection.exposed != visible { strip.selection.exposed = visible }
        if !visible, strip !== current { strip.view?.rest() }
    }

    private func updateOpacity(animated: Bool = true) {
        guard let control = pencils.current else { return }
        let workspace = NSWorkspace.shared
        let solid = workspace.accessibilityDisplayShouldReduceTransparency
        func alpha(_ focused: Bool) -> CGFloat { solid ? 1 : (focused ? 0.98 : 0.55) }
        let focused = hovered === current || overPencil || dragStart != nil
        for strip in all where strip !== current { strip.window.alphaValue = alpha(hovered === strip) }
        for pencil in pencils.all where pencil !== control { pencil.alphaValue = alpha(false) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated && !workspace.accessibilityDisplayShouldReduceMotion ? 0.15 : 0
            for panel in [window, control] {
                if context.duration > 0 && panel.isVisible { panel.animator().alphaValue = alpha(focused) }
                else { panel.alphaValue = alpha(focused) }
            }
        }
    }

    func handleGrip(_ action: GripEvent) {
        guard let layout, let control = pencils.current else { return }
        switch action {
        case .begin:
            dragStart = window.frame.origin
            updateOpacity()
            return
        case .move(let dx, let dy):
            guard let start = dragStart else { return }
            position = layout.position(for: window.frame.size, origin: CGPoint(x: start.x + dx, y: start.y + dy))
        case .end:
            guard dragStart != nil else { return }
            dragStart = nil
            onDrop(position)
            placeAll()
            updateOpacity()
            return
        case .reset:
            dragStart = nil
            position = nil
            onDrop(nil)
            placeAll()
            updateOpacity()
        }
        let pair = layout.placement(for: window.frame.size, at: position)
        window.setFrameOrigin(pair.strip.origin)
        control.setFrameOrigin(pair.button.origin)
    }

    // Strips and pencils waiting on other desktops follow the shared position.
    private func placeAll() {
        guard let layout, let view = labelView else { return }
        let pair = layout.placement(for: view.fittingSize, at: position)
        for strip in all { strip.place(pair.strip) }
        pencils.place(pair.button)
    }

    func refreshHelp() {
        for strip in all { strip.selection.changed?() }
    }

    func hide() {
        check?.cancel()
        check = nil
        presented = false
        pencils.hide()
        for strip in all { strip.close() }
        strips.removeAll()
        transient = nil
    }

    func update(display: Display, frame: CGRect, settings: Settings, present: Bool = true, previous: UUID? = nil) {
        let newLayout = StripLayout(display: display, settings: settings, frame: frame)
        let changed = !presented || display.current != currentSpace || newLayout != layout
        let fits = layout?.items == newLayout.items && layout?.columns == newLayout.columns
            && layout?.labelWidth == newLayout.labelWidth
        let origin = labelView?.lastVisibleKey ?? previous

        let ids = Set(display.spaces.compactMap(\.key))
        for id in Array(strips.keys) where !ids.contains(id) { strips.removeValue(forKey: id)?.close() }
        let destination = strip(for: display.current)
        if destination !== current || !fits {
            // The grip that started a drag has left with its desktop.
            if dragStart != nil, destination !== current { onDrop(position) }
            dragStart = nil
            if hovered !== destination || !fits { hovered = nil }
        }
        current = destination
        currentSpace = display.current
        presented = present
        layout = newLayout
        overPencil = false

        for strip in all {
            let rebuild = !fits || strip.view == nil
            if rebuild { strip.selection.changed = nil }
            if strip === destination {
                strip.selection.observe(position: display.current?.position, key: display.current?.key)
            }
            guard rebuild else { continue }
            let view = StripView(spec: newLayout, selection: strip.selection, previous: origin)
            strip.install(view, frame: newLayout.placement(for: view.fittingSize, at: position).strip)
        }
        let button = newLayout.placement(for: destination.view!.fittingSize, at: position).button
        pencils.display(display, frame: button, present: present, order: order)
        placeAll()
        for strip in all {
            // Never rely on having received every visibility event.
            if strip !== destination { refreshExposure(of: strip) }
        }
        updateOpacity(animated: false)
        if present && changed {
            showStrip()
            checkAfterTransition()
        }
    }
}
