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
    async let faces: Void = keepFaces(in: container)
    async let spend: Void = keepSpend(AppGroupFile.usage(in: container))
    _ = await (usage, choices, sessions, faces, spend)
  }

  nonisolated static func readFile<T: Codable & Sendable>(_ file: AppGroupFile<T>) async -> T? {
    await Task.detached(priority: .utility) { file.read() }.value
  }

  nonisolated static func writeFile<T: Codable & Sendable>(_ value: T, to file: AppGroupFile<T>) async throws {
    try await Task.detached(priority: .utility) { try file.write(value) }.value
  }

  private func keepUsage(_ file: AppGroupFile<UsageSnapshot>) async {
    var written = await Self.readFile(file)
    while !Task.isCancelled {
      var snapshot = UsageSnapshot(hosts: usageReadings, previous: written)
      snapshot.spend = await Self.readFile(file)?.spend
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
      var choices = ShareChoices(hosts: shareLists, previous: written)
      choices.bots = shareBots
      if choices != written {
        do {
          try await Self.writeFile(choices, to: file)
          written = choices
        } catch {
          Logger.appGroup.error("Could not write the share choices: \(error.localizedDescription)")
        }
      }
      await nextChange {
        _ = shareLists
        _ = shareBots
      }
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
      let rounds = hosts.map(\.requestRounds)
      let initialHosts = hosts.filter { !$0.wasRemoved && $0.loaded }
      let initialNodes = initialHosts.flatMap(\.homeTree)
      let initialBotWaiting = waitingBotMainSessions(on: initialHosts)
      let initialNeeds = NeedItem.items(initialNodes.filter(\.needsYou), botWaiting: initialBotWaiting, asks: asks)
      // Fetch details for the newest waiting sessions across connected hosts (capped at 12) rather
      // than only the first 4 widget rows so offline hosts take no slots and the Live Activity
      // always has `requestId`, `actions`, and `quickOptions`.
      func candidate(for host: HostModel, _ summary: SessionSummary) -> AskSourcePicker.Candidate<SessionRef> {
        AskSourcePicker.Candidate(
          ref: SessionRef(hostId: host.id, sessionId: summary.id),
          hostId: host.id,
          sessionId: summary.id,
          changedAt: summary.updatedAt,
          sortAt: host.clock.local(summary.updatedAt),
          connected: host.state.isConnected)
      }
      let focusedCandidate: AskSourcePicker.Candidate<SessionRef>? = focusedSession.flatMap { focused in
        guard let focusedHost = initialHosts.first(where: { $0.id == focused.hostId }),
          let summary = focusedHost.summaries[focused.sessionId],
          summary.archivedAt == nil && summary.prepared == nil && summary.origin != .botWork
            && summary.permissionCount > 0
        else { return nil }
        return candidate(for: focusedHost, summary)
      }
      let waitingCandidates = initialHosts.flatMap { host in
        host.summaries.values
          .filter { $0.archivedAt == nil && $0.prepared == nil && $0.origin != .botWork && $0.permissionCount > 0 }
          .map { candidate(for: host, $0) }
      }
      let fallbackCandidates = initialNeeds.prefix(SessionsSnapshot.shown).compactMap {
        item -> AskSourcePicker.Candidate<SessionRef>? in
        guard case .session(let summary) = item.kind else { return nil }
        return candidate(for: item.host, summary)
      }
      let hostsById = Dictionary(initialHosts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      let sources = AskSourcePicker.pick(
        focused: focusedCandidate, waiting: waitingCandidates, fallback: fallbackCandidates
      ).compactMap { picked in
        hostsById[picked.hostId].map { AskSource(host: $0, sessionId: picked.sessionId, changedAt: picked.changedAt) }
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
      var snapshot = SessionsSnapshot(
        needs: needsCount, running: runningCount,
        rows: waitingRows + nodes.filter { $0.running && !$0.needsYou }.map(SessionsSnapshot.Row.init) + runningBotRows,
        onlineHosts: onlineHosts,
        finishedToday: finishedToday > 0 ? finishedToday : nil,
        syncedAt: written?.syncedAt,
        hostNames: hostNames)
      addCards(to: &snapshot, waiting: waitingRows, hosts: activeHosts)
      // The time alone is no reason to draw every widget again.
      if snapshot != written {
        snapshot.syncedAt = Date.now.timeIntervalSince1970 * 1000
        do {
          try await Self.writeFile(snapshot, to: file)
          // Siri knows the Bots and the projects by name.
          let names = { (snapshot: SessionsSnapshot?) in
            (snapshot?.bots ?? []).map(\.name) + (snapshot?.projects ?? []).map(\.name).sorted()
          }
          if names(snapshot) != names(written) { KettuAppShortcuts.updateAppShortcutParameters() }
          written = snapshot
          for kind in Self.sessionWidgets { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
          ControlCenter.shared.reloadAllControls()
        } catch {
          Logger.appGroup.error("Could not write the sessions widget's snapshot: \(error.localizedDescription)")
        }
      }
      // Reuse fetched PendingAsks to update the global Live Activity with zero extra RPCs. What is
      // followed goes first, as the global one leaves it out.
      Following.shared.refresh(waitingRows)
      NotificationsModel.shared.syncLiveActivities(asks: asks)
      lastNeedsCount = needsCount
      // Requests that changed while the above was read and written would go unnoticed below.
      if hosts.map(\.requestRounds) != rounds { continue }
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
          _ = host.clock.measured
          _ = host.requestRounds
        }
      }
      if hosts.map(\.requestRounds) != rounds { continue }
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

  func resolvedBot(for summary: SessionSummary, on host: HostModel) -> BotView? {
    guard let ref = summary.bot else { return nil }
    let homeId = ref.homeHostId ?? host.id
    return self.host(homeId)?.bot(ref.botId) ?? host.bot(ref.botId)
  }

  func botDisplayName(for summary: SessionSummary, on host: HostModel) -> String? {
    let candidate = resolvedBot(for: summary, on: host)?.name ?? summary.bot?.botName
    let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (trimmed?.isEmpty == false) ? trimmed : nil
  }

  func botSessionTitle(for summary: SessionSummary, on host: HostModel, botName: String?) -> String {
    let bot = resolvedBot(for: summary, on: host)
    let chat = summary.origin == .botMain ? bot?.chat(forSessionId: summary.id) : nil
    let sessionTitle: String? =
      if let chat {
        chat.resolvedTitle(summaryTitle: summary.title, isDefault: false)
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
    hosts.filter { !$0.wasRemoved }.map { host in (host.id, host.known.contains(.agents) ? host.agents : nil) }
  }

  private var shareLists:
    [(
      info: HostInfo,
      lists: (
        projects: [Project], sessions: [ShareChoices.Session], agents: [ShareChoices.Agent],
        projectAgents: [String: String]
      )?,
      offline: Bool
    )]
  {
    hosts.filter { !$0.wasRemoved }.map { host in
      let offline = if case .hostOffline = host.state { true } else { false }
      guard host.loaded else { return (host.info, nil, offline) }
      let visible = host.visibleSessions
      let sessions = visible.map {
        ShareChoices.Session(hostId: host.id, summary: $0, projectName: host.projectName($0.projectPath))
      }
      return (
        host.info,
        (
          host.projects, sessions, ShareChoices.Agent.offered(host.agents),
          ShareChoices.projectAgents(from: visible)
        ), offline
      )
    }
  }

  /// The Bots a share can go to, the latest used first.
  private var shareBots: [ShareChoices.Bot] {
    hosts.filter { !$0.wasRemoved }.flatMap { host in host.bots.map { (host, $0) } }
      .sorted { ($0.1.lastActivityAt ?? $0.1.createdAt) > ($1.1.lastActivityAt ?? $1.1.createdAt) }
      .map { ShareChoices.Bot(hostId: $0.id, botId: $1.id, name: $1.name) }
  }
}

extension Logger {
  nonisolated static let appGroup = Logger(subsystem: "cn.sparkon.tutti.ios", category: "app-group")
}

extension SessionsSnapshot.Row {
  /// A request that waits for the user, with what a widget needs to show and answer it.
  fileprivate init(
    _ item: NeedItem, asks: PendingAsks, signingHostId: String?, requireFaceIDToAllow: Bool,
    titleOverride: String? = nil, isBot: Bool? = nil, botName: String? = nil
  ) {
    let hostName = item.host.displayName
    let platform = item.host.info.system
    switch item.kind {
    case .session(let summary):
      self.init(
        hostId: item.host.id, itemId: summary.id, title: titleOverride ?? item.title, agentId: summary.agentId,
        waits: true, since: item.host.clock.local(item.askedAt), hostName: hostName, platform: platform,
        signingHostId: signingHostId,
        isBot: isBot, botName: botName)
      place(summary, on: item.host)
      if let ask = asks.ask(item.host, summary.id, entryId: item.entryId) {
        take(ask, folder: summary.projectPath, requireFaceIDToAllow: requireFaceIDToAllow)
      }
    case .task(let task):
      let step = task.steps.first { $0.state == .needsYou }
      self.init(
        hostId: item.host.id, itemId: task.id, isTask: true, title: task.title, steps: task.steps.map(\.state),
        waits: true, line: step.map { String(localized: "\($0.name) is waiting for you") },
        since: item.host.clock.local(item.askedAt),
        hostName: hostName, platform: platform)
      projectPath = task.projectPath
      projectName = item.host.projectName(task.projectPath)
      projectIsRepo = item.host.isRepository(task.projectPath)
    case .run(let need):
      self.init(
        hostId: item.host.id, itemId: need.sessionId, title: item.title, waits: true,
        since: item.host.clock.local(item.askedAt),
        hostName: hostName, platform: platform)
    }
  }

  /// The project a session belongs to; a Bot's own chat has none.
  func placed(_ summary: SessionSummary, on host: HostModel) -> Self {
    var row = self
    row.place(summary, on: host)
    return row
  }

  private mutating func place(_ summary: SessionSummary, on host: HostModel) {
    if !summary.scratch, summary.origin != .botMain, !summary.projectPath.isEmpty {
      projectPath = summary.projectPath
      projectName = host.projectName(summary.projectPath)
      projectIsRepo = host.isRepository(summary.projectPath)
    }
    if let bot = summary.bot { faceKey = BotCard.key(hostId: bot.homeHostId ?? host.id, botId: bot.botId) }
  }

  /// What a request asks, and the answers a tap can give. One that cannot be undone, or that Face
  /// ID guards, is only opened from here.
  private mutating func take(_ request: OpenRequest, folder: String?, requireFaceIDToAllow: Bool) {
    switch request {
    case .permission(let tool):
      let words = RequestSummary(tool, folder: folder)
      ask = words.ask
      line = words.line
      isCommand = tool.toolKind == .execute
      isFile = [.edit, .delete, .move, .read, .fetch].contains(tool.toolKind) ? true : nil
      caution = words.caution
      destructive = words.destructive ? true : nil
      guard !words.destructive, !requireFaceIDToAllow, let permission = tool.permission,
        tool.toolKind != .delete, AskedSubject(tool, folder: folder).isWholeInLine,
        let allow = permission.options.first(where: { $0.kind == .allowOnce })
          ?? permission.options.first(where: { $0.kind.allows })
      else { return }
      requestId = permission.requestId
      allowOptionId = allow.id
      denyOptionId =
        (permission.options.first { $0.kind == .rejectOnce } ?? permission.options.first { !$0.kind.allows })?.id
    case .questions(let tool):
      isQuestion = true
      guard let questions = tool.permission?.questions, let first = questions.first else { return }
      if !first.question.isEmpty { line = first.question }
      optionsCount = first.options.count
      guard questions.count == 1, !first.multiSelect, first.options.count > 1 else { return }
      requestId = tool.permission?.requestId
      options = first.options.prefix(Self.mostOptions).enumerated().map {
        Option(id: String($0.offset), name: $0.element.label)
      }
    default: break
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
  init(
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
      line: line, since: host.clock.local(summary.turnStartedAt ?? summary.updatedAt),
      hostName: host.displayName, platform: host.info.system, isCommand: isCommand ? true : nil,
      planDone: summary.plan?.done, planTotal: summary.plan?.total,
      isBot: isBot, botName: botName)
    place(summary, on: host)
  }

  /// 正在运行中的会话或任务条目，携带计划步数与电脑归属供进度环展示。
  init(_ node: HomeNode) {
    switch node.kind {
    case .session(let summary):
      self.init(running: summary, on: node.host)
    case .task(let task):
      let step = task.steps.first { $0.state == .running }
      self.init(
        hostId: node.host.id, itemId: task.id, isTask: true, title: task.title, steps: task.steps.map(\.state),
        waits: false, line: step?.name, since: node.host.clock.local(step?.startedAt ?? task.updatedAt),
        hostName: node.host.displayName, platform: node.host.info.system)
      projectPath = task.projectPath
      projectName = node.host.projectName(task.projectPath)
      projectIsRepo = node.host.isRepository(task.projectPath)
    }
  }
}

/// A permission request in the few words a card has room for.
struct RequestSummary {
  /// What the agent calls the command, said to be its words, or what kind of change it is; nil for a
  /// bare command.
  var ask: String?
  /// The command or the file.
  var line: String?
  var caution: String?
  var destructive = false

  init(_ tool: ToolEntry, folder: String?) {
    let subject = AskedSubject(tool, folder: folder)
    line = subject.line
    switch tool.toolKind {
    case .execute: ask = subject.agentTitle.map { String(localized: "The agent says: \($0)") }
    case .edit: ask = String(localized: "Change a file")
    case .delete: ask = String(localized: "Delete a file")
    case .move: ask = String(localized: "Move a file")
    case .read: ask = String(localized: "Read a file")
    case .fetch: ask = String(localized: "Open a web page")
    default: ask = subject.agentTitle
    }
    destructive = tool.effectivePermissionRisk == .destructive || tool.toolKind == .delete
    if destructive {
      caution = String(localized: "This can't be undone")
    } else if tool.toolKind == .execute, let command = tool.rawInput,
      command.range(of: #"\bgit\s+push\b"#, options: .regularExpression) != nil
    {
      caution = String(localized: "Everyone in the repository will see it")
    }
  }
}
