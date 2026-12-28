import Foundation

enum URLTools {
    private static let trackers: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "ysclid", "twclid", "ttclid",
        "igshid", "igsh", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "vero_id", "oly_enc_id", "oly_anon_id",
    ]

    /// Приводит адрес к одному виду, чтобы одинаковые страницы не сохранялись дважды.
    static func normalize(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if text.range(of: "^[a-zA-Z][a-zA-Z0-9+.-]*:", options: .regularExpression) == nil
            || text.range(of: "^[^/:]+\\.[^/:]+:[0-9]+", options: .regularExpression) != nil {
            text = "https://" + text
        }
        guard var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parts.host?.lowercased(),
              host.contains(".") || host == "localhost", parts.user == nil, parts.password == nil else { return nil }
        parts.scheme = scheme
        parts.host = host
        if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) { parts.port = nil }
        if let items = parts.percentEncodedQueryItems {
            let kept = items.filter { !$0.name.lowercased().hasPrefix("utm_") && !trackers.contains($0.name.lowercased()) }
            parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        }
        // Якорь оставляем, только если на нём держится страница: #/route, #inbox/42, #gid=5, #-100123. Ссылку на заголовок убираем.
        if let fragment = parts.fragment {
            let own = fragment.components(separatedBy: ":~:")[0]
            if own.range(of: #"[/=!&?@]|^-?\d+(_\d+)?$"#, options: .regularExpression) == nil { parts.fragment = nil }
            else if own != fragment { parts.fragment = own }
        }
        settle(&parts)
        if parts.path.isEmpty { parts.path = "/" }
        return parts.string
    }

    /// Текст, в котором нет ничего, кроме адресов. Письмо или статью со ссылкой внутри не берём.
    static func onlyLinks(_ text: String) -> String? {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard (1...200).contains(parts.count), parts.allSatisfy({ $0.range(of: "^(https?://|www\\.)", options: [.regularExpression, .caseInsensitive]) != nil && normalize($0) != nil }) else { return nil }
        return parts.joined(separator: "\n")
    }

    /// Записывает адрес так же, как его записал бы браузер. Иначе Chrome и Mewshelf вечно считали бы одну страницу двумя.
    private static func settle(_ parts: inout URLComponents) {
        if let query = parts.percentEncodedQuery, query.contains("'") { parts.percentEncodedQuery = query.replacingOccurrences(of: "'", with: "%27") }
        let path = parts.percentEncodedPath
        guard path.contains("/.") else { return }
        var kept: [Substring] = []
        let steps = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        for (i, step) in steps.enumerated() {
            let isLast = i == steps.count - 1
            switch step {
            case ".": if isLast { kept.append("") }
            case "..": _ = kept.popLast(); if isLast { kept.append("") }
            default: kept.append(step)
            }
        }
        parts.percentEncodedPath = "/" + kept.joined(separator: "/")
    }

    /// Ключ для поиска дублей: без протокола, www и косой черты в конце.
    static func key(_ url: String) -> String {
        guard var parts = URLComponents(string: url) else { return url }
        parts.scheme = nil
        if let host = parts.host, host.hasPrefix("www.") { parts.host = String(host.dropFirst(4)) }
        // Пост в X один, как бы его ни назвали: twitter.com/bob/status/5, x.com/i/status/5?s=46.
        if let host = parts.host, ["x.com", "twitter.com", "mobile.twitter.com", "mobile.x.com"].contains(host),
           let id = parts.path.firstMatch(of: /^\/[^\/]+\/status(?:es)?\/(\d+)/)?.1 { return "//x.com/status/\(id)" }
        settle(&parts)
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.string ?? url
    }

    /// Пост в X, если смотреть на ключ.
    static func isPost(_ key: String) -> Bool { key.hasPrefix("//x.com/status/") }

    static func host(_ url: String) -> String {
        let host = URLComponents(string: url)?.host ?? url
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Площадки, где у каждого своё место: сколько первых частей адреса его определяют.
    private static let shared = ["github.com": 2, "gitlab.com": 2, "codeberg.org": 2, "bitbucket.org": 2, "huggingface.co": 2, "reddit.com": 2, "npmjs.com": 2,
                                 "medium.com": 1, "x.com": 1, "twitter.com": 1, "t.me": 1, "youtube.com": 1, "instagram.com": 1, "notion.so": 1, "producthunt.com": 2]
    static func isShared(_ host: String) -> Bool { shared[host] != nil }

    /// Страница того же сайта. На GitHub и подобных площадках сайт — это один проект, а не всё подряд.
    static func isSameSite(_ url: String, as own: String) -> Bool {
        let (a, b) = (host(url).lowercased(), host(own).lowercased())
        guard !b.isEmpty, a == b || a.hasSuffix("." + b), ["http", "https"].contains(URLComponents(string: url)?.scheme?.lowercased() ?? "") else { return false }
        guard let depth = shared[b] else { return true }
        func parts(_ url: String) -> [String] { (URL(string: url)?.path() ?? "").lowercased().split(separator: "/").map(String.init) }
        let home = parts(own), count = min(["spaces", "datasets", "models"].contains(home.first ?? "") ? depth + 1 : depth, home.count)
        return a == b && parts(url).prefix(count) == home.prefix(count)
    }

    /// Находит все адреса в произвольном тексте.
    static func extract(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let words = line.split(whereSeparator: \.isWhitespace).map { bare(String($0)) }.filter { !$0.isEmpty }
            // «README.md» посреди фразы не адрес. А строка из одних адресов без https:// подходит.
            let onlyLinks = words.allSatisfy(isAddress)
            return words.filter { isAddress($0) && (onlyLinks || $0.contains("/") || $0.lowercased().hasPrefix("www.")) }.compactMap(normalize)
        }.filter { seen.insert(key($0)).inserted }
    }

    /// Похоже ли слово на адрес: с https:// или с настоящим именем сайта, а не «3.5» и «т.е».
    private static func isAddress(_ word: String) -> Bool {
        if word.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil { return normalize(word) != nil }
        guard let url = normalize(word), let host = URLComponents(string: url)?.host else { return false }
        return host.split(separator: ".").last.map { $0.count > 1 && $0.contains(where: \.isLetter) } == true
    }

    /// Убирает вокруг адреса кавычки, скобки и точку в конце фразы. Скобка, которая открыта внутри адреса, остаётся.
    private static func bare(_ word: String) -> String {
        var word = word
        // [Название](https://a.com) и «Ссылка:https://a.com».
        if let start = word.range(of: #"(?<![\w./=%?&])https?://"#, options: [.regularExpression, .caseInsensitive]) { word = String(word[start.lowerBound...]) }
        while let first = word.first, "<>\"'«»“”„‘’([{,;".contains(first) { word.removeFirst() }
        while let last = word.last {
            if last == ")", word.count(where: { $0 == "(" }) >= word.count(where: { $0 == ")" }) { break }
            guard "<>\"'«»“”„‘’)]},;.!?:…".contains(last) else { break }
            word.removeLast()
        }
        return word
    }
}
