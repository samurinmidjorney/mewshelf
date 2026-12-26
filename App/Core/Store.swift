import Foundation
import SQLite3

/// База закладок: ~/Library/Application Support/Polka/library.sqlite
final class Store {
    let directory: URL
    var screenshots: URL { directory.appending(path: "Screenshots") }
    var copies: URL { directory.appending(path: "Copies") }
    var backups: URL { directory.appending(path: "Backups") }
    private var file: String { directory.appending(path: "library.sqlite").path(percentEncoded: false) }
    private let db: SQLite

    init(directory: URL) throws {
        self.directory = directory
        for name in ["Screenshots", "Copies", "Backups"] {
            try FileManager.default.createDirectory(at: directory.appending(path: name), withIntermediateDirectories: true)
        }
        db = try SQLite(path: directory.appending(path: "library.sqlite").path(percentEncoded: false))
        try db.exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON;")
        let old = try Self.version(db)
        if old > 0, old < Self.latest { try Self.vacuum(from: file, to: backups.appending(path: "library-before-update-\(old).sqlite")) }
        try Self.migrate(db)
    }

    private static let latest = 3

    private static func version(_ db: SQLite) throws -> Int { try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0 }

    private static func migrate(_ db: SQLite) throws {
        if try version(db) < 1 { try createTables(db) }
        if try version(db) < 2 { try addPages(db) }
        if try version(db) < 3 { try addNotes(db) }
    }

    /// Несколько папок у закладки, заметки, выделения, напоминания, умные и скрытые папки, связь с браузерами.
    private static func addNotes(_ db: SQLite) throws {
        // Таблицу закладок собираем заново, потому что старую ссылку на папку иначе не убрать.
        // Пока это происходит, связи между таблицами проверять нельзя: удаление старой таблицы стёрло бы теги.
        try db.exec("PRAGMA foreign_keys=OFF;")
        defer { try? db.exec("PRAGMA foreign_keys=ON;") }
        let columns = "id,url,title,title_locked,summary,summary_locked,created_at,screenshot,capture_error,suggestion,organized_at,copy,opened_at,checked_at,link_error"
        try db.transaction {
            try db.exec("""
            CREATE TABLE bookmarks_new (
              id TEXT PRIMARY KEY, url TEXT NOT NULL UNIQUE,
              title TEXT NOT NULL, title_locked INTEGER NOT NULL DEFAULT 0,
              summary TEXT NOT NULL DEFAULT '', summary_locked INTEGER NOT NULL DEFAULT 0,
              note TEXT NOT NULL DEFAULT '', created_at REAL NOT NULL, screenshot TEXT, capture_error TEXT,
              suggestion TEXT, organized_at REAL, copy TEXT, opened_at REAL, checked_at REAL, link_error TEXT,
              read_at REAL, remind_at REAL, kept_at REAL
            );
            INSERT INTO bookmarks_new(\(columns)) SELECT \(columns) FROM bookmarks;
            CREATE TABLE bookmark_folders (
              bookmark_id TEXT NOT NULL REFERENCES bookmarks(id) ON DELETE CASCADE,
              folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
              position INTEGER NOT NULL, PRIMARY KEY (bookmark_id, folder_id)
            );
            CREATE INDEX bookmark_folders_folder ON bookmark_folders(folder_id);
            INSERT INTO bookmark_folders SELECT id,folder_id,0 FROM bookmarks WHERE folder_id IN (SELECT id FROM folders);
            DROP TABLE bookmarks;
            ALTER TABLE bookmarks_new RENAME TO bookmarks;
            CREATE TABLE highlights (
              id TEXT PRIMARY KEY, bookmark_id TEXT NOT NULL REFERENCES bookmarks(id) ON DELETE CASCADE,
              text TEXT NOT NULL, created_at REAL NOT NULL
            );
            CREATE INDEX highlights_bookmark ON highlights(bookmark_id);
            ALTER TABLE folders ADD COLUMN color TEXT;
            ALTER TABLE folders ADD COLUMN rule TEXT;
            ALTER TABLE folders ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0;
            CREATE TABLE browser_links (
              source TEXT NOT NULL, key TEXT NOT NULL, state TEXT NOT NULL, PRIMARY KEY (source, key)
            );
            PRAGMA user_version = 3;
            """)
        }
    }

