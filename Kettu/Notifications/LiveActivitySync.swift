import Foundation
import KettuKit

/// Selects the single global highest-priority Live Activity draft across all live paired hosts.
///
/// Unified priority order matching desktop `Notifier` and the high-fidelity design spec:
/// 1. `waiting` (pending permissions/questions, 30m stale horizon)
/// 2. `error` (recent unread failed turn, 15m TTL)
/// 3. `running` (active session, 30m rolling stale horizon; hidden in needs-you-only mode)
/// 4. `turn-ended` (recently completed unread turn, 2m TTL; hidden in needs-you-only mode)
/// 5. `limit` (only when at least one session was paused by a reached limit within 30m; hidden in needs-you-only mode)
/// 6. a session waiting on background tasks (as long as they run; right after its reply it stands at 4)
enum LiveActivityPicker {
  private static let activeStaleHorizon: TimeInterval = 30 * 60
  private static let errorMaxAge: TimeInterval = 15 * 60
  private static let endedMaxAge: TimeInterval = 2 * 60
  private static let limitSessionMaxAge: TimeInterval = 30 * 60

  /// Aggregates across all live paired hosts and returns the single global winning draft, or nil
  /// when no host has actionable content to display. `carded` is what has a card of its own because
  /// the user follows it; it still counts, but is not shown running here a second time.
  @MainActor
  static func pickGlobal(
    hosts: [HostModel],
    knownById: [String: KnownHost],
    states: [String: NotificationsState],
    asks: PendingAsks,
    focusedSession: SessionRef? = nil,
    showDetails: Bool,
    includeProgress: Bool,
    carded: [Follow.Subject] = [],
    requireFaceIDToAllow: Bool,
    dismissed: LocalActivitySnapshot,
    waits: BackgroundWaits = BackgroundWaits(),
    now: Date = .now
  ) -> LocalActivityDraft? {
    let liveHosts = hosts.filter { !$0.wasRemoved && $0.isLive }
    guard !liveHosts.isEmpty else { return nil }

    // Cross-host totals used to keep multi-computer "+N" counters accurate on the single island.
    var totalWaiting = 0
    var totalRunning = 0
    for host in liveHosts {
      let choices = states[host.id]?.choices ?? NotificationChoices()
      let muted = Set(choices.muted)
      let visible = host.summaries.values.filter {
        $0.archivedAt == nil && $0.prepared == nil && !muted.contains($0.id)
      }
      if choices.permission {
        // bot_work 工作会话只读不可直接审批，已升级的请求由 bot_main 计入，避免重复计数与非法快捷审批。
        totalWaiting += visible.filter { $0.origin != .botWork }.reduce(0) { $0 + $1.permissionCount }
      }
      if includeProgress {
        totalRunning += visible.count { $0.work == .running }
      }
    }

    var best: LocalActivityDraft?
    for host in liveHosts {
      let choices = states[host.id]?.choices ?? NotificationChoices()
      let hostFocusedId = focusedSession?.hostId == host.id ? focusedSession?.sessionId : nil
      guard
        let candidate = pickForHost(
          host: host,
          knownHost: knownById[host.id],
          choices: choices,
          asks: asks,
          focusedSessionId: hostFocusedId,
          showDetails: showDetails,
          includeProgress: includeProgress,
          carded: carded,
          requireFaceIDToAllow: requireFaceIDToAllow,
          dismissed: dismissed,
          waits: waits,
          globalWaitingCount: totalWaiting,
          globalRunningCount: totalRunning,
          now: now
        )
      else { continue }
      if let current = best {
        if LiveActivitySessionPicker.isPreferred(
          candidatePriority: candidate.priority,
          candidateFocused: candidate.isFocused,
          candidateTimestamp: candidate.sortTimestamp,
          overPriority: current.priority,
          currentFocused: current.isFocused,
          currentTimestamp: current.sortTimestamp
        ) {
          best = candidate
        }
      } else {
        best = candidate
      }
    }
    return best
  }

