import SwiftUI

/// The answer, transcript and error cards.
struct ResultCard: View {
    let model: PanelModel

    @State private var copied = false
    @State private var textHeight: CGFloat = 0

    private var state: PanelState { model.state }
    private var answer: Bool { state.phase == "answer" }
    private var noAi: Bool { ["translate_no_ai", "ask_no_ai"].contains(state.detail) }

    var body: some View {
        Group {
            if state.kind == .failure { failure } else { result }
        }
        .font(.system(size: 12))
        .padding(16)
        .frame(maxWidth: state.kind == .failure ? 398 : .infinity, alignment: .leading)
        .background(Color.panel, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.hairline) }
        .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
    }

    // MARK: Failure

    private var failure: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Color(hex: "#f87171")).font(.system(size: 15))
            VStack(alignment: .leading, spacing: 4) {
                Text(failureTitle).font(.system(size: 14, weight: .medium))
                if !failureDetail.isEmpty {
                    ViewThatFits(in: .vertical) {
                        failureText
                        ScrollView { failureText }
                    }
                }
            }
            Spacer(minLength: 4)
            CardButton(symbol: "xmark", label: Strings.l("window.close")) { model.send("dismiss") }
                .offset(x: 4, y: -4)
        }
    }

    private var failureText: some View {
        Text(failureDetail)
            .foregroundStyle(Color.quiet)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var failureTitle: String {
        if state.phase == "timeout" { return Strings.l("recorder.processingTimeoutTitle") }
        if state.action != "ask" { return Strings.l("recorder.recognitionFailedTitle") }
        return Strings.l(noAi ? "recorder.askNoAiTitle" : "recorder.askFailedTitle")
    }

    private var failureDetail: String {
        if state.phase == "timeout" { return Strings.l("recorder.processingTimeoutDetail") }
        return noAi ? Strings.l("recorder.askNoAiDetail") : state.detail
    }

    // MARK: Text

    /// Why the text is in a card and not in the document.
    private var hint: String {
        if state.phase == "translation_error" {
            return Strings.l(noAi ? "overlay.translateNoAiHint" : "overlay.translateFailedHint")
        }
        return switch state.detail {
        case "selection_error":
            Strings.t("The selected text was not changed. Your spoken instruction is below.",
                      "未修改选中的文字。下方是你说的指令。")
        case "copy_failed": Strings.l("overlay.copyFailedHint")
        case "blocked":
            Strings.t("Automatic insertion stopped. Check the field and clipboard before pasting manually.",
                      "自动插入已停止。请先检查输入框和剪贴板，再手动粘贴。")
        default:
            Strings.t("Check the input field before pasting manually to avoid inserting the text twice.",
                      "请先检查输入框，再决定是否手动粘贴，以免重复插入。")
        }
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                if answer {
                    Label(Strings.l("overlay.answerTitle"), systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .tracking(1.6)
                        .foregroundStyle(Color.quiet)
                        .frame(height: 32)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Strings.l("overlay.recognizedText")).fontWeight(.medium)
                        Text(hint).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                CardButton(
                    symbol: copied ? "checkmark" : "doc.on.doc",
                    label: Strings.l(copied ? "overlay.copied" : answer ? "overlay.copyAnswer" : "overlay.copyText"),
                    done: copied, action: copy
                )
                .disabled(state.text.isEmpty || copied)
                CardButton(symbol: "xmark", label: Strings.l("window.close")) { model.send("dismiss") }
            }
            if answer, !state.detail.isEmpty {
                Text(Strings.l("overlay.answerQuestion", ["question": state.detail]))
                    .foregroundStyle(Color.quiet).lineLimit(1).help(state.detail)
            }
            ScrollView {
                Text(state.text.isEmpty ? Strings.l("overlay.noText") : state.text)
                    .font(.system(size: 14))
                    .lineSpacing(6)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
            }
            .frame(maxHeight: answer ? textHeight : min(textHeight, 132))
            .background(.white.opacity(0.03), in: .rect(cornerRadius: 8, style: .continuous))
            if answer, !state.sources.isEmpty { sources }
        }
        .onChange(of: model.issue) { if !model.issue.isEmpty { copied = false } }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Strings.l("overlay.answerSources")).foregroundStyle(Color.quiet)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(state.sources.enumerated()), id: \.offset) { index, source in
                        let line = Text("\(index + 1). \(source)").lineLimit(1).help(source)
                        if source.lowercased().hasPrefix("https://") {
                            Button { model.open(source) } label: { line }.buttonStyle(.link).tint(.white)
                        } else {
                            line.textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(CGFloat(state.sources.count) * 18, 54))
        }
    }

    /// The core copies its own text and closes the card a moment later.
    private func copy() {
        model.copyResult()
        withAnimation(.easeOut(duration: 0.24)) { copied = true }
    }
}

private struct CardButton: View {
    let symbol: String
    let label: String
    var done = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32)
                .foregroundStyle(done ? Color(hex: "#a7f3d0") : .white.opacity(hovering ? 1 : 0.75))
                .background(
                    done ? Color(hex: "#10b981").opacity(0.15) : .white.opacity(hovering ? 0.15 : 0.06),
                    in: .rect(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.hairline) }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}
