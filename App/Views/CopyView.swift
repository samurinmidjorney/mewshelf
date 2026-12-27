import PDFKit
import SwiftUI

/// Сохранённая копия страницы. Здесь же можно выделить текст и оставить его в закладке.
struct CopyView: View {
    let id: String
    @Environment(Library.self) private var library
    @State private var view = PDFView()
    @State private var hasSelection = false

    var body: some View {
        if let folder = library.openFolders.first(where: { $0.value.items.contains { $0.id == id } })?.key, let item = library.lockedItem(id, in: folder) {
            LockedCopy(view: view, id: id, folder: folder).navigationTitle(item.bookmark.title)
        } else if let b = library.bookmark(id), let url = library.copyURL(b) {
            CopyPages(view: view, url: url, highlights: b.highlights.map(\.text), hasSelection: $hasSelection)
                .navigationTitle(b.title)
                .toolbar {
                    ToolbarItem { Button("Сохранить выделенное", systemImage: "highlighter") { save() }.disabled(!hasSelection).keyboardShortcut("h", modifiers: [.command, .shift]).labelStyle(.titleAndIcon) }
                    ToolbarItem { Button("Открыть в Просмотре", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(url) } }
                }
                .onAppear { library.update([id]) { $0.openedAt = .now } }
        } else {
            ContentUnavailableView("Копии нет", systemImage: "doc", description: Text("Её могли удалить или скрыть вместе с папкой"))
        }
    }

    private func save() {
        guard let text = view.currentSelection?.string else { return }
        library.addHighlight(text, to: id)
        view.clearSelection()
    }
}

/// Копия страницы из папки с паролем. Расшифрована только в памяти и пропадает вместе с закрытой папкой.
private struct LockedCopy: NSViewRepresentable {
    let view: PDFView
    let id: String, folder: String
    @Environment(Library.self) private var library

    func makeNSView(context: Context) -> PDFView {
        (view.autoScales, view.displaysPageBreaks) = (true, false)
        Task { if let data = await library.lockedData(id, "pdf", in: folder) { view.document = PDFDocument(data: data) } }
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {}
    static func dismantleNSView(_ view: PDFView, coordinator: ()) { view.document = nil }
}

private struct CopyPages: NSViewRepresentable {
    let view: PDFView
    let url: URL
    let highlights: [String]
    @Binding var hasSelection: Bool

    final class Coordinator { var url: URL?; var shown: [String] = []; var marks: [(PDFPage, PDFAnnotation)] = []; var observer: (any NSObjectProtocol)? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        view.autoScales = true
        view.displaysPageBreaks = false
        context.coordinator.observer = NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged, object: view, queue: .main) { _ in
            MainActor.assumeIsolated { hasSelection = view.currentSelection?.string?.isEmpty == false }
        }
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let state = context.coordinator
        if state.url != url { view.document = PDFDocument(url: url); state.url = url; state.shown = []; state.marks = [] }
        guard state.shown != highlights, let document = view.document else { return }
        for (page, mark) in state.marks { page.removeAnnotation(mark) }
        state.marks = []
        state.shown = highlights
        for line in highlights.flatMap(Self.lines) {
            for found in document.findString(line, withOptions: [.caseInsensitive]).prefix(3) {
                for part in found.selectionsByLine() { for page in part.pages {
                    let mark = PDFAnnotation(bounds: part.bounds(for: page), forType: .highlight, withProperties: nil)
                    mark.color = NSColor.systemYellow.withAlphaComponent(0.45)
                    page.addAnnotation(mark)
                    state.marks.append((page, mark))
                } }
            }
        }
    }

    static func dismantleNSView(_ view: PDFView, coordinator: Coordinator) { if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) } }

    /// В PDF абзац разбит на строки, поэтому ищем каждую отдельно. Короткие обрывки нашлись бы где попало.
    private static func lines(_ text: String) -> [String] {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.count == 1 ? lines : lines.filter { $0.count > 12 }
    }
}
