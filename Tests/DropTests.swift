import Foundation
import Testing

/// Подсветка при перетаскивании: одна на всё окно и гаснет вместе с концом перетаскивания.
struct DropTests {
    /// Кнопка мыши, которой управляет тест.
    final class Mouse { var isPressed = true }

    static func make() -> (Mouse, DropWatch) {
        let mouse = Mouse()
        return (mouse, DropWatch { mouse.isPressed })
    }

    @Test func lightsOnePlaceAtATime() {
        let (_, watch) = Self.make(), a = DropSpot<Int>(watch: watch), b = DropSpot<Int>(watch: watch)
        a.enter(1)
        #expect(a.place == 1)
        a.move(2)
        #expect(a.place == 2)
        // О новом месте macOS сообщает и до ухода с прежнего, и после.
        b.enter(3)
        #expect(a.place == nil && b.place == 3)
        a.leave()
        #expect(b.place == 3)
        b.leave()
        #expect(b.place == nil && watch.current == nil)
    }

    @Test func ignoresReportsAfterTheDrop() {
        let (_, watch) = Self.make(), spot = DropSpot<Int>(watch: watch)
        spot.enter(1)
        spot.leave()
        // После броска macOS ещё раз сообщает, где курсор: линия не возвращается.
        spot.move(1)
        #expect(spot.place == nil)
        spot.enter(2)
        #expect(spot.place == 2)
    }

    @Test func goesOutWhenTheButtonIsReleased() async throws {
        let (mouse, watch) = Self.make(), spot = DropSpot<Int>(watch: watch)
        spot.enter(1)
        try await Task.sleep(for: .seconds(0.3))
        #expect(spot.place == 1)
        // Отмена: ни ухода, ни броска macOS не прислала.
        mouse.isPressed = false
        for _ in 0..<40 where spot.place != nil { try await Task.sleep(for: .seconds(0.05)) }
        #expect(spot.place == nil && watch.current == nil)
        // Следующее перетаскивание работает как обычно и гаснет так же.
        mouse.isPressed = true
        spot.enter(2)
        try await Task.sleep(for: .seconds(0.3))
        #expect(spot.place == 2)
        mouse.isPressed = false
        for _ in 0..<40 where spot.place != nil { try await Task.sleep(for: .seconds(0.05)) }
        #expect(spot.place == nil)
    }
}
