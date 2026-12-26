import CoreGraphics
import Foundation

let a = UUID(), b = UUID()
func entry(_ id: UInt64, _ key: UUID?, _ type: Int = 0) -> Snapshot.Row {
    ["ManagedSpaceID": id, "uuid": key?.uuidString ?? "", "type": type]
}
func screen(_ list: [Snapshot.Row], _ current: UInt64, _ display: String = "Main") -> Snapshot.Row {
    ["Display Identifier": display, "Spaces": list, "Current Space": ["ManagedSpaceID": current]]
}

let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: directory) }
let file = directory.appendingPathComponent("names.json")
var preferences = try Settings.load(from: file)
preferences.set("  Design 🎨  ", for: a)
preferences.set("Finance", for: b)
preferences.showStrip = false
try preferences.save(to: file)
let saved = try Settings.load(from: file)
precondition(saved == preferences)
let first = entry(1, a), second = entry(2, b)
let list = [first, second]
let original = Snapshot.parse([screen(list, 1)])
precondition(original[0].current?.label(saved) == "Design 🎨")
precondition(Snapshot.parse([screen(list, 2)])[0].current?.label(saved) == "Finance")
let changed = Snapshot.parse([screen([entry(1, b), entry(2, a)], 2)])
precondition(changed[0].spaces.map { $0.label(saved) } == ["Finance", "Design 🎨"])
let dual = Snapshot.parse([screen([first], 1), screen([second], 2, "External")])
precondition(dual.map { $0.current?.label(saved) } == ["Design 🎨", "Finance"])
let replacement = Snapshot.parse([screen([entry(1, UUID()), entry(2, nil), entry(3, a, 4)], 3)])
precondition(replacement[0].spaces.map { $0.label(saved) } == ["Desktop 1", "Desktop 2", "Full Screen"])
precondition(replacement[0].spaces[1].key == nil)
precondition(Snapshot.parse([screen(list, 3)]).isEmpty)
precondition(Snapshot.parse([screen([first, entry(2, a)], 1)]).isEmpty)
precondition(Snapshot.parse([screen([first, first], 1)]).isEmpty)
precondition(Snapshot.parse(["unexpected"]).isEmpty)
preferences.set(" \n", for: a)
precondition(preferences.names.count == 1 && preferences.names[b.uuidString] == "Finance")
try Data("broken".utf8).write(to: file)
precondition((try? Settings.load(from: file)) == nil)
print("PASS: persistence, switching, reordering, two displays, missing/reused IDs, full screen, invalid snapshots, clearing, corrupt data")
let real = SpaceReader.read()
guard !real.isEmpty else { print("Space detection unavailable"); exit(1) }
for display in real {
    let ids = display.spaces.compactMap(\.key)
    print("Live: \(display.spaces.count) Spaces, \(ids.count) nameable, active position \(display.current!.position)")
    var sample = Settings()
    for (i, key) in ids.enumerated() { sample.set("Sample \(i)", for: key) }
    try sample.save(to: file)
    let reloaded = try Settings.load(from: file)
    let secondRead = SpaceReader.read().first(where: { $0.id == display.id })!
    precondition(secondRead.spaces.filter { $0.key != nil }.map { $0.label(reloaded) } ==
                 ids.indices.map { "Sample \($0)" })
}
print("PASS: fresh live read with separate temporary names")

// Editing and strip layout, without constructing a window or touching the user's file.
let c = UUID()
var labels = saved
labels.set("Design / Desktop Namer", for: a)
labels.set("Afterburner", for: b)
labels.set("Other", for: c)
let baseline = labels
var draft = labels
draft.swapNames(a, b)
precondition(draft.names[a.uuidString] == "Afterburner" && draft.names[b.uuidString] == "Design / Desktop Namer")
precondition(!draft.showStrip && draft.names[c.uuidString] == "Other" && labels == baseline)
draft.swapNames(a, b)
precondition(draft == baseline)
draft.set("", for: a)
draft.swapNames(a, b)
precondition(draft.names[b.uuidString] == nil && draft.names[a.uuidString] == "Afterburner")
let activeA = original
let activeB = Snapshot.parse([screen(list, 2)])
let frame = CGRect(x: 0, y: 0, width: 1352, height: 849)
let layoutA = StripLayout(display: activeA[0], settings: labels, frame: frame)
let layoutB = StripLayout(display: activeB[0], settings: labels, frame: frame)
precondition(layoutA == layoutB && layoutA.columns >= 2)
precondition(StripLayout(display: changed[0], settings: labels, frame: frame) != layoutA)
precondition(StripLayout(display: activeA[0], settings: draft, frame: frame) != layoutA)
precondition(layoutA.items.map(\.name) == ["Design / Desktop Namer", "Afterburner"])
print("PASS: draft swaps, blank slots, unchanged unrelated settings, selection-only layout reuse")

