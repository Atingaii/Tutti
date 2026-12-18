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
    if let notice = NotificationsModel.notice(of: notification.request.content),
      ThemeSoundManager.shared.playForegroundSound(for: notice.kind)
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
    if let optionId = notice.questionOptionId(for: action) {
      await NotificationsModel.shared.answerOption(notice, optionId: optionId, isQuestion: true, allows: false)
      return
    }
    switch action {
    case PushNotice.allowAction: await NotificationsModel.shared.answer(notice, allow: true)
    case PushNotice.denyAction: await NotificationsModel.shared.answer(notice, allow: false)
    case PushNotice.muteAction: await NotificationsModel.shared.muteFromNotification(notice)
    case UNNotificationDefaultActionIdentifier, PushNotice.openAction: await NotificationsModel.shared.open(notice)
    default: break
    }
  }
}
