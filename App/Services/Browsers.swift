import AppKit
import CryptoKit
import Observation

/// Держит одинаковыми закладки в Mewshelf и в Chrome. Сам Chrome трогает расширение, Mewshelf только решает, что поменять.
@Observable
final class ChromeSync {
    struct Message: Decodable {
        /// Случайный номер, который расширение придумало для этого профиля Chrome.
        var client: String
        var dirty: Bool?
        var items: [BrowserMerge.Remote]?
        /// Что умеет это расширение. Старое не знает команды rename.
        var can: [String]?
    }
    struct Answer: Encodable {
        var want = false
        var commands: [BrowserMerge.Command] = []
        /// Какое расширение лежит в папке Mewshelf. Прежнее по этому номеру узнаёт, что его обновили.
        var version = ChromeExtension.installed
        /// Номер расширения из магазина. Расширение из папки уступает место только ему.
        var store = ChromeExtension.store
    }
    /// С одной из сторон пропало сразу много закладок. Молча повторять это на другой стороне опасно.
    struct Question { let client: String; let keys: Set<String>; let isInChrome: Bool }

    @ObservationIgnored let library: Library
    @ObservationIgnored private var seen: [String: Int] = [:]
    /// Ответы человека на вопросы о пропаже, отдельно для каждого профиля Chrome.
    @ObservationIgnored private var agreed: [String: Set<String>] = [:]
    @ObservationIgnored private var returned: [String: Set<String>] = [:]
    /// Сколько раз Mewshelf просил создать закладку, а она так и не появилась.
    @ObservationIgnored private var attempts: [String: Int] = [:]
    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: "chrome.sync"); seen = [:]; question = nil } }
    private(set) var lastSync: Date?
    private(set) var lastContact: Date?
    var isPortBusy = false
    var question: Question?

    init(library: Library) {
        self.library = library
        isOn = UserDefaults.standard.bool(forKey: "chrome.sync")
    }

    func handle(_ message: Message) -> Answer {
        lastContact = .now
        guard isOn, question == nil else { return Answer() }
        guard let items = message.items else {
            return Answer(want: message.dirty == true || seen[message.client] != library.revision)
        }
        let source = "chrome-\(message.client)"
        guard var states = try? library.store.links(source, as: BrowserMerge.State.self), let marks = try? library.store.marks(source) else { return Answer() }
        // Человек решил вернуть пропавшее: забываем, что эти закладки уже были общими, и они появятся снова.
        for key in returned[message.client] ?? [] { states[key] = nil }
        // Закрытое паролем не пропало: о нём не спрашиваем, из Chrome убираем, а к себе открытым не берём.
        let closed = BrowserMerge.setAside(items, marks: marks, locked: library.openKeys) { [library] in library.existing($0) != nil }
        let plan = BrowserMerge.plan(remote: closed.rest, local: Self.local(library), states: states, mirrors: true, renamesFolders: message.can?.contains("rename") == true) { [library] in library.existing($0) != nil }
        for (keys, isInChrome) in [(plan.goneRemotely, true), (plan.goneLocally, false)] {
            // Пропало всё до последней: тоже спрашиваем, даже если закладок было мало.
            let count = isInChrome ? keys.count : max(keys.count, plan.commands.count { $0.op == "remove" })
            guard count > max(10, states.count / 5) || keys.count > 1 && keys.count == states.count, !keys.isSubset(of: agreed[message.client] ?? []) else { continue }
            question = Question(client: message.client, keys: keys, isInChrome: isInChrome)
            return Answer()
        }
        // Если Mewshelf не смог сохранить своё, не запоминаем обмен: иначе несохранённое выглядело бы удалённым.
        guard library.apply(plan), (try? library.store.setLinks(plan.states, marks: closed.marks, for: source)) != nil else { return Answer() }
        (agreed[message.client], returned[message.client]) = (nil, nil)
        lastSync = .now
        let commands = plan.commands.filter { command in
            guard command.op == "create", let url = command.url else { return true }
            let name = "\(message.client) \(URLTools.key(url)) \(command.path ?? [])"
            attempts[name, default: 0] += 1
            return attempts[name]! <= 3
        } + closed.commands
        if commands.isEmpty, plan.commands.isEmpty { attempts = [:] }
        // Если есть что поменять в Chrome, ждём от него свежий список и проверяем, что всё получилось.
        seen[message.client] = commands.isEmpty ? library.revision : nil
        // Сообщение об удалении с кнопкой «Отменить» важнее, его не перекрываем.
        if !plan.added.isEmpty, plan.deleted.isEmpty { library.show(tr("Из Chrome добавлено: \(Set(plan.added.map(\.url)).count)")) }
        return Answer(want: true, commands: commands)
    }

    /// Ответ на вопрос о массовом удалении.
    func resolve(delete: Bool) {
        guard let question else { return }
        if delete { agreed[question.client, default: []].formUnion(question.keys) } else { returned[question.client, default: []].formUnion(question.keys) }
        seen = [:]
        self.question = nil
    }

    static func local(_ library: Library) -> [BrowserMerge.Local] {
        let names = Dictionary(uniqueKeysWithValues: library.folders.map { ($0.id, library.names($0.id)) })
        return library.shareable.map { b in BrowserMerge.Local(id: b.id, url: b.url, title: b.title, paths: b.folderIDs.compactMap { names[$0] }) }
    }
}

