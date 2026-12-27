import Foundation
import Testing

struct CoreTests {
    @Test func normalizesAddresses() {
        #expect(URLTools.normalize("Tabler.io/icons?utm_source=x&page=2#top") == "https://tabler.io/icons?page=2")
        #expect(URLTools.normalize("http://example.com:80") == "http://example.com/")
        #expect(URLTools.normalize("example.com:8080/a") == "https://example.com:8080/a")
        #expect(URLTools.normalize("https://app.test/#/route") == "https://app.test/#/route")
        for bad in ["javascript:alert(1)", "file:///etc/passwd", "https://user:pw@site.com", "просто текст", "", "слово"] {
            #expect(URLTools.normalize(bad) == nil, "\(bad)")
        }
        #expect(URLTools.key("https://www.a.com/x/") == URLTools.key("http://a.com/x"))
        #expect(URLTools.extract("смотри https://a.com, и (b.com/x) https://a.com/").count == 2)
    }

    @Test func importsAndExportsBrowserFile() throws {
        let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p>
        <DT><H3 PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3><DL><p>
          <DT><H3>Дизайн</H3><DL><p>
            <DT><H3>Иконки</H3><DL><p>
              <DT><A HREF="https://tabler.io/icons" ADD_DATE="1700000000" TAGS="svg,React">Tabler &amp; Co</A>
              <DD>Набор иконок
            </DL><p>
            <DT><A HREF="https://a.com/">A</A>
          </DL><p>
          <DT><A HREF="javascript:void(0)">Скрипт</A>
          <DT><A HREF="https://b.com/">B</A>
        </DL><p></DL><p>
        """
        let items = BookmarkFile.parse(html)
        #expect(items.map(\.path) == [["Дизайн", "Иконки"], ["Дизайн"], []])
        #expect(items[0].title == "Tabler & Co")
        #expect(items[0].tags == ["svg", "react"])
        #expect(items[0].summary == "Набор иконок")
        #expect(items[0].createdAt == Date(timeIntervalSince1970: 1_700_000_000))

        let parent = Folder(name: "Дизайн"), child = Folder(parentID: parent.id, name: "A < B")
        let saved = Bookmark(url: "https://a.com/?x=1&y=2", title: "\"Кавычки\"", summary: "Текст", folderIDs: [child.id], tags: ["svg"])
        let again = BookmarkFile.parse(BookmarkFile.export(folders: [parent, child], bookmarks: [saved]))
        #expect(again.count == 1)
        #expect(again.first?.path == ["Дизайн", "A < B"])
        #expect(again.first?.url == saved.url && again.first?.title == saved.title && again.first?.tags == ["svg"])
    }

    @Test func storesEverything() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = Folder(name: "Папка"), child = Folder(parentID: folder.id, name: "Внутри")
        var b = Bookmark(url: "https://a.com/", title: "A", folderIDs: [child.id], tags: ["b", "a"])
        b.suggestion = Suggestion(tags: ["c"], newFolder: "Новая")
        do {
            let store = try Store(directory: directory)
            try store.save([folder, child])
            try store.save([b])
            try store.setPageText("текст", for: b.id)
        }
        let store = try Store(directory: directory)
        let loaded = try #require(try store.bookmarks().first)
        #expect(loaded.tags == ["b", "a"] && loaded.suggestion == b.suggestion && loaded.folderIDs == [child.id])
        b.title = "Новое имя"
        try store.save([b])
        #expect(try store.pageText(b.id) == "текст")
        try store.deleteFolders([folder.id])
        #expect(try store.folders().isEmpty)
        #expect(try store.bookmarks().first?.folderIDs == [])
        #expect(throws: SQLiteError.self) { try store.save([Bookmark(url: "https://a.com/", title: "Дубль")]) }
        #expect(try store.bookmarks().count == 1)
    }

    @Test func cleansTags() {
        #expect(TagTools.clean([" #UI  Kit ", "ui kit", ""]) == ["ui kit"])
        let merges = TagTools.obviousDuplicates(["icons": 5, "icon": 1, "ui-kit": 2, "ui kit": 3, "css": 1])
        #expect(merges.map(\.keep) == ["icons", "ui kit"])
        let checked = TagTools.validate(
            [TagMerge(keep: "js", merge: ["javascript", "нет такого"], reason: ""), TagMerge(keep: "javascript", merge: ["js"], reason: "")],
            existing: ["js", "javascript"])
        #expect(checked.map(\.merge) == [["javascript"]])
    }

    /// Страница taste-skill: модель приписывала ей посторонние теги и не называла главного.
    @Test func namesPurposeOfPage() {
        let b = Bookmark(url: "https://github.com/a/taste-skill", title: "Agent skills that give coding agents taste")
        let text = "Taste Skill helps your coding agent design and build websites, portfolios and dashboards."
        func tags(_ topics: [AIFormat.Topic], _ existing: Set<String>, text: String = text) -> [String] {
            AIFormat.suggestion(from: .init(topics: topics), for: b, text: text, folderIDs: [], folderNames: [], existingTags: existing).tags
        }
        let mine: Set = ["3d", "ai", "assets", "coding", "editor", "pipeline", "ui"]
        #expect(tags([.init("web design"), .init("coding agent", "editor"), .init("ui design", "editor")], mine) == ["coding", "ui", "web design"])
        // Связь по смыслу принимаем, если слово есть на странице.
        #expect(tags([.init("landing pages", "design")], ["design"]) == ["design", "landing pages"])
        #expect(tags([.init("landing pages", "cooking")], ["cooking"]) == ["landing pages"])
        // Русский тег на английской странице по словам не проверить.
        #expect(tags([.init("лендинги", "дизайн")], ["дизайн"]) == ["дизайн", "лендинги"])
        // Тег внутри другого слова не считается: «ai» есть в «portrait», но это не он.
        #expect(tags([.init("portrait photos", "ai")], ["ai"], text: "portrait and daily train photos") == ["portrait photos"])
    }

    @Test func readsModelAnswers() throws {
        let raw = "<think>{хм}</think>```json\n{\"about\":\"Icons for React\",\"topics\":[{\"name\":\"svg icons\",\"same_as\":\"SVG\"},{\"name\":\"React\",\"same_as\":null},\"иконки\",{\"name\":\"лишний\"}],\"folder\":2,\"new_folder\":\"Нет\",\"summary\":\"Да\"}\n```"
        let answer = try AIFormat.decode(AIFormat.Organized.self, from: raw)
        let many = Set((0..<20).map { "t\($0)" } + ["svg", "react"])
        let free = Bookmark(url: "https://a.com/", title: "A", tags: ["react"])
        let s = AIFormat.suggestion(from: answer, for: free, folderIDs: ["f1", "f2"], folderNames: [], existingTags: many)
        #expect(s.tags == ["svg", "svg icons", "иконки"] && s.folderID == "f2" && s.newFolder == nil)
        var placed = free
        placed.folderIDs = ["f1"]
        let kept = AIFormat.suggestion(from: answer, for: placed, folderIDs: ["f1", "f2"], folderNames: [], existingTags: many)
        #expect(kept.folderID == nil && kept.newFolder == nil)
        #expect(throws: AIError.self) { try AIFormat.decode(AIFormat.Organized.self, from: "не знаю") }
    }
}
