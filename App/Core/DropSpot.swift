import AppKit

/// Следит, чтобы подсвечено было одно место и чтобы подсветка гасла вместе с концом перетаскивания.
/// Полагаться на сообщения macOS нельзя: после броска она ещё раз сообщает, где курсор, а при отмене может промолчать.
final class DropWatch {
    static let shared = DropWatch()
    /// Место, над которым сейчас то, что тащат. После броска его нет, поэтому запоздалые сообщения ничего не подсветят.
    private(set) var current: (any DropSpotting)?
    private var task: Task<Void, Never>?
    private let isPressed: () -> Bool

    init(isPressed: @escaping () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }) { self.isPressed = isPressed }

    func start(_ spot: any DropSpotting) {
        if current !== spot { current?.clear() }
        current = spot
        guard task == nil else { return }
        // Кнопку мыши отпустили, значит, перетаскивание кончилось, чем бы оно ни кончилось.
        task = Task { [weak self] in
            while let self, current != nil {
                try? await Task.sleep(for: .seconds(0.1))
                if !isPressed() { stop() }
            }
            self?.task = nil
        }
    }

    func stop() {
        current?.clear()
        current = nil
    }
}

protocol DropSpotting: AnyObject { func clear() }

/// Одно место приёма: куда ляжет то, что над ним держат. nil значит, что сюда положить нельзя или над ним ничего нет.
@Observable
final class DropSpot<Place: Equatable>: DropSpotting {
    private(set) var place: Place?
    @ObservationIgnored private let watch: DropWatch

    init(watch: DropWatch = .shared) { self.watch = watch }

    func enter(_ new: Place?) { watch.start(self); set(new) }
    func move(_ new: Place?) { if watch.current === self { set(new) } }
    func leave() { if watch.current === self { watch.stop() } else { clear() } }
    func clear() { set(nil) }
    /// Без лишних записей: каждая перерисовывает строку.
    private func set(_ new: Place?) { if place != new { place = new } }
}
