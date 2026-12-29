import Network
import SwiftUI
import UniformTypeIdentifiers

/// Собирает части приложения в одном месте.
final class AppModel {
    let library: Library
    let captures: CaptureQueue
    let settings = AISettings()
    let organizer: Organizer
    let links: LinkChecker
    let state = AppState()
    let vault: Vault
    let reminders: Reminders
    let chrome: ChromeSync
    let safari: SafariSync
    let x: XImport
    let agents: AgentServer
    let assistant: Assistant
    let dictation: Dictation
    private let bridge = Bridge()
    private let network = NWPathMonitor()

    init() throws {
        LinkChecker.forgetNetworkCache()
        let custom = ProcessInfo.processInfo.environment["MEWSHELF_DATA_DIR"].map { URL(filePath: $0) }
        let isMoving = custom == nil && Home.needsMove()
        if isMoving { try Self.quitPolka() }
        if custom == nil { try Home.moveLibrary() }
        let library = try Library(store: Store(directory: custom ?? Home.folder))
        self.library = library
        captures = CaptureQueue(library: library)
        organizer = Organizer(library: library, settings: settings)
        links = LinkChecker(library: library)
        vault = Vault(library: library)
        reminders = Reminders(library: library)
        if isMoving { reminders.move() }
        chrome = ChromeSync(library: library)
        safari = SafariSync(library: library)
        x = XImport(library: library)
        agents = AgentServer(library: library)
        assistant = Assistant(library: library, settings: settings)
        dictation = Dictation(library: library)
        assistant.visit = { address in
            guard let url = URL(string: address) else { throw CaptureError("Сайт не найден") }
            let page = PageCapture()
            defer { page.close() }
            return try await page.read(url)
        }
        assistant.onRemind = { [reminders] in Task { await reminders.allow() } }
        assistant.onFolders = { [state] in state.fold(.folders, false); state.expanded.formUnion($0) }
        connect()
        captures.onFinished = { [organizer, settings] id in
            guard settings.automatic, settings.isReady, let b = library.bookmark(id), b.organizedAt == nil, !library.isSecret(b) else { return }
            organizer.add([id])
        }
        library.onAdded = { [captures, state] ids in captures.add(ids); state.saved += ids.count }
        library.onLocked = { [captures] ids, folder in captures.add(ids, lockedIn: folder) }
        library.onChange = { [reminders] in reminders.refresh() }
        // В прошлый раз Mewshelf могли закрыть раньше, чем закрытое паролем ушло из его копий.
        library.scrub(quietly: true)
        reminders.onOpen = { [state, vault] id in
            guard let id else { state.scope = .forgotten; return }
            state.scope = .reminders
            Task {
                if library.isLocked(id) { await vault.unlock() }
                if library.bookmark(id) != nil { state.reveal(id, in: .reminders) }
            }
        }
        // Снимки, которые не успели сделать в прошлый раз или не вышли из-за связи.
        captures.add(library.awaitingCapture())
        // Интернет вернулся: доделываем то, что сохранили без него.
        network.pathUpdateHandler = { [captures] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in captures.add(library.awaitingCapture(offlineOnly: true)) }
        }
        network.start(queue: .main)
        bridge.onBusy = { [chrome] in if chrome.isPortBusy != $0 { chrome.isPortBusy = $0 } }
        bridge.start()
        Task { [links] in
            // Mewshelf может быть открыт неделями, поэтому копию и ссылки проверяем не только при запуске.
            var failed = false, checked: Date?
            while !Task.isCancelled {
                do { try await library.store.backUpToday(); failed = false } catch {
                    if !failed { library.show(tr("Не удалось сделать резервную копию")) }
                    failed = true
                }
                try? await Task.sleep(for: .seconds(20))
                if checked.map({ $0.timeIntervalSinceNow < -86400 }) ?? true, UserDefaults.standard.object(forKey: "links.monthly") as? Bool ?? true { checked = .now; links.checkOld() }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// Прежняя программа не должна писать в базу, пока папка переезжает.
    private static func quitPolka() throws {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Home.oldID) {
            app.terminate()
            for _ in 0..<50 where kill(app.processIdentifier, 0) == 0 { usleep(100_000) }
            guard kill(app.processIdentifier, 0) != 0 else { throw SQLiteError(message: tr("Закрой Polka и открой Mewshelf снова")) }
        }
    }

    /// Что можно сделать с Mewshelf снаружи: из расширения Chrome, из браузера после входа в X и из ИИ-агента.
    private func connect() {
        ChromeExtension.refresh()
        bridge.on("POST /add") { [library, captures] request in
            guard request.isFromExtension else { return .forbidden }
            guard let page = try? JSONDecoder().decode(SharedPage.self, from: request.body) else { return .bad }
            let (result, bookmark) = library.receive(page)
            guard let b = bookmark else { return .json(["result": result]) }
            // Уже сохранённую закладку дополняем, только если прежний снимок не удался.
            if result == "added" || b.screenshot == nil || b.captureError != nil || b.linkError != nil {
                captures.attach(b.id, title: page.title ?? "", text: page.text ?? "", image: page.picture)
            }
            let id = library.isLocked(b.id) ? nil : b.id
            if let text = page.highlight {
                if library.addHighlight(text, to: b.id) { library.show(tr("Выделение сохранено")) }
                return .json(["result": "highlighted", "id": id])
            }
            return .json(["result": result, "id": id])
        }
        bridge.on("POST /folders") { [library] request in
            guard request.isFromExtension else { return .forbidden }
            return .json(library.shelf(for: (try? JSONDecoder().decode([String: String].self, from: request.body))?["url"]))
        }
        bridge.on("POST /show") { [library, state] request in
            guard request.isFromExtension else { return .forbidden }
            guard let id = (try? JSONDecoder().decode([String: String].self, from: request.body))?["id"], library.bookmark(id) != nil, !library.isLocked(id) else { return .bad }
            state.reveal(id, in: .all)
            // Обычная просьба выйти вперёд не сработает: сейчас впереди Chrome. А так откроется и закрытое окно.
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
            return .json([String: String]())
        }
        bridge.on("POST /sync") { [chrome] request in
            // Список закладок отдаём только своему расширению.
            guard request.isFromOwnExtension else { return .forbidden }
            guard let message = try? JSONDecoder().decode(ChromeSync.Message.self, from: request.body) else { return .bad }
            return .json(chrome.handle(message))
        }
        bridge.on("GET /button") { _ in Bridge.Response(type: "text/html", body: Data(SaveButton.html(language: Bundle.main.preferredLocalizations.first ?? "en").utf8)) }
        bridge.on("GET /x") { [x] in x.finish($0.query) }
        bridge.on("POST /mcp") { [agents] request in
            guard request.headers["origin"] == nil, request.headers["x-mewshelf-token"] == agents.token else { return .forbidden }
            return Bridge.Response(body: agents.answer(request.body) ?? Data())
        }
    }

    /// Открывает Mewshelf заново, чтобы включился другой язык.
    func relaunch() {
        bridge.stop()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("MEWSHELF_") }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    func importFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { library.errorMessage = tr("Не удалось открыть файл"); return }
        let text = String(decoding: data, as: UTF8.self), items = ["csv", "json", "js"].contains(url.pathExtension.lowercased()) ? BookmarkTable.parse(text) : BookmarkFile.parse(text)
        if items.isEmpty { library.errorMessage = tr("В этом файле нет закладок. Подойдёт HTML из браузера, а также CSV или JSON из Raindrop, Pocket и расширений для X.") }
        else { library.importItems(items) }
    }

