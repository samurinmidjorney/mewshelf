import Foundation
import Testing

/// Переезд со старого имени Polka: ничего не теряется и не перезаписывается.
struct MoveTests {
    private let files = FileManager.default
    private func root() -> URL { files.temporaryDirectory.appending(path: "mewshelf-tests/\(UUID().uuidString)") }

    @Test func movesTheLibrary() throws {
        let root = root(), old = root.appending(path: "Polka"), new = root.appending(path: "Mewshelf")
        #expect(!Home.needsMove(from: old, to: new), "первый запуск: переносить нечего")
        try Home.moveLibrary(from: old, to: new)
        #expect(!files.fileExists(atPath: new.path))

        do {
            let library = try Library(store: Store(directory: old))
            _ = library.add(["https://a.com", "https://b.com"], folderID: nil)
            try Data("снимок".utf8).write(to: old.appending(path: "Screenshots/a-1.jpg"))
        }
        // Из этой папки расширение читает Chrome.
        try files.createDirectory(at: old.appending(path: Home.oldExtension), withIntermediateDirectories: true)
        #expect(Home.needsMove(from: old, to: new))
        try Home.moveLibrary(from: old, to: new)
        #expect(!Home.needsMove(from: old, to: new))
        // До открытия: библиотека сама убирает снимки, у которых нет закладки.
        #expect(files.fileExists(atPath: new.appending(path: "Screenshots/a-1.jpg").path))
        #expect(try Library(store: Store(directory: new)).allBookmarks.count == 2)
        #expect(try files.contentsOfDirectory(atPath: old.path) == [Home.oldExtension], "расширение осталось там, где его ищет Chrome")

        // Прежнюю программу открыли снова, и она завела пустую базу. Новую библиотеку это не трогает.
        do { _ = try Library(store: Store(directory: old)) }
        #expect(!Home.needsMove(from: old, to: new))
        try Home.moveLibrary(from: old, to: new)
        #expect(try Library(store: Store(directory: new)).allBookmarks.count == 2)
    }

    /// Не вышло перенести: ошибка, а не пустая библиотека на новом месте.
    @Test func failsLoudly() throws {
        let root = root(), old = root.appending(path: "Polka"), new = root.appending(path: "Mewshelf")
        do { _ = try Library(store: Store(directory: old)) }
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        try Data().write(to: new.appending(path: "чужой файл"))
        #expect(throws: SQLiteError.self) { try Home.moveLibrary(from: old, to: new) }
        #expect(files.fileExists(atPath: old.appending(path: "library.sqlite").path))
    }

    @Test func copiesSettingsOnce() {
        let old = "mewshelf-tests-\(UUID().uuidString)", new = "mewshelf-tests-\(UUID().uuidString)", defaults = UserDefaults.standard
        defer { for name in [old, new] { defaults.removePersistentDomain(forName: name) } }
        defaults.setPersistentDomain(["theme": "dark", "AppleLanguages": ["en"], "view.list": true], forName: old)
        defaults.setPersistentDomain(["view.list": false], forName: new)
        Home.copySettings(from: old, to: new)
        let copied = defaults.persistentDomain(forName: new)
        #expect(copied?["theme"] as? String == "dark" && copied?["AppleLanguages"] as? [String] == ["en"])
        #expect(copied?["view.list"] as? Bool == false, "выбранное в новой программе важнее")
        defaults.setPersistentDomain(["theme": "light"], forName: old)
        Home.copySettings(from: old, to: new)
        #expect(defaults.persistentDomain(forName: new)?["theme"] as? String == "dark", "второй раз не переносим")
    }

    /// Файл закладок, который сохранила ещё Polka: его папки не принимаем за папки браузера.
    @Test func readsOldExport() {
        let html = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<!-- Polka -->\n<DL><p><DT><H3>Избранное</H3><DL><p><DT><A HREF=\"https://a.com\">A</A></DL><p></DL>"
        #expect(BookmarkFile.parse(html).first?.path == ["Избранное"])
        #expect(BookmarkFile.parse(html.replacingOccurrences(of: "<!-- Polka -->", with: "")).first?.path == [])
    }
}
