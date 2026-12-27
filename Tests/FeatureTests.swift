import CoreGraphics
import Foundation
import Testing

/// Папки с цветом, условиями и замком, вложенные теги, заметки, напоминания.
struct FeatureTests {
    static func make() throws -> Library {
        try Library(store: Store(directory: FileManager.default.temporaryDirectory.appending(path: "polka-tests/\(UUID().uuidString)")))
    }

    @Test func keepsBookmarkInSeveralFolders() throws {
        let library = try Self.make()
        let a = Folder(name: "A"), inner = Folder(parentID: a.id, name: "Внутри"), b = Folder(name: "B"), c = Folder(name: "C")
        for f in [a, inner, b, c] { library.save(f) }
        let id = library.add(["https://a.com"], folderID: inner.id).added[0].id
        library.addFolder(b.id, to: [id])
        #expect(library.bookmark(id)?.folderIDs == [inner.id, b.id])
        #expect(library.count(in: a) == 1 && library.count(in: b) == 1)
        // Перенос из открытой папки не трогает остальные.
        library.move([id], to: c.id, from: a.id)
        #expect(Set(library.bookmark(id)?.folderIDs ?? []) == [c.id, b.id] && library.count(in: a) == 0)
        library.toast?.undo?()
        #expect(library.bookmark(id)?.folderIDs == [inner.id, b.id])
        library.deleteFolder(b.id)
        #expect(library.bookmark(id)?.folderIDs == [inner.id] && library.unsortedCount == 0)
        library.toast?.undo?()
        #expect(Set(try library.store.bookmarks()[0].folderIDs) == [inner.id, b.id])

        // Та же ссылка в двух папках файла становится одной закладкой, а выгружается снова дважды.
        let html = BookmarkFile.export(folders: library.folders, bookmarks: library.bookmarks), items = BookmarkFile.parse(html)
        #expect(Set(items.map(\.path)) == [["A", "Внутри"], ["B"]])
        let other = try Self.make()
        other.importItems(items)
        #expect(other.bookmarks.count == 1 && other.bookmarks[0].folderIDs.count == 2)
    }

    @Test func inheritsColors() throws {
        let library = try Self.make()
        let design = Folder(name: "Дизайн", color: .pink), icons = Folder(parentID: design.id, name: "Значки"), fonts = Folder(parentID: design.id, name: "Шрифты", color: .blue), serif = Folder(parentID: fonts.id, name: "С засечками")
        for f in [design, icons, fonts, serif] { library.save(f) }
        #expect([design, icons, fonts, serif].map(library.color) == [.pink, .pink, .blue, .blue])
        let again = try Library(store: Store(directory: library.store.directory))
        #expect(again.folder(fonts.id)?.color == .blue && again.folder(icons.id)?.color == nil)
    }

    @Test func fillsSmartFolders() throws {
        let library = try Self.make()
        let design = Folder(name: "Дизайн"), inner = Folder(parentID: design.id, name: "Внутри")
        library.save(design); library.save(inner)
        let one = library.add(["https://github.com/a"], folderID: inner.id, tag: "дизайн/иконки").added[0].id
        let two = library.add(["https://b.com"], folderID: nil, tag: "еда").added[0].id
        func ids(_ all: Bool, _ conditions: SmartRule.Condition...) -> Set<String> {
            let rule = SmartRule(matchesAll: all, conditions: conditions)
            return Set(library.bookmarks.filter { rule.matches($0, inside: library.isInside) }.map(\.id))
        }
        #expect(ids(true, .init(field: .tag, value: "дизайн")) == [one])
        #expect(ids(true, .init(field: .tag, isNot: true, value: "дизайн")) == [two])
        #expect(ids(true, .init(field: .folder, value: design.id), .init(field: .site, value: "github")) == [one])
        #expect(ids(false, .init(field: .site, value: "github"), .init(field: .tag, value: "еда")) == [one, two])
        #expect(ids(true, .init(field: .added, days: 7)) == [one, two] && ids(true, .init(field: .opened, isNot: true, days: 7)) == [one, two])
        #expect(ids(true, .init(field: .tag, value: "")) == [], "пустое условие ничего не показывает")
        library.setRead(true, [two])
        #expect(ids(true, .init(field: .read, isNot: true)) == [one])

        let smart = Folder(name: "Умная", rule: SmartRule(conditions: [.init(field: .read)]))
        library.save(smart)
        #expect(library.count(in: smart) == 1 && library.visible(.folder(smart.id), query: "").map(\.id) == [two])
        library.move([one], to: smart.id)
        library.addFolder(smart.id, to: [one])
        #expect(library.bookmark(one)?.folderIDs == [inner.id], "в умную папку ничего не положить")
        #expect(!library.plainRows.contains { $0.id == smart.id })
        #expect(try Library(store: Store(directory: library.store.directory)).folder(smart.id)?.rule == smart.rule)
    }

