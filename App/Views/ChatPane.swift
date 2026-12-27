import SwiftUI

/// Вопросы к своим закладкам и просьбы. Ответ всегда идёт вместе со страницами, на которых он держится, а просьба ждёт согласия.
struct ChatPane: View {
    @Environment(Assistant.self) private var assistant
    @Environment(Library.self) private var library
    @Environment(Organizer.self) private var organizer
    @Environment(AppState.self) private var state
    @Environment(\.openSettings) private var openSettings
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Icon("message-circle", size: 22)
                Text("Спросить закладки").font(.title)
                Spacer()
                if !assistant.messages.isEmpty { Button("Начать заново") { assistant.clear() }.buttonStyle(.pill) }
            }
            .frame(height: 32).padding(.horizontal, Space.xl).padding(.top, Space.l).padding(.bottom, Space.m)
            if assistant.messages.isEmpty { empty } else { talk }
            input
        }
        .overlay(alignment: .top) { ToastView(edge: .top).padding(.top, 68) }
        .onAppear { focused = true }
    }

    private var examples: [String] {
        let tag = library.shareableTags.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        return [tag.map { tr("Что у меня есть про \(TagTools.name($0))?") }, tr("Что сохранено за последнюю неделю?"), tr("Разложи закладки по папкам")].compactMap { $0 }
    }

    @ViewBuilder private var empty: some View { if library.bookmarks.isEmpty { nothing } else { hello } }

    /// Спрашивать пока не о чем: сразу предлагаем, что сделать.
    private var nothing: some View {
        VStack(spacing: Space.s) {
            Icon("message-circle", size: 32).foregroundStyle(Color.ink2).padding(.bottom, Space.xs)
            Text("Закладок пока нет").font(.system(size: 15, weight: .medium))
            Text("Добавь или импортируй их, и здесь можно будет задавать вопросы").foregroundStyle(Color.ink2)
            HStack(spacing: Space.s) {
                Button("Добавить закладку…") { state.sheet = .add("") }.buttonStyle(.primaryPill)
                Button("Импортировать закладки…") { state.importing = true }.buttonStyle(.pill)
            }
            .padding(.top, Space.m)
        }
        .multilineTextAlignment(.center).padding(.horizontal, Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hello: some View {
        VStack(spacing: Space.s) {
            Icon("message-circle", size: 32).foregroundStyle(Color.ink2).padding(.bottom, Space.xs)
            Text("Спроси о том, что уже сохранено").font(.system(size: 15, weight: .medium))
            Text("Модель прочитает подходящие закладки, твои заметки и выделения и покажет, откуда взяла ответ").foregroundStyle(Color.ink2)
            Text("Ещё можно попросить создать папки, разложить закладки, поменять теги или заново проверить сайт").foregroundStyle(Color.ink2)
            VStack(spacing: 6) { ForEach(examples, id: \.self) { q in Button(q) { assistant.ask(q) }.buttonStyle(.pill) } }.padding(.top, Space.m)
                .disabled(!organizer.settings.isReady)
            if !organizer.settings.isReady { Button("Выбрать модель…") { openSettings() }.buttonStyle(.primaryPill).padding(.top, Space.s) }
        }
        .multilineTextAlignment(.center).padding(.horizontal, Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var talk: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) { ForEach(assistant.messages) { message($0) } }
                .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, Space.xl).padding(.vertical, Space.m)
        }
        .defaultScrollAnchor(.bottom)
    }

    private func message(_ message: Assistant.Message) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(message.question).textSelection(.enabled).padding(.horizontal, Space.m).padding(.vertical, Space.s)
                .background(Color.selected, in: .rect(cornerRadius: Radius.pane)).frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 80)
            if let answer = message.answer {
                Text(Self.rich(answer)).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let proposal = message.proposal { ProposalCard(message: message, proposal: proposal) }
                if !message.visited.isEmpty {
                    HStack(spacing: 6) { Icon("world", size: 14); Text("Проверено сейчас: \(message.visited.map(Self.short).joined(separator: ", "))").lineLimit(2) }.font(.small).foregroundStyle(Color.ink2)
                }
                let sources = message.sources.compactMap(library.bookmark)
                if !sources.isEmpty {
                    VStack(spacing: 1) { ForEach(sources) { SourceRow(bookmark: $0) } }.padding(.horizontal, -Space.s)
                }
            } else if let error = message.error {
                HStack(spacing: Space.s) {
                    Icon("alert-circle", size: 16)
                    Text(error).fixedSize(horizontal: false, vertical: true)
                    if !organizer.settings.isReady { Button("Настройки") { openSettings() }.buttonStyle(.pill) }
                    if message.id == assistant.messages.last?.id, organizer.settings.isReady { Button("Повторить") { assistant.retry() }.buttonStyle(.pill) }
                }
                .foregroundStyle(Color.ink2)
            } else {
                Waiting(since: message.asked)
            }
        }
    }

    private static func short(_ address: String) -> String {
        let path = URL(string: address)?.path() ?? "/"
        return URLTools.host(address) + (path == "/" ? "" : path)
    }

    /// Модели любят **жирный** и `код`. Ссылки убираем: их текст мог прийти с чужой страницы.
    private static func rich(_ answer: String) -> AttributedString {
        guard var text = try? AttributedString(markdown: answer, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(answer) }
        text.link = nil
        return text
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            TextField("Спроси о закладках или попроси что-нибудь сделать", text: $text, axis: .vertical).textFieldStyle(.plain).lineLimit(1...6).focused($focused)
                .onSubmit(send).padding(.vertical, 6)
            if assistant.isWorking { IconButton("player-stop", tr("Остановить"), size: 28) { if let question = assistant.stop(), text.isEmpty { text = question } } } else {
                Button(action: send) { Icon("arrow-up", size: 16).foregroundStyle(isBlank ? Color.ink2 : .onInk).frame(width: 28, height: 28).background(isBlank ? Color.selected : .ink, in: .rect(cornerRadius: Radius.control)) }
                    .buttonStyle(SteadyButtonStyle()).disabled(isBlank).tip(tr("Спросить")).accessibilityLabel("Спросить")
            }
        }
        .padding(.leading, Space.m).padding(6)
        .background(Color.card, in: .rect(cornerRadius: Radius.card)).overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.line) }
        .frame(maxWidth: 720).padding(.horizontal, Space.xl).padding(.vertical, Space.l)
        .disabled(isOff).opacity(isOff ? 0.5 : 1)
    }

    /// В пустой библиотеке спрашивать не о чем, но папки завести уже можно.
    private var isOff: Bool { library.bookmarks.isEmpty && !organizer.settings.isReady }
    private var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    private func send() {
        guard !assistant.isWorking, !isBlank else { return }
        assistant.ask(text)
        text = ""
    }
}

