import KettuKit
import SwiftUI

/// Top-level tab of the unified Inbox screen (`Open` | `Done`).
enum InboxTab: String, CaseIterable, Hashable {
  case open
  case done

  var title: LocalizedStringResource {
    switch self {
    case .open: LocalizedStringResource("Inbox tab: Open", defaultValue: "Open")
    case .done: LocalizedStringResource("Inbox tab: Done", defaultValue: "Done")
    }
  }
}

/// Which section an Inbox reading detail page is paging through.
enum InboxDetailScope: Hashable {
  case needsYou
  case messages
  case done
}

/// Navigation payload pushed when tapping any row in the Inbox list (or selected in iPad Column 3).
enum InboxDetailRoute: Hashable {
  case blocking(id: String)
  case message(hostId: String, itemId: String)
  case doneBlocking(id: String)

  var scope: InboxDetailScope {
    switch self {
    case .blocking: .needsYou
    case .message: .messages
    case .doneBlocking: .done
    }
  }
}

/// A row's state on Home / Overview summaries (retained for Home greeting ready count & totals).
enum OverviewState: CaseIterable, Hashable {
  case ready, you, running, stopped

  var title: LocalizedStringKey {
    switch self {
    case .ready: "Ready to deliver"
    case .you: "Needs you"
    case .running: "Running"
    case .stopped: "Stopped"
    }
  }

  var color: Color {
    switch self {
    case .ready: Palette.ok
    case .you: TaskInk.amber
    case .running: Palette.attDot
    case .stopped: Palette.dangerStrong
    }
  }
}

/// How a step looks on a row.
enum StepLook: Hashable {
  case done, running, you, error, waiting, todo
}

struct OverviewStep: Identifiable, Hashable {
  let id: String
  let name: String
  let look: StepLook
  var agentId: String?
  var startedAt: Double?
  var endedAt: Double?
}

/// A task or top-level session tracked across paired hosts (used by Home greeting & Running now).
struct OverviewRow: Identifiable {
  let node: HomeNode
  let state: OverviewState

  var id: String { node.id }
  var host: HostModel { node.host }
  var updatedAt: Double { node.updatedAt }

  static func state(_ node: HomeNode) -> OverviewState? {
    switch node.kind {
    case .task(let task):
      if task.archivedAt != nil { return nil }
      if task.status != .running { return task.unread ? .ready : nil }
      if task.error { return .stopped }
      if node.needsYou { return .you }
      return .running
    case .session(let summary):
      if node.needsYou { return .you }
      if summary.attention == .error || summary.status == .failed { return .stopped }
      if case .limit? = RowEnding(summary) { return .stopped }
      if case .failed? = RowEnding(summary) { return .stopped }
      if node.running || summary.status == .starting { return .running }
      let unread =
        summary.attention == .unread || node.children.contains { $0.session?.attention == .unread }
      return unread ? .ready : nil
    }
  }

  static func rows(_ hosts: [HostModel]) -> [OverviewRow] {
    let order = OverviewState.allCases
    return hosts.flatMap { host in
      host.homeTree.compactMap { node in state(node).map { OverviewRow(node: node, state: $0) } }
    }
    .sorted { a, b in
      let (x, y) = (order.firstIndex(of: a.state) ?? 0, order.firstIndex(of: b.state) ?? 0)
      return x != y ? x < y : a.updatedAt > b.updatedAt
    }
  }

  static func readyCount(_ hosts: [HostModel]) -> Int {
    hosts.reduce(0) { $0 + $1.cachedReadyCount }
  }

  static func key(_ rows: [OverviewRow]) -> String {
    rows.map { "\($0.id)/\($0.updatedAt)/\($0.host.state.isConnected)" }.joined(separator: ",")
  }
}

/// Cached session outputs & task views read on demand for Inbox task cards and last agent messages.
@Observable
final class OverviewReads {
  private var outputs: [String: (updatedAt: Double, value: SessionOutputs)] = [:]
  let views = TaskViews()

  func outputs(hostId: String, sessionId: String) -> SessionOutputs? {
    outputs["\(hostId)/\(sessionId)"]?.value
  }

  func reply(hostId: String, sessionId: String) -> String? {
    let raw = outputs["\(hostId)/\(sessionId)"]?.value.reply?.trimmingCharacters(in: .whitespacesAndNewlines)
    return raw?.isEmpty == false ? raw : nil
  }

