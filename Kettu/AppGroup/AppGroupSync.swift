import KettuKit
import Observation
import WidgetKit
import os

private nonisolated struct NextChangeGate: Sendable {
  var continuation: CheckedContinuation<Void, Never>?
  var triggered = false
}

extension AppModel {
  /// Keeps what the widgets and the share extension read in the app group's container in step with
  /// the hosts' lists, for as long as the app runs.
  func syncAppGroup() async {
    guard let container = AppGroup.container else { return }
    #if DEBUG
      // The system gallery writes its own snapshots for the widgets.
      if SystemGallery.isOn { return }
    #endif
    async let usage: Void = keepUsage(AppGroupFile.usage(in: container))
    async let choices: Void = keepShareChoices(AppGroupFile.shareChoices(in: container))
    async let sessions: Void = keepSessions(AppGroupFile.sessions(in: container))
    _ = await (usage, choices, sessions)
  }

  private nonisolated static func readFile<T: Codable & Sendable>(_ file: AppGroupFile<T>) async -> T? {
    await Task.detached(priority: .utility) { file.read() }.value
  }

  private nonisolated static func writeFile<T: Codable & Sendable>(_ value: T, to file: AppGroupFile<T>) async throws {
    try await Task.detached(priority: .utility) { try file.write(value) }.value
  }

