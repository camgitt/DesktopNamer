import AppKit

// macOS has no documented call for changing desktops. If the user turns this
// on, a click presses the Mission Control shortcut they could press themselves.
// macOS still makes the change. ClickSwitching decides whether it may happen.
struct Hotkey: Equatable {
    let key: CGKeyCode
    let flags: CGEventFlags

    // System Settings numbers its shortcuts: 79 and 81 move one Space left
    // or right, and 118 onward go straight to Desktop 1, 2, 3 and so on.
    static let left = 79, right = 81, first = 118

    static func current() -> [Int: Hotkey] {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        return parse(CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain))
    }

    // Respect shortcuts the user has changed or turned off. The arrows are on
    // unless turned off. The direct shortcuts are off unless turned on.
    static func parse(_ value: Any?) -> [Int: Hotkey] {
        let digits: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]
        let arrows: CGEventFlags = [.maskControl, .maskSecondaryFn]
        var usual = [left: Hotkey(key: 123, flags: arrows), right: Hotkey(key: 124, flags: arrows)]
        var result = usual
        for (i, digit) in digits.enumerated() { usual[first + i] = Hotkey(key: digit, flags: .maskControl) }
        guard let table = value as? [String: Any] else { return result }
        for id in [left, right] + Array(first..<(first + 16)) {
            guard let entry = table[String(id)] as? [String: Any],
                  let enabled = entry["enabled"] as? Bool else { continue }
            guard enabled else { result[id] = nil; continue }
            let numbers = (entry["value"] as? [String: Any])?["parameters"] as? [Int]
            if let numbers, numbers.count == 3, (0..<0xFFFF).contains(numbers[1]), numbers[2] > 0 {
                result[id] = Hotkey(key: CGKeyCode(numbers[1]), flags: CGEventFlags(rawValue: UInt64(numbers[2])))
            } else {
                result[id] = usual[id]
            }
        }
        return result
    }
}

struct DesktopRoute: Equatable {
    let press: Hotkey
    let count: Int

    static func find(to target: UUID, on displayID: String, in displays: [Display], keys: [Int: Hotkey]) -> Self? {
        guard let display = displays.first(where: { $0.id == displayID }), let current = display.current,
              let goal = display.spaces.first(where: { $0.key == target && $0.isDesktop }),
              goal.position != current.position else { return nil }
        // The direct shortcuts count desktops only, not full-screen apps. With
        // several displays that count isn't certain, so use the arrows there.
        if displays.count == 1,
           let number = display.spaces.filter(\.isDesktop).firstIndex(of: goal),
           let direct = keys[Hotkey.first + number] {
            return Self(press: direct, count: 1)
        }
        let steps = goal.position - current.position
        guard let arrow = keys[steps < 0 ? Hotkey.left : Hotkey.right] else { return nil }
        return Self(press: arrow, count: abs(steps))
    }
}

@MainActor
final class DesktopSwitcher {
    private let read: () -> [Display]
    private let keys: () -> [Int: Hotkey]
    private let press: (Hotkey) -> Void
    private let gap: Duration
    private let settle: Duration
    private var task: Task<Void, Never>?
    private let ready: () -> Bool

    init(read: @escaping () -> [Display], ready: @escaping () -> Bool,
         keys: @escaping () -> [Int: Hotkey] = Hotkey.current,
         press: @escaping (Hotkey) -> Void = DesktopSwitcher.post,
         gap: Duration = .milliseconds(120), settle: Duration = .milliseconds(1300)) {
        self.read = read
        self.ready = ready
        self.keys = keys
        self.press = press
        self.gap = gap
        self.settle = settle
    }

    func go(to target: UUID, on displayID: String) -> Bool {
        guard ready(), let route = DesktopRoute.find(to: target, on: displayID, in: read(), keys: keys())
        else { return false }
        task?.cancel()
        press(route.press)
        guard route.count > 1 else { return true }
        task = Task { [weak self] in
            await self?.repeatPress(route.press, route.count - 1)
            // macOS may drop a press during a slide. Finish the trip once, but
            // only from a desktop on the way, in case the user has taken over.
            guard let self, (try? await Task.sleep(for: settle)) != nil,
                  let rest = DesktopRoute.find(to: target, on: displayID, in: read(), keys: keys()),
                  rest.press == route.press, rest.count < route.count else { return }
            await repeatPress(rest.press, rest.count)
        }
        return true
    }

    private func repeatPress(_ key: Hotkey, _ count: Int) async {
        for _ in 0..<count {
            guard (try? await Task.sleep(for: gap)) != nil, ready() else { return }
            press(key)
        }
    }

    // The only place that sends key presses to macOS.
    nonisolated static func post(_ hotkey: Hotkey) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: hotkey.key, keyDown: down)
            event?.flags = hotkey.flags
            event?.post(tap: .cghidEventTap)
        }
    }
}
