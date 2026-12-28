import CryptoKit
import Foundation

/// Сравнивает закладки браузера и Mewshelf с тем, что было после прошлой синхронизации, и решает, что куда перенести.
/// Правило одно: побеждает та сторона, где что-то изменилось. Если изменились обе, папки складываются, а название берётся из Mewshelf.
enum BrowserMerge {
    struct Remote: Decodable, Equatable {
        var id: String
        var url: String
        var title: String
        /// Названия папок без корневых: «Панель закладок» и «Другие закладки» папками не считаем.
        var path: [String]
        /// bar, other или mobile. Из панели закладок Mewshelf ничего не забирает сам.
        var root: String
        /// Миллисекунды с 1970 года.
        var added: Double?
        var tags: [String]?
        /// Адрес, каким его хранит сам браузер. В url лежит адрес, приведённый к общему виду.
        var original: String?
    }

    struct Local {
        var id: String
        var url: String
        var title: String
        var paths: [[String]]
    }

    /// Как закладка выглядела с обеих сторон в прошлый раз.
    struct State: Codable, Equatable {
        var paths: [[String]]
        var local: String
        var remote: String
        /// Номера в браузере: по ним видно, что у закладки поменяли адрес, а не удалили её.
        var ids: [String]?
    }

    struct Command: Encodable, Equatable {
        var op: String
        var id: String?
        var url: String?
        var title: String?
        var path: [String]?
    }

    struct Change { var id: String; var title: String?; var paths: [[String]]? }

    struct Plan {
        var added: [BookmarkFile.Item] = []
        var changed: [Change] = []
        var deleted: [String] = []
        var renamed: [(path: [String], name: String)] = []
        /// Закладки, у которых в браузере поменяли адрес.
        var readdressed: [(id: String, url: String)] = []
        var commands: [Command] = []
        var states: [String: State] = [:]
        /// Что исчезло в браузере и что исчезло в Mewshelf: по этим числам видно, не случилось ли беды.
        var goneRemotely: Set<String> = []
        var goneLocally: Set<String> = []
        var isEmpty: Bool { added.isEmpty && changed.isEmpty && deleted.isEmpty && renamed.isEmpty && readdressed.isEmpty }
    }

