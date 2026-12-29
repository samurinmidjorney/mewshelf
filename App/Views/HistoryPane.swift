import SwiftUI

/// История разговоров слева от чата.
struct HistoryPane: View {
    @Environment(Assistant.self) private var assistant
    @Environment(AppState.self) private var state
    @State private var query = ""
    @State private var renaming: String?
    @State private var isClearing = false

    var body: some View {
        let text = query.trimmingCharacters(in: .whitespaces), all = assistant.history, found = text.isEmpty ? all : assistant.find(text)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("История").font(.title).lineLimit(1)
                Spacer(minLength: Space.s)
                IconButton("edit", tr("Новый разговор")) { assistant.start() }
                IconButton("layout-sidebar-left-collapse", tr("Скрыть историю")) { state.showsHistory = false }
            }
            .frame(height: 32).padding(.leading, Space.l).padding(.trailing, Space.s).padding(.top, Space.l).padding(.bottom, Space.s)
            HStack(spacing: Space.s) {
                Icon("search", size: 16).foregroundStyle(Color.ink2)
                TextField("Поиск", text: $query).textFieldStyle(.plain).onKeyPress(.escape) { query = ""; return .handled }
                if !query.isEmpty { IconButton("x", tr("Очистить"), size: 24) { query = "" } }
            }
            .padding(.horizontal, Space.s).frame(height: 32)
            .background(Color.hover, in: .rect(cornerRadius: Radius.control)).padding(.horizontal, Space.s).padding(.bottom, Space.s)
            if found.isEmpty {
                Text(all.isEmpty ? "Здесь появятся твои разговоры" : "Ничего не нашлось").foregroundStyle(Color.ink2)
                    .padding(.horizontal, Space.l).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let groups = DayGroups.make(found) { $0.updatedAt }
                        ForEach(groups.indices, id: \.self) { i in
                            Text(groups[i].title).font(.small).foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(height: 32).padding(.top, i == 0 ? 0 : Space.s)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(groups[i].items) { ChatRow(chat: $0, renaming: $renaming) }
                        }
                        if all.count > 1, text.isEmpty {
                            Button { isClearing = true } label: { Text("Удалить всю историю…").font(.small).foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(height: 32).contentShape(.rect) }
                                .buttonStyle(.plain).padding(.top, Space.s)
                        }
                    }
                    .padding(.horizontal, Space.s).padding(.bottom, Space.s)
                }
            }
        }
        .confirmationDialog("Удалить всю историю чата?", isPresented: $isClearing) {
            Button("Удалить историю", role: .destructive) { assistant.delete(all.map(\.id)) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Закладки останутся на месте.") }
    }
}

private struct ChatRow: View {
    let chat: Assistant.Chat
    @Binding var renaming: String?
    @Environment(Assistant.self) private var assistant
    @Environment(Library.self) private var library
    @State private var hovering = false
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        let selected = assistant.current == chat.id, title = assistant.title(chat)
        Group {
            if renaming == chat.id {
                HStack(spacing: Space.s) {
                    mark
                    TextField("Название", text: $name).textFieldStyle(.plain).focused($focused)
                        .onAppear { name = title; focused = true }
                        .onSubmit(finish).onKeyPress(.escape) { renaming = nil; return .handled }
                        .onChange(of: focused) { if !focused { finish() } }
                }
                    .padding(.horizontal, Space.s).frame(height: 32)
                    .background(Color.hover, in: .rect(cornerRadius: Radius.control)).overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Color.dash) }
            } else {
                Button { assistant.show(chat.id) } label: {
                    HStack(spacing: Space.s) {
                        mark
                        Text(title).lineLimit(1).fontWeight(selected ? .medium : .regular)
                        // Место под кнопку есть всегда: название не меняется, когда наводят указатель, и не заходит под неё.
                        Spacer(minLength: 24)
                    }
                    .padding(.leading, Space.s).padding(.trailing, Space.xs).frame(height: 32)
                    .background(selected ? Color.selected : hovering ? .hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .overlay(alignment: .trailing) { if hovering { IconButton("trash", tr("Удалить разговор"), size: 24) { assistant.delete([chat.id]) }.padding(.trailing, Space.xs) } }
                .tip(title)
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Переименовать…") { renaming = chat.id }
            Button("Удалить разговор", role: .destructive) { assistant.delete([chat.id]) }
        }
    }

    /// Папка, по которой был разговор. Значок есть у каждой строки, поэтому названия стоят ровно друг под другом.
    private var mark: some View {
        Group {
            if chat.stage != nil { ProgressView().controlSize(.mini) }
            else if let folder = assistant.folder(of: chat) { FolderMark(folder) } else { Icon("message-circle", size: 16).foregroundStyle(Color.ink2) }
        }
        .frame(width: 16, height: 16)
    }

    private func finish() {
        guard renaming == chat.id else { return }
        assistant.rename(chat.id, to: name)
        renaming = nil
    }
}
