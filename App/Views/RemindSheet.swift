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
            DayPicker(date: $date)
            TimePicker(date: $date)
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

/// Свой календарь: у системного жёсткий размер, рамка и числа почти вплотную.
/// Клетка 32, между клетками 8: семь дней ровно занимают ширину окна.
struct DayPicker: View {
    @Binding var date: Date
    @State private var month = MonthGrid(around: .now)
    @FocusState private var isFocused: Bool

    var body: some View {
        let now = Date.now, today = month.calendar.startOfDay(for: now)
        VStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(month.title).font(.strong).lineLimit(1)
                Spacer(minLength: 0)
                IconButton("chevron-left", tr("Предыдущий месяц")) { month = month.moved(by: -1) }.disabled(month.contains(now))
                IconButton("chevron-right", tr("Следующий месяц")) { month = month.moved(by: 1) }
            }
            HStack(spacing: Space.s) {
                ForEach(month.weekdays, id: \.self) { Text($0).font(.small).foregroundStyle(Color.ink2).lineLimit(1).fixedSize().frame(width: 32, height: 16) }
            }
            .accessibilityHidden(true)
            VStack(spacing: Space.s) {
                ForEach(month.weeks, id: \.first) { week in
                    HStack(spacing: Space.s) {
                        ForEach(week, id: \.self) { day in
                            DayCell(day: day, month: month, isSelected: month.calendar.isDate(day, inSameDayAs: date), isToday: day == today, isPast: day < today) { choose(day) }
                        }
                    }
                }
            }
        }
        .contentShape(.rect)
        .focusable().focusEffectDisabled().focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
            let days = switch key.key { case .leftArrow: -1; case .rightArrow: 1; case .upArrow: -7; default: 7 }
            if let day = month.calendar.date(byAdding: .day, value: days, to: month.calendar.startOfDay(for: date)), day >= today { choose(day) }
            return .handled
        }
        .onChange(of: month.calendar.startOfDay(for: date), initial: true) { month = MonthGrid(around: date) }
        .onAppear { isFocused = true }
    }

    private func choose(_ day: Date) { date = RemindTime.move(date, to: day) }
}

private struct DayCell: View {
    let day: Date, month: MonthGrid
    let isSelected: Bool, isToday: Bool, isPast: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            Text(verbatim: "\(month.calendar.component(.day, from: day))").font(isSelected ? .strong : .base).monospacedDigit()
                .foregroundStyle(isSelected ? Color.onInk : month.contains(day) && !isPast ? .ink : .ink2).opacity(isPast ? 0.5 : 1)
                .frame(width: 32, height: 32)
                .background(isSelected ? Color.ink : isToday ? .selected : hovering && !isPast ? .hover : .clear, in: .rect(cornerRadius: Radius.control))
                .contentShape(.rect)
        }
        .buttonStyle(SteadyButtonStyle()).disabled(isPast).focusable(false).onHover { hovering = $0 }
        .accessibilityLabel(day.formatted(Date.FormatStyle(locale: month.calendar.locale ?? .current).weekday(.wide).day().month(.wide))).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Время печатают в поле или меняют по полчаса.
struct TimePicker: View {
    @Binding var date: Date

    var body: some View {
        HStack(spacing: Space.s) {
            Text("Время")
            Spacer(minLength: 0)
            HStack(spacing: Space.xs) {
                // Системное поле рисует цифры на точку выше, чем текст рядом.
                TimeField(date: $date).fixedSize().offset(y: 1)
                VStack(spacing: 0) {
                    step("chevron-up", tr("Позже"), later: true)
                    step("chevron-down", tr("Раньше"), later: false)
                }
            }
            .padding(.leading, Space.s).frame(height: 32).background(Color.hover, in: .rect(cornerRadius: Radius.control))
        }
    }

    private func step(_ icon: String, _ label: String, later: Bool) -> some View {
        let new = RemindTime.shift(date, later: later)
        return Button { if let new { date = new } } label: { Icon(icon, size: 12).foregroundStyle(Color.ink2).opacity(new == nil ? 0.5 : 1).frame(width: 24, height: 16).contentShape(.rect) }
            .buttonStyle(SteadyButtonStyle()).buttonRepeatBehavior(.enabled).disabled(new == nil).focusable(false).accessibilityLabel(label)
    }
}

/// Системное поле времени без рамки: само понимает 12 и 24 часа, цифры печатают или меняют стрелками.
private struct TimeField: NSViewRepresentable {
    @Binding var date: Date

    func makeNSView(context: Context) -> NSDatePicker {
        let field = NSDatePicker()
        (field.datePickerStyle, field.datePickerElements) = (.textField, .hourMinute)
        (field.isBordered, field.isBezeled, field.drawsBackground, field.focusRingType) = (false, false, false, .none)
        (field.font, field.textColor) = (.monospacedDigitSystemFont(ofSize: 13, weight: .regular), NSColor(Color.ink))
        (field.target, field.action) = (context.coordinator, #selector(Coordinator.changed))
        field.setAccessibilityLabel(tr("Время"))
        return field
    }

    func updateNSView(_ field: NSDatePicker, context: Context) {
        context.coordinator.date = $date
        field.minDate = .now
        if field.dateValue != date { field.dateValue = date }
    }

    func makeCoordinator() -> Coordinator { Coordinator(date: $date) }

    final class Coordinator: NSObject {
        var date: Binding<Date>
        init(date: Binding<Date>) { self.date = date }
        @objc func changed(_ field: NSDatePicker) { date.wrappedValue = field.dateValue }
    }
}
