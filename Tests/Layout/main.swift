import SwiftUI

// No windows are ordered on screen, no pixels are captured and no settings
// file is opened. Use real AppKit/SwiftUI sizing with synthetic snapshots.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let widths: [CGFloat] = [320, 768, 1024, 1352, 1920]
let keys = (0..<5).map { _ in UUID() }
let names = ["Design", "Writing", String(repeating: "W", count: 48),
             "A very long fourth desktop name for testing", "Notes • 📖"]
var stored = Settings()
for (index, key) in keys.enumerated() { stored.set(names[index], for: key) }
func snapshot(_ count: Int, _ index: Int) -> Display {
    Display(id: "TEST", spaces: (0..<count).map {
        Space(key: keys[$0], position: $0 + 1, isDesktop: true, active: $0 == index)
    })
}
@MainActor
func verify(_ count: Int, _ width: CGFloat) {
    let bounds = CGRect(x: 0, y: 0, width: width, height: 840)
    var clicks = 0
    var requested: [UUID] = []
    var drops: [StripPosition?] = []
    let panel = StripPanel(onDrop: { drops.append($0) }, visit: { requested.append($0); return false },
                           rename: { _ in clicks += 1 })
    let original = snapshot(count, 0)
    let spec = StripLayout(display: original, settings: stored, frame: bounds)
    panel.update(display: original, frame: bounds, settings: stored, present: false)
    let host = panel.labelView!
    let ink = host.inkImage()!
    let channels = ink.dataProvider!.data! as Data
    let density = CGFloat(ink.width) / host.bounds.width
    for tab in host.tabs {
        // Check each digit and name independently, including wrapped rows.
        let rect = tab.frame
        for span in [(5.0, 21.0), (26.0, rect.width - 9)] {
            var visible = 0
            for y in Int(rect.minY * density)..<Int(rect.maxY * density) {
                for x in Int((rect.minX + span.0) * density)..<Int((rect.minX + span.1) * density) {
                    if channels[y * ink.bytesPerRow + 4 * x + 3] > 90 { visible += 1 }
                }
            }
            precondition(visible > 3)
        }
    }
    var adds = 0
    panel.add = { adds += 1 }
    precondition(host.bounds.contains(host.plus.frame) && host.tabs.allSatisfy { !$0.frame.intersects(host.plus.frame) })
    precondition(host.plus.image != nil && host.plus.superview === host)
    host.plus.performClick(nil)
    precondition(adds == 1 && clicks == 0 && requested.isEmpty)
    let frame = panel.window.frame
    let control = panel.control
    precondition(!control.isVisible && !panel.window.isVisible)
    precondition(!panel.window.ignoresMouseEvents && !control.ignoresMouseEvents)
    precondition(bounds.contains(frame) && bounds.contains(control.frame))
    precondition(!frame.intersects(control.frame))
    precondition(frame.height >= 32 && frame.width > 45)
    if width == 1352 {
        print("Simulated \(count) desktops: AppKit strip \(frame.width) × \(frame.height) pt, \(spec.columns) columns")
        precondition(spec.columns == count && frame.height == 32)
    }
    if #available(macOS 26, *) {
        for window in [control, panel.window] {
            precondition(!window.isOpaque && window.backgroundColor.alphaComponent == 0)
            let glass = window.contentView as! NSGlassEffectView
            precondition(glass.style == .clear && glass.tintColor == nil)
        }
        precondition((panel.window.contentView as? NSGlassEffectView)?.contentView === host)
        precondition(!host.isHidden && host.alphaValue == 1 && host.bounds.size == frame.size)
    }
    for i in 0..<count {
        let current = snapshot(count, i)
        panel.update(display: current, frame: bounds, settings: stored, present: false)
        let strip = panel.labelView!
        precondition(panel.window.frame == frame && (strip === host) == (i == 0))
        // Strips waiting on other desktops mirror the observed selection.
        precondition(panel.strips.count == i + 1)
        precondition(panel.strips.values.allSatisfy { $0.selection.position == i + 1 && $0.window.frame == frame })
        precondition(Set(panel.strips.values.map { ObjectIdentifier($0.window) }).count == i + 1)
        requested.removeAll()
        for tab in strip.tabs {
            let center = CGPoint(x: tab.frame.midX, y: tab.frame.midY)
            precondition(strip.hitTest(strip.convert(center, to: strip.superview)) === tab)
            precondition(tab.sendAction(tab.action, to: tab.target))
        }
        precondition(requested == keys.prefix(count).filter { $0 != keys[i] })
        precondition(strip.selection.position == i + 1 && strip.selection.pending == nil)
        precondition(panel.pencils.visited == Set(keys.prefix(i + 1)))
        precondition(!panel.control.collectionBehavior.contains(.canJoinAllSpaces))
        precondition(!panel.window.collectionBehavior.contains(.canJoinAllSpaces))
        precondition(panel.control.canBecomeKey && panel.control.canBecomeMain)
        precondition(!panel.control.isVisible)
        if count > 1 { precondition(strip.selection.hint != nil) }
        precondition(current.current?.label(stored) == names[i])
        panel.button.sendAction(panel.button.action, to: panel.button.target)
        precondition(clicks == 2 * (i + 1))
        let renamed = stored.renaming(keys[i], to: "Changed", current: current.current)!
        for j in 0..<5 {
            precondition(renamed.names[keys[j].uuidString] == (i == j ? "Changed" : names[j]))
        }
        if count > 1 {
            let later = snapshot(count, (i + 1) % count)
            precondition(stored.renaming(keys[i], to: "Stale", current: later.current) == nil)
        }
    }
    panel.update(display: original, frame: bounds, settings: stored, present: false)
    precondition(panel.control === control && panel.labelView === host, "Reuse a visited desktop’s windows")
    let defaultControl = control.frame
    precondition(defaultControl.size == CGSize(width: 20, height: 20))
    let idle = panel.window.alphaValue
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    precondition(abs(idle - (reduced ? 1 : 0.55)) < 0.01)
    panel.button.hover?(true)
    precondition(control.frame == defaultControl && panel.window.alphaValue > 0.95)
    panel.button.hover?(false)
    precondition(abs(panel.window.alphaValue - idle) < 0.01)
    if width == 1352 && count == 2 {
        // Call the app's own hidden grip directly. No events are posted.
        func findGrip(_ view: NSView) -> GripView? {
            if let grip = view as? GripView { return grip }
            for child in view.subviews { if let match = findGrip(child) { return match } }
            return nil
        }
        panel.window.contentView?.layoutSubtreeIfNeeded()
        guard let nativeGrip = findGrip(host) else { fatalError("Missing drag handle") }
        let center = nativeGrip.convert(NSPoint(x: 8, y: 12), to: nil)
        func event(_ type: NSEvent.EventType, x: CGFloat = 0, y: CGFloat = 0, count: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: center.x+x, y: center.y+y),
                modifierFlags: [], timestamp: 0, windowNumber: panel.window.windowNumber, context: nil,
                eventNumber: 0, clickCount: count, pressure: 0)!
        }
        nativeGrip.mouseDown(with: event(.leftMouseDown))
        nativeGrip.mouseDragged(with: event(.leftMouseDragged, x: -42, y: 96))
        nativeGrip.mouseUp(with: event(.leftMouseUp))
        precondition(panel.window.frame == frame.offsetBy(dx: -42, dy: 96))
        precondition(control.frame == defaultControl.offsetBy(dx: -42, dy: 96))
        nativeGrip.mouseDown(with: event(.leftMouseDown, count: 2))
        precondition(panel.window.frame == frame && control.frame == defaultControl)
        drops.removeAll()
        print("PASS: hidden native grip drag and double-click reset")
    }
    let grip = host.selection.grip!
    requested.removeAll()
    for dx in [-2000, 2000] {
        for dy in [-2000, 2000] {
            grip(.begin)
            grip(.move(CGFloat(dx), CGFloat(dy)))
            grip(.end)
            let group = control.frame.union(panel.window.frame)
            precondition(bounds.contains(group))
            precondition(!control.frame.intersects(panel.window.frame))
            precondition(abs((dx < 0 ? group.minX : width - group.maxX) - 8) < 1)
            precondition(abs((dy < 0 ? group.minY : bounds.height - group.maxY) - 8) < 1)
        }
    }
    precondition(drops.count == 4 && requested.isEmpty && clicks == 2 * count)
    let retained = panel.window.frame
    panel.update(display: original, frame: bounds, settings: stored, present: false)
    precondition(panel.window.frame == retained)
    let restored = spec.placement(for: frame.size, at: drops.last!)
    precondition(restored.strip == retained && restored.button == control.frame)
    precondition(panel.strips.values.allSatisfy { $0.window.frame == retained }, "Waiting strips follow a drag")
    precondition(panel.pencils.all.allSatisfy { $0.frame == control.frame })
    grip(.reset)
    precondition(drops.count == 5 && drops.last! == nil)
    precondition(panel.window.frame == frame && control.frame == defaultControl)
    precondition(!control.isVisible && !panel.window.isVisible)
}
for count in 1...5 {
    for width in widths { verify(count, width) }
}
let route = PencilSet()
let rect = NSRect(origin: CGPoint(x: 150, y: 160), size: StripLayout.buttonSize)
route.display(snapshot(2, 0), frame: rect, present: false)
let firstPencil = route.current!
route.display(snapshot(2, 1), frame: rect, present: false)
precondition(route.current !== firstPencil && !firstPencil.isVisible && route.current?.isVisible == false)
route.display(snapshot(1, 0), frame: rect, present: false)
precondition(route.visited == Set([keys[0]]) && route.current === firstPencil)
route.hide()
precondition(route.visited.isEmpty && route.current == nil)
print("PASS: one pencil per desktop, reused on return and removed with its desktop")