  private func keepUsage(_ file: AppGroupFile<UsageSnapshot>) async {
    var written = await Self.readFile(file)
    while !Task.isCancelled {
      var snapshot = UsageSnapshot(hosts: usageReadings, previous: written)
      snapshot.hostNames = Dictionary(hosts.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
      snapshot.hostSystems = Dictionary(
        hosts.compactMap { host in host.info.system.map { (host.id, $0) } }, uniquingKeysWith: { a, _ in a })
      if snapshot != written {
        do {
          try await Self.writeFile(snapshot, to: file)
          written = snapshot
          WidgetCenter.shared.reloadAllTimelines()
        } catch {
          Logger.appGroup.error("Could not write the widgets' snapshot: \(error.localizedDescription)")
        }
      }
      await nextChange {
        _ = usageReadings
        _ = hosts.map(\.displayName)
      }
    }
  }

  private func keepShareChoices(_ file: AppGroupFile<ShareChoices>) async {
    var written = await Self.readFile(file)
    while !Task.isCancelled {
      let choices = ShareChoices(hosts: shareLists, previous: written)
      if choices != written {
        do {
          try await Self.writeFile(choices, to: file)
          written = choices
        } catch {
          Logger.appGroup.error("Could not write the share choices: \(error.localizedDescription)")
        }
      }
      await nextChange { _ = shareLists }
      // 适当拉长合并间隔，避免活跃输出期间高频序列化与落盘抢占前台。
      try? await Task.sleep(for: .seconds(3))
    }
  }

  /// What waits and runs on the hosts, including active Bot conversations (`bot_main`) and
  /// running Bot work sessions (`bot_work`), with what waiting requests ask.
  private func keepSessions(_ file: AppGroupFile<SessionsSnapshot>) async {
    var written = await Self.readFile(file)
    let asks = PendingAsks()
    var lastNeedsCount = -1
    while !Task.isCancelled {
      let initialHosts = hosts.filter { !$0.wasRemoved && $0.loaded }
      let initialNodes = initialHosts.flatMap(\.homeTree)
      let initialBotWaiting = waitingBotMainSessions(on: initialHosts)
      let initialNeeds = NeedItem.items(initialNodes.filter(\.needsYou), botWaiting: initialBotWaiting, asks: asks)
      // Fetch details for all waiting sessions (capped at 12) rather than only the first 4 widget
      // rows so the Live Activity always has `requestId`, `actions`, and `quickOptions`.
      var sources: [AskSource] = []
      var seenSessions: Set<SessionRef> = []
      if let focused = focusedSession,
        let focusedHost = initialHosts.first(where: { $0.id == focused.hostId }),
        let summary = focusedHost.summaries[focused.sessionId],
        summary.archivedAt == nil && summary.prepared == nil && summary.origin != .botWork
          && summary.permissionCount > 0
      {
        seenSessions.insert(focused)
        sources.append(AskSource(host: focusedHost, sessionId: summary.id, changedAt: summary.updatedAt))
      }
      for host in initialHosts {
        let waitingSessions = host.summaries.values
          .filter { $0.archivedAt == nil && $0.prepared == nil && $0.origin != .botWork && $0.permissionCount > 0 }
          .sorted { $0.updatedAt > $1.updatedAt }
        for summary in waitingSessions {
          let ref = SessionRef(hostId: host.id, sessionId: summary.id)
          if seenSessions.insert(ref).inserted {
            sources.append(AskSource(host: host, sessionId: summary.id, changedAt: summary.updatedAt))
          }
          if sources.count >= 12 { break }
        }
        if sources.count >= 12 { break }
      }
      if sources.count < 12 {
        for item in initialNeeds.prefix(SessionsSnapshot.shown) {
          guard case .session(let summary) = item.kind else { continue }
          let ref = SessionRef(hostId: item.host.id, sessionId: summary.id)
          if seenSessions.insert(ref).inserted {
            sources.append(AskSource(host: item.host, sessionId: summary.id, changedAt: summary.updatedAt))
          }
        }
      }
      await asks.refresh(sources)
      let loadedHosts = hosts.filter { !$0.wasRemoved && $0.loaded }
      let nodes = loadedHosts.flatMap(\.homeTree)
      let botWaiting = waitingBotMainSessions(on: loadedHosts)
      let needs = NeedItem.items(nodes.filter(\.needsYou), botWaiting: botWaiting, asks: asks)
      let activeHosts = hosts.filter { !$0.wasRemoved }
      let onlineHosts = activeHosts.count { host in
        if case .connected = host.state { return true }
        return false
      }
      let hostNames = Dictionary(activeHosts.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
      let signingIds = Dictionary(
        knownHosts.hosts.compactMap { host in host.signingId.map { (host.id, $0) } },
        uniquingKeysWith: { a, _ in a })
      let requireFaceIDToAllow = UserDefaults.standard.bool(forKey: AppLock.allowKey)
      let startOfDay = Calendar.current.startOfDay(for: .now).timeIntervalSince1970 * 1000
      let waitingSessionRefs = Set(
        needs.compactMap { item -> SessionRef? in
          guard case .session(let summary) = item.kind else { return nil }
          return SessionRef(hostId: item.host.id, sessionId: summary.id)
        })
      var runningBotRows: [SessionsSnapshot.Row] = []
      var runningBotCount = 0
      var finishedBotToday = 0
      for (host, summary) in activeBotSessions(on: loadedHosts) {
        guard let bucket = SessionsSnapshot.classifyBotSession(summary, startOfDayMs: startOfDay) else { continue }
        switch bucket {
        case .waiting:
          break
        case .running:
          let ref = SessionRef(hostId: host.id, sessionId: summary.id)
          guard !waitingSessionRefs.contains(ref) else { continue }
          runningBotCount += 1
          let botName = botDisplayName(for: summary, on: host)
          let title = botSessionTitle(for: summary, on: host, botName: botName)
          runningBotRows.append(
            SessionsSnapshot.Row(running: summary, on: host, title: title, isBot: true, botName: botName))
        case .finishedToday:
          finishedBotToday += 1
        case .idle:
          break
        }
      }
      let finishedToday =
        nodes.count { node in
          !node.running && !node.needsYou && node.updatedAt >= startOfDay
        } + finishedBotToday
      let needsCount = widgetNeedsCount(nodes: nodes, botWaiting: botWaiting)
      let runningCount = nodes.count(where: \.running) + runningBotCount
      let waitingRows = needs.map { item -> SessionsSnapshot.Row in
        if case .session(let summary) = item.kind, summary.origin == .botMain || summary.origin == .botWork {
          let botName = botDisplayName(for: summary, on: item.host)
          let title = botSessionTitle(for: summary, on: item.host, botName: botName)
          return SessionsSnapshot.Row(
            item, asks: asks, signingHostId: signingIds[item.host.id], requireFaceIDToAllow: requireFaceIDToAllow,
            titleOverride: title, isBot: true, botName: botName)
        }
        return SessionsSnapshot.Row(
          item, asks: asks, signingHostId: signingIds[item.host.id], requireFaceIDToAllow: requireFaceIDToAllow)
      }
      let snapshot = SessionsSnapshot(
        needs: needsCount, running: runningCount,
        rows: waitingRows + nodes.filter { $0.running && !$0.needsYou }.map(SessionsSnapshot.Row.init) + runningBotRows,
        onlineHosts: onlineHosts,
        finishedToday: finishedToday > 0 ? finishedToday : nil,
        syncedAt: Date.now.timeIntervalSince1970 * 1000,
        hostNames: hostNames)
      if snapshot != written {
        do {
          try await Self.writeFile(snapshot, to: file)
          written = snapshot
          WidgetCenter.shared.reloadTimelines(ofKind: "sessions")
          WidgetCenter.shared.reloadTimelines(ofKind: "overview")
        } catch {
          Logger.appGroup.error("Could not write the sessions widget's snapshot: \(error.localizedDescription)")
        }
      }
      // Reuse fetched PendingAsks to update the global Live Activity with zero extra RPCs.
      NotificationsModel.shared.syncLiveActivities(asks: asks)
      lastNeedsCount = needsCount
      await nextChange {
        for host in hosts {
          _ = host.summaries
          _ = host.tasks
          _ = host.agents
          _ = host.bots
          _ = host.state
          _ = host.loaded
          _ = host.cachedAt
          _ = host.wasRemoved
        }
      }
      let nextHosts = hosts.filter { !$0.wasRemoved && $0.loaded }
      let nextNeedsCount = widgetNeedsCount(
        nodes: nextHosts.flatMap(\.homeTree), botWaiting: waitingBotMainSessions(on: nextHosts))
      // Refresh immediately whenever pending requests appear or resolve so approval buttons never lag.
      if nextNeedsCount != lastNeedsCount { continue }
      try? await Task.sleep(for: .seconds(2))
    }
  }

  /// Active (non-archived, non-prepared) Bot main and work sessions on loaded hosts, excluding
  /// archived Bot chats.
  private func activeBotSessions(on loadedHosts: [HostModel]) -> [(host: HostModel, summary: SessionSummary)] {
    var result: [(host: HostModel, summary: SessionSummary)] = []
    for host in loadedHosts {
      for summary in host.summaries.values {
        guard summary.archivedAt == nil, summary.prepared == nil, !host.isArchived(summary.id),
          summary.origin == .botMain || summary.origin == .botWork
        else { continue }
        if summary.origin == .botMain,
          let bot = resolvedBot(for: summary, on: host),
          bot.chat(forSessionId: summary.id)?.archived == true
        {
          continue
        }
        result.append((host: host, summary: summary))
      }
    }
    return result
  }

  /// Waiting Bot main sessions on loaded hosts eligible for widget approval rows (excluding
  /// read-only `bot_work` sessions and archived Bot chats).
  private func waitingBotMainSessions(on loadedHosts: [HostModel]) -> [(host: HostModel, summary: SessionSummary)] {
    loadedHosts.flatMap { host in
      host.waitingBotMainSessions
        .filter { summary in
          summary.prepared == nil && !host.isArchived(summary.id)
            && resolvedBot(for: summary, on: host)?.chat(forSessionId: summary.id)?.archived != true
        }
        .map { (host: host, summary: $0) }
    }
  }

  /// Counts total waiting requests across Home nodes and waiting Bot main sessions.
  private func widgetNeedsCount(
    nodes: [HomeNode], botWaiting: [(host: HostModel, summary: SessionSummary)]
  ) -> Int {
    nodes.reduce(0) { $0 + $1.requests }
      + botWaiting.reduce(0) { total, entry in
        if case .waiting(let count) = SessionsSnapshot.classifyBotSession(entry.summary, startOfDayMs: 0) {
          return total + count
        }
        return total
      }
  }

  private func resolvedBot(for summary: SessionSummary, on host: HostModel) -> BotView? {
    guard let ref = summary.bot else { return nil }
    let homeId = ref.homeHostId ?? host.id
    return self.host(homeId)?.bot(ref.botId) ?? host.bot(ref.botId)
  }

  private func botDisplayName(for summary: SessionSummary, on host: HostModel) -> String? {
    let candidate = resolvedBot(for: summary, on: host)?.name ?? summary.bot?.botName
    let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (trimmed?.isEmpty == false) ? trimmed : nil
  }

  private func botSessionTitle(for summary: SessionSummary, on host: HostModel, botName: String?) -> String {
    let bot = resolvedBot(for: summary, on: host)
    let chat = summary.origin == .botMain ? bot?.chat(forSessionId: summary.id) : nil
    let sessionTitle: String? =
      if let channelTitle = chat?.channel?.chatTitle, !channelTitle.isEmpty {
        channelTitle
      } else if let title = chat?.title, !title.isEmpty {
        title
      } else if let title = summary.title, !title.isEmpty {
        title
      } else {
        nil
      }
    let composed = SessionsSnapshot.botRowTitle(botName: botName, sessionTitle: sessionTitle)
    return composed.isEmpty ? summary.shownTitle : composed
  }

  /// Returns once anything `read` touches changes, or immediately if the calling task is cancelled.
  /// Resumes asynchronously on the main actor so `willSet` observation callbacks never re-enter
  /// callers mid-mutation. `Observations` would do, but Swift 6.3, which CI builds with, crashes
  /// compiling it in this target.
  func nextChange(_ read: () -> Void) async {
    guard !Task.isCancelled else { return }
    let gate = OSAllocatedUnfairLock(initialState: NextChangeGate())
    let trigger: @Sendable () -> Void = {
      let pending = gate.withLock { state -> CheckedContinuation<Void, Never>? in
        guard !state.triggered else { return nil }
        state.triggered = true
        defer { state.continuation = nil }
        return state.continuation
      }
      guard let pending else { return }
      Task { @MainActor in pending.resume() }
    }
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let alreadyTriggered = gate.withLock { state -> Bool in
          if state.triggered { return true }
          state.continuation = continuation
          return false
        }
        if alreadyTriggered {
          Task { @MainActor in continuation.resume() }
          return
        }
        withObservationTracking(read) {
          trigger()
        }
      }
    } onCancel: {
      trigger()
    }
  }

