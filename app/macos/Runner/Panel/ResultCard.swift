import SwiftUI

/// The content always lays out at reading width. Only the surface around it
/// changes size, so a paragraph never rewraps while the pill opens.
struct ResultCard: View {
    let model: PanelModel
    let state: PanelState
    let origin: Pill.Origin

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened = false
    @State private var copied = false

    private var answer: Bool { state.phase == "answer" }
    private var failure: Bool { state.kind == .failure }
    private var noAi: Bool { ["translate_no_ai", "ask_no_ai"].contains(state.detail) }

    private var accent: Color {
        if state.appearance?.colorStyle == "monochrome" { return .white }
        let seed = NSColor(Color(hex: state.appearance?.accentColor ?? "#0a84ff"))
        return Color(nsColor: seed.blended(withFraction: 0.38, of: .white) ?? seed)
    }

    var body: some View {
        let tint = accent
        VStack(alignment: .leading, spacing: 0) {
            header
            if answer, !state.detail.isEmpty {
                Text(state.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(state.detail)
                    .padding(.bottom, 6)
            }
            if !message.isEmpty {
                ViewThatFits(in: .vertical) {
                    words.fixedSize(horizontal: false, vertical: true)
                    ScrollView { words }
                }
            }
            if !model.issue.isEmpty {
                note(model.issue).foregroundStyle(.red)
            } else if !failure, !answer {
                note(hint).foregroundStyle(.secondary)
            }
            if answer, !state.sources.isEmpty { sources }
        }
        .padding(EdgeInsets(top: 13, leading: 20, bottom: 17, trailing: 20))
        .frame(width: 432, alignment: .leading)
        .foregroundStyle(.primary)
        .tint(tint)
        .modifier(CardFold(
            origin: origin, accent: tint,
            track: Color(hex: state.palette.progress), symbol: failure ? "exclamationmark.triangle" : answer ? "sparkles" : nil,
            closing: model.closing, animatableData: reduceMotion || (opened && !model.closing) ? 1 : 0))
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(!model.closing)
        .onHover { model.hover($0) }
        .onChange(of: model.issue) { if !model.issue.isEmpty { copied = false } }
        .onAppear {
            withAnimation(reduceMotion ? nil : .linear(duration: 0.26)) { opened = true }
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if !failure {
                CardButton(
                    symbol: copied ? "checkmark" : "doc.on.doc",
                    label: Strings.l(copied ? "overlay.copied" : answer ? "overlay.copyAnswer" : "overlay.copyText"),
                    done: copied
                ) {
                    model.copyResult()
                    withAnimation(.easeOut(duration: 0.1)) { copied = true }
                }
                .disabled(state.text.isEmpty || copied)
            }
            CardButton(symbol: "xmark", label: Strings.l("window.close")) { model.send("dismiss") }
        }
        .padding(.leading, 28) // The track becomes the icon here.
        .padding(.trailing, -9)
        .padding(.bottom, 7)
    }

    private var title: String {
        if answer { return Strings.l("overlay.answerTitle") }
        if !failure { return Strings.l("overlay.recognizedText") }
        if state.phase == "timeout" { return Strings.l("recorder.processingTimeoutTitle") }
        if state.action != "ask" { return Strings.l("recorder.recognitionFailedTitle") }
        return Strings.l(noAi ? "recorder.askNoAiTitle" : "recorder.askFailedTitle")
    }

    private var message: String {
        if !failure { return state.text.isEmpty ? Strings.l("overlay.noText") : state.text }
        if state.phase == "timeout" { return Strings.l("recorder.processingTimeoutDetail") }
        return noAi ? Strings.l("recorder.askNoAiDetail") : state.detail
    }

    private var words: some View {
        Text(message)
            .font(.system(size: 16))
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Why the text is in a card and not in the document.
    private var hint: String {
        if state.phase == "translation_error" {
            return Strings.l(noAi ? "overlay.translateNoAiHint" : "overlay.translateFailedHint")
        }
        return switch state.detail {
        case "selection_error": Strings.l("overlay.selectionHint")
        case "copy_failed": Strings.l("overlay.copyFailedHint")
        case "blocked": Strings.l("overlay.blockedHint")
        default: Strings.l("overlay.pasteHint")
        }
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.system(size: 12.5))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 13)
    }

