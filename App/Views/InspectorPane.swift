import SwiftUI

struct InspectorPane: View {
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    var body: some View {
        if state.selection.count == 1, let b = state.selection.first.flatMap(library.bookmark) { BookmarkDetails(bookmark: b).id(b.id) }
        else if state.selection.isEmpty {
            Text("Выбери закладку, чтобы увидеть описание, теги и папку").foregroundStyle(Color.ink2).multilineTextAlignment(.center)
                .padding(Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else { SelectionDetails(ids: Array(state.selection)) }
    }
}

private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) { Text(title).font(.small).foregroundStyle(Color.ink2); content }
    }
}

private struct FolderMenu: View {
    let title: String
    var canClear = true
    let choose: (String?) -> Void
    var body: some View {
        Menu { FolderChoices(canClear: canClear, choose: choose) } label: {
            HStack(spacing: Space.s) {
                Text(title).lineLimit(1).foregroundStyle(Color.ink2)
                Spacer(minLength: 0)
                Icon("chevron-down", size: 16).foregroundStyle(Color.ink2)
            }
            .field().contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

/// Папки закладки. Их может быть несколько.
private struct FolderList: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    var body: some View {
        let folders = bookmark.folderIDs.compactMap(library.folder)
        if !folders.isEmpty {
            FlowLayout(spacing: Space.xs) {
                ForEach(folders) { folder in
                    Button { library.removeFolder(folder.id, from: bookmark.id) } label: {
                        HStack(spacing: Space.xs) { FolderMark(folder, size: 16); Text(folder.name).lineLimit(1); Icon("x", size: 12).foregroundStyle(Color.ink2) }
                            .font(.small).padding(.leading, Space.s).padding(.trailing, Space.xs).frame(height: 24).background(Color.selected, in: .rect(cornerRadius: Radius.chip))
                    }
                    .buttonStyle(.plain).tip(tr("Убрать из папки: \(library.path(folder.id))")).accessibilityLabel("Убрать из папки: \(library.path(folder.id))")
                }
            }
        }
        FolderMenu(title: folders.isEmpty ? tr("Выбрать папку") : tr("Добавить ещё в одну папку"), canClear: false) { if let id = $0 { library.addFolder(id, to: [bookmark.id]) } }
    }
}

/// Выделения со страницы. Щелчок открывает сайт на этом месте.
private struct HighlightList: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        ForEach(bookmark.highlights) { item in
            HStack(alignment: .top, spacing: Space.s) {
                RoundedRectangle(cornerRadius: 2).fill(Color.folder(.yellow)).frame(width: 4)
                Button { open(item) } label: { Text(item.text).lineLimit(8).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    .buttonStyle(.plain).tip(tr("Открыть сайт на этом месте"))
                IconButton("x", tr("Удалить выделение"), size: 24) { library.removeHighlight(item.id, from: bookmark.id) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .contextMenu {
                Button("Скопировать") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string) }
            }
        }
        TextField("Вставь важный кусок текста", text: $text, axis: .vertical).lineLimit(1...6).field().focused($focused)
            .onSubmit(add).onChange(of: focused) { if !focused { add() } }.onDisappear(perform: add)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in add() }
    }

    /// Вставленный текст сохраняется и без клавиши Return: достаточно щёлкнуть в другом месте.
    private func add() {
        if !text.isEmpty, library.addHighlight(text, to: bookmark.id) { text = "" }
    }

    /// Браузер сам прокрутит страницу к тексту, если он там ещё есть.
    private func open(_ item: Highlight) {
        let words = item.text.split(whereSeparator: \.isWhitespace), line = item.text.split(separator: "\n").first.map(String.init) ?? item.text
        let piece = words.count > 12 || line != item.text ? line.split(whereSeparator: \.isWhitespace).prefix(10).joined(separator: " ") : item.text
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._~"))
        guard let encoded = piece.addingPercentEncoding(withAllowedCharacters: allowed), let url = URL(string: bookmark.url + (bookmark.url.contains("#") ? "" : "#") + ":~:text=" + encoded) else { return }
        NSWorkspace.shared.open(url)
        library.update([bookmark.id]) { $0.openedAt = .now }
    }
}

