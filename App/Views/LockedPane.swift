import SwiftUI

/// Папка с паролем: либо поле для пароля, либо её закладки.
struct LockedPane: View {
    let folder: Folder
    @Environment(Library.self) private var library
    var body: some View { if library.isOpen(folder.id) { LockedList(folder: folder) } else { LockScreen(folder: folder) } }
}

// MARK: Пароль

/// Поле пароля. Глазок показывает набранное.
struct PasswordField: View {
    let title: String
    @Binding var text: String
    @Binding var isShown: Bool
    var hasEye = true
    let submit: () -> Void
    @FocusState.Binding var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.xs) {
            Group { if isShown { TextField(title, text: $text).autocorrectionDisabled() } else { SecureField(title, text: $text) } }
                .textFieldStyle(.plain).font(.base).focused($isFocused).onSubmit(submit)
            if hasEye { IconButton(isShown ? "eye-off" : "eye", isShown ? tr("Скрыть пароль") : tr("Показать пароль"), size: 24) { isShown.toggle(); Task { isFocused = true } } }
        }
        .padding(.leading, 10).padding(.trailing, Space.xs).frame(height: 32)
        .background(Color.hover, in: .rect(cornerRadius: Radius.control))
    }
}

struct NewPassword {
    var first = "", second = ""
    var isReady: Bool { FolderLock.isAllowed(first) && first == second }

    /// Что поправить. Пока человек печатает второй раз и всё совпадает, не торопим.
    var advice: String {
        if !FolderLock.isTypable(first) { return tr("Только латинские буквы, цифры и знаки: такой пароль вводится в любой раскладке") }
        if first.count < FolderLock.shortest { return tr("Не короче шести символов. Надёжнее всего несколько слов подряд") }
        if !first.hasPrefix(second) { return tr("Пароли не совпадают") }
        return isReady ? tr("Пароли совпадают") : tr("Введи пароль ещё раз")
    }
}

struct NewPasswordFields: View {
    @Binding var password: NewPassword
    let submit: () -> Void
    @State private var isShown = false
    @FocusState private var first: Bool
    @FocusState private var second: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            PasswordField(title: tr("Пароль"), text: $password.first, isShown: $isShown, submit: { second = true }, isFocused: $first)
            PasswordField(title: tr("Пароль ещё раз"), text: $password.second, isShown: $isShown, hasEye: false, submit: submit, isFocused: $second)
            Text(password.advice).font(.small).foregroundStyle(Color.ink2).lineLimit(2, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: Space.s) {
                Icon("alert-triangle", size: 16).padding(.top, 1)
                Text("Узнать или сбросить пароль нельзя: запомни его или запиши. После пяти ошибок подряд папка удалится вместе со ссылками.").fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.m).frame(maxWidth: .infinity, alignment: .leading).background(Color.hover, in: .rect(cornerRadius: Radius.control))
        }
        .onAppear { Task { first = true } }
    }
}

/// Закрывает паролем папку, которая уже есть.
struct LockSheet: View {
    let folder: Folder
    @State private var password = NewPassword()
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss

    private var isWorking: Bool { library.checking != nil }

    var body: some View {
        let count = library.count(in: folder), canLock = library.canLock(folder.id) || isWorking
        SheetFrame(title: tr("Закрыть папку «\(folder.name)» паролем"), note: isWorking ? tr("Шифрую…") : nil) {
            if canLock {
                Text(count == 0 ? tr("Ссылки в этой папке будут зашифрованы. Модели, агенты и браузер их не увидят. Название папки останется видно.")
                     : tr("Закладок внутри: \(count). Они зашифруются, останутся только в этой папке и пропадут из списков, поиска, тегов и резервных копий Полки. Модели, агенты и браузер их не увидят. Название папки останется видно."))
                    .foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                NewPasswordFields(password: $password, submit: save).disabled(isWorking)
            } else {
                Text("Внутри есть другие папки, а в папке с паролем могут быть только ссылки. Сначала вынеси или удали вложенные папки.").foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            CancelButton(title: canLock ? tr("Отмена") : tr("Понятно")).disabled(isWorking)
            if canLock { Button("Закрыть паролем", action: save).buttonStyle(.primaryPill).keyboardShortcut(.defaultAction).disabled(!password.isReady || isWorking) }
        }
        .interactiveDismissDisabled(isWorking)
    }

    private func save() {
        guard password.isReady, !isWorking else { return }
        Task {
            if await library.lock(folder.id, password: password.first) {
                state.scope = .folder(folder.id)
                library.show(tr("Папка под паролем. Сейчас она открыта, закрыть её можно кнопкой с замком"), seconds: 6)
            }
            dismiss()
        }
    }
}

private struct LockScreen: View {
    let folder: Folder
    @State private var text = ""
    @State private var isShown = false
    @State private var attempt: Library.Attempt?
    @State private var isPaused = false
    @State private var shakes = 0
    @FocusState private var isFocused: Bool
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isChecking: Bool { library.checking != nil }

