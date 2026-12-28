import Foundation
import SQLite3

/// База закладок: ~/Library/Application Support/Mewshelf/library.sqlite
final class Store {
    let directory: URL
    var screenshots: URL { directory.appending(path: "Screenshots") }
    var copies: URL { directory.appending(path: "Copies") }
    var backups: URL { directory.appending(path: "Backups") }
    /// Снимки и копии страниц из папок с паролем. Только зашифрованные.
    var locked: URL { directory.appending(path: "Locked") }
    private var file: String { directory.appending(path: "library.sqlite").path(percentEncoded: false) }
    private let db: SQLite

    init(directory: URL) throws {
        self.directory = directory
        for name in ["Screenshots", "Copies", "Backups", "Locked"] {
            try FileManager.default.createDirectory(at: directory.appending(path: name), withIntermediateDirectories: true)
        }
        db = try SQLite(path: directory.appending(path: "library.sqlite").path(percentEncoded: false))
        try db.exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;")
        let old = try Self.version(db)
        if old > 0, old < Self.latest { try Self.vacuum(from: file, to: backups.appending(path: "library-before-update-\(old).sqlite")) }
        try Self.migrate(db)
    }

    private static let latest = 6

    private static func version(_ db: SQLite) throws -> Int { try db.query("PRAGMA user_version") { $0.int(0) }.first ?? 0 }

    private static func migrate(_ db: SQLite) throws {
        if try version(db) < 1 { try createTables(db) }
        if try version(db) < 2 { try addPages(db) }
        if try version(db) < 3 { try addNotes(db) }
        if try version(db) < 4 { try addLocks(db) }
        if try version(db) < 5 { try addChats(db) }
        if try version(db) < 6 { try addMarks(db) }
    }

    /// Метки закладок браузера, которые в Mewshelf закрыты паролем. Адресов здесь нет. removes: закладку нужно убрать и из браузера.
    private static func addMarks(_ db: SQLite) throws {
        try db.transaction {
            try db.exec("CREATE TABLE browser_marks (source TEXT NOT NULL, mark TEXT NOT NULL, removes INTEGER NOT NULL, PRIMARY KEY (source, mark));")
            // Прежние версии оставляли адреса закрытых закладок в памяти об обмене. Какие из них закрыты, а какие просто удалены, без пароля не узнать,
            // поэтому прячем все, которых среди обычных нет, а из браузера по такой догадке ничего не удаляем.
            let known = Set(try db.query("SELECT url FROM bookmarks") { URLTools.key($0.string(0)!) }), hasLocks = try !db.query("SELECT 1 FROM locks LIMIT 1") { $0.int(0) }.isEmpty
            try conceal(db, removes: false) { source, key in !known.contains(key) && (hasLocks || source == "safari") }
            // Копии чистим в любом случае: в них могло остаться то, чего в самой базе уже нет.
            try db.run("INSERT INTO scrubs(kind,id) VALUES('links',?)", UUID().uuidString)
            try db.exec("PRAGMA user_version = 6;")
        }
    }

    /// Разговоры с закладками и материалы страниц. chat_pages помнит, на каких закладках держится ответ: если их закроют паролем, он исчезнет.
    private static func addChats(_ db: SQLite) throws {
        try db.transaction {
            try db.exec("""
            CREATE TABLE materials (id TEXT PRIMARY KEY REFERENCES bookmarks(id) ON DELETE CASCADE, data TEXT NOT NULL);
            CREATE TABLE chats (id TEXT PRIMARY KEY, name TEXT, folder_id TEXT, created_at REAL NOT NULL);
            CREATE TABLE chat_messages (
              id TEXT PRIMARY KEY, chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE, asked_at REAL NOT NULL, data TEXT NOT NULL
            );
            CREATE INDEX chat_messages_chat ON chat_messages(chat_id);
            CREATE TABLE chat_pages (
              message_id TEXT NOT NULL REFERENCES chat_messages(id) ON DELETE CASCADE, bookmark_id TEXT NOT NULL, PRIMARY KEY (message_id, bookmark_id)
            );
            CREATE INDEX chat_pages_bookmark ON chat_pages(bookmark_id);
            PRAGMA user_version = 5;
            """)
        }
    }

