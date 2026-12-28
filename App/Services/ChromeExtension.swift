import Foundation

/// Расширение едет внутри приложения. Chrome читает его из обычной папки, поэтому кладём копию рядом с базой.
enum ChromeExtension {
    static let source = Bundle.main.url(forResource: "ChromeExtension", withExtension: nil)
    static let folder = Home.folder.appending(path: "Mewshelf for Chrome")
    /// Папка, из которой Chrome мог взять расширение, когда программа называлась Polka.
    private static let oldFolder = Home.oldFolder.appending(path: Home.oldExtension)
    /// Номер, который расширению дал магазин Chrome. По нему программа узнаёт копию из магазина.
    static let store = (ProcessInfo.processInfo.environment["MEWSHELF_STORE_ID"] ?? "dmpmbllejncbadkobdifianlnhnlddig").nonEmpty
    /// Страница в магазине открыта для всех. Пока расширение на проверке, программа уже узнаёт его по номеру, но ставить предлагает из папки.
    static let isInStore = ProcessInfo.processInfo.environment["MEWSHELF_IN_STORE"] == "1"
    static var storePage: URL? { isInStore ? store.flatMap { URL(string: "https://chromewebstore.google.com/detail/\($0)") } : nil }
    /// Какое расширение сейчас у человека.
    static var installed: String? { version(at: folder) ?? version(at: oldFolder) }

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

    /// Mewshelf обновился: обновляем и папку, если человек ею пользуется. Chrome перечитает её сам.
    static func refresh() {
        guard let source else { return }
        for folder in [folder, oldFolder] where FileManager.default.fileExists(atPath: folder.path) && version(at: source) != version(at: folder) {
            try? install(from: source, to: folder)
        }
    }
}
