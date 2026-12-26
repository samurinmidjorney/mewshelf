import Foundation
import SQLite3
import Testing

struct SearchTests {
    private func directory() -> URL { FileManager.default.temporaryDirectory.appending(path: "polka-tests/\(UUID().uuidString)") }

    @Test func findsWordsInsidePages() throws {
        let library = try Library(store: Store(directory: directory()))
        let ids = library.add(["https://a.com", "https://b.com", "https://c.com"], folderID: nil).added.map(\.id)
        library.setPageText("Большая статья про настройку индексов и ёлки в SQLite", for: ids[0])
        library.setPageText("Совсем о другом", for: ids[1])
        library.update([ids[2]]) { $0.title = "Индексы" }
        // Совпадение в названии выше совпадения в тексте, формы слова не мешают.
        #expect(library.visible(.all, query: "индексами").map(\.id) == [ids[2], ids[0]])
        #expect(library.foundText(ids[0], query: "индексами")?.contains("индексов") == true)
        #expect(library.foundText(ids[2], query: "индексами") == nil)
        #expect(library.visible(.all, query: "ёлка sqlite").map(\.id) == [ids[0]])
        #expect(library.visible(.all, query: "a.com индекс").map(\.id) == [ids[0]])
        for odd in ["\"", "*", "-", "\" OR 1", "c++", "(", "'"] { _ = library.visible(.all, query: odd) }
        library.setPageText("Теперь другое", for: ids[0])
        #expect(library.visible(.all, query: "индексами").map(\.id) == [ids[2]])
        library.delete([ids[1]])
        library.toast?.undo?()
        #expect(library.visible(.all, query: "другом").contains { $0.id == ids[1] })
        #expect(library.errorMessage == nil)
    }

    @Test func findsUkrainianAndChinese() throws {
        let library = try Library(store: Store(directory: directory()))
        let ids = library.add(["https://a.com", "https://b.com"], folderID: nil).added.map(\.id)
        library.setPageText("Стаття про налаштування бібліотеки закладок", for: ids[0])
        library.setPageText("这是一篇关于数据库全文搜索的文章，介绍了索引的工作原理。", for: ids[1])
        #expect(library.visible(.all, query: "бібліотека").map(\.id) == [ids[0]])
        #expect(library.visible(.all, query: "全文搜索").map(\.id) == [ids[1]])
        #expect(library.foundText(ids[1], query: "全文搜索")?.contains("数据库全文搜索") == true)
        #expect(library.visible(.all, query: "音乐").isEmpty)
    }

    @Test func findsByFolderName() throws {
        let library = try Library(store: Store(directory: directory()))
        let folder = Folder(name: "Рецепты")
        library.save(folder)
        library.add(["https://a.com"], folderID: folder.id)
        #expect(library.visible(.all, query: "рецепт").count == 1)
    }

    @Test func staysFastWithFiveThousand() throws {
        let library = try Library(store: Store(directory: directory()))
        let words = ["дизайн", "код", "музыка", "рецепт", "шрифт", "новости", "карта", "отчёт", "swift", "sqlite"]
        library.importItems((0..<5000).map { i in
            .init(url: "https://site\(i).com/page", title: "Страница \(i) \(words[i % 10])", path: ["Папка \(i % 20)"], tags: [words[i % 7]], summary: "Описание страницы", createdAt: nil)
        })
        for (i, b) in library.bookmarks.enumerated() where i % 5 == 0 { library.setPageText(String(repeating: "\(words[i % 10]) текст страницы ", count: 100), for: b.id) }
        let clock = ContinuousClock()
        let search = clock.measure { _ = library.visible(.all, query: "шрифт текст") }
        let again = clock.measure { _ = library.visible(.all, query: "шрифт текст") }
        print("поиск по 5000: \(search), повтор: \(again)")
        #expect(search < .milliseconds(400) && again < .milliseconds(5))
    }

