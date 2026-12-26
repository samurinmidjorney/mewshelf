import Foundation

/// Расширение едет внутри приложения. Chrome читает его из обычной папки, поэтому кладём копию рядом с базой.
enum ChromeExtension {
    static let source = Bundle.main.url(forResource: "ChromeExtension", withExtension: nil)
    static let folder = URL.applicationSupportDirectory.appending(path: "Polka/Polka for Chrome")

    static func version(at folder: URL?) -> String? {
        struct Manifest: Decodable { var version: String }
        return folder.flatMap { try? Data(contentsOf: $0.appending(path: "manifest.json")) }.flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }?.version
    }

    static func install(from source: URL, to folder: URL) throws {
        let files = FileManager.default, fresh = folder.appendingPathExtension("new")
        try files.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.removeItem(at: fresh)
        try files.copyItem(at: source, to: fresh)
        if files.fileExists(atPath: folder.path) { _ = try files.replaceItemAt(folder, withItemAt: fresh) } else { try files.moveItem(at: fresh, to: folder) }
    }

    /// Полка обновилась: обновляем и папку, если человек ею пользуется. Chrome перечитает её сам.
    static func refresh() {
        guard let source, FileManager.default.fileExists(atPath: folder.path), version(at: source) != version(at: folder) else { return }
        try? install(from: source, to: folder)
    }
}
