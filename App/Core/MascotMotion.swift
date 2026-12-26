import CoreGraphics
import Foundation

/// Движение кота: что он делает и как из этого получаются позы. Рисует его MascotView.
struct MascotMotion {
    /// Состояние, которое держится, пока не сменится.
    /// waiting: долго ждём ответ в чате, и кот от скуки ловит закладку.
    enum Mood { case calm, thinking, asleep, waiting }
    /// Короткая сценка. После неё кот возвращается к своему состоянию.
    enum Scene {
        /// welcome: первый запуск, кот спихивает закладку с полки.
        case saved, trouble, petted, welcome
        var length: Double { switch self { case .saved: 1.7; case .trouble: 2.4; case .petted: 1.3; case .welcome: 5.4 } }
    }

    struct Pose: Equatable {
        var x = 0.0, y = 0.0, roll = 0.0
        /// Рост: 1 обычный, меньше — присел. Ширина меняется в обратную сторону, поэтому кот кажется мягким.
        var stretch = 1.0
        /// Взгляд от -1 до 1.
        var lookX = 0.0, lookY = 0.0
        /// Насколько открыты глаза, сколько в них улыбки, прижаты ли уши.
        var open = 1.0, smile = 0.0, ears = 0.0
        /// Куда качнулся хвост и лёг ли он на полку.
        var tail = 0.0, tailDown = 0.0
        /// Вытянута ли лапа, насколько полка длиннее слева и выросла ли она целиком.
        var paw = 0.0, left = 0.0, grow = 1.0
        /// Насколько кот спрятался за полку: 1 — его не видно.
        var sink = 0.0
        /// Закладка, если она сейчас в кадре.
        var item: Item?
    }
    struct Item: Equatable { var x: Double, y: Double, turn: Double, size = 6.8 }

    /// Пружина тянет значение к цели. Поэтому любое состояние плавно переходит в любое другое.
    private struct Spring {
        let path: WritableKeyPath<Pose, Double>, stiffness: Double, damping: Double
        var speed = 0.0
    }

    private enum Habit { case blink, blinkTwice, glance(Double, Double), tail, ears }

    private(set) var pose = Pose()
    private(set) var mood = Mood.calm
    /// Куда смотреть, если рядом двигают курсор.
    private var pointer = (x: 0.0, y: 0.0, time: -100.0)
    private var scene: (kind: Scene, start: Double)?
    private var habit: (kind: Habit, start: Double)?
    private(set) var nextHabit = 2.0
    private(set) var time = 0.0
    private var springs = [
        Spring(path: \.x, stiffness: 120, damping: 15), Spring(path: \.y, stiffness: 170, damping: 15), Spring(path: \.roll, stiffness: 90, damping: 12),
        Spring(path: \.stretch, stiffness: 260, damping: 14), Spring(path: \.lookX, stiffness: 110, damping: 18), Spring(path: \.lookY, stiffness: 110, damping: 18),
        Spring(path: \.open, stiffness: 900, damping: 50), Spring(path: \.smile, stiffness: 300, damping: 30), Spring(path: \.ears, stiffness: 260, damping: 18),
        Spring(path: \.tail, stiffness: 60, damping: 9), Spring(path: \.tailDown, stiffness: 60, damping: 13),
        Spring(path: \.paw, stiffness: 300, damping: 22), Spring(path: \.left, stiffness: 130, damping: 17), Spring(path: \.grow, stiffness: 150, damping: 18),
        Spring(path: \.sink, stiffness: 170, damping: 17),
    ]
    private var moodStart = 0.0
    /// Сколько места над полкой: оттуда падает закладка при первом запуске.
    var height = 50.0

    /// Кот прячется за полку, и она складывается. Обратно: вырастает полка, из-за неё выныривает кот.
    var isHidden = false
    var isGone: Bool { isHidden && pose.grow < 0.08 }

    static func hidden() -> MascotMotion {
        var motion = MascotMotion()
        motion.isHidden = true
        (motion.pose.grow, motion.pose.sink) = (0, 1)
        return motion
    }

