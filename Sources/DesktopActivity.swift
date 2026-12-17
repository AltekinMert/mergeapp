import AppKit

// Screen saver startup can precede the lock notification. Sleep and lock can
// overlap, so waking a display alone must not resume window management.
final class DesktopActivity: NSObject {
    #if INTEGRATION
    private static let prefix = "local.mergeapp-test."
    #else
    private static let prefix = "com.apple."
    #endif
    private static let saver = Notification.Name(prefix + "screensaver.didstart")
    private static let stopped = Notification.Name(prefix + "screensaver.didstop")
    private static let locked = Notification.Name(prefix + "screenIsLocked")
    private static let unlocked = Notification.Name(prefix + "screenIsUnlocked")

    private let workspace = NSWorkspace.shared.notificationCenter
    private let distributed = DistributedNotificationCenter.default()
    private var blockers = Set<Notification.Name>()
    private var resumeAfter: TimeInterval = 0
    var paused: Bool { !blockers.isEmpty || ProcessInfo.processInfo.systemUptime < resumeAfter }

    override init() {
        super.init()
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        for name in [Self.saver, Self.stopped, Self.locked, Self.unlocked] {
            distributed.addObserver(self, selector: #selector(changed), name: name, object: nil,
                                    suspensionBehavior: .deliverImmediately)
        }
    }

    deinit {
        workspace.removeObserver(self)
        distributed.removeObserver(self)
    }

    @objc private func changed(_ event: Notification) {
        switch event.name {
        case NSWorkspace.didWakeNotification: blockers.remove(NSWorkspace.willSleepNotification)
        case NSWorkspace.screensDidWakeNotification: blockers.remove(NSWorkspace.screensDidSleepNotification)
        case NSWorkspace.sessionDidBecomeActiveNotification: blockers.remove(NSWorkspace.sessionDidResignActiveNotification)
        case Self.stopped: blockers.remove(Self.saver)
        case Self.unlocked:
            blockers.remove(Self.locked)
            blockers.remove(Self.saver)
        default: blockers.insert(event.name)
        }
        if blockers.isEmpty { resumeAfter = ProcessInfo.processInfo.systemUptime + 1 }
    }
}
