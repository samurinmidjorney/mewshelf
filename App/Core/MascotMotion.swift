import CoreGraphics
import Foundation

/// Движение кота: что он делает и как из этого получаются позы. Рисует его MascotView.
///
/// Кот — шар. Глаза и уши стоят на нём, как на глобусе, поэтому двигается он почти только взглядом:
/// перевёл, замер, моргнул. Ничего не прыгает и не растягивается.
struct MascotMotion {
    /// Состояние, которое держится, пока не сменится.
    /// waiting: долго ждём ответ в чате. Кот думает медленнее и иногда оборачивается вокруг себя.
    enum Mood { case calm, thinking, asleep, waiting }
    /// Короткая сценка. После неё кот возвращается к своему состоянию.
    enum Scene { case saved, trouble, petted, welcome }

    struct Pose: Equatable {
        /// Повороты шара в радианах: вправо, вверх и наклон по часовой стрелке.
        var yaw = 0.0, pitch = 0.0, roll = 0.0
        /// Насколько открыты глаза, и поверх этого моргание: 1 — глаза закрыты.
        var open = 1.0, blink = 0.0
        /// Рост глаз. Уши: 1 приподняты, -1 опущены.
        var tall = 1.0, ears = 0.0
        /// Кот появляется и пропадает на месте.
        var size = 1.0, alpha = 1.0

        /// Взгляд в градусах. Голова чуть склоняется в ту сторону, откуда смотрит.
        static func look(_ yaw: Double, _ pitch: Double, roll: Double? = nil, open: Double = 1, tall: Double = 1, ears: Double = 0, size: Double = 1) -> Pose {
            let degree = Double.pi / 180
            return Pose(yaw: yaw * degree, pitch: pitch * degree, roll: (roll ?? -yaw * pitch / 70) * degree, open: open, tall: tall, ears: ears, size: size)
        }
        /// Спиной к нам и невидим: отсюда кот появляется и сюда уходит.
        static let away = Pose(yaw: -back, size: 0.8, alpha: 0)
        /// Чуть меньше половины оборота: так всегда понятно, в какую сторону поворачиваться лицом.
        static let back = 0.96 * Double.pi
    }

    /// Поза, которую кот держит заданное время.
    private struct Step {
        let length: Double, pose: Pose
        /// Прийти в неё через полный оборот; моргнуть в начале.
        var turns = false, blinks = false
    }

    /// Значение подходит к цели и останавливается, не проскакивая её. Чем больше pace, тем быстрее.
    private struct Glide { let path: WritableKeyPath<Pose, Double>, pace: Double; var speed = 0.0 }

    private(set) var pose = Pose()
    private(set) var mood = Mood.calm
    private(set) var time = 0.0
    private var glides = [
        Glide(path: \.yaw, pace: 9), Glide(path: \.pitch, pace: 9), Glide(path: \.roll, pace: 7), Glide(path: \.open, pace: 16),
        Glide(path: \.tall, pace: 10), Glide(path: \.ears, pace: 9), Glide(path: \.size, pace: 14), Glide(path: \.alpha, pace: 12),
    ]
    /// Куда смотреть, если рядом двигают курсор, и не на самом ли он коте.
    private var pointer = (x: 0.0, y: 0.0, isOver: false, time: -100.0)
    private var scene: (kind: Scene, start: Double)?
    private var steps: [Step] = [], current = Step(length: 2, pose: Pose())
    private var stepEnd = 2.0, blinkStart = -100.0, nextBlink = 2.0
    private var goalYaw = 0.0, isTurning = false

    /// Когда кот двинется сам. До этого кадры не нужны.
    var nextHabit: Double { min(stepEnd, mood == .asleep ? .infinity : nextBlink, isFollowing ? pointer.time + Self.attention : .infinity) }

