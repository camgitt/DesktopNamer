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

var attempts = [UUID]()
let tab = DesktopTab(displayID: "MAIN", target: b)
precondition(tab.request(in: activeA) { attempts.append($0); return true })
precondition(tab.request(in: activeB) { attempts.append($0); return true })
precondition(!tab.request(in: dual) { attempts.append($0); return true })
precondition(!tab.request(in: []) { attempts.append($0); return true })
precondition(!tab.request(in: activeA) { _ in false })
precondition(attempts == [b] && activeA[0].current?.key == a)
precondition(DesktopTab.shortcut(from: 1, to: 2) == "⌃→")
precondition(DesktopTab.shortcut(from: 5, to: 1) == "⌃← ×4")
print("PASS: tab targets exact UUID on same display, deleted and current targets ignored, shortcut hints")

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
