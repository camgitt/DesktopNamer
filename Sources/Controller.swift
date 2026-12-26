import SwiftUI

@MainActor
final class Controller: NSObject, NSApplicationDelegate {
    let model = EditorModel()
    private let file: URL
    private let read: () -> [Display]
    private let clicks: ClickSwitching
    private let switcher: DesktopSwitcher
    private let adder: DesktopAdder
    private var optionsDisplayID: String?
    private lazy var placements = PlacementStore(file: file.deletingLastPathComponent().appendingPathComponent("positions.json"))
    private var settings = Settings()
    private var status: NSStatusItem!
    private var editor: NSPanel?
    private let popover = NSPopover()
    private var editingDisplayID: String?
    private func currentSpace(on displayID: String?) -> Space? {
        guard let displayID else { return primary }
        return model.groups.map(\.display).activeSpace(on: displayID)
    }

    private var primary: Space? {
        model.groups.first { $0.frame != nil && $0.frame == NSScreen.screens.first?.visibleFrame }?.display.current
    }
    private var panels: [String: StripPanel] = [:]
    private var interrupted: [String: (key: UUID, time: TimeInterval)] = [:]
    var strips: [NSPanel] { model.groups.compactMap { panels[$0.display.id]?.window } }
    private lazy var monitor = SpaceMonitor(read: read) { [weak self] displays in
        self?.update(displays)
    }
    var statusText: String? { status.button?.title }

