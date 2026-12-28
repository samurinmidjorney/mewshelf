import SwiftUI

/// Сетка 8: отступы кратны восьми, четыре только внутри тесных групп, например между названием и подписью. За этим следит Tools/check-spacing.py.
/// Внутреннее меньше внешнего: отступ внутри группы всегда меньше, чем вокруг неё.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
}

/// Внешний радиус = внутренний радиус + отступ между ними.
enum Radius {
    static let chip: CGFloat = 6
    static let control: CGFloat = 8
    static let cardPadding: CGFloat = 8
    static let card = control + cardPadding
    static let pane: CGFloat = 12
}

extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32, _ lightAlpha: CGFloat = 1, _ darkAlpha: CGFloat = 1) -> Color {
        func make(_ hex: UInt32, _ alpha: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        let (a, b) = (make(light, lightAlpha), make(dark, darkAlpha))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? b : a })
    }

    static let window = pair(0xF1F1F1, 0x101010)
    static let pane = pair(0xFFFFFF, 0x191919)
    static let card = pair(0xF5F5F5, 0x222222)
    /// Окна поверх главного: в тёмной теме светлее фона, иначе край не виден.
    static let sheet = pair(0xFFFFFF, 0x282828)
    static let ink = pair(0x141414, 0xF5F5F5)
    /// Второстепенный текст: сплошной цвет, а не прозрачность, иначе края букв мутнеют.
    static let ink2 = pair(0x666666, 0x9E9E9E)
    static let onInk = pair(0xFFFFFF, 0x141414)
    static let hover = pair(0x141414, 0xF5F5F5, 0.045, 0.06)
    static let selected = pair(0x141414, 0xF5F5F5, 0.08, 0.11)
    static let line = pair(0x141414, 0xF5F5F5, 0.09, 0.10)
    static func folder(_ color: FolderColor) -> Color { folderColors[color] ?? ink2 }
    /// На светлом фоне темнее, на тёмном светлее: значок одинаково хорошо виден в обеих темах.
    private static let folderColors: [FolderColor: Color] = [
        .red: pair(0xDC3B3B, 0xFF6F6F), .orange: pair(0xDB6E0B, 0xFFA04D), .yellow: pair(0xBF8C00, 0xF3CB52), .lime: pair(0x6A960D, 0xACD951),
        .green: pair(0x2A964A, 0x62D183), .teal: pair(0x0B8F84, 0x43D0C2), .sky: pair(0x178BBF, 0x63C7F3), .blue: pair(0x2D6BE0, 0x74A5FF),
        .indigo: pair(0x5A55D8, 0x9A97FA), .purple: pair(0x9444D4, 0xC58BFD), .pink: pair(0xD63A99, 0xFF80C8), .brown: pair(0x8A664A, 0xC9A888), .gray: pair(0x7A7A7A, 0x9A9A9A),
    ]
    static let dash = pair(0x141414, 0xF5F5F5, 0.35, 0.40)
}

extension Font {
    static let title = Font.system(size: 20, weight: .semibold)
    static let base = Font.system(size: 13)
    static let strong = Font.system(size: 13, weight: .medium)
    static let small = Font.system(size: 12)
}

struct Icon: View {
    let name: String
    var size: CGFloat = 16
    init(_ name: String, size: CGFloat = 16) { (self.name, self.size) = (name, size) }
    var body: some View {
        Text(verbatim: IconCatalog.glyph(name)).font(.custom("tabler-icons", fixedSize: size))
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Значок папки или кружок. Цвет свой или от внешней папки.
struct FolderMark: View {
    static let dot = "dot"
    let folder: Folder
    var size: CGFloat = 16
    var plain = Color.ink2
    @Environment(Library.self) private var library

    init(_ folder: Folder, size: CGFloat = 16, plain: Color = .ink2) { (self.folder, self.size, self.plain) = (folder, size, plain) }

    var body: some View {
        let tint = library.color(of: folder).map(Color.folder) ?? plain
        if folder.icon == Self.dot { Circle().fill(tint).frame(width: size * 0.6, height: size * 0.6).frame(width: size, height: size).accessibilityHidden(true) }
        else { Icon(folder.icon, size: size).foregroundStyle(tint) }
    }
}

/// Цвета папок, в которых лежит закладка.
struct FolderDots: View {
    let bookmark: Bookmark
    @Environment(Library.self) private var library
    var body: some View {
        let marks = bookmark.folderIDs.compactMap(library.folder).compactMap { f in library.color(of: f).map { (folder: f, color: $0) } }.prefix(4)
        if !marks.isEmpty {
            HStack(spacing: Space.xs) {
                ForEach(marks, id: \.folder.id) { mark in Circle().fill(Color.folder(mark.color)).frame(width: 8, height: 8).tip(library.path(mark.folder.id)) }
            }
        }
    }
}

struct IconButton: View {
    let icon: String, label: String
    var size: CGFloat = 32
    var on = false
    let action: () -> Void
    @State private var hovering = false

    init(_ icon: String, _ label: String, size: CGFloat = 32, on: Bool = false, action: @escaping () -> Void) {
        (self.icon, self.label, self.size, self.on, self.action) = (icon, label, size, on, action)
    }

    var body: some View {
        Button(action: action) {
            Icon(icon, size: size < 40 ? 16 : 24).foregroundStyle(on || hovering ? Color.ink : .ink2)
                .frame(width: size, height: size)
                .background(on ? Color.selected : hovering ? .hover : .clear, in: .rect(cornerRadius: Radius.control))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.tip(label).accessibilityLabel(label)
    }
}

/// Обычный стиль бледнеет, когда кнопка выключена, и значок сливается с подложкой. Здесь цвета выбирает сама кнопка.
struct SteadyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.75 : 1) }
}