// Use the app's real menu, without showing it. The first version with click
// switching had a checkmark here that couldn't be turned off.
@MainActor
func verifyMenu() {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    var access = false, asked = 0, explained = 0, answer = false, opened = 0
    let clicks = ClickSwitching(file: folder.appendingPathComponent("options.json"), permitted: { access },
                                explain: { explained += 1; return answer }, request: { asked += 1 })
    let controller = Controller(file: folder.appendingPathComponent("names.json"), read: { [] }, clicks: clicks,
                                press: { _ in fatalError("Menus never press keys") },
                                adder: DesktopAdder(ready: { clicks.isReady }, toggle: { opened += 1 }, isOpen: { false },
                                                    press: { _ in fatalError("Off here, so never pressed") }))
    let title = "Let Clicks Switch and Add Desktops", allow = "Allow Access in System Settings…"
    func state() -> NSControl.StateValue {
        let item = controller.makeMenu().item(withTitle: title)!
        precondition(item.action != nil && item.target === controller, "The switch always works")
        return item.state
    }
    func pick(_ name: String) {
        let menu = controller.makeMenu()
        menu.performActionForItem(at: menu.indexOfItem(withTitle: name))
    }
    precondition(state() == .off && controller.makeMenu().item(withTitle: allow) == nil && asked == 0)
    pick("New Desktop")
    precondition(opened == 1 && asked == 0 && explained == 0, "New Desktop never forces a permission")
    let options = controller.makeOptions(for: "Design")
    precondition(options.items.filter { !$0.isSeparatorItem }.map(\.title)
        == ["Rename “Design”…", "Edit All Names…", "New Desktop", title, "Hide Strip"])
    precondition(options.items.allSatisfy { $0.isSeparatorItem || ($0.action != nil && $0.target === controller) })
    pick(title)
    precondition(state() == .off && explained == 1 && asked == 0, "Not Now")
    answer = true
    pick(title)
    precondition(state() == .mixed && asked == 1, "On, but waiting for macOS")
    pick(allow)
    precondition(asked == 2 && state() == .mixed)
    access = true
    precondition(state() == .on && controller.makeMenu().item(withTitle: allow) == nil)
    pick(title)
    precondition(state() == .off && !clicks.isReady && access, "Off without changing the macOS permission")
    pick(title)
    precondition(state() == .on && explained == 2 && asked == 2)
    precondition(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("names.json").path))
    print("PASS: menu switch is off at first, asks only after Continue, and turns on and off with access already granted")
    print("PASS: options for the current desktop, and New Desktop works without access")
}
verifyMenu()
@MainActor
func verifyOptions() {
    var shown: [NSRect] = [], renames = 0
    let panel = StripPanel(visit: { _ in fatalError("Not a switch") }, rename: { _ in renames += 1 })
    panel.options = { _, tab in shown.append(tab) }
    panel.update(display: snapshot(3, 1), frame: CGRect(x: 0, y: 0, width: 1352, height: 840), settings: stored, present: false)
    let view = panel.labelView!
    view.tabs[1].performClick(nil)
    precondition(shown == [view.tabs[1].frame] && renames == 0, "The current name opens its options")
    panel.button.performClick(nil)
    precondition(renames == 1 && shown.count == 1, "The pencil still renames directly")
    panel.hide()
    print("PASS: current name opens options, pencil renames")
}
verifyOptions()
let testSelection = StripSelection()
let two = snapshot(2, 0)
let pair = StripLayout(display: two, settings: stored, frame: .zero).items
var focusCount = 0
testSelection.visit = { _ in focusCount += 1; return true }
testSelection.observe(position: 1, key: keys[0])
testSelection.choose(pair[1])
testSelection.choose(pair[1])
precondition(focusCount == 1 && testSelection.position == 1 && testSelection.pending == keys[1])
testSelection.observe(position: 2, key: keys[1])
precondition(testSelection.pending == nil && testSelection.hint == nil)
testSelection.choose(pair[0])
RunLoop.main.run(until: Date().addingTimeInterval(1.75))
precondition(testSelection.hint == keys[0] && testSelection.position == 2 && testSelection.pending == nil)
print("PASS: simulated switch success, duplicate suppression and timeout without moving highlight")
let live = SpaceReader.read()
print("PASS: 25 hidden layouts, 75 simulated selections and button actions, 100 corner drags, saved positions, resets, hover opacity, 20 pt pencil")
print("Live snapshot only: \(live.map { $0.spaces.count }) Spaces by display")

