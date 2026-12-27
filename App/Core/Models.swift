import Foundation

struct Folder: Identifiable, Hashable {
    var id = UUID().uuidString
    var parentID: String?
    var name: String
    var details = ""
    var icon = "folder"
    /// Свой цвет папки. nil означает, что цвет достаётся от внешней папки.
    var color: FolderColor?
    var position: Double = 0
    /// Есть только у умной папки: закладки в неё попадают сами, по условиям.
    var rule: SmartRule?
    /// Папку и всё, что внутри, видно только после Touch ID или пароля Mac.
    var isHidden = false
    /// Папка закрыта паролем, а её закладки зашифрованы. Меняется только вместе с самим замком.
    var isLocked = false

    var isSmart: Bool { rule != nil }
    /// Обычная папка: в неё можно класть и закладки, и другие папки.
    var isPlain: Bool { !isSmart && !isLocked }
    static var newSmart: Folder { Folder(name: "", icon: "folder-search", rule: SmartRule(conditions: [.init()])) }
}

enum FolderColor: String, Codable, CaseIterable, Identifiable {
    case red, orange, yellow, lime, green, teal, sky, blue, indigo, purple, pink, brown, gray
    var id: String { rawValue }
    var name: String {
        switch self {
        case .red: tr("Красный")
        case .orange: tr("Оранжевый")
        case .yellow: tr("Жёлтый")
        case .lime: tr("Салатовый")
        case .green: tr("Зелёный")
        case .teal: tr("Бирюзовый")
        case .sky: tr("Голубой")
        case .blue: tr("Синий")
        case .indigo: tr("Индиго")
        case .purple: tr("Фиолетовый")
        case .pink: tr("Розовый")
        case .brown: tr("Коричневый")
        case .gray: tr("Серый")
        }
    }
}

/// Предложение модели. Применяется только после согласия человека.
struct Suggestion: Codable, Hashable {
    var tags: [String] = []
    var folderID: String?
    var newFolder: String?

    var isEmpty: Bool { tags.isEmpty && folderID == nil && newFolder == nil }
}

/// Кусок текста со страницы, который человек сохранил.
struct Highlight: Identifiable, Hashable, Codable {
    var id = UUID().uuidString
    var text: String
    var createdAt = Date.now
}

struct Bookmark: Identifiable, Hashable {
    var id = UUID().uuidString
    var url: String
    var title: String
    var titleLocked = false
    var summary = ""
    /// Описание написал человек, поэтому сайт и модель его не меняют.
    var summaryLocked = false
    /// Одна закладка может лежать сразу в нескольких папках.
    var folderIDs: [String] = []
    var tags: [String] = []
    /// Заметка человека. Ни сайт, ни модель её не трогают.
    var note = ""
    var highlights: [Highlight] = []
    var createdAt = Date.now
    var screenshot: String?
    var captureError: String?
    var suggestion: Suggestion?
    var organizedAt: Date?
    /// Копия страницы в PDF на случай, если сайт исчезнет.
    var copy: String?
    var openedAt: Date?
    var checkedAt: Date?
    /// Почему ссылка больше не работает.
    var linkError: String?
    var readAt: Date?
    var remindAt: Date?
    /// Когда человек сказал «оставить» забытой закладке.
    var keptAt: Date?

    var host: String { URLTools.host(url) }
    var lastSeen: Date { [createdAt, openedAt, keptAt].compactMap { $0 }.max() ?? createdAt }
}
