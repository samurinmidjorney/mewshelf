import Foundation
import NaturalLanguage

/// Ключ перевода: русский текст. Переводы лежат в Localizable.xcstrings.
nonisolated func tr(_ text: String.LocalizationValue) -> String { String(localized: text) }

/// Тот же перевод, но на выбранном языке, а не на языке интерфейса.
nonisolated func tr(_ text: String.LocalizationValue, in language: String) -> String {
    guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { return tr(text) }
    return String(localized: text, bundle: bundle)
}

/// Переводит причину ошибки, которая хранится в базе по-русски: «Сайт ответил ошибкой 403».
nonisolated func trStored(_ text: String) -> String {
    guard let range = text.range(of: "[0-9]+", options: .regularExpression), let number = Int(text[range]) else { return NSLocalizedString(text, comment: "") }
    let key = text.replacingCharacters(in: range, with: "%lld"), format = NSLocalizedString(key, comment: "")
    return format == key ? text : String(format: format, number)
}

enum AppLanguage {
    static let all = [("ru", "Русский"), ("en", "English"), ("uk", "Українська"), ("zh-Hans", "简体中文")]
    static var current: String { Bundle.main.preferredLocalizations.first ?? "en" }

    /// Язык разговора: последний вопрос, по которому он ясен. По слову вроде «UI» язык не понять, тогда смотрим на вопросы раньше.
    static func spoken(in questions: [String]) -> String {
        for question in questions.reversed() {
            let isLatin = question.unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || $0.value < 0x250 }
            if isLatin, question.split(whereSeparator: \.isWhitespace).count < 3 { continue }
            // «Перемести папку Icons в Home»: названия на латинице сбивают с толку. Русский от украинского отличают буквы.
            if let cyrillic = cyrillic(question) { return cyrillic }
            let recognizer = NLLanguageRecognizer()
            recognizer.languageConstraints = [.russian, .ukrainian, .english, .simplifiedChinese]
            recognizer.processString(question)
            if let found = recognizer.dominantLanguage?.rawValue, all.contains(where: { $0.0 == found }) { return found }
        }
        return current
    }

    private static func cyrillic(_ text: String) -> String? {
        let words = text.lowercased().split { !$0.isLetter }.filter { $0.unicodeScalars.allSatisfy { (0x400...0x52F).contains($0.value) } }
        guard words.count > 1 else { return nil }
        if words.contains(where: { $0.contains { "іїєґ".contains($0) } }) { return "uk" }
        if words.contains(where: { $0.contains { "ыэъё".contains($0) } }) { return "ru" }
        // Просьбы короткие, и распознавание ошибается: «Перемести папку» оно считает украинским. Узнаём их по глаголу.
        func has(_ stems: [String]) -> Bool { words.contains { w in stems.contains { w.hasPrefix($0) } } }
        if has(["созда", "сдела", "удал", "убер", "перемест", "перелож", "полож", "найд", "добав", "откро", "сохран", "напомн", "отмет", "постав", "зайд", "провер"]) { return "ru" }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.russian, .ukrainian]
        recognizer.processString(words.joined(separator: " "))
        // Букв, которые есть только в одном из языков, нет: украинский берём, лишь если он почти наверняка.
        return (recognizer.languageHypotheses(withMaximum: 2)[.ukrainian] ?? 0) > 0.9 ? "uk" : "ru"
    }

    /// Как назвать модели язык ответа. Вопрос может быть и на языке, которого в Mewshelf нет.
    static func forAnswer(to questions: [String]) -> String {
        let last = questions.last ?? "", language = spoken(in: questions)
        guard language == "en", last.split(whereSeparator: \.isWhitespace).count > 2, NLLanguageRecognizer.dominantLanguage(for: last) != .english else { return name(language) }
        return "the language of the question"
    }

    /// Название языка для запросов к модели.
    static var forModel: String { name(current) }
    static func name(_ language: String) -> String {
        switch language {
        case "ru": "Russian"
        case "uk": "Ukrainian"
        case "zh-Hans": "Simplified Chinese"
        default: "English"
        }
    }

    /// Язык, с которым Mewshelf запустился. Читаем при запуске, пока его не успели поменять.
    static let launched = chosen

    /// Пустая строка означает язык системы. Новый язык включается после перезапуска.
    static var chosen: String {
        get { (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String])?.first ?? "" }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") } else { UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
        }
    }
}
