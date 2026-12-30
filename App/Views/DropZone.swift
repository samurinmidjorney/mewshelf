import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Принимает папки, закладки и теги из самой Mewshelf и ссылки из других программ.
    /// find решает, куда это ляжет. Ссылка из другой программы приходит туда как nil: пока её не бросили, что в ней, неизвестно.
    func dropZone<Place: Equatable>(_ spot: DropSpot<Place>, find: @escaping (DragItem?, CGPoint) -> Place?, drop: @escaping ([DragItem], Place) -> Void) -> some View {
        onDrop(of: [.mewshelfItem, .url], delegate: DropZone(spot: spot, find: find, drop: drop))
    }
}

private struct DropZone<Place: Equatable>: DropDelegate {
    let spot: DropSpot<Place>
    let find: (DragItem?, CGPoint) -> Place?
    let drop: ([DragItem], Place) -> Void

    private func isOurs(_ info: DropInfo) -> Bool { info.hasItemsConforming(to: [.mewshelfItem]) }
    private func place(_ info: DropInfo) -> Place? {
        guard isOurs(info) else { return find(nil, info.location) }
        return DragItem.lifted.flatMap { find($0, info.location) }
    }

    func dropEntered(info: DropInfo) { spot.enter(place(info)) }
    func dropExited(info: DropInfo) { spot.leave() }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let new = place(info)
        spot.move(new)
        // С клавишей ⌥ macOS разрешает только копию: в ответ на «перенос» она не дала бы бросить.
        return DropProposal(operation: new == nil ? .forbidden : isOurs(info) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        let target = place(info), drop = drop
        spot.leave()
        guard let target else { return false }
        if isOurs(info) {
            guard let item = DragItem.lifted else { return false }
            drop([item], target)
            return true
        }
        let providers = info.itemProviders(for: [.url])
        Task {
            var links: [DragItem] = []
            for provider in providers { if let url = await Self.url(provider) { links.append(.link(url)) } }
            if !links.isEmpty { drop(links, target) }
        }
        return true
    }

    private static func url(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { done in _ = provider.loadTransferable(type: URL.self) { done.resume(returning: try? $0.get()) } }
    }
}
