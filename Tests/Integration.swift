import AppKit

func settleWindows(_ seconds: Double = 0.65) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

func run(_ args: [String], success: Bool = true) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: ".build/tests/mergeapp")
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    print(args, text.trimmingCharacters(in: .newlines))
    guard (process.terminationStatus == 0) == success else { throw Problem("Unexpected result: \(text)") }
    return text
}

func require(_ value: Bool, _ message: String) throws {
    if !value { throw Problem(message) }
    print("OK", message)
}

@main
struct Integration {
    static func main() {
        guard ProcessInfo.processInfo.environment["MERGEAPP_UI_TESTS"] == "1" else {
            print("UI tests move windows and control the mouse. Set MERGEAPP_UI_TESTS=1 to opt in.")
            exit(1)
        }
        setbuf(stdout, nil)
        do { try verify() }
        catch { print("FAIL", englishMessage(for: error)); exit(1) }
    }

    static func verifyScreenSaver(_ left: Window, _ right: Window) throws {
        func notify(_ event: String) {
            let name = Notification.Name("local.mergeapp-test." + event)
            DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil,
                                                                        deliverImmediately: true)
            settleWindows()
        }
        let status = try run(["-status"])
        let original = [left.frame, right.frame]
        notify("screensaver.didstart")
        try require(try run(["-status"]).contains("Paused"), "Screen saver pauses the pair before lock")
        notify("screenIsLocked")
        notify("screensaver.didstop")
        do {
            // Only suspend the dedicated fixture process, never the user's apps.
            let pid = right.app.processIdentifier
            guard kill(pid, SIGSTOP) == 0 else { throw Problem("Could not suspend test fixture") }
            defer { kill(pid, SIGCONT) }
            settleWindows(6)
            try require(try run(["-status"]).contains("Paused"), "Remain paused until unlocked")
        }
        guard var frame = left.frame else { throw Problem("Missing test frame") }
        frame.size.height -= 40
        try left.place(frame)
        settleWindows()
        try require(left.frame == frame && right.frame == original[1], "No window edits while locked")
        notify("screenIsUnlocked")
        settleWindows(1.1)
        try require(try run(["-status"]) == status, "Resume with the same pair and ratio")
        try require([left.frame, right.frame] == original, "Restore pre-lock layout")
        _ = try run(["--horizontal"])
        try require(left.frame?.maxX == right.frame?.minX, "Live layout changes after unlock")
    }

    static func verifySplitView(_ windows: [Window], unsupported: Bool) throws {
        func waitUntil(_ condition: () -> Bool) -> Bool {
            for _ in 0..<100 {
                settleWindows(0.12)
                if condition() { return true }
            }
            return false
        }
        if !unsupported {
            guard waitUntil({ windows.allSatisfy(\.fullScreen) }) else {
                throw Problem("Split View failed. " + (try run(["-status"])))
            }
            settleWindows(1.4)
            let status = try run(["-status"])
            guard let a = windows[0].frame, let b = windows[1].frame else { throw Problem("Missing tiles") }
            try require(status.contains("Native Split View") && a.maxX <= b.minX && a.minY == b.minY,
                        "Both fixtures share the native split in the requested order")
            try windows[1].exitFullScreen()
        }
        try require(waitUntil {
            guard windows.allSatisfy({ !$0.fullScreen }), let a = windows[0].frame, let b = windows[1].frame
            else { return false }
            return a.maxY == b.minY && a.minX == b.minX
        }, "Arrange desktop windows after exiting or failing to tile")
        settleWindows(0.5)
        let status = try run(["-status"])
        try require(status.contains("40:60 (top/bottom)"), "Keep the requested desktop direction and ratio")
        if unsupported { try require(status.contains("unavailable"), "Unsupported pair falls back") }
    }

    static func verify() throws {
        guard AXIsProcessTrusted() else { throw Problem("No accessibility permission") }
        var processes: [Process] = []
        var paired = false
        defer {
            if paired { _ = try? run(["-break"]) }
            for p in processes where p.isRunning { p.terminate() }
        }
        let saverTest = CommandLine.arguments.contains("--screen-saver")
        let splitTest = CommandLine.arguments.contains("--split-view")
        let unsupported = CommandLine.arguments.contains("--unsupported")
        let roles = splitTest ? (unsupported ? ["blocked", "blocked"] : ["left", "second"]) :
            (saverTest ? ["left", "right"] : ["left", "right", "cover", "large"])
        for role in roles {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ".build/window")
            p.arguments = [role]
            try p.run()
            processes.append(p)
        }
        settleWindows(1)
        if splitTest {
            for _ in 0..<16 {
                if processes.allSatisfy({ (try? Window(pid: $0.processIdentifier)) != nil }) { break }
                settleWindows(0.15)
            }
        }
        let names = processes.prefix(2).map { "#\($0.processIdentifier)" }
        _ = try run(["-check"] + names)
        let left = try Window(pid: processes[0].processIdentifier)
        let right = try Window(pid: processes[1].processIdentifier)
        if saverTest || splitTest {
            let args = ["--horizontal"] + names + ["--40:60"]
            let initial = try run(splitTest ? args + ["-f"] : args)
            paired = true
            if splitTest {
                try require(initial.contains(unsupported ? "unavailable" : "Native Split View"),
                            "Report the result of -f in the original terminal")
                try verifySplitView([left, right], unsupported: unsupported)
                if !unsupported {
                    _ = try run(["-break"])
                    paired = false
                    _ = try run(names + ["-f"])
                    paired = true
                    for _ in 0..<50 {
                        if left.fullScreen && right.fullScreen { break }
                        settleWindows(0.2)
                    }
                    settleWindows(1)
                    try require(try run(["-status"]).contains("Native Split View"), "Direct -f before break")
                }
            } else { try verifyScreenSaver(left, right) }
            _ = try run(["-break"])
            paired = false
            try require(left.frame == left.original && right.frame == right.original, "Break restores pre-pair frames")
            return
        }
        let cover = try Window(pid: processes[2].processIdentifier)
        let screen = try screenFor(left.original)
        let large = try Window(pid: processes[3].processIdentifier)
        let largeID = "#\(processes[3].processIdentifier)"
        _ = try run(["--horizontal"], success: false)
        let status = try run([names[1], largeID])
        paired = true
        settleWindows()
        guard let a = right.frame, let b = large.frame else { throw Problem("Missing overlapping windows") }
        let shared = a.intersection(b).width
        try require(a.minX == screen.minX && b.maxX == screen.maxX && shared > 0 &&
                    shared == a.width + b.width - screen.width && status.contains("Smart Overlap"), "Minimum horizontal overlap")
        var widerRight = b
        widerRight.origin.x -= 64
        widerRight.size.width += 64
        try large.place(widerRight)
        settleWindows()
        try require(large.frame == widerRight && right.frame == a, "Grow the second window over an existing overlap")
        try large.place(b)
        settleWindows()
        try require(right.frame == a && large.frame == b, "Reduce overlap to the original minimum")
        let stacked = try run(["--horizontal"])
        try require(stacked.contains("top/bottom") && stacked.contains("Smart Overlap"), "Toggle overlapping pair")
        guard let upper = right.frame, let lower = large.frame else { throw Problem("Missing stacked pair") }
        try require(upper.minY == screen.minY && abs(lower.maxY - screen.maxY) <= 1 &&
                    upper.intersection(lower).height > 0, "Minimum top/bottom overlap")
        var taller = upper
        taller.size.height += 60
        try right.place(taller)
        settleWindows()
        try require(right.frame == taller && large.frame == lower, "Grow the top window past the bottom minimum")
        try right.place(upper)
        settleWindows()
        _ = try run(["--horizontal"])
        try require(right.frame == a && large.frame == b, "Toggle back to the same side-by-side frames")
        _ = try run(["-break"])
        paired = false
        try require(right.frame == right.original && large.frame == large.original, "Restore after overlap toggles")

        _ = try run(names + ["--40:60"])
        paired = true
        let named = try run(["--horizontal"] + names)
        let repeated = try run(names + ["--horizontal"])
        try require(named == repeated && named.contains("40:60 (top/bottom)") &&
                    left.frame?.minY == screen.minY && left.frame?.maxY == right.frame?.minY,
                    "Named stack preserves ratio and is idempotent")
        _ = try run(["--horizontal", names[0], largeID], success: false)
        try require(try run(["-status"]) == named, "Reject a different pair without changing the session")
        let reversed = try run(["--horizontal"] + names.reversed() + ["--35:65"])
        try require(reversed.contains("35:65 (top/bottom)") && right.frame?.minY == screen.minY &&
                    right.frame?.maxY == left.frame?.minY, "Named order and explicit ratio")
        _ = try run(["-break"])
        paired = false
        try require(left.frame == left.original && right.frame == right.original, "Restore after reordering")
        _ = try run(["--horizontal", names[1], "#\(processes[2].processIdentifier)"])
        paired = true
        settleWindows()
        guard var top = right.frame, let bottom = cover.frame else { throw Problem("Missing stacked windows") }
        try require(top.maxY <= bottom.minY && screen.contains(top.union(bottom)), "Explicit top/bottom split")
        top.size.height -= 50
        try right.place(top)
        settleWindows()
        try require(right.frame == top && cover.frame?.minY == top.maxY, "Vertical inner edge")
        _ = try run(["-break"])
        paired = false
        try require(right.frame == right.original && cover.frame == cover.original, "Restore after vertical split")
        _ = try run(names)
        paired = true
        settleWindows()
        guard var l = left.frame, let r = right.frame else { throw Problem("missing frame") }
        try require(l.union(r).width == screen.width && abs(l.height - screen.height) <= 1 && l.height == r.height && l.maxX == r.minX && r.width > screen.width / 2, "Minimum size rebalanced")
        try verifyNativeOverlap(left, right)
        var wider = l
        wider.size.width += 100
        try left.place(wider)
        settleWindows()
        let manualStatus = try run(["-status"])
        try require(left.frame == wider && right.frame == r && manualStatus.contains("Smart Overlap 100 pt"),
                    "Grow the first window 100 points past the second minimum")
        _ = try run(["--horizontal"])
        _ = try run(["--horizontal"])
        try require(left.frame == wider && right.frame == r, "Keep manual overlap after direction changes")
        try left.place(l)
        settleWindows()
        try require(left.frame == l && right.frame == r, "Clear optional overlap by shrinking the first window")
        _ = try run(names, success: false)
        _ = try run(["-status"])
        l.size.width -= 55
        try left.place(l)
        settleWindows()
        _ = try run(["-status"])
        try require(right.frame?.minX == l.maxX && right.frame?.maxX == screen.maxX, "Inner edge")
        l.size.height -= 120
        try left.place(l)
        settleWindows()
        try require(right.frame?.height == l.height, "Shared height")
        l.origin.y += 60
        try left.place(l)
        settleWindows()
        try require(right.frame?.minY == l.minY, "Move")
        let ids = processes.map(\.processIdentifier)
        func activate(_ index: Int) throws {
            let root = AXUIElementCreateApplication(ids[index])
            let result = AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            for _ in 0..<20 {
                settleWindows(0.04)
                if focusedPID() == ids[index], order().first == ids[index] {
                    if index == 2 { settleWindows(0.3); break }
                    if order().prefix(2) == [ids[index], ids[1 - index]] { break }
                }
            }
            try require(result == .success && focusedPID() == ids[index], "Focus \(index)")
        }
        func order() -> [pid_t] {
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String:Any]] ?? []
            return windows.compactMap { window in
                guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, ids.contains(pid),
                      window[kCGWindowLayer as String] as? Int == 0 else { return nil }
                return pid
            }
        }
        for selected in 0...1 {
            try activate(2)
            try require(order().first == ids[2], "Third window covers the pair")
            try activate(selected)
            let front = order()
            try require(front.prefix(2) == [ids[selected], ids[1 - selected]], "Both windows raised in order")
        }
        try verifyNativeDrag(left, right)
        try left.setMinimized(true)
        settleWindows(1)
        try require(right.minimized, "Minimize")
        try right.setMinimized(false)
        settleWindows(1)
        try require(!left.minimized, "Unminimize")
        _ = try run(["-break"])
        paired = false
        settleWindows(0.3)
        try require(left.frame == left.original && right.frame == right.original, "Break restores frames")
        let custom = try run(names + ["--70:30"])
        paired = true
        try require(left.frame?.width == (screen.width * 0.7).rounded() && right.frame == r &&
                    custom.contains("70:30") && custom.contains("Smart Overlap"), "Custom ratio past the minimum")
        _ = try run(["-break"])
        paired = false
        _ = try run(names + ["--40:60"])
        paired = true
        try require(left.frame?.width == (screen.width * 0.4).rounded(), "Custom ratio")
        processes[1].terminate()
        settleWindows(1)
        try require(left.frame == left.original, "Exit restores companion")
        paired = false
    }
}
