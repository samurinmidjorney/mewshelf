import SwiftUI

/// Что чат собирается сделать: список и две кнопки. Лишние строки можно убрать до того, как согласиться.
struct ProposalCard: View {
    let message: Assistant.Message, proposal: Proposal
    @Environment(Assistant.self) private var assistant
    @Environment(Library.self) private var library
    @State private var isOpen = false

    private var isWaiting: Bool { proposal.state == .waiting }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let rows = rows, shown = isOpen || rows.count <= 9 ? rows : Array(rows.prefix(8))
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(shown) { row($0) }
                    if shown.count < rows.count { Button("Показать ещё: \(rows.count - shown.count)") { isOpen = true }.buttonStyle(.plain).font(.small).foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(height: 28) }
                }
                .padding(Space.s)
                Color.line.frame(height: 1)
            }
            footer.padding(Space.s).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.card, in: .rect(cornerRadius: Radius.card)).overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.line) }
        .frame(maxWidth: 480, alignment: .leading)
    }

    @ViewBuilder private var footer: some View {
        if isWaiting {
            HStack(spacing: Space.s) {
                Button(verb) { assistant.apply(message.id) }.buttonStyle(.primaryPill)
                Button("Не нужно") { assistant.decline(message.id) }.buttonStyle(.pill)
            }
        } else {
            HStack(spacing: 6) {
                Icon(proposal.state == .done ? "check" : proposal.state == .undone ? "arrow-back-up" : "x", size: 16)
                Text(proposal.state == .done ? tr("Готово") : proposal.state == .undone ? tr("Отменено") : tr("Оставлено как есть"))
            }
            .foregroundStyle(Color.ink2).padding(.horizontal, Space.s).frame(height: 30)
        }
    }

    private var verb: String {
        switch proposal.action {
        case .create: tr("Создать")
        case .rename: tr("Переименовать")
        case .nest, .sort: tr("Переложить")
        case .deleteFolders, .delete: tr("Удалить")
        case .tags: tr("Поменять теги")
        case .read: tr("Отметить")
        case .remind(let date): date == nil ? tr("Убрать напоминание") : tr("Напомнить")
        case .open: tr("Открыть")
        case .save: tr("Сохранить")
        }
    }

    // MARK: Строки

    private struct Row: Identifiable {
        enum Kind { case folder(Folder, isNew: Bool, count: Int?), bookmark(Bookmark), link(String) }
        let id: String, kind: Kind, depth: Int
        /// Что убрать из списка. Пусто у строк, которые показаны только для ясности.
        var skip: ((inout Proposal) -> Void)?
    }

    private var rows: [Row] {
        switch proposal.action {
        case .create, .deleteFolders: folders
        case .sort: Dictionary(grouping: proposal.bookmarks.filter { proposal.places[$0] != nil }) { proposal.places[$0]! }.sorted { $0.key.path.joined(separator: "/") < $1.key.path.joined(separator: "/") }.flatMap { spot, ids in
            [Row(id: "f" + spot.path.joined(separator: "/"), kind: .folder(folder(spot), isNew: spot.id == nil, count: nil), depth: 0)] + ids.compactMap { bookmark($0, 1) }
        }
        case .save(let links): links.map { Row(id: $0, kind: .link($0), depth: 0) }
        case .rename, .nest: []
        default: proposal.bookmarks.compactMap { bookmark($0, 0) }
        }
    }

    private func bookmark(_ id: String, _ depth: Int) -> Row? { library.bookmark(id).map { Row(id: id, kind: .bookmark($0), depth: depth) { $0.skip(id) } } }

    /// В списке папки называем полным путём, если внешняя не показана рядом.
    private func folder(_ spot: Proposal.Spot, isFull: Bool = true) -> Folder {
        var f = spot.id.flatMap(library.folder) ?? Folder(name: spot.path.last ?? "")
        if isFull { f.name = spot.path.joined(separator: " / ") }
        return f
    }

    /// Дерево вместе с уже существующими внешними папками: видно, куда встанут новые.
    private var folders: [Row] {
        let isNew = proposal.action == .create, listed = Dictionary(proposal.folders.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<[String]>(), rows: [Row] = []
        for spot in proposal.folders {
            for n in 1...max(1, spot.path.count) {
                let path = Array(spot.path.prefix(n))
                guard seen.insert(path).inserted, isNew || listed[path] != nil else { continue }
                let own = listed[path] ?? .init(id: library.findFolder(path), path: path), fresh = isNew && own.id == nil
                // Без удаляемой внешней папки отступ ни о чём бы не говорил.
                let depth = isNew ? n - 1 : (1..<n).count { listed[Array(path.prefix($0))] != nil }
                let item = folder(own, isFull: !isNew && depth == 0)
                rows.append(Row(id: path.joined(separator: "/"), kind: .folder(item, isNew: fresh, count: isNew ? nil : own.id.flatMap(library.folder).map(library.count)), depth: depth, skip: fresh ? { $0.skip(own) } : nil))
            }
        }
        return rows
    }

    private func row(_ row: Row) -> some View {
        ProposalRow(depth: row.depth, remove: isWaiting ? row.skip.map { skip in { assistant.skip(skip, in: message.id) } } : nil) {
            switch row.kind {
            case .folder(let folder, let isNew, let count):
                FolderMark(folder, plain: isNew ? .ink : .ink2)
                Text(folder.name).font(isNew || count != nil ? .strong : .base).foregroundStyle(isNew || count != nil ? Color.ink : .ink2).lineLimit(1)
                if isNew, proposal.action == .sort { Chip(text: tr("новая")) }
                if let count, count > 0 { Text(verbatim: "\(count)").font(.small).foregroundStyle(Color.ink2) }
            case .bookmark(let b):
                Cover(bookmark: b, pixels: 200, compact: true).frame(width: 36, height: 23).clipShape(.rect(cornerRadius: 4))
                Text(b.title).lineLimit(1)
                Text(b.host).font(.small).foregroundStyle(Color.ink2).lineLimit(1).layoutPriority(-1)
            case .link(let link):
                Icon("link", size: 16).foregroundStyle(Color.ink2)
                Text(link).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

private struct ProposalRow<Content: View>: View {
    let depth: Int, remove: (() -> Void)?
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.s) {
            content
            Spacer(minLength: 0)
            if let remove { IconButton("x", tr("Не трогать"), size: 22, action: remove).opacity(hovering ? 1 : 0) }
        }
        .padding(.leading, CGFloat(depth) * 22 + Space.s).padding(.trailing, 4).frame(height: 32)
        .background(hovering && remove != nil ? Color.hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
        .onHover { hovering = $0 }
    }
}
