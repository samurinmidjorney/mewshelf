import SwiftUI

struct SheetFrame<Content: View, Buttons: View>: View {
    let title: String
    var subtitle: String?
    /// Место под подпись остаётся, даже если её пока нечего показывать: окно не дёргается.
    var hasSubtitle = true
    var width: CGFloat = 420
    var note: String?
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            // Подпись поясняет заголовок, поэтому они стоят одной группой.
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(.system(size: 15, weight: .semibold))
                if let subtitle { Text(subtitle).foregroundStyle(Color.ink2).lineLimit(1).opacity(hasSubtitle ? 1 : 0) }
            }
            content
            HStack(spacing: Space.s) {
                if let note { Text(note).monospacedDigit().lineLimit(1).foregroundStyle(Color.ink2) }
                Spacer(minLength: 0)
                buttons
            }
        }
        .padding(Space.xl).frame(width: width).background(Color.sheet)
    }
}

struct CancelButton: View {
    @Environment(\.dismiss) private var dismiss
    var title = tr("Отмена")
    var body: some View { Button(title) { dismiss() }.buttonStyle(.pill).keyboardShortcut(.cancelAction) }
}

struct AddSheet: View {
    @State var text: String
    /// Название страницы, если её прислал браузер, и её адрес: к другому адресу это название не подходит.
    var title: String?
    var sent = ""
    @State private var folderID: String?
    @State private var selection: TextSelection?
    /// Из какого буфера взят адрес.
    @State private var board: Int?
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        let links = URLTools.extract(text)
        SheetFrame(title: tr("Новая закладка"), subtitle: title.flatMap(\.nonEmpty), hasSubtitle: text == sent, note: links.count > 1 ? tr("Найдено ссылок: \(links.count)") : links.first.map(isKnown) == true ? tr("Уже есть в Mewshelf") : nil) {
            VStack(spacing: Space.s) {
                TextField("Ссылка или несколько ссылок", text: $text, selection: $selection, axis: .vertical).lineLimit(3, reservesSpace: true).field().focused($focused).onSubmit(save)
                folderButton
            }
        } buttons: {
            CancelButton()
            Button("Сохранить", action: save).buttonStyle(.primaryPill).keyboardShortcut(.defaultAction).disabled(links.isEmpty)
        }
        .onAppear { folderID = library.folder(state.folderID).flatMap { $0.isPlain || library.isOpen($0.id) ? $0.id : nil }; focused = true }
        .task {
            guard text.isEmpty, let copied = await Clipboard.address(), text.isEmpty else { return }
            (text, board) = (copied, NSPasteboard.general.changeCount)
            // Адрес выделен: если нужен другой, его можно сразу набрать или вставить поверх.
            try? await Task.sleep(for: .milliseconds(120))
            if text == copied { selection = .init(range: text.startIndex..<text.endIndex) }
        }
    }

    private var folderButton: some View {
        let folder = library.folder(folderID)
        return SelectButton(title: folder.map { library.path($0.id) } ?? tr("Без папки"), label: tr("Папка"), items: {
            [PickItem(id: "", title: tr("Без папки"), icon: "inbox")] + library.openRows.map { PickItem(id: $0.id, title: library.path($0.id), folder: $0.folder) }
        }, selected: folderID ?? "") { folderID = $0.isEmpty ? nil : $0 } mark: {
            if let folder { FolderMark(folder, size: 16) } else { Icon("inbox", size: 16).foregroundStyle(Color.ink2) }
        }
    }

    private func isKnown(_ link: String) -> Bool {
        guard let folderID, let open = library.openFolders[folderID] else { return library.existing(link) != nil }
        return open.items.contains { URLTools.key($0.bookmark.url) == URLTools.key(link) }
    }

    private func save() {
        let links = URLTools.extract(text)
        guard !links.isEmpty else { return }
        library.add(links, title: text == sent ? title : nil, folderID: folderID, tag: state.tag)
        if let board { Clipboard.used = board }
        dismiss()
    }
}

