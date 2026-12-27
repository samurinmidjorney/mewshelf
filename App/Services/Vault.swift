import AppKit
import LocalAuthentication

/// Открывает скрытые папки по Touch ID или паролю Mac. Когда человек отошёл, сам закрывает и их, и папки со своим паролем.
@Observable
final class Vault {
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var asking = false

    init(library: Library) {
        self.library = library
        let center = NotificationCenter.default, system = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.lockSoon() } }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.timer?.cancel() } }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            system.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.lock() } }
        }
    }

    func lock() {
        timer?.cancel()
        library.setUnlocked(false)
        library.closeFolders()
    }

    private func lockSoon() {
        guard library.isUnlocked || !library.openFolders.isEmpty else { return }
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { self?.lock() }
        }
    }

    /// Спрашивает владельца Mac. Возвращает true, если скрытое теперь видно.
    @discardableResult
    func unlock() async -> Bool {
        if library.isUnlocked { return true }
        guard !asking else { return false }
        asking = true
        defer { asking = false }
        do {
            guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: tr("открыть скрытые папки")) else { return false }
            library.setUnlocked(true)
            return true
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) { return false }
        catch {
            library.errorMessage = tr("Не удалось проверить, что это ты. \(error.localizedDescription)")
            return false
        }
    }
}
