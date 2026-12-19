import AppKit

let staged = CommandLine.arguments[1]
let destination = CommandLine.arguments[2]
let identifier = CommandLine.arguments[3]
let replacing = FileManager.default.fileExists(atPath: destination)

func fail(_ message: String, replaced: Bool = false) -> Never {
    fputs("\(message)\n", stderr)
    exit(replaced ? 1 : 2)
}

func running() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
}

func waitUntil(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(15)
    while !condition() {
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    return true
}

let copies = running()
if let app = copies.first {
    guard copies.count == 1, app.bundleURL?.path == destination else {
        fail("Quit other copies of SayIt Local before installing.")
    }
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]],
          !windows.contains(where: {
              $0[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier &&
              $0[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue
          }) else { fail("Finish the current dictation or close the overlay before installing.") }
    guard app.terminate(), waitUntil({ app.isTerminated }) else { fail("SayIt did not quit.") }
}

// Keep the previous bundle in staging until the new process finishes launching.
if replacing {
    guard renamex_np(staged, destination, UInt32(RENAME_SWAP)) == 0 else { fail("Could not exchange app bundles.") }
} else {
    guard renamex_np(staged, destination, UInt32(RENAME_EXCL)) == 0 else { fail("Could not install app.") }
}
let launch = Process()
launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
launch.arguments = [destination]
try launch.run()
launch.waitUntilExit()
guard launch.terminationStatus == 0, waitUntil({
    running().contains { $0.bundleURL?.path == destination && $0.isFinishedLaunching }
}) else { fail("Could not confirm launch. Check the installed app before removing the staging directory.", replaced: true) }
print("Launched \(destination)")
