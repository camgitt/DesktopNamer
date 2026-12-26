import SwiftUI

// The strip's only material is the AppKit glass behind the whole row.
// This thin edge bends the light around the selection, never over the type.
struct GlassSelection: View {
    var pointer: CGPoint? = nil
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strong = contrast == .increased
        ZStack {
            if solid {
                Capsule().fill(Color(nsColor: .controlBackgroundColor))
                Capsule().strokeBorder(.primary.opacity(0.55), lineWidth: 1)
            } else {
                Capsule().fill(Color.primary.opacity(strong ? 0.17 : 0.095))
                Capsule().strokeBorder(LinearGradient(
                    colors: [.white.opacity(0.58), .white.opacity(0.12),
                             .black.opacity(0.12), .white.opacity(0.32)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75)
                if let pointer, !still {
                    GeometryReader { geometry in
                        let frame = geometry.frame(in: .named("strip"))
                        let center = UnitPoint(x: (pointer.x - frame.minX) / max(1, frame.width),
                                               y: (pointer.y - frame.minY) / max(1, frame.height))
                        Capsule().strokeBorder(RadialGradient(
                            colors: [.white.opacity(0.94), .white.opacity(0)],
                            center: center, startRadius: 0, endRadius: 38), lineWidth: 1)
                    }
                }
                if strong {
                    Capsule().strokeBorder(.primary.opacity(0.42), lineWidth: 1)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
