import Foundation

/// Кто сделал Mewshelf и куда писать. Адрес записан только здесь и в README.
enum About {
    static let author = "Samurin Roman"
    static let email = "polka@samurin.anonaddy.me"
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }

    /// Новое письмо с номером версии в теме, чтобы о нём не пришлось спрашивать.
    static func letter(version: String = version) -> URL? {
        var parts = URLComponents()
        (parts.scheme, parts.path) = ("mailto", email)
        parts.queryItems = [URLQueryItem(name: "subject", value: "Mewshelf \(version)")]
        return parts.url
    }
}
