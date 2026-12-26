import Foundation

/// Закладки из CSV и JSON: так их выгружают Raindrop, Pocket и расширения, которые сохраняют закладки из X.
enum BookmarkTable {
    static func parse(_ text: String) -> [BookmarkFile.Item] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        // Файлы из архива X начинаются с «window.YTD.… =».
        let body = trimmed.hasPrefix("window.") ? trimmed.firstIndex(of: "=").map { String(trimmed[trimmed.index(after: $0)...]) } ?? trimmed : trimmed
        let rows: [[String: Any]]
        if let first = body.trimmingCharacters(in: .whitespacesAndNewlines).first, "[{".contains(first) {
            guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { return [] }
            rows = objects(json)
        } else {
            let table = csv(trimmed)
            guard let header = table.first, header.count > 1 else { return [] }
            rows = table.dropFirst().map { row in Dictionary(zip(header, row), uniquingKeysWith: { a, _ in a }) }
        }
        return rows.compactMap(item)
    }

    /// Все объекты, в которых есть ссылка, на любой глубине.
    private static func objects(_ json: Any) -> [[String: Any]] {
        if let list = json as? [Any] { return list.flatMap(objects) }
        guard let object = json as? [String: Any] else { return [] }
        if item(object) != nil { return [object] }
        return object.keys.sorted().flatMap { objects(object[$0]!) }
    }

    private static func item(_ row: [String: Any]) -> BookmarkFile.Item? {
        let fields = Dictionary(row.map { ($0.key.lowercased().filter(\.isLetter), $0.value) }, uniquingKeysWith: { a, _ in a })
        func value(_ names: [String]) -> String? {
            for name in names {
                let text = (fields[name] as? String) ?? (fields[name] as? NSNumber)?.stringValue
                if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
            }
            return nil
        }
        var address = value(["url", "tweeturl", "posturl", "link", "href", "permalink", "expandedurl"])
        if address == nil, let id = value(["tweetid", "postid"]), id.allSatisfy(\.isNumber) { address = "https://x.com/i/status/\(id)" }
        guard let url = address.flatMap(URLTools.normalize) else { return nil }
        let isPost = ["x.com", "twitter.com"].contains(URLTools.host(url)) && url.contains("/status/")
        let author = value(["screenname", "username", "authorusername", "author", "userscreenname", "handle", "authorname"])
        let text = value(["fulltext", "tweettext", "text", "content", "posttext"])
        let title = isPost ? postTitle(author: author, text: text) : value(["title", "name"]) ?? text
        let tags = (fields["tags"] as? [String]) ?? value(["tags"])?.split(whereSeparator: { ",;|".contains($0) }).map(String.init) ?? []
        let folder = value(["folder", "collection", "folderpath"]).map { $0.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0.lowercased() != "unsorted" } } ?? []
        return BookmarkFile.Item(
            url: url, title: title.map { String($0.prefix(250)) } ?? URLTools.host(url), path: folder,
            tags: TagTools.clean(tags + (isPost ? ["x"] : [])), summary: isPost ? String((text ?? "").prefix(500)) : value(["excerpt", "description", "summary"]) ?? "",
            createdAt: value(["bookmarkedat", "bookmarkdate", "created", "createdat", "timeadded", "tweetedat", "postedat", "date"]).flatMap(date), note: value(["note", "notes"]) ?? "")
    }

    static func postTitle(author: String?, text: String?) -> String? {
        let line = (text ?? "").replacingOccurrences(of: "https://t\\.co/\\w+", with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = line.count > 90 ? line.prefix(90).trimmingCharacters(in: .whitespaces) + "…" : line
        let name = author.map { $0.hasPrefix("@") ? $0 : "@" + $0 }
        return [name, short.isEmpty ? nil : short].compactMap { $0 }.joined(separator: ": ").nonEmpty
    }

    static func date(_ text: String) -> Date? {
        if let number = Double(text) { return number > 1e8 ? Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number) : nil }
        if let date = (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE MMM dd HH:mm:ss Z yyyy", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    /// CSV с кавычками, запятыми и переносами строк внутри ячеек. Разделителем бывает и точка с запятой.
    static func csv(_ text: String) -> [[String]] {
        let first = text.prefix { !$0.isNewline }
        let separator: Character = first.count(where: { $0 == ";" }) > first.count(where: { $0 == "," }) ? ";" : first.contains("\t") && !first.contains(",") ? "\t" : ","
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false, index = text.startIndex
        while index < text.endIndex {
            let c = text[index], next = text.index(after: index)
            if quoted {
                if c != "\"" { cell.append(c) } else if next < text.endIndex, text[next] == "\"" { cell.append(c); index = text.index(after: next); continue } else { quoted = false }
            } else if c == "\"", cell.isEmpty { quoted = true }
            else if c == separator { row.append(cell); cell = "" }
            else if c.isNewline { row.append(cell); cell = ""; if row != [""] { rows.append(row) }; row = [] }
            else { cell.append(c) }
            index = next
        }
        row.append(cell)
        if row != [""] { rows.append(row) }
        return rows
    }
}

extension String {
    nonisolated var nonEmpty: String? { isEmpty ? nil : self }
}
