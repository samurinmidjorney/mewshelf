import Foundation

/// Панели по бокам окна. Ширину меняет человек, здесь только границы.
enum Panel: String, CaseIterable {
    case sidebar, history, details

    /// Пока человек ничего не менял, панели одинаковые.
    static let normal: CGFloat = 304
    /// Между панелями и от края окна.
    static let gap: CGFloat = 8

    var limits: ClosedRange<CGFloat> {
        switch self {
        case .sidebar: 224...448
        case .history: 208...448
        case .details: 280...448
        }
    }

    /// Ширина панелей в окне. Если всем места не хватает, панели сужаются до своих границ, чтобы середина не стала меньше centre.
    static func fit(_ panels: [Panel], _ wanted: [Panel: CGFloat], total: CGFloat, centre: CGFloat) -> [Panel: CGFloat] {
        var widths = Dictionary(uniqueKeysWithValues: panels.map { ($0, min(max(wanted[$0] ?? normal, $0.limits.lowerBound), $0.limits.upperBound)) })
        let over = widths.values.reduce(0, +) - space(panels, total: total, centre: centre)
        let room = panels.reduce(0) { $0 + widths[$1]! - $1.limits.lowerBound }
        guard over > 0, room > 0 else { return widths }
        for panel in panels { widths[panel]! -= min(1, over / room) * (widths[panel]! - panel.limits.lowerBound) }
        return widths.mapValues { $0.rounded(.down) }
    }

    /// Сколько места есть для всех панелей вместе.
    private static func space(_ panels: [Panel], total: CGFloat, centre: CGFloat) -> CGFloat { total - gap * CGFloat(panels.count + 2) - centre }

    /// Новая ширина, пока человек тянет край: остальные панели стоят на месте, меняется только середина.
    static func drag(_ panel: Panel, to width: CGFloat, _ widths: [Panel: CGFloat], total: CGFloat, centre: CGFloat) -> CGFloat {
        let others = widths.filter { $0.key != panel }.values.reduce(0, +)
        let most = min(panel.limits.upperBound, space(Array(widths.keys), total: total, centre: centre) - others)
        return max(panel.limits.lowerBound, min(width, most)).rounded()
    }
}

/// Группы по дням, как в почте: сегодня, вчера, неделя, месяц, а дальше по месяцам.
enum DayGroups {
    struct Group<Item> { var title: String, items: [Item] }

    static func make<Item>(_ items: [Item], now: Date = .now, calendar: Calendar = .current, date: (Item) -> Date) -> [Group<Item>] {
        let today = calendar.startOfDay(for: now)
        func title(_ day: Date) -> String {
            switch calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: today).day ?? 0 {
            case ...0: return tr("Сегодня")
            case 1: return tr("Вчера")
            case 2..<7: return tr("Последние 7 дней")
            case 7..<30: return tr("Последние 30 дней")
            default:
                let format = calendar.isDate(day, equalTo: now, toGranularity: .year) ? Date.FormatStyle(calendar: calendar).month(.wide) : Date.FormatStyle(calendar: calendar).month(.wide).year()
                let name = day.formatted(format.locale(Locale(identifier: AppLanguage.current)))
                return name.prefix(1).uppercased() + name.dropFirst()
            }
        }
        var groups: [Group<Item>] = []
        for item in items {
            let title = title(date(item))
            if groups.last?.title == title { groups[groups.count - 1].items.append(item) } else { groups.append(.init(title: title, items: [item])) }
        }
        return groups
    }
}
