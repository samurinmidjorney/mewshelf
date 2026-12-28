import SwiftUI

struct FolderSheet: View {
    @State private var folder: Folder
    private let isNew: Bool
    /// Окно открыли, чтобы закрыть папку паролем.
    private let wantsLock: Bool
    @State private var picking = false
    @State private var coloring = false
    @State private var locks: Bool
    @State private var password = NewPassword()
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    init(folder: Folder, isNew: Bool, wantsLock: Bool = false) {
        _folder = State(initialValue: folder)
        (self.isNew, self.wantsLock) = (isNew, wantsLock)
        _locks = State(initialValue: folder.isLocked || wantsLock)
    }

    private var name: String {
        let own = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? suggestedName : own
    }
    /// Готовое название умной папки: по первому условию. Своё печатать не обязательно.
    private var suggestedName: String {
        guard let first = folder.rule?.ready.first, !first.isNot else { return "" }
        return switch first.field.value {
        case .tag: TagTools.name(first.value)
        case .folder: library.folder(first.value)?.name ?? ""
        case .text: first.value.trimmingCharacters(in: .whitespaces)
        case .days, .none: first.field.name
        }
    }
    private var canSave: Bool { !name.isEmpty && folder.rule.map { !$0.ready.isEmpty } ?? true && (!isLocking || password.isReady) && library.checking == nil }
    private var isLocking: Bool { locks && !folder.isLocked }
    /// Почему замок сейчас не поставить или не снять.
    private var obstacle: String? {
        if folder.isLocked { return library.isOpen(folder.id) || library.checking != nil ? nil : tr("Сначала открой папку") }
        return isNew || library.canLock(folder.id) || library.checking != nil ? nil : tr("Сначала вынеси вложенные папки")
    }
    private func note(_ found: Int) -> String? {
        if library.checking != nil { return tr("Шифрую…") }
        if isLocking { return password.problem }
        if wantsLock, obstacle != nil { return tr("Внутри есть папки") }
        return folder.rule?.ready.isEmpty == false ? tr("Подходит закладок: \(found)") : nil
    }
    private var found: [Bookmark] { folder.rule.map { rule in library.bookmarks.filter { rule.matches($0, inside: library.isInside) } } ?? [] }
    /// Цвет, который папка получит от внешней, если своего нет.
    private var inherited: FolderColor? { library.folder(folder.parentID).flatMap(library.color) }

    private var title: String {
        if folder.isSmart { return isNew ? tr("Новая умная папка") : tr("Умная папка") }
        return isNew ? (folder.parentID == nil ? tr("Новая папка") : tr("Новая подпапка")) : tr("Папка")
    }

    var body: some View {
        let found = found
        SheetFrame(title: title, width: folder.isSmart ? 600 : 420, note: note(found.count)) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Button { picking.toggle() } label: {
                        mark(size: 16).frame(width: 32, height: 32).background(picking ? Color.selected : .hover, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).tip(tr("Выбрать иконку")).accessibilityLabel("Выбрать иконку")
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        IconPicker(selected: folder.icon, tint: tint) { folder.icon = $0; picking = false }.padding(Space.l).frame(width: 424)
                    }
                    TextField("Название", text: $folder.name, prompt: Text(suggestedName.isEmpty ? tr("Название") : suggestedName)).field().focused($focused).onSubmit(save)
                }
                HStack(spacing: Space.s) { colorButton; parentButton }
                if !folder.isSmart { access }
            }
            if folder.isSmart {
                RuleEditor(rule: Binding { folder.rule ?? SmartRule() } set: { folder.rule = $0 })
                RuleMatches(found: found, isReady: folder.rule?.ready.isEmpty == false)
            }
        } buttons: {
            CancelButton().disabled(library.checking != nil)
            Button(isNew ? "Создать" : "Сохранить", action: save).buttonStyle(.primaryPill).keyboardShortcut(.defaultAction).disabled(!canSave)
        }
        .interactiveDismissDisabled(library.checking != nil)
        .onAppear { if obstacle != nil, !folder.isLocked { locks = false }; focused = !isLocking }
    }

    /// Доступ к папке. Описание и пароль занимают одно место, поэтому окно не меняет высоту.
    @ViewBuilder private var access: some View {
        Toggle(isOn: $locks) { HStack(spacing: Space.s) { Icon("lock", size: 16).foregroundStyle(Color.ink2); Text("Закрыть паролем").font(.base) } }
            .toggleStyle(SwitchStyle()).disabled(obstacle != nil || library.checking != nil)
            .padding(.horizontal, Space.s).frame(height: 32).background(Color.hover, in: .rect(cornerRadius: Radius.control))
            .tip(obstacle ?? "")
        if !folder.isLocked {
            NewPasswordFields(password: $password, isOn: isLocking, submit: save).opacity(isLocking ? 1 : 0).disabled(!isLocking || library.checking != nil).accessibilityHidden(!isLocking)
                .overlay {
                    TextField("Описание: что сюда складывать", text: $folder.details, axis: .vertical).lineLimit(1...4).frame(maxHeight: .infinity, alignment: .top).field()
                        .opacity(isLocking ? 0 : 1).disabled(isLocking).accessibilityHidden(isLocking)
                }
        }
    }

    private var colorButton: some View {
        let own = tr("Без цвета"), outer = tr("Как у внешней"), name = folder.color?.name ?? (inherited == nil ? own : outer)
        return Button { coloring.toggle() } label: {
            // Ширина по самому длинному названию: другой цвет ничего не сдвигает.
            ZStack { ForEach([own, outer] + FolderColor.allCases.map(\.name), id: \.self) { SelectLabel(title: $0) { Color.clear.frame(width: 16, height: 16) } } }.hidden()
                .overlay { SelectLabel(title: name) { ColorDot(color: folder.color, inherited: inherited).frame(width: 12, height: 12).frame(width: 16) } }
                .background(Color.hover, in: .rect(cornerRadius: Radius.control))
        }
        .buttonStyle(.plain).fixedSize().accessibilityLabel("Цвет").accessibilityValue(name)
        .popover(isPresented: $coloring, arrowEdge: .bottom) { ColorRow(color: Binding { folder.color } set: { folder.color = $0; coloring = false }, inherited: inherited).padding(Space.l) }
    }

    private var parentButton: some View {
        let parent = library.folder(folder.parentID)
        return SelectButton(title: parent.map { library.path($0.id) } ?? tr("Верхний уровень"), label: tr("Внутри"), items: {
            let inside = library.subtree(folder.id)
            return [PickItem(id: "", title: tr("Верхний уровень"), icon: "folders")]
                + library.plainRows.filter { !inside.contains($0.id) }.map { PickItem(id: $0.id, title: library.path($0.id), folder: $0.folder) }
        }, selected: folder.parentID ?? "") { folder.parentID = $0.isEmpty ? nil : $0 } mark: {
            if let parent { FolderMark(parent, size: 16) } else { Icon("folders", size: 16).foregroundStyle(Color.ink2) }
        }
    }

    private var tint: Color { (folder.color ?? inherited).map(Color.folder) ?? .ink }

    @ViewBuilder private func mark(size: CGFloat) -> some View {
        if folder.icon == FolderMark.dot { Circle().fill(tint).frame(width: size * 0.6, height: size * 0.6) } else { Icon(folder.icon, size: size).foregroundStyle(tint) }
    }

    private func save() {
        guard canSave else { return }
        folder.name = name
        folder.details = folder.details.trimmingCharacters(in: .whitespacesAndNewlines)
        folder.rule?.conditions = folder.rule?.ready ?? []
        guard library.save(folder) else { return }
        guard locks != folder.isLocked else { return close() }
        Task {
            // Не вышло: папка останется какой была, а причину покажет сообщение.
            if !locks { _ = await library.removeLock(folder.id) }
            else if await library.lock(folder.id, password: password.first) { library.show(tr("Готово. Когда закончишь, нажми «Закрыть папку» вверху"), seconds: 6) }
            close()
        }
    }

    private func close() {
        if let parent = folder.parentID { state.expanded.insert(parent) }
        if isNew || isLocking { state.scope = .folder(folder.id) }
        dismiss()
    }
}

