import SwiftUI
import UniformTypeIdentifiers

struct ContentPane: View {
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures
    @Environment(Organizer.self) private var organizer
    @Environment(LinkChecker.self) private var links
    @Environment(AppState.self) private var state
    @Environment(\.openSettings) private var openSettings
    @Environment(ChromeSync.self) private var chrome
    @FocusState private var focus: Field?
    @State private var width: CGFloat = 800
    /// Из чата пришли по ⌘F: курсор сразу в поиске.
    @State private var startsInSearch = false
    /// Окно узкое и подробности открыты: кнопки без подписей, чтобы поместился поиск.
    private var isNarrow: Bool { width < 480 }
    private enum Field { case search, items }

    private var columns: Int { max(1, Int((width - Space.xl * 2 + Space.l) / (260 + Space.l))) }

    var body: some View {
        if state.scope == .chat { ChatPane().onChange(of: state.focusSearch) { startsInSearch = true; state.scope = .all } }
        else if let folder = library.folder(state.folderID), folder.isLocked { LockedPane(folder: folder).id(folder.id) }
        else { bookmarks }
    }

    @ViewBuilder private var bookmarks: some View {
        @Bindable var state = state
        let items = library.visible(state.scope, query: state.query, sort: state.sort, filter: state.filter)
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Icon("search", size: 16).foregroundStyle(Color.ink2)
                    TextField("Поиск", text: $state.query).textFieldStyle(.plain).focused($focus, equals: .search)
                        .onKeyPress(.escape) { state.query = ""; focus = .items; return .handled }
                    if !state.query.isEmpty { IconButton("x", tr("Очистить"), size: 24) { state.query = "" } }
                }
                .padding(.horizontal, Space.s).frame(height: 32)
                .background(Color.hover, in: .rect(cornerRadius: Radius.control))
                HStack(spacing: Space.xs) {
                    SortMenu()
                    IconButton("layout-grid", tr("Карточки"), on: !state.isList) { state.isList = false }
                    IconButton("list", tr("Список"), on: state.isList) { state.isList = true }
                    IconButton("layout-sidebar-right", state.showsDetails ? tr("Скрыть подробности") : tr("Подробности"), on: state.showsDetails) { state.showsDetails.toggle() }
                }
                Button { state.sheet = .add("") } label: { HStack(spacing: Space.xs) { Icon("plus", size: 16); if !isNarrow { Text("Добавить") } } }.buttonStyle(.primaryPill).tip(tr("Добавить закладку")).accessibilityLabel("Добавить")
            }
            .padding(.horizontal, Space.xl).padding(.top, Space.l).padding(.bottom, Space.s)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) {
                        header(items)
                        if items.isEmpty { empty } else if state.isList { list(items) } else { grid(items) }
                    }
                    .padding(.horizontal, Space.xl).padding(.top, Space.s).padding(.bottom, 72)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { Color.clear.contentShape(.rect).onTapGesture { state.selection = []; focus = .items } }
                }
                .onChange(of: state.scrollTarget, initial: true) { if let id = state.scrollTarget { proxy.scrollTo(id); state.scrollTarget = nil } }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .focusable().focusEffectDisabled().focused($focus, equals: .items)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                let row = state.isList ? 1 : columns
                let delta: Int = switch key.key { case .leftArrow: -1; case .rightArrow: 1; case .upArrow: -row; default: row }
                state.step(delta, in: items)
                return .handled
            }
            .onKeyPress(.return) { library.open(items.filter { state.selection.contains($0.id) }); return .handled }
            .onKeyPress(.escape) { state.selection = []; return .handled }
            .onKeyPress(.delete) { state.deleteSelection(in: items, library); return .handled }
            .onCommand(#selector(NSResponder.selectAll(_:))) { state.selection = Set(items.map(\.id)) }
            .onPasteCommand(of: [.url, .utf8PlainText]) { providers in
                let (library, folderID, tag) = (library, state.folderID, state.tag)
                for provider in providers {
                    _ = provider.loadObject(ofClass: String.self) { @Sendable text, _ in
                        guard let text else { return }
                        Task { @MainActor in library.add(URLTools.extract(text), folderID: folderID, tag: tag) }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { problem }
        .onChange(of: state.focusSearch) { focus = .search }
        .onAppear {
            // Поле поиска только что появилось: курсор встанет в него лишь на следующем шаге.
            let first = startsInSearch ? Field.search : .items
            startsInSearch = false
            Task {
                focus = first
                // Бывает, что поле ещё не готово и курсор в него не встал.
                for _ in 0..<5 where first == .search {
                    try? await Task.sleep(for: .milliseconds(60))
                    if focus == nil { focus = first }
                }
            }
        }
        // Модель выбрали: просьба её выбрать больше не нужна.
        .onChange(of: organizer.settings.isReady) { if organizer.settings.isReady { organizer.clearError() } }
    }

    // MARK: Заголовок

    private var title: (icon: String, name: String, details: String) {
        switch state.scope {
        case .all: ("bookmark", tr("Все закладки"), "")
        case .unsorted: ("inbox", tr("Без папки"), tr("Закладки, которые ещё не разложены"))
        case .review: ("sparkles", tr("На проверку"), tr("Предложения модели. Папки и теги изменятся, только если ты их примешь"))
        case .broken: ("link-off", tr("Не открываются"), tr("Сайт говорит, что страницы больше нет. Сохранённая копия открывается из меню закладки"))
        case .reminders: ("bell", tr("Напоминания"), tr("Сначала те, что раньше"))
        case .forgotten: ("history", tr("Забытые"), tr("Подборка на сегодня из закладок, которые не открывались больше полугода"))
        case .chat: ("message-circle", tr("Спросить закладки"), "")
        case .tag(let tag): ("hash", tag, "")
        case .folder(let id): (library.folder(id)?.icon ?? "folder", library.path(id), library.folder(id)?.details ?? "")
        }
    }

    @ViewBuilder private func header(_ items: [Bookmark]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                if let folder = library.folder(state.folderID) { FolderMark(folder, size: 22, plain: .ink) } else { Icon(title.icon, size: 22) }
                Text(title.name).font(.title).lineLimit(1).truncationMode(.head)
                Text(items.count, format: .number).font(.title).fontWeight(.regular).foregroundStyle(Color.ink2)
                if let folder = library.folder(state.folderID) {
                    IconButton("pencil", tr("Изменить папку"), size: 24) { state.sheet = .folder(folder, isNew: false) }
                }
                if state.filter != .all {
                    Button { state.filter = .all } label: { HStack(spacing: Space.xs) { Text(state.filter.name); Icon("x", size: 12) } }.buttonStyle(.pill).tip(tr("Показать все закладки"))
                }
                Spacer(minLength: Space.l)
                if !isNarrow { actions(items) }
            }
            // Описание относится к названию, поэтому стоит вплотную к нему.
            if !title.details.isEmpty { Text(title.details).foregroundStyle(Color.ink2).textSelection(.enabled).padding(.top, -Space.xs) }
            if isNarrow { HStack(spacing: Space.s) { actions(items) } }
            if let id = state.folderID, !library.children(of: id).isEmpty {
                FlowLayout(spacing: Space.xs) {
                    ForEach(library.children(of: id)) { child in
                        Button { state.expanded.insert(id); state.scope = .folder(child.id) } label: {
                            HStack(spacing: Space.s) { FolderMark(child, size: 15, plain: .ink); Text(child.name) }
                        }.buttonStyle(.pill)
                    }
                }
            }
        }
    }

    /// Что можно сделать со всем списком сразу.
    @ViewBuilder private func actions(_ items: [Bookmark]) -> some View {
        if state.scope == .review, !items.isEmpty {
            Button("Отклонить все") { library.reject(items.map(\.id)) }.buttonStyle(.pill)
            Button("Принять все") { library.accept(items.map(\.id)) }.buttonStyle(.primaryPill)
        } else if state.scope == .broken, !items.isEmpty {
            Button("Проверить снова") { links.check(items.map(\.id)) }.buttonStyle(.pill).disabled(links.remaining > 0)
        } else if state.scope == .forgotten, !items.isEmpty {
            Button("Оставить все") { library.keep(items.map(\.id)) }.buttonStyle(.pill).tip(tr("Следующие полгода Mewshelf о них не напомнит"))
        } else if !items.isEmpty, ![.review, .reminders].contains(state.scope) {
            Button { organizer.add(items.filter { $0.suggestion == nil }.map(\.id)) } label: { HStack(spacing: Space.xs) { Icon("sparkles", size: 16); Text("Разобрать") } }
                .buttonStyle(.pill).tip(tr("Модель предложит теги и папки для закладок в этом списке"))
        }
    }

    /// Лежит поверх сетки и не сдвигает её.
    @ViewBuilder private var problem: some View {
        if let error = organizer.lastError {
            HStack(spacing: Space.s) {
                Icon("alert-circle", size: 16)
                Text(error).lineLimit(2)
                Spacer()
                Button("Настройки") { state.settingsTab = .model; openSettings() }.buttonStyle(.pill)
                IconButton("x", tr("Скрыть"), size: 24) { organizer.clearError() }
            }
            .padding(.leading, Space.s).padding(Space.s).background(Color.card, in: .rect(cornerRadius: Radius.card))
            .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.line) }
            .padding(.horizontal, Space.xl).padding(.bottom, Space.l)
        }
    }

    private var empty: some View {
        VStack(spacing: Space.s) {
            Icon(state.query.isEmpty ? title.icon : "search", size: 32).foregroundStyle(Color.ink2).padding(.bottom, Space.s)
            if !state.query.isEmpty {
                Text("Ничего не нашлось").font(.system(size: 15, weight: .medium))
                Text("Поиск смотрит названия, теги, папки, описания и текст самих страниц").foregroundStyle(Color.ink2)
            } else if state.filter != .all {
                Text(state.filter == .unread ? "Непрочитанных закладок нет" : "Прочитанных закладок нет").font(.system(size: 15, weight: .medium))
                Button("Показать все") { state.filter = .all }.buttonStyle(.pill).padding(.top, Space.s)
            } else if state.scope == .reminders {
                Text("Напоминаний нет").font(.system(size: 15, weight: .medium))
                Text("Напомнить о закладке можно из её меню или из подробностей").foregroundStyle(Color.ink2)
            } else if state.scope == .forgotten {
                Text("На сегодня всё").font(.system(size: 15, weight: .medium))
                Text("Завтра здесь появятся другие забытые закладки").foregroundStyle(Color.ink2)
            } else if library.folder(state.folderID)?.isSmart == true {
                Text("Под условия пока ничего не подходит").font(.system(size: 15, weight: .medium))
                if let folder = library.folder(state.folderID) { Button("Изменить условия…") { state.sheet = .folder(folder, isNew: false) }.buttonStyle(.pill).padding(.top, Space.s) }
            } else if state.scope == .review {
                Text("Всё проверено").font(.system(size: 15, weight: .medium))
                Text("Здесь появятся предложения модели").foregroundStyle(Color.ink2)
            } else if state.scope == .broken {
                Text("Все ссылки работают").font(.system(size: 15, weight: .medium))
            } else if state.scope == .unsorted, !library.bookmarks.isEmpty {
                Text("Всё разложено по папкам").font(.system(size: 15, weight: .medium))
            } else {
                Text("Здесь пока пусто").font(.system(size: 15, weight: .medium))
                Text("Нажми «Добавить», вставь ссылку через ⌘V или перетащи её из браузера").foregroundStyle(Color.ink2)
                if library.bookmarks.isEmpty {
                    HStack(spacing: Space.s) {
                        Button("Импортировать закладки…") { state.importing = true }
                        if chrome.lastContact == nil { Button("Сохранять из браузера…") { state.settingsTab = .browsers; openSettings() } }
                    }
                    .buttonStyle(.pill).padding(.top, Space.s)
                }
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 120)
    }

    // MARK: Закладки

    private func grid(_ items: [Bookmark]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.l, alignment: .top), count: columns), alignment: .leading, spacing: Space.l) {
            ForEach(items) { b in BookmarkCard(bookmark: b).modifier(ItemActions(bookmark: b, items: items) { focus = .items }).id(b.id) }
        }
    }

    private func list(_ items: [Bookmark]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { b in BookmarkRow(bookmark: b).modifier(ItemActions(bookmark: b, items: items) { focus = .items }).id(b.id) }
        }
        .padding(.horizontal, -Space.s)
    }
}