    func importTidy() {
        do { let (items, shots) = try TidyImport.read(); library.importItems(items, screenshots: shots) }
        catch { library.errorMessage = tr("Не удалось прочитать базу Tidy. \(error.localizedDescription)") }
    }

    /// mewshelf://add?url=…&title=… открывает окно добавления. Молча не сохраняем: такую ссылку может подсунуть любой сайт.
    /// Ссылки polka:// остались в кнопках, которые сохранили до смены имени.
    /// mewshelf://open просто открывает Mewshelf, это делает сама система.
    func open(_ url: URL) {
        if url.isFileURL { importFile(url); return }
        guard ["mewshelf", "polka"].contains(url.scheme), url.host() == "add", let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let address = query.first(where: { $0.name == "url" })?.value else { return }
        guard URLTools.extract(address).count == 1 else { return }
        state.sheet = .add(address, title: query.first { $0.name == "title" }?.value)
    }
}

struct HTMLFile: FileDocument {
    static let readableContentTypes = [UTType.html]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

/// С ключом --mcp та же программа работает посредником для ИИ-агента и не показывает окон.
@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--mcp") { AgentProxy.run(); return }
        // До первого обращения к текстам: иначе язык, выбранный в Polka, включился бы только со второго раза.
        if ProcessInfo.processInfo.environment["MEWSHELF_DATA_DIR"] == nil { Home.copySettings() }
        MewshelfApp.main()
    }
}

