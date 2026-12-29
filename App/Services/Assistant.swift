import AppKit
import Observation

/// Чат с закладками: сначала модель понимает, вопрос это или просьба, и подбирает слова и даты для поиска. Потом отвечает по найденным страницам или предлагает, что сделать.
@Observable
final class Assistant {
    struct Message: Identifiable {
        var id = UUID()
        var question: String
        var asked = Date.now
        var answer: String?
        var error: String?
        var sources: [String] = []
        /// Что чат предлагает сделать.
        var proposal: Proposal?
        /// Страницы, которые открывали заново ради этого ответа.
        var visited: [String] = []
        /// Ссылки, картинки, видео, файлы и команды, которые просили показать.
        var finds: [Material] = []
        /// Закладки, о которых этот ответ. Закроют паролем хоть одну — ответ исчезнет.
        var pages: [String] = []

        init(question: String) { self.question = question }
    }

    struct Chat: Identifiable {
        var id = UUID().uuidString
        /// Название, которое дал человек. Без него разговор называется первым вопросом.
        var name: String?
        /// Папка, по которой отвечает чат. nil — вся библиотека.
        var folderID: String?
        var createdAt = Date.now
        var messages: [Message] = []
        /// Есть, пока чат думает над ответом.
        var stage: Stage?
        var updatedAt: Date { messages.last?.asked ?? createdAt }
    }

    /// Чем занят чат, пока человек ждёт.
    enum Stage: Equatable { case reading, opening(String), sorting(Int, Int) }

    private var chats: [Chat] = []
    /// Новый разговор. В истории он появится с первым вопросом.
    private var draft = Chat()
    /// Открытый разговор. nil — новый.
    private(set) var current: String?
    @ObservationIgnored let library: Library
    @ObservationIgnored let settings: AISettings
    /// Открывает страницу и возвращает её текст. Сам чат в сеть не ходит.
    @ObservationIgnored var visit: (String) async throws -> SitePage = { _ in throw AIError(tr("Сайт не отвечает")) }
    @ObservationIgnored var open: ([Bookmark]) -> Void
    @ObservationIgnored var onRemind: () -> Void = {}
    /// Папки, которые стоит раскрыть, чтобы было видно, что появилось внутри.
    @ObservationIgnored var onFolders: ([String]) -> Void = { _ in }
    @ObservationIgnored var board = NSPasteboard.general
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// Закрыто паролем, пока Mewshelf запущен: ответ, начатый до этого, показывать уже нельзя.
    @ObservationIgnored private var sealed: Set<String> = []

    init(library: Library, settings: AISettings) {
        (self.library, self.settings, open) = (library, settings, library.open)
        chats = ((try? library.store.chats()) ?? []).map { row in
            var messages = row.messages.compactMap { try? JSONDecoder().decode(Message.self, from: $0) }
            // Mewshelf закрыли, пока модель думала.
            for i in messages.indices where messages[i].answer == nil && messages[i].error == nil { messages[i].error = tr("Mewshelf закрыли раньше, чем пришёл ответ") }
            return Chat(id: row.id, name: row.name, folderID: row.folderID, createdAt: row.createdAt, messages: messages)
        }
        library.quoting = { [weak self] in self?.quoting($0) ?? [] }
        library.onHidden = { [weak self] in self?.forget(Set($0), Set($1)) }
    }

    // MARK: Разговоры

    private var chat: Chat { chats.first { $0.id == current } ?? draft }
    var messages: [Message] { chat.messages.filter(isVisible) }
    var isWorking: Bool { chat.stage != nil }
    var stage: Stage { chat.stage ?? .reading }
    /// Папка этого разговора. Удалённую, скрытую и закрытую паролем чат не видит и отвечает по всей библиотеке.
    var folder: Folder? { folder(of: chat) }
    func folder(of chat: Chat) -> Folder? { chat.folderID.flatMap(library.folder).flatMap { library.isSecret(folder: $0.id) ? nil : $0 } }

    /// Теги закладок, по которым отвечает этот разговор.
    var tags: [String: Int] { folder == nil ? library.shareableTags : pool(chat).reduce(into: [:]) { counts, b in for tag in b.tags { counts[tag, default: 0] += 1 } } }

    /// Ответы о том, что сейчас спрятано, не показываем и модели не пересказываем.
    private func isVisible(_ m: Message) -> Bool {
        _ = library.folders
        return !m.pages.contains { library.stored($0).map(library.isSecret) ?? false } && !(m.proposal?.folders ?? []).contains { $0.id.map(library.isSecret(folder:)) ?? false }
    }