/// Щелчки, перетаскивание и меню: общие для карточек и списка.
struct ItemActions: ViewModifier {
    let bookmark: Bookmark
    let items: [Bookmark]
    let focus: () -> Void
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures
    @Environment(Organizer.self) private var organizer
    @Environment(AppState.self) private var state
    @Environment(Reminders.self) private var reminders
    @Environment(\.openWindow) private var openWindow

    private var ids: [String] { state.selection.contains(bookmark.id) ? items.map(\.id).filter(state.selection.contains) : [bookmark.id] }

    func body(content: Content) -> some View {
        content.contentShape(.rect)
            .onTapGesture { focus(); state.click(bookmark.id, in: items) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { library.open([bookmark]) })
            .draggable(DragItem.lift(.bookmarks(ids, url: URL(string: bookmark.url))))
            .contextMenu {
                Button("Открыть сайт") { library.open(items.filter { ids.contains($0.id) }) }
                Button("Подробности") { if !state.selection.contains(bookmark.id) { state.selection = [bookmark.id]; state.anchor = bookmark.id }; state.showsDetails = true }
                if bookmark.copy != nil { Button("Открыть сохранённую копию") { openWindow(id: "copy", value: bookmark.id) } }
                if bookmark.linkError != nil { Button("Найти на archive.org") { library.openInWebArchive(bookmark) } }
                Button("Скопировать ссылку") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ids.compactMap { library.bookmark($0)?.url }.joined(separator: "\n"), forType: .string)
                }
                Menu("Переместить в") { FolderChoices { library.move(ids, to: $0, from: state.folderID) } }
                Menu("Добавить в папку") { FolderChoices(canClear: false) { if let id = $0 { library.addFolder(id, to: ids) } } }
                Divider()
                let isRead = ids.allSatisfy { library.bookmark($0)?.readAt != nil }
                Button(isRead ? "Отметить непрочитанной" : "Отметить прочитанной") { library.setRead(!isRead, ids) }
                Menu("Напомнить") { RemindChoices(ids: ids, state: state, library: library, reminders: reminders) }
                Divider()
                Button("Разобрать с ИИ") { organizer.add(ids) }
                Button("Обновить снимок и копию") { captures.refresh(ids) }
                Divider()
                Button("Удалить", role: .destructive) { let removed = Set(ids); state.selection.subtract(removed); library.delete(removed) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(state.selection.contains(bookmark.id) ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { state.click(bookmark.id, in: items) }
            .accessibilityAction(named: "Открыть сайт") { library.open([bookmark]) }
    }
}

struct SortMenu: View {
    @Environment(AppState.self) private var state
    @State private var hovering = false
    var body: some View {
        @Bindable var state = state
        Menu {
            Picker("Порядок", selection: $state.sort) { ForEach(SortOrder.allCases) { Text($0.name).tag($0) } }.pickerStyle(.inline)
            Picker("Показывать", selection: $state.filter) { ForEach(ReadFilter.allCases) { Text($0.name).tag($0) } }.pickerStyle(.inline)
        } label: {
            Icon("arrows-sort", size: 16).foregroundStyle(hovering || state.sort != .new || state.filter != .all ? Color.ink : .ink2).frame(width: 32, height: 32)
                .background(hovering ? Color.hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
                .accessibilityElement(children: .ignore).accessibilityLabel("Порядок")
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .onHover { hovering = $0 }.tip(tr("Порядок: \(state.sort.name.lowercased())")).accessibilityLabel("Порядок")
    }
}

struct FolderChoices: View {
    var canClear = true
    /// Папки на выбор. Без списка: все обычные, а для переноса и открытые паролем.
    var rows: [FolderRow]?
    let choose: (String?) -> Void
    @Environment(Library.self) private var library
    var body: some View {
        if canClear {
            Button("Без папки") { choose(nil) }
            Divider()
        }
        ForEach(rows ?? (canClear ? library.openRows : library.plainRows)) { row in Button(library.path(row.id)) { choose(row.id) } }
    }
}

struct SuggestionChips: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    var body: some View {
        if let s = bookmark.suggestion {
            if let folder = library.folder(s.folderID), folder.isPlain { Chip(text: folder.name, icon: folder.icon == FolderMark.dot ? "folder" : folder.icon, suggested: true) }
            if let name = s.newFolder { Chip(text: tr("новая папка: \(name)"), icon: "folder-plus", suggested: true) }
            ForEach(s.tags, id: \.self) { Chip(text: $0, icon: "plus", suggested: true) }
        }
    }
}

/// Маленькие пометки: прочитано, есть заметка, есть напоминание.
struct Marks: View {
    let bookmark: Bookmark
    var body: some View {
        HStack(spacing: Space.xs) {
            if !bookmark.note.isEmpty || !bookmark.highlights.isEmpty { Icon(bookmark.note.isEmpty ? "highlight" : "note", size: 16).tip(bookmark.note.nonEmpty ?? bookmark.highlights.map(\.text).joined(separator: "\n\n")) }
            if let date = bookmark.remindAt { Icon("bell", size: 16).tip(date.formatted(date: .abbreviated, time: .shortened)) }
            if bookmark.readAt != nil { Icon("check", size: 16).tip(tr("Прочитано")) }
        }
        .foregroundStyle(Color.ink2)
    }
}

private struct DueDate: View {
    let date: Date
    var body: some View {
        Text(date, format: .dateTime.day().month(.abbreviated).hour().minute()).lineLimit(1)
            .fontWeight(date < .now ? .semibold : .regular).foregroundStyle(date < .now ? Color.ink : .ink2)
    }
}

struct BookmarkCard: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    @Environment(Organizer.self) private var organizer
    @Environment(AppState.self) private var state
    @State private var hovering = false

