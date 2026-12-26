import Foundation

/// «А подробнее про вторую?» — какая по счёту закладка из прошлого ответа нужна. Небольшие модели считают плохо, поэтому считаем сами.
enum Pointer {
    private static let forms: [(Int, String)] = [
        (0, #"перв(?:ую|ая|ой|ый|ое|ого|ом)|перш(?:у|а|ої|ий|е|ого)|first|第一"#),
        (1, #"втор(?:ую|ая|ой|ое|ого|ом)|second|第二"#),
        (2, #"треть(?:ю|я|ей|е|его|ем)|третий|трет(?:ю|я|ьої|ій|є)|third|第三"#),
        (3, #"четв[её]рт(?:ую|ая|ой|ый|ое|у|а|ої|ий|е)|fourth|第四"#),
        (4, #"п['’ʼ]?ят(?:ую|ая|ой|ый|ое|у|а|ої|ий|е)|fifth|第五"#),
        (-1, #"последн(?:юю|ей)|останн(?:ю|ьої)|the last one|最后一个"#),
    ]
    /// После числа фраза кончается или идёт слово о самой закладке. «Вторая мировая» — это уже тема.
    private static let after = #"(?=\s*(?:$|[?!.,;:)»？。，]|(?:и|или|й|та|або|чи|and|or|из|із|з|of|one)(?!\p{L})|[个個条篇]|(?:закладк|ссылк|посилан|страниц|сторінк|стать|статт|сайт|link|bookmark|page|site|article)))"#

    /// Номера с нуля в порядке ответа. Пусто, если вопрос не про прошлый ответ.
    static func places(in question: String, count: Int, language: String) -> [Int] {
        guard count > 0, question.split(whereSeparator: \.isWhitespace).count <= 8, !TimePhrase.mentionsTime(question),
              question.range(of: #"сохран|збер[іе]г|добав|дода[вн]|\bsaved?\b|\badded\b|\bсам\p{L}{2}\b|най|保存|添加"#, options: [.regularExpression, .caseInsensitive]) == nil else { return [] }
        // «Друга» по-украински вторая, а по-русски — друг.
        let all = forms + (language == "uk" ? [(1, #"друг(?:у|а|ої|ий|е|ого)"#)] : [])
        let found = all.filter { question.range(of: "(?<!\\p{L})(?:\($0.1))\(after)", options: [.regularExpression, .caseInsensitive]) != nil }.map { $0.0 < 0 ? count - 1 : $0.0 }
        return Set(found).filter { $0 < count }.sorted()
    }
}
