import Foundation

/// Где программа хранит своё. До 0.9.1 она называлась Polka, поэтому здесь же переезд со старого имени: ничего не должно потеряться.
nonisolated enum Home {
    static let id = "com.mewshelf.app", oldID = "local.polka.app"
    static let folder = URL.applicationSupportDirectory.appending(path: "Mewshelf")
    static let oldFolder = URL.applicationSupportDirectory.appending(path: "Polka")
    static let oldExtension = "Polka for Chrome"

    private static func has(_ name: String, in folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false)) }

    /// Библиотека ещё лежит под старым именем, а новой пока нет.
    static func needsMove(from old: URL = oldFolder, to new: URL = folder) -> Bool { has("library.sqlite", in: old) && !has("library.sqlite", in: new) }

    /// Переименовывает папку целиком. Это одно действие, поэтому половина библиотеки остаться на старом месте не может.
    static func moveLibrary(from old: URL = oldFolder, to new: URL = folder) throws {
        if needsMove(from: old, to: new), rename(old.path(percentEncoded: false), new.path(percentEncoded: false)) != 0 {
            throw SQLiteError(message: tr("Не удалось перенести библиотеку из папки Polka: \(String(cString: strerror(errno)))"))
        }
        // Chrome помнит, откуда брал расширение, поэтому его папку возвращаем на прежнее место.
        if has(oldExtension, in: new), !has(oldExtension, in: old) {
            try? FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: new.appending(path: oldExtension), to: old.appending(path: oldExtension))
        }
    }

    /// Тема, язык, цвет кота, размеры окна. Один раз, и только то, что в новой программе ещё не выбрано.
    static func copySettings(from old: String = oldID, to id: String = id, _ defaults: UserDefaults = .standard) {
        let key = "moved", own = defaults.persistentDomain(forName: id) ?? [:]
        guard own[key] == nil else { return }
        defaults.setPersistentDomain((defaults.persistentDomain(forName: old) ?? [:]).merging(own) { $1 }.merging([key: true]) { $1 }, forName: id)
    }
}