    /// Кот отворачивается и тает. Обратно: проявляется спиной и поворачивается лицом.
    private(set) var isHidden = false
    mutating func hide(_ hidden: Bool, at now: Double) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        time = max(time, now)
        if hidden { leave() } else { enter() }
    }
    var isGone: Bool { isHidden && pose.alpha < 0.02 }

    static func hidden() -> MascotMotion {
        var motion = MascotMotion()
        motion.hide(true, at: 0)
        motion.pose = .away
        return motion
    }

    /// Кот для первого запуска: сценка начинается сразу.
    static func welcome() -> MascotMotion {
        var motion = hidden()
        motion.hide(false, at: 0)
        motion.play(.welcome, at: 0)
        return motion
    }

    // Время передаём явно: пока кот замер, своё у него стоит.
    mutating func set(_ mood: Mood, at now: Double) {
        guard mood != self.mood else { return }
        self.mood = mood
        if scene == nil, !isHidden { begin([], at: now) }
    }

    mutating func play(_ kind: Scene, at now: Double) {
        guard !isHidden else { return }
        // Десять закладок подряд не должны крутить кота десять раз. А гладить его можно часто.
        if let scene, scene.kind == kind, kind != .petted || now - scene.start < 0.3 { return }
        scene = (kind, now)
        begin(Self.steps(for: kind), at: now)
    }

    mutating func look(x: Double, y: Double, isOver: Bool = false, at now: Double) { pointer = (min(max(x, -1), 1), min(max(y, -1), 1), isOver, now) }

    /// Двигает кота до нужного времени. false: он замер, и до nextHabit кадры не нужны.
    mutating func advance(to now: Double) -> Bool {
        let step = min(max(now - time, 0), 0.05)
        time = now
        if time >= stepEnd { next() }
        if time >= nextBlink, current.pose.open == 1, !isHidden { blink() }

        var goal = isFollowing ? followed : current.pose
        if isHidden { (goal.size, goal.alpha) = (Pose.away.size, 0) }
        if !isFollowing { goal.yaw = goalYaw }
        let left = abs(goal.yaw - pose.yaw)
        if left > 1.2 { isTurning = true } else if left < 0.02 { isTurning = false }

        var moving = scene != nil || mood == .thinking || mood == .waiting || pose.blink > 0 || time - blinkStart < Self.blinkLength
        for i in glides.indices {
            let path = glides[i].path, target = goal[keyPath: path]
            var pace = path == \.yaw && isTurning ? 6 : glides[i].pace
            if mood == .waiting, scene == nil, path == \.yaw || path == \.pitch || path == \.roll { pace *= 0.7 }
            // Точное решение, а не приближение: на редких кадрах кот приходит туда же.
            let gap = pose[keyPath: path] - target, fade = exp(-pace * step), push = (glides[i].speed + pace * gap) * step
            glides[i].speed = (glides[i].speed - pace * push) * fade
            pose[keyPath: path] = target + (gap + push) * fade
            if abs(pose[keyPath: path] - target) > 0.002 || abs(glides[i].speed) > 0.01 { moving = true } else if !moving { pose[keyPath: path] = target; glides[i].speed = 0 }
        }
        pose.blink = Self.shut(time - blinkStart)
        return moving
    }

    /// Для тех, кто попросил меньше движения: сразу нужная поза, без пути к ней.
    mutating func jump(to now: Double) -> Bool {
        time = now
        if let scene, time >= scene.start + Self.steps(for: scene.kind).reduce(0, { $0 + $1.length }) { self.scene = nil }
        pointer.time = -100
        blinkStart = -100
        if isHidden { pose = .away } else {
            pose = switch (scene?.kind, mood) {
            case (.saved, _), (.petted, _): .look(0, 4, tall: 1.1, ears: 1)
            case (.trouble, _): Self.sad
            case (.welcome, _), (nil, .calm): Pose()
            case (nil, .thinking): .look(24, 22)
            case (nil, .waiting): .look(-20, 24)
            case (nil, .asleep): Self.dream
            }
        }
        goalYaw = pose.yaw
        for i in glides.indices { glides[i].speed = 0 }
        return scene != nil
    }

    // MARK: Что делать дальше

    /// Сколько секунд кот помнит про курсор.
    private static let attention = 3.0
    private var isFollowing: Bool { mood == .calm && scene == nil && !isHidden && time - pointer.time < Self.attention }
    private var followed: Pose { pointer.isOver ? .look(0, 4, tall: 1.12, ears: 1) : .look(pointer.x * 30, -pointer.y * 28) }

    private mutating func begin(_ steps: [Step], at now: Double) {
        // Полные обороты отбрасываем: к следующему взгляду кот идёт короткой дорогой.
        let extra = 2 * Double.pi * (pose.yaw / (2 * .pi)).rounded()
        pose.yaw -= extra
        goalYaw -= extra
        time = max(time, now)
        self.steps = steps
        next()
    }

    private mutating func next() {
        guard !isHidden else { stepEnd = .infinity; return }
        if steps.isEmpty {
            if scene != nil { scene = nil }
            let extra = 2 * Double.pi * (goalYaw / (2 * .pi)).rounded()
            (pose.yaw, goalYaw) = (pose.yaw - extra, goalYaw - extra)
            steps = Self.steps(for: mood)
        }
        current = steps.removeFirst()
        goalYaw = current.pose.yaw + (current.turns ? 2 * .pi : 2 * .pi * (goalYaw / (2 * .pi)).rounded())
        if current.blinks { blink() }
        stepEnd = time + current.length
    }

    private mutating func blink() { blinkStart = time; nextBlink = time + .random(in: 2.4...5.6) }

    private mutating func leave() {
        scene = nil
        steps = []
        current = Step(length: .infinity, pose: Pose())
        goalYaw = 2 * .pi * (pose.yaw / (2 * .pi)).rounded() + Pose.back
        stepEnd = .infinity
    }

    private mutating func enter() {
        pose = .away
        goalYaw = pose.yaw
        for i in glides.indices { glides[i].speed = 0 }
        steps = [Step(length: 1.1, pose: Pose()), Step(length: 0.8, pose: Pose(), blinks: true)]
        // Сначала проступает силуэт, потом кот поворачивается.
        current = Step(length: 0.22, pose: Pose(yaw: -Pose.back))
        stepEnd = time + current.length
        nextBlink = time + 2
    }

    private static let sad = Pose.look(0, -20, roll: 0, tall: 0.74, ears: -1), dream = Pose.look(0, -12, roll: 5, open: 0, ears: -0.35)

    private static func steps(for mood: Mood) -> [Step] {
        switch mood {
        case .calm:
            let side = Bool.random() ? 1.0 : -1
            return [Step(length: .random(in: 3...6), pose: Pose()), Step(length: .random(in: 1.4...2.4), pose: .look(side * .random(in: 16...26), .random(in: 12...22))),
                    Step(length: .random(in: 3...6), pose: Pose()), Step(length: .random(in: 1...1.8), pose: .look(-side * .random(in: 14...22), .random(in: -12 ... -4)))]
        case .thinking:
            return [Step(length: 1.1, pose: .look(24, 22)), Step(length: 0.9, pose: .look(8, 26)), Step(length: 1.2, pose: .look(-24, 20)), Step(length: 0.8, pose: .look(-10, 4))]
        case .waiting:
            return [Step(length: 1.8, pose: .look(20, 24)), Step(length: 1.8, pose: .look(-20, 24)), Step(length: 1.4, pose: Pose()), Step(length: 2, pose: Pose(), turns: true)]
        case .asleep:
            // Спит неподвижно, только изредка дёргает ухом.
            var ear = dream
            ear.ears = 0.1
            return [Step(length: .random(in: 15...30), pose: dream), Step(length: 0.14, pose: ear)]
        }
    }

    private static func steps(for scene: Scene) -> [Step] {
        switch scene {
        case .saved: [Step(length: 1.25, pose: .look(0, 0, ears: 1), turns: true), Step(length: 1.2, pose: .look(0, 6, tall: 1.1, ears: 1), blinks: true)]
        case .petted: [Step(length: 0.16, pose: .look(0, 0, open: 0, size: 0.92)), Step(length: 0.9, pose: .look(0, 4, tall: 1.12, ears: 1))]
        case .trouble:
            [Step(length: 0.55, pose: .look(0, -14, tall: 0.82, ears: -1)), Step(length: 0.36, pose: .look(-15, -14, roll: 0, tall: 0.82, ears: -1)),
             Step(length: 0.42, pose: .look(15, -14, roll: 0, tall: 0.82, ears: -1)), Step(length: 1.6, pose: sad)]
        case .welcome:
            // Повернулся, осмотрелся, глянул на боковую панель: там он и будет жить.
            [Step(length: 0.22, pose: Pose(yaw: -Pose.back)), Step(length: 1.3, pose: Pose()), Step(length: 0.9, pose: .look(24, 18)), Step(length: 1, pose: .look(-26, 12)),
             Step(length: 1.6, pose: .look(0, 4, tall: 1.1, ears: 1), blinks: true)]
        }
    }

    private static let blinkLength = 0.27
    private static func shut(_ q: Double) -> Double {
        func smooth(_ t: Double) -> Double { let t = min(max(t, 0), 1); return t * t * (3 - 2 * t) }
        return q < 0.09 ? smooth(q / 0.09) : 1 - smooth((q - 0.12) / 0.15)
    }
}