// Render the selection shape alone on empty transparent pixels. This uses
// no screen or window content and tests only the app's own overlay.
@MainActor
func verifySelection(_ width: Int, _ scale: Int, _ scheme: ColorScheme, _ pointer: CGPoint?) {
    let shape = GlassSelection(pointer: pointer)
        .frame(width: CGFloat(width), height: 24)
        .coordinateSpace(name: "strip")
        .environment(\.colorScheme, scheme)
    let renderer = ImageRenderer(content: shape)
    renderer.scale = CGFloat(scale)
    let image = renderer.cgImage!
    let bitmap = NSBitmapImageRep(cgImage: image)
    precondition(bitmap.hasAlpha && bitmap.pixelsWide == width * scale)
    let center = bitmap.colorAt(x: width * scale / 2, y: 12 * scale)!.alphaComponent
    if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
        precondition(center > 0.9)
    } else {
        precondition(center > 0 && center < 0.2)
    }
    precondition(bitmap.colorAt(x: 0, y: 0)!.alphaComponent == 0)
}
for width in [72, 122, 240] {
    for scale in 1...2 {
        for scheme in [ColorScheme.light, .dark] {
            verifySelection(width, scale, scheme, nil)
            verifySelection(width, scale, scheme, CGPoint(x: 46, y: 7))
        }
    }
}
print("PASS: clear glass panels and 24 synthetic selection opacity tests at 1x and 2x")

// Render the selection material alone. At every occupied column the surface
// must be a single connected vertical interval. The silver stays bright under dark lettering.
func verifyPool(_ pool: Pool, _ scale: CGFloat, _ time: Double) {
    let tile = MirrorPool.draw(pool, scale: scale, light: CGPoint(x: 82, y: 14), time: time)!
    let image = tile.image
    let data = image.dataProvider!.data! as Data
    var previous: ClosedRange<Int>?
    var opaque = false
    for x in 0..<image.width {
        var first = image.height, last = -1, count = 0
        for y in 0..<image.height {
            let offset = y * image.bytesPerRow + x * 4
            let a = data[offset + 3]
            if a == 0 { continue }
            first = min(first, y)
            last = y
            count += 1
            opaque = opaque || a > 240
            precondition(data[offset] <= a && data[offset+1] <= a && data[offset+2] <= a)
            let px = tile.rect.width * (CGFloat(x) + 0.5) / CGFloat(image.width)
            let py = tile.rect.minY + tile.rect.height * (CGFloat(y) + 0.5) / CGFloat(image.height)
            if abs((py - 16).remainder(dividingBy: 28)) < 5, min(px, tile.rect.width - px) >= 9 {
                precondition(Int(data[offset+1]) >= Int(a) / 2, "Low contrast behind lettering")
            }
        }
        precondition(count > 0 && last - first + 1 == count, "Disconnected column")
        let span = first...last
        precondition(previous?.overlaps(span) ?? true, "Disconnected surface")
        previous = span
    }
    precondition(opaque)
}