    /// История: свежие разговоры впереди.
    var history: [Chat] { chats.filter { $0.messages.contains(where: isVisible) }.sorted { $0.updatedAt > $1.updatedAt } }
    func title(_ chat: Chat) -> String { chat.name ?? chat.messages.first(where: isVisible)?.question.split(whereSeparator: \.isNewline).first.map(String.init) ?? "" }
    /// Название открытого разговора. nil, если он ещё не начат.
    var name: String? { chats.first { $0.id == current }.map(title) }
    func find(_ text: String) -> [Chat] {
        history.filter { chat in
            title(chat).localizedStandardContains(text) || chat.messages.contains { isVisible($0) && ($0.question.localizedStandardContains(text) || $0.answer?.localizedStandardContains(text) == true) }
        }
    }

    func start(in folder: String? = nil) { (current, draft) = (nil, Chat(folderID: folder)) }
    func show(_ chat: String) { if chats.contains(where: { $0.id == chat }) { current = chat } }

    func setFolder(_ id: String?) {
        guard let current else { draft.folderID = id; return }
        change(current) { $0.folderID = id }
        save(current)
    }

    func rename(_ id: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        change(id) { $0.name = name.isEmpty ? nil : String(name.prefix(120)) }
        save(id)
    }

    /// Удаляет разговоры. Пока видно сообщение, их можно вернуть.
    func delete(_ ids: [String]) {
        let gone = chats.filter { ids.contains($0.id) }
        guard !gone.isEmpty, library.write({ for chat in gone { try library.store.deleteChat(chat.id) } }) else { return }
        for chat in gone { tasks.removeValue(forKey: chat.id)?.cancel() }
        chats.removeAll { ids.contains($0.id) }
        if let current, ids.contains(current) { start() }
        library.show(gone.count == 1 ? tr("Разговор удалён") : tr("История чата удалена")) { [self] in
            for var chat in gone {
                chat.stage = nil
                chat.messages.removeAll { $0.answer == nil && $0.error == nil }
                chats.append(chat)
                save(chat.id)
                for message in chat.messages { save(message, in: chat.id) }
            }
        }
    }

    /// Вопросы и ответы, где упомянуты эти закладки: по номеру, адресу, названию или имени сайта.
    private func quoting(_ items: [Bookmark]) -> [String] {
        let ids = Set(items.map(\.id)), marks = items.map { b in (b, [URLTools.key(b.url), b.title].filter { $0.count > 5 }) }
        return chats.flatMap(\.messages).filter { m in
            if !ids.isDisjoint(with: m.pages) { return true }
            let text = ([m.question, m.answer ?? ""] + m.visited + m.finds.flatMap { [$0.title, $0.url] }).joined(separator: "\n")
            return marks.contains { b, marks in marks.contains { text.range(of: $0, options: .caseInsensitive) != nil } || Pointer.isNamed(b, in: text) }
        }.map(\.id.uuidString)
    }

    /// Закладки закрыли паролем: всё, что чат о них говорил, исчезает. Из базы это уже удалено вместе с самими закладками.
    private func forget(_ ids: Set<String>, _ messages: Set<String>) {
        sealed.formUnion(ids)
        for i in chats.indices {
            // Вопрос, на который сейчас идёт ответ, тоже был об этой закладке: отвечать уже некому.
            if chats[i].stage != nil, let last = chats[i].messages.last, messages.contains(last.id.uuidString) {
                tasks.removeValue(forKey: chats[i].id)?.cancel()
                chats[i].stage = nil
            }
            chats[i].messages.removeAll { messages.contains($0.id.uuidString) }
        }
        let empty = Set(chats.filter(\.messages.isEmpty).map(\.id))
        chats.removeAll { empty.contains($0.id) }
        if let current, empty.contains(current) { start() }
    }

    private func change(_ id: String, _ body: (inout Chat) -> Void) { if let i = chats.firstIndex(where: { $0.id == id }) { body(&chats[i]) } }
    private func save(_ id: String) {
        guard let chat = chats.first(where: { $0.id == id }) else { return }
        _ = library.write { try library.store.save(.init(id: chat.id, name: chat.name, folderID: chat.folderID, createdAt: chat.createdAt)) }
    }
    private func save(_ message: Message, in chat: String) {
        _ = library.write { try library.store.saveMessage(message.id.uuidString, in: chat, askedAt: message.asked, message, pages: message.pages) }
    }

    /// Меняет сообщение, в каком бы разговоре оно ни было, и сразу сохраняет.
    func edit(_ id: UUID, _ change: (inout Message) -> Void) {
        for i in chats.indices {
            guard let n = chats[i].messages.firstIndex(where: { $0.id == id }) else { continue }
            change(&chats[i].messages[n])
            return save(chats[i].messages[n], in: chats[i].id)
        }
    }
    func message(_ id: UUID) -> Message? { chats.lazy.compactMap { $0.messages.first { $0.id == id } }.first }