    private func coverButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: 16).frame(width: 32, height: 32).background(Color.pane, in: .rect(cornerRadius: Radius.chip)) }
            .buttonStyle(.plain).tip(label).accessibilityLabel(label)
    }

    var body: some View {
        let selected = state.selection.contains(bookmark.id), reviewing = state.scope == .review
        VStack(alignment: .leading, spacing: 0) {
            Cover(bookmark: bookmark).aspectRatio(1.6, contentMode: .fit).clipShape(.rect(cornerRadius: Radius.control))
                .overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.line) }
                .overlay(alignment: .topTrailing) {
                    if hovering {
                        HStack(spacing: Space.xs) {
                            if state.scope == .forgotten { coverButton("check", tr("Оставить")) { library.keep([bookmark.id]) } }
                            if state.scope == .reminders { coverButton("check", tr("Готово")) { library.remind([bookmark.id], at: nil) } }
                            coverButton("info-circle", tr("Подробности")) { state.selection = [bookmark.id]; state.anchor = bookmark.id; state.showsDetails = true }
                            coverButton("arrow-up-right", tr("Открыть сайт")) { library.open([bookmark]) }
                        }
                        .padding(Space.s)
                    }
                }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(bookmark.title).font(.strong).lineLimit(1).tip(bookmark.title)
                HStack(spacing: Space.xs) {
                    FolderDots(bookmark: bookmark)
                    if let text = library.foundText(bookmark.id, query: state.query) { Text(text).lineLimit(1).tip(text) } else if state.scope == .reminders, let date = bookmark.remindAt { DueDate(date: date) } else {
                        Text(bookmark.host).lineLimit(1)
                        if let error = bookmark.linkError ?? (bookmark.screenshot == nil ? bookmark.captureError : nil) { Text(verbatim: "· " + trStored(error)).lineLimit(1).tip(trStored(error)) }
                    }
                    if organizer.isWorking(bookmark.id) { ProgressView().controlSize(.mini).scaleEffect(0.8) }
                    Spacer(minLength: 0)
                    Marks(bookmark: bookmark)
                }
                // Строка со значками не выше строки без них.
                .frame(height: 16).font(.small).foregroundStyle(Color.ink2)
                // Место под теги есть всегда, поэтому высота карточки не зависит от её содержимого.
                FlowLayout(spacing: Space.xs) {
                    if !reviewing { ForEach(bookmark.tags, id: \.self) { Chip(text: $0) } }
                    SuggestionChips(bookmark: bookmark)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: reviewing ? 52 : 24, alignment: .top).clipped()
                .padding(.top, Space.xs)
                if reviewing {
                    HStack(spacing: Space.s) {
                        Button("Принять") { library.accept([bookmark.id]) }.buttonStyle(.primaryPill)
                        Button("Отклонить") { library.reject([bookmark.id]) }.buttonStyle(.pill)
                    }
                    .padding(.top, Space.xs)
                }
            }
            .padding(Space.s)
        }
        .padding(Radius.cardPadding)
        .background(Color.card, in: .rect(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(selected ? Color.ink : hovering ? .line : .clear, lineWidth: selected ? 1.5 : 1) }
        .onHover { hovering = $0 }
    }
}

