import AppKit
import ImageIO
import UniformTypeIdentifiers
import WebKit

struct CapturedPage {
    var image: CGImage
    var title: String
    var summary: String
    var text: String
    var materials: [Material] = []
}

struct CaptureError: LocalizedError {
    let errorDescription: String?
    /// Страницы больше нет, а не просто не вышло её снять.
    let gone: Bool
    init(_ text: String, gone: Bool = false) { errorDescription = text; self.gone = gone }
}

/// Открывает страницу в невидимом окне и снимает первый экран.
final class PageCapture: NSObject, WKNavigationDelegate {
    static let size = CGSize(width: 1440, height: 900)
    private let web: WKWebView
    private let window: NSWindow
    private var status = 0
    private var loaded: CheckedContinuation<Void, any Error>?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: CGRect(origin: .zero, size: Self.size), configuration: configuration)
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: Self.size),
                          styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.ignoresCycle, .transient]
        window.contentView = web
        web.navigationDelegate = self
        web.appearance = NSAppearance(named: .aqua)
        // Окно за пределами экрана WebKit считает скрытым и останавливает анимации:
        // без этого многие сайты снимаются пустыми.
        let keepRunning = Selector(("_setWindowOcclusionDetectionEnabled:"))
        if web.responds(to: keepRunning) { web.perform(keepRunning, with: nil) }
        window.orderBack(nil)
    }

    func close() {
        finish(CancellationError())
        web.navigationDelegate = nil
        web.stopLoading()
        window.orderOut(nil)
        window.close()
    }

    func capture(_ url: URL) async throws -> CapturedPage {
        try await load(url)
        guard status < 400 else { 
            throw status == 404 || status == 410 ? CaptureError("Страница не найдена (\(status))", gone: true) : CaptureError("Сайт ответил ошибкой \(status)")
        }
        _ = try? await script(Self.settle, seconds: 6)
        _ = try? await script(Self.closeBanners, seconds: 3)
        try await Task.sleep(for: .seconds(1.2))
        let info = try? await script(Self.metadata, seconds: 4) as? [String: String]
        let title = info?["title"] ?? web.title ?? ""
        if Self.isRobotCheck(title) { throw CaptureError("Сайт просит пройти проверку на робота") }
        var image = try await snapshot()
        for _ in 0..<2 where Self.looksEmpty(image) {
            try await Task.sleep(for: .seconds(2.5))
            image = try await snapshot()
        }
        return CapturedPage(image: image, title: title, summary: info?["summary"] ?? "", text: info?["text"] ?? "", materials: await materials())
    }

    /// Только текст и ссылки, без снимка: так чат заново смотрит, что сейчас на странице.
    func read(_ url: URL) async throws -> SitePage {
        try await load(url)
        guard status < 400 else { throw status == 404 || status == 410 ? CaptureError("Страница не найдена (\(status))", gone: true) : CaptureError("Сайт ответил ошибкой \(status)") }
        _ = try? await script(Self.settle, seconds: 5)
        _ = try? await script(Self.closeBanners, seconds: 3)
        // Многие сайты дорисовывают текст уже после загрузки.
        var info = try? await script(Self.metadata, seconds: 4) as? [String: String]
        for _ in 0..<3 where (info?["text"] ?? "").count < 200 {
            try await Task.sleep(for: .seconds(1))
            info = (try? await script(Self.metadata, seconds: 4) as? [String: String]) ?? info
        }
        if Self.isRobotCheck(info?["title"] ?? web.title ?? "") { throw CaptureError("Сайт просит пройти проверку на робота") }
        let materials = await materials(), here = web.url?.absoluteString ?? url.absoluteString
        // По этим ссылкам чат может перейти. Выход, корзину и удаление не трогаем.
        let links = materials.filter { $0.kind == .link && URLTools.isSameSite($0.url, as: here) && $0.url.range(of: "log-?out|sign-?out|log-?in|sign-?in|delete|remove|unsubscribe|cart|checkout", options: [.regularExpression, .caseInsensitive]) == nil }
        return SitePage(text: info?["text"] ?? "", links: links.prefix(80).map { .init(title: $0.title, url: $0.url) }, materials: materials, url: here)
    }

    private func materials() async -> [Material] { ((try? await script(Self.materials, seconds: 4) as? [[String]]) ?? []).compactMap { Material($0) } }

    private static func isRobotCheck(_ title: String) -> Bool {
        title.range(of: "^(just a moment|attention required|access denied|один момент|зачекайте|трохи зачекайте|请稍候|verifying you are human|vercel security checkpoint|nur einen moment|einen moment, bitte|samo trenutak|un (momento|instant)( por favor)?(…|\\.\\.\\.)?$)", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Вся страница целиком в PDF. Сначала прокручиваем, чтобы подгрузились картинки ниже первого экрана.
    func copy() async throws -> Data? {
        _ = try? await script(Self.scrollThrough, seconds: 8)
        // На страницах с тяжёлой анимацией WebKit может собирать PDF бесконечно.
        let data: Data? = await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<Data?, Never>? = continuation
            web.createPDF { result in waiting?.resume(returning: try? result.get()); waiting = nil }
            Task {
                try? await Task.sleep(for: .seconds(20))
                waiting?.resume(returning: nil)
                waiting = nil
            }
        }
        return data.flatMap { $0.count < 25 << 20 ? $0 : nil }
    }

    private func load(_ url: URL) async throws {
        try await withCheckedThrowingContinuation { continuation in
            loaded = continuation
            web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25))
            Task { [weak self] in
                // Тяжёлые страницы грузятся бесконечно: снимаем то, что уже видно.
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                self.finish(self.status == 0 ? CaptureError("Сайт не отвечает") : nil)
            }
        }
    }

    private func finish(_ error: (any Error)? = nil) {
        guard let continuation = loaded else { return }
        loaded = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    private func script(_ body: String, seconds: Double) async throws -> Any? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UncheckedBox, any Error>) in
            var waiting: CheckedContinuation<UncheckedBox, any Error>? = continuation
            web.callAsyncJavaScript(body, in: nil, in: .defaultClient) { result in
                guard let current = waiting else { return }
                waiting = nil
                current.resume(with: result.map { UncheckedBox(value: $0) })
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                guard let current = waiting else { return }
                waiting = nil
                current.resume(throwing: CaptureError("Страница не ответила"))
            }
        }.value
    }

    private struct UncheckedBox: @unchecked Sendable { let value: Any? }

    private func snapshot() async throws -> CGImage {
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: Self.size.width)
        // Зависшая страница может не ответить никогда, и тогда остановилась бы вся очередь.
        let image: NSImage = try await withCheckedThrowingContinuation { continuation in
            var waiting: CheckedContinuation<NSImage, any Error>? = continuation
            web.takeSnapshot(with: configuration) { image, error in
                guard let current = waiting else { return }
                waiting = nil
                if let image { current.resume(returning: image) } else { current.resume(throwing: error ?? CaptureError("Не удалось снять страницу")) }
            }
            Task {
                try? await Task.sleep(for: .seconds(15))
                guard let current = waiting else { return }
                waiting = nil
                current.resume(throwing: CaptureError("Страница не ответила"))
            }
        }
        guard let result = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw CaptureError("Не удалось снять страницу") }
        return result
    }

    /// Почти весь кадр одного цвета, значит страница ещё не дорисовалась.
    static func looksEmpty(_ image: CGImage) -> Bool {
        let (w, h) = (96, 60)
        var pixels = [UInt8](repeating: 0, count: w * h)
        guard let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var histogram = [Int](repeating: 0, count: 64)
        for p in pixels { histogram[Int(p) / 4] += 1 }
        return Double(histogram.max() ?? 0) > Double(w * h) * 0.985
    }

    @concurrent nonisolated static func writeJPEG(_ image: CGImage, to url: URL) async throws { try jpeg(image).write(to: url) }
    @concurrent nonisolated static func makeJPEG(_ image: CGImage) async throws -> Data { try jpeg(image) }

    nonisolated private static func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw CaptureError("Не удалось сохранить снимок") }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw CaptureError("Не удалось сохранить снимок") }
        return data as Data
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { fail(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { fail(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(CaptureError("Страница закрылась с ошибкой")) }

    private func fail(_ error: any Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return } // страница сама перешла на другой адрес
        let text = switch code {
        case NSURLErrorNotConnectedToInternet: "Нет интернета"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: "Сайт не найден"
        case NSURLErrorTimedOut: "Сайт не отвечает"
        default: error.localizedDescription
        }
        // Имя сайта не нашлось: может, его нет, а может, не работает сам интернет. Разберётся проверка ссылок, она видит все сайты сразу.
        finish(CaptureError(text))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        ["http", "https", "about", "data", "blob"].contains(action.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .allow }
        status = (response.response as? HTTPURLResponse)?.statusCode ?? 200
        if response.canShowMIMEType { return .allow }
        finish(CaptureError("Это файл, а не страница"))
        return .cancel
    }

    // MARK: Сценарии внутри страницы

    private static let settle = """
    const wait = ms => new Promise(r => setTimeout(r, ms));
    const images = [...document.images].filter(i => { const r = i.getBoundingClientRect(); return r.top < innerHeight && r.bottom > 0; });
    await Promise.race([Promise.all([document.fonts.ready, ...images.map(i => i.decode().catch(() => {}))]), wait(4500)]);
    """

    private static let scrollThrough = """
    const end = Math.min(document.documentElement.scrollHeight, innerHeight * 12);
    for (let y = 0; y < end; y += innerHeight * 0.9) { scrollTo(0, y); await new Promise(r => setTimeout(r, 90)); }
    scrollTo(0, 0);
    await new Promise(r => setTimeout(r, 300));
    """

    private static let closeBanners = """
    const seen = e => { const r = e.getBoundingClientRect(), s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden'; };
    const known = ['#onetrust-reject-all-handler', '#CybotCookiebotDialogBodyButtonDecline', '#didomi-notice-disagree-button',
      '.fc-cta-do-not-consent', '[data-testid="uc-deny-all-button"]', '.cky-btn-reject', '.cc-deny', '#axeptio_btn_dismiss',
      '.osano-cm-denyAll', '[data-cookiefirst-action="reject"]', '.iubenda-cs-reject-btn', '#truste-consent-required'];
    const words = /^(reject( all)?( cookies)?|decline( all)?( cookies)?|deny( all)?|refuse( all)?|(accept |use )?(only )?(necessary|essential)( cookies)?( only)?|no,? thanks|отклонить( все)?|отказаться|только необходимые|відхилити( все| всі)?|лише необхідні|全部拒绝|拒绝(全部|所有)?|仅(限)?必要( ?cookie)?|alle ablehnen|ablehnen|nur (notwendige|erforderliche|essenzielle)( cookies)?|tout refuser|refuser( tout)?|continuer sans accepter|rechazar( tod[oa]s?| cookies)?|s[oó]lo (las )?necesarias|odbij( sve)?|samo neophodn[ei]( kolačić[ei])?)$/i;
    let button = known.map(s => document.querySelector(s)).find(e => e && seen(e));
    if (!button) button = [...document.querySelectorAll('button, [role=button], a')].find(e => words.test((e.innerText || '').trim()) && seen(e));
    if (button && !(button.tagName === 'A' && button.href && !button.getAttribute('href').startsWith('#'))) { button.click(); await new Promise(r => setTimeout(r, 500)); }
    const name = /cookie|consent|gdpr|onetrust|cmp-|privacy-banner/i;
    for (const e of document.querySelectorAll('div, section, aside, dialog, form')) {
      const s = getComputedStyle(e);
      if ((s.position === 'fixed' || s.position === 'sticky') && name.test(e.id + ' ' + e.className + ' ' + (e.getAttribute('aria-label') || ''))) e.style.setProperty('display', 'none', 'important');
    }
    return true;
    """

    /// Всё, что можно показать кроме текста: ссылки, картинки, видео, файлы и команды. По три слова: вид, название, адрес.
    private static let materials = """
    const list = [], seen = new Set([location.href.split('#')[0]]), count = {}, limits = { link: 200, image: 40, video: 12, file: 30, command: 16 };
    const clean = t => (t || '').replace(/\\s+/g, ' ').trim();
    const add = (kind, title, url) => {
      const key = url || title;
      if (!key || seen.has(key) || (count[kind] = count[kind] || 0) >= limits[kind] || (url && !/^https?:/.test(url))) return;
      seen.add(key); count[kind]++; list.push([kind, clean(title).slice(0, 300), url]);
    };
    const files = /\\.(pdf|zip|dmg|pkg|exe|msi|deb|rpm|appimage|apk|tar|t?gz|xz|7z|rar|csv|xlsx?|docx?|pptx?|epub|mp3|wav|glb|gltf|fbx|obj|blend|stl|ttf|otf|woff2?)$/i;
    const videos = /^(www\\.|m\\.)?youtube\\.com\\/(watch|shorts)|^youtu\\.be\\/\\w|^(www\\.)?vimeo\\.com\\/\\d|\\.(mp4|webm|mov|m3u8)$/i;
    // Сначала ссылки на свои страницы: по ним чат ищет ответ дальше.
    const links = [...document.querySelectorAll('a[href]')], own = links.filter(a => a.host === location.host), rest = links.filter(a => a.host !== location.host);
    for (const a of [...own, ...rest]) {
      if (!/^https?:$/.test(a.protocol)) continue;
      const url = a.href.split('#')[0], title = clean(a.innerText) || clean(a.getAttribute('aria-label')) || clean(a.title) || clean(a.querySelector('img')?.alt);
      if (files.test(a.pathname) || a.hasAttribute('download')) add('file', title || a.pathname.split('/').pop(), url);
      else if (videos.test(a.host + a.pathname)) add('video', title, url);
      else if (title && title.length < 160) add('link', title, url);
    }
    const poster = document.querySelector('meta[property="og:image"], meta[name="twitter:image"]')?.content;
    if (poster) { try { add('image', document.title, new URL(poster, location.href).href); } catch {} }
    for (const i of document.images) {
      // Спрятанные картинки меню и мелкие значки не нужны.
      const box = i.getBoundingClientRect();
      if (i.naturalWidth < 160 || i.naturalHeight < 90 || box.width < 80 || box.height < 45 || i.closest('nav, footer') || i.checkVisibility?.({ visibilityProperty: true, opacityProperty: true }) === false) continue;
      add('image', i.alt || i.closest('figure')?.querySelector('figcaption')?.innerText || i.title || '', i.currentSrc || i.src);
    }
    for (const v of document.querySelectorAll('video')) add('video', v.getAttribute('aria-label') || v.title || '', (v.currentSrc || v.src || v.querySelector('source')?.src || '').split('#')[0]);
    for (const f of document.querySelectorAll('iframe[src]')) {
      const tube = f.src.match(/youtube(?:-nocookie)?\\.com\\/embed\\/([\\w-]{6,})/), vimeo = f.src.match(/player\\.vimeo\\.com\\/video\\/(\\d+)/);
      if (tube) add('video', f.title, 'https://www.youtube.com/watch?v=' + tube[1]); else if (vimeo) add('video', f.title, 'https://vimeo.com/' + vimeo[1]);
    }
    const command = /^\\s*(?:[$>%#]\\s+)?((?:sudo )?(?:npm|npx|pnpm|yarn|bunx?|deno|brew|pip3?|pipx|uvx?|cargo|go (?:install|get)|gem|composer|docker|git clone|curl|wget|apt(?:-get)?|winget|choco|scoop|conda|claude|codex) [^\\n]{3,280})/;
    const quick = /(npm|npx|yarn|bunx?|deno|brew|pip|uvx?|cargo|go|gem|composer|docker|git|curl|wget|apt|winget|choco|scoop|conda|claude|codex)\\s/;
    let looked = 0;
    for (const e of document.querySelectorAll('pre, code, kbd, button, input[readonly], textarea, span, p, div')) {
      if (++looked > 6000 || (count.command || 0) >= limits.command) break;
      if (e.childElementCount > 40) continue;
      // innerText медленный, поэтому сначала быстрый взгляд: есть ли тут вообще похожее на команду.
      const raw = e.value || e.textContent || '';
      if (raw.length > 3000 || !quick.test(raw)) continue;
      const text = e.value || e.innerText || '';
      if (!text || text.length > 1500 || (!/^(PRE|CODE)$/.test(e.tagName) && text.length > 300)) continue;
      const lines = /^(PRE|CODE)$/.test(e.tagName) ? text.split('\\n') : [text.split('\\n')[0]];
      for (const line of lines) { const found = line.match(command); if (found) add('command', found[1].trim(), ''); }
    }
    return list;
    """

    private static let metadata = """
    const meta = n => document.querySelector(`meta[name="${n}"], meta[property="${n}"]`)?.content?.trim() || '';
    // На GitHub перед описанием проекта стоят меню, файлы и сообщения о правках. Главный текст ставим первым: по началу модель и судит о странице.
    const clean = e => (e?.innerText || '').replace(/\\s+/g, ' ').trim();
    const pageText = () => {
      const all = clean(document.querySelector('main, article') || document.body);
      const articles = [...document.querySelectorAll('article, [itemprop=articleBody], .markdown-body')].filter(e => !e.parentElement.closest('article, [itemprop=articleBody], .markdown-body'));
      const [first, second] = articles.map(clean).sort((a, b) => b.length - a.length);
      // Несколько похожих статей подряд означают ленту: у неё главного текста нет.
      if (!first || first.length < 300 || first.length < 2 * (second?.length ?? 0) || all.startsWith(first)) return all;
      return first + ' ' + all.replace(first, () => '');
    };
    return {
      title: (document.title || meta('og:title')).trim().slice(0, 250),
      summary: (meta('description') || meta('og:description')).slice(0, 500),
      text: pageText().slice(0, 40000),
    };
    """
}

/// Очередь снимков: не больше двух страниц одновременно.
@Observable
final class CaptureQueue {
    private(set) var active: Set<String> = []
    private(set) var pending: [String] = []
    @ObservationIgnored private let library: Library
    @ObservationIgnored var onFinished: (String) -> Void = { _ in }
    /// Закладки, снимок которых пришёл из браузера, и название страницы, которое видел человек.
    @ObservationIgnored private var seen: [String: String] = [:]
    /// Закладки из папок с паролем и сами эти папки.
    @ObservationIgnored private var lockedIn: [String: String] = [:]

    init(library: Library) { self.library = library }

    func isWorking(_ id: String) -> Bool { active.contains(id) || pending.contains(id) }
    var remaining: Int { active.count + pending.count }

    func add(_ ids: some Sequence<String>) {
        for id in ids where !isWorking(id) { pending.append(id) }
        next()
    }

    /// Человек сам попросил новый снимок: снимок из браузера больше не бережём.
    func refresh(_ ids: some Sequence<String>) {
        for id in ids where !isWorking(id) { seen[id] = nil; pending.append(id) }
        next()
    }

    func add(_ ids: some Sequence<String>, lockedIn folder: String) {
        for id in ids { lockedIn[id] = folder }
        add(ids)
    }

    /// Снимок и текст прямо из вкладки. Так сохраняются страницы за входом и сайты, которые не пускают программы.
    func attach(_ id: String, title: String, text: String, image: Data?) {
        if let image, let source = CGImageSourceCreateWithData(image as CFData, nil), let size = CGImageSourceCreateImageAtIndex(source, 0, nil), size.width > 200 {
            let name = "\(id)-\(UUID().uuidString.prefix(8)).jpg", old = library.stored(id)?.screenshot
            let folder = library.store.screenshots
            if (try? image.write(to: folder.appending(path: name))) != nil,
               library.update([id], { $0.screenshot = name; $0.captureError = nil; $0.linkError = nil }) {
                seen[id] = title
                if let old { try? FileManager.default.removeItem(at: folder.appending(path: old)) }
            }
        }
        if !text.isEmpty { library.setPageText(String(text.prefix(40000)), for: id) }
    }

    /// Та же ли это страница, что была во вкладке: вместо неё сайт мог показать форму входа.
    static func isSamePage(_ a: String, _ b: String) -> Bool {
        let (a, b) = (a.lowercased().filter(\.isLetter), b.lowercased().filter(\.isLetter))
        return !a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a))
    }

    private func next() {
        while active.count < 2, !pending.isEmpty {
            let id = pending.removeFirst()
            // Скрытые папки могли закрыться, пока закладка ждала: снимок всё равно нужен.
            let folder = library.stored(id) == nil ? lockedIn[id] : nil
            guard let bookmark = library.stored(id) ?? folder.flatMap({ library.lockedItem(id, in: $0)?.bookmark }), let url = URL(string: bookmark.url) else { continue }
            active.insert(id)
            Task {
                if let folder { await capture(id, url, lockedIn: folder) } else { await capture(id, url) }
                active.remove(id)
                onFinished(id)
                next()
            }
        }
    }

    private func capture(_ id: String, _ url: URL) async {
        let page = PageCapture()
        defer { page.close() }
        do {
            let result = try await page.capture(url)
            // Снимок из браузера бережём один раз: только от того снимка, который Mewshelf делает сама сразу после сохранения.
            if let title = seen.removeValue(forKey: id), !Self.isSamePage(title, result.title) { return }
            let name = "\(id)-\(UUID().uuidString.prefix(8)).jpg"
            let folder = library.store.screenshots
            try await PageCapture.writeJPEG(result.image, to: folder.appending(path: name))
            guard let before = library.stored(id) else {
                // Закладку успели удалить или закрыть паролем: снимок не должен остаться на диске.
                try? FileManager.default.removeItem(at: folder.appending(path: name))
                return
            }
            library.setPageText(result.text, for: id)
            library.setMaterials(result.materials, for: id)
            let saved = library.update([id]) { b in
                b.screenshot = name
                b.captureError = nil
                b.linkError = nil
                b.checkedAt = .now
                if !b.titleLocked, !result.title.isEmpty { b.title = result.title }
                if b.summary.isEmpty, !b.summaryLocked { b.summary = result.summary }
            }
            if saved, let old = before.screenshot { try? FileManager.default.removeItem(at: folder.appending(path: old)) }
            await saveCopy(page, id)
        } catch {
            // Прежний снимок и копия остаются на месте. Если снимок дал браузер, ошибка человеку не важна.
            guard seen.removeValue(forKey: id) == nil else { return }
            library.update([id]) { b in
                b.captureError = error.localizedDescription
                if (error as? CaptureError)?.gone == true { b.linkError = error.localizedDescription; b.checkedAt = .now }
            }
        }
    }

    /// Закладка лежит в папке с паролем: снимок и копия попадают на диск только зашифрованными.
    private func capture(_ id: String, _ url: URL, lockedIn folder: String) async {
        let page = PageCapture()
        defer { page.close() }
        do {
            let result = try await page.capture(url), image = try await PageCapture.makeJPEG(result.image)
            library.fill(id, in: folder, files: ["jpg": image]) { item in
                (item.bookmark.captureError, item.bookmark.linkError, item.bookmark.checkedAt, item.text, item.materials) = (nil, nil, .now, result.text, result.materials)
                if !item.bookmark.titleLocked, !result.title.isEmpty { item.bookmark.title = result.title }
                if item.bookmark.summary.isEmpty, !item.bookmark.summaryLocked { item.bookmark.summary = result.summary }
            }
            if Self.keepsCopies, let copy = try? await page.copy() { library.fill(id, in: folder, files: ["pdf": copy]) { _ in } }
        } catch { library.fill(id, in: folder) { $0.bookmark.captureError = error.localizedDescription } }
    }

    static var keepsCopies: Bool { UserDefaults.standard.object(forKey: "copies") as? Bool ?? true }

    private func saveCopy(_ page: PageCapture, _ id: String) async {
        guard Self.keepsCopies, let data = try? await page.copy(), let before = library.stored(id) else { return }
        let name = "\(id)-\(UUID().uuidString.prefix(8)).pdf", folder = library.store.copies
        guard (try? data.write(to: folder.appending(path: name), options: .atomic)) != nil, library.update([id], { $0.copy = name }) else { return }
        if let old = before.copy { try? FileManager.default.removeItem(at: folder.appending(path: old)) }
    }
}