    @Test func hidesFolders() throws {
        let library = try Self.make()
        let secret = Folder(name: "Личное", isHidden: true), inner = Folder(parentID: secret.id, name: "Внутри"), open = Folder(name: "Открытая")
        library.save(open)
        library.save(secret)
        #expect(library.hasHidden && library.folders.map(\.name) == ["Открытая"])
        library.setUnlocked(true)
        library.save(inner)
        let id = library.add(["https://secret.com"], folderID: inner.id, tag: "тайна").added[0].id
        library.add(["https://open.com"], folderID: open.id, tag: "явное")
        #expect(library.bookmarks.count == 2 && library.shareable.count == 1 && library.shareableTags == ["явное": 1])
        #expect(library.relevant(to: ["secret"], limit: 5).isEmpty)

        library.setUnlocked(false)
        #expect(library.bookmarks.map(\.url) == ["https://open.com/"] && library.bookmark(id) == nil && library.folder(inner.id) == nil)
        #expect(library.visible(.all, query: "secret").isEmpty && library.tagCounts == ["явное": 1])
        // Всё открытое и скрытое остаётся в базе, а повторное добавление не создаёт вторую закладку.
        #expect(library.add(["https://secret.com"], folderID: nil).added.isEmpty)
        #expect(try library.store.bookmarks().count == 2)
        library.deleteTag("тайна")
        library.setUnlocked(true)
        #expect(library.bookmark(id)?.tags == ["тайна"])
        // Скрытую подпапку нельзя случайно вытряхнуть вместе с внешней.
        library.moveFolder(secret.id, into: open.id)
        library.setUnlocked(false)
        library.deleteFolder(open.id)
        #expect(library.errorMessage != nil && library.folder(open.id) != nil)
    }

    @Test func nestsTags() throws {
        #expect(TagTools.clean(" Дизайн / Иконки/ ") == "дизайн/иконки")
        #expect(TagTools.chain("a/b/c") == ["a", "a/b", "a/b/c"] && !TagTools.isInside("ab", "a"))
        let library = try Self.make()
        let one = library.add(["https://a.com"], folderID: nil, tag: "иконки").added[0].id
        library.add(["https://b.com"], folderID: nil, tag: "дизайн")
        library.nestTag("иконки", under: "дизайн")
        #expect(library.bookmark(one)?.tags == ["дизайн/иконки"])
        #expect(library.visible(.tag("дизайн"), query: "").count == 2 && library.visible(.tag("дизайн/иконки"), query: "").count == 1)
        #expect(library.tagRows { _ in true }.map { "\($0.tag) \($0.depth) \($0.count)" } == ["дизайн 0 2", "дизайн/иконки 1 1"])
        library.nestTag("дизайн", under: "дизайн/иконки")
        #expect(library.tagCounts["дизайн"] == 1, "тег нельзя вложить в самого себя")
        library.replaceTags([TagMerge(keep: "ui", merge: ["дизайн"], reason: "")], message: "")
        #expect(library.bookmark(one)?.tags == ["ui/иконки"])
        library.deleteTag("ui")
        #expect(library.tagCounts.isEmpty)
        library.toast?.undo?()
        #expect(library.tagCounts == ["ui": 1, "ui/иконки": 1])
    }