    /// Чем чат занят сейчас. Ответ уже остановили — ничего не меняем.
    func say(_ stage: Stage, in chat: String) { change(chat) { if $0.stage != nil { $0.stage = stage } } }

    // MARK: Вопрос и ответ

    /// Возвращает вопрос, на который не успели ответить: его не придётся набирать заново.
    @discardableResult func stop() -> String? {
        guard let id = current else { return nil }
        tasks.removeValue(forKey: id)?.cancel()
        change(id) { $0.stage = nil }
        guard let last = chat.messages.last, last.answer == nil, last.error == nil else { return nil }
        drop(last, in: id)
        return last.question
    }

    func retry() {
        guard !isWorking, let id = current, let last = chat.messages.last, last.error != nil else { return }
        change(id) { $0.messages.removeLast() }
        _ = library.write { try library.store.deleteMessage(last.id.uuidString) }
        ask(last.question)
    }

    private func drop(_ message: Message, in id: String) {
        change(id) { $0.messages.removeAll { $0.id == message.id } }
        _ = library.write { try library.store.deleteMessage(message.id.uuidString) }
        guard let chat = chats.first(where: { $0.id == id }), chat.messages.isEmpty else { return }
        // Ни одного вопроса не осталось: в истории такому разговору делать нечего.
        chats.removeAll { $0.id == id }
        _ = library.write { try library.store.deleteChat(id) }
        if current == id { start(in: chat.folderID) }
    }

    func ask(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isWorking else { return }
        let earlier = Array(messages.suffix(4)), message = Message(question: question), chat = chat
        if current == nil { chats.append(chat); (current, draft) = (chat.id, Chat()); save(chat.id) }
        change(chat.id) { $0.messages.append(message) }
        save(message, in: chat.id)
        func finish(_ change: (inout Message) -> Void) { edit(message.id, change) }
        let questions = messages.map(\.question), language = AppLanguage.spoken(in: questions)
        // «Да» или «нет» на предложение: здесь модель не нужна.
        if let last = earlier.last, last.proposal?.state == .waiting, let agreed = ChatText.consent(question) {
            if agreed {
                let isDone = apply(last.id)
                finish { $0.answer = isDone ? tr("Готово.", in: language) : tr("Не получилось: закладки или папки уже изменились.", in: language) }
            } else { decline(last.id); finish { $0.answer = tr("Хорошо, ничего не меняю.", in: language) } }
            return
        }
        if URLTools.onlyLinks(question) != nil { show(save(ChatText.links(question), question, language), as: message.id); return }
        // Искать негде, а модель не выбрана: беспокоить некого.
        guard !library.shareable.isEmpty || settings.isReady else {
            finish { $0.answer = emptyAnswer(language) }
            return
        }
        guard settings.isReady else { finish { $0.error = tr("Сначала выбери модель в настройках") }; return }
        change(chat.id) { $0.stage = .reading }
        tasks[chat.id] = Task {
            var result: Result<Reply, any Error>
            do { result = .success(try await answer(question, earlier, AppLanguage.forAnswer(to: questions), language, in: chat)) } catch { result = .failure(error) }
            guard !Task.isCancelled, chats.contains(where: { $0.id == chat.id }) else { return }
            tasks[chat.id] = nil
            change(chat.id) { $0.stage = nil }
            switch result {
            case .success(let reply): show(reply, as: message.id)
            case .failure(let error): finish { $0.error = error.localizedDescription }
            }
        }
    }

    private func show(_ reply: Reply, as id: UUID) {
        guard let i = chats.firstIndex(where: { $0.messages.contains { $0.id == id } }) else { return }
        // Человек уточнил просьбу: прежнее предложение больше не нужно.
        if let new = reply.proposal { for m in chats[i].messages where m.proposal?.state == .waiting && m.proposal?.action.isSame(as: new.action) == true { decline(m.id) } }
        let pages = Set(reply.sources + (reply.proposal.map { $0.bookmarks + $0.places.keys } ?? []))
        // Пока модель отвечала, одну из закладок, которые она видела, закрыли паролем.
        guard pages.union(reply.pages).isDisjoint(with: sealed) else { return edit(id) { $0.error = tr("Пока чат отвечал, папку закрыли паролем. Спроси ещё раз") } }
        edit(id) { ($0.answer, $0.sources, $0.proposal, $0.visited, $0.finds, $0.pages) = (reply.text, reply.sources, reply.proposal, reply.visited, reply.finds, pages.sorted()) }
    }

