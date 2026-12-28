import Foundation

/// Кнопка для браузеров, куда расширение не поставить. Это закладка с маленьким скриптом: она открывает в Mewshelf окно добавления с адресом страницы.
enum SaveButton {
    static let page = URL(string: "http://127.0.0.1:\(Bridge.port)/button")!
    static let script = "javascript:void(location.href='mewshelf://add?url='+encodeURIComponent(location.href)+'&title='+encodeURIComponent(document.title))"

    /// Страница, с которой кнопку перетаскивают на панель закладок.
    static func html(language: String) -> String {
        func safe(_ text: String) -> String { text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing("\"", with: "&quot;") }
        return """
        <!doctype html><html lang="\(language)"><meta charset="utf-8"><title>\(safe(tr("Кнопка Mewshelf")))</title>
        <style>
        :root { color-scheme: light dark; }
        body { margin: 0; min-height: 100vh; display: grid; place-items: center; font: 15px/22px system-ui; background: light-dark(#fff, #161616); color: light-dark(#141414, #f5f5f5); }
        main { max-width: 380px; padding: 24px; text-align: center; }
        a { display: inline-block; padding: 12px 20px; border-radius: 12px; font-weight: 600; text-decoration: none; cursor: grab; background: light-dark(#141414, #f5f5f5); color: light-dark(#fff, #141414); }
        h1 { margin: 24px 0 8px; font-size: 20px; line-height: 26px; } p { margin: 0 0 8px; color: light-dark(#6b6b6f, #9e9ea3); }
        </style>
        <main><a href="\(safe(script))" onclick="return false">\(safe(tr("В Mewshelf")))</a>
        <h1>\(safe(tr("Перетащи эту кнопку на панель закладок")))</h1>
        <p>\(safe(tr("Потом нажимай её на любой странице. Mewshelf откроет окно, где можно выбрать папку и сохранить.")))</p>
        <p>\(safe(tr("Панель закладок не видна? В Safari её открывает ⇧⌘B, в других браузерах чаще всего тоже.")))</p></main></html>
        """
    }
}
