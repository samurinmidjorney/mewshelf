import Foundation

/// Время в вопросе: «вчера», «за последнюю неделю», «last month». Небольшие модели в датах ошибаются, поэтому частое считаем сами.
enum TimePhrase {
    private enum Unit { case day, week, month, year }
    private static let units: [(Unit, String)] = [
        (.day, "д(?:ень|ня|ней|ні|нів)|days?|天|日"), (.week, "недел\\p{L}*|тиж\\p{L}*|weeks?|周|星期"),
        (.month, "месяц\\p{L}*|місяц\\p{L}*|months?|个?月"), (.year, "год\\p{L}*|лет\\b|рок\\p{L}*|рік|years?|年"),
    ]
    // Не \d: для него и «什» из китайского «что» — цифра.
    /// Без этих слов дату модель выдумала или взяла из прошлого вопроса.
    private static let hints = #"[0-9]|январ|феврал|март|апрел|\bма[йяе]\b|июн|июл|август|сентябр|октябр|ноябр|декабр|січ[ен]|лют|берез|квіт|трав[ен]|черв|лип[ен]|серп|верес|жовт|листопад|груд|\b(?:jan|feb|march|apr|may|june?|july?|aug|sept?|oct|nov|dec)|月|年|周|天|日|давн|раньше|раніше|недел|тиж|месяц|місяц|\bгод|\bрок|\bрік|week|month|year|recent|\bago\b|before|after|since|зим|весн|навесні|осен|восени|summer|winter|autumn"#

    static func mentionsTime(_ question: String) -> Bool { has(question, hints) }

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    private static func number(_ text: String, _ pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    static func period(in question: String, now: Date = .now) -> Range<Date>? {
        var calendar = Calendar(identifier: .gregorian)
        (calendar.timeZone, calendar.firstWeekday) = (Calendar.current.timeZone, Calendar.current.firstWeekday)
        let today = calendar.startOfDay(for: now)
        func day(_ shift: Int) -> Date { calendar.date(byAdding: .day, value: shift, to: today) ?? today }
        func whole(_ unit: Calendar.Component, _ shift: Int) -> Range<Date>? {
            calendar.date(byAdding: unit, value: shift, to: now).flatMap { calendar.dateInterval(of: unit, for: $0) }.map { $0.start..<$0.end }
        }

        if has(question, #"позавчера|поза[ву]чора|day before yesterday|前天"#) { return day(-2)..<day(-1) }
        if has(question, #"\bвчера|\b[ву]чора|yesterday|昨天"#) { return day(-1)..<today }
        if has(question, #"\bсегодня|\bсьогодні|\btoday\b|今天"#) { return today..<day(1) }
        for (unit, name) in units {
            // «За последние 10 дней», «last 3 weeks».
            if let n = number(question, "(?:последн|останн|\\bза|last|past|最近|过去)[^0-9]{0,14}?([0-9]{1,3})\\s*(?:\(name))"), n > 0 {
                return day(1 - n * (unit == .day ? 1 : unit == .week ? 7 : unit == .month ? 30 : 365))..<day(1)
            }
            guard unit != .day else { continue }
            let component: Calendar.Component = unit == .week ? .weekOfYear : unit == .month ? .month : .year
            if has(question, "(?:последн\\p{L}*|останн\\p{L}*|the last|past|最近一?|过去一?)\\s*(?:\(name))|\\bза\\s+(?:\(name))") {
                return day(1 - (unit == .week ? 7 : unit == .month ? 30 : 365))..<day(1)
            }
            if has(question, "(?:прошл\\p{L}*|минул\\p{L}*|\\blast|上个?|去)\\s*(?:\(name))") { return whole(component, -1) }
            if has(question, "(?:эт\\p{L}{1,3}|ц(?:ей|ього|ьому|і)|\\bthis|这个?|今|本)\\s*(?:\(name))|(?:начала|початку|beginning of the|start of the)\\s*(?:\(name))") { return whole(component, 0) }
        }
        if has(question, #"\bнедавно|\bнещодавно|\brecently|\blately|最近"#) { return day(-29)..<day(1) }
        // Время года: последнее, которое уже началось.
        for (pattern, month) in [(#"\bзимой|\b[ву]зимку|\bwinter"#, 12), (#"\bвесной|\bнавесні"#, 3), (#"\bлетом|\b[ву]літку|\bsummer"#, 6), (#"\bосенью|\bвосени|\bautumn"#, 9)] where has(question, pattern) {
            let year = calendar.component(.year, from: now)
            for y in [year, year - 1] {
                guard let start = calendar.date(from: DateComponents(year: y, month: month)), start <= now else { continue }
                return start..<(calendar.date(byAdding: .month, value: 3, to: start) ?? now)
            }
        }
        return nil
    }
}
