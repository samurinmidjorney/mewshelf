import Foundation
import Testing

/// Игрушечный Chrome: выполняет команды Mewshelf так же, как расширение.
private struct FakeChrome {
    var items: [BrowserMerge.Remote] = []
    var next = 1
    mutating func add(_ url: String, _ title: String, _ path: [String] = [], root: String = "bar") {
        items.append(.init(id: "\(next)", url: url, title: title, path: path, root: root))
        next += 1
    }
    mutating func run(_ commands: [BrowserMerge.Command]) {
        for c in commands {
            switch c.op {
            case "create": add(c.url!, c.title!, c.path ?? [], root: c.path?.isEmpty == false ? "bar" : "other")
            case "rename": for i in items.indices where items[i].path.starts(with: c.path!) { items[i].path[c.path!.count - 1] = c.title! }
            case "remove": items.removeAll { $0.id == c.id }
            case "title": for i in items.indices where items[i].id == c.id { items[i].title = c.title! }
            default: for i in items.indices where items[i].id == c.id { items[i].path = c.path ?? []; items[i].root = "other" }
            }
        }
    }
}

struct SyncTests {
    private func setUp() throws -> (Library, ChromeSync) {
        let library = try FeatureTests.make(), sync = ChromeSync(library: library)
        sync.isOn = true
        return (library, sync)
    }

    /// Обмен до тех пор, пока обе стороны не успокоятся. Возвращает число кругов.
    @discardableResult
    private func exchange(_ chrome: inout FakeChrome, _ sync: ChromeSync, _ client: String = "a") -> Int {
        for round in 1...5 {
            let answer = sync.handle(.init(client: client, dirty: nil, items: chrome.items, can: ["rename"]))
            if answer.commands.isEmpty { return round }
            chrome.run(answer.commands)
        }
        return 99
    }

    private func shape(_ chrome: FakeChrome) -> [String] { chrome.items.map { "\($0.path.joined(separator: "/"))|\($0.title)|\($0.url)" }.sorted() }

    @Test func keepsBothSidesEqual() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        chrome.add("https://a.com/", "A", ["Дизайн"])
        chrome.add("https://a.com/", "A", ["Ещё"])
        chrome.add("https://b.com/", "B")
        library.save(Folder(name: "дизайн", icon: "palette", color: .pink))
        library.add(["https://c.com"], title: "C", folderID: library.folders[0].id)
        library.add(["http://www.b.com"], title: "Моё B", folderID: nil)
        #expect(sync.handle(.init(client: "a", dirty: false, items: nil)).want)
        #expect(exchange(&chrome, sync) <= 3)
        #expect(!sync.handle(.init(client: "a", dirty: false, items: nil)).want, "без изменений список не нужен")
        let a = try #require(library.existing("https://a.com"))
        #expect(Set(a.folderIDs.map(library.path)) == ["дизайн", "Ещё"] && library.bookmarks.count == 3)
        #expect(chrome.items.contains { $0.url == "https://c.com/" && $0.path == ["дизайн"] })

