import AppKit
import os

enum LayoutCommand: Codable {
    case toggle
    case stack([pid_t], CGFloat?)
}

final class Pair {
    private var windows: [Window]
    private var axis: SplitAxis
    private var preferredFraction: CGFloat
    private var display: CGRect
    private var layout: Layout
    private var last: [CGRect]
    private static let initialLimits = Array(repeating: CGSize(width: 1, height: 1), count: 2)
    private var minimum = Pair.initialLimits
    private var minimized = false
    private var drag: (index: Int, layout: Layout, frame: CGRect)?
    private var active: pid_t?
    private var raiseWarning = ""
    private let desktop = DesktopActivity()
    private let splitView = NativeSplit()
    var awaitingSplitResult: Bool { splitView.awaitingResult }
    var pollInterval: TimeInterval { splitView.opening ? 0.07 : 0.25 }
    private var unavailableSince: TimeInterval?
    private var resuming = false
    private var needsDesktopLayout = false

    init(_ windows: [Window], fraction: CGFloat, axis: SplitAxis) throws {
        self.windows = windows
        self.axis = axis
        preferredFraction = fraction
        last = windows.map(\.original)
        display = try screenFor(windows[0].original)
        layout = Layout(axis.orient(display), fraction: fraction, priority: Pair.priority(for: fraction))
    }

    private static func priority(for fraction: CGFloat) -> Int? {
        if fraction == 0.5 { return nil }
        return fraction > 0.5 ? 0 : 1
    }

    var summary: String {
        let percent = Int((layout.fraction * 100).rounded())
        let direction = axis == .stacked ? " (top/bottom)" : ""
        let shared = axis.orient(last[0]).intersection(axis.orient(last[1])).width
        let overlap = shared > 0 ? "  Smart Overlap \(Int(shared)) pt" : ""
        let pause = desktop.paused ? "  Paused (desktop inactive)" : ""
        let names = "\(windows[0].name) + \(windows[1].name)"
        if splitView.managing { return "\(names)  \(splitView.status)\(pause)" }
        return "\(names)  \(percent):\(100 - percent)\(direction)\(overlap)\(raiseWarning)\(splitView.status)\(pause)"
    }

    func start(fullScreen: Bool) throws {
        for window in windows {
            if window.wasHidden { window.app.unhide() }
            try window.setMinimized(false)
        }
        if fullScreen {
            if try screenFor(windows[1].original) != display {
                try windows[1].place(axis.orient(layout.frames[1]), moveFirst: true)
            }
            needsDesktopLayout = true
            splitView.start(windows)
            return
        }
        try arrange(layout, on: display)
        bringForward(layout.overlap > 0 ? layout.priority ?? 0 : 0)
    }

    func apply(_ command: LayoutCommand) throws {
        guard !desktop.paused else { throw Problem("The desktop is inactive. Try again after unlocking.") }
        guard !splitView.managing, !windows.contains(where: \.fullScreen) else {
            throw Problem("Exit full screen before changing the desktop layout.")
        }
        let target: SplitAxis
        var fraction = preferredFraction
        var priority = layout.priority
        var swap = false
        switch command {
        case .toggle:
            target = axis == .stacked ? .sideBySide : .stacked
        case let .stack(pids, ratio):
            let current = windows.map { $0.app.processIdentifier }
            guard pids == current || pids.elementsEqual(current.reversed()) else {
                throw Problem("A different pair is active. Run mergeapp -status to see it.")
            }
            swap = pids != current
            target = .stacked
            fraction = ratio ?? (swap ? 1 - preferredFraction : preferredFraction)
            if let ratio { priority = Pair.priority(for: ratio) }
            else if swap { priority = priority.map { 1 - $0 } }
        }
        guard !minimized else { throw Problem("Restore the minimized pair before changing its layout.") }
        guard target != axis || swap || fraction != preferredFraction || priority != layout.priority else { return }

        // Keep the same AX windows and their original frames for -break.
        let previous = axis
        let bounds = axis.orient(layout.bounds)
        if swap { windows.reverse() }
        axis = target
        do {
            try arrange(Layout(target.orient(bounds), fraction: fraction, priority: priority), on: display)
        } catch {
            axis = previous
            if swap { windows.reverse() }
            try arrange(layout, on: display)
            throw error
        }
        preferredFraction = fraction
        let front = windows.firstIndex { $0.app.processIdentifier == active } ?? 0
        bringForward(layout.overlap > 0 ? layout.priority ?? front : front)
    }

