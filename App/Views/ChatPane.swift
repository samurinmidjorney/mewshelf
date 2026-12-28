import SwiftUI

/// Вопросы к своим закладкам и просьбы. Ответ всегда идёт вместе со страницами, на которых он держится, а просьба ждёт согласия.
struct ChatPane: View {
    @Environment(Assistant.self) private var assistant
    @Environment(Library.self) private var library
    @Environment(Organizer.self) private var organizer
    @Environment(AppState.self) private var state
    @Environment(Dictation.self) private var dictation
    @Environment(\.openSettings) private var openSettings
    @State private var text = ""
    @State private var isPicking = false
    @State private var position = ScrollPosition(edge: .bottom)
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                if !state.showsHistory {
                    HStack(spacing: 0) {
                        IconButton("layout-sidebar-left-expand", tr("Показать историю")) { state.showsHistory = true }
                        IconButton("edit", tr("Новый разговор")) { assistant.start() }
                    }
                    .padding(.leading, -Space.s)
                }
                Text(assistant.name ?? tr("Спросить закладки")).font(.title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 32).padding(.horizontal, Space.xl).padding(.top, Space.l).padding(.bottom, Space.s)
            talk
            input
        }
        .overlay(alignment: .top) { ToastView(edge: .top).padding(.top, 64) }
        .onAppear { focused = true }
        .onChange(of: assistant.current) { focused = true; dictation.cancel() }
        .onDisappear { dictation.cancel() }
    }

    private var examples: [String] {
        let tag = assistant.tags.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        return [tag.map { tr("Что у меня есть про \(TagTools.name($0))?") }, tr("Что сохранено за последнюю неделю?"), tr("Разложи закладки по папкам")].compactMap { $0 }
    }

    // MARK: Начало разговора

    /// Пока спросить нечего, чат сам начинает разговор и предлагает, что сделать.
    @ViewBuilder private var empty: some View {
        if library.bookmarks.isEmpty {
            ChatBubble(text: tr("Привет! Закладок пока нет. Добавь или импортируй их, и можно будет задавать вопросы."))
            ChatQuestion(title: tr("С чего начнём?"), choices: [ChatChoice(title: tr("Добавить закладку…")) { state.sheet = .add("") }, ChatChoice(title: tr("Импортировать закладки…")) { state.importing = true }])
        } else {
            ChatBubble(text: tr("Привет! Спрашивай о том, что сохранено: покажу, откуда ответ. Ещё могу создать папки, разложить закладки и поменять теги."))
            if organizer.settings.isReady {
                // Папка, из которой пришли, или та, что уже выбрана: можно спрашивать только по ней.
                if let folder = assistant.folder ?? state.chatFolder.flatMap(library.folder), !library.isSecret(folder: folder.id) {
                    Segments(titles: [(false, tr("Вся библиотека")), (true, folder.name)], value: Binding { assistant.folder != nil } set: { assistant.setFolder($0 ? folder.id : nil) }).padding(.vertical, Space.s)
                }
                ChatQuestion(title: tr("С чего начнём?"), choices: examples.map { q in ChatChoice(title: q) { assistant.ask(q) } } + [other])
            } else {
                ChatQuestion(title: tr("Сначала выбери модель"), choices: [ChatChoice(title: tr("Выбрать модель…")) { state.settingsTab = .model; openSettings() }])
            }
        }
    }

    private var other: ChatChoice { ChatChoice(title: tr("Другое"), isOther: true) { focused = true } }

    // MARK: Разговор

    /// Новое всегда внизу, у строки ввода: и первое приветствие, и ответы.
    private var talk: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if assistant.messages.isEmpty { VStack(alignment: .leading, spacing: Space.s) { empty } } else {
                    let messages = assistant.messages
                    ForEach(messages.indices, id: \.self) { i in message(messages[i], after: i > 0 ? messages[i - 1] : nil).id(messages[i].id) }
                }
            }
            .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
            .padding(.horizontal, Space.xl).padding(.vertical, Space.s)
        }
        // У каждого разговора своя прокрутка: он открывается с последнего ответа, а не с места, где остановился прошлый.
        .defaultScrollAnchor(.bottom).scrollPosition($position).id(assistant.messages.isEmpty ? "" : assistant.current ?? "")
        // Новый вопрос виден сразу, даже если до этого листали старое.
        .onChange(of: assistant.messages.last?.id) { position.scrollTo(edge: .bottom) }
    }

    private func message(_ message: Assistant.Message, after previous: Assistant.Message?) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            // Время пишем в начале разговора и после перерыва.
            if message.asked.timeIntervalSince(previous?.asked ?? .distantPast) > 3600 {
                Text(verbatim: Self.moment(message.asked)).font(.small).foregroundStyle(Color.ink2).frame(maxWidth: .infinity).padding(.bottom, Space.s)
            }
            ChatWidth { Text(message.question).chatWords().padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(maxWidth: .infinity, alignment: .leading).background(Color.selected, in: .rect(cornerRadius: Radius.card)) }
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 80).padding(.bottom, Space.s)
            if let answer = message.answer {
                if let proposal = message.proposal { ProposalCard(message: message, title: answer, proposal: proposal) { focused = true } } else { ChatBubble(text: answer, copied: answer) }
                if !message.finds.isEmpty { FindsView(finds: message.finds) }
                proof(message)
            } else if let error = message.error {
                HStack(spacing: Space.s) {
                    Icon("alert-circle", size: 16)
                    Text(error).fixedSize(horizontal: false, vertical: true)
                    if !organizer.settings.isReady { Button("Настройки") { state.settingsTab = .model; openSettings() }.buttonStyle(.pill) }
                    if message.id == assistant.messages.last?.id, organizer.settings.isReady { Button("Повторить") { assistant.retry() }.buttonStyle(.pill) }
                }
                .foregroundStyle(Color.ink2).padding(.leading, Space.l).padding(.trailing, Space.s).padding(.vertical, Space.s).chatCard().chatSide()
            } else {
                Waiting(since: message.asked)
            }
        }
    }

    /// Откуда ответ: закладки и адреса, которые чат сейчас открывал.
    @ViewBuilder private func proof(_ message: Assistant.Message) -> some View {
        let sources = message.sources.compactMap(library.bookmark)
        if !sources.isEmpty || !message.visited.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sources) { SourceRow(bookmark: $0) }
                if !message.visited.isEmpty {
                    HStack(spacing: Space.s) { Icon("world", size: 16); Text("Проверено сейчас: \(message.visited.map(Self.short).joined(separator: ", "))").lineLimit(2) }
                        .font(.small).foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(minHeight: 32)
                }
            }
            .padding(Space.s).frame(maxWidth: .infinity, alignment: .leading).chatCard().chatSide()
        }
    }

    /// «Сегодня в 22:46».
    private static func moment(_ date: Date) -> String {
        let format = DateFormatter()
        (format.dateStyle, format.timeStyle, format.doesRelativeDateFormatting) = (.long, .short, true)
        let text = format.string(from: date)
        return text.prefix(1).localizedUppercase + text.dropFirst()
    }

    private static func short(_ address: String) -> String {
        let path = URL(string: address)?.path() ?? "/"
        return URLTools.host(address) + (path == "/" ? "" : path)
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            place
            TextField(dictation.stage == .listening ? tr("Говори…") : tr("Вопрос или просьба"), text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(1...6).focused($focused)
                .onSubmit(send).padding(.vertical, Space.s)
                // «@» открывает список папок, как в других чатах.
                .onChange(of: text) { old, new in
                    // Человек начал печатать сам: диктовка больше не спорит с ним за поле.
                    if dictation.isOn { if new != dictation.written { dictation.cancel() }; return }
                    if new.count == old.count + 1, new.hasSuffix("@"), old.last?.isWhitespace != false { isPicking = true }
                }
                .onKeyPress(.escape) {
                    guard dictation.isOn else { return .ignored }
                    dictation.cancel(restoring: true)
                    return .handled
                }
            DictationButton(text: $text) { focused = true }
            if assistant.isWorking { IconButton("player-stop", tr("Остановить")) { if let question = assistant.stop(), text.isEmpty { text = question } } } else {
                Button(action: send) { Icon("arrow-up", size: 16).foregroundStyle(isBlank ? Color.ink2 : .onInk).frame(width: 32, height: 32).background(isBlank ? Color.selected : .ink, in: .rect(cornerRadius: Radius.control)) }
                    .buttonStyle(SteadyButtonStyle()).disabled(isBlank).tip(tr("Спросить")).accessibilityLabel("Спросить")
            }
        }
        .padding(Space.s)
        .background(Color.card, in: .rect(cornerRadius: Radius.card)).overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.line) }
        .frame(maxWidth: 720).padding(.horizontal, Space.xl).padding(.vertical, Space.l)
        .disabled(isOff).opacity(isOff ? 0.5 : 1)
    }

    /// Папка, по которой отвечает чат. Без неё он ищет по всей библиотеке.
    private var place: some View {
        Group {
            if let folder = assistant.folder {
                HStack(spacing: 0) {
                    Button { isPicking = true } label: {
                        HStack(spacing: Space.s) { FolderMark(folder); Text(folder.name).lineLimit(1).frame(maxWidth: 144).fixedSize(horizontal: true, vertical: false) }
                            .padding(.leading, Space.s).frame(height: 32).contentShape(.rect)
                    }
                    .buttonStyle(.plain).tip(library.path(folder.id))
                    IconButton("x", tr("Искать во всей библиотеке")) { assistant.setFolder(nil) }
                }
                .background(Color.selected, in: .rect(cornerRadius: Radius.control))
            } else { IconButton("folder", tr("Искать только в папке")) { isPicking = true } }
        }
        .popover(isPresented: $isPicking, arrowEdge: .top) {
            PickList(items: places, selected: assistant.folder?.id ?? "") { id in
                isPicking = false
                assistant.setFolder(id.isEmpty ? nil : id)
                if text.hasSuffix("@") { text.removeLast() }
                focused = true
            }
        }
    }

    private var places: [PickItem] {
        [PickItem(id: "", title: tr("Вся библиотека"), icon: "bookmarks", count: library.shareable.count)]
            + library.rows().filter { !library.isSecret(folder: $0.id) }.map { PickItem(id: $0.id, title: library.path($0.id), folder: $0.folder, count: library.count(in: $0.folder)) }
    }

    /// В пустой библиотеке спрашивать не о чем, но папки завести уже можно.
    private var isOff: Bool { library.bookmarks.isEmpty && !organizer.settings.isReady }
    private var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    private func send() {
        guard !assistant.isWorking else { return }
        // Договариваем: сначала окончательный текст, потом вопрос.
        if dictation.isOn { Task { if await dictation.finish() { submit() } } } else { submit() }
    }

    private func submit() {
        guard !assistant.isWorking, !isBlank else { return }
        assistant.ask(text)
        text = ""
    }
}

