import AppKit

// macOS has no documented call for adding a desktop. Without access, the plus
// button only opens Mission Control, where the user can press Apple's own plus.
// If clicks are allowed to act, this presses that same button for them.
@MainActor
final class DesktopAdder {
    private let ready: () -> Bool
    private let toggle: () -> Void
    private let isOpen: () -> Bool
    private let press: (CGDirectDisplayID?) -> Bool?
    private let step: Duration
    private let settle: Duration
    private var task: Task<Void, Never>?

    init(ready: @escaping () -> Bool, toggle: @escaping () -> Void = MissionControl.toggle,
         isOpen: @escaping () -> Bool = MissionControl.isOpen,
         press: @escaping (CGDirectDisplayID?) -> Bool? = MissionControl.pressAdd,
         step: Duration = .milliseconds(50), settle: Duration = .milliseconds(300)) {
        self.ready = ready
        self.toggle = toggle
        self.isOpen = isOpen
        self.press = press
        self.step = step
        self.settle = settle
    }

    func add(on display: CGDirectDisplayID?) {
        guard task == nil else { return }
        guard ready() else { toggle(); return }
        if !isOpen() { toggle() }
        task = Task { [weak self] in
            await self?.finish(on: display)
            self?.task = nil
        }
    }

    // Look for Apple's button for about two seconds, then press it once. Never
    // press again, even if macOS reports a problem: the first press may still
    // have worked. In either case, leave Mission Control open for the user.
    private func finish(on display: CGDirectDisplayID?) async {
        for _ in 0..<40 {
            guard (try? await Task.sleep(for: step)) != nil, ready() else { return }
            guard let pressed = press(display) else { continue }
            guard pressed else { return }
            guard (try? await Task.sleep(for: settle)) != nil else { return }
            if isOpen() { toggle() }
            return
        }
    }
}

// The Dock draws Mission Control. Read only its element names and display
// numbers, and press only the button that adds a desktop.
enum MissionControl {
    static func toggle() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    static func isOpen() -> Bool { overview() != nil }

    // Nil means the button isn't there yet, so nothing was pressed.
    static func pressAdd(on display: CGDirectDisplayID?) -> Bool? {
        guard let overview = overview() else { return nil }
        let screens = children(of: overview, named: "mc.display")
        let screen = screens.count == 1 ? screens.first : screens.first {
            display != nil && (value("AXDisplayID", of: $0) as? NSNumber)?.uint32Value == display
        }
        guard let screen, let bar = children(of: screen, named: "mc.spaces").first,
              let add = children(of: bar, named: "mc.spaces.add").first else { return nil }
        return AXUIElementPerformAction(add, kAXPressAction as CFString) == .success
    }

    private static func overview() -> AXUIElement? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        return children(of: root, named: "mc").first
    }

    private static func children(of element: AXUIElement, named name: String) -> [AXUIElement] {
        let all = value(kAXChildrenAttribute, of: element) as? [AXUIElement] ?? []
        return all.filter { value(kAXIdentifierAttribute, of: $0) as? String == name }
    }

    private static func value(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }
}
