import Foundation
import Network

/// Маленький сервер для расширения Chrome и ИИ-агентов. Отвечает только этому Mac.
final class Bridge {
    /// Другой порт нужен, только чтобы запустить рядом вторую Полку для проверки.
    static let port = UInt16(ProcessInfo.processInfo.environment["POLKA_PORT"] ?? "") ?? 47615
    /// Номер расширения Полки. Он задан ключом в manifest.json, поэтому чужое расширение им притвориться не может.
    static let extensionOrigin = "chrome-extension://lhmfpcpdpcelpfljfjoaadfkpoiplbdp"

    struct Request {
        var method: String
        var path: String
        var query: [String: String]
        var headers: [String: String]
        var body: Data
        /// Обычный сайт не может ни подставить такой Origin, ни отправить свой заголовок без разрешения.
        var isFromExtension: Bool { headers["x-polka"] == "1" && headers["origin"]?.hasPrefix("chrome-extension://") == true }
        var isFromOwnExtension: Bool { isFromExtension && headers["origin"] == Bridge.extensionOrigin }
    }

    struct Response {
        var status = "200 OK"
        var type = "application/json"
        var body = Data("{}".utf8)
        static let forbidden = Response(status: "403 Forbidden"), bad = Response(status: "400 Bad Request")
        static func json(_ value: some Encodable) -> Response { Response(body: (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)) }
    }

    private static let limit = 48 << 20
    private var listener: NWListener?
    /// Порт занят другой программой, например второй копией Полки.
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
        // Порт может ещё держать прошлый запуск Полки: пробуем снова, пока он не освободится.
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
                    let head = "HTTP/1.1 \(response.status)\r\nContent-Type: \(response.type); charset=utf-8\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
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
        guard start.count == 3, headers["host"] == "127.0.0.1:\(Self.port)", let parts = URLComponents(string: String(start[1])),
              let route = routes["\(start[0]) \(parts.path)"] else { return .forbidden }
        let length = Int(headers["content-length"] ?? "") ?? 0
        guard (0...Self.limit).contains(length) else { return Response(status: "413 Content Too Large") }
        let body = data[split.upperBound...]
        guard body.count >= length else { return nil }
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        return route(Request(method: String(start[0]), path: parts.path, query: query, headers: headers, body: Data(body.prefix(length))))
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
    var picture: Data? { image.flatMap { $0.split(separator: ",", maxSplits: 1).last }.flatMap { Data(base64Encoded: String($0)) } }
}