/// Кот-шарик с ушами. Глаза — вырезы, поэтому рисунок одноцветный и годится на любом фоне.
/// Единица длины — радиус шара, середина шара в нуле, y вниз.
enum MascotShape {
    private typealias Point = SIMD3<Double>

    /// Место под кота с шаром такого радиуса: уши и наклоны помещаются целиком.
    static func box(_ radius: Double) -> CGSize { .init(width: radius * 2 + 4, height: ((radius * 2.32 + 3) / 4).rounded(.up) * 4) }
    static func place(_ radius: Double) -> CGAffineTransform {
        let box = box(radius)
        return .init(translationX: box.width / 2, y: box.height - radius - 2).scaledBy(x: radius, y: radius)
    }

    /// Кот с вырезанными глазами. Заливать по правилу «чётный-нечётный».
    static func cat(_ p: MascotMotion.Pose) -> CGPath {
        let turn = Turn(p), body = CGMutablePath()
        body.addEllipse(in: .init(x: -1, y: -1, width: 2, height: 2))
        for side in [-1.0, 1] {
            let ear = ear(side, p.ears, turn)
            body.addLines(between: ear)
            body.closeSubpath()
            for crease in creases(ear) { body.addLines(between: crease); body.closeSubpath() }
        }
        let cat = CGMutablePath()
        cat.addPath(body.normalized(using: .winding))
        for side in [-1.0, 1] { if let eye = eye(side, p, turn) { cat.addPath(eye) } }
        // Шар чуть подаётся в сторону взгляда, не дальше.
        var move = CGAffineTransform(translationX: 0.05 * turn.sy * turn.cp, y: -0.05 * turn.sp).scaledBy(x: p.size, y: p.size)
        return cat.copy(using: &move) ?? cat
    }

