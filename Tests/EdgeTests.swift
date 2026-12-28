import Foundation
import Testing

/// Случаи, на которых Mewshelf когда-то теряла или портила данные.
struct EdgeTests {
    private func library(_ urls: [String] = []) throws -> Library {
        let library = try FeatureTests.make()
        if !urls.isEmpty { library.add(urls, folderID: nil) }
        return library
    }

    @Test func pastesLinksWhole() {
        func one(_ text: String) -> [String] { URLTools.extract(text) }
        #expect(one("https://en.wikipedia.org/wiki/Swift_(programming_language)") == ["https://en.wikipedia.org/wiki/Swift_(programming_language)"])
        #expect(one("Смотри https://a.com/page. И ещё (https://b.com/x), «https://c.com/y»!") == ["https://a.com/page", "https://b.com/x", "https://c.com/y"])
        #expect(one("[Название](https://a.com/x) Ссылка:https://b.com/y") == ["https://a.com/x", "https://b.com/y"])
        #expect(one("https://web.archive.org/web/2020/https://a.com/") == ["https://web.archive.org/web/2020/https://a.com/"])
        #expect(one("Привет. Версия 2.5, т.е. см. README.md и т.д.").isEmpty)
        #expect(one("a.com b.com\nc.com, d.com/x") == ["https://a.com/", "https://b.com/", "https://c.com/", "https://d.com/x"])
        #expect(one("зайди на www.a.com или b.com/x") == ["https://www.a.com/", "https://b.com/x"])
        #expect(one("3.5").isEmpty && one("т.е").isEmpty)
    }

