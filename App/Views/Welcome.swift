import SwiftUI

/// Первый запуск: большой кот появляется, осматривается и уходит. Потом он появляется у себя в боковой панели.
struct Welcome: NSViewRepresentable {
    /// Показываем один раз.
    static func isNeeded() -> Bool { !UserDefaults.standard.bool(forKey: key) }
    fileprivate static let key = "mascot.welcomed"

    let color: FolderColor?, done: () -> Void

    func makeNSView(context: Context) -> WelcomeView { WelcomeView(color, done: done) }
    func updateNSView(_ view: WelcomeView, context: Context) {}
}

final class WelcomeView: NSView {
    private static let radius = 60.0, end = 4.6
    private let color: FolderColor?, done: () -> Void
    private lazy var drawing = MascotLayer(in: self)
    private var motion = MascotMotion.welcome()
    private var link: CADisplayLink?, monitor: Any?
    /// Своё время: пока окна не видно, сценка стоит и ничего не пропускает.
    private var clock = 0.0, last: Double?
    private var isDone = false

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(_ color: FolderColor?, done: @escaping () -> Void) {
        (self.color, self.done) = (color, done)
        super.init(frame: .zero)
        drawing.paint(color, in: self, smoothly: false)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate(); link = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { Task { finish() }; return }
        // Тем, кто просил меньше движения или слушает экран, сценку не показываем.
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || NSWorkspace.shared.isVoiceOverEnabled {
            UserDefaults.standard.set(true, forKey: Welcome.key)
            Task { finish() }
            return
        }
        link = displayLink(target: self, selector: #selector(frame(_:)))
        link?.preferredFrameRateRange = .init(minimum: 30, maximum: 120, preferred: 60)
        link?.add(to: .main, forMode: .common)
        // Человек взялся за дело: кот не мешает и сразу уходит.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.finish()
            return event
        }
    }

    private func finish() { if !isDone { isDone = true; done() } }

    @objc private func frame(_ link: CADisplayLink) {
        guard window?.occlusionState.contains(.visible) == true, !bounds.isEmpty else { last = nil; return }
        UserDefaults.standard.set(true, forKey: Welcome.key)
        advance(by: last.map { min(link.targetTimestamp - $0, 0.05) } ?? 0)
        last = link.targetTimestamp
    }

    func advance(by step: Double) {
        guard !isDone else { return }
        clock += step
        if clock >= Self.end { motion.hide(true, at: clock) }
        _ = motion.advance(to: clock)
        drawing.draw(motion.pose, .init(translationX: bounds.midX, y: bounds.midY).scaledBy(x: Self.radius, y: Self.radius))
        if motion.isGone { finish() }
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { drawing.paint(color, in: self, smoothly: false) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}
