import CoreGraphics
import Foundation
import Testing

/// Папки с цветом, условиями и замком, вложенные теги, заметки, напоминания.
struct FeatureTests {
    static func make() throws -> Library {
        try Library(store: Store(directory: FileManager.default.temporaryDirectory.appending(path: "mewshelf-tests/\(UUID().uuidString)")))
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

    /// Кот замирает, когда делать нечего, и показывает, чем занят.
    @Test func calmsTheMascot() {
        var cat = MascotMotion(), time = 0.0
        func run(_ seconds: Double, fps: Double = 60) -> Bool {
            var moving = true
            for _ in 0..<Int((seconds * fps).rounded()) { time += 1 / fps; moving = cat.advance(to: time) }
            return moving
        }
        #expect(!run(1), "в покое кадры не нужны")
        #expect(cat.nextHabit > time && cat.nextHabit < time + 6, "но скоро он моргнёт")
        cat.look(x: 5, y: -5, at: time)
        _ = run(1)
        #expect(cat.pose.yaw > 0.5 && cat.pose.yaw < 0.55 && cat.pose.pitch > 0.45, "смотрит на курсор")
        cat.look(x: 0.1, y: 0, isOver: true, at: time)
        _ = run(1)
        #expect(cat.pose.ears > 0.9 && abs(cat.pose.yaw) < 0.05, "курсор на коте: смотрит на человека")
        _ = run(4)
        #expect(cat.pose.ears < 0.1, "про курсор забыл")
        cat.play(.trouble, at: time)
        _ = run(1.8)
        #expect(cat.pose.ears < -0.9 && cat.pose.pitch < -0.3)
        cat.set(.asleep, at: time)
        _ = run(3)
        #expect(!run(1) && cat.pose.open < 0.01, "спит неподвижно")
        cat.set(.thinking, at: time)
        #expect(run(5), "во время работы движется")
        cat.set(.calm, at: time)
        cat.set(.thinking, at: time)
        #expect(!cat.jump(to: time) && cat.pose.pitch > 0.3 && cat.pose.blink == 0, "без анимаций поза меняется сразу")
    }

    /// В любой сценке и на любой частоте кадров кот остаётся на своём месте и ничего не обрезано.
    @Test(arguments: [10.0, 30, 60, 120]) func keepsTheCatInItsBox(fps: Double) {
        var cat = MascotMotion(), time = 0.0, all = CGRect.null
        let room = MascotShape.box(14), place = MascotShape.place(14)
        for mood in [MascotMotion.Mood.calm, .thinking, .asleep, .waiting, .calm] {
            cat.set(mood, at: time)
            for scene in [nil, MascotMotion.Scene.saved, .petted, .trouble, .welcome] {
                if let scene { cat.play(scene, at: time) }
                for _ in 0..<Int(5 * fps) {
                    time += 1 / fps
                    _ = cat.advance(to: time)
                    all = all.union(MascotShape.cat(cat.pose).boundingBoxOfPath.applying(place))
                }
            }
        }
        #expect(CGRect(origin: .zero, size: room).contains(all), "вышел за край: \(all) из \(room)")
        #expect(all.width < 31, "кот почти не сдвигается: \(all.width)")
    }

    /// Одна сохранённая закладка — один оборот, а десять подряд не крутят кота десять раз.
    @Test(arguments: [1, 10]) func turnsOnceForSavedPages(count: Int) {
        var cat = MascotMotion(), time = 0.0, turned = 0.0, last = 0.0
        _ = cat.advance(to: time)
        for i in 0..<(60 * 4) {
            if i % 6 == 0, i / 6 < count { cat.play(.saved, at: time) }
            time += 1.0 / 60
            _ = cat.advance(to: time)
            turned += remainder(cat.pose.yaw - last, 2 * .pi)
            last = cat.pose.yaw
        }
        #expect(abs(turned - 2 * .pi) < 0.6, "повернулся на \(turned)")
        #expect(abs(cat.pose.yaw) < 0.6, "дальше кот смотрит с того же места, а не раскручивается обратно")
    }

    /// Кот уходит, тая на месте, и возвращается лицом. Так же он появляется при первом запуске.
    @Test(arguments: [30.0, 60, 120]) func leavesAndReturns(fps: Double) {
        var cat = MascotMotion.welcome(), time = 0.0
        #expect(cat.pose.alpha == 0, "сначала кота нет")
        func run(until end: Double, _ stop: (MascotMotion) -> Bool = { _ in false }) { while time < end, !stop(cat) { time += 1 / fps; _ = cat.advance(to: time) } }
        run(until: 1.4)
        #expect(cat.pose.alpha > 0.99 && abs(remainder(cat.pose.yaw, 2 * .pi)) < 0.05, "повернулся лицом")
        run(until: 3.3)
        #expect(remainder(cat.pose.yaw, 2 * .pi) < -0.4, "смотрит туда, где будет жить")
        run(until: 4.6)
        cat.hide(true, at: time)
        run(until: 7) { $0.isGone }
        #expect(cat.isGone && time < 5.4, "уходил до \(time)")
        // Возвращается и после долгого перерыва.
        time += 100
        cat.hide(false, at: time)
        run(until: time + 0.15)
        #expect(cat.pose.alpha > 0.3 && cos(cat.pose.yaw) < -0.9, "сначала проступает силуэт")
        run(until: time + 1.5)
        #expect(cat.pose.alpha > 0.99 && cat.pose.size > 0.99 && abs(remainder(cat.pose.yaw, 2 * .pi)) < 0.05)
        // Меньше движения: сразу на месте.
        var still = MascotMotion.hidden()
        still.hide(false, at: 0)
        _ = still.jump(to: 1)
        #expect(still.pose == .init())
    }

    /// Глаза видны только спереди и всегда целиком внутри кота.
    @Test func keepsTheEyesInsideTheCat() {
        func pieces(_ pose: MascotMotion.Pose) -> [CGRect] { MascotShape.cat(pose).componentsSeparated(using: .evenOdd).map(\.boundingBoxOfPath) }
        func holes(_ path: CGPath) -> Int { var n = 0; path.applyWithBlock { if $0.pointee.type == .closeSubpath { n += 1 } }; return n - 1 }
        #expect(holes(MascotShape.cat(.init())) == 2)
        #expect(holes(MascotShape.cat(.init(yaw: .pi))) == 0, "со спины глаз нет")
        for degree in stride(from: 0.0, to: 360, by: 3) {
            for pitch in [-0.4, 0, 0.5] {
                let pose = MascotMotion.Pose(yaw: degree * .pi / 180, pitch: pitch)
                #expect(pieces(pose).count == 1, "кот развалился на \(degree)°")
            }
        }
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
        #expect(About.letter(version: "0.5.0")?.absoluteString == "mailto:\(About.email)?subject=Mewshelf%200.5.0")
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
            var headers = ["x-mewshelf": header, "origin": origin].compactMapValues { $0 }
            headers["host"] = "127.0.0.1"
            return Bridge.Request(method: "POST", path: "/folders", query: [:], headers: headers, body: Data()).isFromExtension
        }
        #expect(from(Bridge.extensionOrigin) && from("safari-web-extension://1A2B"))
        #expect(!from("chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa") && !from("https://evil.com") && !from(nil) && !from(Bridge.extensionOrigin, nil))
        #expect(!from("https://evil.com/safari-web-extension://"))
        // Расширение, которое поставили ещё из Polka, работает, пока не обновится.
        let old = Bridge.Request(method: "POST", path: "/folders", query: [:], headers: ["x-polka": "1", "origin": Bridge.extensionOrigin], body: Data())
        #expect(old.isFromExtension)
    }