    private static func addPages(_ db: SQLite) throws {
        try db.transaction {
            try db.exec("""
            ALTER TABLE bookmarks ADD COLUMN copy TEXT;
            ALTER TABLE bookmarks ADD COLUMN opened_at REAL;
            ALTER TABLE bookmarks ADD COLUMN checked_at REAL;
            ALTER TABLE bookmarks ADD COLUMN link_error TEXT;
            CREATE TABLE pages (
              n INTEGER PRIMARY KEY,
              id TEXT NOT NULL UNIQUE REFERENCES bookmarks(id) ON DELETE CASCADE,
              text TEXT NOT NULL
            );
            CREATE VIRTUAL TABLE page_index USING fts5(text, content='pages', content_rowid='n', tokenize='unicode61');
            CREATE TRIGGER pages_insert AFTER INSERT ON pages BEGIN
              INSERT INTO page_index(rowid,text) VALUES(new.n,new.text);
            END;
            CREATE TRIGGER pages_delete AFTER DELETE ON pages BEGIN
              INSERT INTO page_index(page_index,rowid,text) VALUES('delete',old.n,old.text);
            END;
            CREATE TRIGGER pages_update AFTER UPDATE ON pages BEGIN
              INSERT INTO page_index(page_index,rowid,text) VALUES('delete',old.n,old.text);
              INSERT INTO page_index(rowid,text) VALUES(new.n,new.text);
            END;
            INSERT INTO pages(id,text) SELECT id,page_text FROM bookmarks WHERE page_text<>'';
            ALTER TABLE bookmarks DROP COLUMN page_text;
            PRAGMA user_version = 2;
            """)
        }
    }

    private static func createTables(_ db: SQLite) throws {
        try db.transaction {
            try db.exec("""
            CREATE TABLE folders (
              id TEXT PRIMARY KEY,
              parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE,
              name TEXT NOT NULL, details TEXT NOT NULL DEFAULT '',
              icon TEXT NOT NULL DEFAULT 'folder', position REAL NOT NULL DEFAULT 0
            );
            CREATE TABLE bookmarks (
              id TEXT PRIMARY KEY, url TEXT NOT NULL UNIQUE,
              title TEXT NOT NULL, title_locked INTEGER NOT NULL DEFAULT 0,
              summary TEXT NOT NULL DEFAULT '', summary_locked INTEGER NOT NULL DEFAULT 0,
              folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
              created_at REAL NOT NULL, screenshot TEXT, capture_error TEXT,
              page_text TEXT NOT NULL DEFAULT '', suggestion TEXT, organized_at REAL
            );
            CREATE TABLE bookmark_tags (
              bookmark_id TEXT NOT NULL REFERENCES bookmarks(id) ON DELETE CASCADE,
              tag TEXT NOT NULL, position INTEGER NOT NULL,
              PRIMARY KEY (bookmark_id, tag)
            );
            CREATE INDEX bookmark_tags_tag ON bookmark_tags(tag);
            PRAGMA user_version = 1;
            """)
        }
    }

    func folders() throws -> [Folder] {
        try db.query("SELECT id,parent_id,name,details,icon,position,rule,hidden,color FROM folders ORDER BY position,name") {
            Folder(id: $0.string(0)!, parentID: $0.string(1), name: $0.string(2)!, details: $0.string(3)!, icon: $0.string(4)!,
                   color: $0.string(8).flatMap(FolderColor.init), position: $0.double(5) ?? 0,
                   rule: $0.string(6).flatMap { try? JSONDecoder().decode(SmartRule.self, from: Data($0.utf8)) }, isHidden: $0.int(7) == 1)
        }
    }

