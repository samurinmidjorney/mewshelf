import AppKit
import CryptoKit
import Observation

enum Scope: Hashable {
    case all, unsorted, review, broken, reminders, forgotten, chat
    case folder(String)
    case tag(String)
}

enum ReadFilter: String, CaseIterable, Identifiable {
    case all, unread, read
    var id: String { rawValue }
    var name: String {
        switch self {
        case .all: tr("Все закладки")
        case .unread: tr("Непрочитанные")
        case .read: tr("Прочитанные")
        }
    }
}

struct FolderRow: Identifiable {
    let folder: Folder
    let depth: Int
    let hasChildren: Bool
    var id: String { folder.id }
}

struct TagRow: Identifiable {
    let tag: String
    let depth: Int
    let hasChildren: Bool
    let count: Int
    var id: String { tag }
}

/// Все закладки в памяти. Каждое изменение сразу пишется в базу.
@Observable
final class Library {
    /// То, что можно показать. Скрытое появляется здесь только после разблокировки.
    private(set) var folders: [Folder] = []
    private(set) var bookmarks: [Bookmark] = []
    private(set) var tagCounts: [String: Int] = [:]
    private(set) var unsortedCount = 0
    private(set) var reviewCount = 0
    private(set) var brokenCount = 0
    private(set) var reminderCount = 0
    private(set) var hasHidden = false
    private(set) var isUnlocked = false
    var errorMessage: String?
    @ObservationIgnored private var failures = 0
    private(set) var toast: Toast?

    struct Toast: Identifiable {
        let id = UUID()
        let text: String
        var undo: (() -> Void)?
    }

    @ObservationIgnored let store: Store
    /// Всё, что есть в базе, вместе со скрытым.
    @ObservationIgnored var allFolders: [Folder] = [] { didSet { reindex() } }
    @ObservationIgnored var allBookmarks: [Bookmark] = [] { didSet { reindex() } }
    @ObservationIgnored private var allPositions: [String: Int] = [:]
    @ObservationIgnored private var positions: [String: Int] = [:]
    @ObservationIgnored private var keys: [String: String] = [:]
    @ObservationIgnored private var hiddenFolders: Set<String> = []
    /// Папка и все папки, внутри которых она лежит.
    @ObservationIgnored private var chains: [String: Set<String>] = [:]
    @ObservationIgnored private var folderTotals: [String: Int] = [:]
    @ObservationIgnored private var tagTotals: [String: Int] = [:]
    @ObservationIgnored private var smartTotals: (revision: Int, counts: [String: Int])?
    /// Растёт при любом изменении, чтобы не искать заново, когда ничего не поменялось.
    @ObservationIgnored private(set) var revision = 0
    @ObservationIgnored private var found: (scope: Scope, query: String, sort: SortOrder, filter: ReadFilter, revision: Int, items: [Bookmark])?
    @ObservationIgnored private var textHits: [String: Set<String>] = [:]
    @ObservationIgnored private var foundInText: Set<String> = []
    @ObservationIgnored private var snippets: [String: String] = [:]
    /// Порядок «Давно не открывались» считаем на момент запуска: карточка не убегает из-под курсора после открытия.
    @ObservationIgnored private var lastOpened: [String: Date] = [:]
    @ObservationIgnored private var forgotten: (day: Date, ids: [String])?
    @ObservationIgnored var onAdded: ([String]) -> Void = { _ in }
    @ObservationIgnored var onChange: () -> Void = {}

    // Папки с паролем. Вся работа с ними в LockedFolders.swift.
    var locks: [String: FolderLock] = [:]
    /// Открытые сейчас. Их закладок нет ни в bookmarks, ни в поиске, ни в счётчиках: видно их только внутри самой папки.
    var openFolders: [String: OpenFolder] = [:]
    /// Папка, пароль которой сейчас проверяется.
    var checking: String?
    /// Растёт, когда всё закрывается: проверка, начатая до этого, папку уже не откроет.
    @ObservationIgnored var closings = 0
    @ObservationIgnored let lockedImages = NSCache<NSString, NSImage>()
    /// В открытой папке появились закладки без снимка: номера и папка.
    @ObservationIgnored var onLocked: ([String], String) -> Void = { _, _ in }
    /// Ответы чата, где упомянуты эти закладки. Когда закладки уходят в папку с паролем, ответы исчезают вместе с ними.
    @ObservationIgnored var quoting: ([Bookmark]) -> [String] = { _ in [] }
    @ObservationIgnored var onHidden: (_ bookmarks: [String], _ messages: [String]) -> Void = { _, _ in }

    init(store: Store) throws {
        self.store = store
        try load()
        store.removeOrphanedFiles(keeping: allBookmarks)
    }

    private func load() throws {
        let (folders, bookmarks) = (try store.folders(), try store.bookmarks())
        locks = Dictionary(uniqueKeysWithValues: try store.locks().map { ($0.folderID, $0) })
        allFolders = folders
        allBookmarks = bookmarks
        textHits = [:]
        forgotten = nil
        lastOpened = Dictionary(uniqueKeysWithValues: bookmarks.map { ($0.id, $0.lastSeen) })
        reindex()
    }

