import AppKit
import UserNotifications

/// Напоминания о закладках и еженедельное письмо о забытых. Приходят, даже если Mewshelf закрыт.
@Observable
final class Reminders: NSObject, UNUserNotificationCenterDelegate {
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var planned: Task<Void, Never>?
    @ObservationIgnored private var last: [String: Date] = [:]
    @ObservationIgnored private var lastSecret: Set<String> = []
    @ObservationIgnored private var weeklyPlanned: Bool?
    /// Человек нажал на уведомление: номер закладки или nil, если это письмо о забытых.
    @ObservationIgnored var onOpen: (String?) -> Void = { _ in }
    private(set) var isBlocked = false
    var weekly: Bool { didSet { UserDefaults.standard.set(weekly, forKey: "forgotten.weekly"); Task { if weekly { await allow() }; planWeekly() } } }

    private static let prefix = "bookmark-", weeklyID = "forgotten"
    private var center: UNUserNotificationCenter { .current() }

    init(library: Library) {
        self.library = library
        weekly = UserDefaults.standard.bool(forKey: "forgotten.weekly")
        super.init()
        center.delegate = self
        refresh()
    }

    /// Спрашивает разрешение только тогда, когда человек сам захотел напоминание.
    @discardableResult
    func allow() async -> Bool {
        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        isBlocked = !allowed
        if !allowed { library.errorMessage = tr("macOS не разрешила Mewshelf уведомления. Включи их в Системных настройках → Уведомления → Mewshelf. Сами напоминания сохранятся в разделе «Напоминания».") }
        return allowed
    }

    /// Для macOS это другая программа, поэтому разрешение нужно снова. Без напоминаний не спрашиваем.
    func move() {
        guard weekly || !library.planned.isEmpty else { return }
        Task {
            await allow()
            (last, weeklyPlanned) = ([:], nil)
            refresh()
        }
    }

    /// Вызывается при каждом изменении библиотеки, поэтому ждёт, пока правки закончатся.
    func refresh() {
        planned?.cancel()
        planned = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.plan() }
        }
    }

    private func plan() {
        planWeekly()
        // macOS хранит не больше 64 будущих уведомлений.
        let items = library.planned.sorted { $0.remindAt! < $1.remindAt! }.prefix(60)
        let now = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.remindAt!) })
        let secret = Set(items.filter(library.isSecret).map(\.id))
        guard now != last || secret != lastSecret else { return }
        lastSecret = secret
        center.removePendingNotificationRequests(withIdentifiers: last.keys.map { Self.prefix + $0 })
        last = now
        for b in items {
            let content = UNMutableNotificationContent()
            // Уведомление видно и на заблокированном экране, поэтому о скрытой закладке говорим без названия.
            let secret = library.isSecret(b)
            content.title = secret ? tr("Напоминание из скрытой папки") : b.title
            content.body = secret ? tr("Нажми, чтобы открыть скрытые папки") : b.note.nonEmpty ?? b.summary.nonEmpty ?? b.host
            content.sound = .default
            content.userInfo = ["id": b.id]
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: b.remindAt!)
            center.add(UNNotificationRequest(identifier: Self.prefix + b.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    private func planWeekly() {
        // Забытых нет и до воскресенья не появится: письмо было бы ни о чём.
        let edge = Date.now.addingTimeInterval(7 * 86400 - Library.forgottenAfter), wanted = weekly && library.shareable.contains { $0.lastSeen < edge }
        guard wanted != weeklyPlanned else { return }
        weeklyPlanned = wanted
        center.removePendingNotificationRequests(withIdentifiers: [Self.weeklyID])
        guard wanted else { return }
        let content = UNMutableNotificationContent()
        content.title = tr("Забытые закладки")
        content.body = tr("Несколько закладок, которые давно не открывались")
        // Воскресенье, 11:00.
        center.add(UNNotificationRequest(identifier: Self.weeklyID, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 11, weekday: 1), repeats: true)))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["id"] as? String
        await MainActor.run {
            NSApp.activate()
            onOpen(id)
        }
    }

    /// Готовые варианты для меню «Напомнить».
    static func choices(now: Date = .now) -> [(name: String, date: Date)] {
        let calendar = Calendar.current
        func day(_ days: Int, _ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: days, to: now)!)! }
        var result: [(String, Date)] = []
        if calendar.component(.hour, from: now) < 18 { result.append((tr("Сегодня вечером"), day(0, 19))) }
        result += [(tr("Завтра утром"), day(1, 9)), (tr("Через неделю"), day(7, 9)), (tr("Через месяц"), day(30, 9))]
        return result
    }
}
