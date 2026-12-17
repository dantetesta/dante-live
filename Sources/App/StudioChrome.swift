import AppKit
import SwiftUI

/// The compact layout never writes the user's desktop sidebar preferences.
enum StudioSidebar { case scenes, properties }

struct StudioLayout {
    static let minimum = CGSize(width: 720, height: 480)
    let size: CGSize
    var compact: Bool { size.width < 1020 }
    var short: Bool { size.height < 640 }
    var showBrand: Bool { size.width >= 1060 }
    var showPartner: Bool { size.width >= 1460 && !short }

    func shows(_ panel: StudioSidebar, preferred: Bool, selection: StudioSidebar?) -> Bool {
        compact ? selection == panel : preferred
    }
}

struct StudioBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        Color(nsColor: .windowBackgroundColor)
            .overlay {
                if !opaque {
                    LinearGradient(colors: [.teal.opacity(0.12), .clear, .indigo.opacity(0.07)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .allowsHitTesting(false)
    }
}

struct StudioGlassGroup<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ViewBuilder var content: () -> Content
    var body: some View {
        if #available(macOS 26, *), !opaque {
            GlassEffectContainer(spacing: 6) { content() }
        } else {
            content()
        }
    }
}

private struct StudioGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if opaque || contrast == .increased {
            content.background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(.secondary.opacity(0.65)).allowsHitTesting(false))
        } else if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false))
        }
    }
}

private struct StudioAction: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    let prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !opaque {
            if prominent { content.buttonStyle(.glassProminent) }
            else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) }
            else { content.buttonStyle(.bordered) }
        }
    }
}

extension View {
    func studioGlass(radius: CGFloat = 18) -> some View { modifier(StudioGlass(radius: radius)) }
    func studioAction(prominent: Bool = false) -> some View { modifier(StudioAction(prominent: prominent)) }
}

/// Resolve both rails in the same layout pass as the preview. An NSSplitView can
/// resize its pane before SwiftUI has remeasured a scrollable inspector inside it.
struct StudioRails {
    static let divider: CGFloat = 6
    let scenes: CGFloat
    let properties: CGFloat
    let sceneRange: ClosedRange<CGFloat>
    let propertyRange: ClosedRange<CGFloat>

    init(layout: StudioLayout, left: Bool, right: Bool, sceneWidth: CGFloat, propertyWidth: CGFloat) {
        let budget = max(StudioLayout.minimum.width, layout.size.width) - 412 - 2 * Self.divider
        let leftMin: CGFloat = left ? 190 : 32
        let rightMin: CGFloat = right ? 260 : 32
        let leftMax: CGFloat = left ? min(layout.compact ? 226 : 320, budget - rightMin) : 32
        let rightMax: CGFloat = right ? min(layout.compact ? 304 : 420, budget - leftMin) : 32
        scenes = min(leftMax, max(leftMin, sceneWidth))
        properties = min(rightMax, budget - scenes, max(rightMin, propertyWidth))
        sceneRange = leftMin...min(leftMax, budget - properties)
        propertyRange = rightMin...min(rightMax, budget - scenes)
    }
}

struct StudioRailDivider: View {
    let side: StudioSidebar
    let width: CGFloat
    let limits: ClosedRange<CGFloat>
    @Binding var preference: CGFloat
    @LegacyState private var hovering = false
    @LegacyState private var start: CGFloat?
    private var direction: CGFloat { side == .scenes ? 1 : -1 }
    private var title: String { side == .scenes ? "Largura de cenas" : "Largura de propriedades" }
    var body: some View {
        if limits.lowerBound < limits.upperBound {
            Color.clear.frame(width: StudioRails.divider)
                .overlay {
                    Capsule().fill(hovering || start != nil ? Color.teal : Color.secondary.opacity(0.32))
                        .frame(width: 3, height: 38)
                }
                .background(ResizeCursor(horizontal: true))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("studioWorkspace"))
                    .onChanged { value in
                        if start == nil { start = width }
                        set((start ?? width) + direction * value.translation.width)
                    }.onEnded { _ in start = nil })
                .onTapGesture(count: 2) { preference = side == .scenes ? 210 : 302 }
                .focusable()
                .onMoveCommand { key in
                    if key == .left { set(width - direction * 16) }
                    if key == .right { set(width + direction * 16) }
                }
                .accessibilityElement().accessibilityLabel(title)
                .accessibilityValue("\(Int(width)) pontos")
                .accessibilityAdjustableAction { set(width + ($0 == .increment ? 16 : -16)) }
                .help("Arraste para ajustar. Dois cliques restauram a largura padrão.")
        }
    }
    private func set(_ value: CGFloat) { preference = min(limits.upperBound, max(limits.lowerBound, value.rounded())) }
}