    /// Возвращает библиотеку к резервной копии.
    func restore(_ backup: Store.Backup) {
        closeFolders()
        guard write({ try store.restore(backup.url); try load() }) else { return }
        // Снимки с тех пор могли обновиться: берём тот файл, который есть.
        func present(_ name: String?, _ id: String, _ folder: URL) -> String? {
            guard let name else { return nil }
            return FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false)) ? name : store.file(for: id, in: folder)
        }
        update(allBookmarks.map(\.id)) { b in
            b.screenshot = present(b.screenshot, b.id, store.screenshots)
            b.copy = present(b.copy, b.id, store.copies)
        }
        onAdded(bookmarks.filter { $0.screenshot == nil && $0.captureError == nil }.map(\.id))
        show(tr("Восстановлено закладок: \(bookmarks.count)"))
    }

    private func reindex() {
        revision += 1
        let parents = Dictionary(allFolders.map { ($0.id, $0.parentID) }, uniquingKeysWith: { a, _ in a })
        chains = [:]
        for f in allFolders {
            var chain: Set<String> = [], next: String? = f.id
            while let id = next, chain.insert(id).inserted { next = parents[id] ?? nil }
            chains[f.id] = chain
        }
        let marked = Set(allFolders.filter(\.isHidden).map(\.id))
        hiddenFolders = marked.isEmpty ? [] : Set(chains.filter { !$0.value.isDisjoint(with: marked) }.keys)
        let open = isUnlocked || hiddenFolders.isEmpty
        let folders = open ? allFolders : allFolders.filter { !hiddenFolders.contains($0.id) }
        let bookmarks = open ? allBookmarks : allBookmarks.filter { !isSecret($0) }

        var tags: [String: Int] = [:], unsorted = 0, review = 0, broken = 0, reminders = 0
        var positions: [String: Int] = [:]
        folderTotals = [:]
        tagTotals = [:]
        for (i, b) in bookmarks.enumerated() {
            positions[b.id] = i
            for tag in b.tags { tags[tag, default: 0] += 1 }
            for tag in Set(b.tags.flatMap(TagTools.chain)) { tagTotals[tag, default: 0] += 1 }
            for id in b.folderIDs.reduce(into: Set<String>(), { $0.formUnion(chains[$1] ?? []) }) { folderTotals[id, default: 0] += 1 }
            if b.folderIDs.isEmpty { unsorted += 1 }
            if b.suggestion != nil { review += 1 }
            if b.linkError != nil { broken += 1 }
            if b.remindAt != nil { reminders += 1 }
        }
        self.positions = positions
        allPositions = open ? positions : Dictionary(uniqueKeysWithValues: allBookmarks.enumerated().map { ($1.id, $0) })
        keys = Dictionary(allBookmarks.map { (URLTools.key($0.url), $0.id) }, uniquingKeysWith: { a, _ in a })
        if self.folders != folders { self.folders = folders }
        self.bookmarks = bookmarks
        (tagCounts, unsortedCount, reviewCount, brokenCount, reminderCount) = (tags, unsorted, review, broken, reminders)
        hasHidden = !hiddenFolders.isEmpty
        onChange()
    }

    /// Пишет в базу; если не вышло, показывает ошибку и не меняет то, что на экране.
    @discardableResult
    func write(_ body: () throws -> Void) -> Bool {
        do { try body(); return true } catch {
            failures += 1
            errorMessage = tr("Не удалось сохранить изменения. \(error.localizedDescription)")
            return false
        }
    }

    func show(_ text: String, seconds: Double? = nil, undo: (() -> Void)? = nil) {
        let item = Toast(text: text, undo: undo)
        toast = item
        Task {
            try? await Task.sleep(for: .seconds(seconds ?? (undo == nil ? 3 : 8)))
            if toast?.id == item.id { toast = nil }
        }
    }

    func dismissToast() { toast = nil }

    // MARK: Скрытое

    func setUnlocked(_ on: Bool) {
        guard isUnlocked != on else { return }
        isUnlocked = on
        if !on { toast = nil }
        reindex()
    }

    func isSecret(_ b: Bookmark) -> Bool { !hiddenFolders.isEmpty && b.folderIDs.contains(where: hiddenFolders.contains) }
    func isSecret(folder id: String) -> Bool { hiddenFolders.contains(id) || locks[id] != nil }

    /// Без скрытого, даже если оно сейчас открыто. Только это видят модели, агенты и браузер.
    var shareable: [Bookmark] { isUnlocked && !hiddenFolders.isEmpty ? bookmarks.filter { !isSecret($0) } : bookmarks }
    var shareableTags: [String: Int] {
        guard isUnlocked, !hiddenFolders.isEmpty else { return tagCounts }
        return shareable.reduce(into: [:]) { counts, b in for tag in b.tags { counts[tag, default: 0] += 1 } }
    }

    // MARK: Чтение

    func bookmark(_ id: String) -> Bookmark? { positions[id].map { bookmarks[$0] } }
    /// Закладка, даже если она в скрытой папке. Только для снимков и напоминаний: на экран её показывать нельзя.
    func stored(_ id: String) -> Bookmark? { allPositions[id].map { allBookmarks[$0] } }
    func isLocked(_ id: String) -> Bool { positions[id] == nil && allPositions[id] != nil }
    /// Закладки с будущими напоминаниями вместе со скрытыми.
    var planned: [Bookmark] { allBookmarks.filter { ($0.remindAt ?? .distantPast) > .now } }
    /// Закладки, снимок которых ещё не сделан или не получился из-за связи.
    func awaitingCapture(offlineOnly: Bool = false) -> [String] {
        let errors: Set<String> = offlineOnly ? ["Нет интернета"] : ["Нет интернета", "Сайт не найден", "Сайт не отвечает"]
        return allBookmarks.filter { $0.screenshot == nil && ($0.captureError.map(errors.contains) ?? !offlineOnly) }.map(\.id)
    }
    func folder(_ id: String?) -> Folder? { id.flatMap { id in folders.first { $0.id == id } } }
    func existing(_ url: String) -> Bookmark? { keys[URLTools.key(url)].flatMap { allPositions[$0] }.map { allBookmarks[$0] } }
    func pageText(_ id: String) -> String { (try? store.pageText(id)) ?? "" }
    func copyURL(_ b: Bookmark) -> URL? { b.copy.map { store.copies.appending(path: $0) } }
    func screenshotURL(_ b: Bookmark) -> URL? { b.screenshot.map { store.screenshots.appending(path: $0) } }
    func children(of id: String?) -> [Folder] { folders.filter { $0.parentID == id } }

    func subtree(_ id: String) -> Set<String> { Set(chains.filter { $0.value.contains(id) }.keys).union([id]) }

    /// Лежит ли закладка в папке или в любой её подпапке.
    func isInside(_ b: Bookmark, _ id: String) -> Bool { b.folderIDs.contains { chains[$0]?.contains(id) ?? false } }

    func path(_ id: String) -> String { names(id).joined(separator: " / ") }

    func names(_ id: String) -> [String] {
        var names: [String] = [], current = folder(id), seen = Set<String>()
        while let f = current, seen.insert(f.id).inserted {
            names.insert(f.name, at: 0)
            current = folder(f.parentID)
        }
        return names
    }

    /// Свой цвет папки или цвет ближайшей внешней, у которой он есть.
    func color(of folder: Folder) -> FolderColor? {
        var current: Folder? = folder, seen = Set<String>()
        while let f = current, seen.insert(f.id).inserted {
            if let color = f.color { return color }
            current = self.folder(f.parentID)
        }
        return nil
    }

    func count(in folder: Folder) -> Int {
        if folder.isLocked { return openFolders[folder.id]?.items.count ?? 0 }
        guard folder.isSmart else { return folderTotals[folder.id] ?? 0 }
        if let smartTotals, smartTotals.revision == revision { return smartTotals.counts[folder.id] ?? 0 }
        var counts: [String: Int] = [:]
        for f in folders { if let rule = f.rule { counts[f.id] = bookmarks.count { rule.matches($0, inside: isInside) } } }
        smartTotals = (revision, counts)
        return counts[folder.id] ?? 0
    }

    func rows(expanded: Set<String>? = nil) -> [FolderRow] {
        let groups = Dictionary(grouping: folders, by: \.parentID)
        var rows: [FolderRow] = []
        func add(_ parent: String?, _ depth: Int) {
            for f in groups[parent] ?? [] {
                rows.append(FolderRow(folder: f, depth: depth, hasChildren: groups[f.id] != nil))
                if expanded?.contains(f.id) ?? true { add(f.id, depth + 1) }
            }
        }
        add(nil, 0)
        return rows
    }

    /// Папки, в которые можно положить закладку: умные наполняются сами, а папки с паролем живут отдельно.
    var plainRows: [FolderRow] { rows().filter(\.folder.isPlain) }
    /// То же вместе с папками, которые человек сейчас открыл паролем.
    var openRows: [FolderRow] { rows().filter { $0.folder.isPlain || openFolders[$0.id] != nil } }
    /// Папки, номера которых можно вернуть закладке. В папку с паролем обычная закладка попасть не должна.
    private var places: Set<String> { Set(allFolders.filter(\.isPlain).map(\.id)) }

    /// Теги деревом: сначала те, где закладок больше.
    func tagRows(expanded: (String) -> Bool) -> [TagRow] {
        let groups = Dictionary(grouping: tagTotals.keys) { tag in tag.lastIndex(of: "/").map { String(tag[..<$0]) } ?? "" }
        var rows: [TagRow] = []
        func add(_ parent: String, _ depth: Int) {
            for tag in (groups[parent] ?? []).sorted(by: { (tagTotals[$0]!, $1) > (tagTotals[$1]!, $0) }) {
                rows.append(TagRow(tag: tag, depth: depth, hasChildren: groups[tag] != nil, count: tagTotals[tag]!))
                if expanded(tag) { add(tag, depth + 1) }
            }
        }
        _ = tagCounts
        add("", 0)
        return rows
    }

    func visible(_ scope: Scope, query: String, sort: SortOrder = .new, filter: ReadFilter = .all) -> [Bookmark] {
        // Чтение нужно и при готовом ответе: по нему экран узнаёт, что пора обновиться.
        let bookmarks = bookmarks, folders = folders
        if let found, found.scope == scope, found.query == query, found.sort == sort, found.filter == filter, found.revision == revision { return found.items }
        let words = SearchTools.words(query)
        var items: [Bookmark] = switch scope {
        case .all: bookmarks
        case .chat: []
        case .unsorted: bookmarks.filter(\.folderIDs.isEmpty)
        case .review: bookmarks.filter { $0.suggestion != nil }
        case .broken: bookmarks.filter { $0.linkError != nil }
        case .reminders: bookmarks.filter { $0.remindAt != nil }
        case .forgotten: forgottenToday()
        case .tag(let tag): bookmarks.filter { $0.tags.contains { TagTools.isInside($0, tag) } }
        case .folder(let id):
            if let rule = folder(id)?.rule { bookmarks.filter { rule.matches($0, inside: isInside) } } else { bookmarks.filter { isInside($0, id) } }
        }
        switch filter {
        case .all: break
        case .unread: items.removeAll { $0.readAt != nil }
        case .read: items.removeAll { $0.readAt == nil }
        }
        switch sort {
        // Новые предложения встают в конец, а не раздвигают уже показанные.
        case _ where scope == .review: items.sort { ($0.organizedAt ?? .distantPast) < ($1.organizedAt ?? .distantPast) }
        case _ where scope == .reminders: items.sort { ($0.remindAt ?? .distantFuture) < ($1.remindAt ?? .distantFuture) }
        case _ where scope == .forgotten: break
        case .new: break
        case .stale: items.sort { (lastOpened[$0.id] ?? $0.createdAt) < (lastOpened[$1.id] ?? $1.createdAt) }
        case .title: items.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        foundInText = []
        snippets = [:]
        if !words.isEmpty { items = search(words, in: items, folders: folders) }
        found = (scope, query, sort, filter, revision, items)
        return items
    }

    /// Каждое слово должно найтись. Совпадения в названии важнее тегов, теги важнее описания, а текст страницы идёт последним.
    private func search(_ words: [String], in items: [Bookmark], folders: [Folder]) -> [Bookmark] {
        for word in words where textHits[word] == nil { textHits[word] = (try? store.pages(containing: word)) ?? [] }
        let hits = words.map { textHits[$0] ?? [] }
        let names = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, path($0.id)) })
        var ranked: [(Int, Int, Bookmark)] = []
        for (i, b) in items.enumerated() {
            var score = 0, byText = false
            let fits = words.indices.allSatisfy { n in
                let word = words[n]
                if Self.has(b.title, word) { return true }
                if b.tags.contains(where: { Self.has($0, word) }) { score += 1; return true }
                if Self.has(b.url, word) || Self.has(b.summary, word) || Self.has(b.note, word) || b.highlights.contains(where: { Self.has($0.text, word) })
                    || b.folderIDs.contains(where: { names[$0].map { Self.has($0, word) } ?? false }) { score += 2; return true }
                if hits[n].contains(b.id) { score += 10; byText = true; return true }
                return false
            }
            guard fits else { continue }
            if byText { foundInText.insert(b.id) }
            ranked.append((score, i, b))
        }
        return ranked.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    private static func has(_ text: String, _ word: String) -> Bool { !text.isEmpty && text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }

    /// Место в тексте страницы, где нашлись слова. nil, если хватило названия, тегов и описания.
    func foundText(_ id: String, query: String) -> String? {
        guard !query.isEmpty, foundInText.contains(id) else { return nil }
        if let ready = snippets[id] { return ready }
        let text = (try? store.snippet(id, words: SearchTools.words(query))) ?? nil
        snippets[id] = text
        return text
    }

    /// Закладки, которые ближе всего к словам. В отличие от поиска, совпасть должны не все слова. Скрытое сюда не попадает.
    func relevant(to words: [String], tags: [String] = [], among chosen: [Bookmark]? = nil, limit: Int) -> [Bookmark] {
        let items = chosen ?? shareable
        let stems = Array(Set(words.flatMap(SearchTools.words)))
        guard !stems.isEmpty || !tags.isEmpty else { return Array(items.prefix(limit)) }
        let pages = (try? store.relevance(stems)) ?? [:], best = max(pages.values.max() ?? 1, 0.001)
        let scored = items.enumerated().compactMap { i, b -> (Double, Int, Bookmark)? in
            var score = (pages[b.id] ?? 0) / best * 4
            for tag in tags where b.tags.contains(where: { TagTools.isInside($0, tag) }) { score += 4 }
            for word in stems {
                if Self.has(b.title, word) { score += 5 }
                if b.tags.contains(where: { Self.has($0, word) }) { score += 4 }
                if Self.has(b.note, word) || b.highlights.contains(where: { Self.has($0.text, word) }) { score += 4 }
                if Self.has(b.summary, word) { score += 3 }
                if Self.has(b.url, word) { score += 1 }
            }
            return score > 0 ? (score, i, b) : nil
        }
        return scored.sorted { ($1.0, $0.1) < ($0.0, $1.1) }.prefix(limit).map(\.2)
    }

    /// Закладки для ответа на вопрос. Пусто бывает, только если показывать совсем нечего.
    struct Choice {
        /// otherTime: за эти дни закладки есть, но подходящие по словам сохранены в другое время.
        /// pointed: спросили про закладку из прошлого ответа, например «а подробнее про вторую?».
        /// followUp: разговор о закладках из прошлого ответа продолжается.
        /// visited: страницы только что открыли заново.
        enum Reason { case all, matching, period, otherTime, emptyPeriod, newest, pointed, followUp, visited }
        var pages: [Bookmark], reason: Reason
        /// Сколько закладок подходит всего: показать модели можно не все.
        var total: Int
        /// Есть ли среди закладок подходящие по словам: они идут первыми.
        var isMatched = false
    }

    func choose(for question: String, words: [String], tags: [String], period: Range<Date>?, earlier: [String] = [], among pool: [Bookmark]? = nil, limit: Int = 12) -> Choice {
        let items = (pool ?? shareable).sorted { $0.createdAt > $1.createdAt }
        // Слова из самого вопроса помогают, когда модель не подсказала, что искать. Короткие вроде «у» и «про» только мешают.
        // Когда спросили о днях, «last month» и «save» не тема: по ним находились посторонние страницы.
        let own = period != nil ? SearchTools.topic(question) : SearchTools.words(question).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { $0.count > 3 || SearchTools.isSolid($0) }
        func matching(_ list: [Bookmark]) -> [Bookmark] {
            let found = words.isEmpty && tags.isEmpty ? [] : relevant(to: words, tags: tags, among: list, limit: .max)
            return found.isEmpty && !own.isEmpty ? relevant(to: own, among: list, limit: .max) : found
        }
        func joined(_ first: [Bookmark], _ rest: [Bookmark], _ limit: Int) -> [Bookmark] {
            var seen = Set<String>()
            return Array((first + rest).filter { seen.insert($0.id).inserted }.prefix(limit))
        }
        if let period {
            let inside = items.filter { period.contains($0.createdAt) }
            let here = matching(inside), anywhere = here.isEmpty ? matching(items) : []
            if !inside.isEmpty { return Choice(pages: joined(here + anywhere.prefix(limit), inside, 30), reason: anywhere.isEmpty ? .period : .otherTime, total: inside.count) }
        }
        // За эти дни пусто. Тему берём только из самого вопроса: модель любит переносить её из прошлого.
        let topic = SearchTools.topic(question)
        var found = period == nil ? matching(items) : topic.isEmpty ? [] : relevant(to: topic, among: items, limit: .max)
        if found.isEmpty, !topic.isEmpty, period != nil, !words.isEmpty || !tags.isEmpty { found = relevant(to: words, tags: tags, among: items, limit: .max) }
        if period != nil, found.isEmpty { return Choice(pages: Array(items.prefix(3)), reason: .emptyPeriod, total: items.count) }
        if period != nil { return Choice(pages: Array(found.prefix(limit)), reason: .emptyPeriod, total: found.count, isMatched: true) }
        // Вопрос мог продолжать разговор: «а подробнее про вторую?»
        let recent = earlier.compactMap { id in items.first { $0.id == id } }.prefix(4)
        if items.count <= limit { return Choice(pages: joined(found, items, limit), reason: .all, total: items.count, isMatched: !found.isEmpty) }
        let pages = joined(Array(found.prefix(limit - recent.count)) + recent, found.isEmpty ? items : [], limit)
        return Choice(pages: pages, reason: found.isEmpty ? .newest : .matching, total: found.isEmpty ? items.count : found.count)
    }

    // MARK: Забытые

    static let forgottenAfter: TimeInterval = 180 * 86400

    /// Дюжина закладок на сегодня. Набор не меняется до завтра, поэтому карточки не прыгают.
    private func forgottenToday() -> [Bookmark] {
        let today = Calendar.current.startOfDay(for: .now)
        if forgotten?.day != today {
            let edge = Date.now.addingTimeInterval(-Self.forgottenAfter), seed = Int(today.timeIntervalSince1970 / 86400)
            // Порядок зависит от дня, но не от запуска программы.
            func place(_ id: String) -> UInt64 { "\(seed)\(id)".utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }
            let old = bookmarks.filter { $0.lastSeen < edge && $0.linkError == nil }
            forgotten = (today, old.map { (place($0.id), $0.id) }.sorted { $0.0 < $1.0 }.prefix(12).map(\.1))
        }
        return (forgotten?.ids ?? []).compactMap(bookmark).filter { ($0.keptAt ?? .distantPast) < today }
    }

    var forgottenCount: Int { _ = bookmarks; return forgottenToday().count }

    func keep(_ ids: [String]) {
        let before = ids.compactMap(bookmark)
        guard !before.isEmpty, update(ids, { $0.keptAt = .now }) else { return }
        show(before.count == 1 ? tr("Напомню о ней через полгода") : tr("Напомню о них через полгода")) { [self] in restore(before) }
    }

    // MARK: Закладки

    func open(_ items: [Bookmark]) {
        let items = items.prefix(20)
        for b in items { if let url = URL(string: b.url) { NSWorkspace.shared.open(url) } }
        update(items.map(\.id)) { $0.openedAt = .now }
    }

    /// Старые версии страницы на archive.org. Адрес уходит туда, только когда человек сам нажал кнопку.
    func openInWebArchive(_ b: Bookmark) {
        if let url = URL(string: "https://web.archive.org/web/\(b.url)") { NSWorkspace.shared.open(url) }
    }

    /// Меняет закладки разом: одна запись в базу и одно обновление экрана.
    @discardableResult
    func update(_ ids: some Sequence<String>, _ change: (inout Bookmark) -> Void) -> Bool {
        var copy = allBookmarks, changed: [Bookmark] = []
        for id in ids {
            guard let i = allPositions[id] else { continue }
            let before = copy[i]
            change(&copy[i])
            if copy[i] != before { changed.append(copy[i]) }
        }
        guard !changed.isEmpty else { return true }
        guard write({ try store.save(changed) }) else { return false }
        allBookmarks = copy
        return true
    }

    /// Добавляет новые адреса и возвращает закладки: и новые, и те, что уже были.
    @discardableResult
    func add(_ urls: [String], title: String? = nil, folderID: String?, tag: String? = nil, quiet: Bool = false) -> (added: [Bookmark], known: [Bookmark]) {
        if let folderID, locks[folderID] != nil { return addLocked(urls, title: title, to: folderID) }
        let folderIDs = folder(folderID).flatMap { $0.isPlain ? [$0.id] : nil } ?? []
        var added: [Bookmark] = [], known: [Bookmark] = [], seen = Set<String>()
        for url in urls.compactMap(URLTools.normalize) where seen.insert(URLTools.key(url)).inserted {
            if let old = existing(url) { known.append(old); continue }
            added.append(Bookmark(url: url, title: title ?? URLTools.host(url), folderIDs: folderIDs, tags: tag.map { [$0] } ?? []))
        }
        if !added.isEmpty {
            guard write({ try store.save(added) }) else { return ([], known) }
            allBookmarks.insert(contentsOf: added, at: 0)
            onAdded(added.map(\.id))
        }
        if !quiet {
            switch (added.count, known.count) {
            case (1, 0): show(tr("Закладка сохранена"))
            case (0, 1): show(tr("Такая закладка уже есть"))
            case (let a, let k) where a + k > 0: show(k > 0 ? tr("Сохранено: \(a), уже были: \(k)") : tr("Сохранено: \(a)"))
            default: show(tr("Не нашёл ссылку"))
            }
        }
        return (added, known)
    }

    func delete(_ ids: Set<String>) {
        let removed = bookmarks.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let kept = removed.map { ($0.id, pageText($0.id), materials($0.id)) }
        guard write({ try store.deleteBookmarks(removed.map(\.id)) }) else { return }
        allBookmarks.removeAll { ids.contains($0.id) }
        show(removed.count == 1 ? tr("Закладка удалена") : tr("Удалено закладок: \(removed.count)")) { [self] in
            // Папку за это время могли удалить, а такой же адрес добавить снова.
            let known = places
            let back = removed.filter { existing($0.url) == nil }.map { b in
                var b = b
                b.folderIDs.removeAll { !known.contains($0) }
                return b
            }
            guard write({
                try store.save(back)
                for (id, text, list) in kept where back.contains(where: { $0.id == id }) {
                    try store.setPageText(text, for: id)
                    if let list { try store.setMaterials(list, for: id) }
                }
            }) else { return }
            // Пока закладок не было, поиск мог запомнить, что по их тексту ничего нет.
            (textHits, snippets) = ([:], [:])
            allBookmarks = (allBookmarks + back).sorted { $0.createdAt > $1.createdAt }
        }
    }

    /// Переносит закладки. Если они открыты внутри папки, уходят только из неё, а в остальных папках остаются.
    func move(_ ids: [String], to folderID: String?, from source: String? = nil) {
        if let folderID, locks[folderID] != nil { putAway(ids, in: folderID); return }
        guard folder(folderID)?.isSmart != true else { return }
        if let locked = openFolders.first(where: { $0.value.items.contains { ids.contains($0.id) } })?.key { Task { await takeOut(ids, of: locked, to: folderID) }; return }
        let leaving = folder(source).flatMap { $0.isPlain ? subtree($0.id) : nil }
        func target(_ b: Bookmark) -> [String] {
            let rest = leaving.map { leaving in b.folderIDs.contains(where: leaving.contains) ? b.folderIDs.filter { !leaving.contains($0) } : [] } ?? []
            return (folderID.map { [$0] } ?? []) + rest.filter { $0 != folderID }
        }
        let before = ids.compactMap(bookmark).filter { target($0) != $0.folderIDs }
        guard !before.isEmpty, update(before.map(\.id), { b in
            b.folderIDs = target(b)
            if folderID != nil { Self.settleFolder(&b) }
        }) else { return }
        // Ушла из одной папки, но осталась в других: «Без папки» была бы неправда.
        if folderID == nil, let source = folder(source), before.contains(where: { bookmark($0.id)?.folderIDs.isEmpty == false }) {
            show(tr("Убрано из «\(source.name)»")) { [self] in restore(before) }
            return
        }
        let name = folder(folderID)?.name ?? tr("Без папки")
        show(before.count == 1 ? tr("Перемещено в «\(name)»") : tr("Перемещено в «\(name)»: \(before.count)")) { [self] in restore(before) }
    }

    /// Кладёт закладки ещё в одну папку и не убирает из прежних.
    func addFolder(_ folderID: String, to ids: [String]) {
        // В папке с паролем закладка может лежать только одна, без копии снаружи.
        if locks[folderID] != nil || openFolders.values.contains(where: { $0.items.contains { ids.contains($0.id) } }) { move(ids, to: folderID); return }
        guard let folder = folder(folderID), folder.isPlain else { return }
        let before = ids.compactMap(bookmark).filter { !$0.folderIDs.contains(folderID) }
        guard !before.isEmpty, update(before.map(\.id), { b in b.folderIDs.append(folderID); Self.settleFolder(&b) }) else { return }
        show(tr("Добавлено в «\(folder.name)»")) { [self] in restore(before) }
    }

    func removeFolder(_ folderID: String, from id: String) {
        guard let b = bookmark(id), update([id], { $0.folderIDs.removeAll { $0 == folderID } }) else { return }
        show(tr("Убрано из «\(folder(folderID)?.name ?? "")»")) { [self] in restore([b]) }
    }

    private static func settleFolder(_ b: inout Bookmark) {
        b.suggestion?.folderID = nil
        b.suggestion?.newFolder = nil
        if b.suggestion?.isEmpty == true { b.suggestion = nil }
    }

    private func restore(_ before: [Bookmark]) {
        let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) }), known = places
        update(old.keys) { b in
            guard let was = old[b.id] else { return }
            b.tags = was.tags
            b.suggestion = was.suggestion
            b.folderIDs = was.folderIDs.filter(known.contains)
            (b.readAt, b.remindAt, b.keptAt, b.highlights) = (was.readAt, was.remindAt, was.keptAt, was.highlights)
        }
    }

    /// Сообщает о правке, которую сделал не человек, и даёт вернуть закладку такой, какой она была.
    func show(_ text: String, undoing before: Bookmark) {
        guard let now = bookmark(before.id), now != before else { return }
        show(text) { [self] in
            restore([before])
            // Если человек за это время написал своё, его текст важнее.
            update([before.id]) { b in
                if b.note == now.note { b.note = before.note }
                if b.title == now.title { (b.title, b.titleLocked) = (before.title, before.titleLocked) }
            }
        }
    }

    func setRead(_ read: Bool, _ ids: [String]) { update(ids) { if ($0.readAt != nil) != read { $0.readAt = read ? .now : nil } } }

    func remind(_ ids: [String], at date: Date?) {
        let before = ids.compactMap(bookmark)
        guard !before.isEmpty, update(ids, { $0.remindAt = date }) else { return }
        show(date.map { tr("Напомню \($0.formatted(.dateTime.day().month(.wide).hour().minute()))") } ?? tr("Напоминание убрано")) { [self] in restore(before) }
    }

    /// Сохраняет кусок текста. Повтор того же текста не создаёт вторую запись.
    @discardableResult
    func addHighlight(_ text: String, to id: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "[ \\t]*\\n[ \\t]*", with: "\n", options: .regularExpression)
        guard !text.isEmpty, let i = allPositions[id], !allBookmarks[i].highlights.contains(where: { $0.text == text }) else { return false }
        return update([id]) { $0.highlights.append(Highlight(text: String(text.prefix(5000)))) }
    }

    func removeHighlight(_ highlight: String, from id: String) {
        guard let b = bookmark(id), update([id], { $0.highlights.removeAll { $0.id == highlight } }) else { return }
        show(tr("Выделение удалено")) { [self] in restore([b]) }
    }

    // MARK: Теги

    func addTags(_ tags: [String], to ids: some Sequence<String>) {
        let tags = TagTools.clean(tags)
        update(ids) { b in
            b.tags += tags.filter { !b.tags.contains($0) }
            b.suggestion?.tags.removeAll(where: tags.contains)
            if b.suggestion?.isEmpty == true { b.suggestion = nil }
        }
    }

    func removeTag(_ tag: String, from ids: some Sequence<String>) {
        update(ids) { $0.tags.removeAll { $0 == tag } }
    }

    /// Заменяет теги во всей библиотеке вместе с вложенными: и объединение, и переименование.
    func replaceTags(_ merges: [TagMerge], message: String) {
        let map = Dictionary(merges.flatMap { m in m.merge.map { ($0, m.keep) } }, uniquingKeysWith: { a, _ in a })
        func renamed(_ tag: String) -> String {
            // «дизайн» переименовали в «дизайн/иконки»: то, что уже лежит внутри нового имени, остаётся как есть.
            guard let old = TagTools.chain(tag).last(where: { map[$0] != nil }), let new = map[old], !(TagTools.isInside(new, old) && TagTools.isInside(tag, new)) else { return tag }
            return new + tag.dropFirst(old.count)
        }
        // Условия умных папок держатся за тег, поэтому меняются вместе с ним.
        let rules = allFolders.filter { $0.rule?.conditions.contains { $0.field == .tag && renamed($0.value) != $0.value } == true }
        let changedRules = rules.map { f in
            var f = f
            for i in f.rule!.conditions.indices where f.rule!.conditions[i].field == .tag { f.rule!.conditions[i].value = renamed(f.rule!.conditions[i].value) }
            return f
        }
        func put(_ changed: [Folder]) {
            let present = changed.filter { f in allFolders.contains { $0.id == f.id } }
            guard !present.isEmpty, write({ try store.save(present) }) else { return }
            allFolders = Self.ordered(allFolders.filter { f in !present.contains { $0.id == f.id } } + present)
        }
        let before = bookmarks.filter { b in (b.tags + (b.suggestion?.tags ?? [])).contains { renamed($0) != $0 } }
        guard !before.isEmpty, update(before.map(\.id), { b in
            b.tags = TagTools.unique(b.tags.map(renamed))
            if let tags = b.suggestion?.tags {
                b.suggestion?.tags = TagTools.unique(tags.map(renamed)).filter { !b.tags.contains($0) }
                if b.suggestion?.isEmpty == true { b.suggestion = nil }
            }
        }) else { return }
        put(changedRules)
        show(message) { [self] in
            restore(before)
            // Возвращаем только условия: остальное в папке могли успеть поменять.
            put(rules.compactMap { old in allFolders.first { $0.id == old.id }.map { var f = $0; f.rule = old.rule; return f } })
        }
    }

    /// Вкладывает тег в другой: «иконки» → «дизайн/иконки». nil возвращает на верхний уровень.
    @discardableResult
    func nestTag(_ tag: String, under parent: String?) -> String? {
        let name = TagTools.name(tag), new = parent.map { "\($0)/\(name)" } ?? name
        guard new != tag, parent.map({ !TagTools.isInside($0, tag) }) ?? true, TagTools.clean(new) == new else { return nil }
        replaceTags([TagMerge(keep: new, merge: [tag], reason: "")], message: tr("Теперь это тег «\(new)»"))
        return new
    }

    func deleteTag(_ tag: String) {
        let before = bookmarks.filter { $0.tags.contains { TagTools.isInside($0, tag) } }
        guard update(before.map(\.id), { $0.tags.removeAll { TagTools.isInside($0, tag) } }) else { return }
        show(tr("Тег «\(tag)» удалён")) { [self] in restore(before) }
    }

    // MARK: Предложения модели

    func accept(_ ids: [String]) {
        let before = ids.compactMap(bookmark).filter { $0.suggestion != nil }
        guard !before.isEmpty else { return }
        var created: [String: String] = [:], made: [String] = []
        for b in before {
            guard b.folderIDs.isEmpty, let name = b.suggestion?.newFolder, created[name.lowercased()] == nil else { continue }
            if let old = folders.first(where: { $0.isPlain && $0.name.lowercased() == name.lowercased() }) {
                created[name.lowercased()] = old.id
            } else {
                let folder = Folder(name: name)
                guard save(folder) else { continue }
                created[name.lowercased()] = folder.id
                made.append(folder.id)
            }
        }
        guard update(before.map(\.id), { b in
            guard let s = b.suggestion else { return }
            b.tags += s.tags.filter { !b.tags.contains($0) }
            if b.folderIDs.isEmpty, let id = folder(s.folderID).flatMap({ $0.isPlain ? $0.id : nil }) ?? s.newFolder.flatMap({ created[$0.lowercased()] }) { b.folderIDs = [id] }
            b.suggestion = nil
        }) else { return }
        show(before.count == 1 ? tr("Предложение принято") : tr("Принято предложений: \(before.count)")) { [self] in
            restore(before)
            // Папки, которые появились вместе с этими предложениями, уходят, если в них ничего не положили.
            dropEmpty(made)
        }
    }

    /// Убирает из этих папок те, в которых ничего нет. Папку, внутри которой осталась непустая, не трогаем.
    private func dropEmpty(_ ids: [String]) {
        var empty = Set(ids.filter { id in locks[id] == nil && !allBookmarks.contains { $0.folderIDs.contains(id) } })
        while let busy = empty.first(where: { id in allFolders.contains { $0.parentID == id && !empty.contains($0.id) } }) { empty.remove(busy) }
        guard !empty.isEmpty, write({ try store.deleteFolders(Array(empty)) }) else { return }
        allFolders.removeAll { empty.contains($0.id) }
    }

    func reject(_ ids: [String]) {
        let before = ids.compactMap(bookmark).filter { $0.suggestion != nil }
        guard !before.isEmpty, update(before.map(\.id), { $0.suggestion = nil }) else { return }
        show(tr("Отклонено")) { [self] in restore(before) }
    }

    // MARK: Папки

    static func ordered(_ folders: [Folder]) -> [Folder] { folders.sorted { ($0.position, $0.name) < ($1.position, $1.name) } }

    @discardableResult
    func save(_ folder: Folder) -> Bool {
        var folder = folder
        // Ищем среди всех папок: скрытая внешняя папка не должна потеряться, даже если скрытое уже закрылось.
        let old = allFolders.first { $0.id == folder.id }
        // В умной папке ничего не лежит, а в папке с паролем могут быть только закладки.
        if let parent = folder.parentID, subtree(folder.id).contains(parent) || allFolders.first(where: { $0.id == parent })?.isPlain != true { folder.parentID = old?.parentID }
        if old == nil || old?.parentID != folder.parentID {
            folder.position = (allFolders.filter { $0.parentID == folder.parentID }.map(\.position).max() ?? 0) + 1
        }
        // Замок ставят и снимают только вместе с закладками.
        folder.isLocked = locks[folder.id] != nil
        guard write({ try store.save([folder]) }) else { return false }
        allFolders = Self.ordered(allFolders.filter { $0.id != folder.id } + [folder])
        return true
    }

    func moveFolder(_ id: String, into parent: String?) {
        guard var f = folder(id), f.parentID != parent, !(parent.map { subtree(id).contains($0) } ?? false) else { return }
        f.parentID = parent
        save(f)
    }

    /// Ставит папку внутрь parent перед папкой next, а без неё последней.
    func placeFolder(_ id: String, into parent: String?, before next: String?) {
        guard var f = folder(id), next != id, !(parent.map { subtree(id).contains($0) } ?? false), parent == nil || folder(parent)?.isPlain == true else { return }
        f.parentID = parent
        // Скрытые соседи тоже в счёте: они должны остаться на своих местах, когда их откроют.
        var row = allFolders.filter { $0.parentID == parent && $0.id != id }
        row.insert(f, at: next.flatMap { next in row.firstIndex { $0.id == next } } ?? row.count)
        for i in row.indices { row[i].position = Double(i + 1) }
        let changed = row.filter { new in allFolders.first { $0.id == new.id } != new }, ids = Set(changed.map(\.id))
        guard !changed.isEmpty, write({ try store.save(changed) }) else { return }
        allFolders = Self.ordered(allFolders.filter { !ids.contains($0.id) } + changed)
    }

    func deleteFolder(_ id: String) { deleteFolders([id]) }

    @discardableResult
    func deleteFolders(_ list: [String]) -> Bool {
        let roots = list.compactMap(folder).filter { f in !list.contains { $0 != f.id && subtree($0).contains(f.id) } }
        guard let root = roots.first else { return false }
        let ids = Set(roots.flatMap { subtree($0.id) })
        guard isUnlocked || ids.isDisjoint(with: hiddenFolders) else {
            errorMessage = tr("Внутри есть скрытая папка. Сначала открой скрытые папки, чтобы её содержимое не оказалось на виду.")
            return false
        }
        if let locked = allFolders.first(where: { ids.contains($0.id) && $0.isLocked }) {
            errorMessage = tr("Папка «\(locked.name)» закрыта паролем, и вместе с другой её не удалить. Сначала вынеси её или удали отдельно.")
            return false
        }
        let removed = rows().map(\.folder).filter { ids.contains($0.id) }
        let affected = Dictionary(uniqueKeysWithValues: allBookmarks.filter { $0.folderIDs.contains(where: ids.contains) }.map { ($0.id, $0.folderIDs) })
        guard write({ try store.deleteFolders(roots.map(\.id)) }) else { return false }
        allFolders.removeAll { ids.contains($0.id) }
        update(affected.keys) { $0.folderIDs.removeAll(where: ids.contains) }
        show(roots.count > 1 ? tr("Папки удалены: \(roots.count), закладки остались") : root.isSmart ? tr("Умная папка «\(root.name)» удалена") : tr("Папка «\(root.name)» удалена, закладки остались")) { [self] in
            guard write({ try store.save(removed) }) else { return }
            allFolders = Self.ordered(allFolders + removed)
            let known = places
            // То, что человек успел разложить по-новому, не трогаем: только возвращаем прежние папки.
            update(affected.keys) { b in b.folderIDs += (affected[b.id] ?? []).filter { ids.contains($0) && known.contains($0) && !b.folderIDs.contains($0) } }
        }
        return true
    }

    /// Находит папку по пути из названий, а недостающие складывает в new.
    private func folderID(_ path: [String], _ new: inout [Folder]) -> String? {
        var parent: String?
        for name in path {
            // В скрытую папку извне ничего не кладём, даже если имя совпало.
            let match: (Folder) -> Bool = { [self] in $0.parentID == parent && $0.isPlain && !isSecret(folder: $0.id) && $0.name.lowercased() == name.lowercased() }
            if let old = folders.first(where: match) ?? new.first(where: match) { parent = old.id; continue }
            let f = Folder(parentID: parent, name: name, position: Double(allFolders.count + new.count + 1))
            new.append(f)
            parent = f.id
        }
        return parent
    }

    /// Папка по названиям пути. Недостающие создаёт.
    func makeFolder(_ path: [String]) -> String? {
        var new: [Folder] = []
        guard let id = folderID(path, &new) else { return nil }
        if !new.isEmpty { guard write({ try store.save(new) }) else { return nil }; allFolders += new }
        return id
    }

    /// Папка с таким путём, если она уже есть. Скрытые, умные и закрытые паролем не считаем.
    func findFolder(_ path: [String]) -> String? {
        var new: [Folder] = []
        let id = folderID(path, &new)
        return new.isEmpty ? id : nil
    }

    // MARK: Просьбы из чата

    /// Когда человек отменит последнее действие, об этом узнает и тот, кто его начал.
    func afterUndo(_ action: @escaping () -> Void) {
        guard let undo = toast?.undo else { return }
        toast?.undo = { undo(); action() }
    }

    /// Меняет закладки и даёт вернуть всё как было.
    @discardableResult
    func edit(_ ids: [String], _ message: String, _ change: (inout Bookmark) -> Void) -> Bool {
        let before = ids.compactMap(bookmark)
        guard !before.isEmpty, update(ids, change) else { return false }
        show(message) { [self] in restore(before) }
        return true
    }

    /// Создаёт недостающие папки разом.
    func makeFolders(_ paths: [[String]]) -> Bool {
        var new: [Folder] = []
        for path in paths { _ = folderID(path, &new) }
        guard !new.isEmpty, write({ try store.save(new) }) else { return false }
        allFolders += new
        let made = new.map(\.id)
        show(made.count == 1 ? tr("Папка «\(new[0].name)» создана") : tr("Папки созданы: \(made.count)")) { [self] in dropEmpty(made) }
        return true
    }

    /// Раскладывает закладки: у каждой своя папка. folder пуст у новой папки, её создаём по пути.
    func sort(_ places: [(id: String, folder: String?, path: [String])]) -> Bool {
        var new: [Folder] = [], targets: [String: String] = [:]
        for place in places where bookmark(place.id) != nil {
            // Папку успели удалить: закладка остаётся где была.
            if let id = place.folder { if folder(id)?.isPlain == true { targets[place.id] = id } } else { targets[place.id] = folderID(place.path, &new) }
        }
        let before = targets.keys.compactMap(bookmark)
        guard !before.isEmpty, new.isEmpty || write({ try store.save(new) }) else { return false }
        allFolders += new
        guard update(targets.keys, { b in b.folderIDs = [targets[b.id]!]; Self.settleFolder(&b) }) else { return false }
        show(tr("Закладки разложены: \(before.count)")) { [self] in restore(before); dropEmpty(new.map(\.id)) }
        return true
    }

    func rename(_ id: String, to name: String) -> Bool {
        guard var f = folder(id) else { return false }
        let old = f.name
        f.name = name
        guard save(f) else { return false }
        show(tr("Папка переименована в «\(name)»")) { [self] in if var f = folder(id) { f.name = old; save(f) } }
        return true
    }

    func nest(_ id: String, into parent: String?) -> Bool {
        guard let old = folder(id), parent == nil || folder(parent)?.isPlain == true else { return false }
        let next = children(of: old.parentID).drop { $0.id != id }.dropFirst().first?.id
        moveFolder(id, into: parent)
        guard folder(id)?.parentID == parent, old.parentID != parent else { return false }
        show(tr("Папка «\(old.name)» переложена")) { [self] in placeFolder(id, into: old.parentID, before: next.flatMap { folder($0)?.id }) }
        return true
    }

    // MARK: Импорт

    /// Добавляет закладки из файла и создаёт недостающие папки. Возвращает номера новых.
    @discardableResult
    func importItems(_ items: [BookmarkFile.Item], screenshots: [String: URL] = [:], quiet: Bool = false) -> [String] {
        var new: [Folder] = [], fresh: [Bookmark] = [], places: [String: Int] = [:], known = Set<String>()
        for item in items {
            let key = URLTools.key(item.url)
            if existing(item.url) != nil { known.insert(key); continue }
            let folderID = folderID(item.path, &new)
            // Та же ссылка в другой папке файла: одна закладка в нескольких папках.
            if let i = places[key] {
                if let folderID, !fresh[i].folderIDs.contains(folderID) { fresh[i].folderIDs.append(folderID) }
                fresh[i].tags += item.tags.filter { !fresh[i].tags.contains($0) }
                continue
            }
            // Названия в файле не было: настоящее возьмём со страницы.
            var b = Bookmark(url: item.url, title: item.title, titleLocked: quiet || item.title != URLTools.host(item.url), summary: item.summary, summaryLocked: !item.summary.isEmpty,
                             folderIDs: folderID.map { [$0] } ?? [], tags: item.tags, note: item.note, createdAt: item.createdAt ?? .now)
            if let source = screenshots[item.url] {
                let name = "\(b.id)-import.jpg"
                if (try? FileManager.default.copyItem(at: source, to: store.screenshots.appending(path: name))) != nil { b.screenshot = name }
            }
            places[key] = fresh.count
            fresh.append(b)
        }
        guard write({ try store.save(new); try store.save(fresh) }) else { return [] }
        if !new.isEmpty { allFolders += new }
        if !fresh.isEmpty { allBookmarks = (allBookmarks + fresh).sorted { $0.createdAt > $1.createdAt } }
        onAdded(fresh.map(\.id))
        if !quiet { show(known.isEmpty ? tr("Добавлено: \(fresh.count)") : tr("Добавлено: \(fresh.count), уже были: \(known.count)")) }
        return fresh.map(\.id)
    }

    /// Применяет изменения, которые человек сделал в браузере. Возвращает false, если записать удалось не всё.
    func apply(_ plan: BrowserMerge.Plan) -> Bool {
        let before = failures
        if !plan.readdressed.isEmpty {
            let urls = Dictionary(plan.readdressed.map { ($0.id, $0.url) }, uniquingKeysWith: { a, _ in a })
            if update(urls.keys, { b in b.url = urls[b.id] ?? b.url; (b.linkError, b.captureError) = (nil, nil) }) { onAdded(Array(urls.keys)) }
        }
        for (path, name) in plan.renamed {
            var new: [Folder] = []
            if let id = folderID(path, &new), new.isEmpty, var f = folder(id) { f.name = name; save(f) }
        }
        if !plan.added.isEmpty { importItems(plan.added, quiet: true) }
        if !plan.changed.isEmpty {
            var new: [Folder] = [], targets: [String: [String]] = [:]
            for change in plan.changed { if let paths = change.paths { targets[change.id] = paths.compactMap { folderID($0, &new) } } }
            if !new.isEmpty, write({ try store.save(new) }) { allFolders += new }
            let titles = Dictionary(plan.changed.compactMap { c in c.title.map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
            update(plan.changed.map(\.id)) { b in
                if let folders = targets[b.id] { b.folderIDs = folders }
                if let title = titles[b.id] { b.title = title; b.titleLocked = true }
            }
        }
        if !plan.deleted.isEmpty { delete(Set(plan.deleted)) }
        return failures == before
    }

    func materials(_ id: String) -> [Material]? { (try? store.materials(id)) ?? nil }
    func setMaterials(_ list: [Material], for id: String) { _ = write { try store.setMaterials(list, for: id) } }

    func setPageText(_ text: String, for id: String) {
        guard write({ try store.setPageText(text, for: id) }) else { return }
        textHits = [:]
        snippets = [:]
        revision += 1
    }
}
