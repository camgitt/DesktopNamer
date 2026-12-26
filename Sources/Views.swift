import SwiftUI

struct ScreenGroup: Equatable {
    let display: Display
    let title: String
    let frame: CGRect?
}

@MainActor
final class EditorModel: ObservableObject {
    @Published var groups: [ScreenGroup] = []
    @Published var draft = Settings()
    @Published var error: String?
    @Published var clicksOn = false
    var clicksHaveAccess = false
    var readOnly = false
    var save: () -> Void = {}
    var cancel: () -> Void = {}
    var retry: () -> Void = {}
}

struct Editor: View {
    @ObservedObject var model: EditorModel
    @FocusState private var focused: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 46, height: 46)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Desktop Namer").font(.system(size: 19, weight: .semibold))
                    Text("Use the arrows to swap names. Desktops stay put.").foregroundStyle(.secondary)
                }
                Spacer()
                Button { model.retry() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh Spaces")
            }.padding(.bottom, 18)

            if model.groups.isEmpty {
                Text("Can’t identify Spaces right now. Refresh to try again. Saved names are unchanged.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 86)
            } else {
                ViewThatFits(in: .vertical) {
                    rows.fixedSize(horizontal: false, vertical: true)
                    ScrollView { rows.padding(.trailing, 5) }.frame(height: 306)
                }.frame(maxHeight: 306).fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 5) {
                Toggle("Show desktop strip", isOn: $model.draft.showStrip)
                    .toggleStyle(.switch).controlSize(.small).disabled(model.readOnly)
                Toggle("Let clicks switch and add desktops", isOn: $model.clicksOn)
                    .toggleStyle(.switch).controlSize(.small).disabled(model.readOnly)
                Text(!model.clicksOn
                     ? "Off: clicking a name shows the shortcut to use, and + opens Mission Control. Names and the strip work the same."
                     : model.clicksHaveAccess
                     ? "On: clicking a name goes there, and + adds a desktop."
                     : "This needs broad access to your Mac. After you save, Desktop Namer explains it before macOS asks.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 16)

            if let error = model.error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
            }
            Divider()
            HStack {
                Button("Quit Desktop Namer") { NSApp.terminate(nil) }.buttonStyle(.link).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: model.cancel).keyboardShortcut(.cancelAction)
                Button("Save", action: model.save).keyboardShortcut(.defaultAction)
                    .disabled(model.readOnly || model.groups.isEmpty)
            }.padding(.top, 15)
        }
        .padding(20).frame(width: 506)
        .onAppear {
            focused = model.groups.first?.display.current?.key
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.groups, id: \.display.id) { group in
                if model.groups.count > 1 {
                    Text(group.title).font(.headline).padding(.top, 5)
                }
                let keys = group.display.spaces.compactMap(\.key)
                ForEach(group.display.spaces, id: \.position) { space in
                    HStack(spacing: 10) {
                        Text("\(space.position)").font(.system(.body, design: .rounded).weight(.bold))
                            .frame(width: 28, height: 26)
                            .foregroundStyle(space.active ? Color.primary : Color.secondary)
                            .background {
                                if space.active { GlassSelection() }
                                else { Circle().fill(Color.secondary.opacity(0.12)) }
                            }
                        if let key = space.key {
                            TextField(space.placeholder, text: Binding(
                                get: { model.draft.names[key.uuidString] ?? "" },
                                set: { model.draft.names[key.uuidString] = String($0.prefix(48)) }
                            )).textFieldStyle(.plain).font(.system(size: 14))
                                .focused($focused, equals: key).disabled(model.readOnly)
                                .accessibilityLabel(space.placeholder)
                                .help("Leave blank to clear the name")
                                .id(key)
                        } else {
                            Text(space.isDesktop ? "No stable identifier" : "Full Screen")
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if space.active {
                            Label("Current", systemImage: "circle.fill").labelStyle(CurrentLabel())
                                .foregroundStyle(Color.accentColor)
                        }
                        if let key = space.key, let index = keys.firstIndex(of: key), keys.count > 1 {
                            swapButton(keys, index, -1)
                            swapButton(keys, index, 1)
                        }
                    }
                    .padding(9).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(space.key != nil && focused == space.key ? Color.accentColor : Color.secondary.opacity(0.2)))
                }
            }
        }.padding(1)
    }
    private func swapButton(_ keys: [UUID], _ index: Int, _ offset: Int) -> some View {
        let target = index + offset
        let hint = offset < 0 ? "Swap name with desktop above" : "Swap name with desktop below"
        return Button {
            guard keys.indices.contains(target) else { return }
            focused = nil
            model.draft.swapNames(keys[index], keys[target])
        } label: {
            Image(systemName: offset < 0 ? "arrow.up" : "arrow.down")
                .frame(width: 17, height: 18)
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(model.readOnly || !keys.indices.contains(target))
        .help(hint).accessibilityLabel(hint)
    }

}

private struct CurrentLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 6))
            configuration.title.font(.caption.weight(.medium))
        }
    }
}

