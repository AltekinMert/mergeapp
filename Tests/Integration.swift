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
        setbuf(stdout, nil)
        do { try verify() }
        catch { print("FAIL", englishMessage(for: error)); exit(1) }
    }

    static func verify() throws {
        guard AXIsProcessTrusted() else { throw Problem("No accessibility permission") }
        var processes: [Process] = []
        var paired = false
        defer {
            if paired { _ = try? run(["-break"]) }
            for p in processes where p.isRunning { p.terminate() }
        }
        for role in ["left", "right", "cover", "large"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ".build/window")
            p.arguments = [role]
            try p.run()
            processes.append(p)
        }
        settleWindows(1)
        let names = processes.prefix(2).map { "#\($0.processIdentifier)" }
        _ = try run(["-check"] + names)
        let left = try Window(pid: processes[0].processIdentifier)
        let right = try Window(pid: processes[1].processIdentifier)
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