    func bookmarks() throws -> [Bookmark] {
        func lists(_ sql: String) throws -> [String: [String]] {
            var result: [String: [String]] = [:]
            for (id, value) in try db.query(sql, map: { ($0.string(0)!, $0.string(1)!) }) { result[id, default: []].append(value) }
            return result
        }
        let tags = try lists("SELECT bookmark_id,tag FROM bookmark_tags ORDER BY position")
        let folders = try lists("SELECT bookmark_id,folder_id FROM bookmark_folders ORDER BY position")
        var highlights: [String: [Highlight]] = [:]
        for (id, item) in try db.query("SELECT bookmark_id,id,text,created_at FROM highlights ORDER BY created_at",
                                       map: { ($0.string(0)!, Highlight(id: $0.string(1)!, text: $0.string(2)!, createdAt: $0.date(3)!)) }) {
            highlights[id, default: []].append(item)
        }
        return try db.query("""
        SELECT id,url,title,title_locked,summary,note,created_at,screenshot,capture_error,suggestion,organized_at,summary_locked,
               copy,opened_at,checked_at,link_error,read_at,remind_at,kept_at
        FROM bookmarks ORDER BY created_at DESC
        """) { row in
            let id = row.string(0)!
            return Bookmark(
                id: id, url: row.string(1)!, title: row.string(2)!, titleLocked: row.int(3) == 1,
                summary: row.string(4)!, summaryLocked: row.int(11) == 1, folderIDs: folders[id] ?? [], tags: tags[id] ?? [],
                note: row.string(5)!, highlights: highlights[id] ?? [],
                createdAt: row.date(6)!, screenshot: row.string(7), captureError: row.string(8),
                suggestion: row.string(9).flatMap { try? JSONDecoder().decode(Suggestion.self, from: Data($0.utf8)) },
                organizedAt: row.date(10), copy: row.string(12), openedAt: row.date(13), checkedAt: row.date(14), linkError: row.string(15),
                readAt: row.date(16), remindAt: row.date(17), keptAt: row.date(18))
        }
    }

    private static func json(_ value: (some Encodable)?) throws -> String? {
        try value.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
    }

    func save(_ folders: [Folder]) throws {
        try db.transaction {
            for f in folders {
                try db.run("""
                INSERT INTO folders(id,parent_id,name,details,icon,position,rule,hidden,color) VALUES(?,?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET parent_id=excluded.parent_id,name=excluded.name,details=excluded.details,
                icon=excluded.icon,position=excluded.position,rule=excluded.rule,hidden=excluded.hidden,color=excluded.color
                """, f.id, f.parentID, f.name, f.details, f.icon, f.position, try Self.json(f.rule), f.isHidden, f.color?.rawValue)
            }
        }
    }

    func save(_ bookmarks: [Bookmark]) throws {
        try db.transaction {
            for b in bookmarks {
                try db.run("""
                INSERT INTO bookmarks(id,url,title,title_locked,summary,note,created_at,screenshot,capture_error,suggestion,organized_at,summary_locked,
                copy,opened_at,checked_at,link_error,read_at,remind_at,kept_at)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET url=excluded.url,title=excluded.title,title_locked=excluded.title_locked,
                summary=excluded.summary,note=excluded.note,created_at=excluded.created_at,
                screenshot=excluded.screenshot,capture_error=excluded.capture_error,
                suggestion=excluded.suggestion,organized_at=excluded.organized_at,
                summary_locked=excluded.summary_locked,copy=excluded.copy,opened_at=excluded.opened_at,
                checked_at=excluded.checked_at,link_error=excluded.link_error,
                read_at=excluded.read_at,remind_at=excluded.remind_at,kept_at=excluded.kept_at
                """, b.id, b.url, b.title, b.titleLocked, b.summary, b.note, b.createdAt, b.screenshot,
                           b.captureError, try Self.json(b.suggestion), b.organizedAt, b.summaryLocked, b.copy, b.openedAt, b.checkedAt, b.linkError,
                           b.readAt, b.remindAt, b.keptAt)
                for table in ["bookmark_tags", "bookmark_folders", "highlights"] { try db.run("DELETE FROM \(table) WHERE bookmark_id=?", b.id) }
                for (i, tag) in b.tags.enumerated() { try db.run("INSERT OR IGNORE INTO bookmark_tags(bookmark_id,tag,position) VALUES(?,?,?)", b.id, tag, i) }
                for (i, folder) in b.folderIDs.enumerated() { try db.run("INSERT OR IGNORE INTO bookmark_folders(bookmark_id,folder_id,position) VALUES(?,?,?)", b.id, folder, i) }
                for h in b.highlights { try db.run("INSERT INTO highlights(id,bookmark_id,text,created_at) VALUES(?,?,?,?)", h.id, b.id, h.text, h.createdAt) }
            }
        }
    }

