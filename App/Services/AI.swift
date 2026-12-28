import Foundation
import Observation
import Security

@Observable
final class AISettings {
    @ObservationIgnored private let defaults: UserDefaults
    var preset: AIPreset { didSet { defaults.set(preset.rawValue, forKey: "ai.preset"); load() } }
    var customURL: String { didSet { defaults.set(customURL, forKey: "ai.customURL") } }
    /// Можно ли модели придумывать теги, которых у человека ещё нет.
    var allowNewTags: Bool { didSet { defaults.set(allowNewTags, forKey: "ai.newTags") } }
    /// Правила своими словами, например «всё про работу помечай тегом работа».
    var rules: String { didSet { defaults.set(rules, forKey: "ai.rules") } }
    var automatic: Bool { didSet { defaults.set(automatic, forKey: "ai.automatic") } }
    var model = "" { didSet { defaults.set(model, forKey: "ai.model.\(preset.rawValue)") } }
    private(set) var hasKey = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preset = AIPreset(rawValue: defaults.string(forKey: "ai.preset") ?? "") ?? .ollama
        customURL = defaults.string(forKey: "ai.customURL") ?? ""
        automatic = defaults.object(forKey: "ai.automatic") as? Bool ?? true
        allowNewTags = defaults.object(forKey: "ai.newTags") as? Bool ?? true
        rules = defaults.string(forKey: "ai.rules") ?? ""
        load()
    }

    private func load() {
        model = defaults.string(forKey: "ai.model.\(preset.rawValue)") ?? ""
        hasKey = preset.kind == .api && Keychain.read(preset.rawValue) != nil
    }

    /// Программы с подпиской сами знают свою модель по умолчанию.
    var isReady: Bool { preset.kind == .cli || (!model.isEmpty && baseURL != nil && (!preset.needsKey || hasKey)) }

    /// Ключ и содержимое страниц не должны уходить по открытому http, кроме этого Mac.
    var baseURL: URL? {
        let text = (preset.baseURL ?? customURL).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), let host = url.host() else { return nil }
        return url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)) ? url : nil
    }

    func setKey(_ key: String) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try Keychain.write(key.isEmpty ? nil : key, account: preset.rawValue)
        hasKey = !key.isEmpty
    }

    var key: String? { preset.kind == .api ? Keychain.read(preset.rawValue) : nil }
}

enum Keychain {
    private static func query(_ account: String, _ service: String = Home.id) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    static func read(_ account: String) -> String? {
        if let value = value(account, Home.id) { return value }
        // Ключ мог остаться под прежним именем программы.
        guard let value = value(account, Home.oldID) else { return nil }
        try? write(value, account: account)
        return value
    }

    private static func value(_ account: String, _ service: String) -> String? {
        var item: CFTypeRef?
        let request = query(account, service).merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String?, account: String) throws {
        for service in [Home.id, Home.oldID] { SecItemDelete(query(account, service) as CFDictionary) }
        guard let value else { return }
        let status = SecItemAdd(query(account).merging([kSecValueData as String: Data(value.utf8)]) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw SQLiteError(message: tr("Связка ключей не сохранила ключ (\(Int(status)))")) }
    }
}

/// Спрашивает модель там, где выбрал человек: по адресу сервиса или через программу.
struct AIClient {
    let settings: AISettings

    func models() async throws -> [AIModel] {
        if settings.preset.kind == .cli { return try await CommandLineTool.models(settings.preset) }
        return try AIWire.models(from: await send(AIWire.modelsPath(settings.preset), key: settings.key, timeout: 15))
    }

    /// Проверяет ключ до того, как он попадёт в Связку ключей.
    func verify(_ key: String) async throws {
        do { _ = try await send(settings.preset.checkPath, key: key, timeout: 15) }
        catch let error as AIHTTPError where settings.preset == .custom && !error.badKey {} // У своего сервиса списка моделей может не быть.
    }

