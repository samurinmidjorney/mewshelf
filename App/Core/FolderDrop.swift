import CoreGraphics

/// Куда ляжет папка, которую тащат по списку: внутрь другой или на линию между соседями.
enum FolderDrop: Equatable {
    case into(String)
    /// Перед папкой before, а без неё последней. Линию рисуем у края строки, с отступом того уровня, на котором папка окажется.
    case line(parent: String?, before: String?, depth: Int, isAbove: Bool)

    static let height: CGFloat = 30, inset: CGFloat = 8, indent: CGFloat = 16

    /// point — место курсора внутри строки. Края строки дают линию, середина кладёт внутрь.
    static func place(_ point: CGPoint, over index: Int, in rows: [FolderRow]) -> FolderDrop? {
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index], next = index + 1 < rows.count ? rows[index + 1] : nil
        // В умную папку и в папку с паролем другую не положишь, поэтому вся её строка делится на верх и низ.
        let edge = row.folder.isPlain ? 9 : height / 2
        if point.y < edge { return .line(parent: row.folder.parentID, before: row.folder.id, depth: row.depth, isAbove: true) }
        guard point.y >= height - edge else { return .into(row.folder.id) }
        // Под раскрытой папкой линия ведёт внутрь неё, на первое место.
        if let next, next.depth > row.depth { return .line(parent: row.folder.id, before: next.folder.id, depth: next.depth, isAbove: false) }
        // Под последней папкой уровня можно выбрать и внешний уровень: для этого курсор ведут левее.
        let depth = min(max(Int((point.x - inset) / indent), next?.depth ?? 0), row.depth)
        var level = row, i = index
        while level.depth > depth, i > 0 {
            i -= 1
            if rows[i].depth < level.depth { level = rows[i] }
        }
        return .line(parent: level.folder.parentID, before: next?.depth == depth ? next?.folder.id : nil, depth: depth, isAbove: false)
    }
}
