import Foundation

enum SortOrder: String, CaseIterable, Identifiable {
    case new, stale, title
    var id: String { rawValue }
    var name: String {
        switch self {
        case .new: tr("Сначала новые")
        case .stale: tr("Давно не открывались")
        case .title: tr("По названию")
        }
    }
}

enum SearchTools {
    /// Русские и украинские окончания: по запросу «шрифтами» должны находиться и «шрифты», и «шрифт».
    private static let ending = try! NSRegularExpression(
        pattern: "(иями|ями|ами|ого|его|ому|ему|ыми|ими|иях|ях|ах|ов|ев|ей|ой|ый|ий|ая|яя|ое|ее|ые|ие|ую|юю|ом|ем|ам|ям|ия|ию|ии|ів|їв|ою|ею|єю|ії|ію|ій|[ыиаяуюеоьйіїє])$")

    static func words(_ query: String) -> [String] {
        query.lowercased().replacingOccurrences(of: "ё", with: "е").split(whereSeparator: \.isWhitespace).map { stem(String($0)) }
    }

    private static let common = "^(сохран|добав|збер|дода|закладк|прошл|последн|минул|останн|как(ой|ая|ие|ую|ое|их)?$|что$|был|есть$|меня$|мо[йияю]|все|всё|всі|мен[іе]$|як(ий|а|і|у|их)?$|щось$|було$|були$|покаж|найди|знайд|сколько|скільки|спис|что-|save|add|bookmark|last$|past$|this$|what|which|have$|had$|were$|was$|did$|with$|from$|that$|about$|show|find|list|many$|much$|there$|the$|and$|any|during$)"

    /// Слова самой темы: без «что», «сохранил» и без слов о времени. «Что я сохранил вчера про шрифты?» → «шрифт».
    static func topic(_ question: String) -> [String] {
        question.replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter && !$0.isNumber && !"-#+".contains($0) }.filter { word in
            // Короткие берём, только если это сокращение: UI, CSS, C++.
            word.count > 3 || isSolid(String(word)) || (word.count > 1 && word.contains { $0.isASCII && $0.isUppercase } && !word.contains { $0.isLowercase })
        }.map { $0.lowercased() }.filter { word in
            TimePhrase.period(in: word) == nil && !TimePhrase.mentionsTime(word) && word.range(of: common, options: .regularExpression) == nil
        }.map(stem)
    }

    static func stem(_ word: String) -> String {
        guard word.count > 3, word.allSatisfy({ ("а"..."я").contains($0) || "іїєґ".contains($0) }) else { return word }
        let range = NSRange(word.startIndex..., in: word)
        guard let match = ending.firstMatch(in: word, range: range), match.range.location >= min(4, word.count - 1) else { return word }
        return (word as NSString).substring(to: match.range.location)
    }

    /// В китайском и японском между словами нет пробелов, поэтому такие слова ищем как часть строки.
    static func isSolid(_ word: String) -> Bool {
        word.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0x20000...0x323AF).contains($0.value) }
    }

    /// Запрос к полнотекстовому индексу. Короткие слова ищем целиком, иначе «go» найдёт почти всё.
    static func match(_ word: String) -> String? {
        let letters = word.filter { $0.isLetter || $0.isNumber }
        guard !letters.isEmpty else { return nil }
        return "\"\(word.replacingOccurrences(of: "\"", with: ""))\"" + (letters.count > 2 ? "*" : "")
    }
}