struct MewshelfApp: App {
    @AppStorage("theme") private var theme = "system"
    private let model: Result<AppModel, any Error>

    init() {
        _ = AppLanguage.launched
        // macOS утолщает светлый текст на тёмном фоне. Отключаем это только для Mewshelf:
        // San Francisco становится тоньше и чётче.
        UserDefaults.standard.set(0, forKey: "AppleFontSmoothing")
        UserDefaults.standard.set(true, forKey: "CGFontRenderingFontSmoothingDisabled")
        model = Result { try AppModel() }
    }

    var body: some Scene {
        Window(Text(verbatim: "Mewshelf"), id: "main") {
            switch model {
            case .success(let model):
                RootView(model: model).environment(model.library).environment(model.captures).environment(model.organizer)
                    .environment(model.settings).environment(model.state).environment(model.links)
                    .environment(model.vault).environment(model.reminders).environment(model.assistant).environment(model.chrome).environment(model.dictation)
                    .onAppear { applyTheme(theme) }
                    .onChange(of: theme) { applyTheme(theme) }
                    .onOpenURL { model.open($0) }
            case .failure(let error):
                ContentUnavailableView("База не открылась", systemImage: "externaldrive.badge.xmark", description: Text(error.localizedDescription))
                    .frame(minWidth: 500, minHeight: 300)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 800)
        .commands { if case .success(let model) = model { MainCommands(model: model) } }

        WindowGroup("Сохранённая копия", id: "copy", for: String.self) { $id in
            if case .success(let model) = model, let id { CopyView(id: id).environment(model.library).onAppear { applyTheme(theme) } }
        }
        .defaultSize(width: 900, height: 900)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            if case .success(let model) = model {
                SettingsView(model: model).environment(model.settings).environment(model.library).environment(model.links).environment(model.reminders).environment(model.dictation)
            }
        }
    }
}

struct MainCommands: Commands {
    let model: AppModel
    private var state: AppState { model.state }
    private var selected: [Bookmark] { state.selection.compactMap(model.library.bookmark) }
    /// Открытая папка с паролем и выбранное в ней. Обычным командам её закладки не видны, а открыть, обновить и удалить их можно.
    private var locked: String? { state.folderID.flatMap { model.library.isOpen($0) ? $0 : nil } }
    private var inside: [String] { locked.map { folder in state.selection.filter { model.library.lockedItem($0, in: folder) != nil } } ?? [] }
    private var isIdle: Bool { selected.isEmpty && inside.isEmpty }

