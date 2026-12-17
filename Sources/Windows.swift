import AppKit
import ApplicationServices

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, key as CFString, &value)
    return value
}

func writable(_ element: AXUIElement, _ key: String) -> Bool {
    var flag: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(element, key as CFString, &flag) == .success && flag.boolValue
}

func focusedPID() -> pid_t? {
    guard let app = attribute(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute),
          CFGetTypeID(app) == AXUIElementGetTypeID() else { return nil }
    var pid: pid_t = 0
    return AXUIElementGetPid(app as! AXUIElement, &pid) == .success ? pid : nil
}

func frameOf(_ window: AXUIElement) -> CGRect? {
    var point = CGPoint.zero
    var size = CGSize.zero
    guard let p = attribute(window, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
          let s = attribute(window, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID(),
          AXValueGetValue(p as! AXValue, .cgPoint, &point),
          AXValueGetValue(s as! AXValue, .cgSize, &size), size.width > 0, size.height > 0 else { return nil }
    return CGRect(origin: point, size: size)
}

func screenFor(_ rect: CGRect, includingSystemAreas: Bool = false) throws -> CGRect {
    // A bare CLI can get the entire secondary display, including the menu bar.
    if NSApp == nil { NSApplication.shared.setActivationPolicy(.prohibited) }
    let screens = NSScreen.screens
    guard let primary = screens.first else { throw Problem("No display found.") }
    // AX uses a top-left origin on the primary display, AppKit a bottom-left origin.
    let visible = screens.map { screen -> CGRect in
        var frame = includingSystemAreas ? screen.frame : screen.visibleFrame
        frame.origin.y = primary.frame.maxY - frame.maxY
        return frame
    }
    return Layout.display(for: rect, among: visible)!
}

final class Window {
    let app: NSRunningApplication
    let name: String
    let element: AXUIElement
    let original: CGRect
    let wasMinimized: Bool
    let wasHidden: Bool

    init(pid: pid_t) throws {
        guard let application = NSRunningApplication(processIdentifier: pid) else { throw Problem("The app has quit.") }
        app = application
        let label = application.localizedName ?? String(pid)
        name = label
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.6)
        let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let focused = attribute(root, kAXFocusedWindowAttribute)
        var choices: [(AXUIElement, CGRect, Int)] = []
        for w in windows {
            AXUIElementSetMessagingTimeout(w, 0.5)
            let role = attribute(w, kAXSubroleAttribute) as? String
            guard role == nil || role == kAXStandardWindowSubrole || role == kAXUnknownSubrole,
                  attribute(w, "AXFullScreen") as? Bool != true,
                  attribute(w, kAXModalAttribute) as? Bool != true,
                  writable(w, kAXPositionAttribute), writable(w, kAXSizeAttribute),
                  let frame = frameOf(w) else { continue }
            var score = role == kAXStandardWindowSubrole ? 4 : 0
            if attribute(w, kAXMinimizedAttribute) as? Bool != true { score += 8 }
            if let focused, CFEqual(focused, w) { score += 2 }
            if attribute(w, kAXMainAttribute) as? Bool == true { score += 1 }
            choices.append((w, frame, score))
        }
        guard let best = choices.max(by: { $0.2 < $1.2 }) else {
            throw Problem("No movable, resizable window found for \(label). Exit full screen and open the main window.")
        }
        element = best.0
        original = best.1
        wasMinimized = attribute(best.0, kAXMinimizedAttribute) as? Bool == true
        wasHidden = application.isHidden
    }

    var minimized: Bool { attribute(element, kAXMinimizedAttribute) as? Bool == true }
    var fullScreenState: Bool? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &value)
        if result == .attributeUnsupported { return false }
        return result == .success ? value as? Bool : nil
    }
    var fullScreen: Bool { fullScreenState == true }

    func exitFullScreen() throws {
        if fullScreen { try set("AXFullScreen", kCFBooleanFalse) }
    }
    var frame: CGRect? { frameOf(element) }

    var closed: Bool {
        if app.isTerminated { return true }
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    func setMinimized(_ value: Bool) throws {
        if minimized != value {
            try set(kAXMinimizedAttribute, value ? kCFBooleanTrue : kCFBooleanFalse)
        }
    }

    func raise() -> Bool {
        AXUIElementPerformAction(element, kAXRaiseAction as CFString) == .success
    }

    private func set(_ key: String, _ value: CFTypeRef) throws {
        let status = AXUIElementSetAttributeValue(element, key as CFString, value)
        if status != .success { throw Problem("\(name) rejected the change to \(key) (AX \(status.rawValue)).") }
    }

    func move(to point: CGPoint) throws {
        var origin = point
        try set(kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
    }

    func place(_ target: CGRect, moveFirst: Bool = false) throws {
        guard let current = frame else { throw Problem("Cannot access the window for \(name).") }
        if moveFirst && current.origin != target.origin {
            try move(to: target.origin)
        }
        if current.size != target.size {
            var size = target.size
            try set(kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
        }
        if current.origin != target.origin || current.size != target.size {
            try move(to: target.origin)
        }
        // AppKit can clamp growth against the old screen edge before the move.
        if current.origin != target.origin, let moved = frame,
           moved.width < target.width || moved.height < target.height {
            var size = target.size
            try set(kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
        }
    }

    func restore() throws {
        if closed { return }
        guard !fullScreen else { throw Problem("Cannot restore the position of \(name) while it is in full screen.") }
        try setMinimized(false)
        try place(original)
        let restored = frame
        try setMinimized(wasMinimized)
        if wasHidden { app.hide() }
        guard let restored, abs(restored.minX - original.minX) <= 1,
              abs(restored.minY - original.minY) <= 1, abs(restored.width - original.width) <= 1,
              abs(restored.height - original.height) <= 1 else {
            throw Problem("\(name) did not fully restore its previous position or size.")
        }
    }
}