    /// Кот для первого запуска: сценка начинается сразу.
    static func welcome() -> MascotMotion {
        var motion = hidden()
        motion.isHidden = false
        motion.play(.welcome, at: 0)
        return motion
    }

    // Время передаём явно: пока кот замер, своё у него стоит.
    mutating func set(_ mood: Mood, at now: Double) {
        guard mood != self.mood else { return }
        self.mood = mood
        moodStart = now
        habit = nil
        nextHabit = now + 0.5
    }

    mutating func play(_ kind: Scene, at now: Double) {
        // Десять закладок подряд не должны дёргать кота десять раз.
        if let scene, scene.kind == kind, now - scene.start < 0.7 { return }
        scene = (kind, now)
        habit = nil
        if kind == .petted { push(\.stretch, -4) }
    }

    mutating func look(x: Double, y: Double, at now: Double) { pointer = (min(max(x, -1), 1), min(max(y, -1), 1), now) }

    /// Двигает кота до нужного времени. false: он замер, и до nextHabit кадры не нужны.
    mutating func advance(to now: Double) -> Bool {
        let step = min(max(now - time, 0), 0.05), before = time
        time = now
        if let scene, time - scene.start > scene.kind.length { self.scene = nil; nextHabit = time + 2 }
        if let habit, time - habit.start > 1.5 { self.habit = nil; nextHabit = time + .random(in: 2.5...6.5) }
        if mood == .calm, scene == nil, habit == nil, time >= nextHabit { habit = (Self.randomHabit(), time) }

        let target = target(), item = item()
        if scene?.kind == .saved, pose.item != nil, item == nil { push(\.stretch, -5) }
        pose.item = item
        // Прыжок за закладкой раз в пять секунд.
        if mood == .waiting, scene == nil, time > before {
            let last = (before - moodStart).truncatingRemainder(dividingBy: Self.round), next = (time - moodStart).truncatingRemainder(dividingBy: Self.round)
            if next >= Self.leap, last < Self.leap || last > next { push(\.y, -95); push(\.stretch, 7) }
        }

        // Пружины считаем мелкими шагами: на редких кадрах они иначе разлетаются.
        let count = max(1, Int((step * 240).rounded(.up))), dt = step / Double(count)
        var moving = scene != nil || habit != nil || mood == .thinking || mood == .waiting
        for i in springs.indices {
            let path = springs[i].path, goal = target[keyPath: path]
            for _ in 0..<count {
                springs[i].speed += ((goal - pose[keyPath: path]) * springs[i].stiffness - springs[i].speed * springs[i].damping) * dt
                pose[keyPath: path] += springs[i].speed * dt
            }
            if abs(goal - pose[keyPath: path]) > 0.004 || abs(springs[i].speed) > 0.02 { moving = true } else if !moving { pose[keyPath: path] = goal; springs[i].speed = 0 }
        }
        return moving
    }

    /// Для тех, кто попросил меньше движения: сразу нужная поза, без пути к ней.
    mutating func jump(to now: Double) -> Bool {
        time = now
        habit = nil
        if let scene, time - scene.start > scene.kind.length { self.scene = nil }
        pointer.time = -100
        let still = scene.map { (kind: $0.kind, start: time - 0.5) }
        let real = scene
        scene = still
        pose = target(isStill: true)
        if mood == .waiting, scene == nil { pose.item = Item(x: 26, y: -4, turn: 0.2) }
        scene = real
        for i in springs.indices { springs[i].speed = 0 }
        return scene != nil
    }

    private static let fall = 0.32, round = 5.0, leap = 3.55

