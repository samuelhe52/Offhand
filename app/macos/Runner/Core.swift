import AppKit
import ServiceManagement

/// The Rust core, as the native half of the app sees it.
enum Core {
    struct Start: Decodable {
        var error: String?
        var chinese = false
        var mayHide = false
        var startHidden = false

        enum CodingKeys: CodingKey { case error, chinese, mayHide, startHidden }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            error = try values.decodeIfPresent(String.self, forKey: .error)
            chinese = try values.decodeIfPresent(Bool.self, forKey: .chinese) ?? false
            mayHide = try values.decodeIfPresent(Bool.self, forKey: .mayHide) ?? false
            startHidden = try values.decodeIfPresent(Bool.self, forKey: .startHidden) ?? false
        }
    }

    /// Opens the profile and starts everything behind the interface. Dart calls
    /// the core as soon as the window loads, so this has to come first.
    @MainActor static func open() -> Start {
        let folder = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier!)
        let start = decode(Start.self, from: oh_open(folder.path(percentEncoded: false), shell))!
        if let error = start.error {
            let alert = NSAlert()
            alert.messageText = "Offhand could not open"
            alert.informativeText = error
            alert.runModal()
            exit(1)
        }
        Strings.load(chinese: start.chinese)
        return start
    }

    static func decode<T: Decodable>(_ type: T.Type, from json: UnsafeMutablePointer<CChar>?) -> T? {
        guard let json else { return nil }
        defer { oh_free(json) }
        return try? JSONDecoder().decode(type, from: Data(bytes: json, count: strlen(json)))
    }

    // What the core asks of the Mac. These can be called from any thread.
    private static let shell = OhShell(
        present: { json in
            guard let json, let state = try? JSONDecoder().decode(
                PanelState.self, from: Data(bytes: json, count: strlen(json))) else { return }
            DispatchQueue.main.async { PanelController.shared.present(state) }
        },
        localize: { chinese in
            DispatchQueue.main.async {
                Strings.load(chinese: chinese)
                (NSApp.delegate as? AppDelegate)?.buildMenus()
            }
        },
        copy: { text in
            guard let text else { return false }
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(String(cString: text), forType: .string)
        },
        open_url: { url in
            guard let url, let url = URL(string: String(cString: url)) else { return false }
            return NSWorkspace.shared.open(url)
        },
        open_path: { path in
            guard let path else { return false }
            return NSWorkspace.shared.open(URL(filePath: String(cString: path)))
        },
        reveal: { path in
            guard let path else { return false }
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: String(cString: path))])
            return true
        },
        opens_at_login: { SMAppService.mainApp.status == .enabled },
        set_open_at_login: { on in
            let login = SMAppService.mainApp
            do {
                if on { try login.register() } else { try login.unregister() }
            } catch {
                return false
            }
            // Once turned off in System Settings, it can only be allowed there.
            if on, login.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            return (login.status == .enabled) == on
        })
}

/// The interface's text, shared with the Flutter pages.
@MainActor
enum Strings {
    private(set) static var chinese = false
    private static var table: [String: String] = [:]

    static func load(chinese: Bool) {
        self.chinese = chinese
        table = Core.decode([String: String].self, from: oh_strings(chinese)) ?? [:]
    }

    static func l(_ key: String, _ values: [String: String] = [:]) -> String {
        values.reduce(table[key] ?? key) { text, value in
            text.replacingOccurrences(of: "{\(value.key)}", with: value.value)
        }
    }

    static func t(_ english: String, _ chinese: String) -> String { self.chinese ? chinese : english }
}