    private var status: String {
        let lock = library.locks[folder.id], left = lock?.left ?? FolderLock.limit
        if attempt == .letters { return tr("В пароле только латинские буквы, цифры и знаки. Проверь раскладку, попытка не потрачена.") }
        if left == 1 { return tr("Осталась последняя попытка. Если пароль снова не подойдёт, папка и все ссылки в ней удалятся навсегда.") }
        if lock?.mistakes ?? 0 == 0 { return tr("После пяти ошибок подряд папка удалится вместе со ссылками") }
        if case .wrong = attempt { return tr("Пароль не подошёл. Осталось попыток: \(left)") }
        return tr("Осталось попыток: \(left)")
    }

    var body: some View {
        let isLast = library.locks[folder.id]?.left == 1
        VStack(spacing: Space.s) {
            Icon("lock", size: 32).foregroundStyle(Color.ink2).padding(.bottom, Space.xs)
            Text(folder.name).font(.system(size: 15, weight: .medium)).lineLimit(1)
            Text("Папка закрыта паролем").foregroundStyle(Color.ink2)
            HStack(spacing: Space.s) {
                PasswordField(title: tr("Пароль"), text: $text, isShown: $isShown, submit: submit, isFocused: $isFocused)
                Button(action: submit) { Text("Открыть").opacity(isChecking ? 0 : 1).overlay { if isChecking { ProgressView().controlSize(.small) } } }
                    .buttonStyle(.primaryPill).disabled(text.isEmpty || isChecking || isPaused)
            }
            .frame(width: 320).padding(.top, Space.m)
            // Поле качает головой, как на экране входа в macOS.
            .keyframeAnimator(initialValue: CGFloat(0), trigger: shakes) { view, x in view.offset(x: x) } keyframes: { _ in
                KeyframeTrack { for x in [-7, 7, -5, 5, -2, 0] as [CGFloat] { CubicKeyframe(x, duration: 0.06) } }
            }
            // Место под текст есть всегда, поэтому поле не прыгает.
            Text(status).fontWeight(isLast ? .medium : .regular).foregroundStyle(isLast ? Color.ink : .ink2).multilineTextAlignment(.center)
                .frame(width: 320, height: 52, alignment: .top).padding(.top, Space.xs)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { Task { isFocused = true } }
        .onChange(of: text) { if attempt == .letters { attempt = nil } }
    }

    private func submit() {
        guard !text.isEmpty, !isChecking, !isPaused else { return }
        Task {
            let result = await library.open(folder.id, password: text)
            attempt = result
            guard case .wrong = result else { return }
            // Поле пустое, поэтому лишнее нажатие Return вторую попытку не потратит.
            text = ""
            if !reduceMotion { shakes += 1 }
            isPaused = true
            try? await Task.sleep(for: .seconds(1))
            isPaused = false
            isFocused = true
        }
    }
}

// MARK: Закладки

private struct LockedList: View {
    let folder: Folder
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @FocusState private var focus: Field?
    @State private var width: CGFloat = 800
    @State private var selected: String?
    private enum Field { case search, items }
    private var isNarrow: Bool { width < 480 }
    private var columns: Int { max(1, Int((width - Space.xl * 2 + Space.l) / (260 + Space.l))) }

