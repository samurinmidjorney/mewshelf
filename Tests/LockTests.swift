import CryptoKit
import Foundation
import Testing

/// Папки с паролем: что видно снаружи, что остаётся на диске и что происходит после ошибок.
@Suite(.serialized) struct LockTests {
    private static let password = "tulip river 42"
    private static func quick() { FolderLock.rounds = 50 }

    /// Папка с двумя закладками: у одной есть всё, что может быть у закладки.
    private func make() throws -> (library: Library, folder: Folder, rich: String, plain: String) {
        Self.quick()
        let library = try FeatureTests.make(), folder = Folder(name: "Личное"), other = Folder(name: "Другая")
        library.save(folder); library.save(other)
        let rich = library.add(["https://secret-zebra.example/page"], title: "Тайный zebraword", folderID: folder.id, tag: "zebratag").added[0].id
        library.addFolder(other.id, to: [rich])
        let shot = "\(rich)-00000001.jpg", copy = "\(rich)-00000001.pdf"
        try Data("zebrashot".utf8).write(to: library.store.screenshots.appending(path: shot))
        try Data("zebracopy".utf8).write(to: library.store.copies.appending(path: copy))
        try Data("zebraold".utf8).write(to: library.store.screenshots.appending(path: "\(rich)-0000old0.jpg"))
        library.update([rich]) { b in
            (b.note, b.summary, b.screenshot, b.copy, b.remindAt, b.readAt) = ("zebranote", "zebrasummary", shot, copy, Date(timeIntervalSince1970: 4_000_000_000), Date(timeIntervalSince1970: 1_000_000))
            b.highlights = [Highlight(text: "zebrahighlight")]
        }
        library.setPageText("zebrapage и обычные слова", for: rich)
        let plain = library.add(["https://open.example/x"], title: "Обычная", folderID: nil).added[0].id
        library.setPageText("открытый текст", for: plain)
        return (library, folder, rich, plain)
    }

