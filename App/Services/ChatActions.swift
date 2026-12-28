import AppKit
import Foundation

/// Просьбы из чата: создать папки, разложить закладки, поставить теги и так далее.
/// Модель только понимает, о чём речь. Меняет библиотеку Mewshelf и лишь после согласия человека.
extension Assistant {
    struct Reply {
        var text: String, sources: [String] = []
        var proposal: Proposal?
        /// Страницы, которые открывали заново ради этого ответа.
        var visited: [String] = []
        var finds: [Material] = []
        /// Закладки, которые видела модель.
        var pages: [String] = []
        /// Нашёлся ли ответ в том, что показали модели.
        var found = true
        init(_ text: String, _ sources: [String] = [], proposal: Proposal? = nil, visited: [String] = [], finds: [Material] = [], pages: [String] = [], found: Bool = true) {
            (self.text, self.sources, self.proposal, self.visited, self.finds, self.pages, self.found) = (text, sources, proposal, visited, finds, pages, found)
        }
        init(_ pair: (String, [String])) { (text, sources) = pair }
    }

    /// Всё, что нужно знать о просьбе. language — код языка разговора, spoken — как его назвать модели.
    struct Request {
        let kind: ChatKind, question: String, earlier: [Message], plan: AIFormat.SearchPlan, client: AIClient, language: String, spoken: String
        /// Разговор, закладки, по которым он отвечает, и его папка.
        let chat: String, pool: [Bookmark], folder: Folder?
        /// Прошлые вопросы вместе с этой просьбой.
        var talk = ""
        var previous: [String] {
            guard let last = earlier.last else { return [] }
            return last.proposal.map(\.bookmarks).flatMap { $0.isEmpty ? nil : $0 } ?? last.sources
        }
    }

    // MARK: Что предложить

    /// nil означает, что просьбы всё-таки нет и на сообщение надо просто ответить.
    func perform(_ r: Request) async throws -> Reply? {
        switch r.kind {
        case .answer: nil
        case .createFolders: try await create(r)
        case .renameFolder: try await rename(r)
        case .moveFolder: try await nest(r)
        case .deleteFolder: try await deleteFolders(r)
        case .saveLink: save(ChatText.links(r.question), r.question, r.language)
        default: try await handle(r)
        }
    }

    /// Папки, которые можно показать модели: скрытые не показываем, даже если они сейчас открыты.
    private func shelf(smart: Bool = false) -> (paths: [String], ids: [String: String]) {
        let rows = (smart ? library.rows() : library.plainRows).filter { !library.isSecret(folder: $0.id) }.prefix(150)
        let pairs = rows.map { (library.path($0.id), $0.id) }, ids = Dictionary(pairs, uniquingKeysWith: { a, _ in a })
        return (TagTools.unique(pairs.map(\.0)), ids)
    }

    private func act(_ r: Request, _ request: (String, [String: Any]), _ user: String? = nil) async throws -> AIFormat.Act {
        try await r.client.ask(AIFormat.Act.self, system: request.0, user: user ?? r.talk, name: "action", schema: request.1)
    }

