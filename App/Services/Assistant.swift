import AppKit
import Observation

/// Чат с закладками: сначала модель понимает, вопрос это или просьба, и подбирает слова и даты для поиска. Потом отвечает по найденным страницам или предлагает, что сделать.
@Observable
final class Assistant {
    struct Message: Identifiable {
        let id = UUID()
        let question: String
        let asked = Date.now
        var answer: String?
        var error: String?
        var sources: [String] = []
        /// Что чат предлагает сделать.
        var proposal: Proposal?
        /// Страницы, которые открывали заново ради этого ответа.
        var visited: [String] = []
    }

    /// Чем занят чат, пока человек ждёт.
    enum Stage: Equatable { case reading, opening(String), sorting(Int, Int) }

    private(set) var messages: [Message] = []
    private(set) var isWorking = false
    var stage = Stage.reading
    @ObservationIgnored let library: Library
    @ObservationIgnored let settings: AISettings
    /// Открывает страницу и возвращает её текст. Сам чат в сеть не ходит.
    @ObservationIgnored var visit: (String) async throws -> SitePage = { _ in throw AIError(tr("Сайт не отвечает")) }
    @ObservationIgnored var open: ([Bookmark]) -> Void
    @ObservationIgnored var onRemind: () -> Void = {}
    /// Папки, которые стоит раскрыть, чтобы было видно, что появилось внутри.
    @ObservationIgnored var onFolders: ([String]) -> Void = { _ in }
    @ObservationIgnored var board = NSPasteboard.general
    @ObservationIgnored private var task: Task<Void, Never>?

    init(library: Library, settings: AISettings) { (self.library, self.settings, open) = (library, settings, library.open) }

    func edit(_ id: UUID, _ change: (inout Message) -> Void) { if let i = messages.firstIndex(where: { $0.id == id }) { change(&messages[i]) } }

    func clear() { stop(); messages = [] }

    /// Возвращает вопрос, на который не успели ответить: его не придётся набирать заново.
    @discardableResult func stop() -> String? {
        task?.cancel()
        task = nil
        isWorking = false
        guard let last = messages.last, last.answer == nil, last.error == nil else { return nil }
        return messages.removeLast().question
    }

    func retry() {
        guard !isWorking, let last = messages.last, last.error != nil else { return }
        messages.removeLast()
        ask(last.question)
    }

    func ask(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isWorking else { return }
        let earlier = Array(messages.suffix(3))
        messages.append(Message(question: question))
        let questions = messages.map(\.question), language = AppLanguage.spoken(in: questions)
        // «Да» или «нет» на предложение: здесь модель не нужна.
        if let last = earlier.last, last.proposal?.state == .waiting, let agreed = ChatText.consent(question) {
            if agreed {
                let isDone = apply(last.id)
                finish { $0.answer = isDone ? tr("Готово.", in: language) : tr("Не получилось: закладки или папки уже изменились.", in: language) }
            } else { decline(last.id); finish { $0.answer = tr("Хорошо, ничего не меняю.", in: language) } }
            return
        }
        if URLTools.onlyLinks(question) != nil { show(save(ChatText.links(question), question, language)); return }
        // Искать негде, а модель не выбрана: беспокоить некого.
        guard !library.shareable.isEmpty || settings.isReady else {
            finish { $0.answer = emptyAnswer(language) }
            return
        }
        guard settings.isReady else { finish { $0.error = tr("Сначала выбери модель в настройках") }; return }
        (isWorking, stage) = (true, .reading)
        task = Task {
            var result: Result<Reply, any Error>
            do { result = .success(try await answer(question, earlier, AppLanguage.forAnswer(to: questions), language)) } catch { result = .failure(error) }
            guard !Task.isCancelled, !messages.isEmpty else { return }
            isWorking = false
            switch result {
            case .success(let reply): show(reply)
            case .failure(let error): finish { $0.error = error.localizedDescription }
            }
        }
    }