  /// A host that removed this device has nothing left to show.
  private var usageReadings: [(id: String, agents: [AgentStatus]?)] {
    hosts.filter { !$0.wasRemoved }.map { host in (host.id, host.loaded ? host.agents : nil) }
  }

  private var shareLists:
    [(
      info: HostInfo, lists: (projects: [Project], sessions: [ShareChoices.Session], agents: [ShareChoices.Agent])?,
      offline: Bool
    )]
  {
    hosts.filter { !$0.wasRemoved }.map { host in
      let offline = if case .hostOffline = host.state { true } else { false }
      guard host.loaded else { return (host.info, nil, offline) }
      let sessions = host.visibleSessions.map {
        ShareChoices.Session(hostId: host.id, summary: $0, projectName: host.projectName($0.projectPath))
      }
      return (host.info, (host.projects, sessions, ShareChoices.Agent.offered(host.agents)), offline)
    }
  }
}

extension Logger {
  static let appGroup = Logger(subsystem: "cn.sparkon.tutti.ios", category: "app-group")
}

extension SessionsSnapshot.Row {
  /// Home 中等待用户处理的请求条目，附带电脑归属、命令标记以及桌面小组件安全内联审批字段。
  fileprivate init(
    _ item: NeedItem, asks: PendingAsks, signingHostId: String?, requireFaceIDToAllow: Bool,
    titleOverride: String? = nil, isBot: Bool? = nil, botName: String? = nil
  ) {
    let hostName = item.host.displayName
    let platform = item.host.info.system
    switch item.kind {
    case .session(let summary):
      let ask = asks.ask(item.host, summary.id, entryId: item.entryId)
      var isCommand = false
      var isQuestion = false
      var optionsCount: Int?
      var requestId: String?
      var allowOptionId: String?
      var denyOptionId: String?
      var line = ask?.widgetLine(folder: summary.projectPath)

      if let ask {
        switch ask {
        case .permission(let tool):
          isCommand = tool.toolKind == .execute
          // Never expose inline Allow on widgets for destructive or file-delete requests.
          if !requireFaceIDToAllow, let perm = tool.permission,
            tool.effectivePermissionRisk != .destructive, tool.toolKind != .delete,
            Self.fitsInlineApproval(tool)
          {
            if let allow = perm.options.first(where: { $0.kind == .allowOnce })
              ?? perm.options.first(where: { $0.kind.allows })
            {
              requestId = perm.requestId
              allowOptionId = allow.id
              denyOptionId =
                (perm.options.first(where: { $0.kind == .rejectOnce })
                ?? perm.options.first(where: { !$0.kind.allows }))?.id
            }
          }
        case .questions(let tool):
          isQuestion = true
          if let first = tool.permission?.questions?.first {
            if !first.question.isEmpty { line = first.question }
            optionsCount = first.options.count
          }
        default:
          break
        }
      }

      self.init(
        hostId: item.host.id, itemId: summary.id, title: titleOverride ?? item.title, agentId: summary.agentId,
        waits: true, line: line, since: item.askedAt, hostName: hostName, platform: platform, isCommand: isCommand,
        signingHostId: signingHostId, requestId: requestId, allowOptionId: allowOptionId,
        denyOptionId: denyOptionId, isQuestion: isQuestion ? true : nil, optionsCount: optionsCount,
        isBot: isBot, botName: botName)
    case .task(let task):
      let step = task.steps.first { $0.state == .needsYou }
      self.init(
        hostId: item.host.id, itemId: task.id, isTask: true, title: task.title, steps: task.steps.map(\.state),
        waits: true, line: step.map { String(localized: "\($0.name) is waiting for you") }, since: item.askedAt,
        hostName: hostName, platform: platform)
    case .run(let need):
      self.init(
        hostId: item.host.id, itemId: need.sessionId, title: item.title, waits: true, since: item.askedAt,
        hostName: hostName, platform: platform)
    }
  }

