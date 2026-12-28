import SwiftUI

/// Кот в боковой панели: следит за курсором и показывает, чем занята программа.
struct Mascot: NSViewRepresentable {
    /// nil — чёрный в светлой теме и белый в тёмной.
    let color: FolderColor?
    /// Сколько раз кота погладили.
    let pats: Int
    let isWorking: Bool
    /// Сколько закладок сохранено с запуска: выросло — кот поймал новую.
    let saved: Int
    let trouble: String?
    /// Кот на сцене первого запуска, сюда он ещё не пришёл.
    var isAbsent = false

    func makeNSView(context: Context) -> MascotView { MascotView(color: color, isAbsent: isAbsent) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MascotView, context: Context) -> CGSize? { nsView.size }
    func updateNSView(_ view: MascotView, context: Context) {
        view.isWorking = isWorking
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

/// Тот же кот поменьше: думает на месте будущего ответа, а если ждать долго, думает медленнее и оборачивается.
struct WaitingCat: NSViewRepresentable {
    let color: FolderColor?
    var isBored = false
    func makeNSView(context: Context) -> MascotView {
        let view = MascotView(color: color, radius: 12)
        view.isWorking = true
        return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MascotView, context: Context) -> CGSize? { nsView.size }
    func updateNSView(_ view: MascotView, context: Context) { view.color = color; view.busy = isBored ? .waiting : .thinking }
}

/// Рисунок слоем, а не SwiftUI: кадр стоит доли миллисекунды.
final class MascotLayer {
    private let cat = CAShapeLayer()

    init(in view: NSView) {
        view.wantsLayer = true
        view.layer?.masksToBounds = false
        cat.fillRule = .evenOdd
        view.layer?.addSublayer(cat)
        view.setAccessibilityElement(false)
    }

    func draw(_ pose: MascotMotion.Pose, _ place: CGAffineTransform) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var place = place
        cat.path = MascotShape.cat(pose).copy(using: &place)
        cat.opacity = Float(pose.alpha)
        CATransaction.commit()
    }

    func paint(_ color: FolderColor?, in view: NSView, smoothly: Bool) {
        CATransaction.begin()
        if smoothly { CATransaction.setAnimationDuration(0.25) } else { CATransaction.setDisableActions(true) }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            cat.fillColor = NSColor(color.map(Color.folder) ?? Color.ink).cgColor
        }
        cat.contentsScale = view.window?.backingScaleFactor ?? 2
        CATransaction.commit()
    }
}

/// Когда кот замер или окна не видно, кадров нет совсем.
final class MascotView: NSView {
    private let radius: Double
    /// Чем кот занят, пока программа работает.
    var busy = MascotMotion.Mood.thinking { didSet { if busy != oldValue { settle() } } }
    let size: CGSize
    private lazy var drawing = MascotLayer(in: self)
    private var motion: MascotMotion
    private var link: CADisplayLink?
    private var wake: Timer?, doze: Timer?
    private var monitor: Any?
    private let start = CACurrentMediaTime()
    private var now: Double { CACurrentMediaTime() - start }

    var isWorking = false { didSet { if isWorking != oldValue { settle() } } }
    var isAbsent: Bool { didSet { if isAbsent != oldValue { motion.hide(isAbsent, at: now); run() } } }
    var color: FolderColor? { didSet { if color != oldValue { drawing.paint(color, in: self, smoothly: true) } } }
    private var isAway = false { didSet { if isAway != oldValue { settle() } } }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { size }
    /// Нажатия ловит кнопка вокруг кота.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(color: FolderColor?, radius: Double = 14, isAbsent: Bool = false) {
        (self.color, self.radius, self.isAbsent) = (color, radius, isAbsent)
        motion = isAbsent ? .hidden() : MascotMotion()
        size = MascotShape.box(radius)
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
        let dx = p.x - bounds.midX, dy = p.y - (bounds.maxY - radius - 2), distance = max(hypot(dx, dy), 1), force = min(1, distance / 90)
        motion.look(x: dx / distance * force, y: dy / distance * force, isOver: bounds.contains(p), at: now)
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
        // Замер. Проснётся, чтобы моргнуть или перевести взгляд, но только пока программа открыта перед человеком. Спящий дёргает ухом раз в полминуты.
        guard motion.nextHabit < .infinity, motion.mood == .asleep || NSApp.isActive, !isStill else { return }
        wake = .scheduledTimer(withTimeInterval: max(0.1, motion.nextHabit - now), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.run() } }
    }

    // MARK: Рисунок

    private func draw() { drawing.draw(motion.pose, MascotShape.place(radius)) }

    override var wantsUpdateLayer: Bool { true }
    /// Вызывается и при смене темы.
    override func updateLayer() { drawing.paint(color, in: self, smoothly: false) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
}
