import Foundation
import Testing

/// Отвечает вместо сервиса прямо внутри теста, в сеть ничего не уходит.
nonisolated final class StubService: URLProtocol, @unchecked Sendable {
    struct Reply { var status = 200, body = "{}", headers: [String: String] = [:] }
    nonisolated(unsafe) static var answer: (URLRequest, String) -> Reply = { _, _ in Reply() }
    static let hosts = ["stub.test", "api.anthropic.com", "generativelanguage.googleapis.com", "openrouter.ai", "localhost", "127.0.0.1"]

    override class func canInit(with request: URLRequest) -> Bool { hosts.contains(request.url?.host() ?? "") }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            stream.close()
        }
        let reply = Self.answer(request, String(decoding: body, as: UTF8.self))
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) final class ClientTests {
    private let suite = "polka-tests-\(UUID().uuidString)"
    private let settings: AISettings

    init() {
        URLProtocol.registerClass(StubService.self)
        settings = AISettings(defaults: UserDefaults(suiteName: suite)!)
    }

    deinit {
        URLProtocol.unregisterClass(StubService.self)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @Test func onlyWorkingKeysPass() async throws {
        nonisolated(unsafe) var paths: [String] = []
        StubService.answer = { request, _ in
            paths.append(request.url!.path())
            let key = request.value(forHTTPHeaderField: "x-api-key") ?? request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "")
            if key == "good" { return .init(body: #"{"data":[]}"#) }
            // Gemini на плохой ключ отвечает 400, остальные 401.
            return request.url!.host()!.contains("google") ? .init(status: 400, body: #"[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key."}}]"#)
                : .init(status: 401, body: #"{"error":{"message":"invalid x-api-key"}}"#)
        }
        settings.customURL = "https://stub.test/v1"
        for preset in [AIPreset.claude, .gemini, .openRouter, .custom] {
            settings.preset = preset
            let client = AIClient(settings: settings)
            try await client.verify("good")
            let error = await #expect(throws: AIHTTPError.self) { try await client.verify("bad") }
            #expect(error?.badKey == true, "\(preset.name)")
        }
        #expect(paths.contains("/v1/models") && paths.contains("/api/v1/key"))
    }

    @Test func survivesBusyServicesAndPlainOnes() async throws {
        nonisolated(unsafe) var bodies: [String] = []
        StubService.answer = { _, body in
            bodies.append(body)
            if bodies.count == 1 { return .init(status: 429, body: #"{"error":{"message":"slow down"}}"#, headers: ["Retry-After": "0"]) }
            if body.contains("response_format") { return .init(status: 400, body: #"{"error":{"message":"response_format is not supported"}}"#) }
            return .init(body: #"{"choices":[{"message":{"content":"```json\n{\"tags\":[\"design\"]}\n```"}}]}"#)
        }
        settings.preset = .lmStudio
        settings.model = "m"
        struct Answer: Decodable { let tags: [String] }
        let answer = try await AIClient(settings: settings).ask(Answer.self, system: "правила", user: "страница", name: "bookmark", schema: AIFormat.organizeSchema)
        #expect(answer.tags == ["design"])
        #expect(bodies.count >= 3 && bodies[0] == bodies[1] && !bodies.last!.contains("response_format"))
    }
}
