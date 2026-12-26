import SwiftUI

/// Пункты меню «Напомнить». Одинаковы в меню закладки, в подробностях и в строке меню.
struct RemindChoices: View {
    let ids: [String]
    let state: AppState
    let library: Library
    let reminders: Reminders

    var body: some View {
        ForEach(Reminders.choices(), id: \.name) { choice in Button(choice.name) { set(choice.date) } }
        Button("Выбрать день и время…") { state.sheet = .remind(ids) }
        if ids.contains(where: { library.bookmark($0)?.remindAt != nil }) {
            Divider()
            Button("Убрать напоминание") { library.remind(ids, at: nil) }
        }
    }

    private func set(_ date: Date) {
        library.remind(ids, at: date)
        Task { await reminders.allow() }
    }
}

struct RemindSheet: View {
    let ids: [String]
    @State private var date = Date.now
    @Environment(Library.self) private var library
    @Environment(Reminders.self) private var reminders
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetFrame(title: tr("Когда напомнить"), width: 320) {
            DatePicker("День", selection: $date, in: Date.now..., displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().frame(maxWidth: .infinity)
            DatePicker("Время", selection: $date, in: Date.now..., displayedComponents: .hourAndMinute)
        } buttons: {
            CancelButton()
            Button("Напомнить") {
                library.remind(ids, at: date)
                Task { await reminders.allow() }
                dismiss()
            }
            .buttonStyle(.primaryPill).keyboardShortcut(.defaultAction)
        }
        .onAppear { date = ids.compactMap { library.bookmark($0)?.remindAt }.first { $0 > .now } ?? Reminders.choices().first { $0.name == tr("Завтра утром") }?.date ?? .now }
    }
}