    @Test func remembersNotesAndDates() throws {
        let library = try Self.make()
        let id = library.add(["https://a.com"], folderID: nil).added[0].id
        #expect(library.addHighlight("  важный\n   кусок ", to: id) && !library.addHighlight("важный\nкусок", to: id))
        library.update([id]) { $0.note = "моя мысль" }
        let date = Date(timeIntervalSince1970: 2_000_000_000)
        library.remind([id], at: date)
        library.setRead(true, [id])
        #expect(library.visible(.all, query: "мысль").count == 1 && library.visible(.all, query: "кусок").count == 1)
        #expect(library.visible(.all, query: "", filter: .unread).isEmpty && library.visible(.all, query: "", filter: .read).count == 1)
        let again = try Library(store: Store(directory: library.store.directory)), b = try #require(again.bookmark(id))
        #expect(b.note == "моя мысль" && b.highlights.map(\.text) == ["важный\nкусок"] && b.remindAt == date && b.readAt != nil)
        #expect(again.reminderCount == 1 && again.visible(.reminders, query: "").count == 1)
        again.removeHighlight(b.highlights[0].id, from: id)
        #expect(try again.store.bookmarks()[0].highlights.isEmpty)
        again.toast?.undo?()
        #expect(try again.store.bookmarks()[0].highlights.count == 1)
    }

    @Test func remindsAboutForgotten() throws {
        let library = try Self.make()
        let old = Date.now.addingTimeInterval(-200 * 86400)
        library.importItems((0..<30).map { .init(url: "https://a.com/\($0)", title: "\($0)", path: [], tags: [], summary: "", createdAt: old) })
        library.add(["https://new.com"], folderID: nil)
        let today = library.visible(.forgotten, query: "").map(\.id)
        #expect(today.count == 12 && library.forgottenCount == 12)
        library.keep([today[0]])
        #expect(library.visible(.forgotten, query: "").map(\.id) == Array(today.dropFirst()), "остальные стоят на месте")
        #expect(try Library(store: Store(directory: library.store.directory)).visible(.forgotten, query: "").allSatisfy { $0.id != today[0] })
    }

