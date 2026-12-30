import SwiftUI

extension View {
    /// Подсказка под значком: появляется, если задержать на нём курсор. Пустую не показываем.
    func tip(_ text: String) -> some View { background { TipArea(text: text).accessibilityHidden(true) }.accessibilityHint(text) }
}

/// Следит за курсором средствами самой macOS. Обычная подсказка SwiftUI терялась, когда вид под курсором перерисовывался.
struct TipArea: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> Tracker { Tracker(text) }
    func updateNSView(_ view: Tracker, context: Context) { view.text = text }
    static func dismantleNSView(_ view: Tracker, coordinator: ()) { TipPanel.shared.leave(view) }

    final class Tracker: NSView {
        var text: String { didSet { if text != oldValue { TipPanel.shared.change(self) } } }

        init(_ text: String) {
            self.text = text
            super.init(frame: .zero)
            // Без этого macOS следит за курсором далеко за краями вида.
            clipsToBounds = true
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { nil }

        // Щелчки идут мимо: этот вид только смотрит.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { TipPanel.shared.enter(self) }
        override func mouseExited(with event: NSEvent) { TipPanel.shared.leave(self) }
        override func viewDidMoveToWindow() { if window == nil { TipPanel.shared.leave(self) } }

        var area: CGFloat { bounds.width * bounds.height }
        var place: CGRect? { window.map { $0.convertToScreen(convert(visibleRect, to: nil)) } }
    }
}

/// Одно окошко на все подсказки. Оно лежит поверх окон, поэтому его не обрезают ни список, ни край панели.
final class TipPanel {
    static let shared = TipPanel()
    static let delay = 0.5
    /// Всё, над чем сейчас курсор. У строки своя подсказка, у значка внутри неё своя: показываем ту, что меньше.
    private var under: [TipArea.Tracker] = []
    private weak var current: TipArea.Tracker?
    private var task: Task<Void, Never>?
    private var hiddenAt = Date.distantPast
    private var monitor: Any?
    private(set) lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.setAccessibilityElement(false)
        return panel
    }()

    func enter(_ view: TipArea.Tracker) {
        // Щелчок, прокрутка или клавиша: человек занят делом, подсказка мешает.
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
                self?.hide()
                return event
            }
        }
        if !under.contains(view) { under.append(view) }
        choose()
    }

    func leave(_ view: TipArea.Tracker) {
        guard under.contains(view) || view === current else { return }
        under.removeAll { $0 === view }
        choose()
    }

    func change(_ view: TipArea.Tracker) { if view === current { hide() } }

    private func choose() {
        // При перетаскивании macOS не сообщает, что курсор ушёл. Вид, над которым его давно нет, не в счёт.
        let mouse = NSEvent.mouseLocation
        under.removeAll { $0.place?.insetBy(dx: -1, dy: -1).contains(mouse) != true }
        let best = under.filter { !$0.text.isEmpty }.min { $0.area < $1.area }
        guard best !== current else { return }
        hide()
        current = best
        guard let best else { return }
        // Соседние подсказки показываем почти сразу: человек уже ведёт курсор по ряду значков.
        let delay = hiddenAt.timeIntervalSinceNow > -0.4 ? 0.08 : Self.delay
        task = Task { [weak self, weak best] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, let best, best === current, let place = best.place, !place.isEmpty else { return }
            show(best.text, at: place)
        }
    }

    private func hide() {
        task?.cancel()
        task = nil
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        hiddenAt = .now
    }

    /// place — место значка на экране. Подсказка встаёт под ним по центру, а у нижнего края экрана над ним.
    private func show(_ text: String, at place: CGRect) {
        let view = NSHostingView(rootView: TipText(text: text)), size = view.fittingSize
        let screen = (NSScreen.screens.first { $0.frame.contains(CGPoint(x: place.midX, y: place.midY)) } ?? .main)?.visibleFrame ?? place
        let x = min(max(place.midX - size.width / 2, screen.minX + 4), screen.maxX - size.width - 4)
        let below = place.minY - Space.s - size.height
        panel.contentView = view
        panel.setFrame(CGRect(x: x.rounded(), y: (below >= screen.minY ? below : place.maxY + Space.s).rounded(), width: size.width, height: size.height), display: true)
        panel.orderFront(nil)
        panel.invalidateShadow()
    }
}

private struct TipText: View {
    let text: String
    var body: some View {
        Text(text).font(.small).foregroundStyle(Color.onInk).multilineTextAlignment(.leading).lineLimit(8)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 280, alignment: .leading)
            .padding(.horizontal, Space.s).padding(.vertical, Space.xs)
            .background(Color.ink, in: .rect(cornerRadius: Radius.control))
    }
}
