import AppKit
import CoreTransferable
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: Иконки Tabler

struct TablerIcon: Decodable, Identifiable {
    let n: String, u: String, c: String, t: String
    var id: String { n }
}

enum IconCatalog {
    static let all: [TablerIcon] = {
        guard let url = Bundle.main.url(forResource: "icons", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TablerIcon].self, from: data)) ?? []
    }()

    private static let glyphs: [String: String] = Dictionary(uniqueKeysWithValues: all.compactMap { icon in
        UInt32(icon.u, radix: 16).flatMap(UnicodeScalar.init).map { (icon.n, String(Character($0))) }
    })

    static func glyph(_ name: String) -> String { glyphs[name] ?? glyphs["folder"] ?? "" }

    static let popular = [
        "folder", "bookmark", "star", "heart", "palette", "brush", "photo", "icons", "letter-case", "typography", "layout",
        "components", "code", "terminal-2", "database", "server", "cloud", "api", "git-branch", "bug", "robot", "sparkles", "brain",
        "book-2", "news", "article", "notes", "pencil", "school", "bulb", "microscope", "math-function", "briefcase", "building",
        "chart-bar", "coin", "credit-card", "shopping-cart", "gift", "home", "map-pin", "plane", "car", "tools-kitchen-2", "coffee",
        "music", "movie", "microphone", "device-gamepad-2", "camera", "device-laptop", "device-mobile", "world", "link", "users",
        "message", "mail", "calendar", "clock", "lock", "key", "settings", "tool", "archive",
    ]

    /// Слова для поиска иконок на языках приложения. Сами иконки Tabler подписаны по-английски.
    private static let words: [String: String] = [
        "дом": "home", "книг": "book", "музык": "music", "фото": "photo", "камер": "camera", "видео": "video", "фильм": "movie",
        "код": "code", "дизайн": "design", "шрифт": "typography", "цвет": "color", "палитр": "palette", "иконк": "icons", "папк": "folder",
        "звезд": "star", "сердц": "heart", "деньг": "money", "покупк": "shopping", "магазин": "store", "карт": "map", "путешеств": "travel",
        "самолет": "plane", "машин": "car", "еда": "food", "кофе": "coffee", "игр": "game", "спорт": "sport", "здоров": "health",
        "работ": "work", "бизнес": "business", "учеб": "school", "наук": "science", "новост": "news", "почт": "mail", "письм": "mail",
        "сообщен": "message", "люд": "users", "человек": "user", "робот": "robot", "мозг": "brain", "идея": "bulb", "ламп": "bulb",
        "инструмент": "tool", "настройк": "settings", "замок": "lock", "ключ": "key", "облак": "cloud", "база": "database",
        "сервер": "server", "график": "chart", "календар": "calendar", "врем": "clock", "час": "clock", "подар": "gift", "кот": "cat",
        "собак": "dog", "живот": "animal", "дерев": "tree", "цветок": "flower", "погод": "weather", "солнц": "sun", "лун": "moon",
        "телефон": "phone", "ноутбук": "laptop", "компьютер": "computer", "ссылк": "link", "мир": "world", "архив": "archive",
        "дім": "home", "будин": "home", "зірк": "star", "серц": "heart", "грош": "money", "подорож": "travel", "літак": "plane", "їж": "food",
        "кава": "coffee", "гра": "game", "ігр": "game", "робота": "work", "навчан": "school", "новин": "news", "пошт": "mail", "лист": "mail",
        "повідомл": "message", "мозок": "brain", "ідея": "bulb", "інструмент": "tool", "налаштув": "settings", "хмар": "cloud", "графік": "chart",
        "годин": "clock", "кіт": "cat", "тварин": "animal", "квітк": "flower", "сонц": "sun", "місяц": "moon", "комп": "computer",
        "посиланн": "link", "світ": "world", "архів": "archive", "колір": "color", "відео": "video", "фільм": "movie", "іконк": "icons",
        "家": "home", "房": "home", "书": "book", "音乐": "music", "照片": "photo", "图片": "photo", "相机": "camera", "视频": "video", "电影": "movie",
        "代码": "code", "设计": "design", "字体": "typography", "颜色": "color", "调色板": "palette", "图标": "icons", "文件夹": "folder", "星": "star",
        "心": "heart", "钱": "money", "购物": "shopping", "商店": "store", "地图": "map", "旅行": "travel", "飞机": "plane", "车": "car", "汽车": "car",
        "食": "food", "咖啡": "coffee", "游戏": "game", "运动": "sport", "健康": "health", "工作": "work", "商": "business", "学": "school",
        "科学": "science", "新闻": "news", "邮件": "mail", "消息": "message", "人": "user", "用户": "users", "机器人": "robot", "大脑": "brain",
        "灯": "bulb", "想法": "bulb", "工具": "tool", "设置": "settings", "锁": "lock", "钥匙": "key", "云": "cloud", "数据库": "database",
        "服务器": "server", "图表": "chart", "日历": "calendar", "时": "clock", "礼物": "gift", "猫": "cat", "狗": "dog", "动物": "animal",
        "树": "tree", "花": "flower", "天气": "weather", "太阳": "sun", "月": "moon", "手机": "phone", "电话": "phone", "笔记本": "laptop",
        "电脑": "computer", "链接": "link", "世界": "world", "归档": "archive",
    ]

    static func search(_ text: String) -> [TablerIcon] {
        var query = text.lowercased().trimmingCharacters(in: .whitespaces)
        if let match = words.filter({ query.hasPrefix($0.key) }).max(by: { $0.key.count < $1.key.count }) { query = match.value }
        guard !query.isEmpty else { return all.filter { $0.c != "Brand" } + all.filter { $0.c == "Brand" } }
        return all.compactMap { icon -> (Int, TablerIcon)? in
            if icon.n == query { return (0, icon) }
            if icon.n.hasPrefix(query) { return (1, icon) }
            if icon.n.contains(query) { return (2, icon) }
            if icon.t.contains(query) || icon.c.lowercased().contains(query) { return (3, icon) }
            return nil
        }.sorted { ($0.0, $0.1.n.count) < ($1.0, $1.1.n.count) }.map(\.1)
    }
}