struct PillButtonStyle: ButtonStyle {
    var primary = false
    /// Для узких мест: рядом стоят две кнопки, и обе должны поместиться.
    var isCompact = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.strong).lineLimit(1)
            .padding(.horizontal, isCompact ? Space.s : Space.l).frame(height: 32)
            .foregroundStyle(primary ? Color.onInk : .ink)
            .background(primary ? Color.ink : .selected, in: .rect(cornerRadius: Radius.control))
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
            .contentShape(.rect)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var compactPill: PillButtonStyle { PillButtonStyle(isCompact: true) }
    static var primaryPill: PillButtonStyle { PillButtonStyle(primary: true) }
}

/// Тег. Пунктир означает предложение модели, которое ещё не принято.
struct Chip: View {
    let text: String
    var icon: String?
    var suggested = false
    var body: some View {
        HStack(spacing: Space.xs) {
            if let icon { Icon(icon, size: 12) }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11)).foregroundStyle(Color.ink2)
        .padding(.horizontal, Space.s).frame(height: 24)
        .background(suggested ? Color.clear : .selected, in: .rect(cornerRadius: Radius.chip))
        .overlay { if suggested { RoundedRectangle(cornerRadius: Radius.chip).strokeBorder(Color.dash, style: .init(lineWidth: 1, dash: [3, 2])) } }
    }
}

struct FieldBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(.base)
            .padding(Space.s)
            .background(Color.hover, in: .rect(cornerRadius: Radius.control))
    }
}

extension View {
    func field() -> some View { modifier(FieldBackground()) }
}

/// Выключатель в цветах приложения: у системного в тёмной теме белая ручка пропадает на белой дорожке.
struct SwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: Space.s) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(configuration.isOn ? Color.ink : .dash).frame(width: 32, height: 20)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().inset(by: 2).fill(configuration.isOn ? Color.onInk : .white).frame(width: 20) }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: configuration.isOn)
            }
            .opacity(enabled ? 1 : 0.4).contentShape(.rect)
        }
        .buttonStyle(SteadyButtonStyle())
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

nonisolated struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, arrange(subviews, width: bounds.width).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { (x, y, row) = (0, y + row + spacing, 0) }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + row), frames)
    }
}

struct Thumbnail: View {
    let url: URL?
    let pixels: Int
    @State private var image: NSImage?

    var body: some View {
        // Картинка заполняет место и не влияет на размеры соседей.
        Color.clear.overlay(alignment: .top) {
            if let image = url.flatMap({ Thumbnails.cached($0, pixels) }) ?? image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            }
        }
        .clipped()
        .task(id: url) {
            guard let url, Thumbnails.cached(url, pixels) == nil else { return }
            // Старая картинка остаётся, пока не загрузится новая.
            if let new = await Thumbnails.load(url, pixels: pixels) { image = new }
        }
    }
}

struct Cover: View {
    let bookmark: Bookmark
    var pixels = 800
    var compact = false
    @Environment(Library.self) private var library
    @Environment(CaptureQueue.self) private var captures

    var body: some View {
        let url = library.screenshotURL(bookmark)
        ZStack {
            Color.selected
            if url == nil {
                if captures.isWorking(bookmark.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Text(bookmark.host.prefix(1).uppercased())
                        .font(.system(size: compact ? 14 : 34, weight: .semibold)).foregroundStyle(Color.ink2)
                }
            }
            Thumbnail(url: url, pixels: pixels)
        }
        .overlay(alignment: .topLeading) {
            if url != nil, !compact, captures.isWorking(bookmark.id) {
                ProgressView().controlSize(.mini).padding(Space.xs).background(Color.pane, in: .circle).padding(Space.s)
            }
        }
    }
}
