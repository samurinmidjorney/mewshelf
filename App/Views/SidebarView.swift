import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures
    @Environment(Organizer.self) private var organizer
    @Environment(LinkChecker.self) private var links
    @Environment(AppState.self) private var state
    @Environment(Vault.self) private var vault
    @Environment(Assistant.self) private var assistant
    @Environment(\.openSettings) private var openSettings
    @AppStorage("theme") private var theme = "system"
    @Environment(\.colorScheme) private var scheme
    @State private var allTags = false

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 32)
            MascotRow()
            ScrollView {
                // Заголовки разделов остаются сверху при прокрутке: длинный список можно свернуть с любого места.
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    SidebarRow(icon: "bookmark", title: tr("Все"), count: library.bookmarks.count, scope: .all)
                    SidebarRow(icon: "inbox", title: tr("Без папки"), count: library.unsortedCount, scope: .unsorted, drop: { items in
                        for case .bookmarks(let ids, _) in items { library.move(ids, to: nil) }
                        add(items)
                    })
                    SidebarRow(icon: "sparkles", title: tr("На проверку"), count: library.reviewCount, scope: .review)
                    SidebarRow(icon: "message-circle", title: tr("Спросить"), count: 0, scope: .chat)
                    if library.reminderCount > 0 || state.scope == .reminders {
                        SidebarRow(icon: "bell", title: tr("Напоминания"), count: library.reminderCount, scope: .reminders)
                    }
                    if library.forgottenCount > 0 || state.scope == .forgotten {
                        SidebarRow(icon: "history", title: tr("Забытые"), count: library.forgottenCount, scope: .forgotten)
                    }
                    if library.brokenCount > 0 || state.scope == .broken {
                        SidebarRow(icon: "link-off", title: tr("Не открываются"), count: library.brokenCount, scope: .broken)
                    }
                    gap
                    Section {
                        if !state.isFolded(.folders) {
                            let rows = library.rows(expanded: state.expanded)
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in folderRow(row).modifier(FolderDropTarget(index: i, rows: rows, drop: put)) }
                            if library.folders.isEmpty, !library.hasHidden { hint(tr("Папок пока нет")) }
                            if library.hasHidden { hiddenRow }
                        }
                        gap
                    } header: {
                        SidebarHeader(title: tr("Папки"), count: library.folders.count, section: .folders) {
                            Menu {
                                Button("Новая папка…") { state.sheet = .folder(Folder(name: ""), isNew: true) }
                                Button("Новая умная папка…") { state.sheet = .folder(.newSmart, isNew: true) }
                            } label: { Icon("plus").foregroundStyle(Color.ink2).frame(width: 24, height: 24).contentShape(.rect) }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().tip(tr("Новая папка")).accessibilityLabel("Новая папка")
                        } drop: { items in
                            for case .folder(let id) in items { library.placeFolder(id, into: nil, before: library.folders.first { $0.parentID == nil && $0.id != id }?.id) }
                            add(items)
                        }
                    }
                    Section {
                        if !state.isFolded(.tags) {
                            let tags = library.tagRows { state.expanded.contains("#" + $0) }
                            ForEach(tags.prefix(allTags ? tags.count : 14)) { tagRow($0) }
                            if tags.isEmpty { hint(tr("Тегов пока нет")) }
                            // Целиком длинный список открывают редко. Свернуть его можно и отсюда, и из заголовка: до конца листать не нужно.
                            if tags.count > 14 {
                                Button(allTags ? "Показать меньше" : "Показать все") { allTags.toggle() }
                                    .buttonStyle(.plain).font(.small).foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(height: 32)
                            }
                        }
                    } header: {
                        SidebarHeader(title: tr("Теги"), count: library.tagCounts.count, section: .tags) {
                            if library.tagCounts.count > 1 {
                                IconButton("arrows-join", tr("Разбор тегов"), size: 24) { state.sheet = .mergeTags }
                            }
                        } drop: { items in
                            for case .tag(let tag) in items { nest(tag, under: nil) }
                            add(items)
                        }
                    }
                }
                .padding(.bottom, Space.l)
            }
            .scrollIndicators(.never)
            .onChange(of: state.isFolded(.tags)) { allTags = false }
            HStack(spacing: Space.xs) {
                IconButton("settings", tr("Настройки")) { openSettings() }
                IconButton(scheme == .dark ? "sun" : "moon", scheme == .dark ? tr("Светлая тема") : tr("Тёмная тема")) { theme = scheme == .dark ? "light" : "dark" }
                Spacer()
                progress
            }
            .padding(.top, Space.s)
        }
    }

    /// Отступ перед разделом. Он не в заголовке, чтобы закреплённый заголовок стоял вплотную к верху.
    private var gap: some View { Color.clear.frame(height: Space.l) }

    /// Ход работы показываем здесь: строка всегда на одном месте и ничего не сдвигает.
    @ViewBuilder private var progress: some View {
        let parts = [captures.remaining > 0 ? tr("Снимки: \(captures.remaining)") : nil, organizer.remaining > 0 ? tr("ИИ: \(organizer.remaining)") : nil, links.remaining > 0 ? tr("Ссылки: \(links.remaining)") : nil].compactMap { $0 }
        if !parts.isEmpty {
            ProgressView().controlSize(.mini)
            Text(parts.count == 1 ? parts[0] : tr("В работе: \(captures.remaining + organizer.remaining + links.remaining)")).tip(parts.joined(separator: ", ")).font(.small).monospacedDigit().foregroundStyle(Color.ink2).lineLimit(1)
            if organizer.remaining > 1 { IconButton("player-stop", tr("Остановить разбор"), size: 24) { organizer.stop() } }
        }
    }

    /// Скрытые папки появляются в списке только после Touch ID или пароля.
    private var hiddenRow: some View {
        Button { if library.isUnlocked { vault.lock() } else { Task { await vault.unlock() } } } label: {
            HStack(spacing: Space.s) {
                Icon(library.isUnlocked ? "lock-open" : "lock")
                Text(library.isUnlocked ? "Спрятать скрытые" : "Скрытые").lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(height: 32).contentShape(.rect)
        }
        .buttonStyle(.plain).tip(library.isUnlocked ? tr("Спрятать скрытые папки") : tr("Открыть скрытые папки по Touch ID или паролю Mac"))
    }

    private func tagRow(_ row: TagRow) -> some View {
        SidebarRow(icon: "hash", title: TagTools.name(row.tag), count: row.count, scope: .tag(row.tag), depth: row.depth,
                   isOpen: row.hasChildren ? state.expanded.contains("#" + row.tag) : nil, toggle: { state.expanded.formSymmetricDifference(["#" + row.tag]) }) { items in
            for item in items {
                switch item {
                case .bookmarks(let ids, _): library.addTags([row.tag], to: ids)
                case .tag(let tag): nest(tag, under: row.tag); state.expanded.insert("#" + row.tag)
                default: break
                }
            }
            add(items, tag: row.tag)
        }
        .draggable(DragItem.lift(.tag(row.tag)))
        .contextMenu {
            Button("Переименовать…") { state.sheet = .renameTag(row.tag) }
            if row.depth > 0 { Button("Вынести на верхний уровень") { nest(row.tag, under: nil) } }
            Button("Удалить тег", role: .destructive) {
                if let tag = state.tag, TagTools.isInside(tag, row.tag) { state.scope = .all }
                library.deleteTag(row.tag)
            }
        }
        .tip(row.tag)
    }

    private func nest(_ tag: String, under parent: String?) {
        if let new = library.nestTag(tag, under: parent) { state.follow(tag, to: new) }
    }

    /// Ссылка, которую бросили из браузера.
    private func add(_ items: [DragItem], tag: String? = nil) {
        let links = items.compactMap { if case .link(let url) = $0, !url.isFileURL { url.absoluteString } else { nil } }
        if !links.isEmpty { library.add(links, folderID: nil, tag: tag) }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.small).foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(height: 32)
    }

    /// То, что бросили на строку папки или на линию между строками.
    private func put(_ item: DragItem, _ place: FolderDrop) {
        // Закрытую паролем папку сначала нужно открыть: показываем, где ввести пароль.
        if case .into(let id) = place, library.folder(id)?.isLocked == true, !library.isOpen(id) { state.scope = .folder(id) }
        switch (item, place) {
        case (.folder(let id), .into(let parent)): library.moveFolder(id, into: parent); state.expanded.insert(parent)
        case (.folder(let id), .line(let parent, let next, _, _)): library.placeFolder(id, into: parent, before: next)
        // С зажатой клавишей ⌥ закладка остаётся и в прежней папке, как файлы в Finder.
        case (.bookmarks(let ids, _), .into(let id)): if NSEvent.modifierFlags.contains(.option) { library.addFolder(id, to: ids) } else { library.move(ids, to: id, from: state.folderID) }
        case (.link(let url), .into(let id)): if !url.isFileURL { library.add([url.absoluteString], folderID: id) }
        default: break
        }
    }

    private func folderRow(_ row: FolderRow) -> some View {
        let folder = row.folder, open = state.expanded.contains(folder.id)
        return SidebarRow(icon: folder.icon, title: folder.name, count: library.count(in: folder), scope: .folder(folder.id), depth: row.depth, folder: folder,
                          isOpen: row.hasChildren ? open : nil, toggle: { state.expanded.formSymmetricDifference([folder.id]) })
        .draggable(DragItem.lift(.folder(folder.id)))
        .contextMenu {
            if folder.isLocked, library.isOpen(folder.id) { Button("Закрыть папку") { library.closeFolders(folder.id) } }
            if folder.isPlain { Button("Новая подпапка…") { state.expanded.insert(folder.id); state.sheet = .folder(Folder(parentID: folder.id, name: ""), isNew: true) } }
            if !library.isSecret(folder: folder.id) { Button("Спросить по этой папке") { state.scope = .chat; assistant.start(in: folder.id) } }
            Button("Изменить…") { state.sheet = .folder(folder, isNew: false) }
            Menu("Цвет") { ColorChoices(folder: folder) }
            // Скрытые папки остались от прежних версий. Новые закрываются только паролем.
            if folder.isHidden { Button("Больше не скрывать") { var folder = folder; folder.isHidden = false; library.save(folder) } }
            if folder.isPlain { Button("Закрыть паролем…") { state.sheet = .lock(folder) } }
            if library.isOpen(folder.id) { Button("Убрать пароль…") { state.folderToUnlock = folder } }
            if folder.parentID != nil { Button("Вынести на верхний уровень") { library.moveFolder(folder.id, into: nil) } }
            Divider()
            Button("Удалить…", role: .destructive) { state.folderToDelete = folder }
        }
        .tip(folder.details)
    }
}