    /// mirrors: менять и браузер, и Mewshelf. Без него новые закладки только приходят в Mewshelf.
    /// renamesFolders: браузер умеет переименовать папку целиком. Иначе закладки переезжают в новую по одной.
    static func plan(remote: [Remote], local: [Local], states old: [String: State], mirrors: Bool, renamesFolders: Bool = false, isHidden: (String) -> Bool = { _ in false }) -> Plan {
        var plan = Plan(), local = local
        // Ключи могли быть записаны прежней версией Mewshelf, по другим правилам.
        var states = Dictionary(old.map { (URLTools.key($0), $1) }, uniquingKeysWith: { a, _ in a })
        for i in local.indices { local[i].title = oneLine(local[i].title) }
        // Одинаковые папки с разным регистром считаем одной и пишем так, как в Mewshelf.
        var spelling: [[String]: [String]] = [:]
        for path in local.flatMap(\.paths) { for n in path.indices { spelling[path[...n].map { $0.lowercased() }] = Array(path[...n]) } }
        var remote = remote.compactMap { item -> Remote? in
            guard let url = URLTools.normalize(item.url) else { return nil }
            var item = item
            (item.original, item.url, item.title) = (item.url, url, oneLine(item.title))
            for n in item.path.indices.reversed() { if let known = spelling[item.path[...n].map { $0.lowercased() }] { item.path.replaceSubrange(...n, with: known); break } }
            return item
        }
        var remotes = Dictionary(grouping: remote) { URLTools.key($0.url) }
        // Папки, которые браузер ещё только переименует: пока не подтвердил, помним прежнее состояние.
        var unconfirmed: [String: State] = [:]
        if mirrors {
            plan.readdressed = readdress(remotes, &states, &local, isHidden)
            var paths = local.map(\.paths)
            plan.renamed = renames(remotes.mapValues { $0.map(\.path) }, &states, &paths)
            for i in local.indices { local[i].paths = paths[i] }
            if renamesFolders {
                let before = states, now = Dictionary(local.map { (URLTools.key($0.url), $0.paths) }, uniquingKeysWith: { a, _ in a })
                var paths = remote.map { [$0.path] }
                plan.commands = renames(now, &states, &paths).map { Command(op: "rename", title: $0.name, path: $0.path) }
                for i in remote.indices { remote[i].path = paths[i][0] }
                if !plan.commands.isEmpty { remotes = Dictionary(grouping: remote) { URLTools.key($0.url) } }
                unconfirmed = before.filter { states[$0.key] != $0.value }
            }
        }
        let locals = Dictionary(local.map { (URLTools.key($0.url), $0) }, uniquingKeysWith: { a, _ in a })

        for key in Set(remotes.keys).union(locals.keys).sorted() {
            let state = states[key], there = remotes[key] ?? []
            // За одной закладкой Mewshelf могут стоять несколько в браузере, с разными названиями. Смотрим на ту же, что и в прошлый раз.
            switch (there.first { $0.title == state?.remote } ?? there.first, locals[key]) {
            case (let first?, let here?):
                guard mirrors else {
                    plan.states[key] = state ?? State(paths: here.paths, local: here.title, remote: first.title)
                    plan.states[key]!.ids = there.map(\.id)
                    continue
                }
                let before = plan.commands.count
                let paths = merge(here.paths, there.map(\.path).filter { !$0.isEmpty }, state?.paths ?? [])
                place(there, at: paths, url: here.url, title: here.title, &plan)
                var change = Change(id: here.id, title: nil, paths: Set(paths) == Set(here.paths) ? nil : paths), title = here.title, theirs = first.title
                if let state {
                    if here.title != oneLine(state.local) {
                        // Соседнюю закладку, которую в браузере назвали по-своему, не переименовываем.
                        for item in there where item.title != here.title && (item.id == first.id || item.original == first.original || [state.local, state.remote].contains(item.title)) {
                            plan.commands.append(Command(op: "title", id: item.id, title: here.title))
                        }
                        theirs = here.title
                    } else if first.title != oneLine(state.remote), !first.title.isEmpty {
                        change.title = first.title == here.title ? nil : first.title
                        title = first.title
                    }
                }
                if change.title != nil || change.paths != nil { plan.changed.append(change) }
                // Пока браузер не подтвердил изменения, помним прежнее состояние: оборванная синхронизация просто повторится.
                plan.states[key] = plan.commands.count == before ? unconfirmed[key] ?? State(paths: paths, local: title, remote: theirs, ids: there.map(\.id)) : unconfirmed[key] ?? state
            case (let first?, nil):
                if var state, !mirrors { state.ids = there.map(\.id); plan.states[key] = state; continue }
                let hidden = isHidden(first.url)
                // Удалили в Mewshelf, но в браузере с тех пор поменяли: изменённое важнее удалённого.
                if let state, hidden || first.title == oneLine(state.remote) && same(there.map(\.path).filter { !$0.isEmpty }, state.paths) {
                    plan.goneLocally.insert(key)
                    plan.commands += there.map { Command(op: "remove", id: $0.id) }
                    plan.states[key] = unconfirmed[key] ?? state
                } else if !hidden {
                    var paths: [[String]] = []
                    for item in there where !paths.contains(item.path) { paths.append(item.path) }
                    if paths.count > 1 { paths.removeAll(where: \.isEmpty) }
                    let title = first.title.isEmpty ? URLTools.host(first.url) : first.title
                    plan.added += paths.map {
                        BookmarkFile.Item(url: first.url, title: title, path: $0, tags: first.tags ?? [], summary: "", createdAt: first.added.map { Date(timeIntervalSince1970: $0 / 1000) })
                    }
                    plan.states[key] = State(paths: paths.filter { !$0.isEmpty }, local: title, remote: first.title, ids: there.map(\.id))
                }
            case (nil, let here?):
                guard mirrors else { continue }
                if let state, here.title == oneLine(state.local), same(here.paths, state.paths) {
                    plan.goneRemotely.insert(key)
                    plan.deleted.append(here.id)
                } else {
                    // Новая в Mewshelf или изменённая после того, как её удалили в браузере.
                    place([], at: here.paths, url: here.url, title: here.title, &plan)
                    plan.states[key] = unconfirmed[key] ?? state
                }
            case (nil, nil): break
            }
        }
        return plan
    }

    // MARK: Закрытое паролем