  /// The project a session belongs to, or nothing for a Bot's own chat and a session without one,
  /// whose folder is only where it runs.
  @MainActor
  private static func projectName(of session: SessionSummary, on host: HostModel) -> String {
    session.origin == .botMain || session.scratch ? "" : host.projectName(session.projectPath)
  }

  @MainActor
  private static func pickForHost(
    host: HostModel,
    knownHost: KnownHost?,
    choices: NotificationChoices,
    asks: PendingAsks,
    focusedSessionId: String?,
    showDetails: Bool,
    includeProgress: Bool,
    carded: [Follow.Subject],
    requireFaceIDToAllow: Bool,
    dismissed: LocalActivitySnapshot,
    waits: BackgroundWaits,
    globalWaitingCount: Int,
    globalRunningCount: Int,
    now: Date
  ) -> LocalActivityDraft? {
    let nowMs = now.timeIntervalSince1970 * 1000
    // How long ago something was, from the host's own times.
    let hostNowMs = host.clock.hostMs(now)
    let signingId = knownHost?.signingId ?? Relay.hostId(publicKey: Data(host.id.utf8))
    let hostName = host.displayName
    let platform = host.info.system
    let muted = Set(choices.muted)

    let visible = host.summaries.values.filter {
      $0.archivedAt == nil && $0.prepared == nil && !muted.contains($0.id)
    }

    // P1: waiting permission / question requests (highest priority)
    if choices.permission {
      // 排除只读 bot_work 子会话，仅对可直接审批的会话（含 bot_main 上报卡片）展示灵动岛快捷审批。
      let waiting = visible.filter { $0.permissionCount > 0 && $0.origin != .botWork }
      if let picked = LiveActivitySessionPicker.pickByTimestamp(
        waiting, focusedSessionId: focusedSessionId, id: \.id, timestamp: \.updatedAt)
      {
        let latest = picked.session
        let hostCount = waiting.reduce(0) { $0 + $1.permissionCount }
        var fields: [String: JSONValue] = [
          "kind": "waiting",
          "count": .int(max(hostCount, globalWaitingCount)),
        ]
        // The body keeps its English verb, which the card takes off; an alert shows this instead.
        var asked: String?
        if showDetails {
          fields["sessionId"] = .string(latest.id)
          fields["title"] = .string(latest.shownTitle)
          fields["agentId"] = .string(latest.agentId)
          let since = asks.askedAt(host, latest.id) ?? latest.updatedAt
          fields["since"] = .double(since)
          let project = projectName(of: latest, on: host)
          if !project.isEmpty {
            fields["project"] = .string(project)
            fields["repo"] = .bool(host.isRepository(latest.projectPath) == true)
          }

          if let ask = asks.ask(host, latest.id) {
            if case .permission(let tool) = ask { asked = tool.askedLine(folder: latest.folder) }
            if let line = requestLine(ask, folder: latest.folder) {
              fields["body"] = .string(line)
            }
            switch ask {
            case .permission(let tool):
              let words = RequestSummary(tool, folder: latest.folder)
              if let text = words.ask { fields["ask"] = .string(text) }
              if let caution = words.caution { fields["caution"] = .string(caution) }
              fields["actionKind"] = .string(actionKind(for: tool.toolKind))
              let diff = diffCounts(in: tool.content)
              if let added = diff.added { fields["diffAdded"] = .int(added) }
              if let removed = diff.removed { fields["diffRemoved"] = .int(removed) }
              let risk = tool.effectivePermissionRisk
              if risk == .destructive {
                // Destructive permissions only offer Deny and Open on Lock Screen / Dynamic Island.
                fields["risk"] = .string(PermissionRisk.destructive.rawValue)
                if let perm = tool.permission {
                  fields["requestId"] = .string(perm.requestId)
                  if let deny = denyOptionJSON(from: perm) {
                    fields["denyOnly"] = deny
                  }
                }
              } else if let perm = tool.permission, fitsInlineApproval(tool, folder: latest.folder) {
                fields["requestId"] = .string(perm.requestId)
                if requireFaceIDToAllow {
                  // Face ID approval lock hides Allow while keeping Deny available without unlocking.
                  fields["requireFaceIDToAllow"] = .bool(true)
                  if let deny = denyOptionJSON(from: perm) {
                    fields["denyOnly"] = deny
                  }
                } else {
                  if let actions = pushActionsJSON(from: perm) {
                    fields["actions"] = actions
                  }
                  if let quick = permissionQuickOptionsJSON(from: perm, risky: risk != .safe) {
                    fields["quickOptions"] = quick
                  }
                }
              }
            case .questions(let tool):
              fields["actionKind"] = "question"
              if let perm = tool.permission, let questions = perm.questions, !questions.isEmpty {
                if let first = questions.first, !first.question.isEmpty {
                  fields["body"] = .string(first.question)
                }
                fields["requestId"] = .string(perm.requestId)
                if let quick = questionQuickOptionsJSON(from: questions) {
                  fields["quickOptions"] = quick
                }
              }
            default:
              fields["actionKind"] = "review"
            }
          }
        } else {
          fields["redacted"] = .bool(true)
        }
        let isQuestion = fields["actionKind"]?.stringValue == "question"
        let alertTitle =
          showDetails
          ? latest.shownTitle
          : (isQuestion ? String(localized: "Agent question") : String(localized: "Needs approval"))
        let alertBody =
          showDetails
          ? (asked ?? fields["body"]?.stringValue
            ?? (isQuestion
              ? String(localized: "A question is waiting for your choice")
              : String(localized: "A request is waiting for your confirmation")))
          : hostName
        let soundState = LiveActivitySoundState(
          kind: .waiting,
          host: signingId,
          sessionId: latest.id,
          agentId: latest.agentId,
          requestId: fields["requestId"]?.stringValue,
          waitingCount: max(hostCount, globalWaitingCount),
          dismissKey: nil,
          scenario: .approval)
        return makeDraft(
          priority: 1, sortTimestamp: latest.updatedAt, isFocused: picked.isFocused,
          hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
          fields: fields, nowMs: nowMs, staleDate: now.addingTimeInterval(activeStaleHorizon),
          dismissKey: nil, soundState: soundState, alertTitle: alertTitle, alertBody: alertBody)
      }
    }

    // P2: recent unread error session within the 15-minute window
    if choices.errors {
      let errored = visible.filter { summary in
        guard summary.attention == .error, summary.lastTurn?.reason != .limit else { return false }
        let at = summary.lastTurn?.endedAt ?? summary.updatedAt
        guard let atInt = GeometrySafety.finiteInt(at), (hostNowMs - at) <= errorMaxAge * 1000 else { return false }
        let key = "error:\(host.id):\(summary.id):\(atInt)"
        return !dismissed.isDismissed(key, now: now)
      }
      if let picked = LiveActivitySessionPicker.pickByTimestamp(
        errored, focusedSessionId: focusedSessionId, id: \.id,
        timestamp: { $0.lastTurn?.endedAt ?? $0.updatedAt })
      {
        let latest = picked.session
        let endedAt = latest.lastTurn?.endedAt ?? latest.updatedAt
        let endedKey = GeometrySafety.finiteInt(endedAt).map(String.init) ?? "invalid"
        let dismissKey = "error:\(host.id):\(latest.id):\(endedKey)"
        var fields: [String: JSONValue] = [
          "kind": "error",
          "sessionId": .string(latest.id),
          "dismissKey": .string(dismissKey),
        ]
        if showDetails {
          fields["agentId"] = .string(latest.agentId)
          fields["title"] = .string(latest.shownTitle)
          if let err = latest.lastTurn?.error, !err.isEmpty {
            fields["body"] = .string(err)
          }
          if let code = latest.lastTurn?.exitCode {
            fields["exitCode"] = .int(code)
          }
          let project = projectName(of: latest, on: host)
          if !project.isEmpty {
            fields["project"] = .string(project)
            fields["repo"] = .bool(host.isRepository(latest.projectPath) == true)
          }
        } else {
          fields["redacted"] = .bool(true)
        }
        let stale = Date(timeIntervalSince1970: (endedAt / 1000) + errorMaxAge)
        let alertTitle = showDetails ? latest.shownTitle : String(localized: "Session error")
        let alertBody =
          showDetails
          ? (fields["body"]?.stringValue ?? String(localized: "A session stopped with an error"))
          : hostName
        let soundState = LiveActivitySoundState(
          kind: .error,
          host: signingId,
          sessionId: latest.id,
          agentId: latest.agentId,
          dismissKey: dismissKey,
          scenario: .error)
        return makeDraft(
          priority: 2, sortTimestamp: endedAt, isFocused: picked.isFocused,
          hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
          fields: fields, nowMs: nowMs, staleDate: stale, dismissKey: dismissKey,
          soundState: soundState, alertTitle: alertTitle, alertBody: alertBody)
      }
    }

    // "Only what needs you" stops after requests and errors, as the hosts do.
    guard includeProgress else { return nil }

    // P3: running session (prefer focused session or its running child, then top-level session).
    let running = visible.filter { $0.work == .running }
    let uncarded = running.filter { summary in !carded.contains { $0.covers(summary, on: host.id) } }
    if let picked = LiveActivitySessionPicker.pickRunning(
      uncarded, focusedSessionId: focusedSessionId, id: \.id, parentId: \.parentId,
      timestamp: { $0.turnStartedAt ?? $0.updatedAt })
    {
      let active = picked.session
      let started = active.turnStartedAt ?? active.updatedAt
      var fields: [String: JSONValue] = [
        "kind": "running",
        "sessionId": .string(active.id),
        "turnStartedAt": .double(host.clock.local(started)),
        "runningCount": .int(max(running.count, globalRunningCount)),
      ]
      if showDetails {
        fields["agentId"] = .string(active.agentId)
        fields["title"] = .string(active.shownTitle)
        let project = projectName(of: active, on: host)
        if !project.isEmpty {
          fields["project"] = .string(project)
          fields["repo"] = .bool(host.isRepository(active.projectPath) == true)
        }
        if let phase = active.phase, !phase.isEmpty {
          fields["phase"] = .string(phase)
        }
        if let activity = active.activity {
          fields["activityKind"] = .string(activity.toolKind.rawValue)
          if let text = activity.displayText {
            fields["body"] = .string(String(text.prefix(140)))
          }
        }
        if let plan = active.plan, plan.total > 0 {
          var planObj: [String: JSONValue] = [
            "done": .int(plan.done),
            "total": .int(plan.total),
          ]
          if let current = plan.current?.text, !current.isEmpty {
            planObj["current"] = .string(current)
          }
          if let lastCompleted = plan.lastCompleted?.text, !lastCompleted.isEmpty {
            planObj["lastCompleted"] = .string(lastCompleted)
          }
          fields["plan"] = .object(planObj)
        }
      } else {
        fields["redacted"] = .bool(true)
      }
      let soundState = LiveActivitySoundState(
        kind: .running,
        host: signingId,
        sessionId: active.id,
        agentId: active.agentId,
        scenario: nil)
      return makeDraft(
        priority: 3, sortTimestamp: started, isFocused: picked.isFocused,
        hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
        fields: fields, nowMs: nowMs, staleDate: now.addingTimeInterval(activeStaleHorizon),
        dismissKey: nil, soundState: soundState, alertTitle: "", alertBody: "")
    }

    // P4: recently finished unread turn within the 2-minute window (outranks plan limits). A reply
    // that left background tasks is as new, and says that they still run.
    let doneAt = { (summary: SessionSummary) in waits.endedAt(summary, host: host.id) ?? summary.updatedAt }
    let replied = visible.filter { summary in
      guard choices.turnEnded, summary.attention == .unread,
        let last = summary.lastTurn,
        last.reason != .failed && last.reason != .limit && last.reason != .cancelled,
        !carded.contains(.session(hostId: host.id, sessionId: summary.id))
      else { return false }
      return !dismissed.isDismissed(replyKey(summary, last, on: host), now: now)
    }
    if let picked = LiveActivitySessionPicker.pickByTimestamp(
      replied.filter { (hostNowMs - doneAt($0)) <= endedMaxAge * 1000 },
      focusedSessionId: focusedSessionId, id: \.id, timestamp: doneAt)
    {
      return replyDraft(
        of: picked.session, on: host, priority: 4, at: doneAt(picked.session), isFocused: picked.isFocused,
        signingId: signingId, showDetails: showDetails, now: now)
    }

    // P5 (D3): plan limit ONLY when at least one session was recently paused by a reached limit (30m cap).
    // Never displays idle accounts with exhausted weekly limits that did not interrupt active work.
    if choices.planLimits != false {
      let limitPaused = visible.filter { summary in
        guard summary.lastTurn?.reason == .limit else { return false }
        let at = summary.lastTurn?.endedAt ?? summary.updatedAt
        guard let atInt = GeometrySafety.finiteInt(at), (hostNowMs - at) <= limitSessionMaxAge * 1000 else {
          return false
        }
        if let resetsAt = summary.lastTurn?.limit?.resetsAt, resetsAt <= nowMs { return false }
        let key = "limit:\(host.id):\(summary.agentId):\(atInt)"
        return !dismissed.isDismissed(key, now: now)
      }
      if let paused = limitPaused.max(by: {
        ($0.lastTurn?.endedAt ?? $0.updatedAt) < ($1.lastTurn?.endedAt ?? $1.updatedAt)
      }) {
        let pausedAt = paused.lastTurn?.endedAt ?? paused.updatedAt
        let pausedKey = GeometrySafety.finiteInt(pausedAt).map(String.init) ?? "invalid"
        let dismissKey = "limit:\(host.id):\(paused.agentId):\(pausedKey)"
        var fields: [String: JSONValue] = [
          "kind": "limit",
          "agentId": .string(paused.agentId),
          "pausedSessions": .int(limitPaused.count),
          "dismissKey": .string(dismissKey),
        ]
        if let lim = paused.lastTurn?.limit {
          if !lim.label.isEmpty { fields["label"] = .string(lim.label) }
          if showDetails, !lim.account.isEmpty { fields["planLabel"] = .string(lim.account) }
          if let resetsAt = lim.resetsAt { fields["resetsAt"] = .double(resetsAt) }
        }
        if !showDetails {
          fields["redacted"] = .bool(true)
        }
        let capDate = Date(timeIntervalSince1970: (pausedAt / 1000) + limitSessionMaxAge)
        let resetsDate = paused.lastTurn?.limit?.resetsAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        let stale = resetsDate.map { min(capDate, $0) } ?? capDate
        let alertTitle = String(localized: "Plan limit")
        let alertBody =
          showDetails
          ? (fields["label"]?.stringValue ?? String(localized: "A subscription limit needs attention"))
          : hostName
        let soundState = LiveActivitySoundState(
          kind: .limit,
          host: signingId,
          agentId: paused.agentId,
          dismissKey: dismissKey,
          scenario: .error)
        return makeDraft(
          priority: 5, sortTimestamp: pausedAt, isFocused: false,
          hostId: host.id, signingId: signingId, hostName: hostName, platform: platform,
          fields: fields, nowMs: nowMs, staleDate: stale, dismissKey: dismissKey,
          soundState: soundState, alertTitle: alertTitle, alertBody: alertBody)
      }
    }

    // P6: a session that waits on background tasks, for as long as they run: one whose reply is not
    // read yet, or one that keeps its turn open meanwhile. Anything newer goes first.
    let background = visible.filter { summary in
      guard summary.work.isBackground else { return false }
      if summary.lastTurn != nil { return replied.contains { $0.id == summary.id } }
      return summary.status.isRunning && !carded.contains { $0.covers(summary, on: host.id) }
    }
    if let picked = LiveActivitySessionPicker.pickByTimestamp(
      background, focusedSessionId: focusedSessionId, id: \.id, timestamp: doneAt)
    {
      return replyDraft(
        of: picked.session, on: host, priority: 6, at: doneAt(picked.session), isFocused: picked.isFocused,
        signingId: signingId, showDetails: showDetails, now: now)
    }

    return nil
  }

