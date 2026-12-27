import SwiftUI

struct FolderSheet: View {
    @State var folder: Folder
    let isNew: Bool
    @State private var picking = false
    @State private var coloring = false
    @State private var locks = false
    @State private var password = NewPassword()
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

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
    private var canSave: Bool { !name.isEmpty && folder.rule.map { !$0.ready.isEmpty } ?? true && (!locks || password.isReady) && library.checking == nil }
    private var found: [Bookmark] { folder.rule.map { rule in library.bookmarks.filter { rule.matches($0, inside: library.isInside) } } ?? [] }
    /// Цвет, который папка получит от внешней, если своего нет.
    private var inherited: FolderColor? { library.folder(folder.parentID).flatMap(library.color) }

    private var title: String {
        if folder.isSmart { return isNew ? tr("Новая умная папка") : tr("Умная папка") }
        return isNew ? (folder.parentID == nil ? tr("Новая папка") : tr("Новая подпапка")) : tr("Папка")
    }

    var body: some View {
        let found = found
        SheetFrame(title: title, width: folder.isSmart ? 600 : 420, note: folder.rule?.ready.isEmpty == false ? tr("Подходит закладок: \(found.count)") : nil) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Button { picking.toggle() } label: {
                        mark(size: 18).frame(width: 30, height: 30).background(picking ? Color.selected : .hover, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).tip(tr("Выбрать иконку")).accessibilityLabel("Выбрать иконку")
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        IconPicker(selected: folder.icon, tint: tint) { folder.icon = $0; picking = false }.padding(Space.m).frame(width: 396)
                    }
                    TextField("Название", text: $folder.name, prompt: Text(suggestedName.isEmpty ? tr("Название") : suggestedName)).field().focused($focused).onSubmit(save)
                }
                HStack(spacing: Space.s) { colorButton; parentButton }
            }
            if folder.isSmart {
                RuleEditor(rule: Binding { folder.rule ?? SmartRule() } set: { folder.rule = $0 })
                RuleMatches(found: found, isReady: folder.rule?.ready.isEmpty == false)
            } else {
                if !folder.isLocked, !locks {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Описание: что сюда складывать", text: $folder.details, axis: .vertical).lineLimit(3...6).field()
                        Text("По описанию модель понимает, какие закладки сюда предлагать").font(.small).foregroundStyle(Color.ink2)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Скрытая папка", isOn: $folder.isHidden)
                    Text("Папка и закладки в ней исчезнут из списков и поиска. Открыть их можно по Touch ID или паролю Mac. Файлы на диске при этом не шифруются.")
                        .font(.small).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                }
                if isNew {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Закрыть паролем", isOn: $locks)
                        Text("Ссылки зашифруются. Открыть папку можно только этим паролем.").font(.small).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                    if locks { NewPasswordFields(password: $password, submit: save) }
                }
            }
        } buttons: {
            CancelButton()
            Button(isNew ? "Создать" : "Сохранить", action: save).buttonStyle(.primaryPill).keyboardShortcut(.defaultAction).disabled(!canSave)
        }
        .onAppear { focused = true }
    }

    private var colorButton: some View {
        let name = folder.color?.name ?? (inherited == nil ? tr("Без цвета") : tr("Как у внешней папки"))
        return Button { coloring.toggle() } label: {
            SelectLabel(title: name) { ColorDot(color: folder.color, inherited: inherited).frame(width: 13, height: 13) }.background(Color.hover, in: .rect(cornerRadius: Radius.control))
        }
        .buttonStyle(.plain).fixedSize().accessibilityLabel("Цвет").accessibilityValue(name)
        .popover(isPresented: $coloring, arrowEdge: .bottom) { ColorRow(color: Binding { folder.color } set: { folder.color = $0; coloring = false }, inherited: inherited).padding(Space.m) }
    }

    private var parentButton: some View {
        let parent = library.folder(folder.parentID)
        return SelectButton(title: parent.map { library.path($0.id) } ?? tr("Верхний уровень"), label: tr("Внутри"), items: {
            let inside = library.subtree(folder.id)
            return [PickItem(id: "", title: tr("Верхний уровень"), icon: "folders")]
                + library.plainRows.filter { !inside.contains($0.id) }.map { PickItem(id: $0.id, title: library.path($0.id), folder: $0.folder) }
        }, selected: folder.parentID ?? "") { folder.parentID = $0.isEmpty ? nil : $0 } mark: {
            if let parent { FolderMark(parent, size: 15) } else { Icon("folders", size: 15).foregroundStyle(Color.ink2) }
        }
        .fixedSize()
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
        let hides = folder.isHidden && !library.isUnlocked
        guard library.save(folder) else { return }
        if locks { Task { await finish(hides) } } else { close(hides) }
    }

    private func finish(_ hides: Bool) async {
        // Не вышло закрыть: папка останется обычной, а причину покажет сообщение.
        _ = await library.lock(folder.id, password: password.first)
        close(hides)
    }

    private func close(_ hides: Bool) {
        if let parent = folder.parentID { state.expanded.insert(parent) }
        if hides { library.show(tr("Папка скрыта. Открыть её можно внизу списка папок.")) } else if isNew { state.scope = .folder(folder.id) }
        dismiss()
    }
}

/// Свой цвет — сплошной кружок. Пунктир: цвета нет или он взят у внешней папки.
private struct ColorDot: View {
    let color: FolderColor?, inherited: FolderColor?
    var body: some View {
        if let color { Circle().fill(Color.folder(color)) } else {
            Circle().fill(inherited.map(Color.folder) ?? .clear).padding(3).overlay { Circle().strokeBorder(Color.dash, style: .init(lineWidth: 1, dash: [3, 2])) }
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
                if plain != nil { Circle().fill(Color.ink).padding(1) } else { ColorDot(color: nil, inherited: inherited) }
            }
            ForEach(FolderColor.allCases) { item in swatch(item, name: item.name) { Circle().fill(Color.folder(item)) } }
        }
        .fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel("Цвет")
    }

    private func swatch(_ value: FolderColor?, name: String, @ViewBuilder _ content: () -> some View) -> some View {
        Button { color = value } label: {
            content().frame(width: 16, height: 16).padding(2)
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
        VStack(spacing: Space.m) {
            TextField("Поиск: дом, book, chart…", text: $query).field().focused($focused)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s) {
                    if query.isEmpty {
                        Button { choose(FolderMark.dot) } label: {
                            HStack(spacing: Space.s) { Circle().fill(tint).frame(width: 12, height: 12); Text("Кружок вместо значка"); Spacer() }
                                .padding(.horizontal, 10).frame(height: 36).background(selected == FolderMark.dot ? Color.selected : .hover, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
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
        .frame(height: 340)
        .onAppear { focused = true }
    }

    private func grid(_ names: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.xs), count: 9), spacing: Space.xs) {
            ForEach(names, id: \.self) { name in IconButton(name, name, size: 36, on: name == selected) { choose(name) } }
        }
    }
}