/// Свой цвет — сплошной кружок. Пунктир: цвета нет или он взят у внешней папки.
private struct ColorDot: View {
    let color: FolderColor?, inherited: FolderColor?
    var body: some View {
        if let color { Circle().fill(Color.folder(color)) } else {
            Circle().inset(by: 3).fill(inherited.map(Color.folder) ?? .clear).overlay { Circle().strokeBorder(Color.dash, style: .init(lineWidth: 1, dash: [3, 2])) }
        }
    }
}

struct ColorRow: View {
    @Binding var color: FolderColor?
    var inherited: FolderColor?
    /// Название первого кружка, если «без цвета» значит обычный чёрно-белый.
    var plain: String?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: Space.xs), count: 7), spacing: Space.xs) {
            swatch(nil, name: plain ?? (inherited == nil ? tr("Без цвета") : tr("Как у внешней папки"))) {
                if plain != nil { Circle().inset(by: 1).fill(Color.ink) } else { ColorDot(color: nil, inherited: inherited) }
            }
            ForEach(FolderColor.allCases) { item in swatch(item, name: item.name) { Circle().fill(Color.folder(item)) } }
        }
        .fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel("Цвет")
    }

    private func swatch(_ value: FolderColor?, name: String, @ViewBuilder _ content: () -> some View) -> some View {
        Button { color = value } label: {
            content().frame(width: 16, height: 16).frame(width: 20, height: 20)
                .overlay { if color == value { Circle().strokeBorder(Color.ink, lineWidth: 1.5) } }
                .frame(width: 24, height: 24).contentShape(.rect)
        }
        .buttonStyle(.plain).tip(name).accessibilityLabel(name).accessibilityAddTraits(color == value ? .isSelected : [])
    }
}

struct IconPicker: View {
    let selected: String
    var tint = Color.ink
    let choose: (String) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: Space.s) {
            TextField("Поиск: дом, book, chart…", text: $query).field().focused($focused)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s) {
                    if query.isEmpty {
                        Button { choose(FolderMark.dot) } label: {
                            HStack(spacing: Space.s) { Circle().fill(tint).frame(width: 12, height: 12); Text("Кружок вместо значка"); Spacer() }
                                .padding(.horizontal, Space.s).frame(height: 40).background(selected == FolderMark.dot ? Color.selected : .hover, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Text("Частые").font(.small).foregroundStyle(Color.ink2).padding(.top, Space.xs)
                        grid(IconCatalog.popular)
                        Text("Все").font(.small).foregroundStyle(Color.ink2).padding(.top, Space.s)
                    }
                    let found = IconCatalog.search(query).map(\.n)
                    if found.isEmpty { Text("Ничего не нашлось. Попробуй слово на английском").foregroundStyle(Color.ink2).padding(.top, Space.l) }
                    grid(found)
                }
            }
        }
        .frame(height: 344)
        .onAppear { focused = true }
    }

    private func grid(_ names: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.xs), count: 9), spacing: Space.xs) {
            ForEach(names, id: \.self) { name in IconButton(name, name, size: 40, on: name == selected) { choose(name) } }
        }
    }
}
