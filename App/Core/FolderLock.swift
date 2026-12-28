import CommonCrypto
import CryptoKit
import Foundation

/// Замок папки. Пароль нигде не хранится: из него собирается ключ, которым закрыт настоящий ключ папки.
/// Пароль подошёл, если этим ключом удалось достать настоящий. Других способов открыть папку нет.
nonisolated struct FolderLock: Sendable {
    let folderID: String
    let salt: Data
    let rounds: Int
    /// Ключ папки, зашифрованный ключом из пароля.
    let key: Data
    /// Сколько раз подряд пароль не подошёл.
    var mistakes = 0

    /// После стольких ошибок папка удаляется.
    static let limit = 5
    static let shortest = 6
    /// Чем больше, тем дольше подбирать пароль. На Mac с чипом Apple одна проверка занимает около трети секунды.
    @MainActor static var rounds = 1_000_000

    var left: Int { max(1, Self.limit - mistakes) }

    /// Только то, что набирается в любой раскладке. Иначе пароль, придуманный по-русски, не удалось бы ввести в закрытое поле macOS.
    static func isTypable(_ password: String) -> Bool { password.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) } }
    static func isAllowed(_ password: String) -> Bool { password.count >= shortest && isTypable(password) }

    @concurrent static func make(_ folderID: String, password: String, key: SymmetricKey, rounds: Int) async throws -> FolderLock {
        let salt = Data(SymmetricKey(size: .bits256).withUnsafeBytes(Array.init))
        let own = try derive(password, salt, rounds), closed = try Seal.close(key.withUnsafeBytes { Data($0) }, own, folderID)
        return FolderLock(folderID: folderID, salt: salt, rounds: rounds, key: closed)
    }

    /// nil: пароль не подошёл. Ошибка: проверить не получилось, это не промах человека.
    @concurrent func open(_ password: String) async throws -> SymmetricKey? {
        let own = try Self.derive(password, salt, rounds)
        return (try? Seal.open(key, own, folderID)).map { SymmetricKey(data: $0) }
    }

    private static func derive(_ password: String, _ salt: Data, _ rounds: Int) throws -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, Array(salt), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512), UInt32(rounds), &out, out.count)
        guard status == kCCSuccess else { throw CocoaError(.coderInvalidValue) }
        return SymmetricKey(data: out)
    }
}

/// Шифрует кусок данных. Имя входит в проверку, поэтому один кусок нельзя подменить другим.
nonisolated enum Seal {
    static func close(_ data: Data, _ key: SymmetricKey, _ name: String) throws -> Data {
        guard let closed = try AES.GCM.seal(data, using: key, authenticating: Data(name.utf8)).combined else { throw CocoaError(.coderInvalidValue) }
        return closed
    }
    static func open(_ data: Data, _ key: SymmetricKey, _ name: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(name.utf8))
    }

    struct File: Sendable { let from: URL, to: URL, name: String }

    /// Зашифрованные копии файлов. Исходные остаются: их убирают, когда всё записано в базу.
    @concurrent static func close(_ files: [File], _ key: SymmetricKey) async throws {
        for file in files { try close(Data(contentsOf: file.from), key, file.name).write(to: file.to, options: .atomic) }
    }
    @concurrent static func open(_ files: [File], _ key: SymmetricKey) async throws {
        for file in files { try open(Data(contentsOf: file.from), key, file.name).write(to: file.to, options: .atomic) }
    }
    @concurrent static func read(_ file: URL, _ key: SymmetricKey, _ name: String) async -> Data? {
        (try? Data(contentsOf: file)).flatMap { try? open($0, key, name) }
    }
}

/// Закладка из папки с паролем вместе с текстом страницы. В базе лежит только зашифрованной.
struct LockedItem: Identifiable, Hashable {
    var bookmark: Bookmark
    var text = ""
    var materials: [Material] = []
    var id: String { bookmark.id }
}

/// Поля записываем по одному и читаем с запасом: папку, закрытую старой версией, новая должна открыть без потерь.
extension LockedItem: Codable {
    private enum Key: String, CodingKey {
        case id, url, title, titleLocked, summary, summaryLocked, folders, tags, note, highlights, created, screenshot, captureError, suggestion, organized, copy, opened, checked, linkError, read, remind, kept, text, materials
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func get<T: Decodable>(_ key: Key, _ empty: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? empty }
        func maybe<T: Decodable>(_ key: Key) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        let url = try c.decode(String.self, forKey: .url)
        bookmark = Bookmark(
            id: try c.decode(String.self, forKey: .id), url: url, title: get(.title, URLTools.host(url)), titleLocked: get(.titleLocked, false),
            summary: get(.summary, ""), summaryLocked: get(.summaryLocked, false), folderIDs: get(.folders, []), tags: get(.tags, []), note: get(.note, ""),
            highlights: get(.highlights, []), createdAt: get(.created, .now), screenshot: maybe(.screenshot), captureError: maybe(.captureError), suggestion: maybe(.suggestion),
            organizedAt: maybe(.organized), copy: maybe(.copy), openedAt: maybe(.opened), checkedAt: maybe(.checked), linkError: maybe(.linkError),
            readAt: maybe(.read), remindAt: maybe(.remind), keptAt: maybe(.kept))
        text = get(.text, "")
        materials = get(.materials, [])
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        let b = bookmark
        try c.encode(b.id, forKey: .id); try c.encode(b.url, forKey: .url); try c.encode(b.title, forKey: .title); try c.encode(b.titleLocked, forKey: .titleLocked)
        try c.encode(b.summary, forKey: .summary); try c.encode(b.summaryLocked, forKey: .summaryLocked); try c.encode(b.folderIDs, forKey: .folders); try c.encode(b.tags, forKey: .tags)
        try c.encode(b.note, forKey: .note); try c.encode(b.highlights, forKey: .highlights); try c.encode(b.createdAt, forKey: .created)
        try c.encodeIfPresent(b.screenshot, forKey: .screenshot); try c.encodeIfPresent(b.captureError, forKey: .captureError); try c.encodeIfPresent(b.suggestion, forKey: .suggestion)
        try c.encodeIfPresent(b.organizedAt, forKey: .organized); try c.encodeIfPresent(b.copy, forKey: .copy); try c.encodeIfPresent(b.openedAt, forKey: .opened)
        try c.encodeIfPresent(b.checkedAt, forKey: .checked); try c.encodeIfPresent(b.linkError, forKey: .linkError); try c.encodeIfPresent(b.readAt, forKey: .read)
        try c.encodeIfPresent(b.remindAt, forKey: .remind); try c.encodeIfPresent(b.keptAt, forKey: .kept); try c.encode(text, forKey: .text)
        if !materials.isEmpty { try c.encode(materials, forKey: .materials) }
    }
}