/// Пока модель думает, на месте будущего ответа сидит второй кот. Тот, что в боковой панели, остаётся на своём месте.
private struct Waiting: View {
    let since: Date
    @Environment(Assistant.self) private var assistant
    @AppStorage("mascot.color") private var color: FolderColor?
    @State private var isHere = false
    @State private var isLong = false

    private var label: String {
        switch assistant.stage {
        case .reading: tr("Читаю закладки…")
        case .opening(let host): tr("Открываю \(host)…")
        case .sorting(let done, let all): tr("Раскладываю: \(done) из \(all)")
        }
    }

    var body: some View {
        // Высота как у ответа в одну строку: когда он приходит, ничего не сдвигается.
        HStack(spacing: Space.s) { WaitingCat(color: color, isBored: isLong).accessibilityHidden(true); Text(label).foregroundStyle(Color.ink2) }
            .frame(height: 40).opacity(isHere ? 1 : 0)
        .task {
            // На мгновенный ответ кот не выбегает.
            try? await Task.sleep(for: .seconds(max(0, 0.3 + since.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { isHere = true }
            try? await Task.sleep(for: .seconds(max(0, 4 + since.timeIntervalSinceNow)))
            if !Task.isCancelled { isLong = true }
        }
    }
}

private struct SourceRow: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @State private var hovering = false
    var body: some View {
        Button { library.open([bookmark]) } label: {
            HStack(spacing: Space.s) {
                Cover(bookmark: bookmark, pixels: 200, compact: true).frame(width: 64, height: 40).clipShape(.rect(cornerRadius: 4))
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(bookmark.title).font(.strong).lineLimit(1)
                    Text(bookmark.host).font(.small).foregroundStyle(Color.ink2).lineLimit(1)
                }
                Spacer(minLength: Space.s)
                if hovering { Icon("arrow-up-right", size: 16).foregroundStyle(Color.ink2) }
            }
            .padding(.horizontal, Space.s).frame(height: 56)
            .background(hovering ? Color.hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.tip(tr("Открыть сайт"))
        .contextMenu { Button("Показать в списке") { state.reveal(bookmark.id, in: .all); state.showsDetails = true } }
    }
}
