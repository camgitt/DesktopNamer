import AppKit

// The user's choice, kept apart from the macOS permission. It starts off.
// Names and the strip never depend on it. Turning it off stops every press,
// even while macOS still lists the app as allowed.
@MainActor
final class ClickSwitching {
    private struct Choice: Codable { let clicksSwitchDesktops: Bool }
    private let file: URL
    private let permitted: () -> Bool
    private let explain: @MainActor () -> Bool
    private let request: () -> Void
    private(set) var isOn: Bool

    init(file: URL, permitted: @escaping () -> Bool = ClickSwitching.hasPermission,
         explain: @escaping @MainActor () -> Bool = ClickSwitching.explainAccess,
         request: @escaping () -> Void = ClickSwitching.askPermission) {
        self.file = file
        self.permitted = permitted
        self.explain = explain
        self.request = request
        // A missing or damaged choice counts as off.
        let saved = try? JSONDecoder().decode(Choice.self, from: Data(contentsOf: file))
        isOn = saved?.clicksSwitchDesktops ?? false
    }

    var hasAccess: Bool { permitted() }
    var isReady: Bool { isOn && permitted() }

    // Both return false only if the choice could not be saved.
    func turnOn() -> Bool {
        guard !isOn else { return true }
        let access = permitted()
        guard access || explain() else { return true }
        guard save(true) else { return false }
        isOn = true
        if !access { request() }
        return true
    }

    func turnOff() -> Bool {
        isOn = false
        return save(false)
    }

    func askAgain() {
        if isOn, !permitted() { request() }
    }

    private func save(_ on: Bool) -> Bool {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Choice(clicksSwitchDesktops: on)).write(to: file, options: .atomic)
            return true
        } catch { return false }
    }

    // Reads the current state. This never shows a prompt.
    nonisolated static func hasPermission() -> Bool { AXIsProcessTrusted() }

    // Shows Apple's own prompt. Only reached after the user turns this on.
    nonisolated static func askPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    // The same permission has had three names in System Settings.
    nonisolated static func accessName(
        _ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        switch (version.majorVersion, version.minorVersion) {
        case (..<27, _): "Accessibility"
        case (27, ..<3): "Device Control and Data Access"
        default: "System & App Protection Override"
        }
    }

    static func explainAccess() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Let clicks switch and add desktops?"
        alert.informativeText = """
            When you click a name, Desktop Namer will press your Mission Control shortcut for you, such as Control–Right. When you click +, it will press Mission Control’s own button for a new desktop.

            macOS calls the access this needs “\(accessName())”. It’s broad: it can let an app control your Mac and see what’s in other apps. macOS gives it to the whole app, not just to these two actions.

            Names and the strip work without it. You can turn this off at any time from the menu-bar item.
            """
        alert.addButton(withTitle: "Continue…")
        alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