    @Test func keepsPagesBehindTheHash() {
        for url in ["https://web.telegram.org/a/#-100123", "https://mail.google.com/mail/u/0/#inbox/abc", "https://docs.google.com/spreadsheets/d/1/edit#gid=5", "https://a.com/#/route"] { #expect(URLTools.normalize(url) == url) }
        #expect(URLTools.normalize("https://a.com/x#Установка") == "https://a.com/x" && URLTools.normalize("https://a.com/x#1-intro") == "https://a.com/x")
        #expect(URLTools.normalize("https://a.com/x#:~:text=раз=два") == "https://a.com/x" && URLTools.normalize("https://a.com/#/route:~:text=a") == "https://a.com/#/route")
    }

    @Test func keepsSharpInTags() {
        #expect(TagTools.clean("C#") == "c#" && TagTools.clean(" #Дизайн, ") == "дизайн" && TagTools.clean("#") == nil && TagTools.clean("f#/web") == "f#/web")
    }

    @Test func renamesTagsWithoutLosingThem() throws {
        let library = try library(["https://a.com", "https://b.com"]), ids = library.bookmarks.map(\.id)
        library.update([ids[0]]) { $0.tags = ["дизайн", "дизайн/иконки"] }
        library.update([ids[1]]) { $0.tags = ["программирование/инструменты разработчика/отладка"] }
        var smart = Folder.newSmart
        smart.name = "Иконки"
        smart.rule = SmartRule(conditions: [.init(field: .tag, value: "дизайн/иконки")])
        library.save(smart)
        library.replaceTags([TagMerge(keep: "разработка программного обеспечения", merge: ["программирование"], reason: "")], message: "")
        #expect(library.bookmark(ids[1])?.tags == ["разработка программного обеспечения/инструменты разработчика/отладка"], "длинный тег не исчезает")
        library.replaceTags([TagMerge(keep: "дизайн/иконки", merge: ["дизайн"], reason: "")], message: "")
        #expect(library.bookmark(ids[0])?.tags == ["дизайн/иконки"] && library.count(in: smart) == 1)
        library.replaceTags([TagMerge(keep: "значки", merge: ["дизайн/иконки"], reason: "")], message: "")
        #expect(library.folder(smart.id)?.rule?.conditions[0].value == "значки" && library.count(in: smart) == 1, "умная папка идёт за тегом")
        library.toast?.undo?()
        #expect(library.folder(smart.id)?.rule?.conditions[0].value == "дизайн/иконки" && library.count(in: smart) == 1)
    }

    /// Окно папки осталось открытым, а скрытое тем временем закрылось.
    @Test func keepsSubfolderHidden() throws {
        let library = try library(), outer = Folder(name: "Личное", isHidden: true)
        library.setUnlocked(true)
        library.save(outer)
        var inner = Folder(parentID: outer.id, name: "Врачи")
        library.save(inner)
        library.add(["https://secret.com"], folderID: inner.id)
        library.setUnlocked(false)
        inner.name = "Врачи и анализы"
        library.save(inner)
        #expect(library.folders.isEmpty && library.bookmarks.isEmpty && library.isSecret(folder: inner.id))
        // Заметку к скрытой закладке, начатую до закрытия, тоже сохраняем.
        let id = try #require(library.existing("https://secret.com")).id
        library.update([id]) { $0.note = "анализы" }
        #expect(library.bookmark(id) == nil && library.isLocked(id) && library.stored(id)?.note == "анализы")
    }

    @Test func retriesCapturesLostToTheNetwork() throws {
        let library = try library(["https://a.com", "https://b.com", "https://c.com", "https://d.com"]), ids = library.bookmarks.map(\.id)
        library.update([ids[0]]) { $0.captureError = "Нет интернета" }
        library.update([ids[1]]) { $0.captureError = "Сайт не найден" }
        library.update([ids[2]]) { $0.captureError = "Это файл, а не страница" }
        #expect(Set(library.awaitingCapture()) == [ids[0], ids[1], ids[3]] && library.awaitingCapture(offlineOnly: true) == [ids[0]])
    }

    @Test func undoRemovesTheFolderItCreated() throws {
        let library = try library(["https://a.com"]), id = library.bookmarks[0].id
        library.update([id]) { $0.suggestion = Suggestion(tags: ["тег"], newFolder: "Новая") }
        library.accept([id])
        #expect(library.folders.map(\.name) == ["Новая"])
        library.toast?.undo?()
        #expect(library.folders.isEmpty && library.bookmark(id)?.suggestion?.newFolder == "Новая")
    }

    @Test func importsFoldersNamedLikeTheBrowsersOwn() throws {
        let html = """
        <DL><p><DT><H3>Bookmarks bar</H3><DL><p><DT><H3>Музыка</H3><DL><p><DT><H3>Избранное</H3><DL><p>
        <DT><A HREF="https://a.com/">A</A><DT><A HREF="https://b.com/"></A></DL><p></DL><p></DL><p></DL><p>
        """
        let items = BookmarkFile.parse(html)
        #expect(items.map(\.path) == [["Музыка", "Избранное"], ["Музыка", "Избранное"]])
        let library = try library()
        library.importItems(items)
        #expect(library.existing("https://a.com")?.titleLocked == true && library.existing("https://b.com")?.titleLocked == false, "названия не было: возьмём со страницы")
        // Свой файл возвращается без потерь, даже если папка названа как у браузера.
        let own = Folder(name: "Закладки")
        library.save(own)
        library.add(["https://c.com"], folderID: own.id)
        let back = BookmarkFile.parse(BookmarkFile.export(folders: library.folders, bookmarks: library.bookmarks))
        #expect(back.first { $0.url == "https://c.com/" }?.path == ["Закладки"])
    }

    /// Описание принадлежит ссылке, после которой стоит, даже если саму ссылку мы пропускаем.
    @Test func keepsDescriptionsApart() {
        let html = """
        <DL><p><DT><A HREF="https://a.com/">A</A><DD>Про A
        <DT><A HREF="javascript:void(0)">Кнопка</A><DD>Про кнопку
        <DT><H3>Папка</H3><DD>Про папку
        <DL><p><DT><A HREF="https://b.com/">B</A></DL><p><DD>Ничьё
        </DL><p>
        """
        #expect(BookmarkFile.parse(html).map(\.summary) == ["Про A", ""])
    }

    @Test func notesSurviveTheFile() throws {
        let library = try library(["https://a.com", "https://b.com", "https://c.com"]), ids = library.bookmarks.map(\.id)
        let note = "Строка с \"кавычками\" & <знаками>\n\nи вторая > первой"
        library.update([ids[0]]) { ($0.summary, $0.note) = ("Описание", note) }
        library.update([ids[1]]) { $0.note = note }
        library.update([ids[2]]) { $0.summary = "Только описание" }
        let html = BookmarkFile.export(folders: [], bookmarks: library.bookmarks), back = BookmarkFile.parse(html)
        for b in library.bookmarks {
            let item = back.first { $0.url == b.url }
            #expect(item?.summary == b.summary && item?.note == b.note, "\(b.url)")
        }
        // Другая программа видит заметку в описании, а чужому полю NOTE мы не верим.
        let foreign = BookmarkFile.parse(html.replacingOccurrences(of: "<!-- Mewshelf -->", with: ""))
        #expect(foreign.first { $0.url == library.bookmarks[0].url }?.summary.contains("и вторая") == true && foreign.allSatisfy(\.note.isEmpty))
    }

    /// Удалённую закладку вернули: текст страницы ищется снова, и материалы на месте.
    @Test func undoBringsEverythingBack() throws {
        let library = try library(["https://a.com"]), id = library.bookmarks[0].id
        library.setPageText("редкое слово капибара", for: id)
        try library.store.setMaterials([Material(kind: .link, title: "Статья", url: "https://a.com/1")], for: id)
        library.delete([id])
        #expect(library.visible(.all, query: "капибара", sort: .new).isEmpty)
        library.toast?.undo?()
        #expect(library.visible(.all, query: "капибара", sort: .new).map(\.id) == [id] && library.materials(id)?.map(\.title) == ["Статья"])
    }

    @Test func findsCapitalYo() throws {
        let library = try library(["https://a.com"])
        library.setPageText("Ёлка и ёжик", for: library.bookmarks[0].id)
        #expect(library.visible(.all, query: "ёлка", sort: .new).count == 1 && library.visible(.all, query: "елка", sort: .new).count == 1)
    }

    @Test func saysWhereTheBookmarkLeft() throws {
        let library = try library(["https://a.com"]), id = library.bookmarks[0].id, a = Folder(name: "А"), b = Folder(name: "Б")
        library.save(a); library.save(b)
        library.addFolder(a.id, to: [id]); library.addFolder(b.id, to: [id])
        library.move([id], to: nil, from: a.id)
        #expect(library.bookmark(id)?.folderIDs == [b.id] && library.toast?.text.contains("«А»") == true)
        library.move([id], to: nil, from: b.id)
        #expect(library.bookmark(id)?.folderIDs.isEmpty == true && library.toast?.text.contains("«Б»") == false)
    }

    @Test func modelNeverGetsHiddenBookmarks() throws {
        let library = try library(["https://a.com"]), secret = Folder(name: "Личное", isHidden: true)
        library.setUnlocked(true)
        library.save(secret)
        library.move([library.bookmarks[0].id], to: secret.id)
        let settings = AISettings(defaults: UserDefaults(suiteName: "mewshelf-tests-\(UUID().uuidString)")!)
        (settings.preset, settings.model) = (.ollama, "test")
        let organizer = Organizer(library: library, settings: settings)
        organizer.add(library.bookmarks.map(\.id))
        #expect(organizer.remaining == 0 && organizer.lastError != nil)
    }
}