    /// Из места на голове (x вправо, y вверх, z к нам) в место на экране (y вниз, z остаётся).
    private struct Turn {
        let sy: Double, cy: Double, sp: Double, cp: Double, sr: Double, cr: Double
        init(_ p: MascotMotion.Pose) { (sy, cy, sp, cp, sr, cr) = (sin(p.yaw), cos(p.yaw), sin(p.pitch), cos(p.pitch), sin(p.roll), cos(p.roll)) }
        func callAsFunction(_ v: Point) -> Point {
            let y = v.y * cp + v.z * sp, z = v.z * cp - v.y * sp, x = v.x * cy + z * sy
            return .init(x * cr + y * sr, x * sr - y * cr, z * cy - v.x * sy)
        }
    }

    // MARK: Уши

    /// Середина уха у головы и середина закруглённого кончика, полуширина и полутолщина у головы, радиус кончика и радиус перехода в шар.
    private static let base = (x: 0.50, y: 0.72), tip = (x: 0.62, y: 1.19), wide = 0.33, deep = 0.30, round = 0.06, foot = 0.12

    /// Ухо — мягкий конус, поэтому оно не ломается ни в каком повороте, даже со спины.
    private static func ear(_ side: Double, _ pose: Double, _ turn: Turn) -> [CGPoint] {
        let angle = (pose < 0 ? -pose * 32 : -pose * 7) * .pi / 180, grow = 1 + pose * (pose < 0 ? 0.2 : 0.06)
        let dx = (tip.x - base.x) * grow, dy = (tip.y - base.y) * grow
        let end = (x: base.x + dx * cos(angle) + dy * sin(angle), y: base.y + dy * cos(angle) - dx * sin(angle))
        let far = hypot(base.x, base.y), across = (x: base.y / far, y: -base.x / far), rings = 12, count = 28
        var points: [CGPoint] = []
        points.reserveCapacity((rings + 1) * count + 40)
        for ring in 0...rings {
            // К кончику сечения чаще: там край уха изгибается сильнее.
            let rest = 1 - Double(ring) / Double(rings), t = 1 - rest * rest, thin = pow(1 - t, 0.82), w = wide * thin + round * t, d = deep * thin + round * t
            let x = base.x + (end.x - base.x) * t, y = base.y + (end.y - base.y) * t
            for i in 0..<count {
                let a = Double(i) / Double(count) * 2 * .pi, c = cos(a) * w, p = turn(.init(side * (x + across.x * c), y + across.y * c, 0.08 + sin(a) * d))
                points.append(.init(x: p.x, y: p.y))
            }
        }
        let top = turn(.init(side * end.x, end.y, 0.08))
        for i in 0..<40 { let a = Double(i) / 40 * 2 * .pi; points.append(.init(x: top.x + round * cos(a), y: top.y + round * sin(a))) }
        return hull(points)
    }