struct BookmarkRow: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.s) {
            Cover(bookmark: bookmark, pixels: 200, compact: true).frame(width: 64, height: 40).clipShape(.rect(cornerRadius: 4))
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(bookmark.title).font(.strong).lineLimit(1)
                Text(library.foundText(bookmark.id, query: state.query) ?? bookmark.host + (bookmark.linkError.map { " · " + trStored($0) } ?? ""))
                    .font(.small).foregroundStyle(Color.ink2).lineLimit(1)
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.xs) {
                // Показываем столько тегов, сколько помещается целиком: обрезанные до трёх букв ничего не говорят.
                ViewThatFits(in: .horizontal) {
                    ForEach([3, 2, 1, 0], id: \.self) { count in
                        HStack(spacing: Space.xs) { ForEach(bookmark.tags.prefix(count), id: \.self) { Chip(text: $0).fixedSize() } }
                    }
                }
                if bookmark.suggestion != nil { Icon("sparkles", size: 16).foregroundStyle(Color.ink2).tip(tr("Есть предложение модели")) }
            }
            Marks(bookmark: bookmark)
            let folders = bookmark.folderIDs.compactMap(library.folder)
            if let folder = folders.first {
                HStack(spacing: Space.xs) {
                    FolderMark(folder, size: 16)
                    Text(folder.name).lineLimit(1)
                    if folders.count > 1 { Text(verbatim: "+\(folders.count - 1)").monospacedDigit() }
                }
                .font(.small).foregroundStyle(Color.ink2).tip(folders.map { library.path($0.id) }.joined(separator: "\n"))
            }
            if state.scope == .reminders, let date = bookmark.remindAt { DueDate(date: date).font(.small).monospacedDigit() } else { Text(bookmark.createdAt, format: .dateTime.day().month(.abbreviated).year()).font(.small).monospacedDigit().foregroundStyle(Color.ink2) }
        }
        .padding(.horizontal, Space.s).frame(height: 56)
        .background(state.selection.contains(bookmark.id) ? Color.selected : hovering ? .hover : .clear, in: .rect(cornerRadius: Radius.pane))
        .onHover { hovering = $0 }
    }
}
