import Foundation

/// Safari читает расширение прямо из этого вложения: файлы те же, что и у остальных браузеров, из папки ChromeExtension.
/// Свой код вложению не нужен, но класс для него обязателен.
final class SafariHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) { context.completeRequest(returningItems: nil) }
}
