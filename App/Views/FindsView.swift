import SwiftUI

/// То, что чат нашёл на сайте: картинки, ссылки, видео, файлы и команды.
struct FindsView: View {
    let finds: [Material]

    var body: some View {
        let images = finds.filter { $0.kind == .image }, rest = finds.filter { $0.kind != .image }
        VStack(alignment: .leading, spacing: Space.s) {
            if !images.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: Space.s)], alignment: .leading, spacing: Space.s) { ForEach(images) { ImageTile(image: $0) } }
                    .padding(Space.s).chatCard().chatSide()
            }
            if !rest.isEmpty { VStack(spacing: 0) { ForEach(rest) { FindRow(find: $0) } }.padding(Space.s).chatCard().chatSide() }
        }
    }
}

private struct ImageTile: View {
    let image: Material
    @State private var picture: NSImage?
    @State private var isBroken = false
    @State private var hovering = false

    var body: some View {
        Button { open(image) } label: {
            // Место под картинку известно заранее, поэтому ответ не прыгает, пока она грузится.
            Color.selected.aspectRatio(1.6, contentMode: .fit)
                .overlay {
                    if let picture { Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
                    else if isBroken { Icon("photo", size: 24).foregroundStyle(Color.ink2) } else { ProgressView().controlSize(.small) }
                }
                .clipShape(.rect(cornerRadius: Radius.control)).overlay { RoundedRectangle(cornerRadius: Radius.control).strokeBorder(hovering ? Color.dash : .line) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.tip(image.title).accessibilityLabel(image.title)
        .contextMenu { Button("Скопировать адрес") { copy(image.url) } }
        .task(id: image.url) {
            guard let url = URL(string: image.url) else { isBroken = true; return }
            picture = await Thumbnails.download(url, pixels: 640)
            isBroken = picture == nil
        }
    }
}

private struct FindRow: View {
    let find: Material
    @State private var hovering = false
    @State private var isCopied = false

    private var icon: String {
        switch find.kind {
        case .link, .image: "link"
        case .video: "player-play"
        case .file: "file"
        case .command: "terminal-2"
        }
    }

    var body: some View {
        Button {
            guard find.kind == .command else { return open(find) }
            copy(find.title)
            isCopied = true
            Task { try? await Task.sleep(for: .seconds(2)); isCopied = false }
        } label: {
            HStack(spacing: Space.s) {
                Icon(icon, size: 16).foregroundStyle(Color.ink2).frame(width: 64, height: 40).background(Color.selected, in: .rect(cornerRadius: 4))
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(find.title).font(find.kind == .command ? .system(size: 12, design: .monospaced) : .strong).lineLimit(1)
                    Text(find.kind == .command ? tr("Команда для терминала") : address).font(.small).foregroundStyle(Color.ink2).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: Space.s)
                Icon(find.kind != .command ? "arrow-up-right" : isCopied ? "check" : "copy", size: 16).foregroundStyle(Color.ink2).opacity(hovering || isCopied || find.kind == .command ? 1 : 0)
            }
            .padding(.horizontal, Space.s).frame(height: 56)
            .background(hovering ? Color.hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.tip(find.kind == .command ? tr("Скопировать команду") : tr("Открыть сайт"))
        .contextMenu { if !find.url.isEmpty { Button("Скопировать адрес") { copy(find.url) } } }
    }

    private var address: String {
        let path = URL(string: find.url)?.path(percentEncoded: false) ?? "/"
        return URLTools.host(find.url) + (path == "/" ? "" : path)
    }
}

private func open(_ find: Material) { if let url = URL(string: find.url) { NSWorkspace.shared.open(url) } }
private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
