// Isolated diagnostic UI driver. Never accepts the Production bundle identifier.
import AppKit
import ApplicationServices

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1)
}
if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--preflight" {
    guard AXIsProcessTrusted() else { fail("Accessibility permission is required for the benchmark controller") }
    guard NSRunningApplication.runningApplications(withBundleIdentifier: "com.shigorefu.thruflow.cpucheck").isEmpty
    else { fail("Another cpucheck app is running; stop it before benchmarking") }
    exit(0)
}
func canonicalPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

guard CommandLine.arguments.count == 3, let pid = Int32(CommandLine.arguments[1]),
      let expectedPath = canonicalPath(CommandLine.arguments[2]) else { fail("Invalid target") }
func registeredTarget() -> NSRunningApplication? {
    guard let candidate = NSRunningApplication(processIdentifier: pid),
          candidate.bundleIdentifier == "com.shigorefu.thruflow.cpucheck",
          let path = candidate.executableURL?.path, canonicalPath(path) == expectedPath
    else { return nil }
    return candidate
}
let registrationDeadline = Date().addingTimeInterval(10)
while registeredTarget() == nil && Date() < registrationDeadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
guard let running = registeredTarget() else { fail("Expected exact isolated cpucheck executable/PID") }
guard AXIsProcessTrusted() else { fail("Accessibility permission is required for the benchmark controller") }
let app = AXUIElementCreateApplication(pid)
func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
}
func emit(_ object: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!); fflush(stdout)
}
func scan() -> (AXUIElement?, Set<String>) {
    var remaining = 3000
    var identifiers = Set<String>()
    var play: AXUIElement?
    func walk(_ element: AXUIElement, _ depth: Int) {
        guard remaining > 0, depth < 30 else { return }; remaining -= 1
        let role = value(element, "AXRole") as? String ?? ""
        let identifier = value(element, "AXIdentifier") as? String ?? ""
        identifiers.insert(identifier)
        if role == "AXButton", identifier == "play.fill", value(element, "AXEnabled") as? Bool == true {
            play = element
        }
        if ["AXButton", "AXStaticText", "AXImage", "AXMenuBar", "AXCell", "AXTextArea", "AXTextField"].contains(role) { return }
        for child in value(element, "AXChildren") as? [AXUIElement] ?? [] { walk(child, depth + 1) }
    }
    for window in value(app, "AXWindows") as? [AXUIElement] ?? [] { walk(window, 0) }
    return (play, identifiers)
}
// Window geometry and coarse occlusion are checked without traversing the app AX tree.
func exposure() -> [String: Any] {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    let locked = session?["CGSSessionScreenIsLocked"] as? Bool == true
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
    let displayBounds = NSScreen.screens.compactMap { screen -> CGRect? in
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return CGDisplayBounds(number.uint32Value)
    }
    var above: [CGRect] = []
    for window in windows {
        guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds),
              (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.05 else { continue }
        if window[kCGWindowOwnerPID as String] as? Int == Int(pid), rect.width >= 600, rect.height >= 350 {
            var uncovered = 0
            for x in 0..<12 { for y in 0..<10 {
                let point = CGPoint(x: rect.minX + rect.width * (CGFloat(x) + 0.5) / 12,
                                    y: rect.minY + rect.height * (CGFloat(y) + 0.5) / 10)
                if displayBounds.contains(where: { $0.contains(point) }) && !above.contains(where: { $0.contains(point) }) { uncovered += 1 }
            } }
            return ["active": running.isActive, "locked": locked,
                    "width": rect.width, "height": rect.height,
                    "x": rect.minX, "y": rect.minY,
                    "uncovered_grid_points": uncovered, "grid_points": 120,
                    "visible": running.isActive && !locked && uncovered == 120]
        }
        if window[kCGWindowOwnerPID as String] as? Int != Int(pid),
           window[kCGWindowLayer as String] as? Int == 0 { above.append(rect) }
    }
    return ["active": running.isActive, "locked": locked, "visible": false]
}
running.activate(options: [.activateAllWindows])
var button: AXUIElement?
let deadline = ProcessInfo.processInfo.systemUptime + 25
while ProcessInfo.processInfo.systemUptime < deadline {
    guard !running.isTerminated else { fail("Diagnostic app exited during readiness") }
    let result = scan()
    if let play = result.0, result.1.contains("flow.stream"), exposure()["visible"] as? Bool == true {
        button = play; break
    }
    running.activate(options: [.activateAllWindows])
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
}
guard let button else {
    emit(["event": "readiness-failed", "identifiers": Array(scan().1).sorted(), "exposure": exposure(),
          "window_list": (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []).map { window in
              ["pid": window[kCGWindowOwnerPID as String] ?? 0,
               "bounds": window[kCGWindowBounds as String] ?? [:],
               "layer": window[kCGWindowLayer as String] ?? 0,
               "alpha": window[kCGWindowAlpha as String] ?? 1]
          }, "displays": NSScreen.screens.map { screen in
              ["frame": NSStringFromRect(screen.frame), "visibleFrame": NSStringFromRect(screen.visibleFrame)]
          }])
    fail("Flow stream and enabled Play were not visible within 25 seconds")
}
emit(["event": "ready", "uptime": ProcessInfo.processInfo.systemUptime, "exposure": exposure()])
while let command = readLine() {
    guard !running.isTerminated else { fail("Diagnostic app exited") }
    switch command {
    case "PRESS":
        guard exposure()["visible"] as? Bool == true else { fail("Diagnostic window is obscured/inactive") }
        let before = ProcessInfo.processInfo.systemUptime
        let status = AXUIElementPerformAction(button, kAXPressAction as CFString)
        let after = ProcessInfo.processInfo.systemUptime
        emit(["event": "press", "status": status.rawValue, "before": before, "after": after])
        guard status == .success else { fail("AXPress failed") }
    case "STATUS": emit(["event": "exposure", "uptime": ProcessInfo.processInfo.systemUptime, "exposure": exposure()])
    case "FINAL":
        let ids = scan().1
        emit(["event": "final", "running": ids.contains("pause.fill"), "stream": ids.contains("flow.stream"), "exposure": exposure()])
    default: fail("Unknown controller command")
    }
}