struct BookmarkDetails: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures
    @Environment(Organizer.self) private var organizer
    @Environment(AppState.self) private var state
    @Environment(Reminders.self) private var reminders
    @Environment(\.openWindow) private var openWindow
    @State private var title: String
    @State private var summary: String
    @State private var note: String
    /// Что лежало в полях, пока их не трогали. Пока модель или снимок меняют закладку, по этому видно, писал ли что-то человек.
    @State private var loaded: (title: String, summary: String, note: String)
    @FocusState private var focus: Field?
    private enum Field { case title, summary, note }

    init(bookmark: Bookmark) {
        self.bookmark = bookmark
        _title = State(initialValue: bookmark.title)
        _summary = State(initialValue: bookmark.summary)
        _note = State(initialValue: bookmark.note)
        _loaded = State(initialValue: (bookmark.title, bookmark.summary, bookmark.note))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Cover(bookmark: bookmark, pixels: 1200).aspectRatio(1.6, contentMode: .fit).clipShape(.rect(cornerRadius: Radius.control))
                    .overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.line) }
                    .onTapGesture(count: 2) { library.open([bookmark]) }
                VStack(alignment: .leading, spacing: Space.xs) {
                    TextField("Название", text: $title, axis: .vertical).textFieldStyle(.plain).font(.system(size: 15, weight: .semibold)).lineLimit(1...4)
                        .focused($focus, equals: .title).onSubmit { focus = nil }
                    Button { library.open([bookmark]) } label: {
                        HStack(spacing: Space.xs) { Text(bookmark.host).lineLimit(1); Icon("arrow-up-right", size: 12) }.foregroundStyle(Color.ink2)
                    }
                    .buttonStyle(.plain).tip(bookmark.url)
                    if let error = bookmark.linkError { Text("Ссылка не работает: \(trStored(error).lowercased())").font(.small).foregroundStyle(Color.ink2) }
                    else if let error = bookmark.captureError { Text("Снимок не обновился: \(trStored(error))").font(.small).foregroundStyle(Color.ink2) }
                }
                if bookmark.linkError != nil {
                    HStack(spacing: Space.s) {
                        if bookmark.copy != nil { Button("Открыть копию") { openWindow(id: "copy", value: bookmark.id) }.buttonStyle(.primaryPill) }
                        Button("Найти на archive.org") { library.openInWebArchive(bookmark) }.buttonStyle(.pill)
                    }
                }
                if bookmark.suggestion != nil { suggestion }
                HStack(spacing: Space.s) {
                    let isRead = bookmark.readAt != nil
                    Button { library.setRead(!isRead, [bookmark.id]) } label: { HStack(spacing: Space.xs) { Icon(isRead ? "circle-check" : "circle-dashed", size: 16); Text(isRead ? "Прочитано" : "Не прочитано") } }
                        .buttonStyle(.compactPill).tip(isRead ? tr("Отметить непрочитанной") : tr("Отметить прочитанной"))
                    Menu { RemindChoices(ids: [bookmark.id], state: state, library: library, reminders: reminders) } label: {
                        HStack(spacing: Space.xs) { Icon("bell", size: 16); Text(bookmark.remindAt.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute()) } ?? tr("Напомнить")).lineLimit(1) }
                            .font(.strong).padding(.horizontal, Space.s).frame(height: 32).background(Color.selected, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
                Section(title: tr("Папки")) { FolderList(bookmark: bookmark) }
                Section(title: tr("Теги")) { TagEditor(tags: bookmark.tags, ids: [bookmark.id]) }
                Section(title: tr("Описание")) {
                    TextField("Что это и зачем пригодится", text: $summary, axis: .vertical).lineLimit(2...10).field().focused($focus, equals: .summary)
                }
                Section(title: tr("Заметка")) {
                    TextField("Мысли, для себя", text: $note, axis: .vertical).lineLimit(2...20).field().focused($focus, equals: .note)
                }
                Section(title: tr("Выделения")) { HighlightList(bookmark: bookmark) }
                HStack(spacing: Space.xs) {
                    if organizer.isWorking(bookmark.id) { ProgressView().controlSize(.small).frame(width: 32, height: 32) }
                    else { IconButton("sparkles", tr("Разобрать с ИИ")) { save(); organizer.add([bookmark.id]) } }
                    if captures.isWorking(bookmark.id) { ProgressView().controlSize(.small).frame(width: 32, height: 32) }
                    else { IconButton("refresh", tr("Обновить снимок и копию")) { captures.refresh([bookmark.id]) } }
                    if bookmark.copy != nil { IconButton("file-text", tr("Открыть сохранённую копию")) { openWindow(id: "copy", value: bookmark.id) } }
                    IconButton("copy", tr("Скопировать ссылку")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(bookmark.url, forType: .string)
                        library.show(tr("Ссылка скопирована"))
                    }
                    IconButton("trash", tr("Удалить")) { state.selection = []; library.delete([bookmark.id]) }
                    Spacer()
                    Text(bookmark.createdAt, format: .dateTime.day().month().year()).font(.small).foregroundStyle(Color.ink2)
                }
                // Значок внутри кнопки отступает на 8: так его край встаёт в одну линию с полями.
                .padding(.leading, -Space.s)
            }
            .padding(Space.l)
        }
        .scrollIndicators(.never)
        .onChange(of: focus) { save() }
        // Поле, в котором ничего не писали, показывает новое значение. Начатый текст не трогаем.
        .onChange(of: bookmark.title) { if title == loaded.title { title = bookmark.title; loaded.title = title } }
        .onChange(of: bookmark.summary) { if summary == loaded.summary { summary = bookmark.summary; loaded.summary = summary } }
        .onChange(of: bookmark.note) { if note == loaded.note { note = bookmark.note; loaded.note = note } }
        .onDisappear(perform: save)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in save() }
    }

    private var suggestion: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Модель предлагает").font(.small).foregroundStyle(Color.ink2)
            FlowLayout(spacing: Space.xs) { SuggestionChips(bookmark: bookmark) }
            HStack(spacing: Space.s) {
                Button("Принять") { library.accept([bookmark.id]) }.buttonStyle(.primaryPill)
                Button("Отклонить") { library.reject([bookmark.id]) }.buttonStyle(.pill)
            }
        }
        .padding(Space.l).frame(maxWidth: .infinity, alignment: .leading).background(Color.card, in: .rect(cornerRadius: Radius.card))
    }

    /// Пишет только то, что человек действительно поменял.
    private func save() {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let name = trimmed(title), text = trimmed(summary), own = trimmed(note), was = loaded
        // Пустое название не сохраняем, а возвращаем прежнее.
        if name.isEmpty { title = was.title }
        // Скрытые папки могли уже закрыться: закладки на экране нет, но написанное всё равно сохраняем.
        let saved = library.update([bookmark.id]) { b in
            if !name.isEmpty, title != was.title, name != b.title { b.title = name; b.titleLocked = true }
            if summary != was.summary, text != b.summary { b.summary = text; b.summaryLocked = !text.isEmpty }
            if note != was.note, own != b.note { b.note = own }
        }
        if saved { loaded = (title, summary, note) }
    }
}