  func refresh(hosts: [HostModel], rows: [OverviewRow]) async {
    await views.refresh(rows.map(\.node).filter(\.isTask))
    let targets: [(key: String, client: HostClient, sessionId: String, updatedAt: Double)] = rows.compactMap { row in
      guard let summary = row.node.session, row.host.state.isConnected else { return nil }
      let key = "\(row.host.id)/\(summary.id)"
      guard outputs[key]?.updatedAt != summary.updatedAt else { return nil }
      return (key, row.host.client, summary.id, summary.updatedAt)
    }
    guard !targets.isEmpty else { return }
    var fetched: [String: (updatedAt: Double, value: SessionOutputs)] = [:]
    await withTaskGroup(of: (String, Double, SessionOutputs)?.self) { group in
      for target in targets {
        group.addTask {
          guard let read = try? await target.client.sessionOutputs(target.sessionId) else { return nil }
          return (target.key, target.updatedAt, read)
        }
      }
      for await result in group {
        if let (key, updatedAt, read) = result { fetched[key] = (updatedAt, read) }
      }
    }
    guard !fetched.isEmpty else { return }
    var next = outputs
    for (key, entry) in fetched { next[key] = entry }
    if next.count > 200 {
      let kept = Set(rows.compactMap { row in row.node.session.map { "\(row.host.id)/\($0.id)" } })
      next = next.filter { kept.contains($0.key) }
    }
    outputs = next
  }

  /// Ensures one specific session's outputs are loaded when opening its Inbox reading detail page.
  func loadSessionOutputs(host: HostModel, sessionId: String, updatedAt: Double) async {
    guard host.state.isConnected else { return }
    let key = "\(host.id)/\(sessionId)"
    if outputs[key]?.updatedAt == updatedAt { return }
    guard let read = try? await host.client.sessionOutputs(sessionId) else { return }
    outputs[key] = (updatedAt, read)
  }

  /// Ensures one specific task's full view is loaded when opening its Inbox reading detail page.
  func loadTaskView(host: HostModel, taskId: String) async {
    guard host.state.isConnected else { return }
    if let task = host.tasks[taskId] {
      let node = HomeNode(host: host, kind: .task(task), children: [], subagents: [])
      await views.refresh([node])
    }
  }
}

/// One live item shown in the Inbox **Running now** sheet (`Needs you` first, then `Running`).
struct RunningNowItem: Identifiable {
  enum Destination {
    case task(TaskSummary)
    case session(SessionSummary, bot: NeedBot?)
    case routineRun(RoutineRunRef, routineId: String)
  }

  let id: String
  let host: HostModel
  let group: InboxOrdering.RunningNowGroup
  let title: String
  let subtitleSubject: String
  let agentId: String?
  let bot: BotView?
  let botFallbackName: String?
  let ringStates: [StepState]
  let stepProgressText: String?
  let updatedAt: Double
  let destination: Destination

  /// Projects active workflow tasks, active top-level/waiting sessions, and running routine runs
  /// across all hosts, ordered with `Needs you` first and `Running` second.
  @MainActor
  static func items(in app: AppModel) -> [RunningNowItem] {
    var out: [RunningNowItem] = []
    var seenSessions: Set<SessionRef> = []

    for host in app.hosts {
      // 1. Active workflow tasks & top-level sessions from Home's tree.
      for node in host.homeTree {
        switch node.kind {
        case .task(let task):
          guard task.archivedAt == nil, task.status == .running else { continue }
          for step in task.steps {
            if let sid = step.sessionId { seenSessions.insert(SessionRef(hostId: host.id, sessionId: sid)) }
          }
          let group: InboxOrdering.RunningNowGroup = node.needsYou ? .needsYou : .running
          let stepStates = task.steps.map(\.state)
          let activeAgent =
            task.steps.first { $0.state == .needsYou || $0.state == .running }?.agentId
            ?? task.steps.compactMap(\.agentId).first
          let stepText: String? = {
            guard !task.steps.isEmpty else { return nil }
            let current = task.at ?? min(task.steps.count, task.steps.count { $0.state == .done } + 1)
            return "\(current)/\(task.steps.count)"
          }()
          out.append(
            RunningNowItem(
              id: "task:\(host.id)/\(task.id)",
              host: host,
              group: group,
              title: task.title,
              subtitleSubject: host.projectName(task.projectPath),
              agentId: activeAgent,
              bot: nil,
              botFallbackName: nil,
              ringStates: stepStates.isEmpty ? [node.needsYou ? .needsYou : .running] : stepStates,
              stepProgressText: group == .running ? stepText : nil,
              updatedAt: task.updatedAt,
              destination: .task(task)
            )
          )

        case .session(let summary):
          guard summary.archivedAt == nil else { continue }
          let waiting = node.needsYou
          let running = node.running || summary.status == .starting
          guard waiting || running else { continue }
          let ref = SessionRef(hostId: host.id, sessionId: summary.id)
          guard seenSessions.insert(ref).inserted else { continue }
          let group: InboxOrdering.RunningNowGroup = waiting ? .needsYou : .running
          let botInfo = Self.resolveBot(for: summary, on: host, in: app)
          let (ring, stepText) = Self.sessionProgress(summary: summary, waiting: waiting)
          let subject =
            botInfo?.name
            ?? (summary.scratch ? String(localized: "No project") : host.projectName(summary.projectPath))
          out.append(
            RunningNowItem(
              id: "session:\(host.id)/\(summary.id)",
              host: host,
              group: group,
              title: summary.shownTitle,
              subtitleSubject: subject,
              agentId: summary.agentId,
              bot: botInfo?.bot,
              botFallbackName: botInfo?.name,
              ringStates: ring,
              stepProgressText: group == .running ? stepText : nil,
              updatedAt: summary.updatedAt,
              destination: .session(summary, bot: botInfo)
            )
          )
        }
      }

      // 2. Waiting or running Bot main sessions not in Home's project tree.
      for summary in host.summaries.values {
        guard summary.archivedAt == nil, summary.origin == .botMain else { continue }
        let waiting = summary.waits
        let running = summary.working
        guard waiting || running else { continue }
        let ref = SessionRef(hostId: host.id, sessionId: summary.id)
        guard seenSessions.insert(ref).inserted else { continue }
        let botInfo = Self.resolveBot(for: summary, on: host, in: app)
        if let bot = botInfo?.bot, bot.chat(forSessionId: summary.id)?.archived == true { continue }
        let group: InboxOrdering.RunningNowGroup = waiting ? .needsYou : .running
        let (ring, stepText) = Self.sessionProgress(summary: summary, waiting: waiting)
        out.append(
          RunningNowItem(
            id: "bot:\(host.id)/\(summary.id)",
            host: host,
            group: group,
            title: summary.shownTitle,
            subtitleSubject: botInfo?.name ?? String(localized: "Bot"),
            agentId: summary.agentId,
            bot: botInfo?.bot,
            botFallbackName: botInfo?.name,
            ringStates: ring,
            stepProgressText: group == .running ? stepText : nil,
            updatedAt: summary.updatedAt,
            destination: .session(summary, bot: botInfo)
          )
        )
      }

      // 3. Running or waiting routine runs whose session isn't already represented.
      for routine in app.requests.routines.lists[host.id]?.routines ?? [] {
        guard let run = routine.activeRun, run.status == .starting || run.status == .running else { continue }
        if let sid = run.sessionId, seenSessions.contains(SessionRef(hostId: host.id, sessionId: sid)) { continue }
        let waiting = run.sessionId.flatMap { host.summary($0)?.waits } == true
        let group: InboxOrdering.RunningNowGroup = waiting ? .needsYou : .running
        let subject = routine.projectPath.map { host.projectName($0) } ?? String(localized: "Routine")
        let runRef = RoutineRunRef(host: host, routine: routine, run: run, sessionId: run.sessionId ?? "")
        out.append(
          RunningNowItem(
            id: "routine:\(host.id)/\(routine.id)/\(run.id)",
            host: host,
            group: group,
            title: routine.name.isEmpty ? String(localized: "Routine") : routine.name,
            subtitleSubject: subject,
            agentId: routine.agentId,
            bot: nil,
            botFallbackName: nil,
            ringStates: [waiting ? .needsYou : .running],
            stepProgressText: nil,
            updatedAt: max(run.startedAt ?? 0, routine.updatedAt),
            destination: .routineRun(runRef, routineId: routine.id)
          )
        )
      }
    }

    return InboxOrdering.sortRunningNow(out, group: \.group, updatedAt: \.updatedAt, id: \.id)
  }