    func deleteFolders(_ ids: [String]) throws {
        try db.transaction { for id in ids { try db.run("DELETE FROM folders WHERE id=?", id) } }
    }

    func deleteBookmarks(_ ids: [String]) throws {
        try db.transaction { for id in ids { try db.run("DELETE FROM bookmarks WHERE id=?", id) } }
    }

    // MARK: Связь с браузерами

    /// Что было в браузере и в Полке после прошлой синхронизации.
    func links<State: Decodable>(_ source: String, as type: State.Type) throws -> [String: State] {
        Dictionary(uniqueKeysWithValues: try db.query("SELECT key,state FROM browser_links WHERE source=?", source) { ($0.string(0)!, $0.string(1)!) }
            .compactMap { key, state in (try? JSONDecoder().decode(type, from: Data(state.utf8))).map { (key, $0) } })
    }

    func setLinks(_ links: [String: some Encodable], for source: String) throws {
        try db.transaction {
            try db.run("DELETE FROM browser_links WHERE source=?", source)
            for (key, state) in links { try db.run("INSERT INTO browser_links(source,key,state) VALUES(?,?,?)", source, key, try Self.json(state)) }
        }
    }

    // MARK: Текст страниц

    func pageText(_ id: String) throws -> String {
        try db.query("SELECT text FROM pages WHERE id=?", id) { $0.string(0) ?? "" }.first ?? ""
    }