    private func item() -> Item? {
        if let scene {
            let q = time - scene.start
            switch scene.kind {
            case .saved:
                let fall = q / Self.fall
                return fall < 1 ? Item(x: 17, y: -5 + 11 * fall * fall, turn: (fall * fall - 1) * 0.5, size: 5.2) : nil
            case .welcome:
                // Падает на край полки, едет под лапой и срывается вниз.
                let fall = min((q - 0.61) / 0.45, 1), drop = max(0, q - 3.12)
                guard fall > 0, drop < 1.6 else { return nil }
                return Item(x: -8 - 5.2 * min(max((q - 2.86) / 0.3, 0), 1) - 16 * drop, y: 23.5 - height * (1 - fall * fall) + 210 * drop * drop, turn: (1 - fall) * 0.6 - 7 * drop)
            default: return nil
            }
        }
        guard mood == .waiting else { return nil }
        let t = time - moodStart
        return Item(x: 17 + 15 * sin(t * 2 * Self.swing), y: -5 + 2.2 * sin(t * 7), turn: 0.25 * sin(t * 2 * Self.swing))
    }

    /// Закладка успевает качнуться дважды за круг, поэтому к прыжку она всегда в одном и том же месте.
    private static let swing = 2 * Double.pi / round

    private mutating func push(_ path: WritableKeyPath<Pose, Double>, _ speed: Double) {
        if let i = springs.firstIndex(where: { $0.path == path }) { springs[i].speed += speed }
    }

    private static func randomHabit() -> Habit {
        switch Int.random(in: 0..<10) {
        case 0...2: .blink
        case 3: .blinkTwice
        case 4...6: .glance(.random(in: -0.9...0.9), .random(in: -0.5...0.4))
        case 7...8: .tail
        default: .ears
        }
    }

    private func target(isStill: Bool = false) -> Pose {
        var p = Pose()
        let t = isStill ? 0 : time
        if time - pointer.time < 3 { p.lookX = pointer.x; p.lookY = pointer.y }
        p.sink = isHidden || !isStill && pose.grow < 0.9 ? 1 : 0
        p.grow = isHidden && (isStill || pose.sink > 0.9) ? 0 : 1
        switch mood {
        case .calm: break
        case .thinking:
            p.lookX = isStill ? 0.6 : sin(t * 2); p.lookY = -0.7
            p.tail = 4.2 * sin(t * 4.6); p.roll = 2.5 * sin(t * 2)
            if t.truncatingRemainder(dividingBy: 3.4) > 3.27 { p.open = 0.08 }
        case .asleep:
            p.stretch = 0.72; p.open = 0.1; p.lookX = 0; p.lookY = 0.5; p.ears = 0.3; p.tailDown = 1
        case .waiting:
            let w = t - moodStart, q = w.truncatingRemainder(dividingBy: Self.round), x = isStill ? 0.6 : sin(w * 2 * Self.swing)
            p.lookX = x; p.lookY = -1
            guard !isStill else { break }
            p.tail = 3 * sin(w * 5); p.roll = 4 * x
            if (3.1..<Self.leap).contains(q) { p.stretch = 0.78 }
            if (Self.leap..<3.9).contains(q) { p.stretch = 1.2 }
            if (4.05..<4.8).contains(q) { p.smile = 1 }
        }
        if let habit {
            let q = time - habit.start
            switch habit.kind {
            case .blink: if q < 0.12 { p.open = 0.06 }
            case .blinkTwice: if q < 0.12 || (0.26..<0.38).contains(q) { p.open = 0.06 }
            case .glance(let x, let y): if q < 1.1 { p.lookX = x; p.lookY = y }; if q < 0.1 { p.open = 0.06 }
            case .tail: if q < 1.3 { p.tail = 4 * sin(q * 7) }
            case .ears: if q < 0.09 || (0.2..<0.29).contains(q) { p.ears = 0.8 }
            }
        }
        if let scene {
            let q = time - scene.start
            p.stretch = 1; p.ears = 0; p.roll = 0; p.open = 1; p.tailDown = 0
            switch scene.kind {
            case .saved:
                p.lookX = 0; p.lookY = -1
                if q > Self.fall || isStill { p.smile = 1; p.lookY = 0; p.tail = 4 * sin(t * 9); if q < 1, !isStill { p.y = -2.2 * abs(sin((q - Self.fall) * 9)) } }
            case .petted:
                p.smile = 1; p.lookX = 0; p.lookY = 0; p.tail = 3.5 * sin(t * 7); p.roll = isStill ? 0 : 3 * sin(q * 6)
            case .trouble:
                p.lookX = 0; p.lookY = 0; p.open = 1.2; p.ears = 1; p.tail = 3
                if !isStill { p.x = 1.3 * sin(q * 40) * exp(-2.6 * q) }
            case .welcome:
                p.lookX = 0; p.lookY = 0; p.tail = 0
                if q < 4.3 { p.left = 15 }
                switch q {
                case 0.6..<1.1: p.lookX = -0.6; p.lookY = -1
                case 1.1..<1.8, 2.45..<3.3: p.lookX = -1; p.lookY = 0.5
                case 2.1..<2.22: p.open = 0.06
                case 3.3..<3.75: p.lookX = -1; p.lookY = 1
                case 3.85...: p.smile = 1; p.tail = 3.5 * sin(t * 8)
                default: break
                }
                if (1.8..<2.7).contains(q) { p.tail = 4 * sin(q * 7) }
                if (2.65..<3.35).contains(q) { p.paw = q < 2.95 ? 0.55 : 1; p.roll = -5; p.x = -1.5 }
            }
        }
        return p
    }
}