/// Забирает новые закладки и список для чтения из Safari. Менять закладки Safari другим программам нельзя, поэтому обмен в одну сторону.
@Observable
final class SafariSync {
    enum Access { case unknown, open, closed, missing }
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var changed: Date?
    @ObservationIgnored private var timer: Timer?
    private static let file = ProcessInfo.processInfo.environment["MEWSHELF_SAFARI_FILE"].map { URL(filePath: $0) } ?? URL.homeDirectory.appending(path: "Library/Safari/Bookmarks.plist")
    var isOn: Bool { didSet { UserDefaults.standard.set(isOn, forKey: "safari.sync"); changed = nil; watch() } }
    private(set) var access = Access.unknown
    private(set) var lastSync: Date?

    init(library: Library) {
        self.library = library
        isOn = UserDefaults.standard.bool(forKey: "safari.sync")
        watch()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
    }

    private func watch() {
        timer?.invalidate()
        timer = nil
        guard isOn else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
    }

    func check() {
        guard isOn else { return }
        do {
            let date = try Self.file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if access == .open, let changed, changed == date { return }
            let items = try SafariBookmarks.parse(Data(contentsOf: Self.file), readingList: tr("список для чтения"))
            access = .open
            changed = date
            let states = try library.store.links("safari", as: BrowserMerge.State.self)
            let closed = BrowserMerge.setAside(items, marks: try library.store.marks("safari"), locked: library.openKeys) { [library] in library.existing($0) != nil }
            let plan = BrowserMerge.plan(remote: closed.rest, local: ChromeSync.local(library), states: states, mirrors: false) { [library] in library.existing($0) != nil }
            guard library.apply(plan) else { changed = nil; return }
            try library.store.setLinks(plan.states, marks: closed.marks, for: "safari")
            lastSync = .now
            if !plan.added.isEmpty { library.show(tr("Из Safari добавлено: \(Set(plan.added.map(\.url)).count)")) }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { access = .missing }
        catch { access = .closed }
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
    }
}

enum SafariBookmarks {
    static func parse(_ data: Data, readingList: String) throws -> [BrowserMerge.Remote] {
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        var result: [BrowserMerge.Remote] = []
        func walk(_ node: [String: Any], _ path: [String], _ tags: [String]) {
            if let url = node["URLString"] as? String {
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? node["Title"] as? String ?? ""
                let added = (node["ReadingList"] as? [String: Any])?["DateAdded"] as? Date
                result.append(BrowserMerge.Remote(id: node["WebBookmarkUUID"] as? String ?? url, url: url, title: title, path: path, root: "other",
                                                  added: added.map { $0.timeIntervalSince1970 * 1000 }, tags: tags))
            }
            for child in node["Children"] as? [[String: Any]] ?? [] {
                switch child["Title"] as? String {
                // Служебные папки Safari своих названий не имеют.
                case "BookmarksBar", "BookmarksMenu": walk(child, path, tags)
                case "com.apple.ReadingList": walk(child, path, [readingList])
                case let name? where child["WebBookmarkType"] as? String == "WebBookmarkTypeList": walk(child, path + [name], tags)
                default: walk(child, path, tags)
                }
            }
        }
        walk(root, [], [])
        return result
    }
}

/// Закладки из X через официальный API. Нужен свой ключ разработчика: X берёт за чтение деньги с его владельца.
@Observable
final class XImport {
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var login: (state: String, verifier: String)?
    /// Для проверки без настоящего X.
    private static let api = URL(string: ProcessInfo.processInfo.environment["MEWSHELF_X_API"] ?? "https://api.x.com/2")!
    private static let testPage = ProcessInfo.processInfo.environment["MEWSHELF_X_LOGIN"]
    static var callback: String { "http://127.0.0.1:\(Bridge.port)/x" }

