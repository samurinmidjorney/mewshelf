import SwiftUI

/// Микрофон в поле чата. Во всех состояниях занимает одно и то же место.
struct DictationButton: View {
    @Binding var text: String
    /// Курсор возвращается в поле: Enter и Esc должны работать сразу.
    var onPress: () -> Void = {}
    @Environment(Dictation.self) private var dictation
    @State private var hovering = false

    private var label: String {
        switch dictation.stage {
        case .idle: tr("Надиктовать")
        case .downloading: tr("Скачиваю модель речи")
        case .starting, .listening: tr("Закончить диктовку")
        case .finishing: tr("Записываю…")
        }
    }

    var body: some View {
        @Bindable var dictation = dictation
        Button { onPress(); dictation.toggle(draft: text) { text = $0 } } label: {
            ZStack {
                switch dictation.stage {
                case .idle: Icon("microphone", size: 16).foregroundStyle(hovering ? Color.ink : .ink2)
                case .downloading(let part): Ring(part: part)
                case .starting, .listening, .finishing: Bars(level: dictation.level)
                }
            }
            .frame(width: 32, height: 32)
            .background(dictation.isOn ? Color.selected : hovering ? .hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.tip(label).accessibilityLabel(label)
        .popover(isPresented: Binding { dictation.question != nil } set: { if !$0 { dictation.question = nil } }, arrowEdge: .top) { DictationQuestion() }
    }
}

/// Столбики качаются от голоса: видно, что Mewshelf слышит.
private struct Bars: View {
    let level: CGFloat
    private static let shape: [CGFloat] = [0.55, 1, 0.75, 0.45]
    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(Self.shape.indices, id: \.self) { i in Capsule().fill(Color.ink).frame(width: 2, height: 4 + 12 * level * Self.shape[i]) }
        }
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

private struct Ring: View {
    let part: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.selected, lineWidth: 2)
            Circle().trim(from: 0, to: max(0.03, part)).stroke(Color.ink, style: .init(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16).animation(.linear(duration: 0.1), value: part)
    }
}

/// Перед первой диктовкой: скачать модель или разрешить микрофон. Размер окошка не меняется.
private struct DictationQuestion: View {
    @Environment(Dictation.self) private var dictation
    private let isForeign = SpeechText.isForeign(AppLanguage.current)

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(dictation.question == .microphone ? tr("Нет доступа к микрофону") : tr("Диктовка")).font(.strong)
                Text(details).foregroundStyle(Color.ink2).lineLimit(isForeign ? 5 : 3, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) {
                if case .downloading(let part) = dictation.stage {
                    Bar(part: part)
                    Button("Отмена") { dictation.stopDownload() }.buttonStyle(.pill)
                } else if dictation.question == .microphone {
                    Spacer(minLength: 0)
                    Button("Открыть настройки") { dictation.question = nil; NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!) }.buttonStyle(.primaryPill)
                } else {
                    Spacer(minLength: 0)
                    Button(dictation.problem == nil ? "Скачать" : "Повторить") { dictation.download() }.buttonStyle(.primaryPill)
                }
            }
            .frame(height: 32)
        }
        .padding(Space.l).frame(width: 280).foregroundStyle(Color.ink).font(.base)
    }

    private var details: String {
        if dictation.question == .microphone { return tr("Разреши Mewshelf микрофон в настройках системы и попробуй снова") }
        if let problem = dictation.problem { return problem }
        let start = isForeign ? tr("Диктовка понимает английский, русский, украинский и китайский.") + " " : ""
        return start + tr("Нужно один раз скачать модель речи, \(max(1, dictation.weight / 1_000_000)) МБ. Голос не покидает этот Mac.")
    }
}

struct Bar: View {
    let part: Double
    var body: some View {
        Capsule().fill(Color.selected).frame(height: 4)
            .overlay(alignment: .leading) { GeometryReader { Capsule().fill(Color.ink).frame(width: max(4, $0.size.width * part)) } }
            .animation(.linear(duration: 0.1), value: part)
    }
}