    init(file: URL, read: @escaping () -> [Display] = SpaceReader.read,
         clicks: ClickSwitching? = nil, press: @escaping (Hotkey) -> Void = DesktopSwitcher.post,
         adder: DesktopAdder? = nil) {
        let clicks = clicks ?? ClickSwitching(file: file.deletingLastPathComponent().appendingPathComponent("options.json"))
        self.file = file
        self.read = read
        self.clicks = clicks
        self.adder = adder ?? DesktopAdder(ready: { clicks.isReady })
        switcher = DesktopSwitcher(read: read, ready: { clicks.isReady }, press: press)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = status.button {
            button.image = NSImage(systemSymbolName: "rectangle.3.group", accessibilityDescription: "Desktop Namer")
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        model.retry = { [weak self] in self?.refresh() }
        model.cancel = { [weak self] in self?.editor?.close() }
        model.save = { [weak self] in self?.save() }
        do { settings = try Settings.load(from: file) }
        catch {
            model.readOnly = true
            model.error = "Couldn’t read names.json. Saving is disabled to protect your names. Check the file and reopen Desktop Namer."
        }
        monitor.start()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(changed),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if !FileManager.default.fileExists(atPath: file.path) || model.readOnly {
            showEditor()
        }
    }

    private func installMenu() {
        let menu = NSMenu()
        let app = NSMenu()
        menu.addItem(withTitle: "Desktop Namer", action: nil, keyEquivalent: "").submenu = app
        app.addItem(withTitle: "Quit Desktop Namer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        for (title, key, action) in [("Cut", "x", "cut:"), ("Copy", "c", "copy:"), ("Paste", "v", "paste:"),
                                     ("Select All", "a", "selectAll:"), ("Undo", "z", "undo:")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        NSApp.mainMenu = menu
    }

    func applicationWillTerminate(_ notification: Notification) { monitor.stop() }

    @objc private func changed(_ notification: Notification) {
        monitor.changed(force: notification.name != NSWorkspace.activeSpaceDidChangeNotification)
        // Even if the snapshot still matches, the compositor may be midway
        // through a change. Check once after it settles, never on each poll.
        for panel in panels.values { panel.checkAfterTransition() }
    }

    private func screenGroups(_ displays: [Display]) -> [ScreenGroup] {
        let screens = NSScreen.screens
        var groups: [ScreenGroup] = []
        for screen in screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { continue }
            let key = CFUUIDCreateString(nil, uuid) as String
            if let display = displays.first(where: { $0.id == key.uppercased() }) {
                groups.append(ScreenGroup(display: display, title: screen.localizedName, frame: screen.visibleFrame))
            }
        }
        for display in displays where !groups.contains(where: { $0.display.id == display.id }) {
            // A shared "Main" entry can represent a single set across all displays.
            let primary = displays.count == 1 && (screens.count == 1 || display.id == "MAIN")
            groups.append(ScreenGroup(display: display, title: primary ? "Main display" : "Display \(groups.count + 1)",
                                      frame: primary ? screens.first?.visibleFrame : nil))
        }
        return groups
    }

    func refresh(force: Bool = false) {
        monitor.refresh(force: force)
    }

    private func update(_ displays: [Display]) {
        let groups = screenGroups(displays)
        if groups != model.groups { model.groups = groups }
        if popover.isShown, let edit = popover.contentViewController as? QuickRename,
           edit.key != currentSpace(on: editingDisplayID)?.key { popover.close() }
        let name = primary?.label(settings)
        let title = name ?? "Desktop Namer ?"
        status.button?.title = title.count > 28 ? String(title.prefix(27)) + "…" : title
        status.button?.toolTip = name.map { "Desktop Namer · \($0) — Click to rename · Right-click for all desktops" } ?? "Can’t identify the main Space"
        let visible = settings.showStrip && !model.readOnly ? groups.filter { $0.frame != nil } : []
        let needed = Set(visible.map { $0.display.id })
        // An invalid snapshot must still remove all stale controls. Only
        // the previous UUID can bridge a short gap on the same display.
        let now = CACurrentMediaTime()
        interrupted = interrupted.filter { settings.showStrip && !model.readOnly && now - $0.value.time < 2 }
        for id in panels.keys where !needed.contains(id) {
            guard let panel = panels.removeValue(forKey: id) else { continue }
            if displays.isEmpty, settings.showStrip, !model.readOnly, let key = panel.labelView?.lastVisibleKey {
                interrupted[id] = (key, now)
            }
            panel.hide()
        }
        for group in visible {
            guard let frame = group.frame else { continue }
            let id = group.display.id
            let panel = panels[id] ?? StripPanel(position: (try? placements.load())?[id], onDrop: { [weak self] position in
                do { try self?.placements.save(position, for: id) }
                catch { NSLog("Desktop Namer could not save the strip position.") }
            }, visit: { [weak self] key in
                self?.switcher.go(to: key, on: id) ?? false
            }, rename: { [weak self] button in
                self?.renameCurrent(from: button, on: id)
            })
            panel.direct = { [clicks] in clicks.isReady }
            panel.add = { [weak self] in self?.addDesktop(on: id) }
            panel.options = { [weak self] view, tab in self?.showOptions(on: id, from: view, tab: tab) }
            panel.update(display: group.display, frame: frame, settings: settings,
                         previous: interrupted.removeValue(forKey: id)?.key)
            panels[id] = panel
        }
    }

    private func renameCurrent(from anchor: NSButton? = nil, on displayID: String? = nil) {
        if popover.isShown { popover.close() }
        refresh()
        guard let button = anchor ?? status.button, button.window?.isVisible == true,
              let space = currentSpace(on: displayID), let key = space.key,
              !model.readOnly, editor?.isVisible != true else { showEditor(); return }
        editingDisplayID = displayID
        let edit = QuickRename(key: key, placeholder: space.placeholder, name: settings.names[key.uuidString] ?? "")
        edit.cancel = { [weak self] in self?.popover.close() }
        edit.organize = { [weak self] in self?.showEditor() }
        edit.commit = { [weak self, weak edit] text in
            guard let self, let edit else { return }
            refresh()
            guard popover.isShown, let result = settings.renaming(key, to: text, current: currentSpace(on: displayID)) else { return }
            do {
                if result != settings { try result.save(to: file) }
                settings = result
                popover.close()
                refresh(force: true)
            } catch { edit.showError("Couldn’t save. Check names.json access.") }
        }
        popover.behavior = .transient
        popover.animates = false
        popover.contentViewController = edit
        popover.contentSize = NSSize(width: 342, height: 126)
        NSApp.activate(ignoringOtherApps: true)
        var target = button.bounds
        if anchor != nil { target.size.width = StripLayout.buttonSize.width }
        popover.show(relativeTo: target, of: button, preferredEdge: anchor == nil ? .minY : .maxY)
    }

    @objc private func clicked() {
        if popover.isShown { popover.close(); return }
        guard NSApp.currentEvent?.type == .rightMouseUp else { renameCurrent(); return }
        optionsDisplayID = nil
        let menu = makeMenu()
        status.menu = menu
        status.button?.performClick(nil)
        status.menu = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditor()
        return true
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Edit Desktop Names…", action: #selector(showEditor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        addClickItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Desktop Namer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    // Shown when the user clicks the desktop they’re already on.
    func makeOptions(for name: String?) -> NSMenu {
        let menu = NSMenu()
        let rename = name.map { "Rename “\($0)”…" } ?? "Rename This Desktop…"
        menu.addItem(withTitle: rename, action: #selector(renameFromOptions), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Edit All Names…", action: #selector(showEditor), keyEquivalent: "").target = self
        menu.addItem(.separator())
        addClickItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide Strip", action: #selector(hideStrip), keyEquivalent: "").target = self
        return menu
    }

    private func showOptions(on displayID: String, from view: NSView, tab: NSRect) {
        optionsDisplayID = displayID
        let menu = makeOptions(for: currentSpace(on: displayID)?.label(settings))
        menu.popUp(positioning: nil, at: NSPoint(x: tab.minX, y: tab.minY - 4), in: view)
    }

    @objc private func renameFromOptions() {
        guard let id = optionsDisplayID, let panel = panels[id] else { renameCurrent(); return }
        renameCurrent(from: panel.button, on: id)
    }

    // The editor’s “Show desktop strip” switch brings it back.
    @objc private func hideStrip() {
        guard !model.readOnly else { showEditor(); return }
        var updated = settings
        updated.showStrip = false
        do {
            try updated.save(to: file)
            settings = updated
            refresh(force: true)
        } catch { NSLog("Desktop Namer could not hide the strip.") }
    }

    @objc private func newDesktop() { addDesktop(on: optionsDisplayID) }

    private func addDesktop(on displayID: String?) {
        let screen = NSScreen.screens.first {
            guard let number = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return false }
            return (CFUUIDCreateString(nil, uuid) as String).uppercased() == displayID
        } ?? NSScreen.screens.first
        adder.add(on: screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32)
    }

    private func addClickItems(to menu: NSMenu) {
        menu.addItem(withTitle: "New Desktop", action: #selector(newDesktop), keyEquivalent: "").target = self
        // A working switch, not a status. It stays available whether or not
        // macOS has given access. A dash means on, but still without access.
        let toggle = menu.addItem(withTitle: "Let Clicks Switch and Add Desktops", action: #selector(toggleClicks), keyEquivalent: "")
        toggle.target = self
        toggle.state = clicks.isReady ? .on : (clicks.isOn ? .mixed : .off)
        if clicks.isOn, !clicks.hasAccess {
            menu.addItem(withTitle: "Allow Access in System Settings…", action: #selector(askAgain), keyEquivalent: "").target = self
        }
    }

    @objc private func toggleClicks() { setClicks(!clicks.isOn) }
    @objc private func askAgain() { clicks.askAgain() }

    private func setClicks(_ on: Bool) {
        let saved = on ? clicks.turnOn() : clicks.turnOff()
        for panel in panels.values { panel.refreshHelp() }
        guard !saved else { return }
        let alert = NSAlert()
        alert.messageText = "Couldn’t save this choice"
        alert.informativeText = on ? "Clicks still won’t switch or add desktops."
            : "It’s off for now, but it may come back on the next time you open Desktop Namer."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc func showEditor() {
        if popover.isShown { popover.close() }
        refresh()
        if editor?.isVisible != true {
            model.draft = settings
            model.clicksOn = clicks.isOn
            model.clicksHaveAccess = clicks.hasAccess
            if !model.readOnly { model.error = nil }
            let host = NSHostingView(rootView: Editor(model: model))
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "Desktop Namer"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = host
            panel.center()
            editor = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        editor?.makeKeyAndOrderFront(nil)
    }

    func save() {
        guard !model.readOnly, !model.groups.isEmpty else { return }
        var updated = settings
        updated.showStrip = model.draft.showStrip
        for group in model.groups {
            for key in group.display.spaces.compactMap(\.key) {
                updated.set(model.draft.names[key.uuidString] ?? "", for: key)
            }
        }
        do {
            try updated.save(to: file)
            settings = updated
            editor?.close()
            refresh(force: true)
            if model.clicksOn != clicks.isOn { setClicks(model.clicksOn) }
        } catch {
            model.error = "Couldn’t save desktop names. \(error.localizedDescription)"
        }
    }
}

// Keep the pencil at a fixed size, including on hover.
@MainActor
final class RenameButton: NSButton {
    var onRename: ((NSButton) -> Void)?
    var onRestore: ((NSButton) -> Void)?
    var hover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        target = self
        action = #selector(rename)
        isBordered = false
        title = ""
        image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        imagePosition = .imageOnly
        setButtonType(.momentaryChange)
        contentTintColor = .labelColor
        toolTip = "Click to rename • Right-click to restore the strip"
        setAccessibilityLabel("Rename current desktop")
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func rename() { onRename?(self) }
    override func rightMouseDown(with event: NSEvent) { onRestore?(self) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let region = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                    owner: self, userInfo: nil)
        addTrackingArea(region)
        tracking = region
    }

    override func mouseEntered(with event: NSEvent) { hover?(true) }
    override func mouseExited(with event: NSEvent) { hover?(false) }
}