/// Заголовок раздела: сколько в нём всего, свернуть и развернуть. Если держать над свёрнутым то, что тащат, он откроется сам.
private struct SidebarHeader<Action: View>: View {
    let title: String, count: Int, section: AppState.Section
    @ViewBuilder let action: Action
    let drop: ([DragItem]) -> Void
    @Environment(AppState.self) private var state
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        let isFolded = state.isFolded(section)
        HStack(spacing: 0) {
            Button { state.fold(section, !isFolded) } label: {
                HStack(spacing: Space.xs) {
                    Text(title)
                    if count > 0 { Text(count, format: .number).monospacedDigit() }
                    Icon("chevron-right", size: 12).rotationEffect(.degrees(isFolded ? 0 : 90))
                }
                .font(.small).foregroundStyle(hovering ? Color.ink : .ink2)
                .padding(.horizontal, Space.s).frame(height: 24)
                .background(hovering || targeted ? Color.hover : .clear, in: .rect(cornerRadius: Radius.chip)).contentShape(.rect)
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityLabel(title).accessibilityValue(isFolded ? tr("Свёрнуто") : tr("Развёрнуто"))
            Spacer(minLength: Space.s)
            action
        }
        .padding(.trailing, Space.xs).frame(height: 24).background(Color.window).contentShape(.rect)
        .dropDestination(for: DragItem.self) { items, _ in drop(items); return true } isTargeted: { targeted = $0 }
        .task(id: targeted) {
            guard targeted, isFolded else { return }
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { state.fold(section, false) }
        }
    }
}

