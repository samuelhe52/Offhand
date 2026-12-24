import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

/// The system's open and save dialogs, as sheets on the window.
@MainActor
enum Files {
    static func register(with messenger: FlutterBinaryMessenger, window: NSWindow) {
        let channel = FlutterMethodChannel(name: "offhand/files", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak window] call, result in
            guard let window, let arguments = call.arguments as? [String: Any] else { return result(nil) }
            let types = (arguments["extensions"] as? [String] ?? []).compactMap { UTType(filenameExtension: $0) }
            switch call.method {
            case "open":
                let panel = NSOpenPanel()
                panel.message = arguments["title"] as? String
                panel.allowedContentTypes = types
                panel.allowsMultipleSelection = arguments["multiple"] as? Bool ?? false
                panel.canChooseDirectories = arguments["folder"] as? Bool ?? false
                panel.canChooseFiles = !panel.canChooseDirectories
                panel.canCreateDirectories = panel.canChooseDirectories
                panel.beginSheetModal(for: window) { answer in
                    // `path(percentEncoded:)` ends a folder in a slash, unlike the core.
                    result(answer == .OK ? panel.urls.map(\.path) : [])
                }
            case "save":
                let panel = NSSavePanel()
                panel.message = arguments["title"] as? String
                panel.nameFieldStringValue = arguments["name"] as? String ?? ""
                panel.allowedContentTypes = types
                panel.beginSheetModal(for: window) { answer in
                    result(answer == .OK ? panel.url?.path(percentEncoded: false) : nil)
                }
            default: result(FlutterMethodNotImplemented)
            }
        }
    }
}