  /// One reply keeps its key while its background tasks run and once they are done, so that it
  /// alerts once and stays away when the user put it away.
  @MainActor
  private static func replyKey(_ summary: SessionSummary, _ last: LastTurn, on host: HostModel) -> String {
    let ended = GeometrySafety.finiteInt(last.endedAt).map(String.init) ?? "invalid"
    return "ended:\(host.id):\(summary.id):\(ended)"
  }

  /// A session that replied: done, or still waiting on background tasks.
  @MainActor
  private static func replyDraft(
    of latest: SessionSummary, on host: HostModel, priority: Int, at: Double, isFocused: Bool, signingId: String,
    showDetails: Bool, now: Date
  ) -> LocalActivityDraft {
    let last = latest.lastTurn
    let dismissKey = last.map { replyKey(latest, $0, on: host) }
    var fields: [String: JSONValue] = [
      "kind": "turn-ended",
      "sessionId": .string(latest.id),
    ]
    if let dismissKey { fields["dismissKey"] = .string(dismissKey) }
    var stale = Date(timeIntervalSince1970: (at / 1000) + endedMaxAge)
    var status = String(localized: "Turn finished")
    if case .background(let tasks) = latest.work {
      fields["waitsOnBackground"] = .bool(true)
      if let tasks { fields["backgroundTasks"] = .int(tasks) }
      stale = now.addingTimeInterval(activeStaleHorizon)
      status = BackgroundWords.replied(tasks: tasks)
    }
    if showDetails {
      fields["agentId"] = .string(latest.agentId)
      fields["title"] = .string(latest.shownTitle)
      if let workedMs = last?.workedMs, workedMs >= 0 {
        fields["workedMs"] = .double(workedMs)
      }
      let changed = last?.changedFiles ?? 0
      if changed > 0 { fields["changedFiles"] = .int(changed) }
      if let number = latest.openPullRequest { fields["pullRequest"] = .int(number) }
      if let summary = last?.summary, !summary.isEmpty {
        fields["body"] = .string(summary)
      } else if changed > 0 {
        fields["body"] = .string(
          changed == 1 ? String(localized: "1 file changed") : String(localized: "\(changed) files changed"))
      }
      let project = projectName(of: latest, on: host)
      if !project.isEmpty {
        fields["project"] = .string(project)
        fields["repo"] = .bool(host.isRepository(latest.projectPath) == true)
      }
    } else {
      fields["redacted"] = .bool(true)
    }
    let scenario =
      KettuNotificationSoundScenario.scenario(
        for: .turnEnded,
        sessionOrigin: latest.origin,
        hasParentSession: latest.parentId != nil) ?? .turnEnded
    fields["soundScenario"] = .string(scenario.rawValue)
    let body = latest.work.isBackground ? nil : fields["body"]?.stringValue
    // An open turn has not replied yet, so it makes no sound.
    let soundState = LiveActivitySoundState(
      kind: last == nil ? .running : .ended,
      host: signingId,
      sessionId: latest.id,
      agentId: latest.agentId,
      dismissKey: dismissKey,
      scenario: last == nil ? nil : scenario)
    return makeDraft(
      priority: priority, sortTimestamp: at, isFocused: isFocused,
      hostId: host.id, signingId: signingId, hostName: host.displayName, platform: host.info.system,
      fields: fields, nowMs: now.timeIntervalSince1970 * 1000, staleDate: stale, dismissKey: dismissKey,
      soundState: soundState, alertTitle: showDetails ? latest.shownTitle : status,
      alertBody: showDetails ? (body ?? status) : host.displayName)
  }

