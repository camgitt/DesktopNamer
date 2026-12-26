import CoreGraphics
import Foundation

struct Space: Equatable {
    let key: UUID?
    let position: Int
    let isDesktop: Bool
    let active: Bool

    var placeholder: String { isDesktop ? "Desktop \(position)" : "Full Screen" }
    func label(_ settings: Settings) -> String {
        key.flatMap { settings.names[$0.uuidString] } ?? placeholder
    }
}

struct Display: Equatable {
    let id: String
    let spaces: [Space]
    var current: Space? { spaces.first(where: \.active) }
}

struct Settings: Codable, Equatable {
    var names: [String: String] = [:]
    var showStrip = true

    mutating func set(_ text: String, for key: UUID) {
        let cleaned = text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        names[key.uuidString] = cleaned.isEmpty ? nil : String(cleaned.prefix(48))
    }

    // Only draft labels move. The display order and Space IDs are read-only.
    mutating func swapNames(_ a: UUID, _ b: UUID) {
        let first = names[a.uuidString]
        names[a.uuidString] = names[b.uuidString]
        names[b.uuidString] = first
    }

    static func load(from file: URL) throws -> Settings {
        do { return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return Settings() }
    }

    func save(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

// Treat the payload as untrusted. Positions are for display only. Numeric IDs
// match a current Space in one snapshot, never a name across snapshots.
enum Snapshot {
    typealias Row = [String: Any]

    static func parse(_ input: Any) -> [Display] {
        guard let rows = input as? [Row] else { return [] }
        var keys = Set<UUID>()
        var displays = Set<String>()
        var result: [Display] = []
        for row in rows {
            guard let id = row["Display Identifier"] as? String, !id.isEmpty,
                  displays.insert(id.uppercased()).inserted,
                  let current = row["Current Space"] as? Row,
                  let activeID = current["ManagedSpaceID"] as? UInt64,
                  let list = row["Spaces"] as? [Row], !list.isEmpty else { return [] }
            var spaces: [Space] = []
            var seen = Set<UInt64>()
            for (i, item) in list.enumerated() {
                guard let type = item["type"] as? Int,
                      let sid = item["ManagedSpaceID"] as? UInt64,
                      seen.insert(sid).inserted else { return [] }
                let key = type == 0 ? (item["uuid"] as? String).flatMap(UUID.init(uuidString:)) : nil
                if let key, !keys.insert(key).inserted { return [] }
                spaces.append(Space(key: key, position: i + 1, isDesktop: type == 0, active: sid == activeID))
            }
            guard spaces.contains(where: \.active) else { return [] }
            result.append(Display(id: id.uppercased(), spaces: spaces))
        }
        return result
    }
}

// Undocumented and read-only. Keep the framework loaded for the lifetime
// of the two function pointers. Never change Space visibility or assignment.
enum SpaceReader {
    typealias Connection = @convention(c) () -> Int32
    typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let api: (Connection, CopySpaces)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(handle, "SLSMainConnectionID"),
              let copy = dlsym(handle, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copy, to: CopySpaces.self))
    }()

    static func read() -> [Display] {
        guard let (connection, copy) = api,
              let list = copy(connection())?.takeRetainedValue() else { return [] }
        return Snapshot.parse(list as NSArray)
    }
}

// Active position is deliberately excluded from geometry and label equality.
struct StripLayout: Equatable {
    struct Item: Equatable {
        let position: Int
        let name: String
        let key: UUID?
    }
    let items: [Item]
    let frame: CGRect
    static let buttonSize = CGSize(width: 20, height: 20)
    static let gap: CGFloat = 5
    private var available: CGFloat { frame.width - 54 - Self.buttonSize.width - Self.gap }
    var columns: Int {
        let capacity = max(1, Int(available / 162))
        let count = max(1, items.count)
        let rows = (count + capacity - 1) / capacity
        return (count + rows - 1) / rows
    }
    var labelWidth: CGFloat {
        min(206, max(94, floor(available / CGFloat(columns)) - 50))
    }

