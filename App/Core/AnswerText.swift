import Foundation

/// Ответ модели, разобранный на абзацы, заголовки и пункты списка. Разметку внутри строк, например **жирный**, разбирает уже сам чат.
struct AnswerBlock: Equatable {
    enum Kind: Equatable {
        case text, heading
        /// Чем отмечен пункт («•» или «2.») и вложен ли он в другой.
        case item(String, isNested: Bool)
    }
    let kind: Kind
    var text: String

    static func parse(_ answer: String) -> [AnswerBlock] {
        var blocks: [AnswerBlock] = [], isOpen = false, isCode = false
        /// Отступ первого пункта списка: вложенные стоят правее него.
        var base: Int?
        for line in answer.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") { isCode.toggle(); isOpen = false; continue }
            guard !text.isEmpty else { isOpen = false; continue }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if !isCode, let match = text.firstMatch(of: /^(?:([-*•–—])|(\d{1,2})[.)])\s+(.+)$/) {
                if base == nil { base = indent }
                blocks.append(.init(kind: .item(match.2.map { "\($0)." } ?? "•", isNested: indent > (base ?? 0) + 1), text: String(match.3)))
                isOpen = true
            } else if !isCode, let match = text.firstMatch(of: /^#{1,6}\s+(.+?)\s*#*$/) {
                blocks.append(.init(kind: .heading, text: String(match.1).replacingOccurrences(of: "**", with: "")))
                (isOpen, base) = (false, nil)
            } else if isOpen, let last = blocks.last, last.kind == .text || indent > (base ?? 0) {
                blocks[blocks.count - 1].text += "\n" + text
            } else {
                blocks.append(.init(kind: .text, text: text))
                (isOpen, base) = (true, nil)
            }
        }
        return blocks
    }
}