    /// В тексте ⌘⌫ стирает строку, а не выбранную закладку. Из других окон закладки тоже не удаляем.
    private func delete() {
        if NSApp.currentEvent?.type == .keyDown, let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            if text.isEditable { text.deleteToBeginningOfLine(nil) }
            return
        }
        guard state.window?.isKeyWindow == true, state.sheet == nil else { return }
        if let locked { inside.forEach { model.library.deleteLocked($0, in: locked) }; return }
        state.deleteSelection(in: state.showsDetails ? selected : model.library.visible(state.scope, query: state.query, sort: state.sort, filter: state.filter), model.library)
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("О Mewshelf") {
                let link: [NSAttributedString.Key: Any] = [.link: About.letter() as Any, .font: NSFont.systemFont(ofSize: 11)]
                NSApp.orderFrontStandardAboutPanel(options: [.credits: NSAttributedString(string: About.email, attributes: link)])
                NSApp.activate()
            }
        }
        CommandGroup(replacing: .help) {
            Button("Написать автору…") { if let letter = About.letter() { NSWorkspace.shared.open(letter) } }
        }
        CommandGroup(replacing: .newItem) {
            Button("Добавить закладку…") { state.sheet = .add("") }.keyboardShortcut("n")
            Button("Новая папка…") { state.sheet = .folder(Folder(parentID: model.library.folder(state.folderID).flatMap { $0.isPlain ? $0.id : nil }, name: ""), isNew: true) }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Новая умная папка…") { state.sheet = .folder(.newSmart, isNew: true) }.keyboardShortcut("n", modifiers: [.command, .option])
        }
        CommandGroup(replacing: .importExport) {
            Button("Импортировать закладки…") { state.importing = true }
            if TidyImport.isAvailable { Button("Перенести из Tidy") { model.importTidy() } }
            Button("Экспортировать закладки…") { state.exporting = true }.disabled(model.library.bookmarks.isEmpty)
        }
        CommandGroup(after: .textEditing) {
            Button("Найти") { state.focusSearch += 1 }.keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            Button("Карточки") { state.isList = false }.keyboardShortcut("1")
            Button("Список") { state.isList = true }.keyboardShortcut("2")
            Picker("Порядок", selection: Binding { state.sort } set: { state.sort = $0 }) { ForEach(SortOrder.allCases) { Text($0.name).tag($0) } }
            Picker("Показывать", selection: Binding { state.filter } set: { state.filter = $0 }) { ForEach(ReadFilter.allCases) { Text($0.name).tag($0) } }
            Button(state.showsDetails ? "Скрыть подробности" : "Показать подробности") { state.showsDetails.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(!state.hasDetails(model.library))
            Button("Спросить закладки") { state.scope = .chat }.keyboardShortcut("k")
            if model.library.hasHidden {
                Button(model.library.isUnlocked ? "Спрятать скрытые папки" : "Открыть скрытые папки…") { if model.library.isUnlocked { model.vault.lock() } else { Task { await model.vault.unlock() } } }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }
            if !model.library.openFolders.isEmpty { Button("Закрыть папки с паролем") { model.library.closeFolders() }.keyboardShortcut("l", modifiers: [.command, .option]) }
            Divider()
        }
        CommandMenu("Закладка") {
            Button("Открыть сайт") { if let locked { inside.forEach { model.library.openLocked($0, in: locked) } } else { model.library.open(selected) } }.keyboardShortcut("o").disabled(isIdle)
            let isRead = !selected.isEmpty && selected.allSatisfy { $0.readAt != nil }
            Button(isRead ? "Отметить непрочитанной" : "Отметить прочитанной") { model.library.setRead(!isRead, selected.map(\.id)) }.keyboardShortcut("u").disabled(selected.isEmpty)
            Menu("Напомнить") { RemindChoices(ids: selected.map(\.id), state: state, library: model.library, reminders: model.reminders) }.disabled(selected.isEmpty)
            Button("Разобрать с ИИ") { model.organizer.add(state.selection) }.keyboardShortcut("i").disabled(selected.isEmpty)
            Button("Обновить снимок и копию") { if let locked { model.captures.add(inside, lockedIn: locked) } else { model.captures.refresh(state.selection) } }.keyboardShortcut("r").disabled(isIdle)
            Divider()
            Button("Удалить", action: delete).keyboardShortcut(.delete).disabled(isIdle)
            Divider()
            Button("Проверить все ссылки") { model.links.check(model.library.bookmarks.map(\.id)) }.disabled(model.library.bookmarks.isEmpty || model.links.remaining > 0)
            Button("Разбор тегов…") { state.sheet = .mergeTags }.disabled(model.library.tagCounts.isEmpty)
        }
    }
}

struct RootView: View {
    let model: AppModel
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @AppStorage("mascot.color") private var catColor: FolderColor?