        // Удаление, перенос и название в каждую сторону.
        chrome.items.removeAll { $0.url == "https://b.com/" }
        for i in chrome.items.indices where chrome.items[i].url == "https://c.com/" { chrome.items[i].title = "Новое C" }
        exchange(&chrome, sync)
        #expect(library.existing("https://b.com") == nil && library.existing("https://c.com")?.title == "Новое C")
        let c = try #require(library.existing("https://c.com"))
        library.move([c.id], to: nil)
        library.update([a.id]) { $0.title = "Моё A" }
        exchange(&chrome, sync)
        #expect(shape(chrome) == ["|Новое C|https://c.com/", "Ещё|Моё A|https://a.com/", "дизайн|Моё A|https://a.com/"] || shape(chrome) == ["|Новое C|https://c.com/", "Дизайн|Моё A|https://a.com/", "Ещё|Моё A|https://a.com/"])
        library.delete([a.id])
        exchange(&chrome, sync)
        #expect(chrome.items.map(\.url) == ["https://c.com/"])
    }

    @Test func survivesInterruption() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        library.add(["https://a.com", "https://b.com"], folderID: nil)
        // Расширение получило команды, но Chrome закрыли раньше, чем оно их выполнило.
        #expect(sync.handle(.init(client: "a", items: chrome.items)).commands.count == 2)
        exchange(&chrome, sync)
        #expect(chrome.items.count == 2 && library.bookmarks.count == 2)
        let id = library.bookmarks[0].id
        library.delete([id])
        _ = sync.handle(.init(client: "a", items: chrome.items))
        exchange(&chrome, sync)
        #expect(chrome.items.count == 1 && library.bookmarks.count == 1, "удалённое не вернулось")
    }

    @Test func renamesFolderKeepingItsLook() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        chrome.add("https://a.com/", "A", ["Старое", "Внутри"])
        chrome.add("https://b.com/", "B", ["Старое"])
        exchange(&chrome, sync)
        var folder = try #require(library.folders.first { $0.name == "Старое" })
        folder.color = .blue
        library.save(folder)
        for i in chrome.items.indices { chrome.items[i].path[0] = "Новое" }
        exchange(&chrome, sync)
        #expect(library.folders.count == 2 && library.folder(folder.id)?.name == "Новое" && library.folder(folder.id)?.color == .blue)
        #expect(chrome.items.count == 2)
    }

    @Test func asksBeforeMassDeletion() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        for n in 0..<30 { chrome.add("https://a.com/\(n)", "\(n)") }
        exchange(&chrome, sync)
        #expect(library.bookmarks.count == 30)
        let all = chrome
        chrome.items = []
        exchange(&chrome, sync)
        #expect(library.bookmarks.count == 30 && sync.question?.isInChrome == true && sync.question?.keys.count == 30)
        sync.resolve(delete: false)
        exchange(&chrome, sync)
        #expect(chrome.items.count == 30 && library.bookmarks.count == 30, "пропавшее вернулось в Chrome")
        chrome = all
        chrome.items = []
        exchange(&chrome, sync)
        sync.resolve(delete: true)
        exchange(&chrome, sync)
        #expect(library.bookmarks.isEmpty && chrome.items.isEmpty)
    }

    @Test func neverSharesHiddenFolders() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        library.setUnlocked(true)
        let secret = Folder(name: "Личное", isHidden: true)
        library.save(secret)
        library.add(["https://secret.com"], folderID: secret.id)
        library.add(["https://open.com"], folderID: nil)
        exchange(&chrome, sync)
        #expect(chrome.items.map(\.url) == ["https://open.com/"])
        // То же, когда закладка есть и в Chrome: Mewshelf её не выдаёт и не удаляет.
        chrome.add("https://secret.com/", "S")
        exchange(&chrome, sync)
        #expect(chrome.items.count == 2 && library.bookmarks.count == 2)
    }

    @Test func readsSafari() throws {
        let list = "WebBookmarkTypeList", leaf = "WebBookmarkTypeLeaf"
        func page(_ url: String, _ title: String) -> [String: Any] { ["WebBookmarkType": leaf, "URLString": url, "WebBookmarkUUID": url, "URIDictionary": ["title": title]] }
        let root: [String: Any] = ["WebBookmarkType": list, "Children": [
            ["WebBookmarkType": "WebBookmarkTypeProxy", "Title": "History"],
            ["WebBookmarkType": list, "Title": "BookmarksBar", "Children": [page("https://a.com/", "A"), ["WebBookmarkType": list, "Title": "Дизайн", "Children": [page("https://b.com/", "B")]] as [String: Any]]],
            ["WebBookmarkType": list, "Title": "com.apple.ReadingList", "Children": [page("https://c.com/", "C").merging(["ReadingList": ["DateAdded": Date(timeIntervalSince1970: 1000)]]) { $1 }]],
        ] as [[String: Any]]]
        let items = try SafariBookmarks.parse(PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0), readingList: "позже")
        #expect(items.map(\.url) == ["https://a.com/", "https://b.com/", "https://c.com/"] && items.map(\.path) == [[], ["Дизайн"], []])
        #expect(items[2].tags == ["позже"] && items[2].added == 1_000_000)
        // В одну сторону: удалённое в Mewshelf не возвращается, пока лежит в Safari.
        let plan = BrowserMerge.plan(remote: items, local: [], states: [:], mirrors: false)
        #expect(plan.added.count == 3 && plan.commands.isEmpty)
        #expect(BrowserMerge.plan(remote: items, local: [], states: plan.states, mirrors: false).isEmpty)
    }

    /// Chrome записывает апостроф и точки в пути по-своему. Закладка не должна размножаться.
    @Test func settlesOnBrowserSpelling() throws {
        #expect(URLTools.key("https://a.com/?q=Joe's") == URLTools.key("https://a.com/?q=Joe%27s"))
        #expect(URLTools.normalize("https://a.com/x/./y/../z/") == "https://a.com/x/z/" && URLTools.normalize("https://a.com/x/..") == "https://a.com/")
        #expect(URLTools.normalize("https://a.com/.well-known/x") == "https://a.com/.well-known/x")
        #expect(URLTools.key("https://яндекс.рф/карта") == URLTools.key("https://xn--d1acpjx3f.xn--p1ai/%D0%BA%D0%B0%D1%80%D1%82%D0%B0"))
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        library.add(["https://maps.com/?q=Joe's"], title: "Две\nстроки", folderID: nil)
        exchange(&chrome, sync)
        #expect(chrome.items.count == 1 && chrome.items[0].title == "Две строки" && library.bookmarks.count == 1)

        // Даже если адрес так и не совпал, Mewshelf просит создать закладку только несколько раз.
        library.add(["https://b.com/"], folderID: nil)
        let old = chrome.items
        var asked = 0
        for _ in 0..<10 { asked += sync.handle(.init(client: "a", items: old, can: ["rename"])).commands.count }
        #expect(asked == 3)
    }

    @Test func renamesFolderInPlace() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        chrome.add("https://a.com/", "A", ["Работа", "Внутри"])
        chrome.add("https://b.com/", "B", ["Работа"])
        chrome.add("https://c.com/", "C", ["Работа"])
        exchange(&chrome, sync)
        var folder = try #require(library.folders.first { $0.name == "Работа" })
        folder.name = "Проекты"
        library.save(folder)
        let c = try #require(library.existing("https://c.com"))
        library.delete([c.id])
        // Ответ потерялся: в следующий раз Mewshelf попросит то же самое, а не вернёт старое имя.
        let lost = sync.handle(.init(client: "a", items: chrome.items, can: ["rename"])).commands
        #expect(lost.contains(.init(op: "rename", title: "Проекты", path: ["Работа"])) && !lost.contains { ["move", "create"].contains($0.op) })
        exchange(&chrome, sync)
        #expect(chrome.items.map(\.path) == [["Проекты", "Внутри"], ["Проекты"]] && chrome.items.allSatisfy { $0.root == "bar" })
        #expect(library.folder(folder.id)?.name == "Проекты" && library.bookmarks.count == 2)
        // Старое расширение команды не знает: закладки переезжают по одной.
        folder.name = "Дела"
        library.save(folder)
        let moves = sync.handle(.init(client: "a", items: chrome.items)).commands
        #expect(moves.count == 2 && moves.allSatisfy { $0.op == "move" })
    }

    /// Две ссылки на разные места одной страницы: в Mewshelf это одна закладка, но в Chrome ни одна не пропадает.
    @Test func keepsNeighboursInChrome() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        chrome.add("https://react.dev/reference#state", "State", ["Docs"])
        chrome.add("https://react.dev/reference#effects", "Effects", ["Docs"])
        chrome.add("https://react.dev/reference#effects", "Effects", ["Ещё"])
        exchange(&chrome, sync)
        #expect(library.bookmarks.count == 1)
        let id = library.bookmarks[0].id, work = Folder(name: "Work")
        library.save(work)
        library.move([id], to: work.id)
        library.update([id]) { $0.title = "React" }
        exchange(&chrome, sync)
        #expect(shape(chrome) == ["Work|Effects|https://react.dev/reference#effects", "Work|React|https://react.dev/reference#state"])
    }

    @Test func followsChangedAddress() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        chrome.add("https://old.com/a", "A", ["Папка"])
        chrome.add("https://b.com/", "B")
        exchange(&chrome, sync)
        let id = try #require(library.existing("https://old.com/a")).id
        library.update([id]) { $0.tags = ["тег"]; $0.note = "заметка" }
        chrome.items[0].url = "https://new.com/a"
        exchange(&chrome, sync)
        let b = try #require(library.bookmark(id))
        #expect(b.url == "https://new.com/a" && b.tags == ["тег"] && b.note == "заметка" && library.bookmarks.count == 2)
        #expect(chrome.items.count == 2)
    }

    /// Раньше Mewshelf отбрасывал всё после решётки. После обновления такие закладки получают полный адрес, а не удаляются.
    @Test func recoversFromOldKeys() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        chrome.add("https://web.telegram.org/a/#-111", "Чат 1")
        chrome.add("https://web.telegram.org/a/#222", "Чат 2")
        chrome.add("https://b.com/", "B")
        library.add(["https://web.telegram.org/a/", "https://b.com"], title: "Чат 1", folderID: nil)
        let id = try #require(library.existing("https://web.telegram.org/a/")).id
        library.update([id]) { $0.note = "важно" }
        try library.store.setLinks(["//web.telegram.org/a": BrowserMerge.State(paths: [], local: "Чат 1", remote: "Чат 1"), "//b.com": .init(paths: [], local: "Чат 1", remote: "B")], for: "chrome-a")
        exchange(&chrome, sync)
        #expect(Set(library.bookmarks.map(\.url)) == ["https://web.telegram.org/a/#-111", "https://web.telegram.org/a/#222", "https://b.com/"])
        #expect(library.bookmark(id)?.note == "важно" && chrome.items.count == 3)
    }

    @Test func newerEditBeatsDeletion() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        for name in ["a", "b", "c", "d"] { chrome.add("https://\(name).com/", name) }
        exchange(&chrome, sync)
        // В Chrome удалили a и b, но a успели переименовать в Mewshelf. В Mewshelf удалили c и d, но c переименовали в Chrome.
        library.update([library.existing("https://a.com")!.id]) { $0.title = "Важное" }
        library.delete(Set(["https://c.com", "https://d.com"].map { library.existing($0)!.id }))
        chrome.items.removeAll { ["https://a.com/", "https://b.com/"].contains($0.url) }
        for i in chrome.items.indices where chrome.items[i].url == "https://c.com/" { chrome.items[i].title = "Тоже важное" }
        exchange(&chrome, sync)
        #expect(shape(chrome) == ["|Важное|https://a.com/", "|Тоже важное|https://c.com/"])
        #expect(Set(library.bookmarks.map(\.title)) == ["Важное", "Тоже важное"])
    }

    @Test(arguments: [true, false]) func answersToBothQuestionsAreRemembered(delete: Bool) throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        for n in 0..<50 { chrome.add("https://a.com/\(n)", "\(n)") }
        exchange(&chrome, sync)
        library.delete(Set((0..<15).map { library.existing("https://a.com/\($0)")!.id }))
        chrome.items.removeAll { (15..<30).map { "https://a.com/\($0)" }.contains($0.url) }
        var asked = 0
        for _ in 0..<6 { exchange(&chrome, sync); if sync.question != nil { asked += 1; sync.resolve(delete: delete) } }
        #expect(asked == 2 && sync.question == nil)
        #expect(chrome.items.count == (delete ? 20 : 50) && library.bookmarks.count == (delete ? 20 : 50))
    }

    @Test func asksBeforeEmptyingSmallLibrary() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        for n in 0..<8 { chrome.add("https://a.com/\(n)", "\(n)") }
        exchange(&chrome, sync)
        chrome.items = []
        exchange(&chrome, sync)
        #expect(sync.question?.keys.count == 8 && library.bookmarks.count == 8)
    }

    @Test func neverFillsHiddenFolderFromOutside() throws {
        let (library, sync) = try setUp()
        var chrome = FakeChrome()
        library.setUnlocked(true)
        let secret = Folder(name: "Личное", isHidden: true)
        library.save(secret)
        chrome.add("https://a.com/", "A", ["Личное"])
        exchange(&chrome, sync)
        exchange(&chrome, sync)
        #expect(chrome.items.count == 1 && library.existing("https://a.com").map(library.isSecret) == false)
    }

    // MARK: Папки с паролем

    private static let password = "tulip river 42"

    /// Папка с закладками, которые уже общие с Chrome, и две обычные рядом.
    private func shared(_ count: Int) throws -> (library: Library, sync: ChromeSync, folder: Folder, chrome: FakeChrome) {
        FolderLock.rounds = 50
        let (library, sync) = try setUp(), folder = Folder(name: "Личное")
        library.save(folder)
        library.add((0..<count).map { "https://zebra.com/\($0)" }, folderID: folder.id)
        library.add(["https://a.com", "https://b.com"], folderID: nil)
        var chrome = FakeChrome()
        exchange(&chrome, sync)
        #expect(chrome.items.count == count + 2)
        return (library, sync, folder, chrome)
    }

    /// Обмен, в котором человек на любой вопрос отвечает «Вернуть».
    private func exchangeReturning(_ chrome: inout FakeChrome, _ sync: ChromeSync, _ client: String = "a") {
        for _ in 0..<3 { exchange(&chrome, sync, client); if sync.question != nil { sync.resolve(delete: false) } }
    }

    private func hasTraces(_ library: Library) -> Bool {
        let files = FileManager.default.enumerator(at: library.store.directory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.contains { ((try? Data(contentsOf: $0)) ?? Data()).range(of: Data("zebra".utf8)) != nil }
    }

    private static let open = ["https://a.com/", "https://b.com/"]

    @Test(arguments: [3, 30]) func neverReturnsLockedFromChrome(count: Int) async throws {
        var (library, sync, folder, chrome) = try shared(count)
        #expect(await library.lock(folder.id, password: Self.password))
        library.closeFolders()
        // Закрытое не пропало, спрашивать не о чем: из Chrome оно уходит, а в Mewshelf открытым не возвращается.
        _ = sync.handle(.init(client: "a", items: chrome.items, can: ["rename"]))
        #expect(sync.question == nil)
        exchangeReturning(&chrome, sync)
        #expect(library.bookmarks.map(\.url).sorted() == Self.open && chrome.items.map(\.url).sorted() == Self.open)
        _ = await library.store.scrub()
        #expect(!hasTraces(library))
        #expect(await library.open(folder.id, password: Self.password) == .opened)
        #expect(library.openFolders[folder.id]?.items.count == count)
        exchange(&chrome, sync)
        #expect(library.bookmarks.count == 2 && chrome.items.count == 2)
    }

    /// Chrome был закрыт, Mewshelf перезапустили, а в Chrome тем временем закладку переименовали и сохранили страницу ещё раз.
    @Test func neverReturnsLockedAfterRestart() async throws {
        var (library, sync, folder, chrome) = try shared(12)
        #expect(await library.lock(folder.id, password: Self.password))
        _ = await library.store.scrub()
        library = try Library(store: Store(directory: library.store.directory))
        sync = ChromeSync(library: library)
        sync.isOn = true
        let changed = try #require(chrome.items.firstIndex { $0.url == "https://zebra.com/1" })
        chrome.items[changed].title = "Новое имя"
        chrome.items[changed].path = ["Другая"]
        chrome.add("https://zebra.com/2/", "Повтор", ["Ещё"])
        // Просьба удалить потерялась: в следующий раз Mewshelf просит то же самое.
        let lost = sync.handle(.init(client: "a", items: chrome.items, can: ["rename"])).commands
        #expect(lost.count == 13 && lost.allSatisfy { $0.op == "remove" })
        exchangeReturning(&chrome, sync)
        #expect(library.bookmarks.map(\.url).sorted() == Self.open && chrome.items.map(\.url).sorted() == Self.open)
        #expect(!hasTraces(library))
    }

    /// Папку закрыла прежняя версия, а Chrome с тех пор не открывали. Удалена закладка или закрыта, уже не узнать: к себе не возвращаем, в Chrome не трогаем.
    @Test func neverReturnsLockedByOlderVersion() async throws {
        var (library, sync, folder, chrome) = try shared(15)
        let links = try library.store.links("chrome-a", as: BrowserMerge.State.self)
        #expect(await library.lock(folder.id, password: Self.password))
        _ = await library.store.scrub()
        try library.store.setLinks(links, for: "chrome-a")
        try SQLite(path: library.store.directory.appending(path: "library.sqlite").path(percentEncoded: false)).exec("DROP TABLE browser_marks; PRAGMA user_version = 5;")
        library = try Library(store: Store(directory: library.store.directory))
        sync = ChromeSync(library: library)
        sync.isOn = true
        _ = sync.handle(.init(client: "a", items: chrome.items, can: ["rename"]))
        #expect(sync.question == nil)
        exchangeReturning(&chrome, sync)
        #expect(library.bookmarks.map(\.url).sorted() == Self.open && chrome.items.count == 17)
        _ = await library.store.scrub()
        #expect(!hasTraces(library))
        // Дальше всё как обычно: удалённое в Mewshelf уходит из Chrome.
        library.delete([try #require(library.existing("https://a.com")).id])
        exchange(&chrome, sync)
        #expect(chrome.items.count == 16)
    }

    /// Два профиля Chrome, и в одном номера закладок ещё не записаны. Метки живут, только пока закладка есть в браузере, и адресов в них нет.
    @Test func forgetsMarksWhenChromeIsClean() async throws {
        var (library, sync, folder, chrome) = try shared(3)
        var second = chrome
        exchange(&second, sync, "b")
        let bare = try library.store.links("chrome-b", as: BrowserMerge.State.self).mapValues { var s = $0; s.ids = nil; return s }
        try library.store.setLinks(bare, for: "chrome-b")
        #expect(await library.lock(folder.id, password: Self.password))
        library.closeFolders()
        let numbers = Set(chrome.items.filter { $0.url.contains("zebra") }.map(\.id))
        #expect(try Set(library.store.marks("chrome-a").keys) == numbers)
        let imprints = try library.store.marks("chrome-b")
        #expect(imprints.count == 3 && !imprints.keys.contains { $0.contains("zebra") || numbers.contains($0) })
        #expect(sync.handle(.init(client: "b", items: second.items, can: ["rename"])).commands.count == 3)
        #expect(try Set(library.store.marks("chrome-b").keys) == numbers, "после первой встречи отпечаток сменился номером")
        exchange(&chrome, sync)
        exchange(&second, sync, "b")
        #expect(chrome.items.count == 2 && second.items.count == 2 && library.bookmarks.count == 2)
        #expect(try library.store.marks("chrome-a").isEmpty && library.store.marks("chrome-b").isEmpty)
    }

    /// Большая библиотека: и отпечатки, и номера сравниваются без заметной задержки.
    @Test func setsAsideQuickly() {
        let items = (0..<5000).map { BrowserMerge.Remote(id: "\($0)", url: "https://zebra.com/\($0)", title: "\($0)", path: [], root: "bar") }
        let marks = Dictionary(uniqueKeysWithValues: (0..<1000).map { (BrowserMerge.marks($0 % 2 == 0 ? ["\($0)"] : [], for: "//zebra.com/\($0)", salt: "s")[0], true) })
        var result = (rest: items, marks: marks, commands: [BrowserMerge.Command]())
        let time = ContinuousClock().measure { result = BrowserMerge.setAside(items, marks: marks, locked: []) { _ in false } }
        #expect(result.rest.count == 4000 && result.commands.count == 1000 && result.marks.count == 1000 && result.marks.keys.allSatisfy { Int($0) != nil })
        #expect(time < .seconds(2), "\(time)")
    }

    /// Обычное удаление при закрытой папке работает как раньше: вопрос есть, и вернуть удалённое можно.
    @Test func stillAsksAboutOrdinaryBookmarks() async throws {
        var (library, sync, folder, chrome) = try shared(12)
        library.add((0..<20).map { "https://c.com/\($0)" }, folderID: nil)
        exchange(&chrome, sync)
        #expect(await library.lock(folder.id, password: Self.password))
        library.closeFolders()
        library.delete(Set(library.bookmarks.filter { $0.host == "c.com" }.map(\.id)))
        exchange(&chrome, sync)
        #expect(sync.question?.isInChrome == false && sync.question?.keys.count == 20)
        sync.resolve(delete: false)
        exchange(&chrome, sync)
        #expect(library.bookmarks.count == 22 && chrome.items.count == 22 && !library.bookmarks.contains { $0.host == "zebra.com" })
    }

    /// Закладку достали из папки с паролем, пока Chrome был закрыт: она снова общая, а не лишняя.
    @Test func sharesAgainWhatWasTakenOut() async throws {
        var (library, sync, folder, chrome) = try shared(3)
        #expect(await library.lock(folder.id, password: Self.password))
        #expect(await library.removeLock(folder.id))
        #expect(sync.handle(.init(client: "a", items: chrome.items, can: ["rename"])).commands.isEmpty)
        #expect(library.bookmarks.count == 5 && chrome.items.count == 5 && sync.question == nil)
        library.delete([try #require(library.existing("https://zebra.com/0")).id])
        exchange(&chrome, sync)
        #expect(library.bookmarks.count == 4 && chrome.items.count == 4)
    }

    /// Страницу из папки с паролем сохранили в самом Chrome. Там её не трогаем, а к себе открытой не берём, даже когда папка закроется.
    @Test func leavesAloneWhatWasSavedInChrome() async throws {
        var (library, sync, folder, chrome) = try shared(1)
        #expect(await library.lock(folder.id, password: Self.password))
        exchange(&chrome, sync)
        library.add(["https://zebra.com/own"], folderID: folder.id)
        chrome.add("https://zebra.com/own", "Своё")
        exchange(&chrome, sync)
        #expect(chrome.items.count == 3 && library.bookmarks.count == 2)
        library.closeFolders()
        library.add(["https://c.com"], folderID: nil)
        exchange(&chrome, sync)
        #expect(chrome.items.contains { $0.url == "https://zebra.com/own" } && library.bookmarks.count == 3)
        _ = await library.store.scrub()
        #expect(!hasTraces(library))
    }

    /// Папка закрыта сейчас, потому что вернулась такой из копии. Её страницы в Chrome остаются, но в Mewshelf открытыми не приходят.
    @Test func keepsLockedAfterRestoringBackup() async throws {
        var (library, sync, folder, chrome) = try shared(3)
        #expect(await library.lock(folder.id, password: Self.password))
        _ = await library.store.scrub()
        let sealed = library.store.backups.appending(path: "library-sealed.sqlite")
        try Store.vacuum(from: library.store.directory.appending(path: "library.sqlite").path(percentEncoded: false), to: sealed)
        #expect(await library.removeLock(folder.id))
        exchange(&chrome, sync)
        library.restore(try #require(library.store.listBackups().first { $0.url.lastPathComponent == "library-sealed.sqlite" }))
        #expect(library.folder(folder.id)?.isLocked == true)
        exchangeReturning(&chrome, sync)
        #expect(library.bookmarks.map(\.url).sorted() == Self.open && chrome.items.count == 5)
    }

    /// Safari менять нельзя, поэтому закладка там остаётся. Mewshelf не берёт её снова и помнит о ней без адреса.
    @Test func neverReturnsLockedFromSafari() async throws {
        FolderLock.rounds = 50
        let library = try FeatureTests.make(), folder = Folder(name: "Личное"), file = FileManager.default.temporaryDirectory.appending(path: "mewshelf-tests/Safari.plist")
        func write(_ urls: [String: String]) throws {
            let pages = urls.map { ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": $1, "WebBookmarkUUID": $0.isEmpty ? nil : $0, "URIDictionary": ["title": "Страница"]].compactMapValues { $0 } as [String: Any] }
            try PropertyListSerialization.data(fromPropertyList: ["WebBookmarkType": "WebBookmarkTypeList", "Children": pages] as [String: Any], format: .binary, options: 0).write(to: file)
        }
        // Вместо настоящих закладок Safari.
        setenv("MEWSHELF_SAFARI_FILE", file.path(percentEncoded: false), 1)
        /// Как при новом запуске: Safari читается заново.
        func check() { let safari = SafariSync(library: library); safari.isOn = true; #expect(safari.access == .open); safari.isOn = false }
        library.save(folder)
        // Одна закладка была и там, и там, другая пришла из Safari, у третьей в Safari нет номера.
        library.add(["https://zebra.com/both", "https://zebra.com/bare"], folderID: folder.id)
        try write(["A-1": "https://zebra.com/both", "A-2": "https://zebra.com/came", "": "https://zebra.com/bare", "A-3": "https://a.com/"])
        check()
        library.move([try #require(library.existing("https://zebra.com/came")).id], to: folder.id)
        #expect(await library.lock(folder.id, password: Self.password))
        library.closeFolders()
        _ = await library.store.scrub()
        #expect(!hasTraces(library))
        try write(["A-1": "https://zebra.com/both", "A-2": "https://zebra.com/came", "": "https://zebra.com/bare", "A-3": "https://a.com/", "A-4": "https://b.com/"])
        check(); check()
        #expect(library.bookmarks.map(\.url).sorted() == Self.open)
        #expect(try library.store.marks("safari").count == 3)
        _ = await library.store.scrub()
        #expect(!hasTraces(library))
        try write(["A-3": "https://a.com/"])
        check()
        #expect(try library.store.marks("safari").isEmpty)
    }

    @Test func knowsTheSamePost() throws {
        for url in ["https://twitter.com/bob/status/5", "https://x.com/i/status/5", "https://www.x.com/bob/status/5?s=46", "https://mobile.twitter.com/bob/statuses/5", "https://x.com/bob/status/5/photo/1"] {
            #expect(URLTools.key(url) == URLTools.key("https://x.com/bob/status/5"), "\(url)")
        }
        #expect(URLTools.key("https://x.com/bob/status/55") != URLTools.key("https://x.com/bob/status/5") && URLTools.key("https://x.com/bob") == "//x.com/bob")
    }
}

/// Разговор с ИИ-агентом: старый порядок с initialize и новый без него.
struct AgentTests {
    private func ask(_ server: AgentServer, _ method: String, _ params: [String: Any] = [:], modern: Bool = false) throws -> [String: Any] {
        var params = params
        if modern { params["_meta"] = ["io.modelcontextprotocol/protocolVersion": AgentServer.modern] }
        let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 7, "method": method, "params": params] as [String: Any])
        let answer = try #require(server.answer(data))
        #expect(!answer.contains(UInt8(ascii: "\n")), "одно сообщение занимает одну строку")
        let json = try #require(try JSONSerialization.jsonObject(with: answer) as? [String: Any])
        #expect(json["id"] as? Int == 7)
        return json
    }

    private func call(_ server: AgentServer, _ tool: String, _ arguments: [String: Any] = [:]) throws -> (text: String, failed: Bool) {
        let result = try #require(try ask(server, "tools/call", ["name": tool, "arguments": arguments])["result"] as? [String: Any])
        return ((result["content"] as? [[String: Any]])?.first?["text"] as? String ?? "", result["isError"] as? Bool ?? false)
    }

    /// Правку агента видно, и её можно отменить. Написанное человеком после неё остаётся.
    @Test func changesOfAgentsCanBeUndone() throws {
        let library = try FeatureTests.make(), server = AgentServer(library: library), old = Folder(name: "Старая")
        server.access = .write
        library.save(old)
        let id = library.add(["https://a.com"], title: "Моё", folderID: old.id).added[0].id
        library.update([id]) { ($0.note, $0.tags) = ("Важная заметка", ["мой"]) }
        library.dismissToast()
        let before = try #require(library.bookmark(id))
        let all: [String: Any] = ["id": id, "note": "Стёрто", "title": "Чужое", "folder": "Новая", "add_tags": ["чужой"], "remove_tags": ["мой"], "read": true]
        #expect(try !call(server, "update_bookmark", all).failed)
        #expect(library.bookmark(id)?.note == "Стёрто" && library.toast?.undo != nil)
        library.toast?.undo?()
        #expect(library.bookmark(id) == before)
        library.dismissToast()
        #expect(try !call(server, "add_bookmark", ["url": "https://a.com", "note": "Снова стёрто"]).failed)
        #expect(library.bookmark(id)?.note == "Снова стёрто")
        library.update([id]) { $0.note = "Пишу сам" }
        library.toast?.undo?()
        #expect(library.bookmark(id)?.note == "Пишу сам")
        library.dismissToast()
        #expect(try !call(server, "update_bookmark", ["id": id]).failed && library.toast == nil, "ничего не изменилось, значит и говорить не о чем")
    }

    @Test func talksToAgents() throws {
        let library = try FeatureTests.make(), server = AgentServer(library: library)
        server.access = .off
        #expect(try ask(server, "initialize", ["protocolVersion": "2025-06-18"])["error"] != nil, "выключенный доступ закрыт")
        server.access = .read
        let hello = try ask(server, "initialize", ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "test"]])["result"] as? [String: Any]
        #expect(hello?["protocolVersion"] as? String == "2025-06-18")
        #expect(server.answer(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)) == nil)
        let found = try ask(server, "server/discover", modern: true)["result"] as? [String: Any]
        #expect(found?["resultType"] as? String == "complete" && found?["supportedVersions"] as? [String] == [AgentServer.modern])
        let error = try ask(server, "tools/list", ["_meta": ["io.modelcontextprotocol/protocolVersion": "2030-01-01"]])["error"] as? [String: Any]
        #expect(error?["code"] as? Int == -32022)
        let tools = (try ask(server, "tools/list", modern: true)["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        #expect(tools?.compactMap { $0["name"] as? String } == ["search_bookmarks", "get_bookmark", "list_folders", "list_tags"])
        #expect(try ask(server, "tools/call", ["name": "add_bookmark", "arguments": ["url": "https://a.com"]])["error"] != nil, "при чтении добавлять нельзя")
        #expect(try ask(server, "nope")["error"] != nil)
        let mode = try FileManager.default.attributesOfItem(atPath: AgentServer.tokenFile(library.store.directory).path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func letsAgentsWork() throws {
        let library = try FeatureTests.make(), server = AgentServer(library: library)
        server.access = .write
        library.setUnlocked(true)
        let secret = Folder(name: "Личное", isHidden: true)
        library.save(secret)
        let hidden = library.add(["https://secret.com"], folderID: secret.id, tag: "тайна").added[0].id
        #expect(try !call(server, "add_bookmark", ["url": "a.com/page", "title": "Страница", "folder": "Дизайн / Иконки", "tags": ["SVG"], "note": "мысль"]).failed)
        let b = try #require(library.existing("https://a.com/page"))
        #expect(b.tags == ["svg"] && b.note == "мысль" && b.folderIDs.map(library.path) == ["Дизайн / Иконки"] && b.titleLocked)
        library.setPageText("полный текст страницы про векторы", for: b.id)
        #expect(try call(server, "search_bookmarks", ["query": "векторы"]).text.contains("a.com/page"))
        #expect(try call(server, "search_bookmarks", ["folder": "дизайн", "tag": "svg", "unread_only": true]).text.contains("a.com/page"))
        #expect(try call(server, "get_bookmark", ["url": "https://a.com/page"]).text.contains("полный текст"))
        #expect(try !call(server, "update_bookmark", ["id": b.id, "add_tags": ["ui"], "remove_tags": ["svg"], "read": true, "remind_at": "2030-01-02T03:04:05Z", "highlight": "векторы"]).failed)
        let after = try #require(library.bookmark(b.id))
        #expect(after.tags == ["ui"] && after.readAt != nil && after.remindAt != nil && after.highlights.count == 1 && after.note == "мысль")
        #expect(try call(server, "update_bookmark", ["id": b.id, "remind_at": "завтра"]).failed)
        _ = try call(server, "update_bookmark", ["id": b.id, "remind_at": ""])
        #expect(library.bookmark(b.id)?.remindAt == nil)
        // Скрытое не видно, даже когда человек его открыл.
        for (tool, arguments) in [("search_bookmarks", [:]), ("list_folders", [:]), ("list_tags", [:]), ("search_bookmarks", ["query": "secret"])] as [(String, [String: Any])] {
            let text = try call(server, tool, arguments).text
            #expect(!text.contains("secret.com") && !text.contains("Личное") && !text.contains("тайна"), "\(tool)")
        }
        #expect(try call(server, "get_bookmark", ["id": hidden]).failed && call(server, "update_bookmark", ["id": hidden, "read": true]).failed)
        #expect(try call(server, "add_bookmark", ["url": "javascript:alert(1)"]).failed)
    }

    @Test func findsFoldersWithSlashInTheName() throws {
        let library = try FeatureTests.make(), server = AgentServer(library: library), folder = Folder(name: "UI/UX")
        server.access = .write
        library.save(folder)
        let id = library.add(["https://a.com"], folderID: nil).added[0].id
        #expect(try !call(server, "update_bookmark", ["id": id, "folder": "UI/UX"]).failed)
        #expect(library.bookmark(id)?.folderIDs == [folder.id] && library.folders.count == 1)
        #expect(try call(server, "search_bookmarks", ["folder": "ui/ux"]).text.contains("a.com"))
    }

    @Test func savesSmartFolders() throws {
        let library = try FeatureTests.make(), server = AgentServer(library: library)
        library.add(["https://a.com", "https://b.com"], folderID: nil, tag: "svg")
        library.add(["https://c.com"], folderID: nil, tag: "ui")
        let b = try #require(library.existing("https://b.com"))
        library.update([b.id]) { $0.readAt = .now }
        let secret = Folder(name: "Личное", isHidden: true)
        library.setUnlocked(true)
        library.save(secret)
        let unread: [String: Any] = ["path": "Дизайн / Прочесть", "color": "pink", "conditions": [["field": "tag", "value": "#SVG"], ["field": "read", "not": true]]]
        server.access = .read
        #expect(try ask(server, "tools/call", ["name": "save_smart_folder", "arguments": unread])["error"] != nil, "при чтении создавать нельзя")
        server.access = .write
        let made = try call(server, "save_smart_folder", unread)
        #expect(!made.failed && made.text.contains("\"created\"") && made.text.contains("https://a.com") && !made.text.contains("https://b.com"))
        let smart = try #require(library.folders.first { $0.isSmart })
        #expect(library.path(smart.id) == "Дизайн / Прочесть" && smart.color == .pink && smart.icon == "folder-search" && library.count(in: smart) == 1)
        // Тот же путь меняет условия, а не создаёт вторую папку.
        #expect(try call(server, "save_smart_folder", ["path": "дизайн/прочесть", "match": "any", "conditions": [["field": "tag", "value": "ui"], ["field": "read"]]]).text.contains("\"updated\""))
        let changed = try #require(library.folder(smart.id))
        #expect(library.folders.filter(\.isSmart).count == 1 && library.count(in: changed) == 2 && changed.color == .pink)
        #expect(try call(server, "list_folders").text.contains("\"any\""))
        #expect(try call(server, "search_bookmarks", ["folder": "Дизайн / Прочесть"]).text.contains("\"total\" : 2"))
        for wrong in [["path": "Дизайн", "conditions": [["field": "read"]]], ["path": "X", "conditions": []], ["path": "X", "conditions": [["field": "nope"]]], ["path": "X", "conditions": [["field": "tag"]]],
                      ["path": "X", "conditions": [["field": "folder", "value": "Личное"]]], ["path": "Личное / Y / X", "conditions": [["field": "read"]]], ["path": "Новая / X", "color": "neon", "conditions": [["field": "read"]]]] as [[String: Any]] {
            #expect(try call(server, "save_smart_folder", wrong).failed, "\(wrong)")
        }
        #expect(library.folders.count == 3, "ошибки ничего не создают")
    }

    /// Папку расширения обновляем целиком: старые лишние файлы не остаются, а повторная установка не мешает.
    @Test func installsTheExtension() throws {
        let files = FileManager.default, root = files.temporaryDirectory.appending(path: "mewshelf-tests/\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let source = root.appending(path: "source"), folder = root.appending(path: "Mewshelf/Mewshelf for Chrome")
        try files.createDirectory(at: source, withIntermediateDirectories: true)
        try Data(#"{"version":"1.0"}"#.utf8).write(to: source.appending(path: "manifest.json"))
        try Data().write(to: source.appending(path: "old.js"))
        try ChromeExtension.install(from: source, to: folder)
        #expect(ChromeExtension.version(at: folder) == "1.0")
        try Data(#"{"version":"1.1"}"#.utf8).write(to: source.appending(path: "manifest.json"))
        try files.removeItem(at: source.appending(path: "old.js"))
        try ChromeExtension.install(from: source, to: folder)
        #expect(ChromeExtension.version(at: folder) == "1.1" && !files.fileExists(atPath: folder.appending(path: "old.js").path))
        #expect(try files.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path) == ["Mewshelf for Chrome"])
        #expect(ChromeExtension.version(at: root) == nil)
    }
}