    var clientID: String { didSet { UserDefaults.standard.set(clientID, forKey: "x.client") } }
    private(set) var isConnected: Bool
    private(set) var isWorking = false
    private(set) var note: String?

    init(library: Library) {
        self.library = library
        clientID = UserDefaults.standard.string(forKey: "x.client") ?? ""
        isConnected = Keychain.read("x") != nil
    }

    private struct Tokens: Decodable { var access_token: String; var refresh_token: String? }

    func connect() {
        let verifier = Self.random(), state = Self.random()
        login = (state, verifier)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var parts = URLComponents(string: Self.testPage ?? "https://x.com/i/oauth2/authorize")!
        parts.queryItems = [
            .init(name: "response_type", value: "code"), .init(name: "client_id", value: clientID.trimmingCharacters(in: .whitespaces)),
            .init(name: "redirect_uri", value: Self.callback), .init(name: "scope", value: "tweet.read users.read bookmark.read offline.access"),
            .init(name: "state", value: state), .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
        ]
        note = tr("Подтверди доступ в браузере")
        if Self.testPage == nil { NSWorkspace.shared.open(parts.url!) } else { URLSession.shared.dataTask(with: parts.url!).resume() }
    }

    func disconnect() {
        try? Keychain.write(nil, account: "x")
        isConnected = false
        note = nil
    }

