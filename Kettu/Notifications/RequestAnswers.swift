import KettuKit
import SwiftUI
import UserNotifications
import WidgetKit
import os

extension NotificationsModel {
  /// How long an answer from a notification or Live Activity may take, within iOS's background budget.
  private static let answerLimit: Duration = .seconds(20)
  /// Duration for which the optimistic confirmation feedback stays visible before transitioning.
  private static let feedbackHold: Duration = .milliseconds(1200)

  /// Answers a request from its notification, Live Activity, or Home Screen widget in the
  /// background without blocking on SwiftUI scene attachment. Immediately renders a brief
  /// optimistic confirmation state on the Live Activity before settling to the next item or ending.
  func answer(_ notice: PushNotice, allow: Bool) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId,
      let optionId = allow ? notice.allow : notice.deny
    else { return }
    // A stale notification may still offer Allow; when Face ID lock is enabled only the app can allow.
    if allow && UserDefaults.standard.bool(forKey: AppLock.allowKey) {
      return await couldNotAnswer(notice, because: String(localized: "Open Tutti to allow this request."))
    }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Answer a request")
    defer { UIApplication.shared.endBackgroundTask(background) }

    let feedbackShownAt = ContinuousClock.now
    let previousCount = await showFeedbackIfActive(
      notice: notice,
      tone: allow ? "allow" : "deny",
      heading: allow ? String(localized: "Allowed once") : String(localized: "Denied"),
      pill: String(localized: "Sending…"))

