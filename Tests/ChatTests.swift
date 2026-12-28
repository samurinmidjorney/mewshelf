import Foundation
import Testing

/// Чат: какие закладки попадают к модели и как читаются её ответы.
struct ChatTests {
    private func library(_ count: Int = 0) throws -> Library {
        let library = try Library(store: Store(directory: FileManager.default.temporaryDirectory.appending(path: "mewshelf-tests/\(UUID().uuidString)")))
        guard count > 0 else { return library }
        library.add((0..<count).map { "https://site\($0).com/page" }, folderID: nil)
        for (i, b) in library.bookmarks.enumerated() { library.update([b.id]) { $0.title = i == 3 ? "Шрифты для интерфейса" : "Страница \(i)"; $0.createdAt = .now.addingTimeInterval(-Double(i) * 86400 * 3) } }
        return library
    }
    private func plan(_ json: String) throws -> AIFormat.SearchPlan { try AIFormat.decode(AIFormat.SearchPlan.self, from: json) }
    private func days(_ from: Int, _ to: Int = 0) -> Range<Date> {
        let start = Calendar.current.startOfDay(for: .now)
        return start.addingTimeInterval(-Double(from) * 86400)..<start.addingTimeInterval(Double(1 - to) * 86400)
    }

    @Test func knowsWhichOneIsMeant() {
        func places(_ q: String, _ count: Int = 3, _ language: String = "ru") -> [Int] { Pointer.places(in: q, count: count, language: language) }
        #expect(places("а подробнее про вторую?") == [1] && places("Расскажи о первой и третьей") == [0, 2] && places("про последнюю") == [2] && places("вторая закладка о чём?") == [1])
        #expect(places("Tell me about the second one", 3, "en") == [1] && places("детальніше про другу", 3, "uk") == [1] && places("第二个讲什么？", 3, "zh-Hans") == [1])
        for q in ["Что есть про вторую мировую?", "Какую закладку я сохранил первой?", "Ссылка от друга?", "Что было в первый день месяца?", "Какая самая первая закладка?", "Что есть про Second Life?"] { #expect(places(q).isEmpty, "\(q)") }
        #expect(places("а про пятую?").isEmpty && places("а про первую?", 0).isEmpty)
    }

    @Test func emptyPeriodShowsOnlyAFew() throws {
        let many = try library(40)
        let past = Calendar.current.date(byAdding: .year, value: -3, to: .now)!..<Calendar.current.date(byAdding: .year, value: -2, to: .now)!
        let nothing = many.choose(for: "What did I save last month?", words: [], tags: [], period: past)
        #expect(nothing.reason == .emptyPeriod && nothing.pages.count == 3)
        let fonts = many.choose(for: "шрифты", words: ["шрифты"], tags: [], period: past)
        #expect(fonts.reason == .emptyPeriod && fonts.pages.map(\.title) == ["Шрифты для интерфейса"] && fonts.isMatched)
        // На пустой период Mewshelf отвечает сам, без модели.
        let november = Calendar.current.date(from: DateComponents(year: 2024, month: 11, day: 1))!..<Calendar.current.date(from: DateComponents(year: 2024, month: 12, day: 1))!
        let plain = Assistant.nothing(november, nothing, in: "ru"), topic = Assistant.nothing(november, fonts, in: "en")
        #expect(plain.0.contains("30 ноября 2024") && plain.0.contains("Страница 0") && plain.1 == [many.bookmarks.first { $0.title == "Страница 0" }!.id], "\(plain.0)")
        #expect(topic.0.contains("- Шрифты для интерфейса") && topic.1.count == 1, "\(topic.0)")
        let day = Calendar.current.date(from: DateComponents(year: 2024, month: 12, day: 25))!
        #expect(Assistant.nothing(day..<day.addingTimeInterval(86400), nothing, in: "ru").0.contains("25 декабря 2024"))
    }

    @Test func topicComesFromTheQuestion() {
        #expect(SearchTools.topic("Что я сохранил в прошлом месяце про шрифты?") == [SearchTools.stem("шрифты")] && SearchTools.topic("вчера про UI") == ["ui"])
        for q in ["Что я сохранил в прошлом месяце?", "Какие закладки я сохранил last month?", "What did I save last month?", "Що я зберіг учора?", "Что было добавлено вчера?", "покажи все за прошлый год"] { #expect(SearchTools.topic(q).isEmpty, "\(q): \(SearchTools.topic(q))") }
        #expect(!TimePhrase.mentionsTime("第二个讲什么？") && TimePhrase.mentionsTime("2024年"))
        #expect(TimePhrase.period(in: "Що я зберіг учора?") == TimePhrase.period(in: "вчера") && TimePhrase.period(in: "улітку") == TimePhrase.period(in: "летом"))
    }

    @Test func noticesCutAnswers() {
        for text in ["Вот подробности о", "Here is what I found:", "Это закладка про"] { #expect(Assistant.isCut(text)) }
        for text in ["Одна закладка", "Да", "Их пять.", "Ты сохранил Figma и SF Symbols"] { #expect(!Assistant.isCut(text)) }
    }

    @Test func findsByTimeWithoutMatchingWords() throws {
        let one = try library(1)
        let week = one.choose(for: "Что сохранено за последнюю неделю?", words: ["сохранено", "неделя"], tags: [], period: days(6))
        #expect(week.pages.count == 1 && week.reason == .period && week.total == 1)

        let many = try library(40)
        let month = many.choose(for: "Что я сохранил про шрифты?", words: ["шрифты"], tags: [], period: days(30))
        #expect(month.reason == .period && month.total == 11 && month.pages.count == 11)
        #expect(month.pages.first?.title == "Шрифты для интерфейса", "подходящие по словам идут первыми")
        let other = many.choose(for: "шрифты за сегодня", words: ["шрифты"], tags: [], period: days(0))
        #expect(other.reason == .otherTime && other.pages.map(\.title).first == "Шрифты для интерфейса" && other.total == 1, "нужное нашлось, но сохранено раньше")
        let year = many.choose(for: "за год", words: [], tags: [], period: days(365))
        #expect(year.total == 40 && year.pages.count == 30 && year.pages[0].createdAt > year.pages[1].createdAt)
        let future = many.choose(for: "давно", words: [], tags: [], period: days(900, 800))
        #expect(future.reason == .emptyPeriod && future.pages.count == 3)
    }

    @Test func neverComesBackEmptyHanded() throws {
        let many = try library(40)
        let none = many.choose(for: "Какие закладки пригодятся для нового проекта?", words: ["квантовый"], tags: [], period: nil)
        #expect(none.reason == .newest && none.pages.count == 12)
        let fonts = many.choose(for: "Найди шрифты", words: ["шрифт", "font"], tags: [], period: nil)
        #expect(fonts.reason == .matching && fonts.pages.map(\.title) == ["Шрифты для интерфейса"] && fonts.total == 1)
        // Продолжение разговора: прошлые источники остаются под рукой.
        let old = many.bookmarks.last!.id, next = many.choose(for: "а подробнее?", words: ["шрифт"], tags: [], period: nil, earlier: [old, "нет такой"])
        #expect(next.pages.map(\.id).contains(old))
        #expect(try library(5).choose(for: "что тут?", words: [], tags: [], period: nil).reason == .all)
        #expect(try library().choose(for: "что тут?", words: [], tags: [], period: nil).pages.isEmpty)
    }

    @Test func hidesSecretBookmarksFromTheModel() throws {
        let library = try library(3), folder = Folder(name: "Личное", isHidden: true)
        library.setUnlocked(true)
        #expect(library.save(folder))
        library.move([library.bookmarks[0].id], to: folder.id)
        #expect(library.choose(for: "всё", words: [], tags: [], period: days(900)).pages.count == 2)
    }

    @Test func readsDates() throws {
        let calendar = Calendar.current, now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15))!
        func has(_ json: String, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) throws -> Bool { try plan(json).period(now: now)?.contains(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!) == true }
        #expect(try has(#"{"words":[],"from":"2026-12-20","to":"2026-12-26"}"#, 2026, 12, 26, 23) && !has(#"{"words":[],"from":"2026-12-20","to":"2026-12-26"}"#, 2026, 12, 19, 23))
        #expect(try has(#"{"from":"2026-11","to":"2026-11"}"#, 2026, 11, 30, 23) && !has(#"{"from":"2026-11","to":"2026-11"}"#, 2026, 12, 1, 0))
        #expect(try has(#"{"from":"2026-12-26","to":"2026-12-20"}"#, 2026, 12, 23), "перепутанные края")
        #expect(try has(#"{"from":"2026-12-25T00:00:00Z"}"#, 2026, 12, 26), "только начало")
        #expect(try has(#"{"to":"2026-12-25"}"#, 2026, 12, 25) && !has(#"{"to":"2026-12-25"}"#, 2026, 12, 24), "только конец: значит, один день")
        for empty in [#"{"words":["a"],"from":null,"to":null}"#, #"{"from":"null","to":""}"#, #"{"from":"2027-05-01"}"#, #"{"from":"вчера"}"#] { #expect(try plan(empty).period(now: now) == nil) }
    }

    @Test func readsSloppyAnswers() throws {
        func answer(_ text: String) throws -> AIFormat.Answer { try AIFormat.decode(AIFormat.Answer.self, from: text) }
        #expect(try answer(#"{"answer":"Да","sources":["1","Bookmark 3"]}"#).sources == [1, 3])
        #expect(try answer(#"{"answer":"Да","sources":2}"#).sources == [2] && answer(#"{"answer":"Да","sources":null}"#).sources.isEmpty)
        #expect(try answer("Просто текст без JSON").answer == "Просто текст без JSON")
        #expect(throws: AIError.self) { try answer("") }
        #expect(try plan(#"{"words":"шрифты","tags":null,"from":2026}"#).words == ["шрифты"])
    }

    @Test func answersAboutAnEmptyLibraryAtOnce() throws {
        let settings = AISettings(defaults: UserDefaults(suiteName: "mewshelf-tests-\(UUID().uuidString)")!), assistant = Assistant(library: try library(), settings: settings)
        assistant.ask("  ")
        #expect(assistant.messages.isEmpty)
        assistant.ask("Что сохранено за последнюю неделю?")
        #expect(assistant.messages.last?.answer?.isEmpty == false && !assistant.isWorking)
        let full = Assistant(library: try library(2), settings: settings)
        full.ask("Что тут?")
        #expect(full.messages.last?.error != nil, "модель ещё не выбрана")
        full.retry()
        #expect(full.messages.count == 1 && full.stop() == nil)
    }

    @Test func namesTheLanguageOfTheAnswer() {
        #expect(AppLanguage.forAnswer(to: ["Что нового?", "What did I save last month?"]) == "English")
        #expect(AppLanguage.forAnswer(to: ["Что у меня про шрифты?"]) == "Russian")
        #expect(AppLanguage.forAnswer(to: ["Welche Lesezeichen habe ich über Schriften gespeichert?"]) == "the language of the question")
    }

    @Test(arguments: [
        ("Что сохранено за последнюю неделю?", "2026-12-20", "2026-12-26"), ("Что я сохранил вчера?", "2026-12-25", "2026-12-25"), ("позавчера что было", "2026-12-24", "2026-12-24"),
        ("Что сегодня добавлено?", "2026-12-26", "2026-12-26"), ("за последние 10 дней", "2026-12-17", "2026-12-26"), ("What did I save last month?", "2026-11-01", "2026-11-30"),
        ("что было в прошлом месяце", "2026-11-01", "2026-11-30"), ("за месяц", "2026-11-27", "2026-12-26"), ("что нового с начала месяца", "2026-12-01", "2026-12-31"),
        ("закладки за прошлый год", "2025-01-01", "2025-12-31"), ("Що я зберіг минулого місяця?", "2026-11-01", "2026-11-30"), ("за останній тиждень", "2026-12-20", "2026-12-26"),
        ("saved in the last 2 weeks", "2026-12-13", "2026-12-26"), ("Что я добавил этим летом?", "2026-06-01", "2026-08-31"), ("上个月我保存了什么？", "2026-11-01", "2026-11-30"),
        ("昨天", "2026-12-25", "2026-12-25"), ("что я недавно сохранил", "2026-11-27", "2026-12-26"),
    ]) func readsTimeInWords(question: String, from: String, to: String) throws {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15))!
        let expected = try #require(plan("{\"from\":\"\(from)\",\"to\":\"\(to)\"}").period(now: now))
        #expect(TimePhrase.period(in: question, now: now) == expected)
    }

    @Test func leavesQuestionsWithoutTimeAlone() {
        for question in ["Что у меня есть про шрифты?", "Какая закладка самая старая?", "Найди статьи о погоде", "Покажи всё про дневники", "Find notes about design"] {
            #expect(TimePhrase.period(in: question) == nil && !TimePhrase.mentionsTime(question), "\(question)")
        }
        #expect(TimePhrase.mentionsTime("что было в ноябре") && TimePhrase.mentionsTime("закладки за 2025") && TimePhrase.period(in: "что было в ноябре") == nil)
    }

    @Test func showsTheSourcesNamedInTheAnswer() {
        let pages = ["Figma, макеты", "Browse Fonts - Google Fonts", "Inter font family"].enumerated().map { Bookmark(id: "\($0)", url: "https://a.com/\($0)", title: $1) }
        #expect(Assistant.sources(of: "Подойдёт Inter font family, а ещё Browse Fonts.", numbers: [1], pages: pages) == ["2", "1"], "номер неверный, названия верные")
        #expect(Assistant.sources(of: "Возьми Figma и Inter font family", numbers: [1, 3], pages: pages) == ["2", "0"])
        #expect(Assistant.sources(of: "Есть две такие.", numbers: [2, 9, 2, 1], pages: pages) == ["1", "0"])
    }
}