@MainActor final class Feed {
    var current = [Display]()
    var delivered = [[Display]]()
    var times = [TimeInterval]()
    func receive(_ result: [Display]) {
        delivered.append(result)
        times.append(ProcessInfo.processInfo.systemUptime)
    }
}
let feed = Feed()
feed.current = activeA
let monitor = SpaceMonitor(read: { feed.current }, publish: feed.receive)
monitor.start()
feed.current = activeB
monitor.changed()
precondition(feed.delivered == [activeA, activeB])
let staleStart = ProcessInfo.processInfo.systemUptime
monitor.changed()
feed.current = activeA
RunLoop.main.run(until: Date().addingTimeInterval(0.155))
precondition(feed.delivered == [activeA, activeB, activeA])
print("PASS: immediate notification, stale result retried in \(Int((feed.times[2]-staleStart)*1000)) ms")
feed.current = activeB
let missedStart = ProcessInfo.processInfo.systemUptime
RunLoop.main.run(until: Date().addingTimeInterval(0.33))
precondition(feed.delivered.count == 4 && feed.delivered.last == activeB)
print("PASS: no notification, fallback delivered after \(Int((feed.times[3]-missedStart)*1000)) ms")
for i in 0..<20 {
    feed.current = i.isMultiple(of: 2) ? activeA : activeB
    monitor.changed()
}
RunLoop.main.run(until: Date().addingTimeInterval(0.23))
precondition(feed.delivered.count == 24 && feed.delivered.last == activeB)
monitor.stop()
print("PASS: rapid switches, canceled stale retries, identical snapshot suppression")

let renamed = labels.renaming(a, to: "  Edited  ", current: activeA[0].current)!
precondition(renamed.names[a.uuidString] == "Edited")
precondition(renamed.names[b.uuidString] == labels.names[b.uuidString] &&
             renamed.names[c.uuidString] == labels.names[c.uuidString] && renamed.showStrip == labels.showStrip)
precondition(labels.renaming(a, to: "Ignore", current: activeB[0].current) == nil)
precondition(labels.renaming(a, to: "Ignore", current: nil) == nil)
precondition(labels.renaming(a, to: "", current: activeA[0].current)?.names[a.uuidString] == nil)
precondition(labels == baseline)
print("PASS: quick rename, clear, stale selection rejection and unrelated settings")

// The button sits in its own panel so it never blocks a click on a label.
for bounds in [frame, CGRect(x: -1440, y: 42, width: 1440, height: 800),
               CGRect(x: 40, y: 0, width: 320, height: 600)] {
    let layout = StripLayout(display: activeA[0], settings: labels, frame: bounds)
    let size = CGSize(width: bounds.width == 320 ? 300 : 256 * CGFloat(layout.columns) + 6, height: 32)
    let placement = layout.placement(for: size)
    precondition(bounds.contains(placement.strip) && bounds.contains(placement.button))
    precondition(!placement.strip.intersects(placement.button))
    if bounds.width == 320 {
        precondition(placement.button.minY > placement.strip.maxY)
    } else {
        precondition(placement.button.minX > placement.strip.maxX)
    }
}
precondition(dual.activeSpace(on: "EXTERNAL")?.key == b && dual.activeSpace(on: "MAIN")?.key == a)
let secondary = labels.renaming(b, to: "Edited", current: dual.activeSpace(on: "EXTERNAL"))
precondition(secondary?.names[b.uuidString] == "Edited" && secondary?.names[a.uuidString] == labels.names[a.uuidString])
precondition(labels.renaming(b, to: "Edited", current: dual.activeSpace(on: "MAIN")) == nil)
precondition(labels.renaming(b, to: "Edited", current: dual.activeSpace(on: "DISCONNECTED")) == nil)
print("PASS: strip/button separation, narrow and offset screens, display-specific rename, disconnected display")

precondition(DesktopTab.shortcut(from: 1, to: 2) == "⌃→")
precondition(DesktopTab.shortcut(from: 5, to: 1) == "⌃← ×4")
print("PASS: shortcut hints")

