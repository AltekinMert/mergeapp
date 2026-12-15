import AppKit

// Only send a mouse-down if the top window at that point is the expected test surface.
private func owner(at point: CGPoint) -> pid_t? {
    var element: AXUIElement?
    let status = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element)
    guard status == .success, let element else { return nil }
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success else { return nil }
    return pid
}

private func mouse(_ type: CGEventType, at point: CGPoint) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.post(tap: .cghidEventTap)
}

func verifyNativeOverlap(_ left: Window, _ right: Window) throws {
    let cursor = CGEvent(source: nil)!.location
    defer { CGWarpMouseCursorPosition(cursor) }
    let root = AXUIElementCreateApplication(left.app.processIdentifier)
    try require(AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success,
                "Raise the window being resized")
    settleWindows(0.4)
    guard let a = left.frame, let b = right.frame else { throw Problem("Missing test pair") }
    let edge = CGPoint(x: a.maxX - 2, y: a.midY.rounded())
    try require(owner(at: edge) == left.app.processIdentifier, "Test window owns the inner edge")
    mouse(.leftMouseDown, at: edge)
    settleWindows(0.1)
    for step in 1...10 {
        mouse(.leftMouseDragged, at: CGPoint(x: edge.x + CGFloat(step * 10), y: edge.y))
        settleWindows(0.035)
    }
    settleWindows(0.15)
    let pinned = right.frame == b
    mouse(.leftMouseUp, at: CGPoint(x: edge.x + 100, y: edge.y))
    settleWindows()
    guard let grown = left.frame else { throw Problem("Lost resized test window") }
    let shared = grown.intersection(b)
    try require(pinned && right.frame == b && shared.width > 50 &&
                owner(at: CGPoint(x: shared.midX, y: shared.midY)) == left.app.processIdentifier,
                "Native drag keeps the other window pinned and the enlarged window on top")
    try left.place(a)
    settleWindows()
    try require(left.frame == a && right.frame == b, "Return from native overlap")
}

func verifyNativeDrag(_ left: Window, _ right: Window) throws {
    let cursor = CGEvent(source: nil)!.location
    defer { CGWarpMouseCursorPosition(cursor) }
    let root = AXUIElementCreateApplication(right.app.processIdentifier)
    try require(AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success, "Raise test pair")
    settleWindows(0.35)
    for w in [left, right] {
        guard let f = w.frame else { throw Problem("No test frame") }
        let point = CGPoint(x: f.midX, y: f.midY)
        try require(owner(at: point) == w.app.processIdentifier, "Test window owns click target")
        mouse(.leftMouseDown, at: point)
        mouse(.leftMouseUp, at: point)
        settleWindows(0.45)
        try require(w.app.ownsMenuBar && focusedPID() == w.app.processIdentifier, "Clicked app owns the menu bar and focus")
    }
    guard let r = right.frame else { throw Problem("No test pair") }
    let title = CGPoint(x: r.midX.rounded(), y: r.minY + 14)
    try require(owner(at: title) == right.app.processIdentifier, "Test window owns title bar")
    mouse(.leftMouseDown, at: title)
    settleWindows(0.1)
    var followed = 0
    var moving = 0
    for step in 1...10 {
        mouse(.leftMouseDragged, at: CGPoint(x: title.x, y: title.y + CGFloat(step * 4)))
        settleWindows(0.025)
        // The window server can coalesce several input events before the first move.
        if let a = left.frame, let b = right.frame, b.minY != r.minY {
            moving += 1
            if a.minY == b.minY { followed += 1 }
        }
    }
    mouse(.leftMouseDragged, at: title)
    settleWindows(0.08)
    mouse(.leftMouseUp, at: title)
    settleWindows(0.4)
    print("Aligned native drag samples", followed, "of", moving, "while displaced")
    guard let l = left.frame, let after = right.frame else { throw Problem("Lost test pair") }
    print("Title release", r, l, after)
    try require(moving > 0 && followed == moving && l.minY == after.minY && l.maxX == after.minX && after.size == r.size, "Title bar drag keeps the pair aligned")
    let divider = CGPoint(x: l.maxX, y: l.midY.rounded())
    let dividerOwner = owner(at: divider)
    try require(dividerOwner == left.app.processIdentifier || dividerOwner == right.app.processIdentifier,
                "The native window edge is unobstructed")
}