struct RenameTagSheet: View {
    let tag: String
    @State private var name = ""
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        let clean = TagTools.clean(name)
        SheetFrame(title: tr("Переименовать тег"), width: 360) {
            let isTaken = clean.map { $0 != tag && library.tagCounts[$0] != nil } ?? false
            VStack(alignment: .leading, spacing: Space.s) {
                TextField("Название", text: $name).field().focused($focused).onSubmit(save)
                Text(isTaken ? "Такой тег уже есть, они объединятся" : "Косая черта вкладывает тег в другой: дизайн/иконки")
                    .font(.small).foregroundStyle(isTaken ? Color.ink : .ink2).lineLimit(2, reservesSpace: true).padding(.horizontal, Space.s)
            }
        } buttons: {
            CancelButton()
            Button("Переименовать", action: save).buttonStyle(.primaryPill).keyboardShortcut(.defaultAction).disabled(clean == nil || clean == tag)
        }
        .onAppear { name = tag; focused = true }
    }

    private func save() {
        guard let clean = TagTools.clean(name), clean != tag else { return }
        library.replaceTags([TagMerge(keep: clean, merge: [tag], reason: "")], message: tr("Тег переименован в «\(clean)»"))
        state.follow(tag, to: clean)
        dismiss()
    }
}

/// Разбор уже поставленных тегов: дубли находим сами, синонимы ищет модель.
struct MergeSheet: View {
    @Environment(Library.self) private var library
    @Environment(Organizer.self) private var organizer
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @State private var merges: [TagMerge] = []
    @State private var chosen: Set<String> = []
    @State private var working = false
    /// Модель уже искала: второй раз она ответит то же самое.
    @State private var asked = false
    @State private var problem: String?

    var body: some View {
        SheetFrame(title: tr("Разбор тегов"), subtitle: tr("Похожие теги станут одним. Закладки останутся на месте."), width: 480, note: merges.isEmpty ? nil : tr("Отмечено: \(chosen.count) из \(merges.count)")) {
            // Высота постоянная: пока модель ищет и когда нашла, окно остаётся на месте.
            ZStack { if merges.isEmpty { nothing } else { list } }
                .frame(maxWidth: .infinity).frame(height: 232)
                .background(Color.hover, in: .rect(cornerRadius: Radius.card)).clipShape(.rect(cornerRadius: Radius.card))
        } buttons: {
            CancelButton(title: tr("Закрыть"))
            Button("Объединить") {
                let picked = merges.filter { chosen.contains($0.id) }
                library.replaceTags(picked, message: tr("Теги объединены"))
                for merge in picked { for old in merge.merge { state.follow(old, to: merge.keep) } }
                dismiss()
            }
            .buttonStyle(.primaryPill).keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
        }
        .onAppear {
            merges = TagTools.obviousDuplicates(library.tagCounts)
            chosen = Set(merges.map(\.id))
        }
    }