    var body: some View {
        @Bindable var state = state
        let items = library.lockedItems(in: folder.id, query: state.query)
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Icon("search", size: 16).foregroundStyle(Color.ink2)
                    TextField("Поиск в этой папке", text: $state.query).textFieldStyle(.plain).focused($focus, equals: .search)
                        .onKeyPress(.escape) { state.query = ""; focus = .items; return .handled }
                    if !state.query.isEmpty { IconButton("x", tr("Очистить"), size: 20) { state.query = "" } }
                }
                .padding(.horizontal, 10).frame(height: 32)
                .background(Color.hover, in: .rect(cornerRadius: Radius.control))
                HStack(spacing: 2) {
                    IconButton("layout-grid", tr("Карточки"), on: !state.isList) { state.isList = false }
                    IconButton("list", tr("Список"), on: state.isList) { state.isList = true }
                }
                Button { library.closeFolders(folder.id) } label: { HStack(spacing: Space.xs) { Icon("lock", size: 15); if !isNarrow { Text("Закрыть папку") } } }.buttonStyle(.pill).tip(tr("Закрыть папку. Открыть её снова можно будет только паролем")).accessibilityLabel("Закрыть папку")
                Button { state.sheet = .add("") } label: { HStack(spacing: Space.xs) { Icon("plus", size: 15); if !isNarrow { Text("Добавить") } } }.buttonStyle(.primaryPill).tip(tr("Добавить закладку")).accessibilityLabel("Добавить")
            }
            .padding(.horizontal, Space.xl).padding(.top, Space.l).padding(.bottom, Space.m)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) {
                        header(items.count)
                        if items.isEmpty { empty } else if state.isList { list(items) } else { grid(items) }
                    }
                    .padding(.horizontal, Space.xl).padding(.top, Space.s).padding(.bottom, 72)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { Color.clear.contentShape(.rect).onTapGesture { selected = nil; focus = .items } }
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                    let row = state.isList ? 1 : columns
                    let delta: Int = switch key.key { case .leftArrow: -1; case .rightArrow: 1; case .upArrow: -row; default: row }
                    step(delta, in: items)
                    if let selected { proxy.scrollTo(selected) }
                    return .handled
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .focusable().focusEffectDisabled().focused($focus, equals: .items)
            .onKeyPress(.return) { if let selected { library.openLocked(selected, in: folder.id) }; return .handled }
            .onKeyPress(.escape) { selected = nil; return .handled }
            .onKeyPress(.delete) { if let selected { library.deleteLocked(selected, in: folder.id) }; return .handled }
            .onPasteCommand(of: [.url, .utf8PlainText]) { providers in
                let (library, id) = (library, folder.id)
                for provider in providers {
                    _ = provider.loadObject(ofClass: String.self) { @Sendable text, _ in
                        guard let text else { return }
                        Task { @MainActor in library.add(URLTools.extract(text), folderID: id) }
                    }
                }
            }
        }
        .onChange(of: state.focusSearch) { focus = .search }
        .onAppear { Task { focus = .items } }
    }

    private func step(_ delta: Int, in items: [LockedItem]) {
        guard !items.isEmpty else { return }
        let next = items.firstIndex { $0.id == selected }.map { min(max($0 + delta, 0), items.count - 1) } ?? 0
        selected = items[next].id
    }

    private func header(_ count: Int) -> some View {
        HStack(spacing: Space.s) {
            FolderMark(folder, size: 22, plain: .ink)
            Text(library.path(folder.id)).font(.title).lineLimit(1).truncationMode(.head)
            Text(count, format: .number).font(.title).fontWeight(.regular).foregroundStyle(Color.ink2)
            IconButton("pencil", tr("Изменить папку"), size: 26) { state.sheet = .folder(folder, isNew: false) }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 30)
    }

    private var empty: some View {
        VStack(spacing: Space.s) {
            Icon(state.query.isEmpty ? "lock-open" : "search", size: 32).foregroundStyle(Color.ink2).padding(.bottom, Space.xs)
            Text(state.query.isEmpty ? "Здесь пока пусто" : "Ничего не нашлось").font(.system(size: 15, weight: .medium))
            if state.query.isEmpty { Text("Нажми «Добавить», вставь ссылку через ⌘V или перетащи сюда закладку из другой папки").foregroundStyle(Color.ink2) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 120)
    }

    private func grid(_ items: [LockedItem]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.l, alignment: .top), count: columns), alignment: .leading, spacing: Space.l) {
            ForEach(items) { item in LockedCard(bookmark: item.bookmark, folder: folder.id, isSelected: selected == item.id).modifier(actions(item)).id(item.id) }
        }
    }

    private func list(_ items: [LockedItem]) -> some View {
        LazyVStack(spacing: 1) {
            ForEach(items) { item in LockedRow(bookmark: item.bookmark, folder: folder.id, isSelected: selected == item.id).modifier(actions(item)).id(item.id) }
        }
        .padding(.horizontal, -Space.s)
    }

    private func actions(_ item: LockedItem) -> LockedActions { LockedActions(bookmark: item.bookmark, folder: folder.id) { selected = item.id; focus = .items } }
}

