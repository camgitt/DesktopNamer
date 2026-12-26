import AppKit

// The pencil really belongs to the desktop where it was created. Asking
// AppKit to focus it is a request, not proof of a desktop change.
@MainActor
final class DesktopPencil: NSWindow {
    let button = RenameButton(frame: CGRect(origin: .zero, size: StripLayout.buttonSize))
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(at rect: CGRect) {
        super.init(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        isExcludedFromWindowsMenu = true
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
        button.autoresizingMask = [.width, .height]
        let bounds = CGRect(origin: .zero, size: rect.size)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .clear
            glass.cornerRadius = bounds.height / 2
            glass.contentView = button
            contentView = glass
        } else {
            let blur = NSVisualEffectView(frame: bounds)
            blur.material = .hudWindow
            blur.state = .active
            blur.blendingMode = .behindWindow
            blur.wantsLayer = true
            blur.layer?.cornerRadius = bounds.height / 2
            blur.layer?.masksToBounds = true
            blur.addSubview(button)
            contentView = blur
        }
    }
}

@MainActor
final class PencilSet {
    private var windows: [UUID: DesktopPencil] = [:]
    private var transient: DesktopPencil?
    private var transientPosition: Int?
    private(set) var current: DesktopPencil?
    var rename: ((NSButton) -> Void)?
    var restore: ((NSButton) -> Void)?
    var hover: ((Bool) -> Void)?
    var visited: Set<UUID> { Set(windows.keys) }
    var all: [DesktopPencil] { Array(windows.values) + (transient.map { [$0] } ?? []) }

    func place(_ frame: CGRect) {
        for pencil in all where pencil.frame != frame { pencil.setFrame(frame, display: false) }
    }

    func display(_ display: Display, frame: CGRect, present: Bool,
                 order: (NSWindow) -> Void = { $0.orderFrontRegardless() }) {
        let ids = Set(display.spaces.compactMap(\.key))
        let key = display.current?.key
        for id in Array(windows.keys) where !ids.contains(id) {
            windows.removeValue(forKey: id)?.orderOut(nil)
        }
        // Two neighbouring full-screen Spaces need two separate pencils.
        if transient != nil, key != nil || display.current?.position != transientPosition {
            transient?.orderOut(nil)
            transient = nil
        }
        let pencil: DesktopPencil
        if let key {
            if let existing = windows[key] {
                pencil = existing
            } else {
                pencil = make(at: frame)
                windows[key] = pencil
            }
        } else {
            pencil = transient ?? make(at: frame)
            transient = pencil
            transientPosition = display.current?.position
        }
        let changed = current !== pencil
        current = pencil
        if pencil.frame != frame { pencil.setFrame(frame, display: true) }
        if present && changed { order(pencil) }
    }

    private func make(at rect: CGRect) -> DesktopPencil {
        let pencil = DesktopPencil(at: rect)
        pencil.button.onRename = rename
        pencil.button.onRestore = restore
        pencil.button.hover = hover
        return pencil
    }

    func requestFocus(_ key: UUID) -> Bool {
        requestFocus(key, onSpace: { $0.isOnActiveSpace }) { destination in
            destination.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
    }

    func requestFocus(_ key: UUID, onSpace: (DesktopPencil) -> Bool,
                      focus: (DesktopPencil) -> Void) -> Bool {
        guard let current, let destination = windows[key], destination !== current,
              !onSpace(destination), onSpace(current),
              destination.screen == current.screen else { return false }
        focus(destination)
        return true
    }

    func hide() {
        for pencil in windows.values { pencil.orderOut(nil) }
        transient?.orderOut(nil)
        transient = nil
        windows.removeAll()
        current = nil
    }
}