    var body: some View {
        @Bindable var state = state
        @Bindable var library = library
        GeometryReader { window in
            // Подробностей в чате нет: ответу нужнее место. Зато там есть история. В папке с паролем их тоже нет.
            let inChat = state.scope == .chat, panels: [Panel] = [.sidebar] + (inChat ? state.showsHistory ? [.history] : [] : state.showsDetails && state.hasDetails(library) ? [.details] : [])
            let total = window.size.width, centre: CGFloat = inChat ? 480 : 360, widths = Panel.fit(panels, state.widths, total: total, centre: centre)
            HStack(spacing: 0) {
                SidebarView().frame(width: widths[.sidebar]).environment(\.sidebarWidth, widths[.sidebar] ?? Panel.normal)
                PanelGap(panel: .sidebar, widths: widths, total: total, centre: centre)
                if let width = widths[.history] {
                    pane(HistoryPane()).frame(width: width)
                    PanelGap(panel: .history, widths: widths, total: total, centre: centre)
                }
                pane(ContentPane().frame(maxWidth: .infinity, maxHeight: .infinity).overlay { welcome })
                if let width = widths[.details] {
                    PanelGap(panel: .details, isTrailing: true, widths: widths, total: total, centre: centre)
                    pane(InspectorPane()).frame(width: width)
                }
            }
            .padding(Space.s)
        }
        .background(Color.window)
        .foregroundStyle(Color.ink).font(.base).tint(.ink)
        .ignoresSafeArea()
        .background { WindowReader { state.window = $0 } }
        .frame(minWidth: 900, minHeight: 560)
        // В чате внизу поле ввода и кнопки согласия, поэтому там сообщение показывается сверху.
        .overlay(alignment: .bottom) { if state.scope != .chat { ToastView().padding(.bottom, model.organizer.lastError == nil ? Space.xl : 80) } }
        .dropDestination(for: DragItem.self) { items, _ in
            for case .link(let url) in items {
                if url.isFileURL { model.importFile(url) } else { library.add([url.absoluteString], folderID: state.folderID, tag: state.tag) }
            }
            return true
        }
        .sheet(item: $state.sheet) { sheet in
            Group {
                switch sheet {
                case .add(let text, let title): AddSheet(text: text, title: title, sent: text)
                case .folder(let folder, let isNew): FolderSheet(folder: folder, isNew: isNew)
                case .mergeTags: MergeSheet()
                case .renameTag(let tag): RenameTagSheet(tag: tag)
                case .remind(let ids): RemindSheet(ids: ids)
                case .lock(let folder): FolderSheet(folder: folder, isNew: false, wantsLock: true)
                }
            }
            .foregroundStyle(Color.ink).font(.base).tint(.ink)
        }
        .fileImporter(isPresented: $state.importing, allowedContentTypes: [.html, .commaSeparatedText, .json, .javaScript]) { if case .success(let url) = $0 { model.importFile(url) } }
        .fileExporter(isPresented: $state.exporting, document: HTMLFile(text: state.exporting ? BookmarkFile.export(folders: library.folders, bookmarks: library.bookmarks) : ""),
                      contentType: .html, defaultFilename: tr("Закладки")) { if case .success = $0 { library.show(tr("Закладки сохранены в файл")) } }
        .alert("Не получилось", isPresented: Binding { library.errorMessage != nil } set: { if !$0 { library.errorMessage = nil } }) {} message: { Text(library.errorMessage ?? "") }
        .modifier(ChromeQuestion()).modifier(FolderRemoval()).modifier(LockRemoval())
        .onChange(of: library.isUnlocked) { leaveHidden() }
        .onChange(of: library.folders) { leaveHidden() }
        .onChange(of: library.bookmarks.count) { leaveHidden() }
        .onChange(of: library.tagCounts) { leaveHidden() }
    }

    private func pane(_ content: some View) -> some View { content.background(Color.pane, in: .rect(cornerRadius: Radius.pane)).clipShape(.rect(cornerRadius: Radius.pane)) }

    /// Закрывает пустой список, пока кот на сцене. Щелчок здесь только отпускает кота.
    @ViewBuilder private var welcome: some View {
        if state.isWelcoming {
            ZStack {
                Color.pane.contentShape(.rect).onTapGesture {}
                Welcome(color: catColor) { withAnimation(.easeOut(duration: 0.25)) { state.isWelcoming = false } }
            }
            .accessibilityHidden(true).transition(.opacity)
        }
    }

    /// Скрытое закрылось или что-то удалили: открытая папка, тег, окно и выбранные закладки не должны остаться на экране.
    private func leaveHidden() {
        func exists(_ tag: String) -> Bool { library.tagCounts.keys.contains { TagTools.isInside($0, tag) } }
        if let id = state.folderID, library.folder(id) == nil { state.scope = .all }
        if let tag = state.tag, !exists(tag) { state.scope = .all }
        switch state.sheet {
        case .folder(let folder, let isNew): if !isNew && library.folder(folder.id) == nil || folder.parentID != nil && library.folder(folder.parentID) == nil { state.sheet = nil }
        case .renameTag(let tag): if !exists(tag) { state.sheet = nil }
        case .lock(let folder): if library.folder(folder.id) == nil { state.sheet = nil }
        case .remind(let ids): if !ids.contains(where: { library.bookmark($0) != nil }) { state.sheet = nil }
        default: break
        }
        let left = state.selection.filter { id in library.bookmark(id) != nil || state.folderID.flatMap { library.lockedItem(id, in: $0) } != nil }
        if left != state.selection { state.selection = left }
    }
}