    /// Слова, которые нашлись хоть в одном файле Mewshelf.
    private func traces(_ library: Library) -> [String] {
        let files = FileManager.default.enumerator(at: library.store.directory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.flatMap { file in
            let data = (try? Data(contentsOf: file)) ?? Data()
            return ["zebra", "Тайный"].filter { data.range(of: Data($0.utf8)) != nil }.map { "\($0) в \(file.lastPathComponent)" }
        }
    }

    private func settle(_ library: Library) async { _ = await library.store.scrub() }

    @Test func hidesEverythingAndBringsItBack() async throws {
        let (library, folder, rich, plain) = try make()
        let before = try #require(library.bookmark(rich))
        try await library.store.backUpToday()
        let backup = try #require(library.store.listBackups().first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: backup.url.path(percentEncoded: false))
        #expect(!traces(library).isEmpty)

        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        #expect(traces(library) == [])
        let copy = try #require(library.store.listBackups().first)
        // Копия осталась, дата у неё прежняя, а остальные закладки на месте.
        #expect(copy.count == 1 && copy.date == Date(timeIntervalSince1970: 1_700_000_000))

        #expect(library.isOpen(folder.id) && library.openFolders[folder.id]?.items.count == 1)
        #expect(library.bookmarks.map(\.id) == [plain] && library.tagCounts.isEmpty && library.shareable.count == 1 && library.planned.isEmpty)
        #expect(library.visible(.all, query: "zebra").isEmpty && library.visible(.folder(folder.id), query: "").isEmpty && library.relevant(to: ["zebra"], limit: 5).isEmpty)
        #expect(library.existing(before.url) == nil && library.stored(rich) == nil && library.isSecret(folder: folder.id))
        #expect(!library.plainRows.contains { $0.id == folder.id } && library.openRows.contains { $0.id == folder.id })
        #expect(library.shelf(for: before.url).folders.map(\.name) == ["Другая"] && library.shelf(for: before.url).saved == nil)
        #expect(!BookmarkFile.export(folders: library.folders, bookmarks: library.bookmarks).contains("Личное"))
        #expect(await library.lockedData(rich, "jpg", in: folder.id) == Data("zebrashot".utf8))
        #expect(library.lockedItems(in: folder.id, query: "ZEBRAPAGE").count == 1 && library.lockedItems(in: folder.id, query: "нет такого").isEmpty)

        library.closeFolders()
        #expect(!library.isOpen(folder.id) && library.count(in: folder) == 0 && library.lockedItem(rich, in: folder.id) == nil)
        #expect(await library.lockedData(rich, "jpg", in: folder.id) == nil)

        // Новый запуск: папка закрыта, пароль подходит, внутри всё как было.
        let again = try Library(store: Store(directory: library.store.directory))
        #expect(again.folder(folder.id)?.isLocked == true && !again.isOpen(folder.id) && again.bookmarks.count == 1)
        #expect(await again.open(folder.id, password: Self.password) == .opened)
        #expect(await again.removeLock(folder.id))
        await settle(again)
        let after = try #require(again.bookmark(rich))
        #expect(after.folderIDs.first == folder.id && Set(after.folderIDs) == Set(before.folderIDs))
        var same = after
        (same.folderIDs, same.screenshot, same.copy) = (before.folderIDs, before.screenshot, before.copy)
        #expect(same == before && again.pageText(rich).contains("zebrapage"))
        #expect(try Data(contentsOf: #require(again.screenshotURL(after))) == Data("zebrashot".utf8) && Data(contentsOf: #require(again.copyURL(after))) == Data("zebracopy".utf8))
        #expect(again.folder(folder.id)?.isLocked == false && again.visible(.all, query: "zebrapage").count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: again.store.locked.path(percentEncoded: false)).isEmpty)
        #expect(try Library(store: Store(directory: library.store.directory)).bookmark(rich)?.tags == ["zebratag"])
    }

    @Test func deletesAfterFiveMistakes() async throws {
        let (library, folder, _, plain) = try make()
        try await library.store.backUpToday()
        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        // Копия, в которой папка уже зашифрована: после пятой ошибки уйдёт и оттуда.
        try Store.vacuum(from: library.store.directory.appending(path: "library.sqlite").path(percentEncoded: false), to: library.store.backups.appending(path: "library-later.sqlite"))
        library.closeFolders()

        // Чужая раскладка и пустое поле попыток не тратят.
        #expect(await library.open(folder.id, password: "тюльпан") == .letters)
        #expect(await library.open(folder.id, password: "") == .failed)
        #expect(await library.open(folder.id, password: "wrong 1") == .wrong(left: 4))
        // Правильный пароль обнуляет счёт.
        #expect(await library.open(folder.id, password: Self.password) == .opened)
        library.closeFolders()
        #expect(library.locks[folder.id]?.mistakes == 0)
        for n in 1...3 { #expect(await library.open(folder.id, password: "wrong \(n)") == .wrong(left: 5 - n)) }

        // Перезапуск попыток не возвращает.
        let again = try Library(store: Store(directory: library.store.directory))
        #expect(again.locks[folder.id]?.left == 2)
        #expect(await again.open(folder.id, password: "wrong 4") == .wrong(left: 1))
        #expect(again.folder(folder.id) != nil && again.locks[folder.id]?.left == 1)
        #expect(await again.open(folder.id, password: "wrong 5") == .deleted)
        await settle(again)
        #expect(again.folder(folder.id) == nil && again.locks.isEmpty && again.bookmarks.map(\.id) == [plain])
        #expect(again.toast?.text.contains("Личное") == true && again.toast?.undo == nil)
        #expect(traces(again) == [])
        #expect(try FileManager.default.contentsOfDirectory(atPath: again.store.locked.path(percentEncoded: false)).isEmpty)
        // Ни одна копия её не вернёт.
        #expect(again.store.listBackups().count == 2)
        for backup in again.store.listBackups() {
            again.restore(backup)
            #expect(again.folder(folder.id) == nil && again.bookmarks.map(\.id) == [plain])
        }
        #expect(try Library(store: Store(directory: library.store.directory)).folder(folder.id) == nil)
    }

    /// Mewshelf закрыли посреди последней проверки: само по себе число в базе папку не удаляет.
    @Test func deletesOnlyAfterRealMistake() async throws {
        let (library, folder, _, _) = try make()
        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        try library.store.setMistakes(5, folder.id)
        let again = try Library(store: Store(directory: library.store.directory))
        #expect(again.folder(folder.id) != nil && again.locks[folder.id]?.left == 1)
        #expect(await again.open(folder.id, password: Self.password) == .opened)
        #expect(again.locks[folder.id]?.mistakes == 0)
        // Две проверки сразу не идут: быстрые нажатия не тратят попытки.
        again.closeFolders()
        async let one = again.open(folder.id, password: "wrong a"), two = again.open(folder.id, password: "wrong b")
        #expect(Set([await one, await two].map { "\($0)" }) == ["wrong(left: 4)", "failed"])
        // Всё закрылось, пока пароль проверялся: папка не открывается.
        let late = Task { await again.open(folder.id, password: Self.password) }
        while again.checking == nil { await Task.yield() }
        again.closeFolders()
        #expect(await late.value == .failed && !again.isOpen(folder.id) && again.locks[folder.id]?.mistakes == 0)
    }

    @Test func movesInAndOut() async throws {
        let (library, folder, rich, plain) = try make()
        #expect(await library.lock(folder.id, password: Self.password))
        var asked: [String] = []
        library.onLocked = { ids, _ in asked += ids }
        // Ссылка, добавленная внутри, снаружи не видна, а повтор не сохраняется дважды.
        let new = library.add(["https://inside.example", "https://secret-zebra.example/page"], folderID: folder.id)
        #expect(new.added.count == 1 && new.known.map(\.id) == [rich] && asked == [new.added[0].id] && library.bookmarks.count == 1)
        library.fill(new.added[0].id, in: folder.id, files: ["jpg": Data("shot".utf8)]) { $0.bookmark.title = "Готово" }
        #expect(await library.lockedData(new.added[0].id, "jpg", in: folder.id) == Data("shot".utf8))
        // Удаление внутри можно отменить, пока папка открыта.
        library.deleteLocked(new.added[0].id, in: folder.id)
        #expect(library.openFolders[folder.id]?.items.count == 1)
        library.toast?.undo?()
        #expect(library.lockedItem(new.added[0].id, in: folder.id)?.bookmark.title == "Готово")
        #expect(await library.lockedData(new.added[0].id, "jpg", in: folder.id) == Data("shot".utf8))

        library.move([plain], to: folder.id)
        while library.bookmark(plain) != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(library.lockedItem(plain, in: folder.id)?.text == "открытый текст" && library.bookmarks.isEmpty)
        // Обычная с тем же адресом появилась снаружи: при выносе две складываются в одну.
        let twin = library.add(["https://secret-zebra.example/page"], folderID: nil).added[0].id
        library.edit([twin], "") { $0.note = "своя заметка" }
        let other = try #require(library.folders.first { $0.name == "Другая" })
        #expect(await library.takeOut([rich, plain], of: folder.id, to: other.id))
        #expect(library.bookmark(rich) == nil && library.bookmark(twin)?.note == "своя заметка\n\nzebranote" && library.bookmark(twin)?.tags == ["zebratag"])
        #expect(library.bookmark(twin)?.screenshot != nil && library.bookmark(plain)?.folderIDs == [other.id] && library.pageText(plain) == "открытый текст")
        await settle(library)

        // Закрытая папка ничего не принимает и ничего не теряет.
        library.closeFolders()
        library.move([plain], to: folder.id)
        library.addFolder(folder.id, to: [plain])
        #expect(library.add(["https://late.example"], folderID: folder.id).added.isEmpty && library.bookmark(plain)?.folderIDs == [other.id] && library.existing("https://late.example") == nil)
        let again = try Library(store: Store(directory: library.store.directory))
        #expect(await again.open(folder.id, password: Self.password) == .opened)
        #expect(again.openFolders[folder.id]?.items.map(\.bookmark.title) == ["Готово"] && again.bookmarks.count == 2)
    }

    @Test func protectsFromAccidents() async throws {
        let (library, folder, rich, plain) = try make()
        let parent = Folder(name: "Внешняя"); library.save(parent)
        library.moveFolder(folder.id, into: parent.id)
        let inner = Folder(parentID: folder.id, name: "Внутри"); library.save(inner)
        // С вложенной папкой, коротким или русским паролем замок не ставится.
        #expect(!library.canLock(folder.id))
        #expect(await !library.lock(folder.id, password: Self.password))
        library.deleteFolder(inner.id)
        for bad in ["12345", "пароль длинный", ""] { #expect(await !library.lock(folder.id, password: bad)) }
        #expect(library.bookmark(rich) != nil)
        library.move([plain], to: folder.id); library.move([plain], to: nil)
        let old = library.toast
        #expect(await library.lock(folder.id, password: Self.password))
        // Старая отмена не кладёт обычную закладку в закрытую папку.
        old?.undo?()
        #expect(library.bookmark(plain)?.folderIDs == [] && library.toast?.undo == nil)
        // Внешнюю папку вместе с закрытой не удалить, внутрь закрытой ничего не вложить.
        #expect(!library.deleteFolders([parent.id]) && library.errorMessage != nil && !library.deleteFolders([folder.id]))
        library.moveFolder(parent.id, into: folder.id)
        let late = Folder(parentID: folder.id, name: "Поздняя"); library.save(late)
        #expect(library.folder(late.id)?.parentID == nil && library.folder(parent.id)?.parentID == nil && library.folder(folder.id)?.parentID == parent.id)
        #expect(!library.nest(late.id, into: folder.id))
        // Предложение модели, сделанное до замка.
        library.update([plain]) { $0.suggestion = Suggestion(folderID: folder.id) }
        library.accept([plain])
        #expect(library.bookmark(plain)?.folderIDs == [])
        // Название и цвет меняются, замок остаётся.
        var f = try #require(library.folder(folder.id)); f.name = "Новое имя"; f.isLocked = false
        library.save(f)
        #expect(library.folder(folder.id)?.isLocked == true)
        await settle(library)
        #expect(try Library(store: Store(directory: library.store.directory)).folder(folder.id)?.name == "Новое имя")
    }

    /// Скрытая папка из прежних версий: пароль заменяет Touch ID, а не добавляется к нему.
    @Test func passwordReplacesHiding() async throws {
        let (library, folder, rich, _) = try make()
        var hidden = folder; hidden.isHidden = true
        library.save(hidden)
        #expect(library.hasHidden && library.folder(folder.id) == nil)
        library.setUnlocked(true)
        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        library.setUnlocked(false); library.closeFolders()
        #expect(!library.hasHidden && library.folder(folder.id)?.isLocked == true && library.isSecret(folder: folder.id) && library.bookmark(rich) == nil)
        let again = try Library(store: Store(directory: library.store.directory))
        #expect(!again.hasHidden && again.folder(folder.id)?.isHidden == false)
        #expect(await again.open(folder.id, password: Self.password) == .opened)
        #expect(again.lockedItem(rich, in: folder.id)?.bookmark.note == "zebranote")
    }

    @Test func survivesRestoringBackup() async throws {
        let (library, folder, rich, plain) = try make()
        let parent = Folder(name: "Внешняя"); library.save(parent)
        try await library.store.backUpToday()
        let old = try #require(library.store.listBackups().first)
        let later = Folder(name: "Позже"); library.save(later)
        library.moveFolder(folder.id, into: later.id)
        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        // В копии папка ещё обычная, а внешней папки нет вовсе. Закрытая остаётся закрытой и ничего не теряет.
        library.restore(old)
        #expect(library.folder(later.id) == nil && library.folder(folder.id)?.isLocked == true && library.folder(folder.id)?.parentID == nil && library.bookmarks.map(\.id) == [plain])
        #expect(!library.isOpen(folder.id))
        #expect(await library.open(folder.id, password: Self.password) == .opened)
        #expect(library.lockedItem(rich, in: folder.id)?.bookmark.note == "zebranote")

        // Обратный случай: в копии папка закрыта, а сейчас пароль снят.
        let sealed = library.store.backups.appending(path: "library-sealed.sqlite")
        try Store.vacuum(from: library.store.directory.appending(path: "library.sqlite").path(percentEncoded: false), to: sealed)
        #expect(await library.removeLock(folder.id))
        #expect(library.bookmark(rich) != nil)
        library.restore(try #require(library.store.listBackups().first { $0.url.lastPathComponent == "library-sealed.sqlite" }))
        #expect(library.bookmark(rich) == nil && library.folder(folder.id)?.isLocked == true)
        #expect(await library.open(folder.id, password: Self.password) == .opened)
        #expect(library.lockedItem(rich, in: folder.id)?.bookmark.tags == ["zebratag"])
    }

    // MARK: Память об обмене с браузерами

    private static let secretKey = "//secret-zebra.example/page"

    /// Записывает память об обмене так, как она лежала бы после обмена с Chrome и Safari: адрес, названия и папки.
    private func share(_ library: Library, ids: [String]? = ["17"]) throws {
        let secret = BrowserMerge.State(paths: [["Личное"], ["Другая"]], local: "Тайный zebraword", remote: "Тайный zebraword", ids: ids)
        let open = BrowserMerge.State(paths: [], local: "Обычная", remote: "Обычная", ids: ["18"])
        for source in ["chrome-a", "chrome-b", "safari"] { try library.store.setLinks([Self.secretKey: secret, "//open.example/x": open], for: source) }
    }

    private func remembered(_ library: Library) throws -> [[String]] {
        try ["chrome-a", "chrome-b", "safari"].map { try library.store.links($0, as: BrowserMerge.State.self).keys.sorted() }
    }
    private static let onlyOpen = Array(repeating: ["//open.example/x"], count: 3)

    /// База прежней версии: папку уже закрыли, а память об обмене осталась и в базе, и в копиях.
    private func makeOld(_ ids: [String]? = ["17"]) async throws -> (directory: URL, folder: Folder) {
        let (library, folder, _, _) = try make()
        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        try share(library, ids: ids)
        let directory = library.store.directory, file = directory.appending(path: "library.sqlite").path(percentEncoded: false)
        try SQLite(path: file).exec("DROP TABLE IF EXISTS browser_marks; DELETE FROM scrubs; PRAGMA user_version = 5;")
        try Store.vacuum(from: file, to: library.store.backups.appending(path: "library-old.sqlite"))
        return (directory, folder)
    }

    @Test(arguments: [["17"], nil] as [[String]?]) func forgetsWhatBrowsersRemember(ids: [String]?) async throws {
        let (library, folder, _, _) = try make()
        try share(library, ids: ids)
        try await library.store.backUpToday()
        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        #expect(traces(library) == [])
        // Про обычные закладки обмен помнит по-прежнему.
        #expect(try remembered(library) == Self.onlyOpen)
    }

    @Test func forgetsWhatWasPutAwayLater() async throws {
        let (library, folder, rich, _) = try make()
        library.move([rich], to: nil)
        #expect(await library.lock(folder.id, password: Self.password))
        await settle(library)
        try share(library)
        try await library.store.backUpToday()
        library.move([rich], to: folder.id)
        while library.bookmark(rich) != nil { try await Task.sleep(for: .milliseconds(5)) }
        await settle(library)
        #expect(traces(library) == [])
        #expect(try remembered(library) == Self.onlyOpen)

        // Закладку удалили, а потом тот же адрес сохранили сразу в папку с паролем.
        library.deleteLocked(rich, in: folder.id)
        try share(library)
        #expect(library.add(["https://secret-zebra.example/page"], folderID: folder.id).added.count == 1)
        await settle(library)
        #expect(traces(library) == [])
        #expect(try remembered(library) == Self.onlyOpen)
    }

    /// Папку закрыла прежняя версия. Следы уходят сразу после обновления, хотя адресов Mewshelf ещё не знает.
    @Test(arguments: [["17"], nil] as [[String]?]) func cleansOlderLibrary(ids: [String]?) async throws {
        let (directory, folder) = try await makeOld(ids)
        let library = try Library(store: Store(directory: directory))
        #expect(!library.isOpen(folder.id))
        await settle(library)
        #expect(traces(library) == [])
        #expect(try remembered(library) == Self.onlyOpen)
        #expect(await library.open(folder.id, password: Self.password) == .opened)
        #expect(library.openFolders[folder.id]?.items.count == 1)
    }

    /// Адрес из закрытой папки сохранили ещё и снаружи, а потом удалили: память о нём уходит, когда папку открывают.
    @Test func forgetsTheTwinWhenOpened() async throws {
        let (library, folder, _, _) = try make()
        #expect(await library.lock(folder.id, password: Self.password))
        library.closeFolders()
        let twin = library.add(["https://secret-zebra.example/page"], folderID: nil).added[0].id
        try share(library)
        #expect(await library.open(folder.id, password: Self.password) == .opened)
        #expect(try remembered(library).allSatisfy { $0.count == 2 }, "пока такая закладка есть снаружи, это память о ней")
        library.closeFolders()
        library.delete([twin])
        #expect(await library.open(folder.id, password: Self.password) == .opened)
        library.dismissToast()
        await settle(library)
        #expect(try remembered(library) == Self.onlyOpen)
        #expect(traces(library) == [])
    }

    /// X отдаёт сохранённые посты снова и снова, и закрытый пост не должен вернуться открытым, как бы ни выглядел его адрес.
    @Test func neverReturnsLockedPosts() async throws {
        Self.quick()
        let library = try FeatureTests.make(), folder = Folder(name: "Личное")
        library.save(folder)
        library.add(["https://x.com/zebra/status/51"], title: "zebrapost", folderID: folder.id)
        func post(_ author: String, _ id: Int) -> BookmarkFile.Item { .init(url: "https://x.com/\(author)/status/\(id)", title: "Пост", path: [], tags: [], summary: "", createdAt: .now) }
        let page = [post("i", 51), post("zebra2", 52), post("bob", 53)]
        func fresh(_ library: Library) throws -> [String] { try XImport.fresh(page, library).map(\.url) }
        #expect(await library.lock(folder.id, password: Self.password))
        #expect(try fresh(library) == [page[1].url, page[2].url], "папка открыта")
        // Пост, который сохранили сразу в закрытую папку, тоже помним.
        library.add([page[1].url], folderID: folder.id)
        for _ in 0..<200 where library.lockedItems(in: folder.id, query: "").count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(library.lockedItems(in: folder.id, query: "").count == 2)
        library.closeFolders()
        #expect(try fresh(library) == [page[2].url], "папка закрыта")
        await settle(library)
        let again = try Library(store: Store(directory: library.store.directory))
        #expect(try fresh(again) == [page[2].url], "после перезапуска")
        #expect(traces(library) == [], "адресов в файлах нет")
        // Сколько ни открывай папку, метка у поста одна.
        #expect(await again.open(folder.id, password: Self.password) == .opened)
        again.closeFolders()
        #expect(try again.store.marks("x").count == 2)
        for n in 1...5 { _ = await again.open(folder.id, password: "wrong \(n)") }
        #expect(again.folder(folder.id) == nil)
        #expect(try fresh(again) == [page[2].url], "папка удалилась после пяти ошибок")
    }

    @Test func returnsPostsThatAreOpenAgain() async throws {
        Self.quick()
        let library = try FeatureTests.make(), folder = Folder(name: "Личное")
        library.save(folder)
        library.add(["https://x.com/bob/status/61"], folderID: folder.id)
        #expect(await library.lock(folder.id, password: Self.password))
        #expect(try library.store.marks("x").count == 1)
        #expect(await library.removeLock(folder.id))
        #expect(try library.existing("https://x.com/bob/status/61") != nil && library.store.marks("x").isEmpty)
    }

    /// Пять ошибок в папке, которую закрыла прежняя версия: её адресов новая не узнает уже никогда.
    @Test func forgetsAfterFiveMistakes() async throws {
        let (directory, folder) = try await makeOld()
        let library = try Library(store: Store(directory: directory))
        for n in 1...4 { #expect(await library.open(folder.id, password: "wrong \(n)") == .wrong(left: 5 - n)) }
        #expect(await library.open(folder.id, password: "wrong 5") == .deleted)
        await settle(library)
        #expect(traces(library) == [])
        #expect(try remembered(library) == Self.onlyOpen)
    }

    /// Папка, закрытая прежней версией, где каких-то полей ещё не было, открывается без потерь.
    @Test func readsOlderItems() throws {
        let item = try JSONDecoder().decode(LockedItem.self, from: Data(#"{"id":"1","url":"https://a.com/","title":"A","future":5}"#.utf8))
        #expect(item.bookmark.title == "A" && item.bookmark.tags.isEmpty && item.text.isEmpty && item.bookmark.screenshot == nil)
        let key = SymmetricKey(size: .bits256), closed = try Seal.close(Data("x".utf8), key, "a")
        #expect(throws: (any Error).self) { try Seal.open(closed, key, "b") }
        #expect(throws: (any Error).self) { try Seal.open(closed, SymmetricKey(size: .bits256), "a") }
    }
}
