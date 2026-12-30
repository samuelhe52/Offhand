import SwiftUI

extension Color {
    static let panel = Color(red: 11 / 255, green: 11 / 255, blue: 12 / 255)
    static let hairline = Color.white.opacity(0.1)
    static let quiet = Color(white: 0.6)

    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0xffffff
        self.init(
            red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
            blue: Double(value & 255) / 255)
    }
}

/// Fades and sharpens in once, when the view first appears.
struct Reveal: ViewModifier {
    var delay = 0.0
    var blur = 3.0
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .blur(radius: shown || reduceMotion ? 0 : blur)
            .onAppear { withAnimation(.easeOut(duration: 0.15).delay(delay)) { shown = true } }
    }
}

private struct Appear: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduceMotion ? 1 : 0.94, anchor: .bottom)
            .opacity(shown || reduceMotion ? 1 : 0.4)
            .onAppear { withAnimation(.snappy(duration: 0.18)) { shown = true } }
    }
}

struct OverlayView: View {
    let model: PanelModel

    var body: some View {
        let state = model.state
        VStack(spacing: 5) {
            Spacer(minLength: 0)
            if state.kind == .hidden {
                EmptyView()
            } else if state.isCard {
                ResultCard(model: model, state: state, origin: model.pill)
                    // Before the spacer, so a long answer gets all the height.
                    .layoutPriority(1)
                    .id("\(state.turn)-\(state.phase)")
            } else {
                Indicator(model: model, state: state)
                    .foregroundStyle(.white)
                    .modifier(Appear())
                    .opacity(model.closing ? 0 : 1)
                    .scaleEffect(model.closing ? 0.94 : 1, anchor: .bottom)
                    .id(state.turn)
            }
        }
        .padding([.horizontal, .bottom], 8)
        .frame(width: PanelController.size.width, height: PanelController.size.height)
    }
}

/// Why the last button press did nothing.
private struct Issue: View {
    let text: String

    var body: some View {
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: "#fca5a5"))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.panel, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline) }
                .layoutPriority(2)
        }
    }
}

private struct Indicator: View {
    let model: PanelModel
    // A disappearing pill can still be measured as the next phase arrives.
    let state: PanelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mode: String? {
        if state.cancelHint { return Strings.l("overlay.cancelHint") }
        guard state.kind == .recording || state.kind == .working else { return nil }
        return switch state.action {
        case "ask": Strings.l("overlay.modeAsk")
        case "translate": target
        default: nil
        }
    }

    private var target: String {
        let locale = Locale(identifier: Strings.chinese ? "zh-Hans" : "en")
        guard let language = locale.localizedString(forIdentifier: state.detail)
        else { return Strings.l("voiceActions.translate.title") }
        return Strings.l("overlay.modeTranslate", ["language": language])
    }

    var body: some View {
        let hovering = model.overIndicator
        let recording = state.kind == .recording
        let cleaning = recording && state.cleanup == true
        let notice = state.kind == .notice || state.kind == .warning
        HStack(spacing: 4) {
            RoundButton(symbol: "xmark", label: Strings.l(notice ? "window.close" : "common.cancel")) {
                model.send(notice ? "dismiss" : "cancel")
            }
            .opacity(hovering && !state.inserting ? 1 : 0)
            .disabled(state.inserting)
            Pill(
                state: state, samples: model.samples, recorded: model.recorded, cleaning: cleaning,
                thinking: state.inserting ? model.pill.thinking : state.thinking
            ) { model.pill = $0 }
            RoundButton(symbol: "stop.fill", label: Strings.l("overlay.stop")) { model.send("stop") }
                .opacity(hovering && recording ? 1 : 0)
                .disabled(!recording)
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
            PanelController.shared.positionIndicator(frame)
        }
        .animation(.easeOut(duration: 0.09), value: hovering)
        // Hung above the pill rather than stacked with it, so that captions
        // coming and going can never move the pill.
        .overlay(alignment: .top) {
            VStack(spacing: 5) {
                Issue(text: model.issue)
                if let mode {
                    Group {
                        if state.cancelHint {
                            Text(mode)
                        } else {
                            Label(mode, systemImage: "sparkles")
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Color.panel, in: .capsule)
                    .overlay { Capsule().strokeBorder(Color.hairline) }
                    .modifier(Reveal())
                    .id(state.cancelHint)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                }
                if recording, !state.caption.isEmpty {
                    Caption(text: state.caption)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                }
            }
            .fixedSize()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: state.cancelHint)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: state.caption.isEmpty)
            .alignmentGuide(.top) { $0[.bottom] + 5 }
        }
        // Animate the centering too, or the whole row jumps half the icon's width.
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: cleaning)
    }
}

private struct RoundButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: PanelController.buttonSize, height: PanelController.buttonSize)
                .background(hovering ? Color(white: 0.22) : .panel, in: .circle)
                .overlay { Circle().strokeBorder(Color.hairline) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// As narrow as its text, and never taller than three lines. Frames cannot do
/// both: they measure the height before the text wraps.
private struct LastLines: Layout {
    private static let wrapped = ProposedViewSize(width: 400, height: nil)

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(Self.wrapped)
        return CGSize(width: size.width, height: min(size.height, 66))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading, proposal: Self.wrapped)
    }
}

/// Live captions. Shows the last three lines, newest at the bottom.
private struct Caption: View {
    let text: String

    var body: some View {
        VStack(spacing: 4) {
            Text(Strings.l("overlay.liveCaption")).font(.system(size: 10, weight: .medium)).tracking(1.8).foregroundStyle(Color.quiet)
            TimelineView(.animation(minimumInterval: 1 / 30)) { time in
                let blink = 0.5 + 0.5 * cos(time.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.1)
                LastLines {
                    (Text(text) + Text("▏").foregroundStyle(.white.opacity(blink)))
                        .font(.system(size: 14))
                        .lineSpacing(6)
                }
                .clipped()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(Color.panel, in: .rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline) }
        .overlay(alignment: .bottom) {
            Path { path in
                path.addLines([.zero, CGPoint(x: 14, y: 0), CGPoint(x: 7, y: 7)])
            }
            .fill(Color.panel)
            .frame(width: 14, height: 7)
            .offset(y: 6)
        }
    }
}