func verifyPour(_ a: CGRect, _ b: CGRect, _ size: CGSize) {
    let start = Pool(a), finish = Pool(b)
    let motion = Pour(from: start, to: b, in: size, start: 0)
    precondition(motion.sample(at: -1) == start && motion.sample(at: Pour.duration) == finish)
    let sample = motion.sample(at: 0.125)
    if abs(a.midX - b.midX) > 50 { precondition(sample.strain > 0.25) }
    let reversal = Pour(from: sample, to: a, in: size, start: 0.125)
    precondition(reversal.sample(at: 0.125) == sample && reversal.sample(at: 1.1) == start)
    for i in 0...240 {
        for p in [motion, reversal] {
            let pool = p.sample(at: p.start + Double(i) / 240)
            precondition(pool.left >= 18 && pool.right <= size.width && pool.width >= 38)
            precondition(pool.y >= 16 && pool.y <= size.height - 16)
            precondition(pool.flow.isFinite && pool.slosh.isFinite)
            precondition(abs(pool.surface.reduce(0,+)) < 1e-7)
            precondition(pool.velocity.allSatisfy(\.isFinite))
        }
    }
    for (i, t) in [0.0, 0.075, 0.125, 0.17, 0.24, 0.38, 0.58, 0.84].enumerated() {
        verifyPool(motion.sample(at: t), i.isMultiple(of: 2) ? 1 : 2, 9_300.0 + t)
        verifyPool(reversal.sample(at: t + 0.125), i.isMultiple(of: 2) ? 2 : 1, 456_000.0 + t)
    }
}
let firstTab = CGRect(x: 21, y: 4, width: 90, height: 24)
for tab in [CGRect(x: 115, y: 4, width: 122, height: 24),
            CGRect(x: 612, y: 4, width: 201, height: 24),
            CGRect(x: 21, y: 32, width: 100, height: 24)] {
    let size = CGSize(width: tab.maxX + 4, height: tab.maxY + 4)
    verifyPour(firstTab, tab, size)
    verifyPour(tab, firstTab, size)
}
print("PASS: six synthetic moves and six reversals, 96 connected surfaces with contrast checks")

// The selection must never look hollow. Test a sustained visible fill and
// evolving normals and buoyancy even when the target never changes.
for rect in [firstTab, CGRect(x: 115, y: 4, width: 122, height: 24)] {
    var previous: Data?
    var minY = Double.infinity, maxY = 0.0
    var darkest: UInt8 = 255, brightest: UInt8 = 0
    for tick in 0..<90 {
        let time = Double(tick) / 15 + 432_100
        let tile = MirrorPool.draw(Pool(rect), scale: 2, light: nil, time: time)!
        let bytes = tile.image.dataProvider!.data! as Data
        let stride = tile.image.bytesPerRow
        precondition(previous != bytes)
        previous = bytes
        var mass = 0, sumY = 0
        for y in 0..<tile.image.height {
            for x in 0..<tile.image.width {
                let k = y * stride + x * 4
                let alpha = Int(bytes[k+3])
                mass += alpha
                sumY += y * alpha
                if x >= 20 && x < tile.image.width - 20 && (22..<42).contains(y) {
                    precondition(alpha == 255 && bytes[k+1] >= 134)
                    darkest = min(darkest, bytes[k+1])
                    brightest = max(brightest, bytes[k+1])
                }
            }
        }
        let center = Double(sumY) / Double(mass)
        minY = min(minY, center)
        maxY = max(maxY, center)
    }
    precondition(maxY - minY > 1 && maxY - minY < 8)
    precondition(brightest - darkest > 65)
}
print("PASS: 180 idle samples, fully filled centers, travelling light and vertical float")

// Compare identical-width transfers under identical lights. Find the
// physical center of the stretched neck from its rendered alpha.
func bow(_ pool: Pool, time: Double) -> Double {
    let image = MirrorPool.draw(pool, scale: 2, light: nil, time: time)!.image
    let bytes = image.dataProvider!.data! as Data
    var lo = 0.0, hi = 1.0
    for _ in 0..<12 {
        let t = (lo + hi) / 2
        if t + 0.15 * pool.flow * sin(t * .pi) < 0.5 { lo = t } else { hi = t }
    }
    let col = Int((lo + hi) * Double(image.width) * 0.5)
    var sum = 0.0, weight = 0.0
    for row in 0..<image.height {
        let a = Double(bytes[row * image.bytesPerRow + 4 * col + 3])
        weight += a
        sum += a * ((Double(row) + 0.5) * 32 / Double(image.height) - 16)
    }
    return sum / weight
}
let east = firstTab.offsetBy(dx: 94, dy: 0)
let testSize = CGSize(width: 210, height: 32)
let forward = Pour(from: Pool(firstTab), to: east, in: testSize, start: 0)
let backward = Pour(from: Pool(east), to: firstTab, in: testSize, start: 0)
let outgoing = forward.sample(at: 0.17), incoming = backward.sample(at: 0.17)
for tick in 0..<20 {
    let a = bow(outgoing, time: Double(tick)/4)
    let b = bow(incoming, time: Double(tick)/4)
    precondition(a > 1 && b < -1 && a - b > 6, "Swishes insufficiently distinct: \(a), \(b)")
}
let turn = Pour(from: outgoing, to: firstTab, in: testSize, start: 0)
precondition(turn.sample(at: 0) == outgoing && turn.sample(at: 0.03).curl > 0)
precondition(turn.sample(at: 0.22).curl < 0 && turn.sample(at: 1) == Pool(firstTab))
print("PASS: right dips, left lifts across 20 phases, reversal retains curl before changing direction")