/// Кот. Нажатие открывает палитру. Отдельный вид, чтобы ход работы не перерисовывал всю панель.
private struct MascotRow: View {
    @Environment(CaptureQueue.self) private var captures
    @Environment(Organizer.self) private var organizer
    @Environment(LinkChecker.self) private var links
    @Environment(Assistant.self) private var assistant
    @Environment(AppState.self) private var state
    @AppStorage("mascot.color") private var color: FolderColor?
    @State private var picking = false
    @State private var pats = 0

    var body: some View {
        Button { pats += 1; picking.toggle() } label: {
            Mascot(color: color, pats: pats, isWorking: captures.remaining + organizer.remaining + links.remaining > 0 || assistant.isWorking,
                   saved: state.saved, trouble: organizer.lastError ?? assistant.messages.last?.error, isAbsent: state.isWelcoming)
                .contentShape(.rect)
        }
        .buttonStyle(.plain).tip(tr("Цвет кота")).accessibilityLabel("Цвет кота").accessibilityValue(color?.name ?? tr("Чёрно-белый"))
        // Палитра не закрывается после выбора: цвета удобно перебирать, глядя на кота.
        .popover(isPresented: $picking, arrowEdge: .bottom) { ColorRow(color: $color, plain: tr("Чёрно-белый")).padding(Space.l) }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Шар стоит там же, где значки строк ниже.
        .padding(.leading, Space.s).padding(.bottom, Space.l)
    }
}

