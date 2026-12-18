import KettuKit
import UserNotifications
import os

/// Opens each notification a host sealed to this device and shows what it says. The push carries
/// only the envelope, so until it is opened the system shows the app's fallback text; one that
/// does not open with the device's key, or that a host this device knows did not sign, keeps it.
nonisolated final class NotificationService: UNNotificationServiceExtension {
  private var contentHandler: ((UNNotificationContent) -> Void)?
  private var fallback: UNNotificationContent?

  override func didReceive(
    _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    self.contentHandler = contentHandler
    fallback = request.content
    guard let sealed = request.content.userInfo["sealed"] as? String else { return contentHandler(request.content) }
    guard let opener = PushOpener.shared(), let push = opener.open(sealed),
      let shown = PushPresentation(push, now: .now)
    else {
      Logger.notifications.info("A notification did not open; it shows the fallback")
      return contentHandler(request.content)
    }
    let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
    content.title = shown.title
    content.subtitle = shown.subtitle
    content.body = shown.body
    content.threadIdentifier = shown.threadIdentifier
    content.categoryIdentifier = shown.category
    content.relevanceScore = shown.relevanceScore
    content.interruptionLevel =
      switch shown.interruptionLevel {
      case .timeSensitive: .timeSensitive
      case .active: .active
      case .passive: .passive
      }
    // Silence passive notifications (routine completions or stale delayed turn alerts) so they never ring.
    if shown.interruptionLevel == .passive {
      content.sound = nil
    } else if let container = AppGroup.container,
      let snapshot = AppGroupFile.themeNotificationSounds(in: container).read(),
      let soundFile = snapshot.soundFilename(for: shown.notice.kind)
    {
      content.sound = UNNotificationSound(named: UNNotificationSoundName(soundFile))
    }
    content.userInfo = shown.notice.userInfo
    contentHandler(content)
  }

  override func serviceExtensionTimeWillExpire() {
    if let contentHandler, let fallback { contentHandler(fallback) }
  }
}

extension Logger {
  nonisolated static let notifications = Logger(subsystem: "cn.sparkon.tutti.ios", category: "notifications")
}
