import Foundation

/// Формат, в котором закладки выгружают браузеры и Raindrop (Netscape HTML).
enum BookmarkFile {
    struct Item: Equatable {
        var url: String
        var title: String
        var path: [String]
        var tags: [String]
        var summary: String
        var createdAt: Date?
        var note = ""
    }

    /// Служебные папки браузеров: их содержимое поднимаем на уровень выше.
    private static let wrappers: Set<String> = [
        "bookmarks bar", "bookmarks", "other bookmarks", "mobile bookmarks", "favorites bar", "favorites",
        "панель закладок", "закладки", "другие закладки", "мобильные закладки", "избранное", "unsorted", "bookmarks menu",
        "bookmarks toolbar", "favourites", "інші закладки", "закладки на мобільному", "обране",
        "书签栏", "书签", "其他书签", "移动设备书签", "收藏夹栏", "收藏夹", "个人收藏",
        "barra de marcadores", "marcadores", "otros marcadores", "marcadores móviles", "marcadores del móvil", "barra de herramientas de marcadores", "menú de marcadores", "barra de favoritos", "otros favoritos", "favoritos",
        "lesezeichenleiste", "lesezeichen", "weitere lesezeichen", "andere lesezeichen", "mobile lesezeichen", "lesezeichen-symbolleiste", "lesezeichen-menü", "favoritenleiste", "weitere favoriten", "favoriten",
        "barre de favoris", "favoris", "autres favoris", "favoris sur mobile", "favoris mobiles", "signets", "barre personnelle", "marque-pages", "menu des marque-pages", "autres marque-pages", "barre des favoris",
        "traka sa obeleživačima", "obeleživači", "drugi obeleživači", "mobilni obeleživači", "трака са обележивачима", "обележивачи", "други обележивачи", "мобилни обележивачи",
    ]

    private static let ownMark = "<!-- Mewshelf -->"

    static func parse(_ html: String) -> [Item] {
        let pattern = #"<h3[^>]*>(.*?)</h3>|<a\s([^>]*)>(.*?)</a>|<dd>([^<]*)|<(/?)dl\b"#
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
        let source = html as NSString
        // «Панель закладок» и другие папки самого браузера стоят только в начале пути. В файле Mewshelf их нет совсем.
        let isOwn = [ownMark, "<!-- Polka -->"].contains { html.prefix(300).contains($0) }
        // current: закладка, к которой относится следующее описание. У пропущенной ссылки его читать некуда.
        var items: [Item] = [], stack: [String?] = [], pending: String?, current: Int?
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            m.range(at: i).location == NSNotFound ? nil : source.substring(with: m.range(at: i))
        }
        for match in regex.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            if let name = group(match, 1) {
                pending = text(name)
                current = nil
            } else if let attributes = group(match, 2) {
                current = nil
                guard let href = attribute("href", in: attributes), let url = URLTools.normalize(href) else { continue }
                let title = text(group(match, 3) ?? "")
                let tags = attribute("tags", in: attributes)?.split(separator: ",").map(String.init) ?? []
                let date = attribute("add_date", in: attributes).flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
                items.append(Item(
                    url: url, title: title.isEmpty ? URLTools.host(url) : title,
                    path: Array(stack.compactMap { $0 }.drop { !isOwn && wrappers.contains($0.lowercased()) }),
                    tags: TagTools.clean(tags), summary: "",
                    createdAt: date.map { Date(timeIntervalSince1970: $0 > 1e11 ? $0 / 1000 : $0) },
                    note: isOwn ? attribute("note", in: attributes) ?? "" : ""))
                current = items.count - 1
            } else if let details = group(match, 4) {
                if let current { items[current].summary = summary(text(details), without: items[current].note) }
            } else {
                current = nil
                if group(match, 5) == "/" { _ = stack.popLast() } else { stack.append(pending); pending = nil }
            }
        }
        return items
    }

    static func export(folders: [Folder], bookmarks: [Bookmark]) -> String {
        var out = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n\(ownMark)\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>Bookmarks</TITLE>\n<H1>Bookmarks</H1>\n"
        let byFolder = Dictionary(grouping: bookmarks.flatMap { b in b.folderIDs.isEmpty ? [(String?.none, b)] : b.folderIDs.map { ($0, b) } }, by: \.0).mapValues { $0.map(\.1) }
        func write(_ parent: String?, _ indent: String) {
            out += "\(indent)<DL><p>\n"
            for folder in folders where folder.parentID == parent && folder.isPlain {
                out += "\(indent)    <DT><H3>\(escape(folder.name))</H3>\n"
                write(folder.id, indent + "    ")
            }
            for b in byFolder[parent] ?? [] {
                let tags = b.tags.isEmpty ? "" : " TAGS=\"\(escape(b.tags.joined(separator: ",")))\""
                // В описании заметку прочитает любая программа, а Mewshelf по этому полю отделит её обратно.
                let note = b.note.isEmpty ? "" : " NOTE=\"\(escape(b.note))\""
                out += "\(indent)    <DT><A HREF=\"\(escape(b.url))\" ADD_DATE=\"\(Int(b.createdAt.timeIntervalSince1970))\"\(tags)\(note)>\(escape(b.title))</A>\n"
                let details = [b.summary, b.note].filter { !$0.isEmpty }.joined(separator: "\n")
                if !details.isEmpty { out += "\(indent)    <DD>\(escape(details))\n" }
            }
            out += "\(indent)</DL><p>\n"
        }
        write(nil, "")
        return out
    }

    /// В своём файле описание и заметка записаны вместе, заметка последней.
    private static func summary(_ details: String, without note: String) -> String {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty, details.hasSuffix(note) else { return details }
        return String(details.dropLast(note.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func attribute(_ name: String, in text: String) -> String? {
        guard let range = text.range(of: "\\b\(name)\\s*=\\s*\"[^\"]*\"", options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let part = text[range]
        return unescape(String(part[part.index(after: part.firstIndex(of: "\"")!)...].dropLast()))
    }

    private static func text(_ html: String) -> String {
        unescape(html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: a, with: b)
        }
        return out
    }
}