/// Пока модель думает. Если это дольше нескольких секунд, в чат приходит кот.
private struct Waiting: View {
    let since: Date
    @Environment(AppState.self) private var state
    @Environment(Assistant.self) private var assistant
    @AppStorage("mascot.color") private var color: FolderColor?
    @State private var isLong = false

    private var label: String {
        switch assistant.stage {
        case .reading: tr("Читаю закладки…")
        case .opening(let host): tr("Открываю \(host)…")
        case .sorting(let done, let all): tr("Раскладываю: \(done) из \(all)")
        }
    }

    var body: some View {
        Group {
            if isLong {
                // Над котом летает закладка, ей нужно место.
                VStack(spacing: Space.m) { WaitingCat(color: color).padding(.top, 32).accessibilityHidden(true); Text(label).foregroundStyle(Color.ink2) }
                    .frame(maxWidth: .infinity).transition(.opacity)
            } else {
                HStack(spacing: Space.s) { ProgressView().controlSize(.small); Text(label).foregroundStyle(Color.ink2) }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(max(0, 4 + since.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { isLong = true }
            state.isCatInChat = true
        }
        .onDisappear { state.isCatInChat = false }
    }
}

private struct SourceRow: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    @Environment(AppState.self) private var state
    @State private var hovering = false
    var body: some View {
        Button { library.open([bookmark]) } label: {
            HStack(spacing: Space.m) {
                Cover(bookmark: bookmark, pixels: 200, compact: true).frame(width: 58, height: 36).clipShape(.rect(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 1) {
                    Text(bookmark.title).font(.strong).lineLimit(1)
                    Text(bookmark.host).font(.small).foregroundStyle(Color.ink2).lineLimit(1)
                }
                Spacer(minLength: Space.s)
                if hovering { Icon("arrow-up-right", size: 16).foregroundStyle(Color.ink2) }
            }
            .padding(.horizontal, Space.s).frame(height: 50)
            .background(hovering ? Color.hover : .clear, in: .rect(cornerRadius: Radius.control + 2)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.tip(tr("Открыть сайт"))
        .contextMenu { Button("Показать в списке") { state.reveal(bookmark.id, in: .all); state.showsDetails = true } }
    }
}
