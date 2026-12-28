import SwiftUI

/// Условия умной папки: одна карточка, строки во всю ширину, у каждой «−» и «+». Строка читается как фраза: «Тег это дизайн».
struct RuleEditor: View {
    @Binding var rule: SmartRule

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("Показывать закладки, где верно").foregroundStyle(Color.ink2)
                Spacer()
                // Пока условие одно, выбирать не из чего. Место держим, чтобы строки не прыгали.
                Segments(titles: [(true, tr("всё")), (false, tr("хотя бы одно"))], value: $rule.matchesAll)
                    .opacity(rule.conditions.count > 1 ? 1 : 0).disabled(rule.conditions.count < 2).accessibilityHidden(rule.conditions.count < 2)
            }
            .padding(.leading, Space.s)
            VStack(spacing: Space.s) {
                ForEach($rule.conditions) { $condition in
                    RuleRow(condition: $condition, canRemove: rule.conditions.count > 1) {
                        rule.conditions.removeAll { $0.id == condition.id }
                    } add: {
                        let place = rule.conditions.firstIndex { $0.id == condition.id } ?? rule.conditions.count - 1
                        rule.conditions.insert(.init(), at: place + 1)
                    }
                }
            }
        }
        .padding(Space.s).background(Color.hover, in: .rect(cornerRadius: Radius.control + Space.s))
    }
}

private struct RuleRow: View {
    @Binding var condition: SmartRule.Condition
    let canRemove: Bool
    let remove: () -> Void, add: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        HStack(spacing: Space.s) {
            SelectButton(title: condition.field.name, label: tr("Условие"), fill: .sheet,
                         items: { SmartRule.Field.allCases.map { PickItem(id: $0.id, title: $0.name, icon: $0.icon) } }, selected: condition.field.id) { id in
                guard let field = SmartRule.Field(rawValue: id), field != condition.field else { return }
                condition = SmartRule.Condition(id: condition.id, field: field)
            } mark: { Icon(condition.field.icon, size: 16).foregroundStyle(Color.ink2) }
                .frame(width: 160)
            choice.frame(width: condition.field.value == .none ? nil : 152)
            value
            HStack(spacing: Space.xs) {
                IconButton("minus", tr("Убрать условие"), size: 24, action: remove).disabled(!canRemove).opacity(canRemove ? 1 : 0.35)
                IconButton("plus", tr("Добавить условие"), size: 24, action: add)
            }
        }
    }

    private var choice: some View {
        menu(condition.field.choice(isNot: condition.isNot)) {
            ForEach([false, true], id: \.self) { isNot in Button(condition.field.choice(isNot: isNot)) { condition.isNot = isNot } }
        }
    }

    @ViewBuilder private var value: some View {
        switch condition.field.value {
        case .text:
            TextField(condition.field == .site ? "github.com" : tr("Слова"), text: $condition.value).textFieldStyle(.plain).font(.base).foregroundStyle(Color.ink)
                .padding(.horizontal, Space.s).frame(height: 32).background(Color.sheet, in: .rect(cornerRadius: Radius.control))
        case .tag:
            SelectButton(title: condition.value.isEmpty ? tr("Выбери тег") : condition.value, label: tr("Тег"), isEmpty: condition.value.isEmpty, fill: .sheet,
                         items: { library.tagRows { _ in true }.map { PickItem(id: $0.tag, title: $0.tag, icon: "hash", count: $0.count) } }, selected: condition.value) { condition.value = $0 } mark: {}
        case .folder:
            let folder = library.folder(condition.value)
            SelectButton(title: folder?.name ?? tr("Выбери папку"), label: tr("Папка"), isEmpty: folder == nil, fill: .sheet,
                         items: { library.plainRows.map { PickItem(id: $0.id, title: library.path($0.id), folder: $0.folder, count: library.count(in: $0.folder)) } }, selected: condition.value) { condition.value = $0 } mark: {
                if let folder { FolderMark(folder, size: 16) }
            }
        case .days:
            menu(tr("\(condition.days) дн.")) { ForEach([1, 7, 14, 30, 90, 180, 365], id: \.self) { days in Button("\(days) дн.") { condition.days = days } } }
        case .none: EmptyView()
        }
    }

    private func menu(_ title: String, @ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) { SelectLabel(title: title) {}.background(Color.sheet, in: .rect(cornerRadius: Radius.control)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Условие").accessibilityValue(title)
    }
}

/// Что попадёт в папку прямо сейчас. Высота постоянная, чтобы окно не дёргалось.
struct RuleMatches: View {
    let found: [Bookmark]
    let isReady: Bool
    private let places = 8

    var body: some View {
        Group {
            if found.isEmpty {
                Text(isReady ? "Сейчас ничего не подходит. Новые закладки попадут сюда сами." : "Заполни условие, и здесь появятся закладки")
                    .font(.small).foregroundStyle(Color.ink2).frame(maxWidth: .infinity)
            } else {
                HStack(spacing: Space.s) {
                    ForEach(0..<places, id: \.self) { place in
                        if place < found.count { cover(found[place], more: place == places - 1 && found.count > places ? found.count - places + 1 : 0) } else { Color.clear }
                    }
                }
            }
        }
        .frame(height: 40)
    }

    private func cover(_ b: Bookmark, more: Int) -> some View {
        Cover(bookmark: b, pixels: 200, compact: true).id(b.id)
            .overlay { if more > 0 { Color.black.opacity(0.55); Text(verbatim: "+\(more)").font(.strong).monospacedDigit().foregroundStyle(.white) } }
            .clipShape(.rect(cornerRadius: Radius.chip)).overlay { RoundedRectangle(cornerRadius: Radius.chip).strokeBorder(Color.line) }
            .tip(b.title).accessibilityLabel(b.title)
    }
}

private extension SmartRule.Field {
    var icon: String {
        switch self {
        case .tag: "hash"
        case .folder: "folder"
        case .site: "world"
        case .text: "letter-case"
        case .added: "calendar-plus"
        case .opened: "history"
        case .read: "circle-check"
        case .note: "note"
        case .untagged: "tag-off"
        case .reminder: "bell"
        case .broken: "link-off"
        }
    }
}