    @Test func storeExtensionIsReady() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        // Расширение из магазина ищет прежнее по номеру, который знает и программа.
        let script = try String(contentsOf: root.appending(path: "ChromeExtension/background.js"), encoding: .utf8)
        #expect(script.contains("const FOLDER = \"\(Bridge.extensionOrigin.dropFirst("chrome-extension://".count))\""))
        // Номер из магазина легко вставить с ошибкой: в нём ровно 32 буквы от a до p.
        let store = try #require(ChromeExtension.store)
        #expect(store.wholeMatch(of: /[a-p]{32}/) != nil && !Bridge.extensionOrigin.hasSuffix(store))
        #expect((ChromeExtension.storePage != nil) == ChromeExtension.isInStore)
        // Магазин не примет описание длиннее 132 знаков и название длиннее 75.
        // Chrome называет сербский sr и китайский zh_CN. Остальные коды те же, что в программе.
        let folders = AppLanguage.all.map { ["zh-Hans": "zh_CN", "sr-Latn": "sr"][$0.0] ?? $0.0 }, place = root.appending(path: "ChromeExtension/_locales")
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: place.path(percentEncoded: false)).filter { !$0.hasPrefix(".") }) == Set(folders))
        func texts(_ language: String) throws -> [String: [String: String]] { try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: place.appending(path: "\(language)/messages.json"))) }
        let english = try texts("en")
        for language in folders {
            let texts = try texts(language)
            // Чего не хватает, браузер покажет по-английски. Знак % карточка заменяет названием.
            #expect(texts.keys.sorted() == english.keys.sorted() && texts.allSatisfy { $1["message"]?.isEmpty == false && $1["message"]?.contains("%") == english[$0]?["message"]?.contains("%") }, "\(language)")
            #expect((1...132).contains(texts["description"]?["message"]?.count ?? 0) && (1...75).contains(texts["name"]?["message"]?.count ?? 0))
        }
    }

    /// Сетка дней: начало недели из macOS, названия на языке программы, шесть недель без пропусков.
    @Test func monthGridIsWhole() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Kyiv"))
        func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) throws -> Date { try #require(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))) }
        for first in [1, 2, 7] {
            calendar.firstWeekday = first
            var month = try MonthGrid(around: day(2026, 1, 31), calendar: calendar, language: "ru")
            for _ in 0..<24 {
                let days = month.weeks.flatMap { $0 }
                #expect(days.count == 42 && days.prefix(7).contains(month.start) && calendar.component(.weekday, from: days[0]) == first)
                #expect(zip(days, days.dropFirst()).allSatisfy { calendar.dateComponents([.day], from: $0, to: $1).day == 1 })
                #expect(days.filter(month.contains).count == calendar.range(of: .day, in: .month, for: month.start)?.count)
                month = month.moved(by: 1)
            }
            #expect(try month.start == day(2028, 1, 1))
        }
        calendar.firstWeekday = 2
        func grid(_ language: String) throws -> MonthGrid { try MonthGrid(around: day(2026, 12, 29), calendar: calendar, language: language) }
        #expect(try grid("ru").title == "Декабрь 2026" && grid("uk").title == "Грудень 2026" && grid("en").title == "December 2026" && grid("zh-Hans").title == "2026年12月")
        #expect(try grid("ru").weekdays.first == "Пн" && grid("en").weekdays == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
        // У каждого языка семь разных названий: по ним SwiftUI отличает столбцы.
        for language in AppLanguage.all { #expect(try Set(grid(language.0).weekdays).count == 7 && !grid(language.0).weekdays.contains { $0.hasSuffix(".") }) }
    }

    /// Время не теряется при смене дня и не попадает в прошлое.
    @Test func remindTimeStaysAhead() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Kyiv"))
        func at(_ d: Int, _ h: Int, _ min: Int = 0) throws -> Date { try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: min))) }
        let now = try at(29, 15, 10)
        #expect(try RemindTime.move(at(30, 9, 20), to: at(31, 0), now: now, calendar: calendar) == at(31, 9, 20))
        #expect(try RemindTime.move(at(30, 19), to: at(29, 0), now: now, calendar: calendar) == at(29, 19))
        #expect(try RemindTime.move(at(30, 9), to: at(29, 0), now: now, calendar: calendar) == at(29, 15, 30))
        #expect(try RemindTime.move(at(30, 9), to: at(29, 0), now: at(29, 23, 45), calendar: calendar) == at(30, 0))
        func shift(_ date: Date, _ later: Bool) -> Date? { RemindTime.shift(date, later: later, now: now, calendar: calendar) }
        #expect(try shift(at(30, 9), true) == at(30, 9, 30) && shift(at(30, 9), false) == at(30, 8, 30))
        #expect(try shift(at(30, 9, 10), true) == at(30, 9, 30) && shift(at(30, 9, 10), false) == at(30, 9))
        #expect(try shift(at(30, 23, 30), true) == nil && shift(at(30, 0), false) == nil && shift(at(29, 15, 30), false) == nil)
    }
}
