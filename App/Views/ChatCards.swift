import SwiftUI

extension View {
    /// Карточка ответа: чуть светлее фона, с тонким краем.
    func chatCard() -> some View {
        background(Color.card, in: .rect(cornerRadius: Radius.card)).overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.line) }
    }

    /// Всё, что говорит чат, стоит слева и одной ширины. Справа остаётся место под кнопку копирования.
    func chatSide() -> some View { frame(maxWidth: ChatWidth.limit, alignment: .leading).padding(.trailing, Space.s + 32) }

    /// Слова в чате. Высота строки 24, поэтому над текстом столько же воздуха, сколько сбоку, а одна строка занимает ровно 40.
    /// Система ставит буквы ближе к верху такой строки, сдвиг возвращает их на середину.
    func chatWords() -> some View { font(.system(size: 15)).lineHeight(.exact(points: 24)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).offset(y: 2) }
}

/// Короткая фраза занимает столько места, сколько ей нужно, а текст с переносом всегда всю ширину. Поэтому края карточек совпадают.
struct ChatWidth: Layout {
    static let limit: CGFloat = 560

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let width = min(content.sizeThatFits(.unspecified).width, proposal.width ?? Self.limit, Self.limit)
        return CGSize(width: width, height: content.sizeThatFits(.init(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(bounds.size))
    }
}

/// Слова чата. При наведении рядом появляется кнопка, место под неё есть всегда.
struct ChatBubble: View {
    let text: String
    /// Что скопирует кнопка. Без него кнопки нет.
    var copied: String?
    @State private var hovering = false
    @State private var isCopied = false

    var body: some View {
        ChatWidth { ChatAnswer(blocks: AnswerBlock.parse(text)).padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(maxWidth: .infinity, alignment: .leading).chatCard() }
            .padding(.trailing, Space.s + 32)
            .overlay(alignment: .bottomTrailing) { if let copied {
                IconButton(isCopied ? "check" : "copy", tr("Скопировать ответ")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copied, forType: .string)
                    isCopied = true
                    Task { try? await Task.sleep(for: .seconds(2)); isCopied = false }
                }
                .opacity(hovering || isCopied ? 1 : 0).padding(.vertical, Space.xs)
            } }
            .contentShape(.rect).onHover { hovering = $0 }
    }
}

/// Абзацы и списки ответа. У пунктов свой столбик, и перенос строки не заезжает под точку.
private struct ChatAnswer: View {
    let blocks: [AnswerBlock]

    var body: some View {
        // Точкам хватает узкого столбика, номерам нужен шире. В одном ответе он общий, чтобы пункты стояли ровно.
        let marks = blocks.compactMap { if case .item(let mark, _) = $0.kind { mark.count } else { nil } }, column = CGFloat(max(1, marks.max() ?? 1)) * 8
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(blocks.indices, id: \.self) { i in
                switch blocks[i].kind {
                case .text: Text(Self.rich(blocks[i].text))
                case .heading: Text(Self.rich(blocks[i].text)).fontWeight(.semibold)
                case .item(let mark, let isNested):
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(verbatim: mark).monospacedDigit().foregroundStyle(Color.ink2).frame(width: column, alignment: .leading)
                        Text(Self.rich(blocks[i].text))
                    }
                    .padding(.leading, isNested ? column + Space.s : 0)
                }
            }
        }
        .chatWords()
    }

    /// Модели любят **жирный** и `код`. Ссылки убираем: их текст мог прийти с чужой страницы.
    private static func rich(_ answer: String) -> AttributedString {
        guard var text = try? AttributedString(markdown: answer, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(answer) }
        text.link = nil
        return text
    }
}

/// Строка выбора в карточке с вопросом.
struct ChatChoice {
    let title: String
    /// «Другое»: не ответ, а приглашение написать самим.
    var isOther = false
    let action: () -> Void
}

/// Что выбрали: номер строки, значок вместо буквы и подпись.
struct ChatOutcome { let index: Int, icon: String, note: String }

/// Вопрос чата: заголовок, при необходимости список и варианты с буквами. Когда выбор сделан, строки остаются на месте.
struct ChatQuestion<Content: View>: View {
    let title: String, choices: [ChatChoice]
    var outcome: ChatOutcome?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).fontWeight(.semibold).chatWords().padding(.horizontal, Space.l).padding(.vertical, Space.s)
            content
            VStack(spacing: 0) {
                ForEach(choices.indices, id: \.self) { i in ChoiceRow(letter: String(UnicodeScalar(UInt8(65 + i))), choice: choices[i], outcome: outcome, isChosen: outcome?.index == i) }
            }
            .padding(.horizontal, Space.s).padding(.bottom, Space.s)
        }
        .frame(maxWidth: .infinity, alignment: .leading).chatCard().chatSide()
    }
}

extension ChatQuestion where Content == EmptyView {
    init(title: String, choices: [ChatChoice]) { self.init(title: title, choices: choices, outcome: nil) { EmptyView() } }
}

private struct ChoiceRow: View {
    let letter: String, choice: ChatChoice
    let outcome: ChatOutcome?, isChosen: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        Button(action: choice.action) {
            HStack(spacing: Space.s) {
                Group {
                    if isChosen, let outcome { Icon(outcome.icon, size: 16).foregroundStyle(Color.onInk) }
                    else { Text(verbatim: letter).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.ink2) }
                }
                .frame(width: 24, height: 24)
                .background(isChosen ? Color.ink : .selected, in: .rect(cornerRadius: Radius.chip)).overlay { RoundedRectangle(cornerRadius: Radius.chip).strokeBorder(Color.line) }
                Text(choice.title).font(.system(size: 15)).foregroundStyle(choice.isOther ? Color.ink2 : .ink).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: Space.s)
                if isChosen, let outcome { Text(outcome.note).font(.small).foregroundStyle(Color.ink2).lineLimit(1) }
            }
            .padding(.horizontal, Space.s).frame(minHeight: 40)
            .background(hovering && outcome == nil && enabled ? Color.hover : .clear, in: .rect(cornerRadius: Radius.control)).contentShape(.rect)
            .opacity(outcome != nil && !isChosen || !enabled ? 0.4 : 1)
        }
        .buttonStyle(SteadyButtonStyle()).allowsHitTesting(outcome == nil).onHover { hovering = $0 }
        .accessibilityLabel(isChosen ? "\(choice.title), \(outcome?.note ?? "")" : choice.title)
    }
}
