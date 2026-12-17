import AppKit

// The system picker temporarily scales each candidate's WindowServer frame.
// Keep the original identity and require a matching AX hit before clicking.
struct SplitPreview {
    let id: CGWindowID
    let original: CGRect

    private static func records(_ window: Window, includeCovered: Bool = false) -> [(CGWindowID, CGRect)] {
        let options: CGWindowListOption = includeCovered ? [.excludeDesktopElements] : [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID)
        let entries = list as? [[String: Any]] ?? []
        return entries.compactMap { entry in
            guard entry[kCGWindowOwnerPID as String] as? pid_t == window.app.processIdentifier,
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let number = entry[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return (number, rect)
        }
    }

    init?(_ window: Window) {
        guard let frame = window.frame else { return nil }
        self.init(frame: frame, records: Self.records(window, includeCovered: true))
    }

    init?(frame: CGRect, records: [(CGWindowID, CGRect)]) {
        let matches = records.filter { $0.1.integral == frame.integral }
        guard matches.count == 1 else { return nil }
        id = matches[0].0
        original = frame
    }

    func thumbnail(in records: [(CGWindowID, CGRect)], beside tile: CGRect, on screen: CGRect, first: Int) -> CGRect? {
        guard let rect = records.first(where: { $0.0 == id })?.1,
              screen.contains(tile), screen.contains(rect), rect.width > 8, rect.height > 8,
              rect.width < original.width, rect.height < original.height,
              first == 0 ? rect.minX >= tile.maxX : rect.maxX <= tile.minX else { return nil }
        return rect
    }

    func thumbnail(_ window: Window, beside tile: CGRect, on screen: CGRect, first: Int) -> CGRect? {
        thumbnail(in: Self.records(window), beside: tile, on: screen, first: first)
    }

    func select(_ window: Window, at rect: CGRect) -> Bool {
        let point = CGPoint(x: rect.midX, y: rect.midY)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success,
              let element, CFEqual(element, window.element) ||
                attribute(element, kAXWindowAttribute).map({ CFEqual($0, window.element) }) == true,
              NSEvent.pressedMouseButtons == 0,
              Self.records(window).contains(where: { $0.0 == id && $0.1 == rect }),
              let cursor = CGEvent(source: nil)?.location,
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        else { return false }
        for event in [down, up] {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
        // Give WindowServer time to consume the click. Do not undo a user's mouse move.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let current = CGEvent(source: nil)?.location,
               abs(current.x - point.x) <= 1, abs(current.y - point.y) <= 1 {
                CGWarpMouseCursorPosition(cursor)
            }
        }
        return true
    }
}

// Keep system menu actions and real mouse events outside the transition logic.
protocol SplitWindow {
    var fullScreenState: Bool? { get }
    var closed: Bool { get }
    var frame: CGRect? { get }
    func hasTileCommand(side: Int) -> Bool
    func focusForTiling() -> Bool
    func pressTile(side: Int) throws
    func splitPreview() -> SplitPreview?
    func thumbnail(for preview: SplitPreview, beside tile: CGRect, first: Int) -> CGRect?
    func select(_ preview: SplitPreview, at rect: CGRect) -> Bool
    func exitFullScreen() throws
}

extension Window: SplitWindow {
    private func tileAction(side: Int) -> AXUIElement? {
        func children(_ node: AXUIElement) -> [AXUIElement] {
            attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let bar = attribute(root, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        // Match AppKit menu identifiers, independent of the user's language.
        let identifier = side == 0 ? "_tileLeft:" : "_tileRight:"
        for menu in children(bar as! AXUIElement).reversed() {
            let items = children(menu).flatMap(children)
            guard items.contains(where: { attribute($0, kAXIdentifierAttribute) as? String == "_zoomFill:" }) else { continue }
            for item in items where (attribute(item, kAXIdentifierAttribute) as? String ?? "").isEmpty {
                for command in children(item).flatMap(children) {
                    if attribute(command, kAXIdentifierAttribute) as? String == identifier { return command }
                }
            }
        }
        return nil
    }

    func hasTileCommand(side: Int) -> Bool { tileAction(side: side) != nil }

    func focusForTiling() -> Bool {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        return raise() && AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
    }

    func pressTile(side: Int) throws {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let action = tileAction(side: side), attribute(action, kAXEnabledAttribute) as? Bool == true else {
            throw Problem("No enabled tiling command in \(name).")
        }
        guard focusedPID() == app.processIdentifier, let focused = attribute(root, kAXFocusedWindowAttribute),
              CFEqual(focused, element) else { throw Problem("Could not focus the selected window in \(name).") }
        let result = AXUIElementPerformAction(action, kAXPressAction as CFString)
        guard result == .success || result == .cannotComplete else {
            throw Problem("\(name) rejected tiling (AX \(result.rawValue)).")
        }
    }

    func splitPreview() -> SplitPreview? { SplitPreview(self) }

    func thumbnail(for preview: SplitPreview, beside tile: CGRect, first: Int) -> CGRect? {
        guard let whole = try? screenFor(tile, includingSystemAreas: true), tile.width < whole.width - 10 else { return nil }
        return preview.thumbnail(self, beside: tile, on: whole, first: first)
    }

    func select(_ preview: SplitPreview, at rect: CGRect) -> Bool { preview.select(self, at: rect) }
}

final class NativeSplit {
    private enum Phase {
        case desktop, solo, preparing(Int, retry: Bool), selecting(Int, SplitPreview)
        case verifying, unconfirmed, active, returning, manualExit
    }
    private var phase = Phase.desktop
    private var started: TimeInterval = 0
    private var previousThumbnail: CGRect?
    private var warning = ""
    private var exitSince: TimeInterval?
    private var failure = ""
    private let now: () -> TimeInterval
    private var elapsed: TimeInterval { now() - started }

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    var managing: Bool {
        if case .desktop = phase { return false }
        return true
    }
    var opening: Bool {
        if case .preparing = phase { return true }
        if case .selecting = phase { return true }
        return false
    }
    var awaitingResult: Bool {
        switch phase {
        case .preparing, .selecting, .verifying, .returning: return true
        default: return false
        }
    }
    var status: String {
        switch phase {
        case .desktop: return warning
        case .active: return "Native Split View"
        case .unconfirmed: return "Split View unconfirmed. Leaving full screen unchanged."
        case .returning: return "Restoring desktop layout"
        case .solo, .manualExit: return "Exit full screen to resume pairing"
        default: return "Opening Split View"
        }
    }

    private func transition(_ next: Phase) {
        phase = next
        started = now()
        previousThumbnail = nil
        exitSince = nil
    }

    private func leave(_ windows: [SplitWindow], failed: Bool = false) {
        if failed { warning = "  Split View unavailable. \(failure) Using desktop layout." }
        transition(.returning)
        do {
            for window in windows where !window.closed { try window.exitFullScreen() }
        } catch {
            transition(.manualExit)
        }
    }

    func start(_ windows: [SplitWindow]) {
        warning = ""
        failure = "Could not focus a window for tiling."
        // Prefer an app with the native Window menu, even if it is on the right.
        let index = windows.indices.first { windows[$0].hasTileCommand(side: $0) } ?? 0
        prepare(windows, at: index, retry: true)
    }

    private func prepare(_ windows: [SplitWindow], at index: Int, retry: Bool) {
        if windows[index].focusForTiling() {
            transition(.preparing(index, retry: retry))
        } else if retry {
            prepare(windows, at: 1 - index, retry: false)
        } else {
            leave(windows, failed: true)
        }
    }

    // Some windows report AXFullScreen as false even while the system divider
    // separates them. Use the divider only after a verified picker selection.
    private func tiled(_ a: CGRect, _ b: CGRect, on screen: CGRect, bothFull: Bool) -> Bool {
        guard a.minX < b.minX, a.maxX <= b.minX + 1, a.intersects(screen), b.intersects(screen) else { return false }
        if bothFull { return true }
        let gap = b.minX - a.maxX
        return gap > 1 && gap <= 32 && abs(a.minY - b.minY) <= 2 && abs(a.maxY - b.maxY) <= 2 &&
            a.minX <= screen.minX + 2 && b.maxX >= screen.maxX - 2 &&
            a.minY <= screen.minY + 2 && a.maxY >= screen.maxY - 2
    }

    // Hold off normal drag/resize handling through all Space animations.
    func handles(_ windows: [SplitWindow], on screen: CGRect, dragging: Bool) -> Bool {
        let full = windows.map(\.fullScreenState)
        let first = full.firstIndex(of: true)
        let both = full[0] == true && full[1] == true
        switch phase {
        case .desktop, .solo:
            // A regular green-button click belongs to macOS. Never take it over.
            if first != nil { transition(.solo); break }
            if !managing { return false }
            if elapsed >= 1.1 { transition(.desktop); return false }
        case .preparing(let i, let retry):
            if first != nil { transition(.solo); break }
            if elapsed > 2 {
                if retry && !dragging && windows[1 - i].hasTileCommand(side: 1 - i) {
                    prepare(windows, at: 1 - i, retry: false)
                } else { leave(windows, failed: true) }
                break
            }
            guard !dragging else { break }
            guard let preview = windows[1 - i].splitPreview() else {
                failure = "Could not uniquely identify the partner window."
                break
            }
            do { try windows[i].pressTile(side: i) }
            catch { failure = englishMessage(for: error); break }
            failure = "macOS did not open the tile picker."
            transition(.selecting(i, preview))
        case .selecting(let i, let preview):
            if both { transition(.verifying); break }
            if elapsed > 6 { leave(windows, failed: true); break }
            if first == i && previousThumbnail == nil { failure = "No matching partner preview appeared." }
            guard elapsed >= 0.4, first == i, !dragging, let tile = windows[i].frame,
                  let rect = windows[1 - i].thumbnail(for: preview, beside: tile, first: i)
            else { previousThumbnail = nil; break }
            failure = "Could not safely select the partner preview."
            if previousThumbnail == rect, windows[1 - i].select(preview, at: rect) { transition(.verifying) }
            else { previousThumbnail = rect }
        case .verifying, .unconfirmed:
            // After selection, never force an exit on a verification timeout.
            if let left = windows[0].frame, let right = windows[1].frame {
                if tiled(left, right, on: screen, bothFull: both) {
                    if first != nil { transition(.active); break }
                } else if elapsed > 4 && full.allSatisfy({ $0 == false }) {
                    warning = "  Split View unavailable. Both windows returned to the desktop."
                    transition(.returning)
                    break
                }
            }
            if elapsed > 4, case .verifying = phase { transition(.unconfirmed) }
        case .active:
            // A Dock or Space switch can temporarily clear either AX flag.
            // A real exit leaves the remaining window in a full-width Space.
            guard !dragging, !full.contains(nil), full.contains(false),
                  let left = windows[0].frame, let right = windows[1].frame,
                  !tiled(left, right, on: screen, bothFull: false) else {
                exitSince = nil
                break
            }
            if let first, [left, right][first].width < screen.width - 2 {
                exitSince = nil
                break
            }
            if let since = exitSince {
                if now() - since >= 1 { leave(windows) }
            } else { exitSince = now() }
        case .returning:
            if elapsed >= 1.1 && full.allSatisfy({ $0 == false }) { transition(.desktop); return false }
            if elapsed > 3 { transition(.manualExit) }
        case .manualExit:
            if full.allSatisfy({ $0 == false }) { transition(.returning) }
        }
        return true
    }

    func stop(_ windows: [SplitWindow]) {
        guard managing else { return }
        if case .solo = phase { return }
        leave(windows)
        while elapsed < 3 && (elapsed < 1 || windows.contains(where: { $0.fullScreenState == true })) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }
}