private struct ColorChoices: View {
    let folder: Folder
    @Environment(Library.self) private var library
    var body: some View {
        let inherits = folder.parentID != nil
        Picker("Цвет", selection: Binding { folder.color } set: { var f = folder; f.color = $0; library.save(f) }) {
            Text(inherits ? "Как у внешней папки" : "Без цвета").tag(FolderColor?.none)
            ForEach(FolderColor.allCases) { color in
                Label { Text(color.name) } icon: { Image(nsImage: Self.dot(color)) }.tag(Optional(color))
            }
        }
        .pickerStyle(.inline).labelsHidden()
    }

    private static func dot(_ color: FolderColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(Color.folder(color)).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }
}

/// Принимает папки, закладки и ссылки. Папку можно и вложить, и поставить на линию между соседями.
private struct FolderDropTarget: ViewModifier {
    let index: Int, rows: [FolderRow]
    let drop: @MainActor (DragItem, FolderDrop) -> Void
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @State private var place: FolderDrop?

    private var isInto: Bool { if case .into = place { true } else { false } }

    func body(content: Content) -> some View {
        content
            .overlay { if isInto { RoundedRectangle(cornerRadius: Radius.control).fill(Color.selected).strokeBorder(Color.dash).allowsHitTesting(false) } }
            .overlay(alignment: .topLeading) {
                if case .line(_, _, let depth, let isAbove) = place {
                    HStack(spacing: 0) {
                        Circle().strokeBorder(Color.ink, lineWidth: 1.5).frame(width: 8, height: 8)
                        Capsule().fill(Color.ink).frame(height: 2)
                    }
                    .padding(.leading, FolderDrop.inset + CGFloat(depth) * FolderDrop.indent - Space.xs).padding(.trailing, FolderDrop.inset)
                    // Линия стоит ровно посередине между двумя строками.
                    .offset(y: isAbove ? -Space.xs : FolderDrop.height - Space.xs)
                    .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.mewshelfItem, .url], delegate: Delegate(place: $place, find: find, drop: drop))
            // Закрытая папка раскроется, если подержать над ней: так можно попасть и вглубь.
            .task(id: place) {
                guard case .into(let id) = place, rows[index].hasChildren, !state.expanded.contains(id) else { return }
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { state.expanded.insert(id) }
            }
    }

    private func find(_ info: DropInfo) -> FolderDrop? {
        guard rows.indices.contains(index) else { return nil }
        // Из других программ сюда приходят только ссылки.
        let item = info.hasItemsConforming(to: [.mewshelfItem]) ? DragItem.lifted : nil
        guard case .folder(let id) = item else {
            if case .tag = item { return nil }
            return rows[index].folder.isSmart ? nil : .into(rows[index].folder.id)
        }
        guard let place = FolderDrop.place(info.location, over: index, in: rows) else { return nil }
        // Папку нельзя положить в неё саму или в то, что лежит внутри неё.
        let inner = library.subtree(id)
        switch place {
        case .into(let parent): return inner.contains(parent) ? nil : place
        case .line(let parent, let next, _, _): return next == id || parent.map(inner.contains) == true ? nil : place
        }
    }