    func ask<T: Decodable>(_ type: T.Type, system: String, user: String, name: String, schema: [String: Any]) async throws -> T {
        let preset = settings.preset
        if preset.kind == .cli {
            return try AIFormat.decode(type, from: try await CommandLineTool.ask(preset, model: settings.model, prompt: system + "\n\n" + user, schema: schema))
        }
        let bodies = try AIWire.bodies(preset, model: settings.model, system: system, user: user, name: name, schema: schema), key = settings.key
        for body in bodies.dropLast() {
            do { return try AIFormat.decode(type, from: AIWire.text(preset, from: await send(AIWire.path(preset), body: body, key: key))) }
            catch let error as AIHTTPError where [400, 404, 422, 500].contains(error.status) && !error.badKey && !error.isTooLong { continue }
        }
        return try AIFormat.decode(type, from: AIWire.text(preset, from: await send(AIWire.path(preset), body: bodies.last!, key: key)))
    }

    private func send(_ path: String, body: [String: Any]? = nil, key: String?, timeout: TimeInterval = 180) async throws -> Data {
        guard let base = settings.baseURL else { throw AIError(tr("Укажи адрес, который начинается с https://")) }
        var url = base.appending(path: path)
        if settings.preset == .claude, path == "models" { url.append(queryItems: [URLQueryItem(name: "limit", value: "1000")]) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Mewshelf/\(About.version)", forHTTPHeaderField: "User-Agent")
        for (name, value) in AIWire.headers(settings.preset, key: key) { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Порядок полей всегда один: модель заполняет ответ в том порядке, в каком они описаны.
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        }
        var pauses: [Double] = body == nil ? [] : [5, 20]
        while true {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let http = response as? HTTPURLResponse
                guard let status = http?.statusCode, !(200..<300).contains(status) else { return data }
                let error = AIHTTPError(status: status, message: AIWire.message(from: data))
                if status == 404, settings.preset == .ollama, body != nil { throw AIError(tr("В Ollama нет модели \(settings.model). Выбери другую в настройках")) }
                guard error.isBusy, !pauses.isEmpty else { throw error }
                // Сервис просит подождать: ждём, сколько он сказал, но не дольше минуты.
                let pause = pauses.removeFirst()
                try await Task.sleep(for: .seconds(min(http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? pause, 60)))
            } catch let error as URLError {
                switch error.code {
                case .cannotConnectToHost where settings.preset.kind == .local: throw AIError(tr("\(settings.preset.name) не запущена"))
                case .timedOut: throw AIError(tr("Модель не ответила вовремя"))
                default: throw AIError(tr("Нет связи с сервисом. \(error.localizedDescription)"))
                }
            }
        }
    }
}

/// Разбирает закладки пачками и складывает предложения в раздел «На проверку».
@Observable
final class Organizer {
    private(set) var active: Set<String> = []
    private(set) var pending: [String] = []
    private(set) var lastError: String?
    let settings: AISettings
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var running = false

    init(library: Library, settings: AISettings) {
        self.library = library
        self.settings = settings
    }

    var remaining: Int { pending.count + active.count }
    func isWorking(_ id: String) -> Bool { active.contains(id) || pending.contains(id) }
    func clearError() { lastError = nil }
    func stop() { pending = [] }

    func add(_ ids: some Sequence<String>) {
        guard settings.isReady else { lastError = tr("Сначала выбери модель в настройках"); return }
        let known = ids.filter { library.bookmark($0) != nil }, open = known.filter { !isSecret($0) }
        lastError = open.isEmpty && !known.isEmpty ? tr("Закладки из скрытых папок модель не видит") : nil
        for id in open where !isWorking(id) { pending.append(id) }
        guard !running else { return }
        Task { await work() }
    }

    private func isSecret(_ id: String) -> Bool { library.bookmark(id).map(library.isSecret) ?? true }

    private func work() async {
        guard !running else { return }
        running = true
        while !pending.isEmpty {
            let ids = pending.prefix(settings.preset.batchSize)
            pending.removeFirst(ids.count)
            let bookmarks = ids.filter { !isSecret($0) }.compactMap(library.bookmark)
            guard !bookmarks.isEmpty else { continue }
            active = Set(bookmarks.map(\.id))
            do {
                try await organize(bookmarks)
            } catch {
                // Если сервис недоступен, остальные закладки тоже не разобрать.
                lastError = error.localizedDescription
                pending = []
            }
            active = []
        }
        running = false
    }