    @Test func restoresBackup() async throws {
        let place = directory()
        let library = try Library(store: Store(directory: place))
        let outer = Folder(name: "Внешняя"), inner = Folder(parentID: outer.id, name: "Внутренняя")
        library.save(outer)
        library.save(inner)
        let b = library.add(["https://a.com"], folderID: inner.id, tag: "важное").added[0]
        library.setPageText("уникальноеслово", for: b.id)
        try Data("pdf".utf8).write(to: library.store.copies.appending(path: "\(b.id)-1.pdf"))
        library.update([b.id]) { $0.copy = "\(b.id)-1.pdf" }
        try await library.store.backUpToday()
        let backup = try #require(library.store.listBackups().first)
        #expect(backup.count == 1)

        library.delete([b.id])
        library.deleteFolder(outer.id)
        library.add(["https://new.com"], folderID: nil)
        // Файлы удалённой закладки живут, пока их помнит хоть одна копия.
        library.store.removeOrphanedFiles(keeping: library.bookmarks)
        library.restore(backup)
        #expect(library.errorMessage == nil)
        #expect(library.bookmarks.map(\.url) == ["https://a.com/"])
        #expect(library.bookmark(b.id)?.tags == ["важное"] && library.bookmark(b.id)?.copy == "\(b.id)-1.pdf")
        #expect(library.path(inner.id) == "Внешняя / Внутренняя")
        #expect(library.visible(.all, query: "уникальноеслово").count == 1)
        // То, что было перед восстановлением, тоже можно вернуть.
        #expect(library.store.listBackups().count == 2)
        #expect(try Library(store: Store(directory: place)).bookmarks.count == 1)
    }

    @Test func updatesOldLibrary() throws {
        let place = directory()
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        var db: OpaquePointer?
        sqlite3_open(place.appending(path: "library.sqlite").path(percentEncoded: false), &db)
        #expect(sqlite3_exec(db, """
        CREATE TABLE folders (id TEXT PRIMARY KEY, parent_id TEXT REFERENCES folders(id) ON DELETE CASCADE, name TEXT NOT NULL, details TEXT NOT NULL DEFAULT '', icon TEXT NOT NULL DEFAULT 'folder', position REAL NOT NULL DEFAULT 0);
        CREATE TABLE bookmarks (id TEXT PRIMARY KEY, url TEXT NOT NULL UNIQUE, title TEXT NOT NULL, title_locked INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL DEFAULT '', summary_locked INTEGER NOT NULL DEFAULT 0, folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL, created_at REAL NOT NULL, screenshot TEXT, capture_error TEXT, page_text TEXT NOT NULL DEFAULT '', suggestion TEXT, organized_at REAL);
        CREATE TABLE bookmark_tags (bookmark_id TEXT NOT NULL REFERENCES bookmarks(id) ON DELETE CASCADE, tag TEXT NOT NULL, position INTEGER NOT NULL, PRIMARY KEY (bookmark_id, tag));
        INSERT INTO folders(id,name) VALUES('f','Дизайн');
        INSERT INTO bookmarks(id,url,title,folder_id,created_at,page_text) VALUES('x','https://a.com/','A','f',1,'старый текст'),('y','https://b.com/','B',NULL,2,'');
        INSERT INTO bookmark_tags VALUES('x','svg',0),('x','css',1);
        PRAGMA user_version = 1;
        """, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let library = try Library(store: Store(directory: place))
        #expect(library.visible(.all, query: "старый").count == 1)
        #expect(library.pageText("x") == "старый текст")
        #expect(library.bookmark("x")?.folderIDs == ["f"] && library.bookmark("x")?.tags == ["svg", "css"] && library.bookmark("y")?.folderIDs == [])
        let backup = try #require(library.store.listBackups().first)
        library.delete(["x"])
        library.restore(backup)
        #expect(library.errorMessage == nil && library.bookmarks.count == 2)
        #expect(library.bookmark("x")?.folderIDs == ["f"] && library.bookmark("x")?.tags == ["svg", "css"])
    }

    @Test func respectsTagSetting() {
        let answer = AIFormat.Organized(tags: ["swift"], new_tags: ["новый"], folder: nil, new_folder: nil, summary: nil)
        let b = Bookmark(url: "https://a.com/", title: "A")
        func tags(_ allow: Bool) -> [String] {
            AIFormat.suggestion(from: answer, for: b, folderIDs: [], folderNames: [], existingTags: ["swift"], allowNewTags: allow).tags
        }
        #expect(tags(true) == ["swift", "новый"] && tags(false) == ["swift"])
        #expect(AIFormat.organizePrompt(folders: [], tags: [], examples: [], folderNames: [:], allowNewTags: false, rules: "моё правило").contains("моё правило"))
        #expect(AIFormat.organizePrompt(folders: [], tags: [], examples: [], folderNames: [:], language: "Ukrainian").contains("one plain Ukrainian sentence"))
    }
}