  @MainActor
  private static func resolveBot(for summary: SessionSummary, on host: HostModel, in app: AppModel) -> NeedBot? {
    guard summary.origin == .botMain || summary.origin == .botWork, let ref = summary.bot else { return nil }
    let homeId = ref.homeHostId ?? host.id
    let bot = app.host(homeId)?.bot(ref.botId) ?? host.bot(ref.botId)
    let name = bot?.name ?? ref.botName ?? String(localized: "Bot")
    let chatId = summary.origin == .botMain ? bot?.chat(forSessionId: summary.id)?.id : nil
    return NeedBot(ref: BotRef(hostId: homeId, botId: ref.botId), bot: bot, name: name, chatId: chatId)
  }

  private static func sessionProgress(summary: SessionSummary, waiting: Bool) -> ([StepState], String?) {
    if let plan = summary.plan, plan.total > 0 {
      let currentIdx = plan.current?.index ?? min(plan.done, plan.total - 1)
      let states: [StepState] = (0..<plan.total).map { idx in
        if idx < plan.done { return .done }
        if idx == currentIdx { return waiting ? .needsYou : .running }
        return .notReached
      }
      let stepNum = min(plan.total, max(plan.done + (plan.done < plan.total ? 1 : 0), currentIdx + 1))
      return (states, "\(stepNum)/\(plan.total)")
    }
    return ([waiting ? .needsYou : .running], nil)
  }

  @MainActor
  func open(in app: AppModel, regular: Bool) {
    switch destination {
    case .task(let task):
      app.open(TaskRef(hostId: host.id, taskId: task.id))
    case .session(let summary, let bot):
      if let bot, app.host(bot.ref.hostId) != nil {
        if let chatId = bot.chatId {
          app.open(.botChat(BotChatRoute(hostId: bot.ref.hostId, botId: bot.ref.botId, chatId: chatId)))
        } else {
          app.open(bot.ref)
        }
      } else {
        app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: regular)
      }
    case .routineRun(let ref, let routineId):
      if !ref.sessionId.isEmpty {
        app.open(.routineRun(ref))
      } else {
        app.open(.routine(hostId: ref.hostId, routineId: routineId))
      }
    }
  }
}