    private var emptyAnswer: (String) -> String {
        { self.library.bookmarks.isEmpty ? tr("Закладок пока нет. Добавь или импортируй их, и я смогу по ним отвечать.", in: $0) : tr("Все закладки лежат в скрытых папках, а их модель не видит.", in: $0) }
    }

    private func talk(_ earlier: [Message]) -> String {
        earlier.compactMap { m in m.answer.map { "Question: \(m.question.prefix(500))\nAnswer: \($0.prefix(600))" + pages(m) + (m.proposal.map { "\n" + outline($0) } ?? "") } }.joined(separator: "\n\n")
    }

    /// О каких страницах был ответ: без этого модель не понимает, что такое «он» и «этот сайт».
    private func pages(_ m: Message) -> String {
        let shown = m.proposal == nil ? m.sources.prefix(5).compactMap(library.bookmark) : []
        return shown.isEmpty ? "" : "\nPages of this answer: " + shown.map { "«\($0.title.prefix(80))» (\($0.host))" }.joined(separator: ", ")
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

    /// Закладки, по которым отвечает чат: все или только из выбранной папки.
    private func pool(_ chat: Chat) -> [Bookmark] {
        guard let folder = folder(of: chat) else { return library.shareable }
        return library.shareable.filter { folder.rule?.matches($0, inside: library.isInside) ?? library.isInside($0, folder.id) }
    }

    private func answer(_ question: String, _ earlier: [Message], _ language: String, _ code: String, in chat: Chat) async throws -> Reply {
        let client = AIClient(settings: settings), pool = pool(chat), folder = folder(of: chat)
        let talk = [talk(earlier), "Question: \(question.prefix(4000))"].filter { !$0.isEmpty }.joined(separator: "\n\n"), known = Set(pool.map(\.id))
        // О чём говорили в последний раз. Ответ без закладок темы не меняет.
        let shown = (earlier.last { !$0.sources.isEmpty }?.sources ?? []).filter(known.contains).compactMap(library.bookmark)
        let pointed = Pointer.places(in: question, count: shown.count, language: AppLanguage.spoken(in: earlier.map(\.question) + [question])).map { shown[$0] }
        let counts = folder == nil ? library.shareableTags : pool.reduce(into: [:]) { counts, b in for tag in b.tags { counts[tag, default: 0] += 1 } }
        let tags = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(120).map(\.key)
        var plan = AIFormat.SearchPlan()
        do {
            plan = try await client.ask(AIFormat.SearchPlan.self, system: AIFormat.searchPrompt(tags: tags, today: today),
                                        user: talk, name: "search", schema: AIFormat.searchSchema)
        } catch let error as AIError where error.skips {} // Модель ответила невнятно: ищем просто по словам вопроса.
        let kind = plan.action.settled(in: question)
        let r = Request(kind: kind, question: question, earlier: earlier, plan: plan, client: client, language: code, spoken: language, chat: chat.id, pool: pool, folder: folder, talk: talk)
        if kind != .answer, !kind.needsBookmarks || !pool.isEmpty, let reply = try await perform(r) { return reply }
        guard !pool.isEmpty else { return Reply(folder.map { tr("В папке «\($0.name)» пока нет закладок.", in: code) } ?? emptyAnswer(code)) }
        if !pointed.isEmpty, let reply = try await discuss(pointed, .pointed, r, isSure: true) { return reply }
        if let (subject, isSure) = subject(r, shown), let reply = try await discuss(subject, .followUp, r, isSure: isSure) { return reply }
        // Модель любит переносить даты из прошлого вопроса, поэтому верим ей, только если о времени спросили сейчас.
        let period = TimePhrase.period(in: question) ?? (TimePhrase.mentionsTime(question) ? plan.period() : nil)
        // Спросили только о днях: слова модель придумала, и по ним ничего бы не нашлось.
        let isOnlyTime = period != nil && SearchTools.topic(question).isEmpty
        let words = isOnlyTime ? [] : plan.words.prefix(10).filter { $0.count > 1 }, stems = SearchTools.words(question)
        // Темы в вопросе нет, а тег модель всё равно назвала: берём его, только если он есть в вопросе.
        let chosen = TagTools.clean(plan.tags).filter { tag in tags.contains(tag) && (!words.isEmpty || stems.contains { $0.count > 2 && tag.contains($0) }) }
        let choice = library.choose(for: question, words: words, tags: chosen, period: period, earlier: shown.map(\.id), among: pool)
        // Что за эти дни пусто, Mewshelf знает точно. Модель здесь выдумывает, поэтому отвечаем сами.
        if let period, choice.reason == .emptyPeriod { return Reply(Self.nothing(period, choice, in: code)) }
        let found = try await reply(r, choice, period, earlier: earlier)
        // Спросили о названном сайте, а в сохранённом тексте ответа нет: смотрим на нём самом.
        let named = found.found || period != nil ? [] : pool.filter { Pointer.isNamed($0, in: question) }
        return named.count == 1 ? try await check(named, r, instead: found) : found
    }

    /// О каких закладках идёт разговор. nil — тема новая, искать надо по всей библиотеке. isSure: на прошлый ответ указали прямо.
    private func subject(_ r: Request, _ shown: [Bookmark]) -> ([Bookmark], isSure: Bool)? {
        guard !shown.isEmpty, !Pointer.leaves(r.question), TimePhrase.period(in: r.question) == nil else { return nil }
        let named = r.pool.filter { Pointer.isNamed($0, in: r.question) }, here = named.filter { b in shown.contains { $0.id == b.id } }
        guard here.count == named.count else { return nil }
        if !here.isEmpty { return (here, Pointer.goesOn(r.question)) }
        if Pointer.goesOn(r.question) { return (shown, true) }
        guard r.plan.same else { return nil }
        // Модель решила, что тема прежняя. Но если слова вопроса есть только в названиях и тегах других закладок, тема новая.
        let words = SearchTools.topic(r.question), ids = Set(shown.map(\.id))
        func has(_ b: Bookmark, _ word: String) -> Bool { ([b.title] + b.tags).contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
        let isElsewhere = words.contains { w in
            r.pool.contains { !ids.contains($0.id) && has($0, w) } && !shown.contains { has($0, w) || library.pageText($0.id).range(of: w, options: .caseInsensitive) != nil }
        }
        return isElsewhere ? nil : (shown, false)
    }

    /// Разговор о закладках из прошлого ответа. Если в сохранённом ответа нет, Mewshelf смотрит на самом сайте. nil — стоит поискать по всей библиотеке.
    private func discuss(_ pages: [Bookmark], _ reason: Library.Choice.Reason, _ r: Request, isSure: Bool) async throws -> Reply? {
        if Material.isPageItself(r.question) { return Reply(pages.count == 1 ? tr("Вот ссылка.", in: r.language) : tr("Вот ссылки.", in: r.language), pages.prefix(12).map(\.id)) }
        let choice = Library.Choice(pages: Array(pages.prefix(12)), reason: reason, total: pages.count)
        // Просят ссылку или картинку, а у этой страницы Mewshelf их ещё не собирала.
        if pages.count == 1, !Material.asked(in: r.question).isEmpty, library.materials(pages[0].id) == nil { return try await check(pages, r) }
        let answer = try await reply(r, choice, earlier: Array(r.earlier.suffix(2)))
        if answer.found { return answer }
        guard isSure else { return nil }
        return pages.count == 1 ? try await check(pages, r, instead: answer) : answer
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

    func reply(_ r: Request, _ choice: Library.Choice, _ period: Range<Date>? = nil, earlier: [Message] = [], fresh: [String: String] = [:], materials: [Material]? = nil, note: String = "") async throws -> Reply {
        // Спросили про дни или про одну закладку: сводка с самыми старыми и новыми только сбивает модель.
        let isNarrow = [.pointed, .followUp, .visited].contains(choice.reason), named = period == nil && !isNarrow ? extremes(r.pool).filter { b in !choice.pages.contains { $0.id == b.id } } : []
        let asked = Material.asked(in: r.question), topic = foreign(Material.topic(r.question), to: choice.pages)
        let wanted = foreign(r.plan.words, to: choice.pages)
        let offered = asked.isEmpty ? [] : Material.ranked(materials ?? choice.pages.prefix(4).flatMap { library.materials($0.id) ?? [] }, asked, topic + wanted, limit: 24)
        let list = offered.enumerated().map { "Item \($0 + 1) (\($1.kind.rawValue)): \($1.title)" + ($1.url.isEmpty ? "" : " — \(URLTools.host($1.url))\((URL(string: $1.url)?.path() ?? "").prefix(80))") }.joined(separator: "\n")
        // Если не поместилось, пробуем ещё раз с короткими кусочками страниц.
        for budget in [settings.preset.budget, settings.preset.budget / 3] {
            let user = [talk(earlier), isNarrow ? "" : overview(named, r), intro(choice, period), entries(choice.pages, r.question, max(1000, budget - list.count), fresh, isNarrow ? r.plan.words : [], isNarrow: isNarrow),
                        list.isEmpty ? "" : "Found on the site:\n" + list, "Question: \(r.question.prefix(4000))\nAnswer in \(r.spoken)." + note].filter { !$0.isEmpty }.joined(separator: "\n\n")
            do {
                let result = try await r.client.ask(AIFormat.Answer.self, system: AIFormat.answerPrompt(language: r.spoken, today: today, date: Self.long(.now, r.language), withMaterials: !offered.isEmpty), user: user,
                                                    name: "answer", schema: AIFormat.answerSchema(withMaterials: !offered.isEmpty))
                var text = result.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                func again(_ note: String) async throws -> Reply { try await reply(r, choice, period, earlier: earlier, fresh: fresh, materials: materials, note: "\n" + note) }
                // Кавычка внутри ответа иногда обрывает его на полуслове: «Вот подробности о».
                if Self.isCut(text), note.isEmpty { return try await again("Never use the \" character inside the answer.") }
                guard !text.isEmpty else { throw AIError(tr("Модель вернула пустой ответ"), skips: true) }
                // Небольшие модели переписывают начало прошлого ответа. Человек его уже читал.
                if !Self.asksAgain(r.question, r.earlier.map(\.question)) {
                    let rest = Self.withoutRepeats(text, r.earlier.compactMap(\.answer), titles: choice.pages.map(\.title))
                    if rest.isEmpty, note.isEmpty { return try await again("The person has already read exactly this answer. Tell something new from the data, or say that there is nothing more.") }
                    if !rest.isEmpty { text = rest }
                }
                var sources = Self.sources(of: text, numbers: result.sources.filter { $0 <= choice.pages.count }, pages: choice.pages + named)
                // Тема разговора не теряется, даже если модель не сказала, о какой странице речь.
                if sources.isEmpty, isNarrow { sources = choice.pages.prefix(3).map(\.id) }
                var finds = (result.found ? result.show : []).filter { offered.indices.contains($0 - 1) }.map { offered[$0 - 1] }
                if finds.isEmpty, isNarrow { finds = Material.best(offered, topic: topic, words: wanted) }
                var seen = Set<String>()
                finds = Array(finds.filter { seen.insert($0.id).inserted }.prefix(6))
                // Модель не заметила того, что нашлось по словам: её «не нашлось» рядом с карточками только запутает.
                if !result.found, !finds.isEmpty { text = tr("Вот что есть на странице.", in: r.language) }
                let pages = choice.pages.map(\.id) + named.map(\.id) + r.earlier.flatMap(\.sources)
                return Reply(Self.withoutNumbers(Self.withoutStrange(text, known: user), materials: offered), sources, finds: finds, pages: pages, found: result.found || !finds.isEmpty)
            } catch let error as AIHTTPError where error.isTooLong && budget == settings.preset.budget { continue }
        }
        throw AIError(tr("Модель вернула пустой ответ"))
    }

    /// Слова, которых нет в названии самих страниц. Остальные подошли бы почти ко всему на сайте.
    func foreign(_ words: [String], to pages: [Bookmark]) -> [String] {
        words.filter { word in
            let stems = SearchTools.words(word)
            return !pages.contains { b in ([b.title, b.url] + b.tags).contains { text in stems.contains { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } } }
        }
    }

    /// Адреса, которых не было в данных, модель придумала: такие из ответа убираем.
    static func withoutStrange(_ text: String, known: String) -> String {
        guard let pattern = try? NSRegularExpression(pattern: #"\s?\(?https?://[^\s<>"«»“”)]+\)?"#) else { return text }
        var result = text
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            if !known.contains(text[range].trimmingCharacters(in: CharacterSet(charactersIn: " \n.,;:!?()"))) { result.removeSubrange(range) }
        }
        return result
    }

    /// Просят повторить: тот же вопрос или «ещё раз».
    static func asksAgain(_ question: String, _ earlier: [String]) -> Bool {
        func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        return earlier.map(plain).contains(plain(question)) || question.range(of: #"повтор|ещ[её] раз|ще раз|\brepeat|\bagain\b|再说|重复|\brepite|\botra vez\b|\bde nuevo\b|\bwiederhol|\bnoch ?(?:ein)?mal\b|\brép[eéè]t|\bencore une fois|\bà nouveau\b|\bponovi|\bjo[šs] jednom|\bopet\b|\bponovo\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Убирает из начала ответа предложения, которые человек уже читал. Пусто, если нового нет совсем.
    static func withoutRepeats(_ text: String, _ earlier: [String], titles: [String] = []) -> String {
        func words(_ s: some StringProtocol) -> Set<String> { Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)) }
        func sentences(_ s: String) -> [Range<String.Index>] {
            var parts: [Range<String.Index>] = []
            // Точка бывает и внутри названия страницы: там предложение не кончается.
            let whole = titles.compactMap { s.range(of: $0) }
            var start = s.startIndex
            s.enumerateSubstrings(in: s.startIndex..., options: .bySentences) { _, range, _, _ in
                guard !whole.contains(where: { $0.lowerBound < range.upperBound && range.upperBound < $0.upperBound }) || range.upperBound == s.endIndex else { return }
                parts.append(start..<range.upperBound)
                start = range.upperBound
            }
            return parts
        }
        let known = earlier.flatMap { old in sentences(old).map { words(old[$0]) } }.filter { $0.count > 4 }
        var start = text.startIndex
        for range in sentences(text) {
            let now = words(text[range])
            // Строки списка и короткие фразы повторяться могут: «Да, есть».
            guard now.count > 4, !text[range].hasPrefix("-"), known.contains(where: { Double($0.intersection(now).count) >= 0.8 * Double(max($0.count, now.count)) }) else { break }
            start = range.upperBound
        }
        return text[start...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Номера закладок человеку ни о чём не говорят: «[1]», «(Source 2)». Годы в скобках не трогаем.
    static func withoutNumbers(_ text: String, materials: [Material] = []) -> String {
        var text = text
        if let pattern = try? NSRegularExpression(pattern: #"(?i)(?<!\p{L})(?:items?|materials?|матеріал\p{L}*|материал\p{L}*|材料|elementos?|material(?:es|ien)|éléments?|elementi?|stavk[aeu]|materijal\p{L}*) ?№?(\d+)"#) {
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let range = Range(match.range, in: text), let digits = Range(match.range(at: 1), in: text), let n = Int(text[digits]), materials.indices.contains(n - 1) else { continue }
                text.replaceSubrange(range, with: "«\(materials[n - 1].title.prefix(60))»")
            }
        }
        return text.replacingOccurrences(of: #" ?(\[\d+(, ?\d+)*\]|\((?i:sources?|bookmarks?|источники?|джерел[оа]|закладк[аи]|fuentes?|marcador(?:es)?|quellen?|lesezeichen|signets?|izvor[ia]?|obeleživač[ia]?) ?№?\d+(, ?\d+)*\))"#, with: "", options: .regularExpression)
    }

    static func isCut(_ text: String) -> Bool {
        guard text.count < 80, !text.contains("\n"), let last = text.split(whereSeparator: \.isWhitespace).last, text.contains(" ") else { return false }
        return text.hasSuffix(":") || (last.count <= 3 && last.allSatisfy { $0.isLetter && $0.isLowercase })
    }

    /// Модель путает номера, а названия пишет верно. Поэтому показываем страницы, которые названы в ответе, а номерам верим, если не названа ни одна.
    static func sources(of answer: String, numbers: [Int], pages: [Bookmark]) -> [String] {
        func place(_ text: String) -> Int? { answer.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]).map { answer.distance(from: answer.startIndex, to: $0.lowerBound) } }
        let named = pages.compactMap { b -> (Int, String)? in
            // У страниц GitHub название начинается одинаково, поэтому их узнаём по имени проекта.
            let short = b.title.replacingOccurrences(of: #" [-–—|·:] .*$|: .*$"#, with: "", options: .regularExpression)
            let names = [b.title] + (URLTools.isShared(b.host) ? Pointer.names(of: b) : short.count > 2 ? [short] : [])
            return names.lazy.compactMap(place).first.map { ($0, b.id) }
        }.sorted { $0.0 < $1.0 }.map(\.1)
        // Перечислено несколько страниц: порядок должен быть как в тексте, иначе «вторая» окажется не той.
        if named.count > 1 { return Array(named.prefix(12)) }
        let counted = numbers.filter { pages.indices.contains($0 - 1) }.map { pages[$0 - 1] }.filter { b in
            named.isEmpty || b.title.split { !$0.isLetter && !$0.isNumber }.first.map { $0.count > 2 && place(String($0)) != nil } == true
        }.map(\.id)
        var seen = Set<String>()
        return Array((named + counted).filter { seen.insert($0).inserted }.prefix(12))
    }

    /// Две самые старые и две самые новые: они названы в сводке, значит, могут попасть и в ответ.
    private func extremes(_ pool: [Bookmark]) -> [Bookmark] {
        let items = pool.sorted { $0.createdAt < $1.createdAt }
        return items.count > 4 ? Array(items.prefix(2) + items.suffix(2)) : items
    }

    /// Сводка отвечает на вопросы, которые не про страницы: сколько закладок, какие есть папки, что сохранено последним.
    private func overview(_ named: [Bookmark], _ r: Request) -> String {
        let items = r.pool, calendar = Calendar.current, start = calendar.startOfDay(for: .now)
        func since(_ days: Int) -> Int { let edge = calendar.date(byAdding: .day, value: 1 - days, to: start) ?? start; return items.count { $0.createdAt >= edge } }
        let inside = r.folder.map { library.subtree($0.id) }
        let folders = library.plainRows.filter { !library.isSecret(folder: $0.id) && inside?.contains($0.id) != false }.prefix(40).map { "\(library.path($0.id)) (\(library.count(in: $0.folder)))" }
        let counts: [String: Int] = items.reduce(into: [:]) { counts, b in for tag in b.tags { counts[tag, default: 0] += 1 } }
        let tags = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(30).map { "\($0.key) (\($0.value))" }
        func list(_ some: some Sequence<Bookmark>) -> String { some.map { "\($0.title.prefix(60)) (\(Self.day($0.createdAt)))" }.joined(separator: "; ") }
        let dates = named.isEmpty ? "" : " Saved today: \(since(1)), in the last 7 days: \(since(7)), in the last 30 days: \(since(30))."
        let edges = named.isEmpty ? "" : "\nThe oldest: \(list(named.prefix(2))). The newest: \(list(named.suffix(2).reversed()))."
        return """
        \(r.folder.map { "The person chose the folder «\(library.path($0.id))» for this chat, so you see only it" } ?? "The whole library"): \(items.count) bookmarks.\(dates) \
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
        case .followUp: "The person goes on about \(choice.pages.prefix(5).map { "«\($0.title.prefix(150))»" }.joined(separator: ", ")) from your previous answer. Words like «it», «there» and «this site» mean \(shown == 1 ? "this page" : "these pages"). The person knows that it is saved, so do not say that again: start with what is new. Answer only from the data below. If the answer is not there, set \"found\" to false and say that this page does not tell it."
        case .visited: "The person asked to look at \(shown == 1 ? "this site" : "these sites") again. Below is the text that is there right now, opened a moment ago. Answer only from it. If the answer is not there, say that this page does not have it."
        case .newest: "No bookmark matches the words of the question. Here are the newest ones. If they do not answer the question, say that nothing was found."
        }
    }

    private func entries(_ pages: [Bookmark], _ question: String, _ budget: Int, _ fresh: [String: String] = [:], _ extra: [String] = [], isNarrow: Bool = false) -> String {
        let words = SearchTools.words(question), share = max(200, budget / max(pages.count, 1))
        return pages.enumerated().map { i, b in
            // Страницу открыли заново: сохранённый текст и прежние пометки о ней уже не нужны.
            if let now = fresh[b.id] { return "Bookmark \(i + 1)\nTitle: \(b.title.prefix(150))\nSite: \(b.host)\nText right now: \(ChatText.excerpt(now, words: words + extra, limit: share))" }
            let text = library.pageText(b.id)
            // О странице спросили прямо: даём столько текста, сколько поместится, и места со словами вопроса.
            let start = isNarrow ? ChatText.excerpt(text, words: words + extra, limit: max(500, share - 1500)) : String(text.prefix(min(max(700, share / 2), 4000)))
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

/// Читаем с запасом: разговор, сохранённый другой версией Mewshelf, не должен пропасть из-за одного незнакомого поля.
extension Assistant.Message: Codable {
    private enum Key: String, CodingKey { case id, question, asked, answer, error, sources, proposal, visited, finds, pages }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func get<T: Decodable>(_ key: Key, _ empty: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? empty }
        func maybe<T: Decodable>(_ key: Key) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        self.init(question: try c.decode(String.self, forKey: .question))
        (id, asked, answer, error) = (try c.decode(UUID.self, forKey: .id), get(.asked, .now), maybe(.answer), maybe(.error))
        (sources, proposal, visited, finds, pages) = (get(.sources, []), maybe(.proposal), get(.visited, []), get(.finds, []), get(.pages, []))
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id); try c.encode(question, forKey: .question); try c.encode(asked, forKey: .asked)
        try c.encodeIfPresent(answer, forKey: .answer); try c.encodeIfPresent(error, forKey: .error); try c.encodeIfPresent(proposal, forKey: .proposal)
        if !sources.isEmpty { try c.encode(sources, forKey: .sources) }
        if !visited.isEmpty { try c.encode(visited, forKey: .visited) }
        if !finds.isEmpty { try c.encode(finds, forKey: .finds) }
        if !pages.isEmpty { try c.encode(pages, forKey: .pages) }
    }
}
