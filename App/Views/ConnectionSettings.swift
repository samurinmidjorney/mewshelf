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
    @State private var isInstalling = false
    @State private var isCopied = false

    var body: some View {
        @Bindable var chrome = chrome
        @Bindable var safari = safari
        @Bindable var x = x
        Form {
            SwiftUI.Section {
                Toggle("Держать закладки одинаковыми", isOn: $chrome.isOn)
                if chrome.isOn { LabeledContent("Состояние") { Text(chromeState) } }
                LabeledContent {
                    Button("Установить…", action: install)
                } label: {
                    Text("Расширение для Chrome")
                    if !isInstalling { Text("Сохраняет страницу одной кнопкой") }
                }
                if isInstalling {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Открой в Chrome адрес chrome://extensions и включи справа вверху режим разработчика.")
                        Text("2. Перетащи туда папку «Polka for Chrome» из окна Finder.")
                        Text("3. Закрепи кота на панели Chrome.")
                        Button(isCopied ? "Скопировано" : "Скопировать адрес") {
                            NSPasteboard.general.clearContents()
                            isCopied = NSPasteboard.general.setString("chrome://extensions", forType: .string)
                        }
                        .padding(.top, 4)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } header: { Text(verbatim: "Chrome") } footer: {
                Note(tr("Изменения идут в обе стороны: папки, названия, удаления. Нужно расширение Полки в Chrome. Скрытые папки в Chrome не попадают."))
            }
            SwiftUI.Section {
                Toggle("Забирать новые закладки", isOn: $safari.isOn)
                if safari.isOn { safariState }
            } header: { Text(verbatim: "Safari") } footer: {
                Note(tr("Полка проверяет Safari раз в пять минут и берёт закладки и список для чтения. Обратно в Safari ничего не пишет: Apple не даёт другим программам это делать."))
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
                VStack(alignment: .leading, spacing: 6) {
                    Note(tr("X отдаёт закладки только через платный API: около 1 доллара за тысячу. В кабинете создай приложение типа Native App и укажи адрес возврата:"))
                    Text(verbatim: XImport.callback).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    Note(tr("Бесплатный путь: выгрузи закладки любым расширением в CSV или JSON и открой файл через «Файл» → «Импортировать закладки»."))
                }
            }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }

    private func install() {
        guard let source = ChromeExtension.source, (try? ChromeExtension.install(from: source, to: ChromeExtension.folder)) != nil else { chrome.library.errorMessage = tr("Не удалось подготовить папку расширения"); return }
        isInstalling = true
        NSWorkspace.shared.activateFileViewerSelecting([ChromeExtension.folder])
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
                Text("Включи Polka в списке «Полный доступ к диску» и вернись сюда")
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
        let json = ["mcpServers": ["polka": ["command": program, "args": ["--mcp"]] as [String: Any]]]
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
                    row("Claude Code", "claude mcp add --scope user polka -- \(quoted) --mcp", tr("Команда для Терминала"))
                    row("Codex", "codex mcp add polka -- \(quoted) --mcp", tr("Команда для Терминала"))
                    row(tr("Другие программы"), config, tr("Блок для файла настроек MCP"))
                } header: { Text("Как подключить") } footer: { Note(tr("Если Полка закрыта, агент откроет её сам, без окна поверх остальных. После переноса Полки в другую папку подключи её заново.")) }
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
        .help(text)
    }
}