    @Test func readsTables() throws {
        let raindrop = "id,title,note,excerpt,url,folder,tags,created,cover\n1,\"Имя, с запятой\",\"Моя \"\"заметка\"\"\nвторая строка\",Описание,https://a.com/x,Дизайн/Иконки,\"svg, ui\",2024-05-01T10:00:00.000Z,\n"
        let item = try #require(BookmarkTable.parse(raindrop).first)
        #expect(item.title == "Имя, с запятой" && item.note == "Моя \"заметка\"\nвторая строка" && item.path == ["Дизайн", "Иконки"] && item.tags == ["svg", "ui"])
        #expect(item.createdAt == Date(timeIntervalSince1970: 1_714_557_600))
        let pocket = BookmarkTable.parse("title,url,time_added,tags,status\nA,https://b.com,1700000000,один|два,unread\n")
        #expect(pocket.first?.tags == ["один", "два"] && pocket.first?.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        let posts = BookmarkTable.parse(#"{"data":[{"tweet_url":"https://twitter.com/ann/status/12","screen_name":"ann","full_text":"Полезная мысль https://t.co/abc","created_at":"Wed Oct 10 20:19:24 +0000 2018"},{"tweetId":"13"}]}"#)
        #expect(posts.map(\.url) == ["https://twitter.com/ann/status/12", "https://x.com/i/status/13"])
        #expect(posts[0].title == "@ann: Полезная мысль" && posts[0].tags == ["x"] && posts[0].createdAt == Date(timeIntervalSince1970: 1_539_202_764))
        #expect(BookmarkTable.parse("просто текст").isEmpty && BookmarkTable.parse("[1,2]").isEmpty)

        let page = try JSONDecoder().decode(XImport.Page.self, from: Data(#"{"data":[{"id":"5","text":"Привет","author_id":"7","created_at":"2026-01-02T03:04:05.000Z"}],"includes":{"users":[{"id":"7","username":"bob"}]},"meta":{"next_token":"n"}}"#.utf8))
        #expect(page.items.first?.url == "https://x.com/bob/status/5" && page.items.first?.title == "@bob: Привет" && page.meta?.next_token == "n")
    }

    /// Кот замирает, когда делать нечего, и не разлетается на редких кадрах.
    @Test func calmsTheMascot() {
        var cat = MascotMotion(), time = 0.0
        func run(_ seconds: Double, fps: Double = 60) -> Bool {
            var moving = true
            for _ in 0..<Int(seconds * fps) { time += 1 / fps; moving = cat.advance(to: time) }
            return moving
        }
        #expect(!run(1), "в покое кадры не нужны")
        time += 100
        cat.play(.saved, at: time)
        #expect(run(0.2) && cat.pose.item != nil, "закладка падает и после долгой паузы")
        #expect(run(0.6) && cat.pose.smile > 0.5 && cat.pose.item == nil)
        cat.set(.asleep, at: time)
        #expect(!run(5) && cat.pose.open < 0.2 && cat.pose.stretch < 0.8, "спит неподвижно")
        cat.set(.thinking, at: time)
        #expect(run(5), "во время работы движется")
        for scene in [MascotMotion.Scene.trouble, .petted, .saved] {
            cat.play(scene, at: time)
            for _ in 0..<40 { _ = run(0.1, fps: 10); let p = cat.pose; #expect([p.x, p.y, p.roll, p.tail].allSatisfy { abs($0) < 12 } && (0.4...1.6).contains(p.stretch)) }
        }
        cat.set(.calm, at: time)
        cat.look(x: 5, y: -5, at: time)
        _ = run(0.45)
        #expect(cat.pose.lookX > 0.8 && cat.pose.lookX < 1.2 && cat.pose.lookY < -0.8, "смотрит на курсор")
        time += 10
        cat.set(.thinking, at: time)
        #expect(!cat.jump(to: time) && cat.pose.roll == 0, "без анимаций поза меняется сразу")
    }

    /// Кот и хвост остаются над полкой в каждом кадре любой сценки и в любом переходе.
    @Test func keepsTheTailAboveTheShelf() {
        var cat = MascotMotion(), time = 0.0, lowest = 0.0, widest = 0.0
        for mood in [MascotMotion.Mood.calm, .thinking, .asleep, .waiting, .thinking, .waiting, .calm] {
            cat.set(mood, at: time)
            for scene in [nil, MascotMotion.Scene.saved, .petted, .trouble, .welcome] {
                if let scene { cat.play(scene, at: time) }
                for _ in 0..<(scene == .welcome ? 400 : 330) {
                    time += 1.0 / 60
                    _ = cat.advance(to: time)
                    let tail = MascotShape.tail(cat.pose).boundingBoxOfPath
                    lowest = max(lowest, tail.maxY, MascotShape.paw(cat.pose)?.boundingBoxOfPath.maxY ?? 0, MascotShape.cat(cat.pose).boundingBoxOfPath.maxY)
                    widest = max(widest, tail.maxX)
                }
            }
        }
        #expect(lowest < MascotShape.shelf, "ниже всего: \(lowest)")
        // Полка кончается на 39. В чате кот наклоняется сильнее, и там рисунок ничем не обрезан.
        #expect(widest < MascotShape.size.width + 1, "правее всего: \(widest)")
    }

    /// Первый запуск: закладка падает на край полки, кот сталкивает её лапой и остаётся на обычной полке.
    @Test(arguments: [30.0, 60, 120]) func welcomesOnce(fps: Double) {
        var cat = MascotMotion.welcome(), time = 0.0, rested = false, pushed = false, dropped = 0.0
        cat.height = 90
        while time < 7 {
            time += 1 / fps
            _ = cat.advance(to: time)
            if let item = cat.pose.item {
                if (1.2...2.8).contains(time) { rested = item.y == 23.5 && item.y + item.size / 2 <= MascotShape.shelf && item.x > 1 - cat.pose.left }
                if cat.pose.paw > 0.8 { pushed = true }
                dropped = max(dropped, item.y)
            }
        }
        #expect(rested && pushed && dropped > 200)
        #expect(cat.pose.item == nil && cat.pose.paw < 0.01 && abs(cat.pose.left) < 0.05 && abs(cat.pose.grow - 1) < 0.01)
    }

    /// Кот прячется за полку и выныривает из-за неё. Полки он при этом не касается, и без полки его не видно.
    @Test(arguments: [30.0, 60, 120]) func hidesBehindTheShelf(fps: Double) {
        func box(_ path: CGPath?) -> CGRect { path.map { $0.isEmpty ? .zero : $0.boundingBoxOfPath } ?? .zero }
        var cat = MascotMotion.welcome(), time = 0.0
        #expect(box(MascotShape.cat(cat.pose)) == .zero && box(MascotShape.tail(cat.pose)) == .zero && box(MascotShape.rest(cat.pose)) == .zero)
        func run(until end: Double, _ stop: (MascotMotion) -> Bool = { _ in false }) {
            while time < end, !stop(cat) {
                time += 1 / fps
                _ = cat.advance(to: time)
                for path in [MascotShape.cat(cat.pose), MascotShape.tail(cat.pose)] {
                    let box = box(path)
                    #expect(box.maxY < MascotShape.shelf, "касается полки: \(box.maxY)")
                    // Полка короче кота только тогда, когда его уже почти не видно.
                    if cat.pose.grow < 0.85 { #expect(box.height < 4, "торчит на \(box.height)") }
                }
            }
        }
        run(until: 0.7)
        #expect(abs(cat.pose.sink) < 0.12, "закладка уже упала, а кот ещё не вынырнул: \(cat.pose.sink)")
        run(until: 5.1)
        cat.isHidden = true
        run(until: 7) { $0.isGone }
        #expect(cat.isGone && time < 5.8, "прятался до \(time)")
        cat.isHidden = false
        run(until: time + 1.5)
        #expect(abs(cat.pose.sink) < 0.01 && abs(cat.pose.grow - 1) < 0.01)
        // Меньше движения: сразу на месте.
        var still = MascotMotion.hidden()
        still.isHidden = false
        _ = still.jump(to: 1)
        #expect(still.pose.sink == 0 && still.pose.grow == 1)
    }

    /// Пока ответа нет, кот прыгает за закладкой раз в пять секунд, даже если до этого долго сидел.
    @Test func jumpsWhileWaiting() {
        var cat = MascotMotion(), time = 1000.0, jumps = 0, isUp = false
        _ = cat.advance(to: time)
        cat.set(.waiting, at: time)
        for _ in 0..<(60 * 20) {
            time += 1.0 / 60
            #expect(cat.advance(to: time) && cat.pose.item != nil)
            if cat.pose.y < -3, !isUp { jumps += 1 }
            isUp = cat.pose.y < -3
        }
        #expect(jumps == 4, "прыжков: \(jumps)")
    }

    /// Чат отвечает на языке вопроса, а не интерфейса.
    @Test(arguments: [
        (["Найди мне все что касается UI"], "ru"), (["Почему ты отвечаещь на английском?", "UI"], "ru"), (["Знайди все про шрифти"], "uk"),
        (["Find everything about fonts"], "en"), (["字体"], "zh-Hans"), (["Покажи шрифты", "What did I save last week?"], "en"),
    ]) func answersInTheLanguageOfTheQuestion(questions: [String], language: String) {
        #expect(AppLanguage.spoken(in: questions) == language)
    }

    @Test func keepsTheInterfaceLanguageWhenUnsure() {
        #expect(AppLanguage.spoken(in: ["UI"]) == AppLanguage.current)
        #expect(AppLanguage.spoken(in: []) == AppLanguage.current)
    }

    @Test func opensALetterToTheAuthor() {
        #expect(About.letter(version: "0.5.0")?.absoluteString == "mailto:\(About.email)?subject=Polka%200.5.0")
    }

    @Test func hidesSourceNumbers() {
        #expect(Assistant.withoutNumbers("A serif (Source 1). A guide [2, 3]. Made in (2024).") == "A serif. A guide. Made in (2024).")
        #expect(Assistant.withoutNumbers("Шрифт (Источник 1), статья (источники 2, 3)") == "Шрифт, статья")
    }

    @Test func reordersFolders() throws {
        let library = try Self.make()
        let a = Folder(name: "A"), b = Folder(name: "B"), c = Folder(name: "C")
        let a1 = Folder(parentID: a.id, name: "A1"), a2 = Folder(parentID: a.id, name: "A2"), a3 = Folder(parentID: a.id, name: "A3"), deep = Folder(parentID: a1.id, name: "Deep")
        for f in [a, b, c, a1, a2, a3, deep] { library.save(f) }
        func names() -> [String] { library.rows().map { String(repeating: "-", count: $0.depth) + $0.folder.name } }
        #expect(names() == ["A", "-A1", "--Deep", "-A2", "-A3", "B", "C"])
        // Внутренние папки меняются местами.
        library.placeFolder(a3.id, into: a.id, before: a1.id)
        #expect(names() == ["A", "-A3", "-A1", "--Deep", "-A2", "B", "C"])
        // Папка со всем содержимым уходит на внешний уровень, в середину и в конец.
        library.placeFolder(a1.id, into: nil, before: c.id)
        #expect(names() == ["A", "-A3", "-A2", "B", "A1", "-Deep", "C"])
        library.placeFolder(a.id, into: nil, before: nil)
        #expect(names() == ["B", "A1", "-Deep", "C", "A", "-A3", "-A2"])
        // И обратно внутрь, на первое место.
        library.placeFolder(b.id, into: a.id, before: a3.id)
        #expect(names() == ["A1", "-Deep", "C", "A", "-B", "-A3", "-A2"])
        // В саму себя и вглубь себя нельзя.
        library.placeFolder(a1.id, into: deep.id, before: nil)
        library.placeFolder(a1.id, into: nil, before: a1.id)
        #expect(names() == ["A1", "-Deep", "C", "A", "-B", "-A3", "-A2"])
        // Порядок переживает перезапуск.
        let again = try Library(store: library.store)
        #expect(again.rows().map(\.folder.name) == ["A1", "Deep", "C", "A", "B", "A3", "A2"])
    }

    @Test func findsPlaceForDraggedFolder() throws {
        let library = try Self.make()
        let a = Folder(name: "A"), a1 = Folder(parentID: a.id, name: "A1"), a2 = Folder(parentID: a.id, name: "A2"), deep = Folder(parentID: a2.id, name: "Deep"), b = Folder(name: "B")
        var smart = Folder.newSmart
        smart.name = "Smart"
        for f in [a, b, a1, a2, deep] { library.save(f) }
        #expect(library.save(smart))
        let rows = library.rows()
        #expect(rows.map(\.folder.name) == ["A", "A1", "A2", "Deep", "B", "Smart"])
        func place(_ i: Int, _ y: CGFloat, x: CGFloat = 100) -> FolderDrop? { FolderDrop.place(CGPoint(x: x, y: y), over: i, in: rows) }
        #expect(place(1, 15) == .into(a1.id))
        #expect(place(1, 3) == .line(parent: a.id, before: a1.id, depth: 1, isAbove: true))
        #expect(place(1, 28) == .line(parent: a.id, before: a2.id, depth: 1, isAbove: false))
        // Под раскрытой папкой линия ведёт внутрь.
        #expect(place(0, 28) == .line(parent: a.id, before: a1.id, depth: 1, isAbove: false))
        // Под последней вложенной уровень выбирают курсором: правее внутрь, левее наружу.
        #expect(place(3, 28) == .line(parent: a2.id, before: nil, depth: 2, isAbove: false))
        #expect(place(3, 28, x: 30) == .line(parent: a.id, before: nil, depth: 1, isAbove: false))
        #expect(place(3, 28, x: 4) == .line(parent: nil, before: b.id, depth: 0, isAbove: false))
        // В умную папку не кладём, только до или после неё.
        #expect(place(5, 14) == .line(parent: nil, before: smart.id, depth: 0, isAbove: true))
        #expect(place(5, 16) == .line(parent: nil, before: nil, depth: 0, isAbove: false))
        #expect(place(9, 16) == nil)
    }

    @Test func takesOnlyCopiedAddresses() {
        #expect(URLTools.onlyLinks("  https://github.com/a/b\n") == "https://github.com/a/b")
        #expect(URLTools.onlyLinks("https://a.com https://b.com/x?y=1") == "https://a.com\nhttps://b.com/x?y=1")
        #expect(URLTools.onlyLinks("www.apple.com/mac") == "www.apple.com/mac")
        for text in ["", "привет", "смотри https://a.com", "file.txt", "https://", "javascript:alert(1)", "me@mail.com"] { #expect(URLTools.onlyLinks(text) == nil, "\(text)") }
    }

    @Test func savesFromExtensionIntoFolder() throws {
        let library = try Self.make()
        let design = Folder(name: "Дизайн", color: .pink), icons = Folder(parentID: design.id, name: "Значки"), secret = Folder(name: "Тайна", isHidden: true)
        var smart = Folder.newSmart
        smart.name = "Умная"
        for f in [design, icons, secret, smart] { library.save(f) }
        func page(_ url: String, folder: String? = nil, new: String? = nil, move: Bool? = nil) -> SharedPage { SharedPage(url: url, title: "T", folder: folder, newFolder: new, move: move) }
        // Скрытых и умных папок в списке нет, цвет вложенной папки взят у внешней.
        let shelf = library.shelf(for: "https://a.com")
        #expect(shelf.folders.map(\.name) == ["Дизайн", "Значки"] && shelf.folders.map(\.depth) == [0, 1] && shelf.folders.map(\.color) == ["pink", "pink"] && shelf.saved == nil)
        #expect(library.receive(page("https://a.com", folder: icons.id)).result == "added")
        let id = library.existing("https://a.com")!.id
        #expect(library.shelf(for: "https://a.com/").saved?.folder == icons.id && library.bookmark(id)?.folderIDs == [icons.id])
        // Второй раз без выбора ничего не переносим.
        #expect(library.receive(page("https://a.com")).result == "known" && library.bookmark(id)?.folderIDs == [icons.id])
        #expect(library.receive(page("https://a.com", folder: design.id, move: true)).result == "moved" && library.bookmark(id)?.folderIDs == [design.id])
        #expect(library.receive(page("https://a.com", move: true)).result == "moved" && library.bookmark(id)?.folderIDs == [])
        // Новая папка создаётся один раз, а такая же по имени находится.
        #expect(library.receive(page("https://b.com", new: " Лендинги ")).result == "added")
        #expect(library.receive(page("https://c.com", new: "лендинги")).result == "added")
        let made = library.folders.filter { $0.name == "Лендинги" }
        #expect(made.count == 1 && library.count(in: made[0]) == 2)
        // Удалённая, умная и скрытая папки не подходят: страница сохраняется без папки.
        for (i, folder) in ["нет такой", smart.id, secret.id].enumerated() {
            #expect(library.receive(page("https://d\(i).com", folder: folder)).bookmark?.folderIDs == [])
        }
        // Закладку из скрытой папки расширение не видит и не переносит.
        library.update(library.add(["https://s.com"], folderID: nil).added.map(\.id)) { $0.folderIDs = [secret.id] }
        #expect(library.shelf(for: "https://s.com").saved == nil)
        #expect(library.receive(page("https://s.com", folder: design.id, move: true)).result == "known")
        #expect(library.receive(page("не адрес")).result == "error")
    }

    @Test func trustsOnlyOwnExtension() {
        func from(_ origin: String?, _ header: String? = "1") -> Bool {
            var headers = ["x-polka": header, "origin": origin].compactMapValues { $0 }
            headers["host"] = "127.0.0.1"
            return Bridge.Request(method: "POST", path: "/folders", query: [:], headers: headers, body: Data()).isFromExtension
        }
        #expect(from(Bridge.extensionOrigin) && from("safari-web-extension://1A2B"))
        #expect(!from("chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") && !from("https://evil.com") && !from(nil) && !from(Bridge.extensionOrigin, nil))
        #expect(!from("https://evil.com/safari-web-extension://"))
    }
}