  /// 判断权限请求是否适合在桌面小组件里直接展示「允许一次」：单行短命令或文件编辑/删除/移动。
  private static func fitsInlineApproval(_ tool: ToolEntry) -> Bool {
    switch tool.toolKind {
    case .execute:
      let raw = (tool.rawInput ?? tool.title).trimmingCharacters(in: .whitespacesAndNewlines)
      return !raw.isEmpty && !raw.contains("\n") && raw.count <= 100
    case .edit, .delete, .move:
      return true
    default:
      return false
    }
  }

  /// 当计划步骤全部标完或无明确步骤名时，将实时运行阶段转为可读中文/英文兜底文案。
  private static func runningPhaseText(_ phase: String?, planAllDone: Bool) -> String? {
    switch phase {
    case "thinking": return String(localized: "Thinking…")
    case "writing": return String(localized: "Writing reply…")
    case "execute": return String(localized: "Running command…")
    case "edit": return String(localized: "Editing files…")
    case "read": return String(localized: "Reading files…")
    case "search": return String(localized: "Searching codebase…")
    case "fetch": return String(localized: "Fetching web…")
    case "compacting": return String(localized: "Compacting context…")
    case "waiting_background": return String(localized: "Waiting for background task…")
    default: return planAllDone ? String(localized: "Wrapping up…") : nil
    }
  }

