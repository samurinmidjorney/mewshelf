import Foundation

/// Время в вопросе: «вчера», «за последнюю неделю», «last month». Небольшие модели в датах ошибаются, поэтому частое считаем сами.
enum TimePhrase {
    private enum Unit { case day, week, month, year }
    private static let units: [(Unit, String)] = [
        (.day, "д(?:ень|ня|ней|ні|нів)|days?|天|日|d[ií]as?\\b|tagen?\\b|jours?\\b|dana?\\b"),
        (.week, "недел\\p{L}*|тиж\\p{L}*|weeks?|周|星期|semanas?|wochen?|semaines?|nedelj\\p{L}*|sedmic\\p{L}*"),
        (.month, "месяц\\p{L}*|місяц\\p{L}*|months?|个?月|mes(?:es)?\\b|monat\\p{L}*|mois\\b|mesec\\p{L}*"),
        (.year, "год\\p{L}*|лет\\b|рок\\p{L}*|рік|years?|年|años?\\b|jahr\\p{L}*|(?<!\\bthis )(?<!\\blast )(?<!\\bpast )\\bans?\\b|années?\\b|godin\\p{L}*"),
    ]
    // Не \d: для него и «什» из китайского «что» — цифра.
    /// Без этих слов дату модель выдумала или взяла из прошлого вопроса.
    private static let hints = #"[0-9]|январ|феврал|март|апрел|\bма[йяе]\b|июн|июл|август|сентябр|октябр|ноябр|декабр|січ[ен]|лют|берез|квіт|трав[ен]|черв|лип[ен]|серп|верес|жовт|листопад|груд|\b(?:jan(?:uary)?|feb(?:ruary)?|march|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b|月|年|周|天|日|давн|раньше|раніше|недел|тиж|месяц|місяц|\bгод|\bрок|\bрік|week|month|year|recent|\bago\b|before|after|since|зим|весн|навесні|осен|восени|summer|winter|autumn"# + "|" + others

    /// Испанский, немецкий, французский, сербский. «Mes» по-французски «мои», «hier» по-немецки «здесь», «été» ещё и «был»: такие слова берём только с соседями.
    private static let others = [
        #"\b(?:enero|febrero|marzo|abril|junio|julio|agosto|sep?tiembre|octubre|noviembre|diciembre)\b|semana|\bmeses\b|\bmes\s+(?:pasado|anterior|de)\b|\b(?:este|del|al|un|último|pasado|cada)\s+mes\b|\baños?\b|\bd[ií]as?\b|\breciente|\bantes\b|\bdespués\b|\b(?:invierno|verano|otoño)\b|(?:en|desde|mes de) mayo\b"#,
        #"\b(?:januar|februar|märz|mai|juni|juli|oktober|dezember)\b|woche|monat|\bjahr|\btagen?\b|\bfrüher\b|\bkürzlich|\bneulich|\bsommer\b|\bherbst\b"#,
        #"\b(?:janvier|février|avril|mai|juin|juillet|août|septembre|octobre|novembre|décembre)\b|semaine|\bmois\b|\bannées?\b|\bans\b|l['’]an\s+dernier|(?<!à )\bjours?\b|\brécen|\bavant\b(?!-)|\baprès\b|\bdepuis\b|\bhiver\b|\bautomne\b|\b(?:en|depuis|fin|début|mois de) mars\b"#,
        #"\b(?:(?:januar|februar|april)(?:a|u)?|mart[au]|maj[au]?|jun[au]|jul[au]|avgust[au]?|(?:septemb|oktob|novemb|decemb)(?:ar|r[au]))\b|nedelj|sedmic|mesec|godin|\bnedavno\b|\branije\b|\bprošl|\b(?:zimus|letos|jesenas)\b"#,
    ].joined(separator: "|")

