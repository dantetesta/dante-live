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
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Color(nsColor: .windowBackgroundColor)
            .overlay {
                if !opaque && contrast != .increased {
                    LinearGradient(colors: [.teal.opacity(0.22), .clear, .indigo.opacity(0.16)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [.cyan.opacity(0.20), .clear], center: .bottom,
                                   startRadius: 0, endRadius: 390)
                    RadialGradient(colors: [.indigo.opacity(0.19), .clear], center: UnitPoint(x: 0.82, y: 0),
                                   startRadius: 0, endRadius: 290)
                }
            }
            .allowsHitTesting(false)
    }
}

// Keep the content plane separate from the glass controls above it.
private struct StudioPanelSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let solid = opaque || contrast == .increased
        content.background(Color(nsColor: .controlBackgroundColor).opacity(solid ? 1 : 0.48), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(solid ? 0.48 : 0.12)).allowsHitTesting(false))
    }
}

struct StudioGlassGroup<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder var content: () -> Content
    var body: some View {
        if #available(macOS 26, *), !opaque, contrast != .increased {
            GlassEffectContainer(spacing: 4) { content() }
        } else {
            content()
        }
    }
}

private struct StudioAction: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !opaque, contrast != .increased {
            if prominent { content.buttonStyle(.glassProminent) }
            // An inherited accent fills the whole AppKit bezel on macOS.
            // Preserve the accent for the primary action and keep other glass neutral.
            else { content.buttonStyle(.glass).tint(nil as Color?) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) }
            else { content.buttonStyle(.bordered) }
        }
    }
}

private struct StudioSelection: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    let selected: Bool
    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        if #available(macOS 26, *), !opaque, contrast != .increased {
            content.glassEffect(selected ? .regular.tint(.teal.opacity(0.32)).interactive(enabled && !reducedMotion) : .identity, in: shape)
                .animation(reducedMotion ? nil : .smooth(duration: 0.20), value: selected)
        } else {
            content.background(selected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: shape)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
        }
    }
}

/// The system thumb keeps native tracking, keyboard increments and accessibility.
/// Only the track surround is decorative. It never intercepts the gesture.
private struct StudioSlider: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let vertical: Bool
    let compact: Bool
    func body(content: Content) -> some View {
        content
            .controlSize(compact ? .regular : .large)
            .padding(.horizontal, vertical ? 4 : 10)
            .padding(.vertical, vertical ? (compact ? 4 : 8) : 4)
            .background {
                if #available(macOS 26, *), !opaque, contrast != .increased {
                    Color.clear.glassEffect(.regular.tint(.teal.opacity(0.09)), in: Capsule())
                        .allowsHitTesting(false)
                } else {
                    Capsule().fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(Capsule().strokeBorder(.secondary.opacity(contrast == .increased ? 0.8 : 0.24)))
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    func studioPanelSurface(radius: CGFloat = 18) -> some View { modifier(StudioPanelSurface(radius: radius)) }
    func studioAction(prominent: Bool = false) -> some View {
        buttonBorderShape(.capsule).modifier(StudioAction(prominent: prominent))
    }
    func studioIconAction(prominent: Bool = false) -> some View {
        buttonBorderShape(.circle).modifier(StudioAction(prominent: prominent))
    }
    func studioMenu() -> some View { menuStyle(.button).studioAction() }
    func studioPicker() -> some View { pickerStyle(.menu).studioAction() }
    func studioSelection(_ selected: Bool) -> some View {
        modifier(StudioSelection(selected: selected)).accessibilityAddTraits(selected ? .isSelected : [])
    }
    func studioSlider(vertical: Bool = false, compact: Bool = false) -> some View {
        modifier(StudioSlider(vertical: vertical, compact: compact))
    }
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
