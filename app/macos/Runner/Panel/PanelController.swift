import AppKit
import SwiftUI

/// One frame of the recording panel: the core's `View`, with its colors.
struct PanelState: Decodable, Equatable {
    struct Palette: Decodable, Equatable {
        var bars: [String] = []
        var timer = "#ffffff"
        var progress = "#ffffff"
    }

    struct Appearance: Decodable, Equatable {
        let accentColor: String
        let colorStyle: String
    }

    /// What to show. The core sorts every phase into one of these.
    enum Kind: String, Decodable {
        case hidden, preparing, recording, working, notice, warning, failure, result
    }

    var kind = Kind.hidden
    var phase = "idle"
    var turn: UInt64 = 0
    var action = ""
    var elapsedMs = 0
    /// Until a recording stops by itself.
    var secondsLeft = 0
    var level = 0.0
    var cleanup: Bool?
    /// The AI is at work, not only the speech engine.
    var thinking = false
    var cancelHint = false
    var detail = ""
    var text = ""
    var caption = ""
    var remaining = 0
    var sources: [String] = []
    var showTime = true
    var palette = Palette()
    var appearance: Appearance?

    var isCard: Bool { kind == .failure || kind == .result }
    var inserting: Bool { phase == "inserting" }
}

@MainActor @Observable
final class PanelModel {
    private(set) var state = PanelState()
    /// The latest microphone peaks, oldest first. A silent microphone stays flat.
    private(set) var samples = [Double](repeating: 0, count: 24)
    private(set) var recorded = false
    // The next result starts at the pill’s last measured size.
    @ObservationIgnored var pill = Pill.Origin()
    var overIndicator = false
    var closing = false
    /// Why the last button press did nothing.
    var issue = ""
    private var problem: String?

    func apply(_ next: PanelState) {
        closing = false
        if next.turn != state.turn || next.phase == "idle" {
            recorded = false
            pill = Pill.Origin()
        }
        if next.turn != state.turn || next.phase != state.phase { issue = "" }
        if next.kind == .recording, next.elapsedMs != state.elapsedMs || !recorded {
            let peak = tanh(next.level * 1.7)
            samples = recorded ? samples.dropFirst() + [peak] : Array(repeating: peak, count: samples.count)
            recorded = true
        }
        state = next
    }

    /// Cancel, dismiss or stop the turn on screen.
    func send(_ action: String) {
        request("command", ["action": action, "turn": state.turn], nil)
    }

    func copyResult() {
        request("copy_result", ["turn": state.turn], Strings.l("overlay.copyFailedHint"))
    }

    /// A failed paste stays while the pointer is over it.
    func hover(_ over: Bool) {
        oh_panel("hover_result", "{\"turn\":\(state.turn),\"over\":\(over)}") { oh_free($0) }
    }

    func open(_ link: String) {
        request("open_link", ["url": link], Strings.l("overlay.linkFailed"))
    }

    /// A failure shows as `problem`, or else in the core's own words.
    private func request(_ name: String, _ arguments: [String: Any], _ problem: String?) {
        issue = ""
        self.problem = problem
        let json = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data()
        oh_panel(name, String(decoding: json, as: UTF8.self)) { error in
            guard let error else { return }
            let text = String(cString: error)
            oh_free(error)
            DispatchQueue.main.async {
                let model = PanelController.shared.model
                model.issue = model.problem ?? text
            }
        }
    }
}

/// Floats above everything, including full-screen apps, and never takes the
/// keyboard from the app being dictated into.
private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect, model: PanelModel) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary,
                              .stationary, .ignoresCycle]
        canHide = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        let host = OverlayHost(rootView: OverlayView(model: model))
        host.sizingOptions = []
        contentView = host
    }
}

private extension NSScreen {
    var panelDisplayID: NSNumber? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    }

    /// Prefer the screen containing most of the focused window, then the pointer.
    static func panelScreen(retaining display: NSNumber?) -> NSScreen? {
        let screens = NSScreen.screens
        guard let first = screens.first, screens.count > 1 else { return screens.first }
        if let display, let retained = screens.first(where: { $0.panelDisplayID == display }) {
            return retained
        }
        if var target = focusedWindowFrame() {
            // Accessibility measures down from the top of the primary screen.
            target.origin.y = first.frame.maxY - target.maxY
            var largest: CGFloat = 0
            var best: NSScreen?
            for screen in screens {
                let overlap = screen.frame.intersection(target)
                let area = overlap.width * overlap.height
                if area > largest { largest = area; best = screen }
            }
            if let best { return best }
        }
        let pointer = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(pointer) } ?? first
    }

    private static func focusedWindowFrame() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication, AXIsProcessTrusted() else { return nil }
        let owner = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(owner, 0.18)
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        guard let focused = attribute(owner, kAXFocusedWindowAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let window = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 0.18)
        var frame = CGRect.zero
        guard let position = attribute(window, kAXPositionAttribute),
              let size = attribute(window, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
}

