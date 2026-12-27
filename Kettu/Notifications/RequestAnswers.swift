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
  /// background without blocking on SwiftUI scene attachment. Shows a neutral sending state while
  /// the request is in flight and displays the outcome only after the computer accepts it, or
  /// "Already answered or withdrawn" if the request is no longer waiting.
  func answer(_ notice: PushNotice, allow: Bool, fromNotification: Bool = false) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId,
      let optionId = allow ? notice.allow : notice.deny
    else { return }
    // A stale notification may still offer Allow; when Face ID lock is enabled only the app can allow.
    if allow && UserDefaults.standard.bool(forKey: AppLock.allowKey) {
      return await couldNotAnswer(notice, because: String(localized: "Open Tutti to allow this request."))
    }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Answer a request")
    defer { UIApplication.shared.endBackgroundTask(background) }

    let action: LiveActivityAnswerAction = allow ? .allowOnce : .deny
    let previousCount = await showFeedbackIfActive(
      notice: notice, display: LiveActivityAnswerDisplay.display(for: action, phase: .sending))
    let hadActiveLiveActivity = previousCount > 0

    do {
      try await BackgroundResponder.withHostClient(
        signingHostId: notice.host, app: app, timeout: Self.answerLimit
      ) { client, _ in
        try await client.respondToPermission(sessionId, requestId: requestId, optionId: optionId)
      }
      await showFeedbackIfActive(
        notice: notice,
        display: LiveActivityAnswerDisplay.display(for: action, phase: .accepted),
        previousWaitingCount: hadActiveLiveActivity ? previousCount : nil)
      let outcomeShownAt = ContinuousClock.now
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: outcomeShownAt, previousWaitingCount: previousCount)
    } catch let error as HostRequestError where error.isRequestGone {
      host(signedAs: notice.host)?.requestsMayDiffer(sessionId)
      await showFeedbackIfActive(
        notice: notice,
        display: LiveActivityAnswerDisplay.display(for: action, phase: .gone),
        previousWaitingCount: hadActiveLiveActivity ? previousCount : nil)
      let goneShownAt = ContinuousClock.now
      if LiveActivityAnswerDisplay.shouldNotifyGone(
        fromNotification: fromNotification, hadActiveLiveActivity: hadActiveLiveActivity)
      {
        await couldNotAnswer(
          notice, title: String(localized: "Already answered or withdrawn"),
          because: String(localized: "This request was already answered or withdrawn."))
      }
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: goneShownAt, previousWaitingCount: previousCount)
    } catch {
      Logger.notifications.error("Could not answer a request from its notification: \(error.localizedDescription)")
      syncLiveActivitiesNow(force: true)
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get your answer. Open the request to answer it."))
    }
  }

  /// Silently submits a Live Activity or Lock Screen quick option (single-select question index or
  /// permission optionId) without opening the app or waiting for a SwiftUI scene.
  func answerOption(
    _ notice: PushNotice, optionId: String, isQuestion: Bool, allows: Bool, fromNotification: Bool = false
  ) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId else { return }
    // When Face ID approval lock is enabled, block allowing permissions outside the app while still permitting Deny.
    if !isQuestion && allows && UserDefaults.standard.bool(forKey: AppLock.allowKey) {
      return await couldNotAnswer(notice, because: String(localized: "Open Tutti to allow this request."))
    }
    let choiceIndex: Int? = isQuestion ? Int(optionId) : nil
    if isQuestion && (choiceIndex == nil || choiceIndex! < 0) { return }

    let background = UIApplication.shared.beginBackgroundTask(withName: "Answer a quick option")
    defer { UIApplication.shared.endBackgroundTask(background) }

    let action: LiveActivityAnswerAction = isQuestion ? .questionChoice : (allows ? .allowOption : .deny)
    let previousCount = await showFeedbackIfActive(
      notice: notice, display: LiveActivityAnswerDisplay.display(for: action, phase: .sending))
    let hadActiveLiveActivity = previousCount > 0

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
        notice: notice,
        display: LiveActivityAnswerDisplay.display(for: action, phase: .accepted),
        previousWaitingCount: hadActiveLiveActivity ? previousCount : nil)
      let outcomeShownAt = ContinuousClock.now
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: outcomeShownAt, previousWaitingCount: previousCount)
    } catch let error as HostRequestError where error.isRequestGone {
      host(signedAs: notice.host)?.requestsMayDiffer(sessionId)
      await showFeedbackIfActive(
        notice: notice,
        display: LiveActivityAnswerDisplay.display(for: action, phase: .gone),
        previousWaitingCount: hadActiveLiveActivity ? previousCount : nil)
      let goneShownAt = ContinuousClock.now
      if LiveActivityAnswerDisplay.shouldNotifyGone(
        fromNotification: fromNotification, hadActiveLiveActivity: hadActiveLiveActivity)
      {
        await couldNotAnswer(
          notice, title: String(localized: "Already answered or withdrawn"),
          because: String(localized: "This request was already answered or withdrawn."))
      }
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: goneShownAt, previousWaitingCount: previousCount)
    } catch {
      Logger.notifications.error("Could not answer a quick option: \(error.localizedDescription)")
      syncLiveActivitiesNow(force: true)
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get your answer. Open the request to answer it."))
    }
  }

  /// Submits a typed inline notification reply as the custom ("Something else") answer to a
  /// waiting question without opening the app or waiting for a SwiftUI scene. An answer that wasn't
  /// used leaves a notification that keeps what was typed.
  func answerQuestionText(_ notice: PushNotice, text: String) async {
    guard let sessionId = notice.sessionId, let requestId = notice.requestId,
      let answer = PushNotice.questionTextAnswer(from: text), let typed = answer.text
    else { return }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Reply to a question")
    defer { UIApplication.shared.endBackgroundTask(background) }

    let previousCount = await showFeedbackIfActive(
      notice: notice, display: LiveActivityAnswerDisplay.display(for: .questionText, phase: .sending))
    let hadActiveLiveActivity = previousCount > 0

    do {
      try await BackgroundResponder.withHostClient(
        signingHostId: notice.host, app: app, timeout: Self.answerLimit
      ) { client, _ in
        try await client.respondToQuestions(sessionId, requestId: requestId, answers: [answer])
      }
      await showFeedbackIfActive(
        notice: notice,
        display: LiveActivityAnswerDisplay.display(for: .questionText, phase: .accepted),
        previousWaitingCount: hadActiveLiveActivity ? previousCount : nil)
      let outcomeShownAt = ContinuousClock.now
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: outcomeShownAt, previousWaitingCount: previousCount)
    } catch let error as HostRequestError where error.isRequestGone {
      host(signedAs: notice.host)?.requestsMayDiffer(sessionId)
      await showFeedbackIfActive(
        notice: notice,
        display: LiveActivityAnswerDisplay.display(for: .questionText, phase: .gone),
        previousWaitingCount: hadActiveLiveActivity ? previousCount : nil)
      let goneShownAt = ContinuousClock.now
      await couldNotAnswer(
        notice, title: String(localized: "Already answered or withdrawn"),
        because: String(localized: "This request was already answered or withdrawn. You wrote: \(typed)"),
        typed: typed)
      await finishAnswered(
        notice, sessionId: sessionId, feedbackShownAt: goneShownAt, previousWaitingCount: previousCount)
    } catch {
      Logger.notifications.error("Could not send inline question reply: \(error.localizedDescription)")
      syncLiveActivitiesNow(force: true)
      await removeDelivered(tag: notice.tag)
      if PendingSend.mayHaveArrived(error) {
        return await couldNotAnswer(
          notice, title: String(localized: "Your answer may have arrived"),
          because: String(
            localized:
              "\(notice.hostName) didn't answer. Look in the chat before you send it again. You wrote: \(typed)"
          ), typed: typed)
      }
      await couldNotAnswer(
        notice, because: String(localized: "\(notice.hostName) didn't get it. You wrote: \(typed)"), typed: typed)
    }
  }

  /// Sends what was typed under a Bot's notification to that chat, behind a turn still running.
  func reply(_ notice: PushNotice, text: String) async {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let sessionId = notice.sessionId, !text.isEmpty else { return }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Reply to a Bot")
    defer { UIApplication.shared.endBackgroundTask(background) }
    do {
      try await BackgroundResponder.sendMessage(
        signingHostId: notice.host, app: app, timeout: Self.answerLimit, to: sessionId
      ) { client, requestId in
        _ = try await client.queue(sessionId, content: [.text(text)], requestId: requestId)
      }
      await removeDelivered(tag: notice.tag)
    } catch {
      Logger.notifications.error("Could not send a reply to a Bot: \(error.localizedDescription)")
      if PendingSend.mayHaveArrived(error) {
        return await couldNotAnswer(
          notice, title: String(localized: "Your reply may have arrived"),
          because: String(
            localized: "\(notice.hostName) didn't answer. Look in the chat before you send it again. You wrote: \(text)"
          ))
      }
      await couldNotAnswer(
        notice, title: String(localized: "Your reply wasn't sent"),
        because: String(localized: "\(notice.hostName) didn't get it. You wrote: \(text)"))
    }
  }

  /// Lets a Bot's notifications arrive silently for an hour. The phone does this by itself.
  func quietBot(_ notice: PushNotice) {
    guard let key = notice.botKey, let container = AppGroup.container else { return }
    let file = AppGroupFile.quietBots(in: container)
    var quiet = file.read() ?? QuietBots()
    quiet.quiet(key)
    do {
      try file.write(quiet)
    } catch {
      Logger.notifications.error("Could not mute a Bot: \(error.localizedDescription)")
    }
  }

  /// Mutes a session from a Lock Screen notification action without waiting for a SwiftUI scene.
  func muteFromNotification(_ notice: PushNotice) async {
    guard let sessionId = notice.sessionId else { return }
    let background = UIApplication.shared.beginBackgroundTask(withName: "Mute session")
    defer { UIApplication.shared.endBackgroundTask(background) }
    if app?.foreground == true, let liveHost = host(signedAs: notice.host), liveHost.state == .connected,
      states[liveHost.id] != nil
    {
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
      // From the background the card is the host's: the app's own lists may have what is over.
      if app?.foreground == true { syncLiveActivitiesNow(force: true) }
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
    notice: PushNotice,
    display: LiveActivityAnswerDisplay,
    previousWaitingCount: Int? = nil
  ) async -> Int {
    guard activities.hasActive else { return 0 }
    let details = notice.feedbackDetails(showDetails: showDetails)
    return await activities.showOptimisticFeedback(
      signingHostId: notice.host,
      hostName: notice.hostName,
      agentId: details.agentId,
      requestText: details.requestText,
      knownPreviousCount: previousWaitingCount,
      tone: display.tone.rawValue,
      heading: Self.localizedFeedbackText(display.headingKey),
      pill: display.pillKey.map(Self.localizedFeedbackText),
      showsRemainingSubnote: display.showsRemainingSubnote)
  }

  private static func localizedFeedbackText(_ key: String) -> String {
    switch key {
    case "Allowing…": String(localized: "Allowing…")
    case "Denying…": String(localized: "Denying…")
    case "Sending your answer…": String(localized: "Sending your answer…")
    case "Allowed once": String(localized: "Allowed once")
    case "Allowed": String(localized: "Allowed")
    case "Denied": String(localized: "Denied")
    case "Choice sent": String(localized: "Choice sent")
    case "Answer sent": String(localized: "Answer sent")
    case "Already answered or withdrawn": String(localized: "Already answered or withdrawn")
    case "Sent": String(localized: "Sent")
    default: key
    }
  }

  /// Cleans up delivered notifications, holds the settled feedback briefly when a Live Activity is
  /// showing it, then advances or ends the Live Activity and reloads Home Screen widgets.
  private func finishAnswered(
    _ notice: PushNotice,
    sessionId: String,
    feedbackShownAt: ContinuousClock.Instant,
    previousWaitingCount: Int
  ) async {
    await removeDelivered(tag: notice.tag)
    await removeDelivered(host: notice.host, sessionId: sessionId, kind: .permission)
    for kind in AppModel.sessionWidgets { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    ControlCenter.shared.reloadControls(ofKind: "cn.sparkon.tutti.ios.control.requests")

    if previousWaitingCount > 0 {
      let elapsed = ContinuousClock.now - feedbackShownAt
      if elapsed < Self.feedbackHold {
        try? await Task.sleep(for: Self.feedbackHold - elapsed)
      }
    }

    if app?.foreground == true {
      syncLiveActivitiesNow(force: true)
    } else if previousWaitingCount <= 1 {
      // In the background the app's own lists may still have the request, whose card would come back.
      // For the last pending request, dismiss the island cleanly instead of leaving the settled
      // feedback card hanging until APNs arrives.
      await activities.dismissCurrent(dismissKey: nil)
    }
  }

  private func couldNotAnswer(
    _ notice: PushNotice, title: String = String(localized: "Your answer wasn't sent"), because text: String,
    typed: String? = nil
  ) async {
    // Tapping it opens the request; it offers no answers itself.
    let opened = notice.unanswered(typed: typed)
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = text
    content.sound = .default
    content.threadIdentifier = "\(notice.host):\(notice.sessionId ?? "")"
    content.userInfo = opened.userInfo
    let request = UNNotificationRequest(identifier: opened.unansweredId, content: content, trigger: nil)
    try? await UNUserNotificationCenter.current().add(request)
  }

  /// Opens what a notification is about. What was typed under it goes into the session's composer
  /// when nothing is there; else the notification, which iOS took away with the tap, comes back
  /// without a sound, as the text is nowhere else.
  func open(_ notice: PushNotice, from request: UNNotificationRequest) async {
    if let typed = notice.typed, await !putInComposer(typed, of: notice),
      let content = request.content.mutableCopy() as? UNMutableNotificationContent
    {
      content.sound = nil
      let back = UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil)
      try? await UNUserNotificationCenter.current().add(back)
    }
    await open(notice)
  }

  /// False when the composer holds something already, which stays as it is.
  private func putInComposer(_ text: String, of notice: PushNotice) async -> Bool {
    _ = await attachedApp()
    guard let sessionId = notice.sessionId, let model = host(signedAs: notice.host)?.session(sessionId),
      !model.hasDraftContent
    else { return false }
    model.draft = text
    return true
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
      regular: app.usesSplitSelection,
      hintRoutine: notice.kind == .routineEnded)
  }
}