/// Сообщает, в каком окне стоит вид.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    func makeNSView(context: Context) -> Reader { Reader(found) }
    func updateNSView(_ view: Reader, context: Context) {}
    final class Reader: NSView {
        private let found: (NSWindow?) -> Void
        init(_ found: @escaping (NSWindow?) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { found(window) }
    }
}

/// Из браузера или из Mewshelf разом исчезло много закладок. Без ответа человека ничего не удаляем.
private struct ChromeQuestion: ViewModifier {
    @Environment(ChromeSync.self) private var chrome
    func body(content: Content) -> some View {
        content
        .alert(chrome.question?.isInChrome == true ? tr("Из Chrome пропало много закладок") : tr("Из Mewshelf пропало много закладок"), isPresented: Binding { chrome.question != nil } set: { _ in }, presenting: chrome.question) { question in
            Button(question.isInChrome ? "Удалить и в Mewshelf" : "Удалить и в Chrome", role: .destructive) { chrome.resolve(delete: true) }
            Button(question.isInChrome ? "Вернуть в Chrome" : "Вернуть в Mewshelf", role: .cancel) { chrome.resolve(delete: false) }
        } message: { Text("Пропало закладок: \($0.keys.count). Синхронизация ждёт твоего решения.") }
    }
}

/// «Отмена» в диалогах своя: системную macOS не переводит на сербский.
private struct FolderRemoval: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    func body(content: Content) -> some View {
        content
        .confirmationDialog("Удалить папку «\(state.folderToDelete?.name ?? "")»?", isPresented: Binding { state.folderToDelete != nil } set: { if !$0 { state.folderToDelete = nil } }, presenting: state.folderToDelete) { folder in
            Button(folder.isLocked ? "Удалить вместе со ссылками" : "Удалить папку", role: .destructive) {
                if let id = state.folderID, library.subtree(folder.id).contains(id) { state.scope = .all }
                if !folder.isLocked { library.deleteFolder(folder.id) }
                else if library.destroy(folder.id) { library.show(tr("Папка «\(folder.name)» удалена вместе со ссылками")) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text($0.isLocked ? "Папка закрыта паролем, поэтому ссылки из неё удалятся навсегда. Отменить это или достать их из резервной копии Mewshelf нельзя." : $0.isSmart ? "Закладки, которые в ней видны, останутся на своих местах." : "Подпапки тоже удалятся. Закладки останутся в других своих папках или в разделе «Без папки».") }
    }
}

private struct LockRemoval: ViewModifier {
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    func body(content: Content) -> some View {
        content
        .confirmationDialog("Убрать пароль с папки «\(state.folderToUnlock?.name ?? "")»?", isPresented: Binding { state.folderToUnlock != nil } set: { if !$0 { state.folderToUnlock = nil } }, presenting: state.folderToUnlock) { folder in
            Button("Убрать пароль") { Task { await library.removeLock(folder.id) } }
            Button("Отмена", role: .cancel) {}
        } message: { _ in Text("Закладки снова станут обычными: появятся в списках и поиске, их увидят модели и браузер, если они подключены.") }
    }
}

struct ToastView: View {
    var edge = Edge.bottom
    @Environment(Library.self) private var library
    var body: some View {
        ZStack {
            if let toast = library.toast {
                HStack(spacing: Space.l) {
                    Text(toast.text).lineLimit(1)
                    if let undo = toast.undo {
                        Button("Отменить") { library.dismissToast(); undo() }.buttonStyle(.plain).fontWeight(.semibold)
                    }
                }
                .font(.base).foregroundStyle(Color.onInk)
                .padding(.horizontal, Space.l).frame(height: 40)
                .background(Color.ink, in: .capsule)
                .transition(.move(edge: edge).combined(with: .opacity)).id(toast.id)
            }
        }
        .animation(.snappy(duration: 0.25), value: library.toast?.id)
    }
}
