import KettuKit
import UIKit
import UserNotifications
import os

/// What iOS tells the app about its notifications: the APNs token, background pushes, and what
/// the user did with a notification.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(
    _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Set before launch ends, so an answer that launched the app reaches it.
    UNUserNotificationCenter.current().delegate = self
    LiveAnswers.answer = { notice, allow in await NotificationsModel.shared.answer(notice, allow: allow) }
    LiveAnswers.answerOption = { notice, optionId, isQuestion, allows in
      await NotificationsModel.shared.answerOption(notice, optionId: optionId, isQuestion: isQuestion, allows: allows)
    }
    LiveAnswers.dismiss = { dismissKey in
      await NotificationsModel.shared.dismissLiveActivity(dismissKey: dismissKey)
    }
    if #unavailable(iOS 26.0) {
      // The bar's material alone marks its edge, with no line across the page.
      let bar = UINavigationBarAppearance()
      bar.configureWithDefaultBackground()
      bar.shadowColor = .clear
      UINavigationBar.appearance().standardAppearance = bar
      UINavigationBar.appearance().compactAppearance = bar
    }
    #if DEBUG
      SystemGallery.start()
    #endif
    return true
  }

  func application(
    _ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?
  ) -> UIInterfaceOrientationMask {
    // Allow all orientations on iPad and unfolded dual-screen phones (iPhone Duo inner display);
    // keep compact phones portrait-locked unless an explicit landscape viewer is active.
    OrientationLock.supportedOrientations(for: window)
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    NotificationsModel.shared.registered(deviceToken: deviceToken)
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
    Logger.notifications.error("Could not register for notifications: \(error.localizedDescription)")
  }

  func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async
    -> UIBackgroundFetchResult
  {
    await NotificationsModel.shared.receivedBackground(userInfo) ? .newData : .noData
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
    -> UNNotificationPresentationOptions
  {
    let content = notification.request.content
    // Put back after it was opened, with the text it keeps: it is no news.
    if content.sound == nil, PushNotice(userInfo: content.userInfo)?.typed != nil { return [.list] }
    if content.interruptionLevel == .passive && content.sound == nil {
      return [.banner, .list]
    }
    guard let notice = NotificationsModel.notice(of: content) else {
      return [.banner, .list, .sound]
    }

    let notifications = NotificationsModel.shared
    let now = Date.now
    // Layer 1 foreground deduplication: skip sound if Live Activity already alerted this event.
    if notifications.hasRecentLiveActivitySound(for: notice, now: now) {
      return [.banner, .list]
    }

    let context = notifications.sessionSoundContext(for: notice)
    let baseLevel: PushInterruptionLevel =
      switch content.interruptionLevel {
      case .timeSensitive: .timeSensitive
      case .passive: .passive
      default: .active
      }
    let preferences = notifications.soundPreferences
    let themeManager = ThemeSoundManager.shared
    let decision = NotificationSoundResolver.resolvePushNotification(
      notice: notice,
      baseInterruptionLevel: baseLevel,
      isStale: false,
      preferences: preferences,
      themeSounds: themeManager.currentSnapshot,
      sessionOrigin: context.origin,
      hasParentSession: context.hasParent)

    if decision.sound.isSilent {
      return [.banner, .list]
    }

    notifications.recordPushSounded(for: notice, now: now)

    // Security/pairing notices (scenario == nil) always play via system default notification sound.
    guard let scenario = decision.scenario else {
      return [.banner, .list, .sound]
    }

    // Play locally via AVAudioPlayer when following a theme sound (which may be .mp3/.m4a) or when
    // local session context remapped the scenario from what the Notification Service Extension saw.
    let extensionScenario = KettuNotificationSoundScenario.scenario(for: notice)
    let needsLocalPlayback =
      (!preferences.hasOverride(for: scenario) && themeManager.hasActiveThemeSound(for: scenario))
      || extensionScenario != scenario
      || content.sound == nil
    if needsLocalPlayback,
      themeManager.playResolvedForegroundSound(decision.sound, scenario: scenario, preferences: preferences)
    {
      return [.banner, .list]
    }
    return [.banner, .list, .sound]
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    guard let notice = NotificationsModel.notice(of: response.notification.request.content) else { return }
    let action = response.actionIdentifier
    if action == PushNotice.questionReplyAction,
      let textResponse = response as? UNTextInputNotificationResponse
    {
      await NotificationsModel.shared.answerQuestionText(notice, text: textResponse.userText)
      return
    }
    if action == PushNotice.botReplyAction, let textResponse = response as? UNTextInputNotificationResponse {
      await NotificationsModel.shared.reply(notice, text: textResponse.userText)
      return
    }
    if let optionId = notice.questionOptionId(for: action) {
      await NotificationsModel.shared.answerOption(
        notice, optionId: optionId, isQuestion: true, allows: false, fromNotification: true)
      return
    }
    switch action {
    case PushNotice.allowAction: await NotificationsModel.shared.answer(notice, allow: true, fromNotification: true)
    case PushNotice.denyAction: await NotificationsModel.shared.answer(notice, allow: false, fromNotification: true)
    case PushNotice.quietAction: NotificationsModel.shared.quietBot(notice)
    case PushNotice.muteAction: await NotificationsModel.shared.muteFromNotification(notice)
    case UNNotificationDefaultActionIdentifier, PushNotice.openAction:
      await NotificationsModel.shared.open(notice, from: response.notification.request)
    default: break
    }
  }
}
