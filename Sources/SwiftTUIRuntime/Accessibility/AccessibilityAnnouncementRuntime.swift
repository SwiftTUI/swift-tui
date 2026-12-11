import SwiftTUICore
import SwiftTUIViews

extension RunLoop {
  package func announceAccessibility(_ announcement: AccessibilityAnnouncement) {
    guard publishesAccessibilityAnnouncements else {
      return
    }

    pendingAccessibilityAnnouncements.append(announcement)
    scheduler.requestInvalidation(of: [rootIdentity])
  }

  private var publishesAccessibilityAnnouncements: Bool {
    guard
      let semanticFrameHost =
        host as? any SemanticFrameHost
    else {
      return false
    }
    return semanticFrameHost.semanticHostFrameCapabilities
      .contains(.accessibilityAnnouncements)
  }

  package func drainPendingAccessibilityAnnouncements() -> [AccessibilityAnnouncement] {
    let announcements = pendingAccessibilityAnnouncements
    pendingAccessibilityAnnouncements.removeAll(keepingCapacity: true)
    return announcements
  }
}