    /// Выпуклая оболочка. Обходит точки в ту же сторону, что и эллипс CGPath.
    private static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func half(_ points: some Sequence<CGPoint>) -> [CGPoint] {
            var out: [CGPoint] = []
            for p in points {
                while out.count > 1 {
                    let a = out[out.count - 2], b = out[out.count - 1]
                    if (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) > 0 { break }
                    out.removeLast()
                }
                out.append(p)
            }
            return out.dropLast()
        }
        return half(sorted) + half(sorted.reversed())
    }

    /// Острые углы между ухом и шаром скругляем: маленький круг катится вдоль уха, пока не коснётся шара, и всё, что за ним, залито.
    private static func creases(_ ear: [CGPoint]) -> [[CGPoint]] {
        typealias Roll = (edge: CGPoint, middle: CGPoint, gap: Double)
        func roll(_ i: Int) -> Roll {
            let n = ear.count, p = ear[i % n], a = ear[(i + n - 1) % n], b = ear[(i + 1) % n], long = max(hypot(b.x - a.x, b.y - a.y), 1e-9)
            let middle = CGPoint(x: p.x + (b.y - a.y) / long * foot, y: p.y - (b.x - a.x) / long * foot)
            return (p, middle, hypot(middle.x, middle.y) - 1 - foot)
        }
        var out: [[CGPoint]] = [], a = roll(0)
        for i in 1...ear.count {
            let b = roll(i)
            defer { a = b }
            guard (a.gap < 0) != (b.gap < 0) else { continue }
            let t = a.gap / (a.gap - b.gap)
            func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { .init(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
            let edge = mix(a.edge, b.edge), c = mix(a.middle, b.middle), from = atan2(edge.y - c.y, edge.x - c.x)
            let span = remainder(atan2(-c.y, -c.x) - from, 2 * .pi)
            var patch = [CGPoint.zero]
            for k in 0...12 { let a = from + span * Double(k) / 12; patch.append(.init(x: c.x + foot * cos(a), y: c.y + foot * sin(a))) }
            out.append(span < 0 ? patch : patch.reversed())
        }
        return out
    }

    // MARK: Глаза

    /// Глаз поворачивается и сужается вместе с шаром, но остаётся ровной чёрточкой: меняются только его ось и ширина.
    private static func eye(_ side: Double, _ p: MascotMotion.Pose, _ turn: Turn) -> CGPath? {
        let x = side * 0.31, y = 0.02, step = 0.02
        func on(_ x: Double, _ y: Double) -> Point { turn(.init(x, y, (1 - x * x - y * y).squareRoot())) }
        let c = on(x, y), t = min(max((c.z - 0.32) / 0.3, 0), 1), show = t * t * (3 - 2 * t)
        // У самого края глаз пропадает: тонкой щели в силуэте не бывает.
        guard show > 0.15 else { return nil }
        let up = (on(x, y + step) - c) / step, out = (on(x + step, y) - c) / step, long = hypot(up.x, up.y), narrow = abs(out.x * up.y - out.y * up.x) / long
        let open = min(max(p.open * (1 - p.blink), 0), 1)
        let w = (0.27 + (0.235 - 0.27) * open) * show * narrow, h = (0.095 + (0.55 * p.tall - 0.095) * open) * (0.5 + show / 2) * long, r = min(w, h) / 2
        var place = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: atan2(up.x, -up.y))
        return CGPath(roundedRect: .init(x: -w / 2, y: -h / 2, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: &place)
    }
}