@MainActor
final class StripSelection {
    var changed: (() -> Void)?
    var exposed = false { didSet { if oldValue != exposed { changed?() } } }
    var position: Int? { didSet { if oldValue != position { changed?() } } }
    private(set) var hint: UUID? { didSet { if oldValue != hint { changed?() } } }
    private(set) var pending: UUID? { didSet { if oldValue != pending { changed?() } } }
    private var current: UUID?
    var direct: () -> Bool = { false }
    var visit: ((UUID) -> Bool)?
    var rename: (() -> Void)?
    var add: (() -> Void)?
    var grip: ((GripEvent) -> Void)?
    var hover: ((Bool) -> Void)?
    private var timeout: Task<Void, Never>?

    func observe(position newPosition: Int?, key: UUID?) {
        if current != key {
            current = key
            timeout?.cancel()
            pending = nil
            hint = nil
        }
        if position != newPosition { position = newPosition }
    }

    func choose(_ item: StripLayout.Item) {
        guard let key = item.key else { return }
        if key == current { rename?(); return }
        guard pending == nil else { return }
        timeout?.cancel()
        hint = nil
        pending = key
        guard visit?(key) == true else { showHint(key); return }
        // A key press is not proof of a switch. Never select a tab early.
        guard pending == key else { return }
        timeout = Task { [weak self] in
            // macOS reports a one-step change after about 0.95 seconds.
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, self?.pending == key else { return }
            self?.showHint(key)
        }
    }

    private func showHint(_ key: UUID) {
        pending = nil
        hint = key
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2400))
            if !Task.isCancelled { self?.hint = nil }
        }
    }
}

// A native field supports selecting the entire existing name in one click.
// Only Return or the Save button commits. Losing focus discards the draft.
@MainActor
final class QuickRename: NSViewController, NSTextFieldDelegate {
    let key: UUID
    private let field = NSTextField()
    private let message = NSTextField(labelWithString: "")
    var commit: ((String) -> Void)?
    var cancel: (() -> Void)?
    var organize: (() -> Void)?

    init(key: UUID, placeholder: String, name: String) {
        self.key = key
        super.init(nibName: nil, bundle: nil)
        field.stringValue = name
        field.placeholderString = placeholder
        field.setAccessibilityLabel("Desktop name")
        field.delegate = self
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.font = .systemFont(ofSize: 15)
        field.controlSize = .large
        message.stringValue = "Rename \(placeholder)"
        message.font = .systemFont(ofSize: 13, weight: .semibold)
    }
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 342, height: 126))
        message.frame = NSRect(x: 17, y: 90, width: 308, height: 20)
        field.frame = NSRect(x: 16, y: 52, width: 310, height: 31)
        let all = NSButton(title: "All Desktops…", target: self, action: #selector(openAll))
        all.bezelStyle = .inline
        all.frame = NSRect(x: 13, y: 15, width: 110, height: 24)
        let dismiss = NSButton(title: "Cancel", target: self, action: #selector(discard))
        dismiss.keyEquivalent = "\u{1b}"
        dismiss.frame = NSRect(x: 157, y: 9, width: 86, height: 32)
        let save = NSButton(title: "Save", target: self, action: #selector(apply))
        save.keyEquivalent = "\r"
        save.frame = NSRect(x: 243, y: 9, width: 88, height: 32)
        for item in [message, field, all, dismiss, save] { container.addSubview(item) }
        view = container
        preferredContentSize = container.frame.size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeKey()
        view.window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) { apply(); return true }
        if command == #selector(NSResponder.cancelOperation(_:)) { discard(); return true }
        return false
    }

    func showError(_ text: String) {
        message.textColor = .systemRed
        message.stringValue = text
    }

    @objc private func apply() {
        guard field.stringValue.count <= 48 else { showError("Use 48 characters or fewer."); return }
        commit?(field.stringValue)
    }
    @objc private func discard() { cancel?() }
    @objc private func openAll() { organize?() }
}

enum GripEvent {
    case begin, move(CGFloat, CGFloat), end, reset
}

// Handle events only on the six-dot grip. A drag cannot also trigger a
// desktop label. Use screen coordinates because the window itself moves.
final class GripView: NSView {
    var send: ((GripEvent) -> Void)?
    private var start: CGPoint?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toolTip = "Drag to move • Double-click to reset"
        setAccessibilityLabel("Move desktop strip")
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            start = nil
            send?(.reset)
            return
        }
        start = window?.convertPoint(toScreen: event.locationInWindow)
        if start != nil { send?(.begin) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let point = window?.convertPoint(toScreen: event.locationInWindow) else { return }
        send?(.move(point.x - start.x, point.y - start.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        send?(.end)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.7).setFill()
        for x in [-2.0, 2.0] {
            for y in [-4.0, 0.0, 4.0] {
                NSBezierPath(ovalIn: CGRect(x: bounds.midX + x - 1, y: bounds.midY + y - 1,
                                            width: 2, height: 2)).fill()
            }
        }
    }
}
