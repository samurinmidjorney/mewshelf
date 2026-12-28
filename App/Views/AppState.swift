import SwiftUI

enum ActiveSheet: Identifiable {
    case add(String, title: String? = nil)
    case folder(Folder, isNew: Bool)
    case mergeTags
    case renameTag(String)
    case remind([String])
    case lock(Folder)
    var id: String {
        switch self {
        case .add: "add"
        case .folder(let f, _): "folder-\(f.id)"
        case .mergeTags: "merge"
        case .renameTag(let t): "tag-\(t)"
        case .remind(let ids): "remind-\(ids.joined())"
        case .lock(let f): "lock-\(f.id)"
        }
    }
}

enum SettingsTab { case general, model, browsers, agents, data }

@Observable
final class AppState {
    /// На какой вкладке открыть настройки.
    var settingsTab = SettingsTab.general
    var scope: Scope = .all {
        didSet {
            guard scope != oldValue else { return }
            (selection, query) = ([], "")
            if scope == .chat { chatFolder = if case .folder(let id) = oldValue { id } else { nil } }
        }
    }
    /// Папка, из которой пришли в чат: новый разговор можно начать только по ней.
    private(set) var chatFolder: String?
    /// Выбранное держим только среди того, что видно: иначе ⌫ удалила бы и спрятанное поиском.
    var query = "" { didSet { if query != oldValue { selection = [] } } }
    var selection: Set<String> = []
    var anchor: String?
    /// Куда прокрутить список. Меняется только при выборе стрелками, щелчок список не двигает.
    var scrollTarget: String?
    /// Новая папка появится в списке слева, поэтому свёрнутый раздел открываем.
    var sheet: ActiveSheet? { didSet { if case .folder(_, isNew: true) = sheet { fold(.folders, false) } } }
    /// Место в списке, где стояла удалённая закладка: стрелки продолжают оттуда, а не с начала.
    @ObservationIgnored private var place: Int?
    /// Главное окно. По нему видно, что ⌘⌫ нажали именно в нём, а не в настройках.
    @ObservationIgnored weak var window: NSWindow?
    var focusSearch = 0
    /// Сколько закладок добавлено с запуска. По нему кот узнаёт о новых.
    var saved = 0
    /// Первый запуск: кот большой и посреди окна.
    var isWelcoming = Welcome.isNeeded()
    var importing = false
    var exporting = false
    var folderToDelete: Folder?
    /// Папка, с которой хотят снять пароль.
    var folderToUnlock: Folder?
    /// Не запоминаем между запусками, чтобы закладки не «пропадали» без видимой причины.
    var filter = ReadFilter.all { didSet { if filter != oldValue { selection = [] } } }
    /// Панель справа открывает и закрывает только человек, поэтому сетка не перестраивается сама.
    var showsDetails: Bool { didSet { UserDefaults.standard.set(showsDetails, forKey: "view.details") } }
    /// История разговоров слева от чата.
    var showsHistory: Bool { didSet { UserDefaults.standard.set(showsHistory, forKey: "view.history") } }
    /// Ширина панелей, которую выбрал человек.
    var widths: [Panel: CGFloat] { didSet { UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: widths.map { ($0.key.rawValue, Double($0.value)) }), forKey: "view.widths") } }
    var sort: SortOrder { didSet { UserDefaults.standard.set(sort.rawValue, forKey: "view.sort") } }
    var isList: Bool { didSet { UserDefaults.standard.set(isList, forKey: "view.list") } }
    var expanded: Set<String> { didSet { UserDefaults.standard.set(Array(expanded), forKey: "view.expanded") } }
    /// Разделы списка слева, которые свернул человек.
    enum Section: String { case folders, tags }
    var folded: Set<String> { didSet { UserDefaults.standard.set(Array(folded), forKey: "view.folded") } }
    func isFolded(_ section: Section) -> Bool { folded.contains(section.rawValue) }
    func fold(_ section: Section, _ isFolded: Bool) { if isFolded { folded.insert(section.rawValue) } else { folded.remove(section.rawValue) } }

    init() {
        showsDetails = UserDefaults.standard.bool(forKey: "view.details")
        showsHistory = UserDefaults.standard.object(forKey: "view.history") as? Bool ?? true
        widths = (UserDefaults.standard.dictionary(forKey: "view.widths") as? [String: Double] ?? [:]).reduce(into: [:]) { widths, item in if let panel = Panel(rawValue: item.key) { widths[panel] = item.value } }
        sort = SortOrder(rawValue: UserDefaults.standard.string(forKey: "view.sort") ?? "") ?? .new
        isList = UserDefaults.standard.bool(forKey: "view.list")
        expanded = Set(UserDefaults.standard.stringArray(forKey: "view.expanded") ?? [])
        folded = Set(UserDefaults.standard.stringArray(forKey: "view.folded") ?? [])
    }

    var folderID: String? { if case .folder(let id) = scope { id } else { nil } }
    var tag: String? { if case .tag(let tag) = scope { tag } else { nil } }
    /// Есть ли здесь панель подробностей: в чате и в папке с паролем её нет.
    func hasDetails(_ library: Library) -> Bool { scope != .chat && library.folder(folderID)?.isLocked != true }

    func click(_ id: String, in visible: [Bookmark]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.remove(id) == nil { selection.insert(id) }
            anchor = id
        } else if flags.contains(.shift), let anchor, let a = visible.firstIndex(where: { $0.id == anchor }),
                  let b = visible.firstIndex(where: { $0.id == id }) {
            selection = Set(visible[min(a, b)...max(a, b)].map(\.id))
        } else {
            selection = [id]
            anchor = id
        }
    }

    /// Удаляет выбранное из того, что сейчас в списке.
    func deleteSelection(in visible: [Bookmark], _ library: Library) {
        let ids = selection.intersection(visible.map(\.id))
        guard !ids.isEmpty else { return }
        place = visible.firstIndex { ids.contains($0.id) }
        selection = []
        library.delete(ids)
    }

    /// Показывает закладку в списке, что бы ни было включено до этого.
    func reveal(_ id: String, in scope: Scope) {
        self.scope = scope
        (filter, query) = (.all, "")
        (selection, anchor, scrollTarget) = ([id], id, id)
    }

    /// Тег переименовали или вложили в другой: открытый список остаётся на нём.
    func follow(_ old: String, to new: String) {
        guard let tag, TagTools.isInside(tag, old), !(TagTools.isInside(new, old) && TagTools.isInside(tag, new)) else { return }
        scope = .tag(new + tag.dropFirst(old.count))
    }

    func step(_ delta: Int, in visible: [Bookmark]) {
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.id == anchor && selection.contains($0.id) }
        let next = current.map { min(max($0 + delta, 0), visible.count - 1) } ?? min(place ?? 0, visible.count - 1)
        place = nil
        selection = [visible[next].id]
        anchor = visible[next].id
        scrollTarget = anchor
    }
}

func applyTheme(_ theme: String) {
    NSApp.appearance = switch theme {
    case "light": NSAppearance(named: .aqua)
    case "dark": NSAppearance(named: .darkAqua)
    default: nil
    }
}