// Click switching. Presses are recorded here and never sent to macOS.
let arrowLeft = Hotkey(key: 123, flags: [.maskControl, .maskSecondaryFn])
let arrowRight = Hotkey(key: 124, flags: [.maskControl, .maskSecondaryFn])
precondition(Hotkey.parse(nil) == [79: arrowLeft, 81: arrowRight], "Arrows are on and direct shortcuts off by default")
func setting(_ on: Bool, _ numbers: [Int]? = nil) -> [String: Any] {
    var entry: [String: Any] = ["enabled": on]
    if let numbers { entry["value"] = ["type": "standard", "parameters": numbers] as [String: Any] }
    return entry
}
let custom = Hotkey.parse(["79": setting(false), "81": setting(true, [65535, 124, 0x980000]),
                           "118": setting(true), "119": setting(true, [50, 19, 0x40000]), "120": setting(false, [51, 20, 0x40000])])
precondition(custom[79] == nil && custom[81] == Hotkey(key: 124, flags: CGEventFlags(rawValue: 0x980000)))
precondition(custom[118] == Hotkey(key: 18, flags: .maskControl) && custom[119]?.key == 19 && custom[120] == nil)

// Desktop, desktop, full-screen app, desktop, desktop.
let stops = (0..<5).map { $0 == 2 ? nil : UUID() }
func row(_ active: Int) -> [Display] {
    [Display(id: "MAIN", spaces: stops.enumerated().map { Space(key: $1, position: $0 + 1, isDesktop: $1 != nil, active: $0 == active) })]
}
let usual = Hotkey.parse(nil)
func route(_ from: Int, _ to: Int, _ keys: [Int: Hotkey]) -> DesktopRoute? {
    DesktopRoute.find(to: stops[to]!, on: "MAIN", in: row(from), keys: keys)
}
precondition(route(0, 1, usual) == DesktopRoute(press: arrowRight, count: 1))
precondition(route(4, 0, usual) == DesktopRoute(press: arrowLeft, count: 4))
precondition(route(2, 3, usual) == DesktopRoute(press: arrowRight, count: 1), "Leave a full-screen app too")
precondition(route(1, 1, usual) == nil && route(1, 0, [81: arrowRight]) == nil)
precondition(route(0, 3, [120: Hotkey(key: 20, flags: .maskControl)])?.press.key == 20, "Direct shortcuts skip full-screen apps")
let twoScreens = row(0) + [Display(id: "SIDE", spaces: [Space(key: UUID(), position: 1, isDesktop: true, active: true)])]
precondition(DesktopRoute.find(to: stops[1]!, on: "MAIN", in: twoScreens, keys: custom)?.press == custom[81])
precondition(DesktopRoute.find(to: UUID(), on: "MAIN", in: row(0), keys: usual) == nil)
precondition(DesktopRoute.find(to: stops[1]!, on: "GONE", in: row(0), keys: usual) == nil)

var place = 0, dropped = 0, pressed = [Hotkey](), permitted = false, takenOver = false
let switcher = DesktopSwitcher(read: { row(place) }, ready: { permitted }, keys: { usual }, press: { key in
    pressed.append(key)
    if dropped > 0 { dropped -= 1 } else { place += key == arrowRight ? 1 : -1 }
    if takenOver { place = 0 }
}, gap: .milliseconds(5), settle: .milliseconds(30))
func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.25)) }
precondition(!switcher.go(to: stops[1]!, on: "MAIN") && pressed.isEmpty, "Never press keys without permission")
permitted = true
precondition(switcher.go(to: stops[4]!, on: "MAIN")); wait()
precondition(place == 4 && pressed.count == 4)
pressed = []; dropped = 1
precondition(switcher.go(to: stops[0]!, on: "MAIN")); wait()
precondition(place == 0 && pressed.count == 5, "Make up for one dropped press, once")
pressed = []; takenOver = true
precondition(switcher.go(to: stops[3]!, on: "MAIN")); wait()
precondition(place == 0 && pressed.count == 3, "Don’t fight a user who goes back")
print("PASS: click switching respects permission, custom and disabled shortcuts, full-screen apps and dropped presses")

// The user's choice. The macOS prompt and the app's own dialog are replaced
// with counters here, so nothing is shown and no permission is touched.
let optionFile = directory.appendingPathComponent("options.json")
let namesBefore = try Data(contentsOf: file)
var hasAccess = false, answer = false, explained = 0, asked = 0
@MainActor
func choice() -> ClickSwitching {
    ClickSwitching(file: optionFile, permitted: { hasAccess }, explain: { explained += 1; return answer }, request: { asked += 1 })
}
var clicks = choice()
precondition(!clicks.isOn && !clicks.isReady && explained == 0 && asked == 0, "Off by default, and nothing is asked")
clicks.askAgain()
precondition(asked == 0, "Never ask while it’s off")
precondition(clicks.turnOn() && !clicks.isOn && explained == 1 && asked == 0, "Not Now changes nothing")
precondition(!FileManager.default.fileExists(atPath: optionFile.path))
answer = true
precondition(clicks.turnOn() && clicks.isOn && !clicks.isReady && explained == 2 && asked == 1, "Ask macOS once, after Continue")
precondition(choice().isOn, "Remember the choice")
hasAccess = true
precondition(clicks.isReady)