struct TagEditor: View {
    let tags: [String], ids: [String]
    @Environment(Library.self) private var library
    @State private var text = ""
    @FocusState private var focused: Bool

    private var matches: [String] {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        return library.tagCounts.filter { !tags.contains($0.key) && (query.isEmpty || $0.key.localizedStandardContains(query)) }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(8).map(\.key)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !tags.isEmpty {
                FlowLayout(spacing: Space.xs) {
                    ForEach(tags, id: \.self) { tag in
                        Button { library.removeTag(tag, from: ids) } label: {
                            HStack(spacing: Space.xs) { Text(tag).lineLimit(1); Icon("x", size: 12).foregroundStyle(Color.ink2) }
                                .font(.small).padding(.leading, Space.s).padding(.trailing, Space.xs).frame(height: 24)
                                .background(Color.selected, in: .rect(cornerRadius: Radius.chip))
                        }
                        .buttonStyle(.plain).tip(tr("Убрать тег")).accessibilityLabel("Убрать тег \(tag)")
                    }
                }
            }
            TextField("Добавить тег", text: $text).field().focused($focused).onSubmit { add(text.components(separatedBy: ",")) }
            if focused, !matches.isEmpty {
                FlowLayout(spacing: Space.xs) { ForEach(matches, id: \.self) { tag in Button { add([tag]) } label: { Chip(text: tag, icon: "plus") }.buttonStyle(.plain) } }
            }
        }
    }

    private func add(_ new: [String]) {
        library.addTags(new, to: ids)
        text = ""
        focused = true
    }
}

struct SelectionDetails: View {
    let ids: [String]
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures
    @Environment(Organizer.self) private var organizer
    @Environment(AppState.self) private var state

    var body: some View {
        let common = ids.compactMap(library.bookmark).map { Set($0.tags) }.reduce(nil as Set<String>?) { $0?.intersection($1) ?? $1 } ?? []
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Выбрано: \(ids.count)").font(.system(size: 15, weight: .semibold))
            Section(title: tr("Папка")) { FolderMenu(title: tr("Переместить в…")) { library.move(ids, to: $0, from: state.folderID) } }
            Section(title: tr("Общие теги")) { TagEditor(tags: common.sorted(), ids: ids) }
            VStack(spacing: Space.s) {
                let isRead = ids.allSatisfy { library.bookmark($0)?.readAt != nil }
                action("check", isRead ? tr("Отметить непрочитанными") : tr("Отметить прочитанными")) { library.setRead(!isRead, ids) }
                action("sparkles", tr("Разобрать с ИИ")) { organizer.add(ids) }
                action("refresh", tr("Обновить снимки и копии")) { captures.refresh(ids) }
                action("trash", tr("Удалить")) { state.selection = []; library.delete(Set(ids)) }
            }
            Spacer()
        }
        .padding(Space.l).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func action(_ icon: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { HStack(spacing: Space.s) { Icon(icon, size: 16); Text(title); Spacer() } }.buttonStyle(.pill)
    }
}
