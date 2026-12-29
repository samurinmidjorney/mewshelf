import Foundation

/// Месяц для выбора дня. Недель всегда шесть, поэтому окно не прыгает, когда листаешь.
struct MonthGrid: Equatable {
    let calendar: Calendar, start: Date

    init(around date: Date, calendar: Calendar = .current, language: String = AppLanguage.current) {
        var own = calendar
        own.locale = Locale(identifier: language)
        // Названия на языке Mewshelf, а неделя начинается так, как настроено в macOS.
        own.firstWeekday = calendar.firstWeekday
        (self.calendar, start) = (own, own.dateInterval(of: .month, for: date)?.start ?? date)
    }

    private init(calendar: Calendar, start: Date) { (self.calendar, self.start) = (calendar, start) }

    func moved(by months: Int) -> MonthGrid { MonthGrid(calendar: calendar, start: calendar.date(byAdding: .month, value: months, to: start) ?? start) }

    /// «Декабрь 2026»: без «г.» в конце.
    var title: String {
        let name = start.formatted(Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone).month(.wide).year()).replacing(/\s[гр]\.$/, with: "")
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    var weekdays: [String] {
        let names = calendar.shortStandaloneWeekdaySymbols
        return names.indices.map { names[($0 + calendar.firstWeekday - 1) % names.count] }.map { $0.prefix(1).uppercased() + $0.dropFirst().trimmingCharacters(in: ["."]) }
    }

    /// Начинается с последних дней прошлого месяца и заканчивается первыми днями следующего.
    var weeks: [[Date]] {
        let before = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        return (0..<6).map { week in (0..<7).compactMap { calendar.date(byAdding: .day, value: week * 7 + $0 - before, to: start) } }
    }

    func contains(_ day: Date) -> Bool { calendar.isDate(day, equalTo: start, toGranularity: .month) }
}

/// Время напоминания: час остаётся прежним, когда меняется день, и никогда не оказывается в прошлом.
enum RemindTime {
    private static let step = 30

    static func move(_ date: Date, to day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        guard let moved = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day), moved > now else {
            return next(after: now, calendar: calendar)
        }
        return moved
    }

    /// На полчаса раньше или позже, ровно по часам: 9:10 → 9:30. За пределы дня и в прошлое не уходит.
    static func shift(_ date: Date, later: Bool, now: Date = .now, calendar: Calendar = .current) -> Date? {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let new = later ? (minute / step + 1) * step : (minute + step - 1) / step * step - step
        guard (0..<24 * 60).contains(new), let moved = calendar.date(bySettingHour: new / 60, minute: new % 60, second: 0, of: date), moved > now else { return nil }
        return moved
    }

    /// Ближайшие полчаса.
    private static func next(after now: Date, calendar: Calendar) -> Date {
        let minute = calendar.component(.minute, from: now), whole = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        return calendar.date(byAdding: .minute, value: step - minute % step, to: whole) ?? now
    }
}