/// Кот на полке. Глаза — вырезы, поэтому рисунок одноцветный и годится на любом фоне.
enum MascotShape {
    static let size = CGSize(width: 40, height: 31)
    /// Середина низа: вокруг неё кот приседает и качается.
    private static let seat = CGPoint(x: 17, y: 26)

    private static func move(_ p: MascotMotion.Pose) -> CGAffineTransform {
        let tall = min(max(p.stretch, 0.5), 1.35), wide = 1 / tall.squareRoot(), lift = abs(sin(p.roll * .pi / 180)) * 10
        // Наклонился — чуть приподнимаем, чтобы нижний угол не задел полку.
        return CGAffineTransform(translationX: seat.x + p.x, y: seat.y + p.y - lift + p.sink * 28).rotated(by: p.roll * .pi / 180).scaledBy(x: wide, y: tall).translatedBy(x: -seat.x, y: -seat.y)
    }

    /// Всё, что ниже кошачьего места, скрыто за полкой. Просвет над ней остаётся, поэтому кот её не касается.
    private static func behind(_ path: CGPath, _ p: MascotMotion.Pose, _ rule: CGPathFillRule = .winding) -> CGPath {
        p.sink > 0.001 ? path.intersection(CGPath(rect: .init(x: -100, y: -100, width: 300, height: 100 + seat.y), transform: nil), using: rule) : path
    }

    /// Кот с вырезанными глазами. Заливать по правилу «чётный-нечётный».
    static func cat(_ p: MascotMotion.Pose) -> CGPath {
        let body = CGMutablePath(), ears = min(max(p.ears, -0.2), 1.15)
        // Прижатые уши ниже и торчат в стороны.
        let tip = 3.4 + ears * 3.2, side = ears * 3
        // Точка слева или справа от середины: кот симметричный.
        func at(_ half: CGFloat, _ from: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: seat.x + half * from, y: y) }
        body.move(to: at(-1, 6.2, 26))
        for half in [CGFloat(-1), 1] {
            let low = [at(half, 10, 26), at(half, 12, 24.2), at(half, 12, 20.6)], high = [at(half, 12, 17.6), at(half, 11.2, 15.4), at(half, 10.9, 12.6)]
            let outer = at(half, 10.3 + side, tip + 1.5), top = at(half, 10 + side * 1.05, tip - 0.8), inner = at(half, 8 + side * 0.6, tip + 0.7), brow = at(half, 4, 8.7)
            if half < 0 {
                body.addCurve(to: low[2], control1: low[0], control2: low[1])
                body.addCurve(to: high[2], control1: high[0], control2: high[1])
                body.addLine(to: outer)
                body.addQuadCurve(to: inner, control: top)
                body.addLine(to: brow)
                body.addQuadCurve(to: at(1, 4, 8.7), control: at(1, 0, 8))
            } else {
                body.addLine(to: inner)
                body.addQuadCurve(to: outer, control: top)
                body.addLine(to: high[2])
                body.addCurve(to: low[2], control1: high[1], control2: high[0])
                body.addCurve(to: at(1, 6.2, 26), control1: low[1], control2: low[0])
            }
        }
        body.closeSubpath()