private struct LockedActions: ViewModifier {
    let bookmark: Bookmark
    let folder: String
    let select: () -> Void
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.contentShape(.rect)
            .onTapGesture(perform: select)
            .simultaneousGesture(TapGesture(count: 2).onEnded { library.openLocked(bookmark.id, in: folder) })
            .draggable(DragItem.lift(.bookmarks([bookmark.id], url: URL(string: bookmark.url))))
            .contextMenu {
                Button("Открыть сайт") { library.openLocked(bookmark.id, in: folder) }
                if bookmark.copy != nil { Button("Открыть сохранённую копию") { openWindow(id: "copy", value: bookmark.id) } }
                Button("Скопировать ссылку") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bookmark.url, forType: .string)
                }
                Menu("Вынести в") { FolderChoices(rows: library.plainRows) { library.move([bookmark.id], to: $0) } }
                Divider()
                Button("Обновить снимок и копию") { captures.add([bookmark.id], lockedIn: folder) }
                Divider()
                Button("Удалить", role: .destructive) { library.deleteLocked(bookmark.id, in: folder) }
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityAction { select() }
            .accessibilityAction(named: "Открыть сайт") { library.openLocked(bookmark.id, in: folder) }
    }
}

/// Снимок расшифровывается только в память.
private struct LockedCover: View {
    let bookmark: Bookmark
    let folder: String
    var compact = false
    @State private var image: NSImage?
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures

    var body: some View {
        let isWorking = captures.isWorking(bookmark.id)
        ZStack {
            Color.selected
            if image == nil {
                if isWorking { ProgressView().controlSize(.small) }
                else { Text(bookmark.host.prefix(1).uppercased()).font(.system(size: compact ? 14 : 34, weight: .semibold)).foregroundStyle(Color.ink2) }
            }
            Color.clear.overlay(alignment: .top) { if let image { Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill) } }.clipped()
        }
        // После нового снимка меняется и время проверки.
        .task(id: "\(bookmark.screenshot ?? "") \(bookmark.checkedAt?.timeIntervalSince1970 ?? 0)") {
            if bookmark.screenshot != nil, let new = await library.lockedImage(bookmark.id, in: folder) { image = new }
        }
    }
}

private struct LockedCard: View {
    let bookmark: Bookmark
    let folder: String
    let isSelected: Bool
    @Environment(Library.self) private var library
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LockedCover(bookmark: bookmark, folder: folder).aspectRatio(1.6, contentMode: .fit).clipShape(.rect(cornerRadius: Radius.control))
                .overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.line) }
                .overlay(alignment: .topTrailing) {
                    if hovering {
                        Button { library.openLocked(bookmark.id, in: folder) } label: { Icon("arrow-up-right", size: 16).frame(width: 28, height: 28).background(Color.pane, in: .rect(cornerRadius: Radius.chip)) }
                            .buttonStyle(.plain).tip(tr("Открыть сайт")).accessibilityLabel("Открыть сайт").padding(6)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.title).font(.strong).lineLimit(1).tip(bookmark.title)
                HStack(spacing: Space.xs) {
                    Text(bookmark.host).lineLimit(1)
                    if bookmark.screenshot == nil, let error = bookmark.captureError { Text(verbatim: "· " + trStored(error)).lineLimit(1).tip(trStored(error)) }
                    Spacer(minLength: 0)
                    Marks(bookmark: bookmark)
                }
                .font(.small).foregroundStyle(Color.ink2)
                FlowLayout(spacing: Space.xs) { ForEach(bookmark.tags, id: \.self) { Chip(text: $0) } }
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 20, alignment: .top).clipped().padding(.top, 6)
            }
            .padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 6)
        }
        .padding(Radius.cardPadding)
        .background(Color.card, in: .rect(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(isSelected ? Color.ink : hovering ? .line : .clear, lineWidth: isSelected ? 1.5 : 1) }
        .onHover { hovering = $0 }
    }
}

private struct LockedRow: View {
    let bookmark: Bookmark
    let folder: String
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.m) {
            LockedCover(bookmark: bookmark, folder: folder, compact: true).frame(width: 58, height: 36).clipShape(.rect(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 1) {
                Text(bookmark.title).font(.strong).lineLimit(1)
                Text(bookmark.host).font(.small).foregroundStyle(Color.ink2).lineLimit(1)
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.xs) { ForEach(bookmark.tags.prefix(2), id: \.self) { Chip(text: $0).fixedSize() } }
            Marks(bookmark: bookmark)
            Text(bookmark.createdAt, format: .dateTime.day().month(.abbreviated).year()).font(.small).monospacedDigit().foregroundStyle(Color.ink2)
        }
        .padding(.horizontal, Space.s).frame(height: 50)
        .background(isSelected ? Color.selected : hovering ? .hover : .clear, in: .rect(cornerRadius: Radius.control + 2))
        .onHover { hovering = $0 }
    }
}