  private static func makeDraft(
    priority: Int, sortTimestamp: Double, isFocused: Bool,
    hostId: String, signingId: String, hostName: String, platform: String?,
    fields: [String: JSONValue], nowMs: Double, staleDate: Date?, dismissKey: String?,
    soundState: LiveActivitySoundState, alertTitle: String, alertBody: String
  ) -> LocalActivityDraft {
    var fingerprint = fields
    fingerprint["host"] = .string(signingId)
    fingerprint["hostName"] = .string(hostName)

    let isRunning = fields["kind"] == "running"
    var urgent = fingerprint
    if isRunning {
      // Exclude high-frequency running progress text/phase churn from the urgent key so local
      // updates coalesce smoothly instead of bouncing the Dynamic Island icon every 2 seconds.
      urgent.removeValue(forKey: "body")
      urgent.removeValue(forKey: "phase")
      urgent.removeValue(forKey: "activityKind")
      urgent.removeValue(forKey: "turnStartedAt")
    }

    var payload = fingerprint
    payload["v"] = 1
    payload["at"] = .double(nowMs)
    payload["tag"] = "local-activity"

    return LocalActivityDraft(
      priority: priority, sortTimestamp: sortTimestamp, isFocused: isFocused,
      appHostId: hostId, platform: platform, fingerprint: .object(fingerprint),
      urgentFingerprint: .object(urgent), isRunning: isRunning,
      payload: .object(payload), staleDate: staleDate, dismissKey: dismissKey,
      soundState: soundState, alertTitle: alertTitle, alertBody: alertBody)
  }