func pixelDiff(_ a: CGImage, _ b: CGImage) -> Int {
    let a = a.dataProvider!.data! as Data
    let b = b.dataProvider!.data! as Data
    return zip(a,b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
}
let cacheKey = SilverLoop.Key(width: 90, scale: 2)
let loop = SilverLoop.build(cacheKey)!
precondition(loop.key.count == 150)
precondition(loop.atlas.bytesPerRow * loop.atlas.height <= 10 * 1024 * 1024)
for width in 77...256 {
    let key = SilverLoop.Key(width: CGFloat(width), scale: 2)
    precondition(key.count == min(150, 10 * 1024 * 1024 / (width * 2 * 64 * 4)))
    precondition((key.count + 2) / 3 * 3 * key.pitch * 65 * 4 <= 10_752 * 1024)
}
// Compare each packed region with its independently rendered reference.
// Compare actual bytes, including all four premultiplied channels.
let packed = loop.atlas.dataProvider!.data! as Data
func bytes(_ index: Int) -> Data {
    let region = loop.region(index)
    let x = Int((region.minX * CGFloat(loop.atlas.width)).rounded()) * 4
    let y = Int((region.minY * CGFloat(loop.atlas.height)).rounded())
    let pixels = Int((region.width * CGFloat(loop.atlas.width)).rounded())
    precondition(pixels == 180)
    var tile = Data()
    for j in 0..<64 {
        let pos = (y + j) * loop.atlas.bytesPerRow + x
        tile.append(packed[pos..<(pos + pixels * 4)])
        precondition(packed[pos + pixels * 4 + 3] == 0)
    }
    return tile
}
for tick in [0, 1, 2, 3, 57, 111, 149] {
    let t = Double(tick) * MirrorPool.period / Double(cacheKey.count)
    let sample = MirrorPool.draw(Pool(firstTab), scale: 2, light: nil, time: t, supersample: true)!
    precondition(bytes(tick) == sample.image.dataProvider!.data! as Data)
}
let period = MirrorPool.draw(Pool(firstTab), scale: 2, light: nil, time: MirrorPool.period, supersample: true)!
precondition(bytes(0) == period.image.dataProvider!.data! as Data)
func delta(_ a: Data, _ b: Data) -> Int {
    zip(a,b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
}
let jump = delta(bytes(149), bytes(0))
let following = delta(bytes(0), bytes(1))
precondition(jump > 0 && jump < following * 2)
let playback = PlaybackView(frame: NSRect(x: 0, y: 0, width: 210, height: 32))
let ink = ImageRenderer(content: Text("1    Design").foregroundStyle(.black)).cgImage!
playback.setInk(ink, scale: 2)
playback.play(loop, at: firstTab)
let animation = playback.silver.animation(forKey: "flow") as! CAKeyframeAnimation
precondition(animation.keyPath == "contentsRect" && animation.duration == MirrorPool.period)
precondition(animation.values?.count == cacheKey.count && playback.lettering.contents != nil)
precondition(playback.hitTest(CGPoint(x: 45, y: 16)) == nil)
let liveTile = MirrorPool.draw(outgoing, scale: 2, light: nil, time: 0.17)!
playback.show(liveTile)
precondition(playback.lettering.mask?.contents != nil && playback.silver.animationKeys()?.isEmpty != false)
playback.play(loop, at: east)
precondition(playback.silver.frame.midX == east.midX && playback.lettering.mask == nil)
playback.stop()
precondition(playback.silver.animationKeys()?.isEmpty != false && playback.silver.contents == nil)
print("PASS: atlas bytes, cache budget, loop seam, playback, click-through and cleanup")

let strike = Wake(CGPoint(x: 61, y: 12), at: 0, previous: nil, pressed: true)
precondition(strike.displacement(61, at: 0) < -1 && strike.displacement(77, at: 0) > 0)
precondition(strike.displacement(61, at: 0.16) > 0 && strike.envelope(at: 0.46) == 0)
let trail = Wake(CGPoint(x: 81, y: 12), at: 0.016, previous: strike)
precondition(trail.speed > 0 && trail.displacement(79, at: 0.02) < trail.displacement(83, at: 0.02))
let still = MirrorPool.draw(Pool(firstTab), scale: 2, light: nil, time: 0.48)!
let faded = MirrorPool.draw(Pool(firstTab), scale: 2, light: trail.point, time: 0.48, wake: trail)!
precondition(pixelDiff(still.image, faded.image) == 0)
for motion in [forward, backward, turn] {
    let final = motion.sample(at: Pour.duration)
    let almost = motion.sample(at: Pour.duration - 0.001)
    precondition(abs(almost.left - final.left) + abs(almost.right - final.right) < 0.001)
    precondition(almost.surface.map(abs).max()! < 0.001)
}
print("PASS: local indentation, directional wake, rebound, exact release and soft landing")

// Feed a synthetic visibility signal to an unordered test panel. The app
// sees neither a real desktop change nor a posted mouse event.
@MainActor
func checkLifecycle() {
    let ws = NSWorkspace.shared
    guard !ws.accessibilityDisplayShouldReduceMotion, !ws.accessibilityDisplayShouldReduceTransparency,
          !ws.accessibilityDisplayShouldIncreaseContrast else {
        print("Skipping animated lifecycle for current accessibility preferences")
        return
    }
    let panel = StripPanel(visit: { _ in false }, rename: { _ in })
    let screen = CGRect(x: 0, y: 0, width: 1352, height: 700)
    panel.update(display: snapshot(3, 0), frame: screen, settings: stored, present: false)
    func waitForIdle() {
        let host = panel.labelView!
        let end = Date().addingTimeInterval(10)
        while host.renderingLive && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            // An unordered window receives no display-link callbacks.
            host.render(CACurrentMediaTime())
        }
        precondition(!host.renderingLive && !panel.window.isVisible)
        precondition(host.playback.silver.animation(forKey: "flow") != nil)
        precondition(host.playback.lettering.contents != nil)
        precondition(host.playback.silver.frame.midX == host.tabs[host.selection.position! - 1].frame.midX)
    }
    let host = panel.labelView!
    host.selection.exposed = true
    waitForIdle()
    host.disturb(CGPoint(x: host.tabs[0].frame.midX, y: 12))
    precondition(host.renderingLive && host.playback.lettering.mask != nil)
    waitForIdle()
    for position in [1, 2, 0, 1] {
        panel.labelView!.selection.exposed = false
        panel.update(display: snapshot(3, position), frame: screen, settings: stored, present: false)
        panel.labelView!.selection.exposed = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        precondition(panel.labelView!.renderingLive)
        // The others hold one small still and schedule nothing.
        for strip in panel.strips.values where strip !== panel.current {
            precondition(!strip.view!.renderingLive && strip.view!.playback.silver.animationKeys()?.isEmpty != false)
        }
    }
    waitForIdle()
    let last = panel.labelView!
    let resting = last.playback.silver.frame
    last.selection.exposed = false
    precondition(!last.renderingLive && last.playback.silver.animationKeys()?.isEmpty != false)
    precondition(last.playback.silver.contents != nil && last.playback.lettering.contents != nil, "The highlight must not blink out")
    precondition(last.playback.silver.frame == resting)
    let image = last.playback.silver.contents as! CGImage
    precondition(image.bytesPerRow * image.height < 128 * 1024, "Release the packed loop while hidden")
    print("PASS: synthetic exposure, pointer, four rapid changes, return to idle, one small still while hidden")
}
checkLifecycle()

// Substitute recorders for BOTH real orderFront calls. No test panel or
// pencil can appear. Feed independent visibility for those two windows.
@MainActor
func checkStripRecovery() {
    let desktop = CGRect(x: 0, y: 0, width: 1352, height: 840)
    var orders = [ObjectIdentifier]()
    var stripVisible = true, pencilVisible = true
    var saves = 0, edits = 0, visits = 0
    let panel = StripPanel(position: StripPosition(x: 0.81, y: 0.32),
        onDrop: { _ in saves += 1 }, order: { window in
            precondition(!window.isVisible)
            orders.append(ObjectIdentifier(window))
        }, showing: { $0 is DesktopPencil ? pencilVisible : stripVisible },
        visit: { _ in visits += 1; return false }, rename: { _ in edits += 1 })
    func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.62)) }
    func switchTo(_ index: Int) {
        panel.update(display: snapshot(5, index), frame: desktop, settings: stored)
        precondition(panel.labelView?.selection.position == index + 1)
        precondition(!panel.window.isVisible && !panel.control.isVisible)
    }
    func verifyPanel() {
        precondition(panel.window.styleMask.contains(.nonactivatingPanel))
        precondition(!panel.window.collectionBehavior.contains(.canJoinAllSpaces))
        precondition(panel.window.collectionBehavior.contains(.stationary) && panel.window.animationBehavior == .none)
        precondition(!panel.window.hidesOnDeactivate && panel.window.level == .floating)
        precondition(panel.labelView?.window === panel.window)
    }
    switchTo(0)
    verifyPanel()
    let original = panel.window
    let host = panel.labelView!
    let placement = original.frame
    let first = panel.control
    precondition(orders == [ObjectIdentifier(first), ObjectIdentifier(original)])
    switchTo(0)
    precondition(orders.count == 2, "No new orders for unchanged snapshots")
    var owners = [0: ObjectIdentifier(original)]
    for index in [1, 2, 3, 4, 3, 2, 1, 0] {
        orders.removeAll()
        switchTo(index)
        verifyPanel()
        let id = ObjectIdentifier(panel.window)
        precondition(owners[index] ?? id == id, "A desktop keeps its own strip")
        owners[index] = id
        precondition(orders == [ObjectIdentifier(panel.control), id])
    }
    precondition(Set(owners.values).count == 5)
    wait()
    precondition(orders.count == 2 && panel.window === original && panel.labelView === host && panel.control === first)
    stripVisible = false
    switchTo(1)
    switchTo(2)
    let current = panel.control
    let missing = panel.window
    let view = panel.labelView!
    let visited = panel.pencils.visited
    orders.removeAll()
    wait()
    verifyPanel()
    let recovered = panel.window
    precondition(recovered !== missing && orders == [ObjectIdentifier(recovered)])
    precondition(missing.contentView == nil && !missing.isVisible && original.contentView != nil)
    precondition(recovered.frame == placement && panel.labelView === view)
    precondition(panel.control === current && panel.pencils.visited == visited)
    // No ongoing retry. A later duplicate notification can trigger one
    // check. When both are covered it should leave both windows alone.
    pencilVisible = false
    panel.checkAfterTransition()
    wait()
    precondition(orders.count == 1 && panel.window === recovered)
    pencilVisible = true
    first.button.onRestore?(first.button)
    precondition(panel.window === recovered, "Ignore a stale pencil")
    let rightClick = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
        timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
    panel.button.rightMouseDown(with: rightClick)
    verifyPanel()
    precondition(panel.window !== recovered && orders.count == 2)
    precondition(panel.window.frame == placement && panel.control === current && panel.labelView === view)
    precondition(saves == 0 && edits == 0 && visits == 0)
    panel.button.sendAction(panel.button.action, to: panel.button.target)
    precondition(edits == 1)
    panel.checkAfterTransition()
    panel.hide()
    wait()
    precondition(orders.count == 2 && panel.pencils.current == nil && !panel.window.isVisible)
    print("PASS: simulated strip presentation across five desktops, one repair on rapid changes, no recovery while hidden, pencil rescue, frame and controls preserved")
}
checkStripRecovery()

