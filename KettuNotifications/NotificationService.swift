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
    let now = Date.now
    guard let opener = PushOpener.shared(), let push = opener.open(sealed),
      var shown = PushPresentation(push, now: now)
    else {
      Logger.notifications.info("A notification did not open; it shows the fallback")
      return contentHandler(request.content)
    }
    let container = AppGroup.container
    let faces = container.flatMap { AppGroupFile.faces(in: $0).read() }
    if let faces { shown.tellWhose(faces, content: push) }
    let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
    content.title = shown.title
    content.subtitle = shown.subtitle
    content.body = shown.body
    content.threadIdentifier = shown.threadIdentifier
    content.categoryIdentifier = shown.category
    content.relevanceScore = shown.relevanceScore

    if let container, let key = shown.notice.botKey, let face = faces?.faces[key],
      let picture = BotPicture.attachment(face, mood: shown.notice.kind.mood, in: container)
    {
      content.attachments = [picture]
    }
    let isQuiet =
      shown.notice.botKey.flatMap { key in
        container.flatMap { AppGroupFile.quietBots(in: $0).read() }?.isQuiet(key, now: now)
      } ?? false

    let preferences =
      container.flatMap { AppGroupFile.notificationSounds(in: $0).read() } ?? NotificationSoundPreferences()
    let themeSounds =
      container.flatMap { AppGroupFile.themeNotificationSounds(in: $0).read() } ?? ThemeNotificationSoundsSnapshot()
    let isStale =
      (shown.notice.kind == .turnEnded || shown.notice.kind == .routineEnded)
      && now.timeIntervalSince(push.at) > PushPresentation.staleTurnAlertAge

    let decision = NotificationSoundResolver.resolvePushNotification(
      notice: shown.notice,
      baseInterruptionLevel: shown.interruptionLevel,
      isStale: isStale,
      preferences: preferences,
      themeSounds: themeSounds)

    content.interruptionLevel =
      switch decision.interruptionLevel {
      case .timeSensitive: .timeSensitive
      case .active: .active
      case .passive: .passive
      }
    switch decision.sound {
    case .silent:
      content.sound = nil
    case .systemDefault:
      content.sound = .default
    case .named(let soundFile):
      content.sound = UNNotificationSound(named: UNNotificationSoundName(soundFile))
    }

    if !decision.sound.isSilent, !isQuiet,
      let container,
      let dedupeKey = NotificationSoundDedupeKey(notice: shown.notice)
    {
      let ledgerFile = AppGroupFile.notificationSoundLedger(in: container)
      var ledger = ledgerFile.read() ?? NotificationSoundLedger()
      ledger.record(dedupeKey, source: .push, now: now)
      try? ledgerFile.write(ledger)
    }

    if isQuiet {
      content.interruptionLevel = .passive
      content.sound = nil
    }
    content.userInfo = shown.notice.userInfo
    contentHandler(content)
  }

  override func serviceExtensionTimeWillExpire() {
    if let contentHandler, let fallback { contentHandler(fallback) }
  }
}

extension PushNotice.Kind {
  /// The face a Bot makes about it.
  nonisolated fileprivate var mood: BotMood {
    switch self {
    case .permission, .error: .needs
    case .turnEnded, .routineEnded: .done
    default: .idle
    }
  }
}

extension Logger {
  nonisolated static let notifications = Logger(subsystem: "cn.sparkon.tutti.ios", category: "notifications")
}