    private func show(_ reply: Reply) {
        // Человек уточнил просьбу: прежнее предложение больше не нужно.
        if let new = reply.proposal { for m in messages where m.proposal?.state == .waiting && m.proposal?.action.isSame(as: new.action) == true { decline(m.id) } }
        finish { ($0.answer, $0.sources, $0.proposal, $0.visited) = (reply.text, reply.sources, reply.proposal, reply.visited) }
    }

    private var emptyAnswer: (String) -> String {
        { self.library.bookmarks.isEmpty ? tr("Закладок пока нет. Добавь или импортируй их, и я смогу по ним отвечать.", in: $0) : tr("Все закладки лежат в скрытых папках, а их модель не видит.", in: $0) }
    }

    private func finish(_ change: (inout Message) -> Void) { change(&messages[messages.count - 1]) }

    private func talk(_ earlier: [Message]) -> String {
        earlier.compactMap { m in m.answer.map { "Question: \(m.question.prefix(500))\nAnswer: \($0.prefix(600))" + (m.proposal.map { "\n" + outline($0) } ?? "") } }.joined(separator: "\n\n")
    }

    /// Предложение словами, чтобы модель поняла «добавь туда ещё одну».
    private func outline(_ p: Proposal) -> String {
        let state = switch p.state { case .waiting: "not confirmed yet"; case .done: "done"; case .declined: "the person said no"; case .undone: "undone by the person" }
        let list = p.folders.isEmpty ? p.bookmarks.prefix(20).compactMap { id in library.bookmark(id).map { b in "\(b.title.prefix(60))" + (p.places[id].map { " → \($0.path.joined(separator: " / "))" } ?? "") } } : p.folders.map { $0.path.joined(separator: " / ") }
        return "Suggested (\(state)): " + list.joined(separator: "; ")
    }