        let smile = min(max(p.smile, 0), 1)
        for half in [CGFloat(-1), 1] {
            let c = CGPoint(x: at(half, 4.5, 0).x + p.lookX * 2, y: 16.8 + p.lookY * 1.7)
            if smile > 0.5 {
                let arc = CGMutablePath()
                arc.move(to: .init(x: c.x - 2.5, y: c.y + 1.2))
                arc.addQuadCurve(to: .init(x: c.x + 2.5, y: c.y + 1.2), control: .init(x: c.x, y: c.y - 2.8))
                body.addPath(arc.copy(strokingWithWidth: 1.7, lineCap: .round, lineJoin: .round, miterLimit: 1))
            } else {
                let h = max(0.75, 3.1 * min(max(p.open, 0), 1.3) * (1 - smile * 1.6))
                body.addEllipse(in: .init(x: c.x - 2, y: c.y - h, width: 4, height: h * 2))
            }
        }
        var move = move(p)
        return behind(body.copy(using: &move) ?? body, p, .evenOdd)
    }

    /// Верх полки.
    static let shelf: CGFloat = 27

    /// Хвост поднимается сбоку от кота, а во сне ложится. Полку он никогда не пересекает.
    static func tail(_ p: MascotMotion.Pose) -> CGPath {
        let tail = CGMutablePath(), down = min(max(p.tailDown, 0), 1)
        func mix(_ up: (Double, Double), _ lying: (Double, Double)) -> CGPoint { .init(x: up.0 + (lying.0 - up.0) * down, y: up.1 + (lying.1 - up.1) * down) }
        tail.move(to: .init(x: 26, y: 22.6))
        tail.addCurve(to: mix((33.8 + p.tail * 0.5, 13.4), (32.6, 23.6)), control1: mix((34.6, 25.6), (28.6, 23.6)), control2: mix((30.8 + p.tail * 0.1, 18.4), (30.6, 23.6)))
        var move = move(p)
        let line = tail.copy(strokingWithWidth: 2.8 + down * 0.6, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return behind(line.copy(using: &move) ?? line, p)
    }

    /// Лапа тянется влево вдоль полки.
    static func paw(_ p: MascotMotion.Pose) -> CGPath? {
        guard p.paw > 0.03 else { return nil }
        let paw = CGMutablePath()
        paw.move(to: .init(x: 8, y: 21.5))
        paw.addLine(to: .init(x: 8 - 13.5 * p.paw, y: 21.5 - 1.2 * p.paw))
        var move = move(p)
        return paw.copy(strokingWithWidth: 4.2, lineCap: .round, lineJoin: .round, miterLimit: 1).copy(using: &move).map { behind($0, p) }
    }

    /// Полка и падающая закладка. Они не красятся вместе с котом.
    static func rest(_ p: MascotMotion.Pose) -> CGPath {
        let path = CGMutablePath()
        let left = 1 - max(p.left, 0), wide = (39 - left) * min(max(p.grow, 0), 1.05)
        if wide > 3 { path.addRoundedRect(in: .init(x: (left + 39 - wide) / 2, y: shelf, width: wide, height: 3), cornerWidth: 1.5, cornerHeight: 1.5) }
        if let item = p.item {
            var move = CGAffineTransform(translationX: item.x, y: item.y).rotated(by: item.turn)
            path.addPath(CGPath(roundedRect: .init(x: -item.size / 2, y: -item.size / 2, width: item.size, height: item.size), cornerWidth: item.size / 4, cornerHeight: item.size / 4, transform: &move))
        }
        return path
    }
}