    /// Метки, по которым закладку узнают без адреса: её номера в браузере, вне его они ничего не значат.
    /// Если номера неизвестны, до следующего обмена помним отпечаток адреса. Адрес из него не прочитать, но догадку проверить можно, поэтому при первой встрече его сменит номер.
    /// salt одна на все отпечатки, сделанные за раз: тогда каждый адрес из браузера достаточно посчитать однажды.
    static func marks(_ ids: [String], for key: String, salt: String) -> [String] {
        // У закладки Safari без номера на его месте стоит сам адрес.
        let ids = ids.filter { !$0.contains("/") }
        return ids.isEmpty ? [imprint(key, salt)] : ids
    }

    /// Какие из этих адресов уже отмечены, и какой меткой.
    static func found(_ keys: Set<String>, in marks: some Sequence<String>) -> [String: String] {
        let marks = Set(marks), salts = Set(marks.filter { $0.contains("#") }.map { String($0.prefix { $0 != "#" }) })
        return keys.reduce(into: [:]) { found, key in if let mark = salts.lazy.map({ imprint(key, $0) }).first(where: marks.contains) { found[key] = mark } }
    }

    private static func imprint(_ key: String, _ salt: String) -> String { "\(salt)#" + Data(SHA256.hash(data: Data((salt + key).utf8))).base64EncodedString() }

    /// Откладывает закладки браузера, которые в Mewshelf лежат под паролем. Обычному сравнению их не показываем: оно приняло бы их за новые или за пропавшие и вернуло бы открытыми.
    /// marks: метки и нужно ли убрать закладку из браузера. locked: ключи адресов из папок, открытых прямо сейчас. isKnown: есть ли адрес среди обычных закладок, тогда он общий, как все.
    static func setAside(_ remote: [Remote], marks old: [String: Bool], locked: Set<String>, isKnown: (String) -> Bool) -> (rest: [Remote], marks: [String: Bool], commands: [Command]) {
        guard !old.isEmpty || !locked.isEmpty else { return (remote, [:], []) }
        let keys = remote.map { URLTools.normalize($0.url).map(URLTools.key) }, salt = UUID().uuidString
        let salts = Set(old.keys.filter { $0.contains("#") }.map { String($0.prefix { $0 != "#" }) })
        var closed = Set<String>(), marks: [String: Bool] = [:], commands: [Command] = []
        for (key, places) in Dictionary(grouping: remote.indices, by: { keys[$0] }) {
            guard let key, !isKnown(key) else { continue }
            let ids = places.map { remote[$0].id }
            let found = ids.compactMap { old[$0] } + salts.compactMap { old[imprint(key, $0)] }
            guard !found.isEmpty || locked.contains(key) else { continue }
            closed.insert(key)
            // Страницу могли сохранить в браузере ещё раз. Метки того, чего в браузере больше нет, забываем.
            for mark in Self.marks(ids, for: key, salt: salt) { marks[mark] = found.contains(true) }
            if found.contains(true) { commands += ids.map { Command(op: "remove", id: $0) } }
        }
        return (zip(remote, keys).filter { !closed.contains($1 ?? "") }.map(\.0), marks, commands)
    }

