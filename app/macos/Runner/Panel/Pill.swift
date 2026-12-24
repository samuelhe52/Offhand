import SwiftUI

/// The recording pill.
struct Pill: View {
    let state: PanelState
    let samples: [Double]
    let recorded: Bool

    static let morph = Animation.spring(response: 0.39, dampingFraction: 0.76)
    private static let slide = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.26)

    /// Old content goes at once. Only the bars that fold into the track stay.
    private static let cut = AnyTransition.identity

    @State private var width: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cleaning: Bool { state.phase == "recording" && state.cleanup == true }
    private var progress: Color { Color(hex: state.palette.progress) }

    var body: some View {
        ZStack(alignment: .leading) {
            content
                .fixedSize()
                // Follow the content's natural width, never the animated shell's,
                // so a new phase can take over in the middle of a spring.
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { natural in
                    if width == nil || reduceMotion {
                        width = natural
                    } else {
                        withAnimation(Self.morph) { width = natural }
                    }
                }
            if state.isWorking, recorded, !reduceMotion {
                FoldingBars(colors: bars, samples: samples).transition(Self.cut)
            }
        }
        .frame(width: width, height: 20, alignment: .leading)
        .padding(.leading, cleaning ? 36 : 16)
        .padding(.trailing, 16)
        .padding(.vertical, 9)
        .overlay(alignment: .leading) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(progress)
                .opacity(cleaning ? 1 : 0)
                .scaleEffect(cleaning ? 1 : 0.45)
                .rotationEffect(.degrees(cleaning ? 0 : -20))
                .offset(x: cleaning ? 15 : 1)
        }
        .background(Color.panel)
        .clipShape(.capsule)
        .overlay { Capsule().strokeBorder(Color.hairline) }
        .shadow(color: .black.opacity(0.2), radius: 3, y: 2)
        .animation(reduceMotion ? nil : Self.slide, value: cleaning)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    @ViewBuilder private var content: some View {
        switch state.phase {
        case "preparing":
            Waiting().transition(Self.cut)
        case "recording":
            HStack(spacing: 6) {
                Bars(colors: bars, samples: samples)
                if state.showTime {
                    Text(left > 60
                        ? "\(state.elapsedMs / 1000)s"
                        : Strings.l("recording.remainingSeconds", ["seconds": String(left)]))
                        .font(.system(size: 12, weight: left > 60 ? .regular : .semibold, design: .monospaced))
                        .foregroundStyle(Color(hex: left > 60 ? state.palette.timer : left > 10 ? "#fbbf24" : "#fb923c"))
                }
            }
            .modifier(Reveal())
            .transition(Self.cut)
        case "processing", "grace":
            HStack(spacing: 4) {
                Track(color: progress, estimate: estimate).padding(.trailing, 4)
                if sparkle { Glint() }
                Text(label).contentTransition(.opacity)
            }
            .font(.system(size: 12))
            .foregroundStyle(progress)
            .modifier(Reveal(delay: recorded ? 0.17 : 0.05))
            .transition(Self.cut)
        default:
            Text(label)
                .font(.system(size: 12, weight: warning ? .semibold : .regular))
                .foregroundStyle(warning ? Color(hex: "#f87171") : .white)
                .modifier(Reveal(delay: 0.05))
                .transition(Self.cut)
        }
    }

    /// A recording stops by itself after five minutes.
    private var left: Int { max(0, 300 - state.elapsedMs / 1000) }

    /// The countdown is wider than the timer, so it takes the place of some bars.
    private var bars: [String] {
        let all = state.palette.bars
        return state.showTime && left <= 60 ? Array(all.prefix(all.count * 2 / 3)) : all
    }

    private var sparkle: Bool { state.phase == "processing" && (state.detail == "ai" || state.action != "dictate") }

    private var warning: Bool { ["muted", "interrupted"].contains(state.phase) }

    private var label: String {
        switch state.phase {
        case "preparing": Strings.t("Preparing", "准备中")
        case "recording": Strings.l("overlay.listening")
        case "processing" where state.action == "ask": Strings.l("overlay.asking")
        case "processing" where state.action == "translate": Strings.l("overlay.translating")
        case "processing": Strings.l(state.detail == "ai" ? "overlay.processingAi" : "overlay.processing")
        case "grace" where state.remaining > 0:
            Strings.l("overlay.awaitingLateResult") + " · "
                + Strings.l("recording.remainingSeconds", ["seconds": String(state.remaining)])
        case "grace": Strings.l("overlay.awaitingLateResult")
        case "muted": Strings.l("overlay.warnMicMuted")
        case "empty": Strings.l("overlay.toastNoText")
        case "interrupted": Strings.t("Recording interrupted", "录音已中断")
        default: ""
        }
    }

    /// How long the work usually takes, from how long the recording was.
    private var estimate: Double {
        switch state.elapsedMs / 1000 {
        case ...5: 2
        case ...15: 3
        case ...30: 4
        case ...60: 5
        case let seconds: Double(min(13, 3 + (seconds + 59) / 60 * 2))
        }
    }
}