// Feed the actual strip clock rather than sampling the numerical model
// alone. All order calls below go to a no-op. No panels are ever shown.
@MainActor
func verifyInterruptedFlow() {
    let ws = NSWorkspace.shared
    guard !ws.accessibilityDisplayShouldReduceMotion, !ws.accessibilityDisplayShouldReduceTransparency,
          !ws.accessibilityDisplayShouldIncreaseContrast else {
        print("Skipping animated transfer checks for current accessibility preferences")
        return
    }
    let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
    func makePanel() -> StripPanel {
        StripPanel(order: { precondition(!$0.isVisible) }, showing: { _ in false },
                   visit: { _ in false }, rename: { _ in })
    }
    func path(hide: Bool = false, delay: Double = 0, move: Bool = false, reverse: Bool = false) -> [CGRect] {
        let panel = makePanel()
        let start = reverse ? 1 : 0, finish = 1 - start
        panel.update(display: snapshot(4, start), frame: frame, settings: stored, present: false)
        let old = panel.labelView!
        old.selection.exposed = true
        let origin = old.tabs[start].frame
        let destination = old.tabs[finish].frame
        old.selection.exposed = false
        panel.update(display: snapshot(4, finish), frame: move ? frame.offsetBy(dx: 0, dy: 10) : frame, settings: stored, present: false)
        let host = panel.labelView!
        precondition(host !== old && host.playback.silver.frame.midX == origin.midX)
        host.selection.exposed = true
        if hide {
            host.selection.exposed = false
            precondition(host.playback.silver.contents != nil && host.playback.silver.frame.midX == origin.midX)
            host.selection.exposed = true
        }
        let t = 100.0 + delay
        var samples: [CGRect] = []
        for i in 0...60 {
            host.render(t + Double(i) / 60)
            samples.append(host.playback.silver.frame)
        }
        let neck = samples[9]
        precondition(samples[0].midX == origin.midX && samples[60].midX == destination.midX)
        precondition(neck.midX > min(origin.midX, destination.midX) && neck.midX < max(origin.midX, destination.midX))
        precondition(neck.width > max(origin.width, destination.width) + 20)
        precondition(Set(samples.prefix(24).map { Int($0.midX.rounded()) }).count >= 18)
        panel.hide()
        return samples
    }
    for reverse in [false, true] {
        let control = path(reverse: reverse)
        precondition(path(hide: true, reverse: reverse) == control)
        precondition(path(delay: 2, reverse: reverse) == control)
        precondition(path(move: true, reverse: reverse) == control)
    }

    let panel = makePanel()
    panel.update(display: snapshot(4, 0), frame: frame, settings: stored)
    panel.labelView!.selection.exposed = true
    panel.update(display: snapshot(4, 1), frame: frame, settings: stored)
    let host = panel.labelView!
    host.selection.exposed = true
    for i in 0...8 { host.render(200 + Double(i) / 60) }
    let moving = host.playback.silver.frame
    let oldWindow = panel.window
    panel.button.onRestore?(panel.button)
    precondition(panel.window !== oldWindow && panel.labelView === host)
    precondition(!host.renderingLive && host.playback.silver.contents != nil && host.playback.silver.frame == moving)
    host.selection.exposed = true
    host.render(205)
    precondition(host.playback.silver.frame == moving, "Panel recovery must preserve the exact displayed shape")
    host.render(208)
    let advanced = host.playback.silver.frame
    precondition(advanced.midX > moving.midX && advanced.midX - moving.midX < 20)
    // Return before that flow finished. The first desktop’s strip was
    // waiting with the second tab lit and flows home from there.
    host.selection.exposed = false
    panel.update(display: snapshot(4, 0), frame: frame, settings: stored)
    precondition(host.playback.silver.frame.midX == host.tabs[0].frame.midX, "Waiting strips mark the observed desktop")
    let home = panel.labelView!
    home.selection.exposed = true
    precondition(home.playback.silver.frame.midX == home.tabs[1].frame.midX)
    for i in 0...60 { home.render(210 + Double(i) / 60) }
    precondition(home.playback.silver.frame.midX == home.tabs[0].frame.midX)
    home.selection.exposed = false
    panel.update(display: snapshot(4, 1), frame: CGRect(x: 0, y: 0, width: 340, height: 720), settings: stored)
    let wrapped = panel.labelView!
    precondition(wrapped !== host && panel.strips.values.allSatisfy { $0.view!.tabs[1].frame == wrapped.tabs[1].frame })
    wrapped.selection.exposed = true
    wrapped.render(212)
    precondition(wrapped.playback.silver.frame.midY == wrapped.tabs[0].frame.midY)
    for i in 1...60 { wrapped.render(212 + Double(i) / 60) }
    precondition(wrapped.playback.silver.frame.midY == wrapped.tabs[1].frame.midY)
    let last = wrapped.lastVisibleKey
    panel.hide()
    let resumed = makePanel()
    resumed.update(display: snapshot(4, 0), frame: frame, settings: stored, previous: last)
    let rebuilt = resumed.labelView!
    rebuilt.selection.exposed = true
    precondition(rebuilt.playback.silver.frame.midX == rebuilt.tabs[1].frame.midX)
    resumed.hide()
    let removed = makePanel()
    removed.update(display: snapshot(4, 0), frame: frame, settings: stored, previous: UUID())
    let unknown = removed.labelView!
    unknown.selection.exposed = true
    precondition(unknown.playback.silver.frame.midX == unknown.tabs[0].frame.midX)
    removed.hide()
    print("PASS: 61 visible frames match in both directions after occlusion, delayed ticks and frame changes. Panel recovery, stalls, return, wrapping and UUID handoff passed")
}
verifyInterruptedFlow()