    private var sources: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(state.sources.indices, id: \.self) { index in
                    let source = state.sources[index]
                    Group {
                        if source.lowercased().hasPrefix("https://") {
                            Button { model.open(source) } label: {
                                HStack(spacing: 4) {
                                    Text(source.dropFirst(8)).truncationMode(.middle)
                                    Image(systemName: "arrow.up.right").font(.system(size: 10))
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.tint)
                        } else {
                            Text(source).textSelection(.enabled).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1).help(source).frame(height: 19)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12.5))
        .frame(height: CGFloat(min(state.sources.count, 3)) * 19)
        .padding(.top, 12)
        .accessibilityLabel(Strings.l("overlay.answerSources"))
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
                .font(.system(size: 14, weight: .medium))
                .contentTransition(.opacity)
                .frame(width: 32, height: 32)
                .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(hovering ? .primary : .secondary))
                .background(.primary.opacity(hovering ? 0.07 : 0), in: .rect(cornerRadius: 9))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.09), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// One clock moves the track into the header and opens the shell around the text.
private struct CardFold: ViewModifier, Animatable {
    let origin: Pill.Origin
    private static let surface = Color(hex: "#161619")
    let accent: Color
    let track: Color
    let symbol: String?
    let closing: Bool
    var animatableData: CGFloat

    private func ramp(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
        min(1, max(0, (animatableData - start) / (end - start)))
    }

    func body(content: Content) -> some View {
        let expansion = 1 - pow(1 - animatableData, 3)
        let stretch = 1 - pow(1 - ramp(0, 0.8), 4)
        let outline = Outline(width: origin.width, stretch: stretch, expansion: expansion)
        let reveal = 1 - pow(1 - ramp(0.4, 0.98), 2)
        content
            .opacity(reveal)
            .visualEffect { effect, geometry in
                let rect = outline.bounds(in: geometry.frame(in: .local))
                return effect.offset(x: rect.minX, y: rect.minY + 5 * (1 - reveal))
            }
            .overlay {
                GeometryReader { geometry in
                    let rect = outline.bounds(in: geometry.frame(in: .local))
                    mark(expansion)
                        .offset(x: rect.minX + 16 + 4 * expansion, y: rect.minY + 9 + 10 * expansion)
                }
                .transaction { $0.animation = nil }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .background { Color.panel.overlay { Self.surface.opacity(ramp(0.02, 0.45)) } }
            .clipShape(outline)
            .overlay { outline.stroke(Color.hairline, lineWidth: 1).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.2), radius: 3 + 5 * expansion, y: 2)
            .opacity(closing ? ramp(0, 0.18) : 1)
    }

    private static let peaks: [CGFloat] = [6, 12, 18, 10, 5]

    private func mark(_ expansion: CGFloat) -> some View {
        let swap = symbol == nil ? 0 : ramp(0.2, 0.55)
        let gather = origin.label.isEmpty ? 1 : expansion
        let bar = RoundedRectangle(cornerRadius: 1.2 * gather)
        let tint = ramp(0.1, 0.45)
        return ZStack(alignment: .leading) {
            HStack(spacing: 2 * gather) {
                ForEach(Self.peaks, id: \.self) { height in
                    bar.fill(accent)
                        .overlay { bar.fill(track).opacity(1 - tint) }
                        .frame(width: 9.6 - 7.2 * gather, height: 4 + (height - 4) * gather)
                }
            }
            .opacity(1 - swap)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(symbol == "sparkles" ? accent : .orange)
                    .frame(width: 20)
                    .opacity(swap)
            }
            if !closing, !origin.label.isEmpty, animatableData < 0.25 {
                HStack(spacing: 4) {
                    if origin.thinking { Image(systemName: "sparkles") }
                    Text(origin.label)
                }
                .font(.system(size: 12))
                .foregroundStyle(track)
                .offset(x: 56)
                .opacity(1 - ramp(0, 0.25))
            }
        }
        .frame(height: 20)
        .fixedSize()
    }

    private struct Outline: Shape {
        let width: CGFloat
        let stretch: CGFloat
        let expansion: CGFloat

        func bounds(in rect: CGRect) -> CGRect {
            let w = width + (rect.width - width) * stretch
            let h = 38 + (rect.height - 38) * expansion
            return CGRect(x: rect.midX - w / 2, y: rect.maxY - h, width: w, height: h)
        }

        func path(in rect: CGRect) -> Path {
            RoundedRectangle(cornerRadius: 19 + 3 * expansion, style: .continuous).path(in: bounds(in: rect))
        }
    }
}
