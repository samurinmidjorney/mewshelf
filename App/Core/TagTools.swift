import Foundation

struct TagMerge: Identifiable, Hashable {
    var keep: String
    var merge: [String]
    var reason: String
    var id: String { keep }
}

enum TagTools {
    static func clean(_ tag: String) -> String? {
        let ends = CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines)
        // Решётку убираем только спереди: «#дизайн» это «дизайн», а «C#» остаётся собой.
        let bare = tag.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: ends).drop { $0 == "#" }
        let text = bare.trimmingCharacters(in: ends)
            .lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Косая черта вкладывает один тег в другой: «дизайн/иконки».
            .split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "/")
        return text.isEmpty || text.count > 60 ? nil : text
    }

    /// Сам тег или вложенный в него.
    static func isInside(_ tag: String, _ parent: String) -> Bool { tag == parent || tag.hasPrefix(parent + "/") }

    /// «a/b/c» → «a», «a/b», «a/b/c»
    static func chain(_ tag: String) -> [String] {
        var result: [String] = []
        for part in tag.split(separator: "/") { result.append(result.last.map { "\($0)/\(part)" } ?? String(part)) }
        return result
    }

    static func name(_ tag: String) -> String { tag.split(separator: "/").last.map(String.init) ?? tag }

    static func unique(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.filter { seen.insert($0).inserted }
    }

    static func clean(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.compactMap(clean).filter { seen.insert($0).inserted }
    }

    /// Теги, которые отличаются только пробелами, дефисами или окончанием множественного числа.
    static func obviousDuplicates(_ counts: [String: Int]) -> [TagMerge] {
        func stem(_ tag: String) -> String {
            var s = tag.filter { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "#" || $0 == "/" }
            if s.count > 4, s.allSatisfy(\.isASCII), s.hasSuffix("s"), !s.hasSuffix("ss") { s.removeLast() }
            return s.isEmpty ? tag : s
        }
        return Dictionary(grouping: counts.keys, by: stem).values.filter { $0.count > 1 }.map { group in
            let sorted = group.sorted { (counts[$0]!, $1) > (counts[$1]!, $0) }
            return TagMerge(keep: sorted[0], merge: Array(sorted.dropFirst()), reason: tr("Отличаются только написанием"))
        }.sorted { $0.keep < $1.keep }
    }

    /// Оставляет из ответа модели только то, что можно безопасно применить.
    static func validate(_ merges: [TagMerge], existing: Set<String>) -> [TagMerge] {
        var used = Set<String>()
        return merges.compactMap { item in
            guard let keep = clean(item.keep), existing.contains(keep), !used.contains(keep) else { return nil }
            let merge = clean(item.merge).filter { existing.contains($0) && $0 != keep && !used.contains($0) }
            guard !merge.isEmpty else { return nil }
            used.formUnion(merge + [keep])
            return TagMerge(keep: keep, merge: merge, reason: item.reason)
        }
    }
}