    /// Сюда X возвращает человека после входа.
    func finish(_ query: [String: String]) -> Bridge.Response {
        func page(_ text: String) -> Bridge.Response {
            Bridge.Response(type: "text/html", body: Data("<!doctype html><meta charset=utf-8><title>Mewshelf</title><body style='font:17px -apple-system;display:grid;place-items:center;height:90vh'>\(text)".utf8))
        }
        guard let login, query["state"] == login.state else { return .forbidden }
        self.login = nil
        guard let code = query["code"] else {
            note = tr("X не дал доступ")
            return page(tr("X не дал доступ"))
        }
        Task {
            do {
                try await token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.callback, "code_verifier": login.verifier])
                await load()
            } catch { note = error.localizedDescription }
        }
        NSApp.activate()
        return page(tr("Готово. Вернись в Mewshelf, эту вкладку можно закрыть."))
    }

    @discardableResult
    private func token(_ fields: [String: String]) async throws -> String {
        var request = URLRequest(url: Self.api.appending(path: "oauth2/token"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = fields.merging(["client_id": clientID.trimmingCharacters(in: .whitespaces)]) { $1 }.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let tokens = try JSONDecoder().decode(Tokens.self, from: await Self.send(request))
        // Ключ доступа живёт два часа, поэтому храним только тот, которым его обновляют.
        if let refresh = tokens.refresh_token { try Keychain.write(refresh, account: "x"); isConnected = true }
        return tokens.access_token
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200..<300).contains(status) else { return data }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let reason = json?["detail"] as? String ?? json?["error_description"] as? String ?? json?["title"] as? String ?? ""
        switch status {
        case 402: throw AIError(tr("На счёте разработчика X нет денег. Пополни его на console.x.com"))
        case 429: throw AIError(tr("X просит подождать. Попробуй через 15 минут"))
        default: throw AIError(tr("X ответил ошибкой \(status). \(reason)"))
        }
    }

    func load() async {
        guard !isWorking, let refresh = Keychain.read("x") else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let access = try await token(["grant_type": "refresh_token", "refresh_token": refresh])
            func get(_ path: String, _ query: [String: String]) async throws -> Data {
                var request = URLRequest(url: Self.api.appending(path: path).appending(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }), timeoutInterval: 30)
                request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
                return try await Self.send(request)
            }
            struct Me: Decodable { struct User: Decodable { var id: String }; var data: User }
            let me = try JSONDecoder().decode(Me.self, from: await get("users/me", [:])).data.id
            var next: String?, items: [BookmarkFile.Item] = [], count = 0
            // Прошлая загрузка оборвалась: до старых постов ещё не дошли, поэтому на знакомых не останавливаемся.
            let key = "x.unfinished", resumes = UserDefaults.standard.bool(forKey: key)
            do { repeat {
                var query = ["max_results": "100", "tweet.fields": "created_at,author_id", "expansions": "author_id", "user.fields": "username"]
                query["pagination_token"] = next
                let page = try JSONDecoder().decode(Page.self, from: await get("users/\(me)/bookmarks", query))
                let fresh = try Self.fresh(page.items, library)
                items += fresh
                count += page.items.count
                next = page.meta?.next_token
                // X отдаёт сначала новые. Если вся страница уже знакома, дальше читать и платить незачем.
                if fresh.isEmpty, !resumes { break }
            } while next != nil } catch {
                // За прочитанное уже заплачено, поэтому оно остаётся.
                guard count > 0 else { throw error }
                UserDefaults.standard.set(true, forKey: key)
                library.importItems(items)
                throw error
            }
            UserDefaults.standard.set(false, forKey: key)
            library.importItems(items)
            note = tr("Прочитано: \(count), новых: \(items.count)")
        } catch { note = error.localizedDescription }
    }

    /// Чего ещё нет в Mewshelf. Закрытое паролем тоже знакомое: открытым оно вернуться не должно.
    static func fresh(_ items: [BookmarkFile.Item], _ library: Library) throws -> [BookmarkFile.Item] {
        let closed = try library.store.closedPosts(Set(items.map { URLTools.key($0.url) })).union(library.openKeys)
        return items.filter { library.existing($0.url) == nil && !closed.contains(URLTools.key($0.url)) }
    }

    struct Page: Decodable {
        struct Post: Decodable { var id: String; var text: String?; var author_id: String?; var created_at: String? }
        struct User: Decodable { var id: String; var username: String }
        struct Includes: Decodable { var users: [User]? }
        struct Meta: Decodable { var next_token: String? }
        var data: [Post]?
        var includes: Includes?
        var meta: Meta?

        var items: [BookmarkFile.Item] {
            let names = Dictionary((includes?.users ?? []).map { ($0.id, $0.username) }, uniquingKeysWith: { a, _ in a })
            return (data ?? []).map { post in
                let author = post.author_id.flatMap { names[$0] }
                return BookmarkFile.Item(url: "https://x.com/\(author ?? "i")/status/\(post.id)", title: BookmarkTable.postTitle(author: author, text: post.text) ?? "x.com",
                                         path: [], tags: ["x"], summary: String((post.text ?? "").prefix(500)), createdAt: post.created_at.flatMap(BookmarkTable.date))
            }
        }
    }

    private static func random() -> String { Data((0..<48).map { _ in UInt8.random(in: 0...255) }).base64URL }
}

private extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}
