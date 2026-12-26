import SwiftUI

/// Кот на полке: следит за курсором и показывает, чем занята Полка.
struct Mascot: NSViewRepresentable {
    /// nil — чёрный в светлой теме и белый в тёмной.
    let color: FolderColor?
    /// Сколько раз кота погладили.
    let pats: Int
    let isWorking: Bool
    /// Сколько закладок сохранено с запуска: выросло — кот поймал новую.
    let saved: Int
    let trouble: String?
    /// Кот ушёл в чат, на полке пусто.
    var isOut = false
    /// Кот на сцене первого запуска, здесь пока нет даже полки.
    var isAbsent = false

    func makeNSView(context: Context) -> MascotView { MascotView(color: color, isAbsent: isAbsent) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MascotView, context: Context) -> CGSize? { nsView.size }
    func updateNSView(_ view: MascotView, context: Context) {
        view.isWorking = isWorking
        view.isOut = isOut
        view.isAbsent = isAbsent
        if view.color != color { view.color = color; view.play(.petted) }
        if pats > context.coordinator.pats { view.play(.petted) }
        if let old = context.coordinator.saved, saved > old { view.play(.saved) }
        if let trouble, trouble != context.coordinator.trouble { view.play(.trouble) }
        (context.coordinator.pats, context.coordinator.saved, context.coordinator.trouble) = (pats, saved, trouble)
    }
    func makeCoordinator() -> Memory { Memory() }
    final class Memory { var pats = 0; var saved: Int?; var trouble: String? }
}

/// Тот же кот покрупнее: ждёт ответ в чате и ловит закладку.
struct WaitingCat: NSViewRepresentable {
    let color: FolderColor?
    func makeNSView(context: Context) -> MascotView {
        let view = MascotView(color: color, scale: 2, busy: .waiting)
        view.isWorking = true
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MascotView, context: Context) -> CGSize? { nsView.size }
    func updateNSView(_ view: MascotView, context: Context) { view.color = color }
}

/// Рисунок слоями, а не SwiftUI: кадр стоит доли миллисекунды.
final class MascotLayers {
    private let cat = CAShapeLayer(), tail = CAShapeLayer(), rest = CAShapeLayer()

    init(in view: NSView) {
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        cat.fillRule = .evenOdd
        for part in [rest, tail, cat] { view.layer?.addSublayer(part) }
        view.setAccessibilityElement(false)
    }

    func draw(_ pose: MascotMotion.Pose, _ place: CGAffineTransform) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var place = place
        cat.path = MascotShape.cat(pose).copy(using: &place)
        let limbs = CGMutablePath()
        for limb in [MascotShape.tail(pose), MascotShape.paw(pose)] { if let limb { limbs.addPath(limb, transform: place) } }
        tail.path = limbs
        rest.path = MascotShape.rest(pose).copy(using: &place)
        CATransaction.commit()
    }

    func paint(_ color: FolderColor?, in view: NSView, smoothly: Bool) {
        CATransaction.begin()
        if smoothly { CATransaction.setAnimationDuration(0.25) } else { CATransaction.setDisableActions(true) }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = NSColor(Color.ink).cgColor, fur = color.map { NSColor(Color.folder($0)).cgColor } ?? ink
            rest.fillColor = ink
            for part in [tail, cat] { part.fillColor = fur }
        }
        for part in [rest, tail, cat] { part.contentsScale = view.window?.backingScaleFactor ?? 2 }
        CATransaction.commit()
    }

    func hideCat(_ hidden: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        for part in [tail, cat] { part.opacity = hidden ? 0 : 1 }
        CATransaction.commit()
    }
}

/// Когда кот замер или окна не видно, кадров нет совсем.
final class MascotView: NSView {
    private let scale: Double, busy: MascotMotion.Mood
    let size: CGSize
    private lazy var layers = MascotLayers(in: self)
    private var motion: MascotMotion
    private var link: CADisplayLink?
    private var wake: Timer?, doze: Timer?
    private var monitor: Any?
    private let start = CACurrentMediaTime()
    private var now: Double { CACurrentMediaTime() - start }

    var isWorking = false { didSet { if isWorking != oldValue { settle() } } }
    var isOut = false { didSet { if isOut != oldValue { layers.hideCat(isOut) } } }
    var isAbsent: Bool { didSet { if isAbsent != oldValue { motion.isHidden = isAbsent; run() } } }
    var color: FolderColor? { didSet { if color != oldValue { layers.paint(color, in: self, smoothly: true) } } }
    private var isAway = false { didSet { if isAway != oldValue { settle() } } }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { size }
    /// Нажатия ловит кнопка вокруг кота.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(color: FolderColor?, scale: Double = 1.4, busy: MascotMotion.Mood = .thinking, isAbsent: Bool = false) {
        (self.color, self.scale, self.busy, self.isAbsent) = (color, scale, busy, isAbsent)
        motion = isAbsent ? .hidden() : MascotMotion()
        size = CGSize(width: MascotShape.size.width * scale, height: MascotShape.size.height * scale)
        super.init(frame: .init(origin: .zero, size: size))
        draw()
    }
    required init?(coder: NSCoder) { nil }

    func play(_ scene: MascotMotion.Scene) { motion.play(scene, at: now); run() }

    // MARK: Когда двигаться

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard let window else { return }
        window.acceptsMouseMovedEvents = true
        link = displayLink(target: self, selector: #selector(frame(_:)))
        link?.preferredFrameRateRange = .init(minimum: 30, maximum: 60, preferred: 60)
        link?.isPaused = true
        link?.add(to: .main, forMode: .common)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(left), name: NSApplication.didResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(back), name: NSApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(run), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.follow()
            return event
        }
        run()
    }

    private func stop() {
        link?.invalidate(); link = nil
        wake?.invalidate(); doze?.invalidate()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NotificationCenter.default.removeObserver(self)
    }

    /// Берём место курсора на экране: так кот видит его и над палитрой, а это отдельное окно.
    private func follow() {
        guard let window, NSApp.isActive, !isStill else { return }
        let p = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        let dx = p.x - 17 * scale, dy = p.y - 16 * scale, distance = max(hypot(dx, dy), 1), force = min(1, distance / 90)
        motion.look(x: dx / distance * force, y: dy / distance * force, at: now)
        run()
    }

    /// Человек ушёл в другую программу: через минуту кот засыпает.
    @objc private func left() {
        doze?.invalidate()
        doze = .scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.isAway = true } }
    }
    @objc private func back() { doze?.invalidate(); isAway = false; run() }

    private func settle() { motion.set(isWorking ? busy : isAway ? .asleep : .calm, at: now); run() }

    private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @objc private func run() {
        wake?.invalidate()
        guard window?.occlusionState.contains(.visible) == true else { link?.isPaused = true; return }
        link?.isPaused = false
    }

    @objc private func frame(_ link: CADisplayLink) {
        let moving = isStill ? motion.jump(to: now) : motion.advance(to: now)
        draw()
        guard !moving else { return }
        link.isPaused = true
        // Замер. Проснётся, чтобы моргнуть или повести хвостом, но только пока Полка открыта перед человеком.
        guard motion.mood == .calm, NSApp.isActive, !isStill else { return }
        wake = .scheduledTimer(withTimeInterval: max(0.1, motion.nextHabit - now), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.run() } }
    }

    // MARK: Рисунок

    private func draw() { layers.draw(motion.pose, .init(scaleX: scale, y: scale)) }

    override var wantsUpdateLayer: Bool { true }
    /// Вызывается и при смене темы.
    override func updateLayer() { layers.paint(color, in: self, smoothly: false) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}