    private var today: String { Self.day(.now, "EEEE, yyyy-MM-dd") }
    static func long(_ date: Date, _ language: String) -> String { date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: language))) }
    static func day(_ date: Date, _ format: String = "yyyy-MM-dd") -> String {
        let f = DateFormatter()
        (f.locale, f.calendar, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), Calendar(identifier: .gregorian), format)
        return f.string(from: date)
    }

    private func answer(_ question: String, _ earlier: [Message], _ language: String, _ code: String) async throws -> Reply {
        let client = AIClient(settings: settings), asked = "Question: \(question.prefix(4000))", date = Self.long(.now, code)
        let talk = [talk(earlier), asked].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let shown = (earlier.last?.sources ?? []).compactMap(library.bookmark).filter { !library.isSecret($0) }
        let pointed = Pointer.places(in: question, count: shown.count, language: AppLanguage.spoken(in: earlier.map(\.question) + [question])).map { shown[$0] }
        let tags = library.shareableTags.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(120).map(\.key)
        var plan = AIFormat.SearchPlan()
        do {
            plan = try await client.ask(AIFormat.SearchPlan.self, system: AIFormat.searchPrompt(tags: tags, today: today),
                                        user: talk, name: "search", schema: AIFormat.searchSchema)
        } catch let error as AIError where error.skips {} // Модель ответила невнятно: ищем просто по словам вопроса.
        let kind = plan.action.settled(in: question)
        if kind != .answer, !kind.needsBookmarks || !library.shareable.isEmpty,
           let reply = try await perform(Request(kind: kind, question: question, earlier: earlier, plan: plan, client: client, language: code, spoken: language, talk: talk)) { return reply }
        guard !library.shareable.isEmpty else { return Reply(emptyAnswer(code)) }
        if !pointed.isEmpty { return Reply(try await reply(client, question, earlier: [], Library.Choice(pages: pointed, reason: .pointed, total: pointed.count), nil, asked, language, date)) }
        // Модель любит переносить даты из прошлого вопроса, поэтому верим ей, только если о времени спросили сейчас.
        let period = TimePhrase.period(in: question) ?? (TimePhrase.mentionsTime(question) ? plan.period() : nil)
        // Спросили только о днях: слова модель придумала, и по ним ничего бы не нашлось.
        let isOnlyTime = period != nil && SearchTools.topic(question).isEmpty
        let words = isOnlyTime ? [] : plan.words.prefix(10).filter { $0.count > 1 }, stems = SearchTools.words(question)
        // Темы в вопросе нет, а тег модель всё равно назвала: берём его, только если он есть в вопросе.
        let known = TagTools.clean(plan.tags).filter { tag in tags.contains(tag) && (!words.isEmpty || stems.contains { $0.count > 2 && tag.contains($0) }) }
        let choice = library.choose(for: question, words: words, tags: known,
                                    period: period, earlier: earlier.last?.sources ?? [])
        // Что за эти дни пусто, Полка знает точно. Модель здесь выдумывает, поэтому отвечаем сами.
        if let period, choice.reason == .emptyPeriod { return Reply(Self.nothing(period, choice, in: code)) }
        return Reply(try await reply(client, question, earlier: earlier, choice, period, asked, language, date))
    }

    static func nothing(_ period: Range<Date>, _ choice: Library.Choice, in language: String) -> (String, [String]) {
        let locale = Locale(identifier: language), long = Date.FormatStyle(locale: locale).day().month(.wide).year(), last = max(period.lowerBound, min(period.upperBound.addingTimeInterval(-1), .now))
        let days = period.lowerBound == .distantPast ? "… – " + last.formatted(long)
            : Calendar.current.isDate(period.lowerBound, inSameDayAs: last) ? last.formatted(long)
            : (period.lowerBound..<last).formatted(Date.IntervalFormatStyle(locale: locale).day().month(.wide).year())
        let start = tr("За эти дни (\(days)) ничего не сохранено.", in: language)
        let matched = choice.isMatched ? choice.pages.prefix(3) : []
        if !matched.isEmpty { return (start + " " + tr("Подходящие закладки сохранены в другое время:", in: language) + "\n" + matched.map { "- \($0.title)" }.joined(separator: "\n"), matched.map(\.id)) }
        guard let newest = choice.pages.max(by: { $0.createdAt < $1.createdAt }) else { return (start, []) }
        return (start + " " + tr("Последняя закладка (\(newest.createdAt.formatted(long))): \(newest.title)", in: language), [newest.id])
    }

    func reply(_ client: AIClient, _ question: String, earlier: [Message], _ choice: Library.Choice, _ period: Range<Date>?, _ asked: String, _ language: String, _ date: String, fresh: [String: String] = [:], words: [String] = [], isAgain: Bool = false) async throws -> (String, [String]) {
        // Спросили про дни или про одну закладку: сводка с самыми старыми и новыми только сбивает модель.
        let isNarrow = choice.reason == .pointed || choice.reason == .visited, named = period == nil && !isNarrow ? extremes : []
        // Если не поместилось, пробуем ещё раз с короткими кусочками страниц.
        for budget in [settings.preset.budget, settings.preset.budget / 3] {
            let user = [talk(earlier), isNarrow ? "" : overview(named), intro(choice, period), entries(choice.pages, question, budget, fresh, words), asked + "\nAnswer in \(language)."].filter { !$0.isEmpty }.joined(separator: "\n\n")
            do {
                let reply = try await client.ask(AIFormat.Answer.self, system: AIFormat.answerPrompt(language: language, today: today, date: date), user: user, name: "answer", schema: AIFormat.answerSchema)
                let text = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                // Кавычка внутри ответа иногда обрывает его на полуслове: «Вот подробности о».
                if Self.isCut(text), !isAgain { return try await self.reply(client, question, earlier: earlier, choice, period, asked + "\nNever use the \" character inside the answer.", language, date, fresh: fresh, words: words, isAgain: true) }
                guard !text.isEmpty else { throw AIError(tr("Модель вернула пустой ответ"), skips: true) }
                return (Self.withoutNumbers(text), Self.sources(of: text, numbers: reply.sources.filter { $0 <= choice.pages.count }, pages: choice.pages + named))
            } catch let error as AIHTTPError where error.isTooLong && budget == settings.preset.budget { continue }
        }
        throw AIError(tr("Модель вернула пустой ответ"))
    }

    /// Номера закладок человеку ни о чём не говорят: «[1]», «(Source 2)». Годы в скобках не трогаем.
    static func withoutNumbers(_ text: String) -> String {
        text.replacingOccurrences(of: #" ?(\[\d+(, ?\d+)*\]|\((?i:sources?|bookmarks?|источники?|джерел[оа]|закладк[аи]) ?№?\d+(, ?\d+)*\))"#, with: "", options: .regularExpression)
    }

    static func isCut(_ text: String) -> Bool {
        guard text.count < 80, !text.contains("\n"), let last = text.split(whereSeparator: \.isWhitespace).last, text.contains(" ") else { return false }
        return text.hasSuffix(":") || (last.count <= 3 && last.allSatisfy { $0.isLetter && $0.isLowercase })
    }

    /// Модель путает номера, а названия пишет верно. Поэтому показываем страницы, которые названы в ответе, а номерам верим, если не названа ни одна.
    static func sources(of answer: String, numbers: [Int], pages: [Bookmark]) -> [String] {
        func place(_ text: String) -> Int? { answer.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]).map { answer.distance(from: answer.startIndex, to: $0.lowerBound) } }
        let named = pages.compactMap { b -> (Int, String)? in
            let short = b.title.replacingOccurrences(of: #" [-–—|·:] .*$|: .*$"#, with: "", options: .regularExpression)
            return (place(b.title) ?? (short.count > 2 ? place(short) : nil)).map { ($0, b.id) }
        }.sorted { $0.0 < $1.0 }.map(\.1)
        let counted = numbers.filter { pages.indices.contains($0 - 1) }.map { pages[$0 - 1] }.filter { b in
            named.isEmpty || b.title.split { !$0.isLetter && !$0.isNumber }.first.map { $0.count > 2 && place(String($0)) != nil } == true
        }.map(\.id)
        var seen = Set<String>()
        return Array((named + counted).filter { seen.insert($0).inserted }.prefix(12))
    }

    /// Две самые старые и две самые новые: они названы в сводке, значит, могут попасть и в ответ.
    private var extremes: [Bookmark] {
        let items = library.shareable.sorted { $0.createdAt < $1.createdAt }
        return items.count > 4 ? Array(items.prefix(2) + items.suffix(2)) : items
    }

    /// Сводка отвечает на вопросы, которые не про страницы: сколько закладок, какие есть папки, что сохранено последним.
    private func overview(_ named: [Bookmark]) -> String {
        let items = library.shareable, calendar = Calendar.current, start = calendar.startOfDay(for: .now)
        func since(_ days: Int) -> Int { let edge = calendar.date(byAdding: .day, value: 1 - days, to: start) ?? start; return items.count { $0.createdAt >= edge } }
        let folders = library.plainRows.filter { !library.isSecret(folder: $0.id) }.prefix(40).map { "\(library.path($0.id)) (\(library.count(in: $0.folder)))" }
        let tags = library.shareableTags.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(30).map { "\($0.key) (\($0.value))" }
        func list(_ some: some Sequence<Bookmark>) -> String { some.map { "\($0.title.prefix(60)) (\(Self.day($0.createdAt)))" }.joined(separator: "; ") }
        let dates = named.isEmpty ? "" : " Saved today: \(since(1)), in the last 7 days: \(since(7)), in the last 30 days: \(since(30))."
        let edges = named.isEmpty ? "" : "\nThe oldest: \(list(named.prefix(2))). The newest: \(list(named.suffix(2).reversed()))."
        return """
        The whole library: \(items.count) bookmarks.\(dates) \
        Read: \(items.count { $0.readAt != nil }), not read yet: \(items.count { $0.readAt == nil }). Links that no longer open: \(items.count { $0.linkError != nil }). In no folder: \(items.count { $0.folderIDs.isEmpty }).\(edges)
        Folders: \(folders.isEmpty ? "none" : folders.joined(separator: ", "))
        Tags: \(tags.isEmpty ? "none" : tags.joined(separator: ", "))
        """
    }

    private func intro(_ choice: Library.Choice, _ period: Range<Date>?) -> String {
        let shown = choice.pages.count
        let days = period.map { "from \($0.lowerBound == .distantPast ? "the beginning" : Self.day($0.lowerBound)) to \(Self.day(min($0.upperBound.addingTimeInterval(-1), .now)))" } ?? ""
        return switch choice.reason {
        case .all: "Here is the whole library, the best matches first."
        case .matching: "These \(shown) bookmarks fit the question best."
        case .period: "Saved \(days): \(choice.total) bookmarks." + (shown < choice.total ? " Here are \(shown) of them." : " Here they are.")
        case .otherTime: "Saved \(days): \(choice.total) bookmarks, but none of them matches the words of the question. The matching ones, saved at another time, come first."
        case .emptyPeriod: "Nothing was saved \(days)."
        case .pointed: "The person asks about \(choice.pages.map { "«\($0.title.prefix(150))»" }.joined(separator: " and ")) from your previous answer. Tell about it in more detail, using its data below."
        case .visited: "The person asked to look at \(shown == 1 ? "this site" : "these sites") again. Below is the text that is there right now, opened a moment ago. Answer only from it. If the answer is not there, say that this page does not have it."
        case .newest: "No bookmark matches the words of the question. Here are the newest ones. If they do not answer the question, say that nothing was found."
        }
    }

    private func entries(_ pages: [Bookmark], _ question: String, _ budget: Int, _ fresh: [String: String] = [:], _ extra: [String] = []) -> String {
        let words = SearchTools.words(question), share = max(200, budget / max(pages.count, 1))
        return pages.enumerated().map { i, b in
            // Страницу открыли заново: сохранённый текст и прежние пометки о ней уже не нужны.
            if let now = fresh[b.id] { return "Bookmark \(i + 1)\nTitle: \(b.title.prefix(150))\nSite: \(b.host)\nText right now: \(ChatText.excerpt(now, words: words + extra, limit: share))" }
            let text = library.pageText(b.id), start = String(text.prefix(min(max(700, share / 2), 4000)))
            // Начало страницы говорит, о чём она, а кусочек вокруг найденных слов отвечает на вопрос.
            let place = ((try? library.store.snippet(b.id, words: words, length: 60)) ?? nil) ?? ""
            let marks = [b.readAt != nil ? "read" : "not read yet", b.linkError != nil ? "the link no longer opens" : nil, b.remindAt.map { "reminder on \(Self.day($0))" }].compactMap { $0 }
            let lines = ["Bookmark \(i + 1)", "Title: \(b.title.prefix(150))", "Site: \(b.host)", "Saved: \(Self.day(b.createdAt))",
                         b.tags.isEmpty ? nil : "Tags: \(b.tags.prefix(12).joined(separator: ", "))", b.folderIDs.isEmpty ? nil : "Folders: \(b.folderIDs.map(library.path).joined(separator: "; "))",
                         marks.isEmpty ? nil : "Status: \(marks.joined(separator: ", "))", b.summary.nonEmpty.map { "Description: \($0.prefix(300))" },
                         b.note.nonEmpty.map { "The person's note: \($0.prefix(1000))" },
                         b.highlights.isEmpty ? nil : "Highlighted by the person: \(b.highlights.map(\.text).joined(separator: " | ").prefix(1500))",
                         place.nonEmpty.map { "Found place: \($0)" }, start.nonEmpty.map { "Text: \($0)" }]
            return String(lines.compactMap { $0 }.joined(separator: "\n").prefix(share))
        }.joined(separator: "\n\n")
    }
}
