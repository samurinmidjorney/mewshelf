import Foundation
import Network

/// Маленький сервер для расширения браузера и ИИ-агентов. Отвечает только этому Mac.
final class Bridge {
    /// Другой порт нужен, только чтобы запустить рядом второй Mewshelf для проверки.
    static let port = UInt16(ProcessInfo.processInfo.environment["MEWSHELF_PORT"] ?? "") ?? 47615
    /// Номер расширения из папки Mewshelf. Он задан ключом в manifest.json, поэтому чужое расширение им притвориться не может.
    static let extensionOrigin = "chrome-extension://lhmfpcpdpcelpfljfjoaadfkpoiplbdp"
    /// У того же расширения из магазина номер свой: его выдаёт магазин.
    private static let ownOrigins = [extensionOrigin] + (ChromeExtension.store.map { ["chrome-extension://\($0)"] } ?? [])

    /// Во всех браузерах на основе Chrome номер один и тот же. Safari даёт расширению случайный адрес при установке.
    static func trusted(_ origin: String?) -> String? {
        origin.flatMap { origin in isOwn(origin) || ["safari-web-extension://", "webkit-extension://"].contains(where: origin.hasPrefix) ? origin : nil }
    }

    private static func isOwn(_ origin: String?) -> Bool { origin.map(ownOrigins.contains) ?? false }

    struct Request {
        var method: String
        var path: String
        var query: [String: String]
        var headers: [String: String]
        var body: Data
        /// Обычный сайт не может ни подставить такой Origin, ни отправить свой заголовок без разрешения. x-polka шлёт расширение до 0.9.1.
        var isFromExtension: Bool { (headers["x-mewshelf"] ?? headers["x-polka"]) == "1" && Bridge.trusted(headers["origin"]) != nil }
        var isFromOwnExtension: Bool { isFromExtension && Bridge.isOwn(headers["origin"]) }
    }

    struct Response {
        var status = "200 OK"
        var type = "application/json"
        var body = Data("{}".utf8)
        /// Расширение, которому можно прочитать ответ. Safari без этого ответ от него прячет.
        var reader: String?
        static let forbidden = Response(status: "403 Forbidden"), bad = Response(status: "400 Bad Request")
        static func json(_ value: some Encodable) -> Response { Response(body: (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)) }
    }

    private static let limit = 48 << 20
    private var listener: NWListener?
    /// Порт занят другой программой, например второй копией Mewshelf.
    var onBusy: (Bool) -> Void = { _ in }
    private var routes: [String: (Request) -> Response] = [:]

    /// Например, on("POST /add").
    func on(_ route: String, _ answer: @escaping (Request) -> Response) { routes[route] = answer }

    func start() {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else { return }
        listener.newConnectionHandler = { connection in
            MainActor.assumeIsolated {
                connection.start(queue: .main)
                self.receive(connection, Data())
                DispatchQueue.main.asyncAfter(deadline: .now() + 15) { connection.cancel() }
            }
        }
        // Порт может ещё держать прошлый запуск Mewshelf: пробуем снова, пока он не освободится.
        listener.stateUpdateHandler = { state in
            if case .ready = state { MainActor.assumeIsolated { self.onBusy(false) } }
            guard case .failed = state else { return }
            MainActor.assumeIsolated {
                self.onBusy(true)
                self.listener?.cancel()
                self.listener = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { if self.listener == nil { self.start() } } }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
    }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4 << 20) { data, _, done, error in
            MainActor.assumeIsolated {
                let buffer = buffer + (data ?? Data())
                if let response = self.handle(buffer) {
                    let head = "HTTP/1.1 \(response.status)\r\nContent-Type: \(response.type); charset=utf-8\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n"
                        + (response.reader.map { "Access-Control-Allow-Origin: \($0)\r\nAccess-Control-Allow-Headers: content-type, x-mewshelf, x-polka\r\nAccess-Control-Allow-Private-Network: true\r\nVary: Origin\r\n" } ?? "") + "\r\n"
                    connection.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { _ in connection.cancel() })
                } else if done || error != nil || buffer.count > Self.limit + 32768 {
                    connection.cancel()
                } else {
                    self.receive(connection, buffer)
                }
            }
        }
    }

    /// nil означает, что запрос ещё не дошёл целиком.
    private func handle(_ data: Data) -> Response? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 32768 ? .bad : nil }
        let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let headers = Dictionary(lines.dropFirst().compactMap { line -> (String, String)? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (line[..<colon].lowercased(), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }, uniquingKeysWith: { a, _ in a })
        let start = (lines.first ?? "").split(separator: " ")
        let reader = Self.trusted(headers["origin"])
        // Браузер сначала спрашивает, можно ли расширению обратиться к Mewshelf.
        if start.first == "OPTIONS", let reader { return Response(status: "204 No Content", body: Data(), reader: reader) }
        guard start.count == 3, headers["host"] == "127.0.0.1:\(Self.port)", let parts = URLComponents(string: String(start[1])),
              let route = routes["\(start[0]) \(parts.path)"] else { return .forbidden }
        let length = Int(headers["content-length"] ?? "") ?? 0
        guard (0...Self.limit).contains(length) else { return Response(status: "413 Content Too Large") }
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        var response = route(Request(method: String(start[0]), path: parts.path, query: query, headers: headers, body: Data(body.prefix(length))))
        response.reader = reader
        return response
    }
}