    private static func clean(_ name: String?) -> String? {
        name.map { String($0.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60)) }.flatMap { $0.isEmpty || $0.lowercased() == "null" ? nil : $0 }
    }

    private func create(_ r: Request) async throws -> Reply {
        let example = tr("Напиши, как назвать папку. Например: «Создай папку Рецепты с подпапками».", in: r.language)
        let isCorrection = r.earlier.last?.proposal?.action == .create
        guard isCorrection || ChatText.namesSomething(r.question) else { return Reply(example) }
        let shelf = shelf(), answer = try await act(r, AIFormat.createRequest(folders: shelf.paths, language: r.spoken))
        var spots: [Proposal.Spot] = []
        for tree in answer.trees.prefix(20) {
            guard let name = Self.clean(tree.name) else { continue }
            let outer = tree.inside.flatMap { shelf.ids[$0] }.map(library.names) ?? []
            // Человек поправил прошлое предложение: папка остаётся там, где её предложили.
            let before = isCorrection ? r.earlier.last?.proposal?.folders.first { $0.path.last?.lowercased() == name.lowercased() }?.path : nil
            // «Дизайн» внутри «Дизайна»: модель назвала внешнюю папку ещё раз.
            let base = before ?? (outer.last?.lowercased() == name.lowercased() ? outer : outer + [name])
            for path in [base] + tree.subfolders.prefix(20).compactMap(Self.clean).map({ base + [$0] }) {
                let spot = Proposal.Spot(id: library.findFolder(path), path: path)
                if !spots.contains(where: { $0.path.map { $0.lowercased() } == path.map { $0.lowercased() } }) { spots.append(spot) }
            }
        }
        guard !spots.isEmpty else { return Reply(example) }
        guard let first = spots.first(where: { $0.id == nil }) else { return Reply(tr("Такая папка уже есть: \(spots.map { $0.path.joined(separator: " / ") }.joined(separator: ", "))", in: r.language)) }
        let isSingle = spots.count { $0.id == nil } == 1
        return Reply(isSingle ? tr("Создать папку «\(first.path.last ?? "")»?", in: r.language) : tr("Создать такие папки?", in: r.language), proposal: Proposal(action: .create, folders: spots))
    }

    private func missing(_ r: Request) -> Reply { Reply(tr("Не нашёл такой папки.", in: r.language)) }

    private func rename(_ r: Request) async throws -> Reply {
        let shelf = shelf(smart: true), answer = try await act(r, AIFormat.renameRequest(folders: shelf.paths))
        guard let id = answer.folder.flatMap({ shelf.ids[$0] }), let folder = library.folder(id) else { return missing(r) }
        guard let name = ChatText.newName(Self.clean(answer.name), in: r.question), name != folder.name else { return Reply(tr("Напиши новое название для папки «\(folder.name)».", in: r.language)) }
        return Reply(tr("Переименовать папку «\(folder.name)» в «\(name)»?", in: r.language), proposal: Proposal(action: .rename(id, to: name)))
    }

    private func nest(_ r: Request) async throws -> Reply {
        let shelf = shelf(), answer = try await act(r, AIFormat.nestRequest(folders: shelf.paths))
        guard let id = answer.folder.flatMap({ shelf.ids[$0] }), let folder = library.folder(id) else {
            // Речь о закладках, а не о самой папке.
            return library.shareable.isEmpty ? missing(r) : try await handle(Request(kind: .sortBookmarks, question: r.question, earlier: r.earlier, plan: r.plan, client: r.client, language: r.language, spoken: r.spoken, chat: r.chat, pool: r.pool, folder: r.folder, talk: r.talk))
        }
        // Папка уже лежит там, куда её просят переложить: значит, её хотят вынести.
        var into = answer.into.flatMap { shelf.ids[$0] }
        if into == folder.parentID || into == id { into = nil }
        if let into, library.subtree(id).contains(into) { return Reply(tr("Папку нельзя положить внутрь самой себя.", in: r.language)) }
        guard into != folder.parentID else { return Reply(tr("Папка «\(folder.name)» уже лежит отдельно.", in: r.language)) }
        let text = into.flatMap(library.folder).map { tr("Переложить папку «\(folder.name)» в «\($0.name)»?", in: r.language) } ?? tr("Вынести папку «\(folder.name)» из «\(library.folder(folder.parentID)?.name ?? "")»?", in: r.language)
        return Reply(text, proposal: Proposal(action: .nest(id, into: into)))
    }

    private func deleteFolders(_ r: Request) async throws -> Reply {
        let shelf = shelf(smart: true), answer = try await act(r, AIFormat.deleteRequest(folders: shelf.paths))
        let named = answer.names.compactMap { shelf.ids[$0] }
        // Подпапки уходят вместе с внешней, отдельно их называть не нужно.
        let roots = TagTools.unique(named).filter { id in !named.contains { $0 != id && library.subtree($0).contains(id) } }
        guard let first = roots.first.flatMap(library.folder) else { return missing(r) }
        let gone = Set(roots.flatMap(library.subtree)), inside = library.shareable.count { $0.folderIDs.contains(where: gone.contains) }
        let spots = library.rows().filter { gone.contains($0.id) && !library.isSecret(folder: $0.id) }.map { Proposal.Spot(id: $0.id, path: library.names($0.id)) }
        let start = roots.count == 1 ? tr("Удалить папку «\(first.name)»?", in: r.language) : tr("Удалить эти папки?", in: r.language)
        let end = inside > 0 ? tr("Закладки из неё останутся в Mewshelf: \(inside).", in: r.language) : tr("Закладок внутри нет.", in: r.language)
        return Reply(start + " " + end, proposal: Proposal(action: .deleteFolders, folders: spots))
    }

    /// Ссылка в сообщении: модель для этого не нужна.
    func save(_ links: [String], _ question: String, _ language: String) -> Reply {
        let known = links.compactMap(library.existing).filter { !library.isSecret($0) && !library.isLocked($0.id) }, new = links.filter { library.existing($0) == nil }
        guard !new.isEmpty else { return Reply(known.isEmpty ? tr("Такая закладка уже есть", in: language) : tr("Эта ссылка уже сохранена.", in: language), known.map(\.id)) }
        // Папку берём, только если она названа в сообщении.
        let words = question.lowercased(), rows = library.plainRows.filter { !library.isSecret(folder: $0.id) && $0.folder.name.count > 1 && words.contains($0.folder.name.lowercased()) }
        let folder = ChatText.mentionsFolder(question) ? rows.max { $0.folder.name.count < $1.folder.name.count }?.folder : nil
        let text = folder.map { tr("Сохранить в папку «\($0.name)»?", in: language) } ?? (new.count == 1 ? tr("Сохранить эту ссылку?", in: language) : tr("Сохранить эти ссылки?", in: language))
        return Reply(text, proposal: Proposal(action: .save(new), folders: folder.map { [.init(id: $0.id, path: library.names($0.id))] } ?? []))
    }

    // MARK: Просьбы о закладках

    private func handle(_ r: Request) async throws -> Reply {
        let nothing = Reply(tr("Не нашёл подходящих закладок.", in: r.language)), shelf = shelf(smart: r.kind != .sortBookmarks)
        // «Напомни завтра» говорит о напоминании, а не о дне, когда закладку сохранили.
        let period = r.kind == .setReminder ? nil : TimePhrase.period(in: r.question) ?? (TimePhrase.mentionsTime(r.question) ? r.plan.period() : nil)
        let base = period.map { p in r.pool.filter { p.contains($0.createdAt) } } ?? r.pool
        guard !base.isEmpty else { return nothing }
        let shown = r.previous.compactMap { id in r.pool.first { $0.id == id } }
        var pointed = Pointer.places(in: r.question, count: shown.count, language: r.language).map { shown[$0] }
        // «Открой его» после разговора об одной закладке: гадать не о чем.
        if pointed.isEmpty, shown.count == 1, Pointer.isOne(r.question), !ChatText.mentionsFolder(r.question) || r.kind == .sortBookmarks { pointed = shown }
        let known = library.shareableTags, tags = TagTools.clean(r.plan.tags).filter { known[$0] != nil }
        let found = library.choose(for: r.question, words: Array(r.plan.words.prefix(10)).filter { $0.count > 1 }, tags: tags, period: period, earlier: r.previous, among: r.pool, limit: 30)
        let pages = !pointed.isEmpty ? pointed : period == nil ? found.pages : found.pages.filter { b in base.contains { $0.id == b.id } }
        let lines = pages.enumerated().map { i, b in
            "\(i + 1). \(b.title.prefix(90)) — \(b.host)" + (b.tags.isEmpty ? "" : " — tags: \(b.tags.prefix(6).joined(separator: ", "))") + (b.folderIDs.isEmpty ? " — in no folder" : " — in \(b.folderIDs.map(library.path).joined(separator: "; "))")
        }.joined(separator: "\n")
        let now = Date.now, days = (1...7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: now) }.map { Self.day($0, "EEEE yyyy-MM-dd") }.joined(separator: ", ")
        let answer = try await act(r, AIFormat.pickRequest(r.kind, folders: shelf.paths, bookmarks: lines, now: Self.day(now, "EEEE, yyyy-MM-dd HH:mm"), days: days))
        let items = pointed.isEmpty ? chosen(answer, r, pages: pages, base: base, shown: shown, folders: shelf.ids) : pointed
        guard !items.isEmpty else { return nothing }
        let ids = items.map(\.id)
        func suggest(_ text: String, _ action: Proposal.Action, _ some: [Bookmark]) -> Reply {
            some.isEmpty ? Reply(tr("Так уже и есть, менять нечего.", in: r.language), Array(ids.prefix(5))) : Reply(text, proposal: Proposal(action: action, bookmarks: some.map(\.id)))
        }

        switch r.kind {
        case .checkSite: return try await check(Array(items.prefix(3)), r)
        case .sortBookmarks:
            let target = answer.to_folder.flatMap { shelf.ids[$0] }.map { Proposal.Spot(id: $0, path: library.names($0)) } ?? Self.clean(answer.to_new).map { Proposal.Spot(id: library.findFolder([$0]), path: [$0]) }
            guard let target else { return try await sort(items, r) }
            var reply = suggest(tr("Переложить в «\(target.path.last ?? "")»?", in: r.language), .sort, items.filter { target.id == nil || $0.folderIDs != [target.id!] })
            for id in reply.proposal?.bookmarks ?? [] { reply.proposal?.places[id] = target }
            return reply
        case .changeTags:
            let add = TagTools.clean(answer.tags_add), remove = TagTools.clean(answer.tags_remove).filter { !add.contains($0) }
            guard !add.isEmpty || !remove.isEmpty else { return Reply(tr("Напиши, какой тег добавить или убрать.", in: r.language)) }
            let changed = items.filter { b in add.contains { !b.tags.contains($0) } || remove.contains { b.tags.contains($0) } }
            let text = [add.isEmpty ? nil : tr("Добавить теги: \(add.joined(separator: ", "))?", in: r.language), remove.isEmpty ? nil : tr("Убрать теги: \(remove.joined(separator: ", "))?", in: r.language)].compactMap { $0 }.joined(separator: " ")
            return suggest(text, .tags(add: add, remove: remove), changed)
        case .markRead:
            let read = !answer.unread
            return suggest(read ? tr("Отметить прочитанными?", in: r.language) : tr("Отметить непрочитанными?", in: r.language), .read(read), items.filter { ($0.readAt != nil) != read })
        case .setReminder:
            guard let when = answer.when else {
                let planned = items.filter { $0.remindAt != nil }
                return planned.isEmpty && !ChatText.cancels(r.question) ? Reply(tr("Напиши, когда напомнить. Например: «завтра в 9».", in: r.language)) : suggest(tr("Убрать напоминание?", in: r.language), .remind(nil), planned)
            }
            guard let date = Self.moment(when), date > .now else { return Reply(tr("Напиши, когда напомнить. Например: «завтра в 9».", in: r.language)) }
            let text = date.formatted(Date.FormatStyle(locale: Locale(identifier: r.language)).weekday(.wide).day().month(.wide).hour().minute())
            return suggest(tr("Напомнить: \(text)?", in: r.language), .remind(date), items)
        case .deleteBookmarks: return suggest(items.count == 1 ? tr("Удалить эту закладку?", in: r.language) : tr("Удалить эти закладки: \(items.count)?", in: r.language), .delete, items)
        case .copyLinks:
            // Библиотеку это не меняет, поэтому не переспрашиваем.
            board.clearContents()
            board.setString(items.map(\.url).joined(separator: "\n"), forType: .string)
            return Reply(items.count == 1 ? tr("Ссылка скопирована.", in: r.language) : tr("Ссылки скопированы: \(items.count).", in: r.language), Array(ids.prefix(12)))
        default:
            guard items.count > 1 else { open(items); return Reply(tr("Открываю в браузере.", in: r.language), ids) }
            return suggest(tr("Открыть эти сайты?", in: r.language), .open, Array(items.prefix(20)))
        }
    }

    /// Какие закладки имела в виду модель. Номерам верим больше, чем догадке «всё из папки», если о папке не сказано.
    private func chosen(_ a: AIFormat.Act, _ r: Request, pages: [Bookmark], base: [Bookmark], shown: [Bookmark], folders: [String: String]) -> [Bookmark] {
        var seen = Set<Int>()
        let numbered = a.numbers.filter { pages.indices.contains($0 - 1) && seen.insert($0).inserted }.map { pages[$0 - 1] }
        let folder = a.from_folder.flatMap { folders[$0] }.flatMap(library.folder), tag = a.tag.flatMap(TagTools.clean)
        switch a.chosen {
        case "all": return base
        case "no_folder": return base.filter(\.folderIDs.isEmpty)
        // «Пометь всё непрочитанным»: речь обо всех, а не о тех, что и так не прочитаны.
        case "unread": return r.kind == .markRead && a.unread ? base : base.filter { $0.readAt == nil }
        case "read": return r.kind == .markRead && !a.unread ? base : base.filter { $0.readAt != nil }
        case "broken": return base.filter { $0.linkError != nil }
        case "previous" where !shown.isEmpty: return shown
        case "folder" where folder != nil && (numbered.isEmpty || ChatText.mentionsFolder(r.question) || r.question.localizedCaseInsensitiveContains(folder!.name)):
            return base.filter { folder!.rule?.matches($0, inside: library.isInside) ?? library.isInside($0, folder!.id) }
        case "tag" where tag != nil && (numbered.isEmpty || ChatText.mentionsTag(r.question)):
            return base.filter { $0.tags.contains { TagTools.isInside($0, tag!) } }
        default: return numbered
        }
    }

    static func moment(_ text: String) -> Date? {
        let parts = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard parts.count >= 3, (2000...2200).contains(parts[0]) else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts.count > 3 ? parts[3] : 9, minute: parts.count > 4 ? parts[4] : 0))
    }

    /// Каждой закладке своя папка. Показываем только то, что изменится.
    private func sort(_ items: [Bookmark], _ r: Request) async throws -> Reply {
        // Что лежит сразу в нескольких папках, человек разложил так нарочно.
        let queue = Array(items.filter { $0.folderIDs.count < 2 }.sorted { $0.folderIDs.count < $1.folderIDs.count }.prefix(120)), size = 20
        var proposal = Proposal(action: .sort), fresh: [String] = []
        for start in stride(from: 0, to: queue.count, by: size) {
            if queue.count > size { say(.sorting(start, queue.count), in: r.chat) }
            let part = Array(queue[start..<min(start + size, queue.count)])
            let rows = library.plainRows.filter { !library.isSecret(folder: $0.id) }.prefix(150), shelf = shelf()
            let folders = shelf.paths.map { path in (path, rows.first { $0.id == shelf.ids[path] }?.folder.details ?? "") } + fresh.map { ($0, "") }
            let user = part.enumerated().map { i, b in
                "Bookmark \(i + 1): \(b.title.prefix(120)) — \(b.host)" + (b.tags.isEmpty ? "" : " — tags: \(b.tags.prefix(8).joined(separator: ", "))") + (b.summary.isEmpty ? "" : " — \(b.summary.prefix(160))") + (b.folderIDs.first.map { " — now in: \(library.path($0))" } ?? " — now in no folder")
            }.joined(separator: "\n")
            let answer = try await act(r, AIFormat.placeRequest(folders: folders, language: r.spoken, wish: r.question, rules: String(settings.rules.trimmingCharacters(in: .whitespacesAndNewlines).prefix(800))), user)
            for place in answer.places where part.indices.contains(place.bookmark - 1) {
                let b = part[place.bookmark - 1]
                guard proposal.places[b.id] == nil else { continue }
                var spot: Proposal.Spot?
                if let path = place.folder, let id = shelf.ids[path] { spot = .init(id: id, path: library.names(id)) }
                else if let name = Self.clean(place.folder.flatMap { fresh.contains($0) ? $0 : nil } ?? place.new_folder), b.folderIDs.isEmpty {
                    spot = .init(id: library.findFolder([name]), path: [name])
                    if spot?.id == nil, !fresh.contains(name) { fresh.append(name) }
                }
                guard let spot, spot.id == nil || b.folderIDs != [spot.id!] else { continue }
                proposal.bookmarks.append(b.id)
                proposal.places[b.id] = spot
            }
        }
        guard !proposal.isEmpty else { return Reply(tr("Закладки уже лежат на своих местах.", in: r.language)) }
        return Reply(tr("Разложить так?", in: r.language), proposal: proposal)
    }

    // MARK: Заново на сайт

    /// Открывает сохранённые сайты и отвечает только по тому, что на них сейчас. instead: что ответить, если сайт не открылся.
    func check(_ items: [Bookmark], _ r: Request, instead: Reply? = nil) async throws -> Reply {
        var fresh: [String: String] = [:], materials: [Material] = [], visited: [String] = [], failure = ""
        let words = SearchTools.topic(r.question) + r.plan.words, asked = Material.asked(in: r.question), topic = foreign(Material.topic(r.question), to: items)
        let wanted = foreign(r.plan.words, to: items)
        func hasFind() -> Bool { !Material.best(Material.ranked(materials, asked, topic + wanted, limit: 24), topic: topic, words: wanted).isEmpty }
        for b in items {
            say(.opening(b.host), in: r.chat)
            do {
                let page = try await visit(b.url)
                guard !page.text.isEmpty || !page.materials.isEmpty else { throw AIError(tr("На странице нет текста")) }
                visited.append(b.url)
                library.setMaterials(page.materials, for: b.id)
                materials += page.materials
                var texts = [(b.url, page.text)], links = page.links
                // Один сайт: ответ может быть на соседних его страницах, например с ценами. Дальше двух не идём и за сайт не выходим.
                while items.count == 1, texts.count < 3, !hasFind(), let next = await nextPage(texts, links, b, words, r) {
                    say(.opening(b.host), in: r.chat)
                    links.removeAll { URLTools.key($0.url) == URLTools.key(next) }
                    guard let inner = try? await visit(next), !inner.text.isEmpty, inner.url.isEmpty || URLTools.isSameSite(inner.url, as: b.url) else { continue }
                    visited.append(next)
                    texts.append((next, inner.text))
                    materials += inner.materials.map { var m = $0; m.page = next; return m }
                    links += inner.links.filter { link in !texts.contains { URLTools.key($0.0) == URLTools.key(link.url) } && !links.contains { $0.url == link.url } }
                }
                let share = settings.preset.budget / (texts.count + 1)
                fresh[b.id] = texts.count == 1 ? page.text : texts.reversed().map { "Page \($0.0):\n\(ChatText.excerpt($0.1, words: words, limit: share))" }.joined(separator: "\n\n")
            } catch is CancellationError { throw CancellationError() } catch { failure = trStored(error.localizedDescription) }
        }
        say(.reading, in: r.chat)
        let opened = items.filter { fresh[$0.id] != nil }, isOpen = !opened.isEmpty
        if !isOpen, let instead { return instead }
        let choice = Library.Choice(pages: isOpen ? opened : items, reason: isOpen ? .visited : .pointed, total: items.count)
        var answer = try await reply(r, choice, fresh: fresh, materials: isOpen ? materials : nil)
        answer.sources = answer.sources.isEmpty ? choice.pages.map(\.id) : answer.sources
        answer.visited = visited
        // Просили показать, а на сайте этого нет: говорим прямо и называем, где смотрели.
        if isOpen, !answer.found, !asked.isEmpty, items.count == 1 { answer.text = tr("На сайте \(items[0].host) этого не нашлось.", in: r.language) }
        if !isOpen { answer.text = tr("Сайт сейчас не открылся: \(failure). Отвечаю по сохранённому тексту.", in: r.language) + "\n\n" + answer.text }
        return answer
    }

    private func nextPage(_ texts: [(String, String)], _ all: [SitePage.Link], _ b: Bookmark, _ words: [String], _ r: Request) async -> String? {
        let links = all.filter { link in URLTools.isSameSite(link.url, as: b.url) && !texts.contains { URLTools.key($0.0) == URLTools.key(link.url) } }.prefix(60)
        guard !links.isEmpty, let last = texts.last else { return nil }
        let list = links.enumerated().map { "\($0 + 1). \($1.title.prefix(60)) — \((URL(string: $1.url)?.path() ?? "").prefix(80))" }.joined(separator: "\n")
        let user = "Question: \(r.question.prefix(1000))\n\nText of the page:\n\(ChatText.excerpt(last.1, words: words, limit: min(6000, settings.preset.budget / 2)))\n\nLinks:\n\(list)"
        guard let answer = try? await act(r, AIFormat.linkRequest, user), !answer.answered, let n = answer.link, links.indices.contains(n - 1) else { return nil }
        return links[n - 1].url
    }

    // MARK: Согласие

    func skip(_ change: (inout Proposal) -> Void, in id: UUID) {
        edit(id) { m in
            guard m.proposal?.state == .waiting else { return }
            change(&m.proposal!)
            if m.proposal!.isEmpty { m.proposal!.state = .declined }
        }
    }

    func decline(_ id: UUID) { edit(id) { if $0.proposal?.state == .waiting { $0.proposal?.state = .declined } } }

    /// Делает то, на что человек согласился. Пока он думал, закладки и папки могли измениться: чего уже нет, пропускаем.
    @discardableResult
    func apply(_ id: UUID) -> Bool {
        let earlier = library.toast?.id
        guard let p = message(id)?.proposal, p.state == .waiting, carryOut(p) else { return false }
        // Новые закладки из этого сообщения тоже могут потом уйти в папку с паролем.
        var added: [String] = []
        if case .save(let links) = p.action { added = links.compactMap { library.existing($0)?.id } }
        edit(id) { $0.proposal?.state = .done; $0.pages += added }
        // У сообщения, которое висело раньше, своя кнопка «Отменить»: к этой просьбе она не относится.
        if library.toast?.id != earlier { library.afterUndo { [weak self] in self?.edit(id) { $0.proposal?.state = .undone } } }
        return true
    }

    private func carryOut(_ p: Proposal) -> Bool {
        let ids = p.bookmarks.filter { library.bookmark($0) != nil }
        switch p.action {
        case .create:
            guard library.makeFolders(p.folders.filter { $0.id == nil }.map(\.path)) else { return false }
            onFolders(p.folders.compactMap { $0.path.count > 1 ? library.findFolder(Array($0.path.dropLast())) : nil })
            return true
        case .deleteFolders: return library.deleteFolders(p.folders.compactMap(\.id))
        case .rename(let folder, let name): return library.rename(folder, to: name)
        case .nest(let folder, let into):
            guard library.nest(folder, into: into) else { return false }
            if let into { onFolders([into]) }
            return true
        case .sort: return library.sort(ids.compactMap { id in p.places[id].map { (id, $0.id, $0.path) } })
        case .tags(let add, let remove):
            return library.edit(ids, tr("Теги изменены")) { b in
                b.tags = b.tags.filter { !remove.contains($0) } + add.filter { !b.tags.contains($0) }
                b.suggestion?.tags.removeAll(where: b.tags.contains)
                if b.suggestion?.isEmpty == true { b.suggestion = nil }
            }
        case .read(let read): return library.edit(ids, read ? tr("Отмечено прочитанным") : tr("Отмечено непрочитанным")) { if ($0.readAt != nil) != read { $0.readAt = read ? .now : nil } }
        case .remind(let date):
            guard !ids.isEmpty else { return false }
            library.remind(ids, at: date)
            if date != nil { onRemind() }
            return true
        case .delete:
            guard !ids.isEmpty else { return false }
            library.delete(Set(ids))
            return true
        case .open: open(ids.compactMap(library.bookmark)); return true
        case .save(let links):
            let result = library.add(links, folderID: p.folders.first?.id)
            return !result.added.isEmpty || !result.known.isEmpty
        }
    }
}

/// Текст страницы и ссылки с неё.
struct SitePage: Sendable {
    struct Link: Sendable { var title: String, url: String }
    var text: String, links: [Link] = [], materials: [Material] = []
    /// Адрес, на котором страница оказалась после всех переходов.
    var url = ""
}
