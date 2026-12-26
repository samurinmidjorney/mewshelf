import Foundation

/// Проверяет, живы ли сайты. Мёртвой считаем ссылку, только если сайт прямо сказал, что страницы нет.
@Observable
final class LinkChecker {
    private(set) var remaining = 0
    @ObservationIgnored private let library: Library

    init(library: Library) { self.library = library }

    nonisolated private enum Answer { case alive, other, gone(String), noHost, silent }

    /// Раз в месяц проверяет то, что давно не проверяли.
    func checkOld() {
        let edge = Date.now.addingTimeInterval(-30 * 24 * 3600)
        let old = library.bookmarks.filter { ($0.checkedAt ?? $0.createdAt) < edge }.sorted { ($0.checkedAt ?? $0.createdAt) < ($1.checkedAt ?? $1.createdAt) }
        check(old.prefix(500).map(\.id), quiet: true)
    }

    func check(_ ids: [String], quiet: Bool = false) {
        guard remaining == 0 else { return }
        let targets = ids.compactMap(library.bookmark).compactMap { b in URL(string: b.url).map { (b.id, $0) } }
        guard !targets.isEmpty else { return }
        remaining = targets.count
        Task {
            var answers: [String: Answer] = [:]
            await withTaskGroup(of: (String, Answer).self) { group in
                var queue = targets.shuffled().makeIterator()
                for _ in 0..<8 { if let (id, url) = queue.next() { group.addTask { (id, await Self.ask(url)) } } }
                for await (id, answer) in group {
                    answers[id] = answer
                    remaining -= 1
                    if let (id, url) = queue.next() { group.addTask { (id, await Self.ask(url)) } }
                }
            }
            remaining = 0
            // Если не ответил вообще никто, дело в интернете, а не в сайтах.
            let online = answers.values.contains { switch $0 { case .alive, .other, .gone: true; default: false } }
            guard online else { if !quiet { library.show(tr("Нет интернета, проверю в другой раз")) }; return }
            library.update(answers.keys) { b in
                switch answers[b.id] {
                case .alive, .other: b.linkError = nil
                case .gone(let text): b.linkError = text
                case .noHost: b.linkError = "Сайт не найден"
                case .silent, nil: return
                }
                b.checkedAt = .now
            }
            if !quiet { library.show(library.brokenCount == 0 ? tr("Все ссылки работают") : tr("Не открываются: \(library.brokenCount)")) }
        }
    }

    @concurrent nonisolated private static func ask(_ url: URL) async -> Answer {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let plain = parts?.scheme == "http"
        parts?.scheme = "https"
        guard let url = parts?.url else { return .silent }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        do {
            request.httpMethod = "HEAD"
            if let status = (try await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode, status < 400 { return .alive }
            // Многие сайты не умеют отвечать на HEAD, поэтому перепроверяем обычным запросом.
            request.httpMethod = "GET"
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            bytes.task.cancel()
            guard let status = (response as? HTTPURLResponse)?.statusCode else { return .silent }
            if status < 400 { return .alive }
            // Адрес был http, а спросили по https: отказ здесь ничего не доказывает.
            return (status == 404 || status == 410) && !plain ? .gone("Страница не найдена (\(status))") : .other
        } catch let error as URLError where error.code == .cannotFindHost || error.code == .dnsLookupFailed {
            return .noHost
        } catch { return .silent }
    }
}