    /// Переносы строк в названии браузер заменяет пробелами.
    private static func oneLine(_ title: String) -> String { title.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    private static func same(_ a: [[String]], _ b: [[String]]) -> Bool {
        func plain(_ paths: [[String]]) -> Set<[String]> { Set(paths.map { $0.map { $0.lowercased() } }) }
        return plain(a) == plain(b)
    }

    private static func merge(_ here: [[String]], _ there: [[String]], _ before: [[String]]) -> [[String]] {
        var result = here.filter { there.contains($0) || !before.contains($0) }
        for path in there where !result.contains(path) && !here.contains(path) && !before.contains(path) { result.append(path) }
        return result
    }

    /// Команды браузеру, после которых закладка окажется ровно в этих папках.
    private static func place(_ there: [Remote], at paths: [[String]], url: String, title: String, _ plan: inout Plan) {
        guard !there.isEmpty else {
            plan.commands += (paths.isEmpty ? [[]] : paths).map { Command(op: "create", url: url, title: title, path: $0) }
            return
        }
        var extra = there.filter { !$0.path.isEmpty && !paths.contains($0.path) }
        var loose = there.filter { $0.path.isEmpty && $0.root == "other" }
        var kept = Set(there.filter { $0.path.isEmpty || paths.contains($0.path) }.map(\.original))
        func move(_ item: Remote, _ path: [String]) {
            plan.commands.append(Command(op: "move", id: item.id, path: path))
            kept.insert(item.original)
        }
        for path in paths where !there.contains(where: { $0.path == path }) {
            if !extra.isEmpty { move(extra.removeFirst(), path) }
            else if !loose.isEmpty { move(loose.removeFirst(), path) }
            else { plan.commands.append(Command(op: "create", url: url, title: title, path: path)) }
        }
        if paths.isEmpty, !extra.isEmpty, !there.contains(where: \.path.isEmpty) { move(extra.removeFirst(), []) }
        for item in extra {
            // Удаляем только точный повтор. Ссылка на другое место той же страницы переезжает вместе со всеми.
            if kept.contains(item.original) { plan.commands.append(Command(op: "remove", id: item.id)) } else { move(item, paths.first ?? []) }
        }
    }

    /// У закладки в браузере поменяли адрес: в Mewshelf меняем его же, а теги, заметка и папки остаются.
    private static func readdress(_ remotes: [String: [Remote]], _ states: inout [String: State], _ local: inout [Local], _ isHidden: (String) -> Bool) -> [(id: String, url: String)] {
        let known = Set(local.map { URLTools.key($0.url) })
        var byID: [String: String] = [:], byPage: [String: String] = [:]
        for (key, items) in remotes where states[key] == nil && !known.contains(key) {
            for item in items { byID[item.id] = key }
            // Прежние версии Mewshelf отбрасывали всё после решётки и склеивали разные чаты и таблицы в одну закладку.
            if let url = items.first?.url, let mark = url.firstIndex(of: "#") { let page = URLTools.key(String(url[..<mark])); byPage[page] = min(byPage[page] ?? key, key) }
        }
        guard !byID.isEmpty else { return [] }
        var result: [(id: String, url: String)] = []
        for i in local.indices {
            let key = URLTools.key(local[i].url)
            guard let state = states[key], remotes[key] == nil, let new = state.ids?.compactMap({ byID[$0] }).first ?? byPage[key],
                  states[new] == nil, let url = remotes[new]?.first?.url, !isHidden(url) else { continue }
            local[i].url = url
            (states[key], states[new]) = (nil, state)
            result.append((local[i].id, url))
        }
        return result
    }

    /// Папку переименовали на одной стороне, если все её закладки оказались там в соседней папке с новым именем.
    /// Тогда на другой стороне меняем только имя: значок, цвет, описание и место папки остаются.
    /// now: папки закладок там, где переименовали. other: папки закладок на другой стороне.
    private static func renames(_ now: [String: [[String]]], _ states: inout [String: State], _ other: inout [[[String]]]) -> [(path: [String], name: String)] {
        func prefixes(_ paths: some Sequence<[String]>) -> Set<[String]> { Set(paths.flatMap { path in path.indices.map { Array(path[...$0]) } }) }
        let there = prefixes(now.values.joined())
        var result: [(path: [String], name: String)] = []
        for path in prefixes(states.values.flatMap(\.paths)).subtracting(there).sorted(by: { ($0.count, $0.joined()) < ($1.count, $1.joined()) }) {
            let here = prefixes(other.joined())
            guard here.contains(path) else { continue }
            var names: Set<String>?
            for (key, state) in states {
                // Удалённые закладки ничего не говорят о новом имени.
                guard let places = now[key] else { continue }
                for old in state.paths where old.starts(with: path) {
                    let found = places.filter { $0.count == old.count && $0.starts(with: path.dropLast()) && $0.dropFirst(path.count).elementsEqual(old.dropFirst(path.count)) }
                    let options = Set(found.map { $0[path.count - 1] })
                    names = names?.intersection(options) ?? options
                }
            }
            guard let names, names.count == 1, let name = names.first else { continue }
            let new = Array(path.dropLast()) + [name]
            guard !here.contains(new) else { continue }
            func renamed(_ paths: [[String]]) -> [[String]] { paths.map { $0.starts(with: path) ? new + Array($0.dropFirst(path.count)) : $0 } }
            for key in states.keys { states[key]!.paths = renamed(states[key]!.paths) }
            for i in other.indices { other[i] = renamed(other[i]) }
            result.append((path, name))
        }
        return result
    }
}