// macOS shows the arriving desktop about 0.8 s before it reports the change.
// Replay that order of visibility events. Nothing is shown.
@MainActor
func verifyArrival() {
    let ws = NSWorkspace.shared
    guard !ws.accessibilityDisplayShouldReduceMotion, !ws.accessibilityDisplayShouldReduceTransparency,
          !ws.accessibilityDisplayShouldIncreaseContrast else {
        print("Skipping arrival checks for current accessibility preferences")
        return
    }
    let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
    var seen = Set<ObjectIdentifier>()
    var edits = 0
    let panel = StripPanel(order: { precondition(!$0.isVisible) }, showing: { _ in false },
                           exposed: { seen.contains(ObjectIdentifier($0)) },
                           visit: { _ in false }, rename: { _ in edits += 1 })
    func strip(_ index: Int) -> DesktopStrip { panel.strips[keys[index]]! }
    func see(_ index: Int, _ visible: Bool) {
        let id = ObjectIdentifier(strip(index).window)
        if visible { seen.insert(id) } else { seen.remove(id) }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: strip(index).window)
    }
    func confirm(_ index: Int) { panel.update(display: snapshot(4, index), frame: frame, settings: stored) }
    func lit(_ index: Int) -> CGFloat { strip(index).view!.playback.silver.frame.midX }
    func tab(_ index: Int) -> CGFloat { strip(0).view!.tabs[index].frame.midX }
    func settle(_ index: Int, _ start: Double) { for i in 0...60 { strip(index).view!.render(start + Double(i) / 60) } }
    func checkFilled() {
        for item in panel.strips.values {
            precondition(item.view!.playback.silver.contents != nil && item.view!.playback.lettering.contents != nil)
        }
    }
    for index in [0, 1, 2, 0] {
        for old in panel.strips.keys { see(keys.firstIndex(of: old)!, false) }
        confirm(index)
        see(index, true)
        settle(index, 300 + Double(index) * 10)
        checkFilled()
    }
    precondition(lit(0) == tab(0) && lit(1) == tab(0) && lit(2) == tab(0))

    // The second desktop slides in. Its strip starts on the old tab, then
    // flows to its own before the change is confirmed.
    let arriving = strip(1).view!
    see(0, false)
    see(1, true)
    precondition(panel.current === strip(0) && lit(1) == tab(0) && arriving.renderingLive)
    precondition(arriving.selection.position == 2 && strip(0).selection.position == 1)
    for i in 0...12 { arriving.render(400 + Double(i) / 60) }
    let partway = arriving.playback.silver.frame
    precondition(partway.midX > tab(0) && partway.midX < tab(1))
    arriving.selection.rename?()
    precondition(edits == 0, "Rename waits for the confirmed desktop")
    confirm(1)
    precondition(panel.current === strip(1) && arriving.playback.silver.frame == partway && arriving.renderingLive,
                 "A confirmation must not restart the flow")
    precondition(lit(0) == tab(1) && lit(2) == tab(1) && strip(0).selection.position == 2)
    for i in 13...62 { arriving.render(400 + Double(i) / 60) }
    precondition(lit(1) == tab(1))
    arriving.selection.rename?()
    precondition(edits == 1)
    checkFilled()

    // A swipe that is let go returns to the same desktop.
    see(2, true)
    precondition(strip(2).selection.position == 3 && panel.current === strip(1) && strip(1).selection.position == 2)
    strip(2).view!.render(500)
    strip(2).view!.render(500.03)
    see(2, false)
    precondition(strip(2).selection.position == 2 && lit(2) == tab(1) && !strip(2).view!.renderingLive)
    precondition(lit(1) == tab(1))
    checkFilled()

    // Two neighbouring full-screen Spaces each get their own strip.
    func full(_ index: Int) -> Display {
        Display(id: "TEST", spaces: (0..<4).map { Space(key: $0 < 2 ? keys[$0] : nil, position: $0 + 1, isDesktop: $0 < 2, active: $0 == index) })
    }
    panel.update(display: full(2), frame: frame, settings: stored)
    let one = panel.window, onePencil = panel.control
    panel.update(display: full(3), frame: frame, settings: stored)
    precondition(panel.window !== one && panel.control !== onePencil && panel.current.key == nil && !one.isVisible)
    panel.update(display: full(3), frame: frame, settings: stored)
    precondition(panel.strips.count == 2 && panel.labelView!.selection.position == 4)
    panel.update(display: full(1), frame: frame, settings: stored)
    precondition(panel.current === strip(1) && panel.pencils.all.count == 2)
    panel.hide()
    precondition(panel.strips.isEmpty && !panel.window.isVisible)
    print("PASS: arriving strip is lit from its first frame, flows before confirmation, survives it, and resets after a cancelled swipe. Full-screen Spaces get separate strips")
}
verifyArrival()