// MARK: Картинки

nonisolated enum Thumbnails {
    private nonisolated(unsafe) static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 200 << 20
        return cache
    }()

    static func cached(_ url: URL, _ pixels: Int) -> NSImage? { cache.object(forKey: "\(url.path())@\(pixels)" as NSString) }

    private static let session = URLSession(configuration: .ephemeral)

    /// Картинка с сайта. Живёт только в памяти.
    @concurrent static func download(_ url: URL, pixels: Int) async -> NSImage? {
        let key = "\(url.absoluteString)@\(pixels)"
        if let old = cache.object(forKey: key as NSString) { return old }
        guard let (data, response) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 20)), (response as? HTTPURLResponse)?.statusCode == 200, data.count < 30 << 20 else { return nil }
        return CGImageSourceCreateWithData(data as CFData, nil).flatMap { shrink($0, pixels, key) }
    }

    @concurrent static func load(_ url: URL, pixels: Int) async -> NSImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { shrink($0, pixels, "\(url.path())@\(pixels)") }
    }

    private static func shrink(_ source: CGImageSource, _ pixels: Int, _ key: String) -> NSImage? {
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { return nil }
        let result = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        cache.setObject(result, forKey: key as NSString, cost: image.width * image.height * 4)
        return result
    }
}

// MARK: Буфер обмена

enum Clipboard {
    /// Буфер, адрес из которого уже сохранили: второй раз предлагать его незачем.
    static var used: Int?

    /// Адрес, который человек только что скопировал. Сначала спрашиваем macOS, похоже ли скопированное на ссылку, и только тогда читаем: чужой текст Mewshelf не нужен.
    static func address(in board: NSPasteboard = .general) async -> String? {
        let count = board.changeCount
        guard count != used, await looksLikeLink(board.name), let text = board.string(forType: .string) ?? board.string(forType: .URL) else { return nil }
        return URLTools.onlyLinks(text)
    }

    @concurrent nonisolated private static func looksLikeLink(_ name: NSPasteboard.Name) async -> Bool {
        (try? await NSPasteboard(name: name).detectedPatterns(for: [\.probableWebURL, \.links]))?.isEmpty == false
    }
}

// MARK: Перетаскивание

extension UTType {
    nonisolated static let mewshelfItem = UTType(exportedAs: "com.mewshelf.item")
}

nonisolated enum DragItem: Codable, Transferable {
    case bookmarks([String], url: URL?)
    case folder(String)
    case tag(String)
    case link(URL)

    /// Что сейчас тащат из самой Mewshelf: список папок узнаёт это сразу и показывает линию, не дожидаясь, пока отпустят.
    @MainActor private(set) static var lifted: DragItem?
    @MainActor static func lift(_ item: DragItem) -> DragItem {
        lifted = item
        return item
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .mewshelfItem)
        ProxyRepresentation(exporting: { item in
            switch item {
            case .bookmarks(_, let url?), .link(let url): return url
            default: throw CocoaError(.featureUnsupported)
            }
        }, importing: { (url: URL) in DragItem.link(url) })
    }
}

// MARK: Перенос из Tidy

enum TidyImport {
    static let directory = URL.applicationSupportDirectory.appending(path: "Tidy Desktop/Library")
    static var database: URL { directory.appending(path: "library.sqlite") }
    static var isAvailable: Bool { FileManager.default.fileExists(atPath: database.path(percentEncoded: false)) }

    /// Читает базу Tidy, ничего в ней не меняя.
    static func read() throws -> (items: [BookmarkFile.Item], screenshots: [String: URL]) {
        let db = try SQLite(path: database.path(percentEncoded: false), readOnly: true)
        var tags: [String: [String]] = [:]
        for (id, tag) in try db.query("SELECT bookmark_id,tag FROM bookmark_tags", map: { ($0.string(0)!, $0.string(1)!) }) {
            tags[id, default: []].append(tag)
        }
        var screenshots: [String: URL] = [:]
        let items = try db.query("SELECT id,url,title,description,created_at,source_collection,screenshot FROM bookmarks") { row -> BookmarkFile.Item? in
            guard let url = URLTools.normalize(row.string(1) ?? "") else { return nil }
            if let file = row.string(6), !file.contains("/") { screenshots[url] = directory.appending(path: "screenshots/\(file)") }
            return BookmarkFile.Item(url: url, title: row.string(2) ?? URLTools.host(url), path: row.string(5).map { [$0] } ?? [],
                                     tags: TagTools.clean(tags[row.string(0)!] ?? []), summary: row.string(3) ?? "",
                                     createdAt: row.double(4).map { Date(timeIntervalSince1970: $0 / 1000) })
        }
        return (items.compactMap { $0 }, screenshots)
    }
}
