import Cocoa
import FlutterMacOS

@main
@MainActor
class AppDelegate: FlutterAppDelegate {
    private static let showRequest = Notification.Name("\(Bundle.main.bundleIdentifier!).show")
    private var status: NSStatusItem?

    /// The nib loads the window before the app finishes launching, so this is
    /// the first code that runs.
    override init() {
        super.init()
        yieldToRunningCopy()
    }

    override func applicationDidFinishLaunching(_ notification: Notification) {
        let start: Core.Start = window.start
        buildMenus()
        DistributedNotificationCenter.default().addObserver(
            forName: Self.showRequest, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.window.reveal() } }
        if start.mayHide, start.startHidden || openedAtLogin {
            NSApp.setActivationPolicy(.accessory)
        } else {
            window.reveal()
        }
        DispatchQueue.global().async { LoginItem.replaceAgent() }
    }

    private var window: MainFlutterWindow { mainFlutterWindow as! MainFlutterWindow }

    /// Closing the window leaves dictation running, without a Dock icon.
    override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.reveal()
        return false
    }

    /// Flutter answers "cancel" while it asks the Dart side, and quits later. A
    /// logout would take that for a refusal and stop.
    override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }

    override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Two copies must not open one profile. The later one shows the window of
    /// the first and leaves.
    private func yieldToRunningCopy() {
        let own = NSRunningApplication.current
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!)
        // Process numbers start over, so they only settle a simultaneous start.
        guard copies.contains(where: {
            $0 != own && !$0.isTerminated
                && ($0.isFinishedLaunching || $0.processIdentifier < own.processIdentifier)
        }) else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Self.showRequest, object: nil, deliverImmediately: true)
        exit(0)
    }

    private var openedAtLogin: Bool {
        // From the launch agent that `LoginItem` replaces.
        if CommandLine.arguments.contains("--background") { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    // MARK: Menus

    /// Runs again whenever the interface language changes.
    func buildMenus() {
        let t = Strings.t
        let app = menu("Offhand", [
            item(t("About Offhand", "关于 Offhand"), #selector(showAbout)),
            .separator(),
            item(t("Settings…", "设置…"), #selector(showSettings), ","),
            .separator(),
            services(),
            .separator(),
            item(t("Hide Offhand", "隐藏 Offhand"), #selector(NSApplication.hide), "h"),
            item(t("Hide Others", "隐藏其他"), #selector(NSApplication.hideOtherApplications), "h",
                 [.command, .option]),
            item(t("Show All", "全部显示"), #selector(NSApplication.unhideAllApplications)),
            .separator(),
            item(t("Quit Offhand", "退出 Offhand"), #selector(NSApplication.terminate), "q"),
        ])
        let edit = menu(t("Edit", "编辑"), [
            item(t("Undo", "撤销"), Selector(("undo:")), "z"),
            item(t("Redo", "重做"), Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item(t("Cut", "剪切"), #selector(NSText.cut), "x"),
            item(t("Copy", "拷贝"), #selector(NSText.copy(_:)), "c"),
            item(t("Paste", "粘贴"), #selector(NSText.paste), "v"),
            item(t("Select All", "全选"), #selector(NSText.selectAll), "a"),
        ])
        let windows = menu(t("Window", "窗口"), [
            item(t("Minimize", "最小化"), #selector(NSWindow.performMiniaturize), "m"),
            item(t("Zoom", "缩放"), #selector(NSWindow.performZoom)),
            .separator(),
            item(t("Close Window", "关闭窗口"), #selector(NSWindow.performClose), "w"),
        ])
        let main = NSMenu()
        for submenu in [app, edit, windows] {
            let holder = NSMenuItem()
            holder.submenu = submenu
            main.addItem(holder)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = windows

        if status == nil {
            status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            let icon = NSImage(named: "tray-template")
            icon?.size = NSSize(width: 18, height: 18)
            icon?.isTemplate = true
            status?.button?.image = icon
            status?.button?.setAccessibilityLabel("Offhand")
            status?.button?.toolTip = "Offhand"
        }
        status?.menu = menu("Offhand", [
            item(t("Open Offhand", "打开 Offhand"), #selector(showWindow)),
            item(t("Start / stop dictation", "开始或停止听写"), #selector(toggleDictation)),
            item(t("Toggle default AI cleanup", "切换默认 AI 整理"), #selector(toggleCleanup)),
            item(t("Quit", "退出"), #selector(NSApplication.terminate)),
        ])
    }

    private func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        return menu
    }

    private func item(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        // Everything else goes to whatever has the focus, or to the app.
        item.target = responds(to: action) ? self : nil
        return item
    }

    private func services() -> NSMenuItem {
        let item = NSMenuItem(title: Strings.t("Services", "服务"), action: nil, keyEquivalent: "")
        item.submenu = NSMenu()
        NSApp.servicesMenu = item.submenu
        return item
    }

    @objc private func showWindow() { window.reveal() }
    @objc private func showAbout() { window.reveal(page: "about") }
    @objc private func showSettings() { window.reveal(page: "general") }
    @objc private func toggleDictation() { oh_command("toggle") }
    @objc private func toggleCleanup() { oh_command("toggle-default-ai") }
}
