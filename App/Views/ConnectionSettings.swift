import SafariServices
import SwiftUI

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
}

struct BrowserSettings: View {
    let chrome: ChromeSync
    let safari: SafariSync
    let x: XImport
    private enum Place { case chrome, safari }
    @State private var steps: Place?
    @State private var isCopied = false

    var body: some View {
        @Bindable var chrome = chrome
        @Bindable var safari = safari
        @Bindable var x = x
        Form {
            SwiftUI.Section {
                LabeledContent {
                    Button("Установить…", action: install)
                } label: {
                    Text(verbatim: "Chrome, Edge, Brave, Arc, Opera, Vivaldi")
                    if ChromeExtension.storePage != nil { Text("Из магазина Chrome, одной кнопкой") } else if steps != .chrome { Text("Одна папка подходит всем этим браузерам") }
                }
                .contextMenu { if ChromeExtension.storePage != nil { Button("Установить из папки…", action: installFolder) } }
                if steps == .chrome {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("1. Открой в браузере адрес chrome://extensions и включи режим разработчика.")
                        Text("2. Перетащи туда папку «Mewshelf for Chrome» из окна Finder.")
                        Text("3. Закрепи кота на панели браузера.")
                        copyButton("chrome://extensions", tr("Скопировать адрес"))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent {
                    Button("Включить…", action: openSafari)
                } label: {
                    Text(verbatim: "Safari")
                    if steps != .safari { Text("Расширение уже внутри Mewshelf") }
                }
                if steps == .safari {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("1. В настройках Safari открой «Дополнения» и включи функции для веб-разработчиков.")
                        Text("2. На вкладке «Разработчик» разреши неподписанные расширения.")
                        Text("3. На вкладке «Расширения» включи Mewshelf.")
                        Text("Второй шаг придётся повторять после каждого перезапуска Safari: без платной подписи Apple иначе нельзя. Если это неудобно, возьми кнопку ниже.").foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent {
                    Button("Открыть…") { NSWorkspace.shared.open(SaveButton.page) }
                } label: {
                    Text("Кнопка для любого браузера")
                    Text("Ничего не нужно устанавливать, подойдёт и для Firefox")
                }
                .contextMenu { Button("Скопировать адрес") { copy(SaveButton.page.absoluteString) } }
            } header: { Text("Сохранять страницу одной кнопкой") }
            SwiftUI.Section {
                Toggle("Держать закладки одинаковыми", isOn: $chrome.isOn)
                if chrome.isOn { LabeledContent("Состояние") { Text(chromeState) } }
            } header: { Text(verbatim: "Chrome") } footer: {
                Note(tr("Изменения идут в обе стороны: папки, названия, удаления. Нужно расширение Mewshelf в Chrome. Скрытые папки в Chrome не попадают."))
            }
            SwiftUI.Section {
                Toggle("Забирать новые закладки", isOn: $safari.isOn)
                if safari.isOn { safariState }
            } header: { Text(verbatim: "Safari") } footer: {
                Note(tr("Mewshelf проверяет Safari раз в пять минут и берёт закладки и список для чтения. Обратно в Safari ничего не пишет: Apple не даёт другим программам это делать."))
            }
            SwiftUI.Section {
                TextField("Client ID", text: $x.clientID, prompt: Text("Из кабинета разработчика X")).disabled(x.isConnected)
                HStack {
                    if x.isConnected {
                        Button(x.isWorking ? "Читаю…" : "Забрать закладки") { Task { await x.load() } }.disabled(x.isWorking)
                        Button("Отключить") { x.disconnect() }.disabled(x.isWorking)
                    } else {
                        Button("Войти в X…") { x.connect() }.disabled(x.clientID.trimmingCharacters(in: .whitespaces).isEmpty)
                        Link("Создать ключ", destination: URL(string: "https://console.x.com")!)
                    }
                    Spacer()
                    if let note = x.note { Text(note).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled) }
                }
            } header: { Text(verbatim: "X") } footer: {
                VStack(alignment: .leading, spacing: Space.s) {
                    Note(tr("X отдаёт закладки только через платный API: около 1 доллара за тысячу. В кабинете создай приложение типа Native App и укажи адрес возврата:"))
                    Text(verbatim: XImport.callback).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    Note(tr("Бесплатный путь: выгрузи закладки любым расширением в CSV или JSON и открой файл через «Файл» → «Импортировать закладки»."))
                }
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }

    private func install() {
        guard let page = ChromeExtension.storePage else { return installFolder() }
        // Safari и Firefox расширения оттуда не ставят. Поэтому открываем магазин в браузере, который это умеет.
        let known = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "company.thebrowser.dia", "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "ru.yandex.desktop.yandex-browser"]
        // У браузеров на основе Chromium в описании программы есть SCMRevision, у Safari и Firefox её нет.
        let usual = NSWorkspace.shared.urlForApplication(toOpen: page).flatMap { app in
            Bundle(url: app).map { $0.object(forInfoDictionaryKey: "SCMRevision") != nil || known.contains($0.bundleIdentifier ?? "") } == true ? app : nil
        }
        guard let browser = usual ?? known.lazy.compactMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:)).first else { NSWorkspace.shared.open(page); return }
        NSWorkspace.shared.open([page], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
    }

    private func installFolder() {
        guard let source = ChromeExtension.source, (try? ChromeExtension.install(from: source, to: ChromeExtension.folder)) != nil else { chrome.library.errorMessage = tr("Не удалось подготовить папку расширения"); return }
        steps = .chrome
        NSWorkspace.shared.activateFileViewerSelecting([ChromeExtension.folder])
    }

    private func openSafari() {
        steps = .safari
        // Пока неподписанные расширения не разрешены, Safari Mewshelf не видит. Тогда просто открываем его.
        SFSafariApplication.showPreferencesForExtension(withIdentifier: "com.mewshelf.app.safari") { error in
            guard error != nil else { return }
            Task { @MainActor in
                if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") { NSWorkspace.shared.openApplication(at: safari, configuration: .init()) }
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        isCopied = NSPasteboard.general.setString(text, forType: .string)
    }

    private func copyButton(_ text: String, _ title: String) -> some View {
        Button(isCopied ? tr("Скопировано") : title) { copy(text) }.padding(.top, 4)
    }

    private var chromeState: String {
        if chrome.isPortBusy { return tr("Порт занят другой программой") }
        if let date = chrome.lastSync { return tr("Обновлено \(date.formatted(date: .omitted, time: .shortened))") }
        return chrome.lastContact == nil ? tr("Жду расширение") : tr("Расширение на связи")
    }

    @ViewBuilder private var safariState: some View {
        switch safari.access {
        case .closed:
            LabeledContent {
                Button("Открыть настройки macOS…") { SafariSync.openPrivacySettings() }
            } label: {
                Text("Нет доступа к файлу Safari")
                Text("Включи Mewshelf в списке «Полный доступ к диску» и вернись сюда")
            }
        case .missing: LabeledContent("Состояние") { Text("В Safari пока нет закладок") }
        default: LabeledContent("Состояние") { Text(safari.lastSync.map { tr("Обновлено \($0.formatted(date: .omitted, time: .shortened))") } ?? tr("Проверяю…")) }
        }
    }
}

struct AgentSettings: View {
    let agents: AgentServer
    @State private var copied = ""

    private var program: String { Bundle.main.executablePath ?? "" }
    private var quoted: String { "'" + program.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private var config: String {
        let json = ["mcpServers": ["mewshelf": ["command": program, "args": ["--mcp"]] as [String: Any]]]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys])) ?? Data(), as: UTF8.self)
    }

    var body: some View {
        @Bindable var agents = agents
        Form {
            SwiftUI.Section {
                Picker("Доступ к закладкам", selection: $agents.access) { ForEach(AgentServer.Access.allCases) { Text($0.name).tag($0) } }
                if let call = agents.lastCall { LabeledContent("Последнее обращение") { Text(verbatim: "\(call.client), \(call.date.formatted(date: .omitted, time: .shortened))") } }
            } footer: {
                Note(tr("Claude, Codex и другие программы с MCP смогут искать в твоих закладках. Найденное они отправят своей модели. Скрытые папки агентам не видны, удалять закладки они не могут."))
            }
            if agents.access != .off {
                SwiftUI.Section {
                    row("Claude Code", "claude mcp add --scope user mewshelf -- \(quoted) --mcp", tr("Команда для Терминала"))
                    row("Codex", "codex mcp add mewshelf -- \(quoted) --mcp", tr("Команда для Терминала"))
                    row(tr("Другие программы"), config, tr("Блок для файла настроек MCP"))
                } header: { Text("Как подключить") } footer: { Note(tr("Если Mewshelf закрыт, агент откроет его сам, без окна поверх остальных. После переноса Mewshelf в другую папку подключи его заново.")) }
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ name: String, _ text: String, _ details: String) -> some View {
        LabeledContent {
            Button(copied == name ? "Скопировано" : "Скопировать") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = name
            }
        } label: { Text(name); Text(details) }
        .tip(text)
    }
}