  /// Aligns local inline-approval eligibility with desktop `allowOnceOption` so buttons never
  /// appear locally and vanish when background APNs takes over.
  private static func fitsInlineApproval(_ tool: ToolEntry, folder: String?) -> Bool {
    switch tool.toolKind {
    case .execute, .edit, .delete, .move: AskedSubject(tool, folder: folder).isWholeInLine
    default: false
    }
  }

  private static func actionKind(for kind: ToolEntry.Kind) -> String {
    switch kind {
    case .execute: "execute"
    case .edit, .delete, .move: "edit"
    default: "review"
    }
  }

  private static func requestLine(_ ask: OpenRequest, folder: String?) -> String? {
    guard case .permission(let tool) = ask else { return nil }
    let request = AskedSubject(tool, folder: folder)
    if request.isMissing { return request.missingWords }
    let subject = request.line
    switch tool.toolKind {
    case .execute: return "Run \(subject)"
    case .edit: return "Edit \(subject)"
    case .delete: return "Delete \(subject)"
    case .move: return "Move \(subject)"
    case .read: return "Read \(subject)"
    case .fetch: return "Fetch \(subject)"
    default: return tool.title
    }
  }

  private static func diffCounts(in content: [ToolContent]) -> (added: Int?, removed: Int?) {
    var added = 0
    var removed = 0
    var hasDiff = false
    for item in content {
      switch item {
      case .digest(let d) where d.of == .diff:
        if let a = d.added {
          added += a
          hasDiff = true
        }
        if let r = d.removed {
          removed += r
          hasDiff = true
        }
      case .diff(let diff):
        let counts = diff.lineCounts
        added += counts.added
        removed += counts.removed
        hasDiff = true
      default:
        break
      }
    }
    return hasDiff ? (added, removed) : (nil, nil)
  }

