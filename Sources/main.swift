import AppKit

let app = NSApplication.shared
let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("io.github.camgitt.DesktopNamer/names.json")
let delegate = Controller(file: file)
app.delegate = delegate
app.run()
