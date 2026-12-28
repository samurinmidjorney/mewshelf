import Foundation
import Testing

/// Ответ модели превращается в абзацы и пункты.
@Suite struct AnswerTextTests {
    private func shape(_ answer: String) -> [String] {
        AnswerBlock.parse(answer).map {
            switch $0.kind {
            case .text: $0.text
            case .heading: "# " + $0.text
            case .item(let mark, let isNested): (isNested ? "  " : "") + mark + " " + $0.text
            }
        }
    }

    @Test func splitsListFromWords() {
        #expect(shape("Вот что есть:\n- Первое\n* Второе\n• Третье\n\nВыбирай.") == ["Вот что есть:", "• Первое", "• Второе", "• Третье", "Выбирай."])
        #expect(shape("1. Раз\n2) Два\n   - Внутри\n3. Три") == ["1. Раз", "2. Два", "  • Внутри", "3. Три"])
        #expect(shape("## Начало ##\nТекст") == ["# Начало", "Текст"])
    }

    @Test func keepsPlainAnswersWhole() {
        #expect(shape("Да.") == ["Да."])
        #expect(shape("Одна строка\nи вторая") == ["Одна строка\nи вторая"])
        #expect(shape("**Важно**: два дня") == ["**Важно**: два дня"])
        #expect(shape("2024. год был хорошим") == ["2024. год был хорошим"])
        #expect(shape("-5 градусов") == ["-5 градусов"])
        #expect(shape("").isEmpty && shape("\n \n").isEmpty)
    }

    @Test func listShiftedAsWholeIsNotNested() {
        #expect(shape("Вот:\n  - Раз\n  - Два\n      - Внутри") == ["Вот:", "• Раз", "• Два", "  • Внутри"])
        #expect(shape("- Раз\n  продолжение\nПосле") == ["• Раз\nпродолжение", "После"])
    }

    @Test func codeKeepsItsLines() {
        #expect(shape("Команда:\n```sh\n- не пункт\nls\n```\nГотово") == ["Команда:", "- не пункт\nls", "Готово"])
    }
}