private struct Bars: View {
    let colors: [String]
    let samples: [Double]
    var flat = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(colors.indices, id: \.self) { index in
                let height = flat ? 4 : height(index)
                Capsule()
                    .fill(Color(hex: colors[index]))
                    .frame(width: 2.5, height: height)
                    .opacity(0.7 + height / 60)
            }
        }
        .frame(height: 20)
        .animation(flat ? nil : .easeOut(duration: 0.05), value: samples)
    }

    private func height(_ index: Int) -> CGFloat {
        let count = colors.count
        let sample = samples[samples.count - count + index]
        let taper = 1 - 0.15 * abs(2 * Double(index) / Double(max(count - 1, 1)) - 1)
        return max(3, 18 * sample * taper)
    }
}

/// The last peaks flatten and squeeze into the progress track that replaces them.
private struct FoldingBars: View {
    let colors: [String]
    let samples: [Double]
    @State private var flat = false
    @State private var squeezed = false
    @State private var gone = false

    var body: some View {
        Bars(colors: colors, samples: samples, flat: flat)
            .scaleEffect(x: squeezed ? Track.width / (Double(colors.count) * 4.5 - 2) : 1, anchor: .leading)
            .opacity(gone ? 0 : 1)
            .onAppear {
                withAnimation(.easeOut(duration: 0.2)) { flat = true }
                withAnimation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.21)) { squeezed = true }
                withAnimation(.linear(duration: 0.11).delay(0.21)) { gone = true }
            }
    }
}

/// Fills to 86% over the estimate, then creeps, with a sheen once it is late.
private struct Track: View {
    static let width = 48.0
    let color: Color
    let estimate: Double

    @State private var started = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let filling = UnitCurve.bezier(
        startControlPoint: .init(x: 0.25, y: 0.6), endControlPoint: .init(x: 0.3, y: 1))
    private static let creeping = UnitCurve.bezier(
        startControlPoint: .init(x: 0.1, y: 0.6), endControlPoint: .init(x: 0.3, y: 1))

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { time in
            let elapsed = time.date.timeIntervalSince(started)
            let late = max(0, elapsed - estimate)
            let fill = reduceMotion ? 0.86
                : 0.86 * Self.filling.value(at: min(elapsed / estimate, 1))
                    * (1 + 0.15 * Self.creeping.value(at: min(late / 45, 1)))
            let sheen = (late / 1.6).truncatingRemainder(dividingBy: 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.hairline)
                Capsule().fill(color).frame(width: Self.width * fill)
                if late > 0 {
                    LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.width * 0.4)
                        .offset(x: Self.width * 0.4 * (UnitCurve.easeInOut.value(at: sheen) * 3.5 - 1))
                }
            }
        }
        .frame(width: Self.width, height: 4)
        .clipShape(.capsule)
    }
}

private struct Waiting: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { time in
            HStack(spacing: 3) {
                ForEach(0..<3) { index in
                    let turn = (time.date.timeIntervalSinceReferenceDate - Double(index) * 0.11) / 0.8
                    let pulse = 0.5 - 0.5 * cos(turn * 2 * .pi)
                    Circle()
                        .fill(Color(white: 0.6))
                        .frame(width: 3, height: 3)
                        .opacity(0.32 + 0.5 * pulse)
                        .scaleEffect(0.86 + 0.14 * pulse)
                }
            }
        }
        .frame(width: 16)
    }
}

private struct Glint: View {
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 12, weight: .semibold))
            .opacity(dim ? 0.55 : 1)
            .scaleEffect(dim ? 0.8 : 1)
            .rotationEffect(.degrees(dim ? 18 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true }
            }
    }
}