    private func bringForward(_ index: Int) {
        let failed = [windows[1 - index], windows[index]].filter { !$0.raise() }
        raiseWarning = failed.isEmpty ? "" : "  Could not bring to front: " + failed.map(\.name).joined(separator: ", ")
    }

    private func measured() throws -> [CGRect] {
        try windows.map { window in
            guard let frame = window.frame else { throw Problem("Cannot read the window size for \(window.name).") }
            return frame
        }
    }

    private func settledFrames(for targets: [CGRect]) throws -> [CGRect] {
        var current = try measured()
        for _ in 0..<6 {
            if current == targets { break }
            Thread.sleep(forTimeInterval: 0.04)
            let next = try measured()
            if next == current { break }
            current = next
        }
        return current
    }

    private func arrange(_ requested: Layout, on targetDisplay: CGRect, limits: [CGSize] = Pair.initialLimits) throws {
        let screen = axis.orient(targetDisplay)
        var limits = limits
        var proposal = requested.fitted(to: screen, minimum: limits)
        var actual = last
        for attempt in 0..<5 {
            let targets = proposal.frames.map(axis.orient)
            for i in windows.indices { try windows[i].place(targets[i], moveFirst: attempt > 0) }
            actual = try settledFrames(for: targets)
            let oriented = actual.map(axis.orient)
            if let i = proposal.priority, oriented[1 - i].width > proposal.frames[1 - i].width,
               targetDisplay == display {
                let pinned = proposal.adjusted(for: oriented, on: screen, minimum: &limits)
                if pinned.frames != proposal.frames {
                    proposal = pinned
                    continue
                }
            }
            if let accepted = Layout.accepted(oriented, on: screen, allowedOverlap: proposal.overlap) {
                if attempt == 0, oriented[0].maxX < oriented[1].minX {
                    proposal = proposal.adjusted(for: oriented, on: screen, minimum: &limits)
                    continue
                }
                last = actual
                layout = accepted
                layout.priority = proposal.priority
                display = targetDisplay
                minimum = limits
                return
            }
            // Retry at the destination before inferring limits from the old display.
            if attempt == 0 || !actual.allSatisfy({ targetDisplay.intersects($0) }) { continue }
            let next = proposal.adjusted(for: oriented, on: screen, minimum: &limits)
            if next.frames == proposal.frames { break }
            proposal = next
        }

        // Some apps are larger than the entire display. Keep their title bars accessible.
        let sizes = actual.map(axis.orient)
        for i in windows.indices {
            var frame = sizes[i]
            frame.origin = screen.origin
            if i == 1 { frame.origin.x = max(screen.minX, screen.maxX - frame.width) }
            try windows[i].move(to: axis.orient(frame).origin)
        }
        last = try measured()
        let first = last.map(axis.orient)
        layout = Layout(screen, fraction: first[0].width / (first[0].width + first[1].width))
        display = targetDisplay
        minimum = limits
    }

    private func finishMove(_ requested: Layout, on screen: CGRect) throws {
        let changedDisplay = screen != display
        let target = changedDisplay
            ? Layout(axis.orient(screen), fraction: preferredFraction, priority: requested.priority)
            : requested
        do {
            try arrange(target, on: screen, limits: changedDisplay || target.priority == nil ? Pair.initialLimits : minimum)
        } catch {
            try arrange(layout, on: display)
        }
    }

