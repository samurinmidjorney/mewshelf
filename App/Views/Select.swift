import SwiftUI

/// Вид поля с выбором: одинаковый у меню и у списка с поиском.
struct SelectLabel<Mark: View>: View {
    let title: String
    var isEmpty = false
    @ViewBuilder var mark: Mark

    var body: some View {
        HStack(spacing: Space.s) {
            mark
            // У пути важны и начало, и сама папка в конце.
            Text(title).lineLimit(1).truncationMode(.middle).foregroundStyle(isEmpty ? Color.ink2 : .ink)
            Spacer(minLength: 0)
            Icon("chevron-down", size: 12).foregroundStyle(Color.ink2)
        }
        .font(.base).padding(.horizontal, Space.s).frame(height: 32).contentShape(.rect)
    }
}

/// Поле, которое открывает список с поиском. Нужно там, где вариантов много: теги, папки, виды условий.
struct SelectButton<Mark: View>: View {
    let title: String, label: String
    var isEmpty = false
    var fill = Color.hover
    let items: () -> [PickItem]
    let selected: String
    let choose: (String) -> Void
    @ViewBuilder var mark: Mark
    @State private var picking = false

    var body: some View {
        Button { picking.toggle() } label: { SelectLabel(title: title, isEmpty: isEmpty) { mark }.background(fill, in: .rect(cornerRadius: Radius.control)) }
            .buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(title).tip(title)
            .popover(isPresented: $picking, arrowEdge: .bottom) { PickList(items: items(), selected: selected) { picking = false; choose($0) } }
    }
}

struct PickItem: Identifiable {
    let id: String, title: String
    var icon: String?
    var folder: Folder?
    var count: Int?
}

/// Список для выбора: печатай, чтобы найти, стрелки двигают, Return выбирает.
struct PickList: View {
    let items: [PickItem], selected: String
    let choose: (String) -> Void
    @State private var query = ""
    @State private var current: String?
    @FocusState private var focused: Bool

    var body: some View {
        let found = query.isEmpty ? items : items.filter { $0.title.localizedStandardContains(query) }
        let row: CGFloat = 32
        VStack(spacing: Space.s) {
            TextField("Поиск", text: $query).field().focused($focused)
                .onSubmit { // Ничего не искали и не двигали стрелками: остаётся то, что было.
                    if let id = found.first(where: { $0.id == current })?.id ?? found.first(where: { !query.isEmpty || $0.id == selected })?.id { choose(id) } }
                .onKeyPress(.downArrow) { move(1, found) }
                .onKeyPress(.upArrow) { move(-1, found) }
                .onChange(of: query) { current = nil }
            if found.isEmpty { Text("Ничего не нашлось").foregroundStyle(Color.ink2).frame(height: row) } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(found) { item in
                                PickRow(item: item, isSelected: item.id == selected, isCurrent: item.id == (current ?? (query.isEmpty ? nil : found.first?.id)), height: row) { choose(item.id) }
                            }
                        }
                    }
                    .frame(height: min(CGFloat(found.count) * row, row * 8.5))
                    .onChange(of: current) { if let current { scroll.scrollTo(current) } }
                    .onAppear { scroll.scrollTo(selected, anchor: .center) }
                }
            }
        }
        .font(.base).padding(Space.s).frame(width: 260)
        .onAppear { focused = true }
    }

    private func move(_ step: Int, _ found: [PickItem]) -> KeyPress.Result {
        guard !found.isEmpty else { return .handled }
        let start = found.firstIndex { $0.id == (current ?? selected) }
        current = found[start.map { min(max($0 + step, 0), found.count - 1) } ?? 0].id
        return .handled
    }
}

private struct PickRow: View {
    let item: PickItem
    let isSelected: Bool, isCurrent: Bool
    let height: CGFloat
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Space.s) {
                if let folder = item.folder { FolderMark(folder, size: 16) } else if let icon = item.icon { Icon(icon, size: 16).foregroundStyle(Color.ink2) }
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Space.s)
                if let count = item.count { Text(count, format: .number).font(.small).monospacedDigit().foregroundStyle(Color.ink2) }
                if isSelected { Icon("check", size: 16) }
            }
            .padding(.horizontal, Space.s).frame(height: height)
            .background(isCurrent ? Color.selected : hovering ? .hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Два коротких варианта рядом: видно оба, выбор в один щелчок.
struct Segments: View {
    let titles: [(value: Bool, title: String)]
    @Binding var value: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles, id: \.value) { item in
                Button { value = item.value } label: {
                    Text(item.title).font(.small).foregroundStyle(value == item.value ? Color.ink : .ink2)
                        .padding(.horizontal, Space.s).frame(height: 24)
                        .background(value == item.value ? Color.sheet : .clear, in: .rect(cornerRadius: Radius.chip)).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(value == item.value ? .isSelected : [])
            }
        }
        // Радиус снаружи = радиус внутри + отступ.
        .padding(Space.xs).background(Color.selected, in: .rect(cornerRadius: Radius.chip + Space.xs))
    }
}