    /// «Mars» и «mayo» сами по себе: планета и майонез. Месяц это только с предлогом, поэтому убираем их вместе.
    static func withoutMonths(_ question: String) -> String {
        question.replacingOccurrences(of: #"\b(?:en|depuis|fin|début|mois de) mars\b|\b(?:en|desde|mes de) mayo\b"#, with: " ", options: [.regularExpression, .caseInsensitive])
    }

    static func mentionsTime(_ question: String) -> Bool { has(question, hints) }

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    private static func number(_ text: String, _ pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    /// По-французски «вчера», а по-немецки «здесь».
    private static func isHier(_ question: String) -> Bool {
        has(question, #"\bhier\b"#) && !has(question, #"\b(?:ist|sind|gibt|was|wie|wo|und|der|die|das|den|ein|eine|ich|es|habe|über|zu|von|alle|alles|mir|bitte)\b"#)
    }

    static func period(in question: String, now: Date = .now) -> Range<Date>? {
        var calendar = Calendar(identifier: .gregorian)
        (calendar.timeZone, calendar.firstWeekday) = (Calendar.current.timeZone, Calendar.current.firstWeekday)
        let today = calendar.startOfDay(for: now)
        func day(_ shift: Int) -> Date { calendar.date(byAdding: .day, value: shift, to: today) ?? today }
        func whole(_ unit: Calendar.Component, _ shift: Int) -> Range<Date>? {
            calendar.date(byAdding: unit, value: shift, to: now).flatMap { calendar.dateInterval(of: unit, for: $0) }.map { $0.start..<$0.end }
        }

        if has(question, #"позавчера|поза[ву]чора|day before yesterday|前天|\banteayer|\bantes de ayer|\bvorgestern|\bavant-hier|\bprekju[čc]e"#) { return day(-2)..<day(-1) }
        if has(question, #"\bвчера|\b[ву]чора|yesterday|昨天|\bayer\b|\bgestern\b|\bju[čc]er?\b"#) || isHier(question) { return day(-1)..<today }
        if has(question, #"\bсегодня|\bсьогодні|\btoday\b|今天|\bhoy\b|\bheute\b|\baujourd['’]hui|\bdanas\b"#) { return today..<day(1) }
        for (unit, name) in units {
            // «За последние 10 дней», «last 3 weeks».
            if let n = number(question, "(?:последн|останн|\\bза|last|past|最近|过去|últim|letzt|vergangen|derni|poslednj|zadnj)[^0-9]{0,14}?([0-9]{1,3})\\s*(?:\(name))")
                // «Les 10 derniers jours»: число стоит впереди.
                ?? number(question, "([0-9]{1,3})\\s+derni[eè]re?s\\s+(?:\(name))"), n > 0 {
                return day(1 - n * (unit == .day ? 1 : unit == .week ? 7 : unit == .month ? 30 : 365))..<day(1)
            }
            guard unit != .day else { continue }
            let component: Calendar.Component = unit == .week ? .weekOfYear : unit == .month ? .month : .year
            if has(question, "(?:последн\\p{L}*|останн\\p{L}*|the last|past|最近一?|过去一?|últim[oa]|\\b(?:la|le) derni[eè]re?|(?:poslednj|zadnj)\\p{L}{1,2})\\s*(?:\(name))|\\bза\\s+(?:\(name))") {
                return day(1 - (unit == .week ? 7 : unit == .month ? 30 : 365))..<day(1)
            }
            if has(question, "(?:прошл\\p{L}*|минул\\p{L}*|\\blast|上个?|去|\\bpasad[oa]|\\b(?:letzte|vergangene|vorige)[nrms]?|\\bprošl\\p{L}{1,2}|\\bprosl\\p{L}{1,2})\\s*(?:\(name))|(?:\(name))\\s+(?:pasad[oa]|anterior|derni[eè]re?|pass[ée]e?)\\b") { return whole(component, -1) }
            if has(question, "(?:эт\\p{L}{1,3}|ц(?:ей|ього|ьому|і)|\\bthis|这个?|今|本|\\best[ea]|\\bdiese[nrms]?|\\bce(?:tte|t)?|\\bov(?:aj|og|om|e|a|u))\\s*(?:\(name))|(?:начала|початку|beginning of the|start of the|principios? de(?:l| la)?|anfang de[rs]|début de (?:la |l['’])|début du|po[čc]etka)\\s*(?:\(name))") { return whole(component, 0) }
        }
        if has(question, #"\bнедавно|\bнещодавно|\brecently|\blately|最近|\brecientemente|\búltimamente|\bhace poco|\bkürzlich|\bneulich|\brécemment|\bdernièrement|\bnedavno"#) { return day(-29)..<day(1) }
        // Время года: последнее, которое уже началось.
        for (pattern, month) in [(#"\bзимой|\b[ву]зимку|\bwinter|\b(?:en|este) invierno|\binvierno pasado|\b(?:en|cet) hiver|l['’]hiver dernier|\bzimus\b"#, 12), (#"\bвесной|\bнавесні|\b(?:en|esta) primavera|\bprimavera pasada|\b(?:im|diesen|letzten) (?:frühling|frühjahr)|\b(?:au|ce) printemps|\bprintemps dernier|\bprole[ćt]os\b"#, 3), (#"\bлетом|\b[ву]літку|\bsummer|\b(?:en|este) verano|\bverano pasado|\b(?:im|diesen|letzten) sommer|\b(?:en|cet) été|l['’]été dernier|\bletos\b"#, 6), (#"\bосенью|\bвосени|\bautumn|\b(?:en|este) otoño|\botoño pasado|\b(?:im|diesen|letzten) herbst|\b(?:en|cet) automne|l['’]automne dernier|\bjesenas\b"#, 9)] where has(question, pattern) {
            let year = calendar.component(.year, from: now)
            for y in [year, year - 1] {
                guard let start = calendar.date(from: DateComponents(year: y, month: month)), start <= now else { continue }
                return start..<(calendar.date(byAdding: .month, value: 3, to: start) ?? now)
            }
        }
        return nil
    }
}