    // Keep the whole group within this display's usable area. Normalized
    // offsets survive display resizing and label width changes.
    func placement(for size: CGSize, at position: StripPosition? = nil) -> (strip: CGRect, button: CGRect) {
        let button = Self.buttonSize
        let beside = size.width + Self.gap + button.width <= frame.width - 16
        let group = CGSize(width: size.width + (beside ? Self.gap + button.width : 0),
                           height: size.height + (beside ? 0 : Self.gap + button.height))
        let available = travel(group)
        let x = available.minX + (position?.x ?? 0.5) * available.width
        let y = available.minY + (position.map { $0.y * available.height } ?? 4)
        let strip = CGRect(x: min(available.maxX, max(available.minX, x.rounded())),
                           y: min(available.maxY, max(available.minY, y.rounded())),
                           width: size.width, height: size.height)
        let origin = beside
            ? CGPoint(x: strip.maxX + Self.gap, y: (strip.midY - button.height / 2).rounded())
            : CGPoint(x: (strip.midX - button.width / 2).rounded(), y: strip.maxY + Self.gap)
        return (strip, CGRect(origin: origin, size: button))
    }

    private func travel(_ group: CGSize) -> CGRect {
        CGRect(x: frame.minX + 8, y: frame.minY + 8, width: max(0, frame.width - 16 - group.width),
               height: max(0, frame.height - 16 - group.height))
    }

    func position(for size: CGSize, origin: CGPoint) -> StripPosition {
        let pair = placement(for: size)
        let area = travel(pair.strip.union(pair.button).size)
        return StripPosition(x: min(1, max(0, (origin.x - area.minX) / max(1, area.width))),
                             y: min(1, max(0, (origin.y - area.minY) / max(1, area.height))))
    }

    init(display: Display, settings: Settings, frame: CGRect) {
        self.frame = frame
        items = display.spaces.map { Item(position: $0.position, name: $0.label(settings), key: $0.key) }
    }
}

extension Settings {
    // The menu bar can change while the user types. Never redirect an edit
    // to a different desktop, even if it now occupies the same position.
    func renaming(_ target: UUID, to text: String, current: Space?) -> Settings? {
        guard current?.key == target, current?.isDesktop == true, current?.active == true else { return nil }
        var result = self
        result.set(text, for: target)
        return result
    }
}

extension Array where Element == Display {
    func activeSpace(on displayID: String) -> Space? {
        first { $0.id == displayID }?.current
    }
}

// Validate the clicked UUID against a fresh snapshot. Never direct an
// activation to a different display, a deleted Space or a stale slot.
struct DesktopTab {
    let displayID: String
    let target: UUID

    func request(in displays: [Display], focus: (UUID) -> Bool) -> Bool {
        guard let display = displays.first(where: { $0.id == displayID }),
              display.current?.key != nil,
              let desktop = display.spaces.first(where: { $0.key == target && $0.isDesktop })
        else { return false }
        return desktop.active || focus(target)
    }

    static func shortcut(from position: Int?, to target: Int) -> String {
        guard let position, position != target else { return "" }
        let arrow = target < position ? "⌃←" : "⌃→"
        let steps = abs(target - position)
        return steps == 1 ? arrow : "\(arrow) ×\(steps)"
    }
}

struct StripPosition: Codable, Equatable {
    let x: CGFloat
    let y: CGFloat
}

// Keep placement independent of names.json, including during a rename draft.
struct PlacementStore {
    let file: URL

    func load() throws -> [String: StripPosition] {
        do { return try JSONDecoder().decode([String: StripPosition].self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return [:] }
    }

    func save(_ value: StripPosition?, for display: String) throws {
        var positions = try load()
        positions[display] = value
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(positions).write(to: file, options: .atomic)
    }
}