    /// Папки с паролем. scrubs помнит, что ещё не вычищено из резервных копий.
    private static func addLocks(_ db: SQLite) throws {
        try db.transaction {
            try db.exec("""
            CREATE TABLE locks (
              folder_id TEXT PRIMARY KEY REFERENCES folders(id) ON DELETE CASCADE,
              salt BLOB NOT NULL, rounds INTEGER NOT NULL, key BLOB NOT NULL, mistakes INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE locked_items (
              id TEXT PRIMARY KEY, folder_id TEXT NOT NULL REFERENCES locks(folder_id) ON DELETE CASCADE, data BLOB NOT NULL
            );
            CREATE INDEX locked_items_folder ON locked_items(folder_id);
            CREATE TABLE scrubs (kind TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY (kind, id));
            PRAGMA user_version = 4;
            """)
        }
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
        try db.query("SELECT id,parent_id,name,details,icon,position,rule,hidden,color,id IN (SELECT folder_id FROM locks) FROM folders ORDER BY position,name") {
            Folder(id: $0.string(0)!, parentID: $0.string(1), name: $0.string(2)!, details: $0.string(3)!, icon: $0.string(4)!,
                   color: $0.string(8).flatMap(FolderColor.init), position: $0.double(5) ?? 0,
                   rule: $0.string(6).flatMap { try? JSONDecoder().decode(SmartRule.self, from: Data($0.utf8)) }, isHidden: $0.int(7) == 1, isLocked: $0.int(9) == 1)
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

    func save(_ bookmarks: [Bookmark]) throws { try db.transaction { try put(bookmarks) } }

    private func put(_ bookmarks: [Bookmark]) throws {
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

    func deleteFolders(_ ids: [String]) throws {
        try db.transaction { for id in ids { try db.run("DELETE FROM folders WHERE id=?", id) } }
    }

    func deleteBookmarks(_ ids: [String]) throws {
        try db.transaction { for id in ids { try db.run("DELETE FROM bookmarks WHERE id=?", id) } }
    }

    // MARK: Связь с браузерами

    /// Что было в браузере и в Mewshelf после прошлой синхронизации.
    func links<State: Decodable>(_ source: String, as type: State.Type) throws -> [String: State] {
        Dictionary(uniqueKeysWithValues: try db.query("SELECT key,state FROM browser_links WHERE source=?", source) { ($0.string(0)!, $0.string(1)!) }
            .compactMap { key, state in (try? JSONDecoder().decode(type, from: Data(state.utf8))).map { (key, $0) } })
    }

    /// Без marks метки остаются прежними.
    func setLinks(_ links: [String: some Encodable], marks: [String: Bool]? = nil, for source: String) throws {
        try db.transaction {
            try db.run("DELETE FROM browser_links WHERE source=?", source)
            for (key, state) in links { try db.run("INSERT INTO browser_links(source,key,state) VALUES(?,?,?)", source, key, try Self.json(state)) }
            guard let marks else { return }
            try db.run("DELETE FROM browser_marks WHERE source=?", source)
            for (mark, removes) in marks { try db.run("INSERT INTO browser_marks(source,mark,removes) VALUES(?,?,?)", source, mark, removes) }
        }
    }

    /// Метки закладок, которые в Mewshelf закрыты паролем, и нужно ли убрать их из браузера.
    func marks(_ source: String) throws -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: try db.query("SELECT mark,removes FROM browser_marks WHERE source=?", source) { ($0.string(0)!, $0.int(1) == 1) })
    }

    /// Стирает из памяти об обмене адреса, которые лежат в папке с паролем. Возвращает true, если было что стирать: тогда нужно вычистить и копии.
    func conceal(_ urls: [String]) throws -> Bool {
        let closed = Set(urls.map(URLTools.key))
        var found = false
        try db.transaction {
            try Self.markPosts(db, closed)
            found = try Self.conceal(db, removes: true) { closed.contains($1) }
        }
        return found
    }

    /// Вместо адреса, названия и папок остаётся метка: по ней закладку в браузере видно, а прочитать по ней нечего.
    @discardableResult
    private static func conceal(_ db: SQLite, removes: Bool, _ isClosed: (_ source: String, _ key: String) -> Bool) throws -> Bool {
        // Ключи могли быть записаны прежней версией Mewshelf, по другим правилам.
        let rows = try db.query("SELECT source,key,state FROM browser_links", map: { ($0.string(0)!, $0.string(1)!, $0.string(2)!) }).filter { isClosed($0.0, URLTools.key($0.1)) }
        guard !rows.isEmpty else { return false }
        let salt = UUID().uuidString
        for (source, key, state) in rows {
            let ids = (try? JSONDecoder().decode(BrowserMerge.State.self, from: Data(state.utf8)))?.ids ?? []
            for mark in BrowserMerge.marks(ids, for: URLTools.key(key), salt: salt) { try db.run("INSERT OR REPLACE INTO browser_marks(source,mark,removes) VALUES(?,?,?)", source, mark, removes) }
            try db.run("DELETE FROM browser_links WHERE source=? AND key=?", source, key)
        }
        try db.run("INSERT INTO scrubs(kind,id) VALUES('links',?)", UUID().uuidString)
        return true
    }

    /// Посты из X, которые закрыли паролем. X про замок не знает и отдаёт их снова, поэтому помним отпечаток каждого, как и для браузеров.
    private static func markPosts(_ db: SQLite, _ keys: Set<String>) throws {
        let posts = keys.filter(URLTools.isPost)
        guard !posts.isEmpty else { return }
        let known = BrowserMerge.found(posts, in: try postMarks(db)), salt = UUID().uuidString
        for key in posts where known[key] == nil {
            for mark in BrowserMerge.marks([], for: key, salt: salt) { try db.run("INSERT INTO browser_marks(source,mark,removes) VALUES('x',?,0)", mark) }
        }
    }

    private static func postMarks(_ db: SQLite) throws -> [String] { try db.query("SELECT mark FROM browser_marks WHERE source='x'") { $0.string(0)! } }

    /// Какие из этих адресов лежат под паролем. Помним их и после того, как папку удалили: открытыми они вернуться не должны.
    func closedPosts(_ keys: Set<String>) throws -> Set<String> { Set(BrowserMerge.found(keys, in: try Self.postMarks(db)).keys) }

    // MARK: Папки с паролем

    typealias Sealed = (id: String, data: Data)

    func locks() throws -> [FolderLock] {
        try db.query("SELECT folder_id,salt,rounds,key,mistakes FROM locks") { FolderLock(folderID: $0.string(0)!, salt: $0.data(1), rounds: $0.int(2), key: $0.data(3), mistakes: $0.int(4)) }
    }

    func setMistakes(_ count: Int, _ folder: String) throws { try db.run("UPDATE locks SET mistakes=? WHERE folder_id=?", count, folder) }

    func lockedItems(in folder: String) throws -> [Sealed] {
        try db.query("SELECT id,data FROM locked_items WHERE folder_id=?", folder) { ($0.string(0)!, $0.data(1)) }
    }

    func saveLocked(_ items: [Sealed], in folder: String) throws { try db.transaction { try put(items, in: folder) } }

    private func put(_ items: [Sealed], in folder: String) throws {
        for item in items { try db.run("INSERT INTO locked_items(id,folder_id,data) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data", item.id, folder, item.data) }
    }

    func deleteLocked(_ ids: [String]) throws { try db.transaction { for id in ids { try db.run("DELETE FROM locked_items WHERE id=?", id) } } }

    /// Меняет обычные закладки на зашифрованные. lock есть, когда папку закрывают впервые.
    func hide(_ items: [Sealed], in folder: String, lock: FolderLock? = nil, messages: [String] = []) throws {
        try db.transaction {
            if let lock { try db.run("INSERT INTO locks(folder_id,salt,rounds,key) VALUES(?,?,?,?)", folder, lock.salt, lock.rounds, lock.key) }
            try put(items, in: folder)
            let closed = Set(try items.flatMap { try db.query("SELECT url FROM bookmarks WHERE id=?", $0.id) { URLTools.key($0.string(0)!) } })
            try Self.markPosts(db, closed)
            try Self.conceal(db, removes: true) { closed.contains($1) }
            for item in items {
                try db.run("DELETE FROM bookmarks WHERE id=?", item.id)
                try db.run("INSERT OR IGNORE INTO scrubs(kind,id) VALUES('bookmark',?)", item.id)
            }
            // Ответы чата, где эти закладки упомянуты, исчезают вместе с ними.
            for id in messages {
                try db.run("DELETE FROM chat_messages WHERE id=?", id)
                try db.run("INSERT OR IGNORE INTO scrubs(kind,id) VALUES('message',?)", id)
            }
            try db.exec("DELETE FROM chats WHERE id NOT IN (SELECT chat_id FROM chat_messages);")
            if lock != nil { try db.run("UPDATE chats SET folder_id=NULL WHERE folder_id=?", folder) }
        }
    }

    /// Возвращает закладки из папки с паролем в обычные. С removesLock папка снова становится обычной.
    func reveal(_ ids: [String], as bookmarks: [Bookmark], texts: [String: String], materials: [String: [Material]] = [:], folder: String, removesLock: Bool) throws {
        try db.transaction {
            for id in ids {
                try db.run("DELETE FROM locked_items WHERE id=?", id)
                // Закладка снова обычная: из новых копий её вычищать не нужно.
                try db.run("DELETE FROM scrubs WHERE kind='bookmark' AND id=?", id)
            }
            if removesLock { try db.run("DELETE FROM locks WHERE folder_id=?", folder) }
            try put(bookmarks)
            // Пост снова обычный: метка больше не нужна.
            for mark in BrowserMerge.found(Set(bookmarks.map { URLTools.key($0.url) }), in: try Self.postMarks(db)).values { try db.run("DELETE FROM browser_marks WHERE source='x' AND mark=?", mark) }
            for (id, text) in texts { try setPageText(text, for: id) }
            for (id, list) in materials { try setMaterials(list, for: id) }
        }
    }

    /// Удаляет папку с паролем и всё, что в ней. Возвращает номера её закладок.
    func destroy(_ folder: String) throws -> [String] {
        let ids = try db.query("SELECT id FROM locked_items WHERE folder_id=?", folder) { $0.string(0)! }
        try db.transaction {
            try db.run("DELETE FROM folders WHERE id=?", folder)
            try db.run("INSERT OR IGNORE INTO scrubs(kind,id) VALUES('folder',?)", folder)
        }
        for id in ids { removeLockedFiles(id) }
        return ids
    }

    func lockedFile(_ id: String, _ kind: String) -> URL { locked.appending(path: "\(id)-\(kind)") }
    func removeLockedFiles(_ id: String) { for kind in ["jpg", "pdf"] { try? FileManager.default.removeItem(at: lockedFile(id, kind)) } }

    /// Снимки и копии этих закладок, даже прежние.
    func removePlainFiles(_ ids: Set<String>) {
        for folder in [screenshots, copies] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [] where ids.contains(Self.owner(file)) {
                try? FileManager.default.removeItem(at: folder.appending(path: file))
            }
        }
    }

