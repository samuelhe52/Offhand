import Carbon
import Cocoa
import FlutterMacOS
import SwiftUI

class MainFlutterWindow: NSWindow, NSWindowDelegate {
    private(set) var start: Core.Start!
    private var channel: FlutterMethodChannel?
    private var player: Player?
    /// The page a menu asked for before the Flutter side was listening.
    private var requestedPage: String?

    override func awakeFromNib() {
        start = Core.open()
        let flutter = FlutterViewController()
        // The sidebar shows the system's own blurred material through Flutter.
        flutter.backgroundColor = .clear
        let backdrop = NSVisualEffectView()
        backdrop.material = .sidebar
        backdrop.blendingMode = .behindWindow

        let root = NSViewController()
        root.view = backdrop
        root.addChild(flutter)
        flutter.view.frame = backdrop.bounds
        flutter.view.autoresizingMask = [.width, .height]
        backdrop.addSubview(flutter.view)
        contentViewController = root

        title = "Offhand"
        styleMask.insert(.fullSizeContentView)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isReleasedWhenClosed = false
        delegate = self
        minSize = NSSize(width: 800, height: 600)
        setContentSize(NSSize(width: 1120, height: 768))
        center()
        setFrameAutosaveName("main")

        RegisterGeneratedPlugins(registry: flutter)
        Files.register(with: flutter.engine.binaryMessenger, window: self)
        player = Player(messenger: flutter.engine.binaryMessenger)
        channel = FlutterMethodChannel(name: "offhand/window", binaryMessenger: flutter.engine.binaryMessenger)
        channel?.setMethodCallHandler { [weak self] call, result in
            switch call.method {
            // The material and the title bar follow the theme chosen in the app.
            case "appearance":
                switch call.arguments as? String {
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                default: NSApp.appearance = nil
                }
                result(nil)
            case "color":
                self?.pickColor(call.arguments as? String)
                result(nil)
            case "free":
                let ends = call.arguments as? [Double] ?? []
                self?.freeSpace = stride(from: 0, to: ends.count - 1, by: 2).compactMap {
                    ends[$0] <= ends[$0 + 1] ? ends[$0]...ends[$0 + 1] : nil
                }
                result(nil)
            case "still":
                result(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            case "page":
                result(self?.requestedPage)
                self?.requestedPage = nil
            default: result(FlutterMethodNotImplemented)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(timeZoneChanged),
            name: .NSSystemTimeZoneDidChange, object: nil)
        super.awakeFromNib()
    }

    @objc private func timeZoneChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.channel?.invokeMethod("timeChanged", arguments: nil)
        }
    }

    @objc private func displayOptionsChanged() {
        channel?.invokeMethod("still", arguments: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    /// Flutter starts the first time the window shows, so an app that stays in
    /// the menu bar never loads it.
    func reveal(page: String? = nil) {
        NSApp.setActivationPolicy(.regular)
        if let page {
            if hasShown { channel?.invokeMethod("page", arguments: page) } else { requestedPage = page }
        }
        hasShown = true
        if isMiniaturized { deminiaturize(nil) }
        makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var hasShown = false
    private var hidesAfterFullScreen = false

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Hidden from full screen, a window leaves an empty black space behind.
        if styleMask.contains(.fullScreen) {
            hidesAfterFullScreen = true
            toggleFullScreen(nil)
        } else {
            hide()
        }
        return false
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if hidesAfterFullScreen { hide() }
        hidesAfterFullScreen = false
    }

    private func hide() {
        pickColor(nil)
        orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    /// The page pauses shortcuts while it records a new one. Leaving the window
    /// must always give them back.
    func windowDidResignKey(_ notification: Notification) {
        oh_pause_shortcuts(false)
        // Spotlight and other launchers take the keyboard while this app stays
        // active, which Flutter does not report.
        channel?.invokeMethod("focus", arguments: false)
    }

    func windowDidBecomeKey(_ notification: Notification) { channel?.invokeMethod("focus", arguments: true) }

    /// Shows the system's color panel on one color, or closes it.
    private func pickColor(_ hex: String?) {
        guard let hex else {
            if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
            return
        }
        let panel = NSColorPanel.shared
        // Setting the color would report it as a choice.
        panel.setTarget(nil)
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = NSColor(Color(hex: hex))
        panel.setAction(#selector(colorChanged))
        panel.setTarget(self)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func colorChanged(_ panel: NSColorPanel) {
        guard let color = panel.color.usingColorSpace(.sRGB) else { return }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent]
        let hex = parts.map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
        channel?.invokeMethod("color", arguments: "#" + hex)
    }

    private var swallowMouseUp = false

    /// Flutter covers the hidden title bar, so AppKit answers a double click
    /// there only sometimes. Taking it here follows the system setting instead.
    override func sendEvent(_ event: NSEvent) {
        // Flutter ignores the Fn key, which can be a shortcut on its own.
        if event.type == .flagsChanged, event.keyCode == kVK_Function {
            channel?.invokeMethod("fn", arguments: event.modifierFlags.contains(.function))
        }
        if event.type == .leftMouseDown { swallowMouseUp = false }
        if event.type == .leftMouseUp, swallowMouseUp {
            swallowMouseUp = false
            return
        }
        guard event.type == .leftMouseDown, event.clickCount == 2, inTitleBar(event.locationInWindow) else {
            return super.sendEvent(event)
        }
        swallowMouseUp = true
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "None": break
        case "Minimize": miniaturize(nil)
        default: zoom(nil)
        }
    }

    /// The parts of the title bar without a control of the page, whose buttons
    /// and fields reach into it.
    private var freeSpace: [ClosedRange<Double>] = []

    private func inTitleBar(_ point: NSPoint) -> Bool {
        guard !styleMask.contains(.fullScreen), point.y >= contentLayoutRect.maxY,
              let button = standardWindowButton(.zoomButton) else { return false }
        return point.x > button.convert(button.bounds, to: nil).maxX && freeSpace.contains { $0.contains(point.x) }
    }
}