place = 0; pressed = []; dropped = 0; takenOver = false
let chosen = DesktopSwitcher(read: { row(place) }, ready: { clicks.isReady }, keys: { usual }, press: { key in
    pressed.append(key); place += 1
    if pressed.count == 2 { _ = clicks.turnOff() }
}, gap: .milliseconds(5), settle: .milliseconds(30))
precondition(chosen.go(to: stops[4]!, on: "MAIN")); wait()
precondition(pressed.count == 2 && place == 2, "Turning it off stops a trip that has already started")
precondition(hasAccess && !clicks.isOn && !clicks.isReady, "Off, even though macOS still allows the app")
precondition(!chosen.go(to: stops[4]!, on: "MAIN") && pressed.count == 2)
precondition(!choice().isOn && !choice().isReady, "Still off after reopening, with access in place")
clicks = choice()
precondition(clicks.turnOn() && clicks.isReady && explained == 2 && asked == 1, "No prompt if macOS already allows it")
try Data("damaged".utf8).write(to: optionFile)
precondition(!choice().isOn, "A damaged choice counts as off")
let blocked = ClickSwitching(file: file.appendingPathComponent("options.json"), permitted: { true }, explain: { true }, request: { asked += 1 })
precondition(!blocked.turnOn() && !blocked.isOn, "Stay off if the choice can’t be saved")
let namesAfter = try Data(contentsOf: file)
precondition(namesAfter == namesBefore && asked == 1, "Names are never touched")
func named(_ major: Int, _ minor: Int) -> String {
    ClickSwitching.accessName(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
}
precondition(named(14, 0) == "Accessibility" && named(26, 5) == "Accessibility")
precondition(named(27, 0) == "Device Control and Data Access" && named(27, 2) == named(27, 0))
precondition(named(27, 3) == "System & App Protection Override" && named(28, 0) == named(27, 3))
print("PASS: click switching is off by default, asks only after a yes, turns off with access still granted, and leaves names alone")
// The plus button. Mission Control is simulated and never opened here.
var overviewOpen = false, toggles = 0, tries = 0, appears = 3, adderReady = false, stopAt = Int.max, trouble = false
let adder = DesktopAdder(ready: { adderReady }, toggle: { toggles += 1; overviewOpen.toggle() }, isOpen: { overviewOpen }, press: { _ in
    tries += 1
    if tries == stopAt { adderReady = false }
    return tries >= appears ? !trouble : nil
}, step: .milliseconds(2), settle: .milliseconds(5))
adder.add(on: nil); wait()
precondition(toggles == 1 && overviewOpen && tries == 0, "When off, only open Mission Control")
overviewOpen = false; toggles = 0; adderReady = true
adder.add(on: nil); adder.add(on: nil); wait()
precondition(toggles == 2 && !overviewOpen && tries == 3, "Open, wait for the button, press once, close. Ignore a double click")
toggles = 0; tries = 0; appears = Int.max
adder.add(on: nil); wait()
precondition(toggles == 1 && overviewOpen && tries == 40, "Leave it open for the user if the button isn’t found")
overviewOpen = false; toggles = 0; tries = 0; stopAt = 2
adder.add(on: nil); wait()
precondition(tries == 2 && toggles == 1, "Turning it off stops the attempt")
overviewOpen = false; toggles = 0; tries = 0; stopAt = Int.max; adderReady = true; appears = 2; trouble = true
adder.add(on: nil); wait()
precondition(tries == 2 && toggles == 1 && overviewOpen, "Never press twice, even if macOS reports a problem")
print("PASS: plus opens Mission Control when off, adds one desktop when on, never presses twice, and gives up safely")
print("Permission name on this Mac: \(ClickSwitching.accessName())")

let placementFile = directory.appendingPathComponent("positions.json")
let store = PlacementStore(file: placementFile)
let beforePlacement = try Data(contentsOf: file)
let center = StripPosition(x: 0.5, y: 0.5)
let topRight = StripPosition(x: 1, y: 1)
try store.save(center, for: "MAIN")
try store.save(topRight, for: "SECOND")
let both = try store.load()
precondition(both == ["MAIN": center, "SECOND": topRight])
try store.save(nil, for: "MAIN")
let remaining = try store.load()
let afterPlacement = try Data(contentsOf: file)
precondition(remaining == ["SECOND": topRight] && beforePlacement == afterPlacement)
print("PASS: separate placement storage, two screens and per-screen reset")