/// Страница, которую прислало расширение.
struct SharedPage: Decodable {
    var url: String
    var title: String?
    var text: String?
    /// Снимок вкладки: data:image/jpeg;base64,…
    var image: String?
    /// Выделенный на странице текст.
    var highlight: String?
    /// Выбранная папка или название новой.
    var folder: String?
    var newFolder: String?
    /// Страница уже сохранена, и человек выбрал для неё другую папку.
    var move: Bool?
    var picture: Data? { image.flatMap { $0.split(separator: ",", maxSplits: 1).last }.flatMap { Data(base64Encoded: String($0)) } }
}

/// Папки, из которых выбирают в расширении, и закладка с этим адресом, если она уже есть.
struct Shelf: Encodable {
    struct Row: Encodable { var id: String, name: String, depth: Int, color: String? }
    struct Saved: Encodable { var id: String, folder: String? }
    var folders: [Row]
    var saved: Saved?
}

extension Library {
    /// Скрытое сюда не попадает, даже когда оно открыто в самой Mewshelf.
    func shelf(for url: String?) -> Shelf {
        // Папки перечисляем все, даже свёрнутые: rows() без списка раскрытых так и делает.
        let rows = plainRows.filter { !isSecret(folder: $0.id) }, known = Set(rows.map(\.id))
        let old = url.flatMap(existing).flatMap { isSecret($0) ? nil : $0 }
        return Shelf(folders: rows.map { .init(id: $0.id, name: $0.folder.name, depth: $0.depth, color: color(of: $0.folder)?.rawValue) },
                     saved: old.map { .init(id: $0.id, folder: $0.folderIDs.first(where: known.contains)) })
    }

    /// Сохраняет страницу из расширения в выбранную папку. Ответ: added, known, moved или error.
    func receive(_ page: SharedPage) -> (result: String, bookmark: Bookmark?) {
        // Папку могли удалить, пока окошко было открыто: тогда страница сохранится без папки.
        var target = page.folder.flatMap { id in folder(id).flatMap { !$0.isPlain || isSecret(folder: id) ? nil : id } }
        if let name = page.newFolder?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { target = makeFolder([String(name.prefix(60))]) }
        let (added, known) = add([page.url], title: page.title, folderID: target, quiet: page.highlight != nil || page.move == true)
        if let new = added.first { return ("added", new) }
        guard let old = known.first else { return ("error", nil) }
        guard page.move == true, !isSecret(old) else { return ("known", old) }
        // Уходит только из той папки, которую показало расширение. В остальных закладка остаётся.
        let source = shelf(for: old.url).saved?.folder
        if source != target { move([old.id], to: target, from: source) }
        return ("moved", bookmark(old.id) ?? old)
    }
}