    do {
      try await BackgroundResponder.withHostClient(
        signingHostId: notice.host, app: app, timeout: Self.answerLimit
      ) { client, _ in
        try await client.respondToPermission(sessionId, requestId: requestId, optionId: optionId)
      }
      await showFeedbackIfActive(
        notice: notice,
        tone: allow ? "allow" : "deny",
        heading: allow ? String(localized: "Allowed once") : String(localized: "Denied"),
        pill: String(localized: "Sent"))
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: feedbackShownAt, previousWaitingCount: previousCount)
    } catch let error as HostRequestError where error.code == "not_found" {
      // Answered elsewhere, or ended, meanwhile: nothing waits for this answer any more.
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: feedbackShownAt, previousWaitingCount: previousCount)
    } catch {
      Logger.notifications.error("Could not answer a request from its notification: \(error.localizedDescription)")
      syncLiveActivitiesNow(force: true)
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get your answer. Open the request to answer it."))
    }
  }

  /// Silently submits a Live Activity or Lock Screen quick option (single-select question index or
  /// permission optionId) without opening the app or waiting for a SwiftUI scene.
  func answerOption(_ notice: PushNotice, optionId: String, isQuestion: Bool, allows: Bool) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId else { return }
    // When Face ID approval lock is enabled, block allowing permissions outside the app while still permitting Deny.
    if !isQuestion && allows && UserDefaults.standard.bool(forKey: AppLock.allowKey) {
      return await couldNotAnswer(notice, because: String(localized: "Open Tutti to allow this request."))
    }
    let choiceIndex: Int? = isQuestion ? Int(optionId) : nil
    if isQuestion && (choiceIndex == nil || choiceIndex! < 0) { return }

    let background = UIApplication.shared.beginBackgroundTask(withName: "Answer a quick option")
    defer { UIApplication.shared.endBackgroundTask(background) }

    let tone = isQuestion ? "option" : (allows ? "allow" : "deny")
    let heading =
      isQuestion
      ? String(localized: "Choice sent")
      : (allows ? String(localized: "Allowed") : String(localized: "Denied"))
    let feedbackShownAt = ContinuousClock.now
    let previousCount = await showFeedbackIfActive(
      notice: notice, tone: tone, heading: heading, pill: String(localized: "Sending…"))

    do {
      try await BackgroundResponder.withHostClient(
        signingHostId: notice.host, app: app, timeout: Self.answerLimit
      ) { client, _ in
        if let choiceIndex {
          try await client.respondToQuestions(
            sessionId, requestId: requestId, answers: [QuestionAnswer(question: 0, choices: [choiceIndex])])
        } else {
          try await client.respondToPermission(sessionId, requestId: requestId, optionId: optionId)
        }
      }
      await showFeedbackIfActive(
        notice: notice, tone: tone, heading: heading, pill: String(localized: "Sent"))
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: feedbackShownAt, previousWaitingCount: previousCount)
    } catch let error as HostRequestError where error.code == "not_found" {
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: feedbackShownAt, previousWaitingCount: previousCount)
    } catch {
      Logger.notifications.error("Could not answer a quick option: \(error.localizedDescription)")
      syncLiveActivitiesNow(force: true)
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get your answer. Open the request to answer it."))
    }
  }

  /// Submits a typed inline notification reply as the custom ("Something else") answer to a
  /// waiting question without opening the app or waiting for a SwiftUI scene.
  func answerQuestionText(_ notice: PushNotice, text: String) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId,
      let answer = PushNotice.questionTextAnswer(from: text)
    else { return }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Reply to a question")
    defer { UIApplication.shared.endBackgroundTask(background) }

    let heading = String(localized: "Answer sent")
    let feedbackShownAt = ContinuousClock.now
    let previousCount = await showFeedbackIfActive(
      notice: notice, tone: "option", heading: heading, pill: String(localized: "Sending…"))

    do {
      try await BackgroundResponder.withHostClient(
        signingHostId: notice.host, app: app, timeout: Self.answerLimit
      ) { client, _ in
        try await client.respondToQuestions(sessionId, requestId: requestId, answers: [answer])
      }
      await showFeedbackIfActive(
        notice: notice, tone: "option", heading: heading, pill: String(localized: "Sent"))
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: feedbackShownAt, previousWaitingCount: previousCount)
    } catch let error as HostRequestError where error.code == "not_found" {
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: feedbackShownAt, previousWaitingCount: previousCount)
    } catch {
      Logger.notifications.error("Could not send inline question reply: \(error.localizedDescription)")
      syncLiveActivitiesNow(force: true)
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get your answer. Open the request to answer it."))
    }
  }

  /// Mutes a session from a Lock Screen notification action without waiting for a SwiftUI scene.
  func muteFromNotification(_ notice: PushNotice) async {
    guard let sessionId = notice.sessionId else { return }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Mute session")
    defer { UIApplication.shared.endBackgroundTask(background) }
    if let liveHost = host(signedAs: notice.host), liveHost.state == .connected, states[liveHost.id] != nil {
      do {
        try await setMuted(true, session: sessionId, on: liveHost)
        await removeDelivered(host: notice.host, sessionId: sessionId)
        syncLiveActivitiesNow(force: true)
        return
      } catch {
        Logger.notifications.error("Could not mute session on live host: \(error.localizedDescription)")
      }
    }
    do {
      try await BackgroundResponder.withHostClient(
        signingHostId: notice.host, app: app, timeout: Self.answerLimit
      ) { _, channel in
        guard let channel else { return }
        let current = try await channel.notifications()
        var list = current.choices.muted.filter { $0 != sessionId }
        list.append(sessionId)
        _ = try await channel.setNotifications(NotificationsUpdate(muted: list))
      }
      await removeDelivered(host: notice.host, sessionId: sessionId)
      syncLiveActivitiesNow(force: true)
    } catch {
      Logger.notifications.error("Could not mute session from notification: \(error.localizedDescription)")
    }
  }

  /// Immediately dismisses the active Live Activity and suppresses re-showing the same terminal state.
  func dismissLiveActivity(dismissKey: String?) async {
    await activities.dismissCurrent(dismissKey: dismissKey)
  }

  @discardableResult
  private func showFeedbackIfActive(
    notice: PushNotice, tone: String, heading: String, pill: String
  ) async -> Int {
    guard activities.hasActive else { return 0 }
    return await activities.showOptimisticFeedback(
      signingHostId: notice.host,
      hostName: notice.hostName,
      agentId: notice.agentId,
      tone: tone,
      heading: heading,
      pill: pill)
  }

  /// Cleans up delivered notifications, holds the optimistic confirmation briefly, then advances
  /// or ends the Live Activity and reloads Home Screen widgets.
  private func finishAnswered(
    _ notice: PushNotice,
    sessionId: String,
    feedbackShownAt: ContinuousClock.Instant,
    previousWaitingCount: Int
  ) async {
    await removeDelivered(tag: notice.tag)
    await removeDelivered(host: notice.host, sessionId: sessionId, kind: .permission)
    WidgetCenter.shared.reloadTimelines(ofKind: "sessions")
    WidgetCenter.shared.reloadTimelines(ofKind: "overview")
    ControlCenter.shared.reloadControls(ofKind: "cn.sparkon.tutti.ios.control.requests")

    let elapsed = ContinuousClock.now - feedbackShownAt
    if elapsed < Self.feedbackHold {
      try? await Task.sleep(for: Self.feedbackHold - elapsed)
    }

    if app != nil {
      syncLiveActivitiesNow(force: true)
    } else if previousWaitingCount <= 1 {
      // Cold background wake for the last pending request: dismiss the island cleanly instead of
      // leaving the optimistic confirmation card hanging until APNs arrives.
      await activities.dismissCurrent(dismissKey: nil)
    }
  }

  private func couldNotAnswer(_ notice: PushNotice, because text: String) async {
    let content = UNMutableNotificationContent()
    content.title = String(localized: "Your answer wasn't sent")
    content.body = text
    content.sound = .default
    content.threadIdentifier = "\(notice.host):\(notice.sessionId ?? "")"
    // Tapping it opens the request; it offers no answers itself.
    var opened = notice
    opened.allow = nil
    opened.deny = nil
    opened.quickOptionIds = nil
    opened.allowsTextReply = nil
    content.userInfo = opened.userInfo
    let request = UNNotificationRequest(identifier: notice.tag, content: content, trigger: nil)
    try? await UNUserNotificationCenter.current().add(request)
  }

  /// 打开通知对应的目标页面：按会话归属合成返回栈，套餐限额与例行任务暂停切至对应 Tab。
  func open(_ notice: PushNotice) async {
    let app = await attachedApp()
    guard let host = host(signedAs: notice.host) else { return }
    switch notice.kind {
    case .deviceRequest:
      // Its sheet shows by itself while it still waits.
      return app.pairingRequests.bringForward(host.id)
    case .deviceJoined:
      app.popToRoot()
      return app.open(.host(host.id))
    case .planLimit:
      app.openExternalUsage(hostId: host.id)
      return
    default: break
    }
    guard let sessionId = notice.sessionId else {
      app.openExternalRoutines(hostId: host.id)
      return
    }
    app.openExternalSession(
      hostId: host.id,
      sessionId: sessionId,
      regular: app.regular,
      hintRoutine: notice.kind == .routineEnded)
  }
}
