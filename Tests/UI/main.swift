import SwiftUI

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let testFile = temp.appendingPathComponent("names.json")
defer { try? FileManager.default.removeItem(at: temp) }
let live = SpaceReader.read()
var source = live
let controller = Controller(file: testFile, read: { source },
    clicks: ClickSwitching(file: temp.appendingPathComponent("options.json"), permitted: { false }, explain: { false },
                           request: { fatalError("UI tests never ask for permission") }),
    press: { _ in fatalError("UI tests never press keys") },
    adder: DesktopAdder(ready: { false }, toggle: { fatalError("UI tests never open Mission Control") }))
func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.16)) }

@MainActor func render(_ view: NSView, _ name: String) throws {
    print(name, view.bounds.size)
    guard CommandLine.arguments.contains("--preview") else { return }
    // Only our own AppKit view hierarchy. No screen or other windows.
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/\(name).png"))
}

controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
settle()
let group = controller.model.groups.first!
let current = group.display.current!
guard let key = current.key else { fatalError("Test requires a nameable primary desktop") }
precondition(controller.statusText == current.placeholder)
precondition(controller.strips.first?.ignoresMouseEvents == false)
precondition(controller.strips.first?.collectionBehavior.contains(.stationary) == true)
let window = app.windows.first { $0.title == "Desktop Namer" && $0.isVisible }!
let editor = window.contentView!
try render(editor, "editor")
if let field = window.firstResponder as? NSTextView {
    field.insertText("Studio", replacementRange: NSRange(location: 0, length: 0))
    settle()
    precondition(controller.model.draft.names[key.uuidString] == "Studio")
    print("PASS: native text editing in current desktop field")
} else {
    print("No initial field focus")
    controller.model.draft.set("Studio", for: key)
}
let other = group.display.spaces.first { !$0.active && $0.key != nil }?.key
if let other { controller.model.draft.set("Writing", for: other) }
settle()
try render(editor, "named")
controller.model.save()
settle()
precondition(!window.isVisible && controller.statusText == "Studio")
let data = try Settings.load(from: testFile)
precondition(data.names[key.uuidString] == "Studio")
try render(controller.strips[0].contentView!, "strip")
if let other {
    source = [Display(id: group.display.id, spaces: group.display.spaces.map {
        Space(key: $0.key, position: $0.position, isDesktop: $0.isDesktop, active: $0.key == other)
    })] + live.filter { $0.id != group.display.id }
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    settle()
    precondition(controller.statusText == "Writing")
    print("PASS: simulated active-Space notification updated menu name")
}
source = []
controller.refresh()
precondition(controller.strips.isEmpty && controller.statusText == "Desktop Namer ?")
source = live
controller.refresh()
controller.showEditor()
settle()
precondition(controller.model.draft == data)
controller.model.draft.showStrip = false
controller.model.save()
precondition(controller.strips.isEmpty && controller.statusText == "Studio")
print("PASS: live menu, editor, save/reload, stationary strip and desktop tabs, unavailable state, recovery, hide")

let many = (1...16).map { Space(key: UUID(), position: $0, isDesktop: true, active: $0 == 2) }
source = [Display(id: group.display.id, spaces: many)]
controller.refresh()
controller.showEditor()
settle()
let tall = app.windows.first { $0.title == "Desktop Namer" && $0.isVisible }!
let height = tall.contentView!.bounds.height
print("16 desktop editor height: \(height)")
precondition(height < 600 && height > 400)
controller.model.draft.showStrip = true
controller.model.save()
settle()
let strip = controller.strips.first!
precondition(strip.frame.height > 60 && strip.frame.width < group.frame!.width)
print("PASS: large desktop list fits editor and wraps strip")