    private func organize(_ bookmarks: [Bookmark]) async throws {
        // Скрытые папки, их теги и закладки модели не показываем, даже если они сейчас открыты.
        let rows = library.plainRows.filter { !library.isSecret(folder: $0.id) }, ids = Set(bookmarks.map(\.id))
        let paths = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, library.path($0.id)) })
        let tags = library.shareableTags.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(80).map { ($0.key, $0.value) }
        let examples = library.shareable.filter { !ids.contains($0.id) && !$0.tags.isEmpty && $0.suggestion == nil }.prefix(10)
        let system = AIFormat.organizePrompt(
            folders: rows.map { (paths[$0.id]!, $0.folder.details) }, tags: tags, examples: Array(examples), folderNames: paths, language: AppLanguage.forModel,
            allowNewTags: settings.allowNewTags, rules: String(settings.rules.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1500)), count: bookmarks.count)
        let texts = bookmarks.map { library.pageText($0.id) }
        let pages = zip(bookmarks, texts).map { b, text in
            "URL: \(b.url)\nTitle: \(b.title)\nDescription: \(b.summary)\nText: \(text.prefix(bookmarks.count == 1 ? 4000 : 2500))"
        }
        let client = AIClient(settings: settings)
        guard bookmarks.count > 1 else {
            do {
                let answer = try await client.ask(AIFormat.Organized.self, system: system, user: pages[0], name: "bookmark", schema: AIFormat.organizeSchema)
                apply(answer, to: bookmarks[0], folderIDs: rows.map(\.id), hasText: !texts[0].isEmpty)
            } catch let error as AIError where error.skips { lastError = error.localizedDescription }
            return
        }
        var left = bookmarks
        do {
            let user = pages.enumerated().map { "Bookmark \($0 + 1)\n\($1)" }.joined(separator: "\n\n")
            let answer = try await client.ask(AIFormat.Batch.self, system: system, user: user, name: "bookmarks", schema: AIFormat.batchSchema)
            for item in answer.items where bookmarks.indices.contains(item.n - 1) {
                let bookmark = bookmarks[item.n - 1]
                guard left.contains(where: { $0.id == bookmark.id }) else { continue }
                apply(item.organized, to: bookmark, folderIDs: rows.map(\.id), hasText: !texts[item.n - 1].isEmpty)
                left.removeAll { $0.id == bookmark.id }
            }
        } catch let error as AIError where error.skips {}
        // Кого модель пропустила, спрашиваем отдельно: одна неудачная страница не портит всю пачку.
        for bookmark in left {
            active = Set(left.map(\.id))
            try await organize([bookmark])
            left.removeAll { $0.id == bookmark.id }
        }
    }

    private func apply(_ answer: AIFormat.Organized, to bookmark: Bookmark, folderIDs: [String], hasText: Bool) {
        // Пока модель думала, закладку и папки могли изменить.
        guard let current = library.bookmark(bookmark.id) else { return }
        var suggestion = AIFormat.suggestion(
            from: answer, for: current, text: library.pageText(current.id), folderIDs: folderIDs,
            folderNames: Set(library.folders.map { $0.name.lowercased() }), existingTags: Set(library.tagCounts.keys), allowNewTags: settings.allowNewTags)
        if library.folder(suggestion.folderID) == nil { suggestion.folderID = nil }
        library.update([current.id]) { b in
            b.suggestion = suggestion.isEmpty ? nil : suggestion
            b.organizedAt = .now
            // Если страница не открылась, описание было бы выдумкой.
            if let line = answer.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty, !b.summaryLocked, hasText {
                b.summary = line
            }
        }
    }

    func findMerges() async throws -> [TagMerge] {
        let tags = library.shareableTags.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(300)
        let user = tags.map { "\($0.key) (\($0.value))" }.joined(separator: "\n")
        let answer = try await AIClient(settings: settings).ask(
            AIFormat.Merges.self, system: AIFormat.mergePrompt(language: AppLanguage.forModel), user: user, name: "merges", schema: AIFormat.mergeSchema)
        return TagTools.validate(answer.groups.map { TagMerge(keep: $0.keep, merge: $0.merge, reason: $0.reason ?? "") },
                                 existing: Set(library.tagCounts.keys))
    }
}
