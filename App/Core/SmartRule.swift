import Foundation

/// Условия умной папки.
struct SmartRule: Codable, Hashable {
    var matchesAll = true
    var conditions: [Condition] = []

    struct Condition: Codable, Hashable, Identifiable {
        var id = UUID().uuidString
        var field = Field.tag
        var isNot = false
        /// Тег, номер папки, сайт или слова: смотря что выбрано в field.
        var value = ""
        var days = 30
    }

    enum Field: String, Codable, CaseIterable, Identifiable {
        case tag, folder, site, text, added, opened, read, note, untagged, reminder, broken
        var id: String { rawValue }

        enum Value { case tag, folder, text, days, none }
        var value: Value {
            switch self {
            case .tag: .tag
            case .folder: .folder
            case .site, .text: .text
            case .added, .opened: .days
            default: .none
            }
        }

        var name: String {
            switch self {
            case .tag: tr("Тег")
            case .folder: tr("Папка")
            case .site: tr("Сайт")
            case .text: tr("Текст")
            case .added: tr("Добавлена")
            case .opened: tr("Открыта")
            case .read: tr("Прочитана")
            case .note: tr("Заметки")
            case .untagged: tr("Без тегов")
            case .reminder: tr("Напоминание")
            case .broken: tr("Не открывается")
            }
        }

        /// Слова для выбора «да» и «нет»: свои для каждого условия, чтобы строка читалась как фраза.
        func choice(isNot: Bool) -> String {
            switch self {
            case .tag, .folder: isNot ? tr("это не") : tr("это")
            case .site, .text: isNot ? tr("не содержит") : tr("содержит")
            case .added, .opened: isNot ? tr("не за последние") : tr("за последние")
            case .note, .reminder: isNot ? tr("нет") : tr("есть")
            default: isNot ? tr("нет") : tr("да")
            }
        }
    }

    /// Незаполненные условия не считаем, иначе новая папка сразу показала бы всё или ничего.
    var ready: [Condition] { conditions.filter { [.days, .none].contains($0.field.value) || !$0.value.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// inside отвечает, лежит ли закладка в папке или её подпапках.
    func matches(_ b: Bookmark, now: Date = .now, inside: (Bookmark, String) -> Bool) -> Bool {
        let conditions = ready
        guard !conditions.isEmpty else { return false }
        func check(_ c: Condition) -> Bool { Self.holds(c, b, now, inside) != c.isNot }
        return matchesAll ? conditions.allSatisfy(check) : conditions.contains(where: check)
    }

    private static func holds(_ c: Condition, _ b: Bookmark, _ now: Date, _ inside: (Bookmark, String) -> Bool) -> Bool {
        let edge = now.addingTimeInterval(-Double(c.days) * 86400)
        switch c.field {
        case .tag: return TagTools.clean(c.value).map { tag in b.tags.contains { TagTools.isInside($0, tag) } } ?? false
        case .folder: return inside(b, c.value)
        case .site: return b.host.localizedCaseInsensitiveContains(c.value.trimmingCharacters(in: .whitespaces))
        case .text:
            let text = ([b.title, b.summary, b.note, b.url] + b.highlights.map(\.text)).joined(separator: "\n")
            return SearchTools.words(c.value).allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        case .added: return b.createdAt >= edge
        case .opened: return b.openedAt.map { $0 >= edge } ?? false
        case .read: return b.readAt != nil
        case .note: return !b.note.isEmpty || !b.highlights.isEmpty
        case .untagged: return b.tags.isEmpty
        case .reminder: return b.remindAt != nil
        case .broken: return b.linkError != nil
        }
    }
}
