import SwiftUI

/// Промежуток между панелями. За него можно потянуть, чтобы изменить ширину, а двойной щелчок возвращает обычную.
struct PanelGap: View {
    let panel: Panel
    /// Панель стоит справа от промежутка, значит, растёт влево.
    var isTrailing = false
    let widths: [Panel: CGFloat], total: CGFloat, centre: CGFloat
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var start: CGFloat?

    private var width: CGFloat { widths[panel] ?? Panel.normal }

    var body: some View {
        Color.clear.frame(width: Panel.gap).contentShape(.rect)
            .overlay { Capsule().fill(Color.dash).frame(width: 2).padding(.vertical, Space.l).opacity(hovering || start != nil ? 1 : 0) }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .pointerStyle(.columnResize).onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                // Остальные панели остаются такими, какими их видно сейчас.
                if start == nil { start = width; state.widths.merge(widths) { $1 } }
                resize(to: (start ?? width) + (isTrailing ? -drag.translation.width : drag.translation.width))
            }.onEnded { _ in start = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { state.widths[panel] = nil })
            .accessibilityElement().accessibilityLabel("Ширина панели").accessibilityValue(Text(Int(width), format: .number))
            .accessibilityAdjustableAction { resize(to: width + ($0 == .increment ? 16 : -16)) }
    }

    private func resize(to width: CGFloat) { state.widths[panel] = Panel.drag(panel, to: width, widths, total: total, centre: centre) }
}

extension EnvironmentValues {
    /// Ширина списка слева: по ней стрелка папки не заходит на счётчик.
    @Entry var sidebarWidth: CGFloat = Panel.normal
}
