import AppKit

final class AccessibilityAnnouncer {
    private var lastFire = Date.distantPast

    func announce(_ message: String) {
        guard !message.isEmpty else { return }
        let now = Date()
        guard now.timeIntervalSince(lastFire) > 0.8 else { return }
        lastFire = now
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.medium,
            ]
        )
    }

    func restoreFocus(to view: NSView?) {
        guard let view else { return }
        view.window?.makeFirstResponder(view)
    }
}
