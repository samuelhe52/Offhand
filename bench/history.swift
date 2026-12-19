// macOS accessibility helper for the isolated profiles in compare.py.
import AppKit
import ApplicationServices

if CommandLine.arguments[1] == "guard" {
    let id = CommandLine.arguments[2]
    if !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
        FileHandle.standardError.write(Data("Quit \(id) before benchmarking\n".utf8))
        exit(1)
    }
    exit(0)
}
let pid = pid_t(CommandLine.arguments[1])!
let app = AXUIElementCreateApplication(pid)
func get(_ item: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
    return value
}
func button(_ element: AXUIElement, _ label: String, _ index: inout Int) -> AXUIElement? {
    let role = get(element, "AXRole") as? String
    if role == "AXButton" || role == "AXLink" {
        if ["AXTitle", "AXDescription", "AXValue"].contains(where: {get(element, $0) as? String == label}) {
            if index == 0 { return element }
            index -= 1
        }
    }
    for child in (get(element,"AXChildren") as? [AXUIElement]) ?? [] {
        if let found = button(child, label, &index) { return found }
    }
    return nil
}
func waitButton(_ label: String, _ position: Int = 0, timeout: TimeInterval = 15) -> AXUIElement {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        var index = position
        for window in (get(app, "AXWindows") as? [AXUIElement]) ?? [] {
            if let item = button(window, label, &index), get(item, "AXEnabled") as? Bool != false {
                return item
            }
        }
        usleep(10_000)
    } while Date() < deadline
    fatalError("Accessibility could not find \(label) #\(position). Check Accessibility permission and the benchmark profile.")
}
func press(_ item: AXUIElement) {
    guard AXUIElementPerformAction(item, kAXPressAction as CFString) == .success else { fatalError("Button press failed") }
}
func ready() { print("ready"); fflush(stdout) }
// A fresh home can require first-run Metal compilation before the old UI appears.
let history = waitButton("History", timeout: 60)
ready()
press(history)
while let line = readLine() {
    let index = Int(line)!
    press(waitButton("Details", index))
    let action = waitButton("Transcribe again")
    ready()
    guard readLine() == "go" else { break }
    let pressedAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    press(action)
    print(pressedAt); fflush(stdout)
    guard readLine() == "done" else { break }
    press(waitButton("Details", index))
    // The old client's collapse animation keeps the prior action in the DOM.
    usleep(240_000)
}