    func setPageText(_ text: String, for id: String) throws {
        if text.isEmpty { try db.run("DELETE FROM pages WHERE id=?", id); return }
        try db.run("INSERT INTO pages(id,text) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET text=excluded.text",
                   id, text.replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "Ё", with: "Е"))
    }

    /// Закладки, у которых слово есть в тексте страницы.
    func pages(containing word: String) throws -> Set<String> {
        if SearchTools.isSolid(word) {
            return Set(try db.query("SELECT id FROM pages WHERE instr(text,?)>0", word) { $0.string(0)! })
        }
        guard let match = SearchTools.match(word) else { return [] }
        return Set(try db.query("SELECT p.id FROM page_index JOIN pages p ON p.n=page_index.rowid WHERE page_index MATCH ?", match) { $0.string(0)! })
    }

    /// Насколько хорошо страницы подходят под слова: чем больше число, тем лучше.
    func relevance(_ words: [String]) throws -> [String: Double] {
        let match = words.filter { !SearchTools.isSolid($0) }.compactMap(SearchTools.match).joined(separator: " OR ")
        var result: [String: Double] = [:]
        if !match.isEmpty {
            for (id, rank) in try db.query("SELECT p.id,bm25(page_index) FROM page_index JOIN pages p ON p.n=page_index.rowid WHERE page_index MATCH ? ORDER BY 2 LIMIT 60", match,
                                           map: { ($0.string(0)!, $0.double(1) ?? 0) }) { result[id] = -rank }
        }
        for word in words where SearchTools.isSolid(word) { for id in try pages(containing: word) { result[id, default: 0] += 2 } }
        return result
    }

    /// Кусочек текста вокруг найденных слов.
    func snippet(_ id: String, words: [String], length: Int = 14) throws -> String? {
        if let word = words.first(where: SearchTools.isSolid) {
            let text = try pageText(id)
            guard let place = text.range(of: word) else { return nil }
            let start = text.index(place.lowerBound, offsetBy: -10, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(place.upperBound, offsetBy: length * 4, limitedBy: text.endIndex) ?? text.endIndex
            return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
        }
        let match = words.compactMap(SearchTools.match).joined(separator: " OR ")
        guard !match.isEmpty else { return nil }
        return try db.query("""
        SELECT snippet(page_index,0,'','','…',\(length)) FROM page_index
        WHERE page_index MATCH ? AND rowid=(SELECT n FROM pages WHERE id=?)
        """, match, id) { $0.string(0) }.first ?? nil
    }

    // MARK: Резервные копии

    struct Backup: Identifiable {
        let url: URL
        let date: Date
        let count: Int
        var id: URL { url }
    }

    /// Копия базы одним файлом. Сначала пишем во временный файл, чтобы сбой не оставил половину копии.
    nonisolated static func vacuum(from source: String, to target: URL) throws {
        let part = target.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: part)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(source, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        sqlite3_busy_timeout(db, 5000)
        let path = part.path(percentEncoded: false).replacingOccurrences(of: "'", with: "''")
        guard sqlite3_exec(db, "VACUUM INTO '\(path)'", nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.moveItem(at: part, to: target)
    }

    /// Раз в день сохраняет копию базы и держит последние четырнадцать.
    func backUpToday() async throws {
        let target = backups.appending(path: "library-\(Date.now.formatted(.iso8601.year().month().day())).sqlite")
        guard !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) else { return }
        try await Self.vacuumInBackground(from: file, to: target)
        for old in listBackups().dropFirst(14) { try? FileManager.default.removeItem(at: old.url) }
    }

    @concurrent nonisolated private static func vacuumInBackground(from source: String, to target: URL) async throws { try vacuum(from: source, to: target) }

    func listBackups() -> [Backup] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "sqlite" }.compactMap { url in
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  let copy = try? SQLite(path: url.path(percentEncoded: false), readOnly: true),
                  let count = try? copy.query("SELECT count(*) FROM bookmarks", map: { $0.int(0) }).first else { return nil }
            return Backup(url: url, date: date, count: count)
        }
        .sorted { $0.date > $1.date }
    }

    /// Возвращает базу к копии. То, что было до этого, тоже сохраняется копией.
    func restore(_ backup: URL) throws {
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        // Копию могла сделать прежняя версия, поэтому обновляем её отдельно от оригинала.
        let work = FileManager.default.temporaryDirectory.appending(path: "polka-restore-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.copyItem(at: backup, to: work)
        do { try Self.migrate(SQLite(path: work.path(percentEncoded: false))) }
        try Self.vacuum(from: file, to: backups.appending(path: "library-before-restore-\(stamp).sqlite"))
        try db.run("ATTACH ? AS old", work.path(percentEncoded: false))
        defer { try? db.exec("DETACH old") }
        let tables = [
            ("folders", "id,parent_id,name,details,icon,position,rule,hidden,color"),
            ("bookmarks", "id,url,title,title_locked,summary,summary_locked,note,created_at,screenshot,capture_error,suggestion,organized_at,copy,opened_at,checked_at,link_error,read_at,remind_at,kept_at"),
            ("bookmark_folders", "bookmark_id,folder_id,position"), ("bookmark_tags", "bookmark_id,tag,position"),
            ("highlights", "id,bookmark_id,text,created_at"), ("pages", "id,text"),
        ]
        try db.transaction {
            // Память о браузерах сбрасываем: иначе то, чего нет в копии, выглядело бы удалённым и исчезло бы и из Chrome.
            try db.exec("PRAGMA defer_foreign_keys=ON; DELETE FROM main.bookmarks; DELETE FROM main.folders; DELETE FROM main.browser_links;")
            for (table, columns) in tables { try db.exec("INSERT INTO main.\(table)(\(columns)) SELECT \(columns) FROM old.\(table);") }
        }
    }

    // MARK: Файлы

    /// Снимок или копия страницы для закладки: «номер закладки-случайная часть.расширение».
    func file(for id: String, in folder: URL) -> String? {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return files.first { Self.owner($0) == id }
    }

    private static func owner(_ file: String) -> String { file.lastIndex(of: "-").map { String(file[..<$0]) } ?? file }

    /// Удаляет файлы, которые не нужны ни библиотеке, ни одной из резервных копий.
    func removeOrphanedFiles(keeping bookmarks: [Bookmark]) {
        var old = Set<String>()
        let files = (try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "sqlite" {
            // Не смогли прочитать копию, значит не знаем, что ей нужно: ничего не удаляем.
            guard let copy = try? SQLite(path: url.path(percentEncoded: false), readOnly: true),
                  let ids = try? copy.query("SELECT id FROM bookmarks", map: { $0.string(0)! }) else { return }
            old.formUnion(ids)
        }
        let current = Set(bookmarks.map(\.id)), used = Set(bookmarks.flatMap { [$0.screenshot, $0.copy].compactMap { $0 } })
        for folder in [screenshots, copies] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
            where file.hasSuffix(".jpg") || file.hasSuffix(".pdf") {
                let id = Self.owner(file)
                if !used.contains(file), current.contains(id) || !old.contains(id) { try? FileManager.default.removeItem(at: folder.appending(path: file)) }
            }
        }
    }
}