    /// Вычищает закрытое и удалённое из резервных копий и из свободного места в самой базе. Возвращает false, если какую-то копию вычистить не удалось.
    func scrub() async -> Bool {
        while isCopying { try? await Task.sleep(for: .milliseconds(50)) }
        guard let list = try? db.query("SELECT kind,id FROM scrubs", map: { ($0.string(0)!, $0.string(1)!) }), !list.isEmpty else { return true }
        isCopying = true
        defer { isCopying = false }
        func ids(_ kind: String) -> [String] { list.filter { $0.0 == kind }.map(\.1) }
        let files = ((try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []).filter { ["sqlite", "part"].contains($0.pathExtension) }
        guard await Self.scrub(file, copies: files, bookmarks: ids("bookmark"), folders: ids("folder"), messages: ids("message")) else { return false }
        try? db.transaction { for (kind, id) in list { try db.run("DELETE FROM scrubs WHERE kind=? AND id=?", kind, id) } }
        return true
    }

    @concurrent nonisolated private static func scrub(_ main: String, copies: [URL], bookmarks: [String], folders: [String], messages: [String]) async -> Bool {
        func list(_ ids: [String]) -> String { "(" + ids.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }.joined(separator: ",") + ")" }
        /// Сколько найдено. nil, если такой таблицы нет или файл не читается.
        func count(_ db: OpaquePointer?, _ sql: String) -> Int? {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW else { return nil }
            return Int(sqlite3_column_int64(statement, 0))
        }
        func work(_ path: String, _ body: (OpaquePointer?) -> Bool) -> Bool {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return false }
            sqlite3_busy_timeout(db, 10000)
            return body(db)
        }
        func run(_ db: OpaquePointer?, _ sql: String) -> Bool { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }
        /// Индекс и база собираются заново, поэтому старых слов не остаётся и в свободных местах файла.
        func rebuild(_ db: OpaquePointer?) -> Bool {
            let hasIndex = count(db, "SELECT count(*) FROM sqlite_master WHERE name='page_index'") == 1
            return (!hasIndex || run(db, "INSERT INTO page_index(page_index) VALUES('rebuild')")) && run(db, "VACUUM")
        }
        var isClean = work(main) { rebuild($0) && run($0, "PRAGMA wal_checkpoint(TRUNCATE)") }
        for copy in copies {
            // Недописанная копия никому не нужна.
            if copy.pathExtension == "part" { try? FileManager.default.removeItem(at: copy); continue }
            let path = copy.path(percentEncoded: false), date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]
            isClean = work(path) { db in
                guard let marked = count(db, "SELECT count(*) FROM bookmarks WHERE id IN \(list(bookmarks))"), let closed = count(db, "SELECT count(*) FROM folders WHERE id IN \(list(folders))") else { return false }
                // В копиях прежних версий чатов ещё нет.
                let isQuoted = "id IN \(list(messages)) OR id IN (SELECT message_id FROM chat_pages WHERE bookmark_id IN \(list(bookmarks)))"
                let quoted = count(db, "SELECT count(*) FROM chat_messages WHERE \(isQuoted)") ?? 0
                // Память об обмене из копии никогда не возвращается, а адреса в ней есть, поэтому стираем её всю.
                let shared = ["browser_links", "browser_marks"].filter { (count(db, "SELECT count(*) FROM \($0)") ?? 0) > 0 }
                return marked + closed + quoted + shared.count == 0 || run(db, """
                PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;
                \(quoted > 0 ? "DELETE FROM chat_messages WHERE \(isQuoted); DELETE FROM chats WHERE id NOT IN (SELECT chat_id FROM chat_messages);" : "")
                DELETE FROM bookmarks WHERE id IN \(list(bookmarks)); DELETE FROM folders WHERE id IN \(list(folders));
                \(shared.map { "DELETE FROM \($0);" }.joined())
                """) && rebuild(db)
            } && isClean
            // По дате файла Mewshelf показывает, от какого дня копия.
            if let date { try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path) }
        }
        return isClean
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

    /// Ссылки, картинки, видео, файлы и команды со страницы. nil, если Mewshelf их ещё не собирала.
    func materials(_ id: String) throws -> [Material]? {
        try db.query("SELECT data FROM materials WHERE id=?", id) { $0.string(0) }.first??.data(using: .utf8).flatMap { try? JSONDecoder().decode([Material].self, from: $0) }
    }

    func setMaterials(_ list: [Material], for id: String) throws {
        try db.run("INSERT INTO materials(id,data) SELECT id,? FROM bookmarks WHERE id=? ON CONFLICT(id) DO UPDATE SET data=excluded.data", try Self.json(list), id)
    }

    // MARK: Разговоры

    struct SavedChat { var id: String, name: String?, folderID: String?, createdAt: Date, messages: [Data] = [] }

    func chats() throws -> [SavedChat] {
        var messages: [String: [Data]] = [:]
        for (chat, data) in try db.query("SELECT chat_id,data FROM chat_messages ORDER BY asked_at,rowid", map: { ($0.string(0)!, Data($0.string(1)!.utf8)) }) { messages[chat, default: []].append(data) }
        return try db.query("SELECT id,name,folder_id,created_at FROM chats") { row in
            SavedChat(id: row.string(0)!, name: row.string(1), folderID: row.string(2), createdAt: row.date(3) ?? .now, messages: messages[row.string(0)!] ?? [])
        }
    }

    func save(_ chat: SavedChat) throws {
        try db.run("INSERT INTO chats(id,name,folder_id,created_at) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,folder_id=excluded.folder_id", chat.id, chat.name, chat.folderID, chat.createdAt)
    }

    func saveMessage(_ id: String, in chat: String, askedAt: Date, _ message: some Encodable, pages: [String]) throws {
        try db.transaction {
            try db.run("INSERT INTO chat_messages(id,chat_id,asked_at,data) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data", id, chat, askedAt, try Self.json(message))
            try db.run("DELETE FROM chat_pages WHERE message_id=?", id)
            for page in Set(pages) { try db.run("INSERT INTO chat_pages(message_id,bookmark_id) VALUES(?,?)", id, page) }
        }
    }

    func deleteMessage(_ id: String) throws { try db.run("DELETE FROM chat_messages WHERE id=?", id) }
    func deleteChat(_ id: String) throws { try db.run("DELETE FROM chats WHERE id=?", id) }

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

    /// Копию делаем или чистим: вместе нельзя, иначе в свежую копию попало бы то, что уже закрыто паролем.
    private var isCopying = false

    /// Раз в день сохраняет копию базы и держит последние четырнадцать.
    func backUpToday() async throws {
        while isCopying { try await Task.sleep(for: .milliseconds(50)) }
        isCopying = true
        defer { isCopying = false }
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
        let work = FileManager.default.temporaryDirectory.appending(path: "mewshelf-restore-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.copyItem(at: backup, to: work)
        do { try Self.migrate(SQLite(path: work.path(percentEncoded: false))) }
        try Self.vacuum(from: file, to: backups.appending(path: "library-before-restore-\(stamp).sqlite"))
        try db.run("ATTACH ? AS old", work.path(percentEncoded: false))
        defer { try? db.exec("DETACH old") }
        /// Условие отсеивает то, что сейчас закрыто паролем: папки с паролем остаются как есть.
        let tables = [
            ("folders", "id,parent_id,name,details,icon,position,rule,hidden,color", "id NOT IN (SELECT id FROM main.folders)"),
            ("bookmarks", "id,url,title,title_locked,summary,summary_locked,note,created_at,screenshot,capture_error,suggestion,organized_at,copy,opened_at,checked_at,link_error,read_at,remind_at,kept_at", "id NOT IN (SELECT id FROM main.locked_items)"),
            ("bookmark_folders", "bookmark_id,folder_id,position", "bookmark_id IN (SELECT id FROM main.bookmarks) AND folder_id NOT IN (SELECT folder_id FROM main.locks)"),
            ("bookmark_tags", "bookmark_id,tag,position", "bookmark_id IN (SELECT id FROM main.bookmarks)"),
            ("highlights", "id,bookmark_id,text,created_at", "bookmark_id IN (SELECT id FROM main.bookmarks)"), ("pages", "id,text", "id IN (SELECT id FROM main.bookmarks)"),
            ("materials", "id,data", "id IN (SELECT id FROM main.bookmarks)"),
            // Сначала закладки, потом замки: пока замка нет, видно, что папка пришла из копии.
            ("locked_items", "id,folder_id,data", "id NOT IN (SELECT id FROM main.locked_items) AND folder_id NOT IN (SELECT folder_id FROM main.locks)"),
            ("locks", "folder_id,salt,rounds,key,mistakes", "folder_id NOT IN (SELECT folder_id FROM main.locks)"),
        ]
        let kept = try db.query("SELECT id,parent_id FROM folders WHERE id IN (SELECT folder_id FROM locks)") { ($0.string(0)!, $0.string(1)) }
        try db.transaction {
            // Папка с паролем не должна исчезнуть вместе с внешней.
            for (id, _) in kept { try db.run("UPDATE folders SET parent_id=NULL WHERE id=?", id) }
            // Обычные закладки, которые в копии закрыты паролем, обмен потом не должен вернуть открытыми.
            let closing = Set(try db.query("SELECT url FROM main.bookmarks WHERE id IN (SELECT id FROM old.locked_items)") { URLTools.key($0.string(0)!) })
            try Self.markPosts(db, closing)
            try Self.conceal(db, removes: false) { closing.contains($1) }
            // Память о браузерах сбрасываем: иначе то, чего нет в копии, выглядело бы удалённым и исчезло бы и из Chrome.
            try db.exec("PRAGMA defer_foreign_keys=ON; DELETE FROM main.bookmarks; DELETE FROM main.folders WHERE id NOT IN (SELECT folder_id FROM main.locks); DELETE FROM main.browser_links;")
            for (table, columns, condition) in tables { try db.exec("INSERT INTO main.\(table)(\(columns)) SELECT \(columns) FROM old.\(table) WHERE \(condition);") }
            for (id, parent) in kept { try db.run("UPDATE folders SET parent_id=? WHERE id=? AND EXISTS(SELECT 1 FROM folders WHERE id=? AND rule IS NULL)", parent, id, parent) }
            try db.exec("UPDATE main.folders SET parent_id=NULL WHERE parent_id IN (SELECT folder_id FROM main.locks) OR parent_id NOT IN (SELECT id FROM main.folders);")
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
        guard var sealed = try? Set(db.query("SELECT id FROM locked_items", map: { $0.string(0)! })) else { return }
        var old = Set<String>()
        let files = (try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "sqlite" {
            // Не смогли прочитать копию, значит не знаем, что ей нужно: ничего не удаляем.
            guard let copy = try? SQLite(path: url.path(percentEncoded: false), readOnly: true),
                  let ids = try? copy.query("SELECT id FROM bookmarks", map: { $0.string(0)! }) else { return }
            old.formUnion(ids)
            sealed.formUnion((try? copy.query("SELECT id FROM locked_items", map: { $0.string(0)! })) ?? [])
        }
        let current = Set(bookmarks.map(\.id)), used = Set(bookmarks.flatMap { [$0.screenshot, $0.copy].compactMap { $0 } })
        for folder in [screenshots, copies] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
            where file.hasSuffix(".jpg") || file.hasSuffix(".pdf") {
                let id = Self.owner(file)
                if !used.contains(file), current.contains(id) || !old.contains(id) { try? FileManager.default.removeItem(at: folder.appending(path: file)) }
            }
        }
        for file in (try? FileManager.default.contentsOfDirectory(atPath: locked.path(percentEncoded: false))) ?? [] where !sealed.contains(Self.owner(file)) {
            try? FileManager.default.removeItem(at: locked.appending(path: file))
        }
    }
}
