import Foundation
import Testing

/// Память чата: о чём сейчас речь, что показать и где искать дальше.
@Suite struct ChatMemoryTests {
    private func page(_ url: String, _ title: String, tags: [String] = []) -> Bookmark { Bookmark(id: url, url: url, title: title, tags: tags) }

    @Test(arguments: ["что это за сайт?", "Найди ссылку на установку на нем", "а подробнее?", "сколько он стоит", "есть там картинки?", "покажи картинки оттуда", "що це за сайт?", "скільки він коштує", "чи є там ціни",
                      "what is this site?", "how do I install it?", "does it have a free plan", "tell me more", "它多少钱？", "这个网站是什么？"])
    func goesOnAboutTheSamePage(_ question: String) { #expect(Pointer.goesOn(question) && !Pointer.leaves(question)) }

    @Test(arguments: ["Что сохранено на этой неделе?", "Что я добавил в этом месяце", "Есть закладки по геймдеву?", "статьи про шрифты", "What did I save this week?", "这个月保存了什么", "Які статті є про шрифти"])
    func timeAndNewTopicsDoNotPointBack(_ question: String) { #expect(!Pointer.goesOn(question)) }

    @Test(arguments: ["что ещё есть про шрифты?", "есть похожие на него?", "какие другие сайты у меня есть", "what else do I have?", "anything similar to it?", "є щось схоже?", "还有其他的吗"])
    func looksElsewhereWhenAsked(_ question: String) { #expect(Pointer.leaves(question)) }

    @Test func knowsBookmarksByName() {
        let skill = page("https://github.com/Leonxlnx/taste-skill", "GitHub - Leonxlnx/taste-skill: Agent skills"), game = page("https://nogamestudio.xyz/", "nogamestudio: 300 repos for making games")
        #expect(Pointer.isNamed(skill, in: "расскажи про taste-skill") && Pointer.isNamed(game, in: "что умеет Nogamestudio?"))
        #expect(!Pointer.isNamed(skill, in: "что у меня есть с GitHub") && !Pointer.isNamed(game, in: "хочу сделать игру"))
    }

    @Test func keepsTheOrderOfTheAnswer() {
        let pages = [page("https://github.com/a/humanoit", "GitHub - a/humanoit: 3D editor"), page("https://github.com/l/taste-skill", "GitHub - l/taste-skill: skills"), page("https://b.com/", "Baku: Blender does the rest")]
        let text = "Есть две:\n- Baku: Blender does the rest\n- GitHub - a/humanoit: 3D editor"
        #expect(Assistant.sources(of: text, numbers: [1, 2, 3], pages: pages) == [pages[2].id, pages[0].id], "вторая в ответе остаётся второй, а чужая страница GitHub не попадает")
    }

    @Test func removesWhatWasAlreadySaid() {
        let old = "У тебя есть закладка по геймдеву: nogamestudio, 300 репозиториев для игр."
        #expect(Assistant.withoutRepeats(old + " Это каталог открытых проектов на разных движках.", [old]) == "Это каталог открытых проектов на разных движках.")
        #expect(Assistant.withoutRepeats(old, [old]) == "")
        let title = "GitHub - a/humanoit: Open source 3D character editor for garments and animation. · G"
        #expect(Assistant.withoutRepeats("В закладке \(title) указана лицензия MIT и три карты текстур.", ["Есть \(title)"], titles: [title]).hasPrefix("В закладке"), "название страницы не разрезаем")
        #expect(Assistant.withoutRepeats("Да, есть. Стоит 14 долларов.", ["Да, есть. Это каталог."]) == "Да, есть. Стоит 14 долларов.")
        #expect(Assistant.asksAgain("Повтори ещё раз", []) && Assistant.asksAgain("что это?", ["Что это"]) && !Assistant.asksAgain("сколько стоит", ["что это"]))
    }

    @Test func cleansTheAnswer() throws {
        let video = try #require(Material(["video", "Обзор", "https://a.com/v.mp4"]))
        #expect(Assistant.withoutNumbers("Посмотри Item 1.", materials: [video]) == "Посмотри «Обзор».")
        #expect(Assistant.withoutNumbers("Нужно 2 items 5 раз", materials: [video]) == "Нужно 2 items 5 раз")
        #expect(Assistant.withoutStrange("Скачай тут: https://made.up/x и тут: https://a.com/get.", known: "… https://a.com/get …") == "Скачай тут: и тут: https://a.com/get.")
    }

    @Test func understandsWhatToShow() {
        #expect(Material.asked(in: "Найди ссылку на установку на нем") == [.link, .command] && Material.topic("Найди ссылку на установку на нем").count == 1)
        #expect(Material.asked(in: "покажи картинки оттуда") == [.image] && Material.topic("покажи картинки оттуда").isEmpty && Material.topic("покажи посилання з першого").isEmpty)
        #expect(Material.asked(in: "is there a video?") == [.video] && Material.asked(in: "де скачати файл") == [.link, .file] && Material.asked(in: "有图片吗") == [.image])
        #expect(Material.asked(in: "что это за сайт?").isEmpty && Material.asked(in: "Что есть про дизайн?").isEmpty)
    }

    @Test func tellsThePageFromItsLinks() {
        for q in ["покажи посилання з першого", "дай ссылку на него", "where is the link to it?"] { #expect(Material.isPageItself(q), "\(q)") }
        for q in ["какие там ссылки?", "Найди ссылку на установку на нем", "покажи картинки оттуда", "show the links from it"] { #expect(!Material.isPageItself(q), "\(q)") }
        #expect(Pointer.isOne("відкрий його") && Pointer.isOne("Открой этот сайт") && Pointer.isOne("delete it") && !Pointer.isOne("Открой всё за эту неделю") && !Pointer.isOne("открой их"))
    }

    @Test func trustsOnlyPlainMaterials() {
        #expect(Material(["link", "Цены", "javascript:alert(1)"]) == nil && Material(["link", "Файл", "file:///etc/passwd"]) == nil && Material(["script", "x", "https://a.com"]) == nil && Material(["link"]) == nil)
        #expect(Material(["link", "  Много \n слов ", "https://a.com/x"])?.title == "Много слов")
        #expect(Material(["command", "npm install mewshelf", ""])?.url == "")
    }

    @Test func choosesFittingMaterials() {
        let all = [["link", "Install guide", "https://a.com/docs/install"], ["link", "Blog", "https://a.com/blog"], ["command", "npm install a", ""], ["image", "Logo", "https://a.com/l.png"], ["image", "Pricing table", "https://a.com/p.png"]].compactMap { Material($0) }
        let commands = Material.ranked(all, [.link, .command], ["install"], limit: 9)
        #expect(commands.map(\.title) == ["Install guide", "npm install a", "Blog"])
        #expect(Material.best(commands, topic: ["установк"], words: ["install"]).map(\.kind) == [.command], "ссылки без слов самого вопроса не угадываем")
        #expect(Material.best(Material.ranked(all, [.image], [], limit: 9), topic: [], words: []).count == 2)
        #expect(Material.best(Material.ranked(all, [.image], ["pricing"], limit: 9), topic: ["pricing"], words: []).map(\.title) == ["Pricing table"])
        #expect(Material.best(Material.ranked(all, [.video], [], limit: 9), topic: [], words: []).isEmpty)
    }

    @Test func staysOnTheSite() {
        #expect(URLTools.isSameSite("https://a.com/pricing", as: "https://a.com/") && URLTools.isSameSite("https://docs.a.com/x", as: "https://www.a.com/"))
        #expect(!URLTools.isSameSite("https://b.com/", as: "https://a.com/") && !URLTools.isSameSite("https://eviла.com/", as: "https://a.com/") && !URLTools.isSameSite("https://nota.com/", as: "https://a.com/"))
        #expect(!URLTools.isSameSite("file:///a.com/x", as: "https://a.com/") && !URLTools.isSameSite("https://a.com/", as: "https://docs.a.com/"))
        #expect(URLTools.isSameSite("https://github.com/me/mewshelf/issues", as: "https://github.com/me/mewshelf") && !URLTools.isSameSite("https://github.com/other/app", as: "https://github.com/me/mewshelf"))
        #expect(!URLTools.isSameSite("https://huggingface.co/spaces/x/other", as: "https://huggingface.co/spaces/x/app"))
    }

    @Test func fitsPanels() {
        #expect(Panel.fit([.sidebar, .details], [:], total: 1240, centre: 360) == [.sidebar: 304, .details: 304], "обычно панели одинаковые")
        let small = Panel.fit([.sidebar, .details], [:], total: 900, centre: 360)
        #expect(small[.sidebar]! >= 224 && small[.details]! >= 280 && 900 - 32 - small.values.reduce(0, +) >= 360)
        #expect(Panel.fit([.sidebar, .history], [:], total: 900, centre: 480) == [.sidebar: 224, .history: 208], "уже своих границ панели не становятся")
        #expect(Panel.fit([.sidebar], [.sidebar: 9000], total: 3000, centre: 360) == [.sidebar: 448] && Panel.fit([.sidebar], [.sidebar: 1], total: 3000, centre: 360) == [.sidebar: 224])
        let widths: [Panel: CGFloat] = [.sidebar: 304, .history: 304]
        #expect(Panel.drag(.sidebar, to: 600, widths, total: 1240, centre: 480) == 424, "середина не становится меньше 480")
        #expect(Panel.drag(.sidebar, to: 10, widths, total: 1240, centre: 480) == 224 && Panel.drag(.history, to: 250.4, widths, total: 1240, centre: 480) == 250)
    }

    @Test func groupsByDay() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        let now = ISO8601DateFormatter().date(from: "2026-12-27T01:00:00Z")!
        let days = [0, 0, 1, 3, 6, 12, 50, 400].map { calendar.date(byAdding: .day, value: -$0, to: now)! }
        let groups = DayGroups.make(days, now: now, calendar: calendar) { $0 }
        #expect(groups.map(\.items.count) == [2, 1, 2, 1, 1, 1] && groups[0].title == tr("Сегодня") && groups[1].title == tr("Вчера"))
        #expect(groups.last?.title.contains("2025") == true)
    }
}

/// Разговор целиком. Вместо модели отвечает заглушка.
extension ClientTests {
    private static let games = "https://games.test/", fonts = "https://fonts.test/"

    /// Две закладки с разными темами.
    private func shelf(_ answers: [String]) throws -> (Library, Assistant, () -> [String], games: String, fonts: String) {
        let (library, assistant, asked) = try chat([], answers)
        let games = library.add([Self.games], title: "Каталог игр", folderID: nil, tag: "игры").added[0].id, fonts = library.add([Self.fonts], title: "Шрифты даром", folderID: nil, tag: "шрифты").added[0].id
        library.setPageText("Триста открытых репозиториев. Обновлён в мае.", for: games)
        library.setPageText("Сорок засечек для книг.", for: fonts)
        library.setMaterials([], for: games); library.setMaterials([], for: fonts)
        return (library, assistant, asked, games, fonts)
    }

    private func saved(_ library: Library) throws -> Assistant { Assistant(library: try Library(store: Store(directory: library.store.directory)), settings: settings) }

    @Test func keepsTheSubject() async throws {
        let (_, assistant, asked, games, _) = try shelf([#"{"words":["игры"],"tags":["игры"]}"#, #"{"answer":"Есть одна: Каталог игр, триста открытых репозиториев.","sources":[1]}"#,
                                                         #"{"words":["сайт"]}"#, #"{"answer":"Есть одна: Каталог игр, триста открытых репозиториев. Обновлён в мае.","sources":[],"found":true}"#])
        #expect(try await ask(assistant, "Есть закладки про игры?").sources == [games])
        let second = try await ask(assistant, "что это за сайт?")
        #expect(second.answer == "Обновлён в мае." && second.sources == [games], "повтор убран, а тема остаётся")
        let last = try #require(asked().last)
        #expect(last.contains("Триста открытых") && !last.contains("Сорок засечек") && last.contains("goes on about"), "модель видит только ту страницу, о которой речь")
    }

    @Test func changesTheSubject() async throws {
        let (_, assistant, asked, _, fonts) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#, #"{"same":true,"words":["шрифты"]}"#, #"{"answer":"Шрифты даром.","sources":[1]}"#])
        _ = try await ask(assistant, "Есть закладки про игры?")
        #expect(try await ask(assistant, "а про шрифты?").sources == [fonts], "модель ошиблась, но слово есть только в другой закладке")
        #expect(asked().last?.contains("Сорок засечек") == true)
    }

    @Test func asksOnlyTheChosenFolder() async throws {
        let (library, assistant, asked, _, fonts) = try shelf([#"{"words":["есть"]}"#, #"{"answer":"Шрифты даром.","sources":[1]}"#, #"{"words":["есть"]}"#])
        let folder = Folder(name: "Дизайн"), empty = Folder(name: "Пустая"); library.save(folder); library.save(empty)
        library.move([fonts], to: folder.id)
        assistant.setFolder(folder.id)
        #expect(try await ask(assistant, "Что здесь есть?").sources == [fonts])
        #expect(!asked().contains { $0.contains("Каталог игр") || $0.contains("Триста открытых") }, "остальное модель не видит")
        #expect(try saved(library).history.first?.folderID == folder.id)
        assistant.start(in: empty.id)
        #expect(try await ask(assistant, "Что здесь есть?").answer?.contains("Пустая") == true)
        library.deleteFolder(folder.id)
        #expect(assistant.folder(of: assistant.history.last!) == nil, "папку удалили: чат снова отвечает по всей библиотеке")
    }

    @Test func remembersChats() async throws {
        let (library, assistant, _, games, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#, #"{"words":["шрифты"]}"#, #"{"answer":"Шрифты даром.","sources":[1]}"#])
        _ = try await ask(assistant, "Есть закладки про игры?")
        let first = try #require(assistant.current)
        assistant.start()
        #expect(assistant.messages.isEmpty && assistant.history.count == 1)
        _ = try await ask(assistant, "Есть про шрифты?")
        #expect(assistant.history.map(assistant.title) == ["Есть про шрифты?", "Есть закладки про игры?"])
        #expect(assistant.find("каталог").map(\.id) == [first] && assistant.find("нет такого").isEmpty, "поиск идёт и по ответам")
        assistant.rename(first, to: "  Игры ")
        let again = try saved(library)
        #expect(again.current == nil && again.history.map(again.title) == ["Есть про шрифты?", "Игры"])
        again.show(first)
        #expect(again.messages.first?.sources == [games] && again.messages.first?.answer == "Каталог игр.")
        again.delete([first])
        #expect(again.current == nil && again.history.count == 1)
        #expect(try saved(library).history.count == 1)
        again.library.toast?.undo?()
        #expect(again.history.map(again.title) == ["Есть про шрифты?", "Игры"])
        #expect(try saved(library).history.count == 2)
    }

    @Test func answersInTheBackground() async throws {
        let (_, assistant, _, _, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#])
        assistant.ask("Есть закладки про игры?")
        let first = try #require(assistant.current)
        assistant.start()
        #expect(!assistant.isWorking && assistant.history.first?.stage != nil)
        for _ in 0..<400 where assistant.history.first?.stage != nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(assistant.messages.isEmpty, "ответ пришёл в свой разговор")
        assistant.show(first)
        #expect(assistant.messages.first?.answer == "Каталог игр.")
    }

    @Test func survivesAStopAndAQuit() async throws {
        let (library, assistant, _, _, _) = try shelf([])
        assistant.ask("Есть закладки про игры?")
        let interrupted = try saved(library)
        #expect(interrupted.history.count == 1)
        interrupted.show(interrupted.history[0].id)
        #expect(interrupted.messages.last?.error != nil, "Mewshelf закрыли посреди ответа: видно, что его нет")
        #expect(assistant.stop() == "Есть закладки про игры?" && assistant.history.isEmpty)
        #expect(try saved(library).history.isEmpty, "остановленный вопрос не остаётся пустым разговором")
    }

    @Test func forgetsWhatWasLocked() async throws {
        FolderLock.rounds = 50
        let (library, assistant, _, games, fonts) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#, #"{"words":["шрифты"]}"#, #"{"answer":"Шрифты даром, а ещё zebragames.","sources":[1]}"#,
                                                               #"{"words":["шрифты"]}"#, #"{"answer":"Сорок засечек.","sources":[1]}"#])
        library.update([games]) { $0.title = "zebragames" }
        let folder = Folder(name: "Личное"); library.save(folder)
        library.move([games], to: folder.id)
        _ = try await ask(assistant, "Что есть про zebragames?")
        assistant.start()
        _ = try await ask(assistant, "Есть про шрифты?")
        _ = try await ask(assistant, "Сколько засечек в Шрифты даром?")
        assistant.setFolder(folder.id)
        try await library.store.backUpToday()
        #expect(assistant.history.count == 2 && assistant.messages.count == 2)
        #expect(await library.lock(folder.id, password: "tulip river 42"))
        #expect(assistant.history.count == 1 && assistant.messages.map(\.answer) == ["Сорок засечек."], "исчезли только ответы, где закладка названа")
        #expect(assistant.folder == nil && assistant.messages[0].sources == [fonts])
        _ = await library.store.scrub()
        let files = FileManager.default.enumerator(at: library.store.directory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        #expect(!files.contains { ((try? Data(contentsOf: $0)) ?? Data()).range(of: Data("zebragames".utf8)) != nil }, "ни в базе, ни в копиях слова больше нет")
        #expect(try saved(library).history.count == 1)
    }

    @Test func dropsAnAnswerAboutAFolderLockedMeanwhile() async throws {
        FolderLock.rounds = 50
        let (library, assistant, _, games, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#])
        let folder = Folder(name: "Личное"); library.save(folder); library.move([games], to: folder.id)
        let old = StubService.answer
        StubService.answer = { request, body in Thread.sleep(forTimeInterval: 0.3); return old(request, body) }
        assistant.ask("Есть что-нибудь интересное?")
        try await Task.sleep(for: .milliseconds(350))
        #expect(await library.lock(folder.id, password: "tulip river 42"))
        for _ in 0..<400 where assistant.isWorking { try await Task.sleep(for: .milliseconds(5)) }
        #expect(assistant.messages.last?.answer == nil && assistant.messages.last?.error != nil)
    }

    @Test func forgetsAQuestionStillBeingAnswered() async throws {
        FolderLock.rounds = 50
        let (library, assistant, _, games, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#])
        let folder = Folder(name: "Личное"); library.save(folder); library.move([games], to: folder.id)
        let old = StubService.answer
        StubService.answer = { request, body in Thread.sleep(forTimeInterval: 0.2); return old(request, body) }
        assistant.ask("Что такое Каталог игр?")
        #expect(await library.lock(folder.id, password: "tulip river 42"))
        #expect(!assistant.isWorking && assistant.messages.isEmpty && assistant.history.isEmpty && assistant.current == nil, "в вопросе названа закрытая закладка")
        try await Task.sleep(for: .milliseconds(500))
        assistant.ask("https://new.test/page")
        #expect(assistant.history.count == 1 && library.errorMessage == nil)
        #expect(try saved(library).history.count == 1, "следующий разговор сохраняется")
    }

    @Test func hidesChatsAboutHiddenFolders() async throws {
        let (library, assistant, _, games, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#])
        _ = try await ask(assistant, "Есть закладки про игры?")
        library.setUnlocked(true)
        let hidden = Folder(name: "Личное", isHidden: true); library.save(hidden); library.move([games], to: hidden.id)
        #expect(assistant.history.isEmpty && assistant.messages.isEmpty)
        library.move([games], to: nil)
        #expect(assistant.history.count == 1, "разговор не удалён, он просто не показан")
    }

    @Test func looksFurtherOnTheSameSite() async throws {
        let (library, assistant, _, games, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#, #"{"words":["цена"]}"#, #"{"answer":"Не знаю.","sources":[1],"found":false}"#,
                                                          #"{"answered":false,"link":1}"#, #"{"answer":"Четырнадцать долларов.","sources":[1],"found":true}"#])
        nonisolated(unsafe) var visits: [String] = []
        assistant.visit = { address in
            visits.append(address)
            if address.contains("pricing") { return SitePage(text: "Стоит 14 долларов", url: address) }
            return SitePage(text: "Каталог", links: [.init(title: "Чужой", url: "https://evil.test/pricing"), .init(title: "Цены", url: "https://games.test/pricing")], url: address)
        }
        _ = try await ask(assistant, "Есть закладки про игры?")
        let message = try await ask(assistant, "сколько он стоит?")
        #expect(visits == [Self.games, "https://games.test/pricing"] && message.visited == visits, "за сайт чат не выходит и показывает, где смотрел")
        #expect(message.answer == "Четырнадцать долларов." && message.sources == [games])
        #expect(library.pageText(games).contains("Триста"), "сохранённый текст не меняется")
    }

    @Test func showsWhatItFound() async throws {
        let (library, assistant, _, games, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#, #"{"words":["install"]}"#, #"{"answer":"Вот команда.","sources":[1],"found":true,"show":[1]}"#,
                                                          #"{"words":["video"]}"#, #"{"answer":"Не вижу.","sources":[1],"found":false,"show":[]}"#, #"{"answer":"Не вижу.","sources":[1],"found":false,"show":[]}"#])
        library.setMaterials([Material(["command", "npm install games", ""])!, Material(["link", "Блог", "https://games.test/blog"])!], for: games)
        assistant.visit = { SitePage(text: "Каталог", materials: [], url: $0) }
        _ = try await ask(assistant, "Есть закладки про игры?")
        #expect(try await ask(assistant, "как его установить?").finds.map(\.title) == ["npm install games"])
        let none = try await ask(assistant, "а видео там есть?")
        #expect(none.finds.isEmpty && none.answer?.contains("games.test") == true && none.visited == [Self.games], "не нашлось: говорим прямо и называем сайт")
        #expect(try saved(library).history.first?.messages[1].finds.first?.kind == .command)
    }

    @Test func actsOnTheOnePageInTalk() async throws {
        let (_, assistant, _, games, _) = try shelf([#"{"words":["игры"]}"#, #"{"answer":"Каталог игр.","sources":[1]}"#, #"{"action":"open_sites"}"#, #"{"action":"open_sites"}"#, #"{"chosen":"all"}"#])
        var opened: [[String]] = []
        assistant.open = { opened.append($0.map(\.id)) }
        _ = try await ask(assistant, "Есть закладки про игры?")
        #expect(try await ask(assistant, "дай ссылку на него").sources == [games])
        #expect(opened.isEmpty, "сайт не открывается, если об этом не просили")
        _ = try await ask(assistant, "открой его")
        #expect(opened == [[games]])
    }

    @Test func locksMaterialsToo() async throws {
        FolderLock.rounds = 50
        let (library, _, _, games, _) = try shelf([])
        let folder = Folder(name: "Личное"), link = Material(["link", "Цены", "https://games.test/zebraprice"])!; library.save(folder)
        library.setMaterials([link], for: games); library.move([games], to: folder.id)
        #expect(await library.lock(folder.id, password: "tulip river 42") && library.materials(games) == nil && library.lockedItem(games, in: folder.id)?.materials == [link])
        #expect(await library.removeLock(folder.id) && library.materials(games) == [link])
        // Папка, закрытая прежней версией, материалов не знает.
        var old = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(LockedItem(bookmark: library.bookmark(games)!, text: "т", materials: [link]))) as? [String: Any])
        old["materials"] = nil
        #expect(try JSONDecoder().decode(LockedItem.self, from: JSONSerialization.data(withJSONObject: old)).materials.isEmpty)
        try await library.store.backUpToday()
        library.setMaterials([], for: games)
        library.restore(try #require(library.store.listBackups().first))
        #expect(library.materials(games) == [link] && library.errorMessage == nil)
    }
}