    private struct Delegate: DropDelegate {
        @Binding var place: FolderDrop?
        let find: (DropInfo) -> FolderDrop?
        let drop: @MainActor (DragItem, FolderDrop) -> Void

        func dropEntered(info: DropInfo) { place = find(info) }
        func dropExited(info: DropInfo) { place = nil }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            let new = find(info)
            if place != new { place = new }
            return DropProposal(operation: new == nil ? .forbidden : info.hasItemsConforming(to: [.mewshelfItem]) ? .move : .copy)
        }
        func performDrop(info: DropInfo) -> Bool {
            let target = find(info), drop = drop
            place = nil
            guard let target else { return false }
            if info.hasItemsConforming(to: [.mewshelfItem]) {
                guard let item = DragItem.lifted else { return false }
                drop(item, target)
                return true
            }
            for provider in info.itemProviders(for: [.url]) {
                _ = provider.loadTransferable(type: URL.self) { result in
                    guard case .success(let url) = result else { return }
                    Task { @MainActor in drop(.link(url), target) }
                }
            }
            return true
        }
    }
}

struct SidebarRow: View {
    let icon: String, title: String, count: Int, scope: Scope
    var depth = 0
    var folder: Folder?
    var isOpen: Bool?
    var toggle: () -> Void = {}
    var drop: (([DragItem]) -> Void)?
    @Environment(AppState.self) private var state
    @Environment(Library.self) private var library
    @State private var hovering = false
    @State private var targeted = false

    @Environment(\.sidebarWidth) private var width

    /// Стрелка стоит сразу после названия, чтобы счётчики оставались на одной линии.
    private var chevronOffset: CGFloat {
        let font = NSFont.systemFont(ofSize: 13, weight: state.scope == scope ? .medium : .regular)
        let text = (title as NSString).size(withAttributes: [.font: font]).width
        return min(Space.s + CGFloat(depth) * Space.l + 16 + Space.s + text, width - 74)
    }

    var body: some View {
        let selected = state.scope == scope
        Button { state.scope = scope } label: {
            HStack(spacing: Space.s) {
                if let folder { FolderMark(folder, plain: selected ? .ink : .ink2) } else { Icon(icon).foregroundStyle(selected ? Color.ink : .ink2) }
                Text(title).lineLimit(1).fontWeight(selected ? .medium : .regular)
                if isOpen != nil { Color.clear.frame(width: 16, height: 1) }
                if let folder, folder.isLocked {
                    let isOpen = library.isOpen(folder.id)
                    Icon(isOpen ? "lock-open" : "lock", size: 12).foregroundStyle(Color.ink2).tip(isOpen ? tr("Папка с паролем, сейчас открыта") : tr("Папка с паролем"))
                }
                if folder?.isHidden == true { Icon("eye-off", size: 12).foregroundStyle(Color.ink2).tip(tr("Скрытая папка")) }
                Spacer(minLength: Space.xs)
                if count > 0 { Text(count, format: .number).font(.small).monospacedDigit().foregroundStyle(Color.ink2) }
            }
            .padding(.leading, Space.s + CGFloat(depth) * Space.l).padding(.trailing, Space.s).frame(height: 32)
            .background(targeted || selected ? Color.selected : hovering ? .hover : .clear, in: .rect(cornerRadius: Radius.control))
            .overlay { if targeted { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.dash) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .overlay(alignment: .leading) {
            if let isOpen {
                Button(action: toggle) {
                    Icon("chevron-right", size: 12).foregroundStyle(Color.ink2).rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 24, height: 32).contentShape(.rect)
                }
                .padding(.leading, chevronOffset)
                .buttonStyle(.plain).accessibilityLabel(isOpen ? "Свернуть" : "Развернуть")
            }
        }
        .onHover { hovering = $0 }
        .modifier(DropModifier(targeted: $targeted, action: drop))
    }

    private struct DropModifier: ViewModifier {
        @Binding var targeted: Bool
        let action: (([DragItem]) -> Void)?
        func body(content: Content) -> some View {
            if let action { content.dropDestination(for: DragItem.self) { items, _ in action(items); return true } isTargeted: { targeted = $0 } }
            else { content }
        }
    }
}