    private func edit(_ frames: [CGRect], dragging: Bool) throws {
        if drag == nil {
            let changed = (0...1).filter { frames[$0] != last[$0] }
            guard let index = changed.first else { return }
            drag = (index, layout, last[index])
        }
        guard let source = drag else { return }
        let i = source.index
        if dragging, source.frame.size == frames[i].size {
            let dx = frames[i].minX - source.frame.minX
            let dy = frames[i].minY - source.frame.minY
            let companion = last[1 - i].offsetBy(dx: dx, dy: dy)
            if frames[1 - i].origin != companion.origin { try windows[1 - i].move(to: companion.origin) }
            return
        }
        let requested = source.layout.editing(i, from: axis.orient(source.frame), to: axis.orient(frames[i]))
        let screen = try screenFor(frames[i])
        let changedDisplay = screen != display
        if dragging {
            // Only update the companion while the user has control of the dragged window.
            let limits = changedDisplay ? Pair.initialLimits : minimum
            let preview = requested.fitted(to: axis.orient(screen), minimum: limits)
            let j = 1 - i
            let companion = axis.orient(preview.frames[j])
            if frames[j] != companion {
                try windows[j].place(companion)
                // Learn a newly encountered minimum during the drag, before mouse-up.
                if !changedDisplay, requested.priority == i, let actual = windows[j].frame,
                   axis.orient(actual).width > preview.frames[j].width {
                    minimum[j].width = axis.orient(actual).width
                    let pinned = requested.fitted(to: axis.orient(screen), minimum: minimum)
                    let origin = axis.orient(pinned.frames[j]).origin
                    if actual.origin != origin { try windows[j].move(to: origin) }
                }
            }
        } else {
            drag = nil
            let resized = source.frame.size != frames[i].size
            try finishMove(requested, on: screen)
            if resized && !changedDisplay {
                if layout.overlap == 0 || layout.priority != nil { preferredFraction = layout.fraction }
                if layout.overlap > 0 && layout.priority == i { bringForward(i) }
            }
        }
    }

    func tick(dragging: Bool) throws -> Bool {
        if desktop.paused {
            drag = nil
            unavailableSince = nil
            resuming = true
            return true
        }
        if windows.contains(where: { $0.app.isTerminated }) {
            os_log("MergeApp pair ended: application quit")
            return false
        }
        do {
            if let reason = try update(dragging: dragging) {
                return waitForDesktop(reason)
            }
        } catch {
            if waitForDesktop(.operationFailed) { return true }
            throw error
        }
        unavailableSince = nil
        return true
    }

    private enum Interruption: String {
        case closed, unreadableFrame, operationFailed
    }

    // A failed AX query can arrive before macOS announces the screen lock.
    private func waitForDesktop(_ reason: Interruption) -> Bool {
        drag = nil
        let now = ProcessInfo.processInfo.systemUptime
        let since = unavailableSince ?? now
        unavailableSince = since
        let timeout: TimeInterval = reason == .closed ? 1.5 : 5
        if now - since < timeout { return true }
        os_log("MergeApp pair ended: %{public}@", reason.rawValue)
        return false
    }

    private func update(dragging: Bool) throws -> Interruption? {
        if splitView.managing || drag == nil {
            if splitView.managing && windows.contains(where: \.closed) { return .closed }
            if splitView.handles(windows, on: display, dragging: dragging) {
                drag = nil
                resuming = true
                return nil
            }
            if needsDesktopLayout {
                // A direct Split View start skipped the initial desktop arrangement.
                try finishMove(layout, on: screenFor(measured()[0]))
                needsDesktopLayout = false
                resuming = false
                let front = windows.firstIndex { $0.app.processIdentifier == focusedPID() } ?? 0
                bringForward(layout.overlap > 0 ? layout.priority ?? front : front)
                return nil
            }
        }
        if dragging, drag != nil {
            try edit(measured(), dragging: true)
            return nil
        }
        let front = focusedPID()
        let activated = front != active ? windows.firstIndex { $0.app.processIdentifier == front } : nil
        active = front
        let mini = windows.map(\.minimized)
        if mini.contains(!minimized) {
            for window in windows { try window.setMinimized(!minimized) }
            minimized.toggle()
            drag = nil
        } else if minimized, activated != nil {
            for window in windows { try window.setMinimized(false) }
            minimized = false
        }
        if minimized { return windows.contains(where: \.closed) ? .closed : nil }
        if let activated {
            for window in windows where window.app.isHidden { window.app.unhide() }
            bringForward(activated)
        }
        let frames = windows.compactMap(\.frame)
        if frames.count != 2 {
            return windows.contains(where: \.closed) ? .closed : .unreadableFrame
        }
        if resuming {
            if frames != last { try finishMove(layout, on: screenFor(frames[0])) }
            resuming = false
            return nil
        }
        try edit(frames, dragging: dragging)
        return nil
    }

    func restore() -> [String] {
        splitView.stop(windows)
        var errors = [String]()
        for window in windows {
            do { try window.restore() } catch { errors.append(englishMessage(for: error)) }
        }
        return errors
    }
}