    /// Похожих нет: что это значит и что можно сделать, собрано в одном месте. Значок, текст и кнопка не сдвигаются, пока модель ищет.
    private var nothing: some View {
        VStack(spacing: Space.s) {
            VStack(spacing: Space.s) {
                ZStack { if working { ProgressView().controlSize(.small) } else { Icon("tags", size: 32).foregroundStyle(Color.ink2) } }.frame(height: 32).padding(.bottom, Space.s)
                Text(working ? tr("Ищу синонимы…") : asked ? tr("Синонимов тоже нет") : tr("Похожих тегов нет")).font(.strong)
                Text(problem ?? (asked && !working ? tr("Все теги о разном, объединять нечего") : tr("Модель может найти синонимы: «ui» и «интерфейс»")))
                    .foregroundStyle(Color.ink2).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
            }
            find.opacity(working || asked ? 0 : 1).disabled(working || asked)
        }
        .padding(.horizontal, Space.xl)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: Space.s) {
                ForEach(merges) { row($0) }
                ZStack {
                    if working { HStack(spacing: Space.s) { ProgressView().controlSize(.small); Text("Ищу синонимы…") } }
                    else if let problem { Text(problem).lineLimit(2).multilineTextAlignment(.center) }
                    else if asked { Text(merges.contains { !chosen.contains($0.id) } ? "Отметь варианты модели, которые подходят" : "Больше похожих тегов нет") }
                    else { find }
                }
                .foregroundStyle(Color.ink2).frame(maxWidth: .infinity, minHeight: 40)
            }
            .padding(Radius.cardPadding)
        }
    }

    @ViewBuilder private var find: some View {
        if organizer.settings.isReady { Button { Task { await ask() } } label: { HStack(spacing: Space.xs) { Icon("sparkles", size: 16); Text("Найти синонимы") } }.buttonStyle(.pill) }
        else { Button("Выбрать модель…") { state.settingsTab = .model; openSettings() }.buttonStyle(.pill) }
    }

    private func row(_ merge: TagMerge) -> some View {
        Toggle(isOn: Binding { chosen.contains(merge.id) } set: { if $0 { chosen.insert(merge.id) } else { chosen.remove(merge.id) } }) {
            VStack(alignment: .leading, spacing: Space.xs) {
                FlowLayout(spacing: Space.xs) {
                    ForEach(merge.merge, id: \.self) { Chip(text: "\($0) \(library.tagCounts[$0] ?? 0)") }
                    Icon("arrow-right", size: 16).foregroundStyle(Color.ink2).frame(height: 24)
                    Text(merge.keep).font(.strong).frame(height: 24)
                }
                if !merge.reason.isEmpty { Text(merge.reason).font(.small).foregroundStyle(Color.ink2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, Space.xs)
        }
        .toggleStyle(.checkbox).padding(Space.s).background(Color.hover, in: .rect(cornerRadius: Radius.control))
    }

    private func ask() async {
        (working, problem) = (true, nil)
        defer { working = false }
        do {
            // Группы, найденные по написанию, важнее: модель не должна предлагать для них другое.
            let used = Set(merges.flatMap { $0.merge + [$0.keep] })
            // Модель иногда путает синонимы с близкими темами, поэтому её варианты отмечает человек.
            merges += try await organizer.findMerges().filter { m in !used.contains(m.keep) && !m.merge.contains(where: used.contains) }
            asked = true
        } catch { problem = error.localizedDescription }
    }
}

struct SettingsView: View {
    let model: AppModel
    @AppStorage("theme") private var theme = "system"
    @Environment(AISettings.self) private var settings
    @Environment(Library.self) private var library
    @State private var models: [AIModel] = []
    @State private var program: CommandLineTool.State?
    @State private var pickingModel = false
    @State private var key = ""
    @State private var note: String?
    @State private var loading = false
    @Environment(LinkChecker.self) private var links
    @Environment(Reminders.self) private var reminders
    @AppStorage("copies") private var copies = true
    @AppStorage("links.monthly") private var monthly = true
    @State private var backups: [Store.Backup] = []
    @State private var chosen: Store.Backup?
    @State private var size = ""
    @Environment(Dictation.self) private var dictation
    @State private var language = AppLanguage.chosen

    var body: some View {
        @Bindable var state = model.state
        TabView(selection: $state.settingsTab) {
            Tab("Общие", systemImage: "gearshape", value: .general) { general }
            Tab("Модель", systemImage: "sparkles", value: .model) { ai }
            Tab("Браузеры", systemImage: "globe", value: .browsers) { BrowserSettings(chrome: model.chrome, safari: model.safari, x: model.x) }
            Tab("Агенты", systemImage: "point.3.connected.trianglepath.dotted", value: .agents) { AgentSettings(agents: model.agents) }
            Tab("Данные", systemImage: "internaldrive", value: .data) { data }
        }
        .frame(width: 560)
        .confirmationDialog("Вернуть закладки к этой копии?", isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } }, presenting: chosen) { backup in
            Button("Восстановить") { library.restore(backup); backups = library.store.listBackups() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("В копии от \($0.date.formatted(date: .long, time: .shortened)) закладок: \($0.count). То, что есть сейчас, тоже сохранится отдельной копией.") }
    }

    private var general: some View {
        Form {
            Picker("Язык", selection: $language) {
                Text("Как в системе").tag("")
                ForEach(AppLanguage.all, id: \.0) { Text(verbatim: $0.1).tag($0.0) }
            }
            .onChange(of: language) { AppLanguage.chosen = language }
            if language != AppLanguage.launched { LabeledContent("Язык сменится после перезапуска") { Button("Перезапустить") { model.relaunch() } } }
            Picker("Тема", selection: $theme) { Text("Как в системе").tag("system"); Text("Светлая").tag("light"); Text("Тёмная").tag("dark") }
            SwiftUI.Section {
                Toggle("Сохранять копию каждой страницы", isOn: $copies)
                Toggle("Раз в месяц проверять, открываются ли ссылки", isOn: $monthly)
            } footer: {
                Text("Копия в PDF останется, даже если сайт исчезнет. Обычно это 1–5 МБ на закладку.").font(.small).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            SwiftUI.Section {
                Toggle("Раз в неделю напоминать о забытых закладках", isOn: Bindable(reminders).weekly)
            } footer: {
                Text("По воскресеньям придёт уведомление. Сами закладки, которые не открывались больше полугода, ждут в разделе «Забытые».").font(.small).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            SwiftUI.Section {
                LabeledContent("Автор") { Text(verbatim: About.author) }
                LabeledContent {
                    Button("Написать письмо", action: write)
                } label: {
                    Text("Отзывы и пожелания")
                    Text(verbatim: About.email).textSelection(.enabled)
                }
            } header: { Text(verbatim: "Mewshelf \(About.version)") }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }

    private func write() { if let letter = About.letter() { NSWorkspace.shared.open(letter) } }

    private var data: some View {
        Form {
            SwiftUI.Section {
                LabeledContent("Закладки, снимки и копии страниц") {
                    HStack { Text(size); Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.store.directory]) } }
                }
                LabeledContent("Проверка ссылок") {
                    Button(links.remaining > 0 ? "Осталось: \(links.remaining)" : "Проверить все") { links.check(library.bookmarks.map(\.id)) }.disabled(links.remaining > 0)
                }
                LabeledContent {
                    HStack {
                        if case .downloading(let part) = dictation.stage {
                            Bar(part: part).frame(width: 96)
                            Button("Отмена") { dictation.stopDownload() }
                        } else if dictation.weight > 0 {
                            Button("Скачать, \(max(1, dictation.weight / 1_000_000)) МБ") { dictation.download() }
                        } else {
                            Text(Int64(dictation.size), format: .byteCount(style: .file))
                            Button("Удалить") { do { try dictation.removeModels() } catch { library.show(error.localizedDescription) } }.disabled(dictation.stage != .idle)
                        }
                    }
                } label: {
                    Text("Модель для диктовки")
                    Text(dictation.problem ?? tr("Голос не покидает этот Mac"))
                }
                if TidyImport.isAvailable { LabeledContent("Закладки из Tidy") { Button("Перенести") { model.importTidy() } } }
            }
            SwiftUI.Section {
                if backups.isEmpty { Text("Первая копия появится, когда ты добавишь закладки").foregroundStyle(.secondary) }
                ForEach(backups.prefix(7)) { backup in
                    LabeledContent {
                        HStack { Text("Закладок: \(backup.count)"); Button("Восстановить…") { chosen = backup } }
                    } label: { Text(backup.date, format: .dateTime.day().month(.wide).hour().minute()) }
                }
            } header: { Text("Резервные копии") } footer: {
                Text("Mewshelf сам делает копию раз в день и хранит последние 14.").font(.small).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .task {
            backups = library.store.listBackups()
            size = await Self.folderSize(library.store.directory)
        }
    }

    @concurrent nonisolated private static func folderSize(_ url: URL) async -> String {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])?.allObjects as? [URL] ?? []
        return files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }.formatted(.byteCount(style: .file))
    }

    private var ai: some View {
        @Bindable var settings = settings
        return Form {
            SwiftUI.Section {
                Picker("Где работает модель", selection: $settings.preset) {
                    SwiftUI.Section("На этом Mac") { choices(.local) }
                    SwiftUI.Section("По подписке, через CLI") { choices(.cli) }
                    SwiftUI.Section("По ключу API") { choices(.api) }
                }
                switch settings.preset.kind {
                case .local: EmptyView()
                case .cli: programRow
                case .api:
                    if settings.preset == .custom { TextField("Адрес API", text: $settings.customURL, prompt: Text(verbatim: "https://example.com/v1")) }
                    HStack {
                        SecureField("Ключ API", text: $key, prompt: Text(settings.hasKey ? "Сохранён в Связке ключей" : "Вставь ключ")).onSubmit(saveKey)
                        if !key.isEmpty { Button("Сохранить", action: saveKey).disabled(loading) }
                        else if settings.hasKey { Button("Удалить", action: removeKey) }
                        else if let url = settings.preset.helpURL { Link("Где взять ключ", destination: url) }
                    }
                }
                if program == nil || program?.isReady == true { modelRow }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let note { Text(note).foregroundStyle(.red) }
                    privacy
                    if settings.preset == .openCode { Text("Бесплатные модели OpenCode отвечают только самой программе OpenCode, здесь нужны платные.") }
                    if settings.preset == .custom { Text("Подойдёт любой сервис с API в формате OpenAI: Mistral, Groq, xAI и другие.") }
                }
                .font(.small).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            SwiftUI.Section {
                Toggle("Разбирать новые закладки автоматически", isOn: $settings.automatic)
                Toggle("Разрешить модели придумывать новые теги", isOn: $settings.allowNewTags)
                TextField("Свои правила", text: $settings.rules, prompt: Text("Например: всё про работу помечай тегом «работа»"), axis: .vertical).lineLimit(2...5)
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .task(id: settings.preset) { key = ""; models = []; note = nil; program = nil; await load() }
    }

    private func choices(_ kind: AIPreset.Kind) -> some View {
        ForEach(AIPreset.allCases.filter { $0.kind == kind }) { Text($0.name).tag($0) }
    }

    @ViewBuilder private var privacy: some View {
        switch settings.preset.kind {
        case .local: Text("Закладки не покидают этот Mac.")
        case .cli: Text("Mewshelf запускает \(settings.preset.name) и тратит лимиты твоей подписки. Адрес, название и начало текста страницы уходят в \(settings.preset.company).")
        case .api: Text("Адрес, название и начало текста страницы будут уходить в этот сервис.")
        }
    }

    private var programRow: some View {
        LabeledContent(settings.preset.name) {
            HStack {
                switch program {
                case nil: ProgressView().controlSize(.small)
                case .ready(let version): Text("Готов, версия \(version)")
                case .signedOut:
                    Text("Нужен вход. Выполни в Терминале: \(settings.preset.loginCommand)").textSelection(.enabled)
                    Button("Проверить") { Task { await load() } }
                case .missing:
                    Text("Не найден на этом Mac")
                    if let url = settings.preset.helpURL { Link("Как установить", destination: url) }
                    Button("Проверить") { Task { await load() } }
                }
            }
        }
    }

    /// Пустой выбор у программ с подпиской означает их собственную модель по умолчанию.
    private var emptyModel: Text { settings.preset.kind == .cli ? Text("По умолчанию") : Text("Не выбрана") }

    private var modelRow: some View {
        @Bindable var settings = settings
        let known = models.contains { $0.id == settings.model } || settings.model.isEmpty ? models : [AIModel(id: settings.model, name: settings.model)] + models
        return LabeledContent("Модель") {
            HStack {
                if models.count > 25 {
                    Button { pickingModel = true } label: { known.first { $0.id == settings.model }.map { Text($0.name) } ?? Text("Выбрать…") }
                        .popover(isPresented: $pickingModel, arrowEdge: .bottom) { ModelList(models: known, selected: settings.model) { settings.model = $0; pickingModel = false } }
                } else {
                    Picker("Модель", selection: $settings.model) {
                        emptyModel.tag("")
                        ForEach(known) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                }
                if loading { ProgressView().controlSize(.small) } else { Button("Обновить") { Task { await load() } } }
            }
        }
    }

    /// Ключ сначала проверяем, и только рабочий сохраняем.
    private func saveKey() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines), preset = settings.preset
        guard !value.isEmpty, !loading else { return }
        Task {
            loading = true
            do {
                try await AIClient(settings: settings).verify(value)
                guard preset == settings.preset else { loading = false; return }
                try settings.setKey(value)
                key = ""
            } catch { note = error.localizedDescription; loading = false; return }
            await load()
        }
    }

    private func removeKey() {
        do { try settings.setKey(""); models = []; note = nil } catch { note = error.localizedDescription }
    }

    private func load() async {
        let preset = settings.preset
        guard preset.kind == .cli || (settings.baseURL != nil && (settings.hasKey || !preset.needsKey)) else { note = nil; loading = false; return }
        loading = true
        note = nil
        if preset.kind == .cli {
            program = nil
            let state = await CommandLineTool.state(of: preset)
            guard preset == settings.preset else { return }
            program = state
            guard state.isReady else { loading = false; return }
        }
        do {
            let found = try await AIClient(settings: settings).models()
            guard preset == settings.preset else { return }
            models = found
            note = found.isEmpty ? tr("В этом сервисе нет моделей") : nil
        } catch {
            guard preset == settings.preset, !(error is CancellationError) else { return }
            note = error.localizedDescription
        }
        loading = false
    }
}

/// У OpenRouter сотни моделей: в обычном меню их не найти.
private struct ModelList: View {
    let models: [AIModel], selected: String
    let choose: (String) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        let found = query.isEmpty ? models : models.filter { $0.name.localizedStandardContains(query) || $0.id.localizedStandardContains(query) }
        VStack(spacing: Space.s) {
            TextField("Поиск", text: $query).field().focused($focused)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(found) { model in
                        Button { choose(model.id) } label: {
                            Text(model.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.s).frame(height: 32)
                                .background(model.id == selected ? Color.selected : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
                        }
                        .buttonStyle(.plain).tip(model.id)
                    }
                    if found.isEmpty { Text("Ничего не нашлось").foregroundStyle(Color.ink2).padding(Space.s) }
                }
            }
        }
        .multilineTextAlignment(.leading).padding(Space.s).frame(width: 340, height: 360)
        .onAppear { focused = true }
    }
}