  /// Running session row for either a Home user session or an active Bot session.
  fileprivate init(
    running summary: SessionSummary, on host: HostModel, title: String? = nil,
    isBot: Bool? = nil, botName: String? = nil
  ) {
    let activityText = summary.activity?.displayText
    let planStep = summary.plan?.current?.text
    let fallbackPhase = Self.runningPhaseText(
      summary.phase, planAllDone: summary.plan.map { $0.total > 0 && $0.done >= $0.total } ?? false)
    let line = (planStep?.isEmpty == false ? planStep : nil) ?? activityText ?? fallbackPhase
    let isCommand =
      (planStep == nil || planStep?.isEmpty == true) && summary.activity?.toolKind == .execute && activityText != nil
    self.init(
      hostId: host.id, itemId: summary.id, title: title ?? summary.shownTitle, agentId: summary.agentId, waits: false,
      line: line, since: summary.turnStartedAt ?? summary.updatedAt,
      hostName: host.displayName, platform: host.info.system, isCommand: isCommand ? true : nil,
      planDone: summary.plan?.done, planTotal: summary.plan?.total,
      isBot: isBot, botName: botName)
  }

  /// 正在运行中的会话或任务条目，携带计划步数与电脑归属供进度环展示。
  fileprivate init(_ node: HomeNode) {
    switch node.kind {
    case .session(let summary):
      self.init(running: summary, on: node.host)
    case .task(let task):
      let step = task.steps.first { $0.state == .running }
      self.init(
        hostId: node.host.id, itemId: task.id, isTask: true, title: task.title, steps: task.steps.map(\.state),
        waits: false, line: step?.name, since: step?.startedAt ?? task.updatedAt,
        hostName: node.host.displayName, platform: node.host.info.system)
    }
  }
}

extension OpenRequest {
  /// What a request asks in one plain line, for a widget: a permission's command or file as the
  /// dock words it; nil for the rest, which the widget says only waits.
  fileprivate func widgetLine(folder: String?) -> String? {
    guard case .permission(let tool) = self else { return nil }
    let subject = PermissionSubject.of(tool, folder: folder)
    if tool.toolKind != .execute ? tool.locations.isEmpty : tool.rawInput == nil { return tool.title }
    switch tool.toolKind {
    case .execute: return String(localized: "Run \(subject)")
    case .edit: return String(localized: "Edit \(subject)")
    case .delete: return String(localized: "Delete \(subject)")
    case .move: return String(localized: "Move \(subject)")
    case .read: return String(localized: "Read file \(subject)")
    case .fetch: return String(localized: "Fetch \(subject)")
    default: return tool.title
    }
  }
}