  private static func denyOptionJSON(from perm: PendingPermission) -> JSONValue? {
    guard
      let deny = perm.options.first(where: { $0.kind == .rejectOnce })
        ?? perm.options.first(where: { !$0.kind.allows })
    else { return nil }
    return ["optionId": .string(deny.id), "label": .string(deny.name)]
  }

  private static func pushActionsJSON(from perm: PendingPermission) -> JSONValue? {
    guard
      let allow = perm.options.first(where: { $0.kind == .allowOnce }) ?? perm.options.first(where: { $0.kind.allows })
    else { return nil }
    var obj: [String: JSONValue] = [
      "allow": ["optionId": .string(allow.id), "label": .string(allow.name)]
    ]
    if let deny = denyOptionJSON(from: perm) {
      obj["deny"] = deny
    }
    return .object(obj)
  }

  /// Builds single-select question quick options (2-3 inline options; 4+ shows 1 recommended option
  /// plus "View all N options"; multi-question/multi-select/secret routes straight to the app).
  private static func questionQuickOptionsJSON(from questions: [PendingQuestion]) -> JSONValue? {
    guard let first = questions.first else { return nil }
    let count = questions.count
    let total = first.options.count
    if count > 1 || first.multiSelect || first.secret || total == 0 {
      return .object([
        "target": "question",
        "total": .int(total),
        "questionCount": .int(count),
        "multiSelect": .bool(first.multiSelect),
        "items": .array([]),
      ])
    }

    let parsed: [(index: Int, label: String, recommended: Bool)] = first.options.enumerated().map { idx, opt in
      let (clean, rec) = stripRecommended(opt.label)
      return (idx, clean, rec)
    }

    let chosen: [(index: Int, label: String, recommended: Bool)] =
      if parsed.count <= LiveQuickOptions.maxItems {
        parsed
      } else {
        [parsed.first(where: \.recommended) ?? parsed[0]]
      }

    let items: [JSONValue] = chosen.map { item in
      .object([
        "id": .string(String(item.index)),
        "label": .string(String(item.label.prefix(64))),
        "style": .string(item.recommended ? "recommended" : "normal"),
      ])
    }
    return .object([
      "target": "question",
      "total": .int(total),
      "questionCount": 1,
      "multiSelect": false,
      "items": .array(items),
    ])
  }

