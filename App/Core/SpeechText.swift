import Foundation

/// Всё о надиктованном тексте, что можно посчитать без модели и микрофона.
nonisolated enum SpeechText {
    /// Языки, которые понимает диктовка в Mewshelf.
    /// Сербский пишем латиницей, как весь интерфейс: чат разбирает просьбы только в ней.
    static let languages = ["en", "ru", "uk", "zh", "es", "de", "fr", "sr-Latn"]

    /// На каких языках человек может говорить: языки системы, раскладки клавиатуры и язык Mewshelf. Чем их меньше, тем реже русский путается с украинским.
    static func spoken(system: [String], keyboards: [String], app: String) -> [String] {
        var found: [String] = []
        for code in system + [app] + keyboards {
            let base = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if let known = languages.first(where: { $0.hasPrefix(base) && !base.isEmpty }), !found.contains(known) { found.append(known) }
        }
        return found.isEmpty ? ["en"] : found
    }

    /// Насколько надо быть уверенными, чтобы сменить язык. Короткую русскую фразу легко принять за украинскую и наоборот.
    static func doubt(from old: String, to new: String) -> Float { Set([old, new]) == ["ru", "uk"] ? 0.85 : 0.6 }

    /// Слова в строку. В китайском пробелов между словами нет.
    static func join(_ words: [String]) -> String {
        words.reduce(into: "") { text, word in
            let word = word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let next = word.first else { return }
            if let last = text.last, !isWide(last), !isWide(next) { text += " " }
            text += word
        }
    }

    /// Многоточие модель ставит там, где человек замолчал. В вопросе оно лишнее.
    static func clean(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("...") || text.hasSuffix("…") { text = String(text.dropLast(text.hasSuffix("…") ? 1 : 3)).trimmingCharacters(in: .whitespaces) }
        // Одну фразу в чате пишут без точки. Если предложений несколько, точки остаются.
        for dot in [".", "。"] where text.hasSuffix(dot) && !text.dropLast().contains(where: { ".?!。？！".contains($0) }) { text.removeLast() }
        return text
    }

    /// Надиктованное продолжает то, что уже набрано.
    static func append(_ spoken: String, to draft: String) -> String {
        guard let last = draft.last, let first = spoken.first else { return draft + spoken }
        return draft + (last.isWhitespace || isWide(last) || isWide(first) ? "" : " ") + spoken
    }

    /// Слова Mewshelf, которые модель без подсказки слышит неверно. Проверено на записях: «fasciklu» превращалось в «fast ciklu».
    static let vocabulary = ["sr-Latn": "fascikla, fasciklu, fascikle, fascikli, obeleživač, obeleživače", "de": "Ordner, Lesezeichen"]

    /// Подсказка модели: как пишутся папки, теги и названия вроде Figma. Обычные слова из заголовков только мешают, поэтому из них берём лишь имена на латинице.
    static func hint(folders: [String], tags: [String], titles: [String]) -> (names: String, brands: String) {
        let names = unique((folders + tags.flatMap { $0.split(separator: "/").map(String.init) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let brands = unique(titles.flatMap { $0.split { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") } }.map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter(isBrand))
        return (names.prefix(200).joined(separator: ", "), brands.prefix(200).joined(separator: ", "))
    }

    private static func isBrand(_ word: String) -> Bool {
        word.count > 2 && word.contains(where: \.isUppercase) && word.unicodeScalars.allSatisfy { $0.isASCII }
    }

    private static func unique(_ words: [String]) -> [String] {
        var seen: Set<String> = []
        return words.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Иероглифы и китайские знаки препинания.
    private static func isWide(_ c: Character) -> Bool {
        c.unicodeScalars.first.map { (0x3000...0x303F).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) } ?? false
    }
}