private final class OverlayHost<Content: View>: NSHostingView<Content> {
    // The app is never active while dictating, so the first click must count.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class PanelController: NSObject {
    static let shared = PanelController()

    /// One size for every state to avoid flicker when the content changes.
    static let size = CGSize(width: 470, height: 360)
    static let buttonSize: CGFloat = 26

    let model = PanelModel()
    private var window: OverlayPanel?
    private var display: NSNumber?
    private var refresh: Task<Void, Never>?
    private var indicator = CGRect.zero
    private var localMovement: Any?
    private var globalMovement: Any?

    private override init() {
        super.init()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(displayChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func spaceChanged(_ note: Notification) {
        guard let window, !model.closing else { return }
        // An ordered-in window can still be stranded on the previous desktop.
        if window.isOnActiveSpace {
            window.orderFrontRegardless()
        } else {
            closePanel()
            show()
        }
    }

    @objc private func displayChanged(_ note: Notification) {
        guard model.state.kind != .hidden, !model.closing else { return }
        // Display geometry settles over several notifications after wake.
        refresh?.cancel()
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, !model.closing else { return }
            show()
        }
    }

    private func show() {
        guard let screen = NSScreen.panelScreen(retaining: display) else {
            closePanel()
            return
        }
        display = screen.panelDisplayID
        let work = screen.visibleFrame
        let frame = NSRect(x: work.midX - Self.size.width / 2, y: work.minY + 18,
                           width: Self.size.width, height: min(Self.size.height, max(1, work.height - 18)))
        if let window {
            window.setFrame(frame, display: true, animate: false)
        } else {
            window = OverlayPanel(frame: frame, model: model)
        }
        trackPointer()
        window?.orderFrontRegardless()
    }

    private func closePanel() {
        stopTracking()
        indicator = .zero
        window?.close()
        window = nil
    }

    private func endTurn() {
        refresh?.cancel()
        refresh = nil
        closePanel()
        display = nil
    }

    private func stopTracking() {
        if let localMovement { NSEvent.removeMonitor(localMovement) }
        if let globalMovement { NSEvent.removeMonitor(globalMovement) }
        localMovement = nil
        globalMovement = nil
        model.overIndicator = false
    }

    func positionIndicator(_ frame: CGRect) {
        indicator = frame
        updatePointer()
    }

    // A click-through window doesn't get SwiftUI hover events. Watch motion
    // in both Offhand and other apps, only while the pill has controls.
    private func trackPointer() {
        guard let window else { return }
        let state = model.state
        if state.isCard || state.inserting {
            stopTracking()
            window.ignoresMouseEvents = !state.isCard
            return
        }
        if localMovement == nil {
            let motion: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseUp]
            localMovement = NSEvent.addLocalMonitorForEvents(matching: motion) { [weak self] event in
                self?.updatePointer()
                return event
            }
            globalMovement = NSEvent.addGlobalMonitorForEvents(matching: motion) { [weak self] _ in
                self?.updatePointer()
            }
        }
        updatePointer()
    }

    private func updatePointer() {
        guard localMovement != nil, let window, let host = window.contentView else { return }
        let point = host.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let over = indicator.contains(point)
        if model.overIndicator != over { model.overIndicator = over }
        // Only the two circles accept a mouse-down, not the gaps or corners.
        let radius = Self.buttonSize / 2
        func onButton(at x: CGFloat) -> Bool {
            let dx = point.x - x, dy = point.y - indicator.midY
            return dx * dx + dy * dy <= radius * radius
        }
        let interactive = over && (onButton(at: indicator.minX + radius)
            || (model.state.kind == .recording && onButton(at: indicator.maxX - radius)))
        let ignore = !interactive
        if window.ignoresMouseEvents != ignore { window.ignoresMouseEvents = ignore }
    }

    func present(_ state: PanelState) {
        let turn = model.state.turn, card = model.state.isCard
        guard state.turn >= turn else { return }
        if state.phase == "idle", card || model.state.inserting, window != nil, state.turn == turn,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard !model.closing else { return }
            let exit = card
                ? Animation.timingCurve(0.19, 0.66, 0.35, 1, duration: 0.2)
                : .easeOut(duration: 0.115)
            withAnimation(exit, completionCriteria: .removed) {
                model.closing = true
            } completion: {
                guard self.model.closing, self.model.state.turn == turn else { return }
                self.endTurn()
                self.model.apply(state)
            }
            return
        }
        let start = state.turn != turn || model.state.kind == .hidden
        let changed = state.kind != model.state.kind || state.inserting != model.state.inserting
        if state.turn != turn || state.kind == .hidden { endTurn() }
        model.apply(state)
        guard state.kind != .hidden else { return }
        if start {
            show()
        } else if changed {
            trackPointer()
        }
    }
}