  /// Builds a 3-way permission option layout (Deny / Allow once / Always allow) for non-destructive
  /// requests that offer `allow_always`.
  private static func permissionQuickOptionsJSON(from perm: PendingPermission, risky: Bool) -> JSONValue? {
    guard !risky,
      let allowOnce = perm.options.first(where: { $0.kind == .allowOnce }),
      let allowAlways = perm.options.first(where: { $0.kind == .allowAlways }),
      let deny = perm.options.first(where: { $0.kind == .rejectOnce })
        ?? perm.options.first(where: { !$0.kind.allows })
    else { return nil }
    return .object([
      "target": "permission",
      "total": 3,
      "questionCount": 1,
      "multiSelect": false,
      "items": .array([
        .object(["id": .string(allowOnce.id), "label": .string(String(allowOnce.name.prefix(48))), "style": "allow"]),
        .object(["id": .string(deny.id), "label": .string(String(deny.name.prefix(48))), "style": "deny"]),
        .object([
          "id": .string(allowAlways.id),
          "label": .string(String(allowAlways.name.prefix(64))),
          "style": "recommended",
        ]),
      ]),
    ])
  }

  private static func stripRecommended(_ raw: String) -> (String, Bool) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    for marker in ["(Recommended)", "（推荐）", "(推荐)"] {
      if trimmed.hasPrefix(marker) {
        return (String(trimmed.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces), true)
      }
      if trimmed.hasSuffix(marker) {
        return (String(trimmed.dropLast(marker.count)).trimmingCharacters(in: .whitespaces), true)
      }
    }
    return (trimmed, false)
  }
}
