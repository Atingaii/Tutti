import KettuKit
import SwiftUI

/// A request that waits for the user: a session that asks, wherever it hangs, a workflow task that
/// waits for the user, or a workflow suggestion that waits for Start. The request bar holds them;
/// the Routines pages show a routine's run that waits the same way.
struct NeedItem: Identifiable {
  enum Kind {
    case session(SessionSummary)
    case task(TaskSummary)
    case run(RoutineNeed)
  }

  let host: HostModel
  /// The top-level row it belongs to; nil for a routine's run or a Bot's work session.
  let node: HomeNode?
  let kind: Kind
  /// The row it hangs under, when it is not that row itself.
  let parentTitle: String?
  /// When it began to wait, as the host says, else when its session last changed.
  let askedAt: Double
  /// The specific request entry id inside a session, nil while loading or for a task.
  var entryId: String? = nil
  /// The specific workflow suggestion id inside a session when this item represents a suggestion.
  var suggestionId: String? = nil

  var id: String {
    switch kind {
    case .session(let summary):
      if let entryId { return "\(host.id)/\(summary.id)/\(entryId)" }
      if let suggestionId { return "\(host.id)/\(summary.id)/suggestion/\(suggestionId)" }
      return "\(host.id)/\(summary.id)"
    case .task(let task): return "\(host.id)/task/\(task.id)"
    case .run(let need):
      if let entryId { return "\(host.id)/run/\(need.run.id)/\(entryId)" }
      if let suggestionId { return "\(host.id)/run/\(need.run.id)/suggestion/\(suggestionId)" }
      return "\(host.id)/run/\(need.run.id)"
    }
  }

  var title: String {
    switch kind {
    case .session(let summary): summary.shownTitle
    case .task(let task): task.title
    case .run(let need): need.routine.name
    }
  }

  /// Every waiting request below Needs you's parents plus waiting Bot sessions, newest first.
  /// Expands one row per waiting request once `sessions.requests` has loaded for that session.
  static func items(
    _ needsYou: [HomeNode], botWaiting: [(host: HostModel, summary: SessionSummary)] = [], asks: PendingAsks
  ) -> [NeedItem] {
    var out: [NeedItem] = []
    var seenSessions: Set<SessionRef> = []
    var seenTasks: Set<String> = []

    func appendSession(_ host: HostModel, _ summary: SessionSummary, node: HomeNode?, under parent: String?) {
      let ref = SessionRef(hostId: host.id, sessionId: summary.id)
      guard seenSessions.insert(ref).inserted else { return }
      let openAsks = asks.asks(for: host, summary.id)
      let openSuggestions = asks.suggestions(for: host, summary.id)
      if !openAsks.isEmpty || !openSuggestions.isEmpty {
        for ask in openAsks {
          let at = asks.askedAt(host, summary.id, entryId: ask.id) ?? summary.updatedAt
          out.append(
            NeedItem(
              host: host, node: node, kind: .session(summary), parentTitle: parent, askedAt: at, entryId: ask.id))
        }
        for suggestion in openSuggestions {
          out.append(
            NeedItem(
              host: host, node: node, kind: .session(summary), parentTitle: parent, askedAt: suggestion.createdAt,
              suggestionId: suggestion.id))
        }
      } else if !asks.answeredHere(host, summary.id) {
        let at = asks.askedAt(host, summary.id) ?? summary.updatedAt
        out.append(NeedItem(host: host, node: node, kind: .session(summary), parentTitle: parent, askedAt: at))
      }
    }

    for node in needsYou {
      let host = node.host
      let title = node.session?.shownTitle ?? node.task?.title
      switch node.kind {
      case .session(let summary): if summary.waits { appendSession(host, summary, node: node, under: nil) }
      case .task(let task):
        if node.ownWaits, seenTasks.insert("\(host.id)/\(task.id)").inserted {
          out.append(NeedItem(host: host, node: node, kind: .task(task), parentTitle: nil, askedAt: task.updatedAt))
        }
      }
      for agent in node.subagents where agent.waits { appendSession(host, agent, node: node, under: title) }
      for child in node.children {
        if let asking = child.asking {
          appendSession(
            host, asking, node: node, under: child.session?.id == asking.id ? title : child.session?.shownTitle)
        }
      }
    }
    for (host, summary) in botWaiting {
      appendSession(host, summary, node: nil, under: nil)
    }
    return out.sorted { a, b in a.askedAt != b.askedAt ? a.askedAt > b.askedAt : a.id < b.id }
  }
}

/// A routine's run that waits for the user, on the Routines pages: its session holds the request,
/// and the card's head opens it.
struct RoutineNeed {
  let routine: Routine
  let run: RoutineRun
  let sessionId: String
  let open: () -> Void
}

/// The Bot whose chat or work session asks, found on the computer it lives on.
struct NeedBot {
  let ref: BotRef
  let bot: BotView?
  let name: String
  /// 当请求位于特定 Bot 对话（`bot_main`）中时，记录对应的对话 ID 以便精准跳转。
  var chatId: String? = nil
}

extension NeedItem {
  /// The session that holds the request; none for a task.
  var sessionId: String? {
    switch kind {
    case .session(let summary): summary.id
    case .run(let need): need.sessionId
    case .task: nil
    }
  }

  /// The session's folder, which the files it asks about are named within.
  var folder: String? {
    switch kind {
    case .session(let summary): summary.projectPath
    case .run(let need): need.routine.projectPath
    case .task: nil
    }
  }

  func ask(_ asks: PendingAsks) -> OpenRequest? {
    guard suggestionId == nil else { return nil }
    return sessionId.flatMap { asks.ask(host, $0, entryId: entryId) }
  }

  func suggestion(_ asks: PendingAsks) -> KettuKit.WorkflowSuggestion? {
    guard entryId == nil else { return nil }
    return sessionId.flatMap { asks.suggestion(host, $0, id: suggestionId) }
  }

  /// Session timestamp used to cache `sessions.outputs` lookups for "It just said".
  var changedAt: Double {
    switch kind {
    case .session(let summary): summary.updatedAt
    case .run(let need): need.run.startedAt ?? askedAt
    case .task(let task): task.updatedAt
    }
  }

  /// Non-nil only for connected, unflagged permissions eligible for Inbox batch actions.
  func batchPermission(_ asks: PendingAsks) -> (sessionId: String, entryId: String, tool: ToolEntry)? {
    guard host.state.isConnected, let sessionId, case .permission(let tool)? = ask(asks),
      tool.isBatchSafePermission(folder: folder)
    else { return nil }
    return (sessionId, entryId ?? tool.id, tool)
  }

  /// What it asks for in the batch's list, all of it: its command, file or address.
  func batchLine(_ asks: PendingAsks) -> String {
    guard let tool = batchPermission(asks)?.tool else { return "" }
    let line = AskedSubject(tool, folder: folder).line
    switch tool.toolKind {
    case .execute: return line
    case .read, .edit, .delete, .move, .fetch: return tool.askedLine(folder: folder)
    default: return tool.title.isEmpty || tool.title.contains(line) ? line : "\(tool.title): \(line)"
    }
  }

  /// Whether this row can be selected in Inbox batch mode.
  func isBatchEligible(_ asks: PendingAsks) -> Bool {
    batchPermission(asks) != nil
  }

  /// What a task waits for that a person does: a review, a step of theirs, or a stuck step; else
  /// what a step's session asks, which is answered there.
  func taskNeed(_ view: TaskView?) -> TaskNeed? {
    let needs = view.map(TaskDock.needs) ?? []
    return needs.last { if case .asking = $0 { false } else { true } } ?? needs.last
  }

  /// What its card can answer now: a request by its own id, once it is read, and a task's step by the
  /// step and round after a tab.
  func answersId(_ view: TaskView?) -> String {
    guard case .task = kind else { return id }
    return "\(id)\t\(taskNeed(view).map(TaskDockWords.key) ?? "")"
  }

  /// The mark of what it asks, in front of `line`.
  func icon(_ asks: PendingAsks) -> ImageResource {
    if case .task = kind { return .review }
    if suggestion(asks) != nil { return .workflow }
    return ask(asks)?.icon ?? .clock
  }

  /// What it asks, short enough for one line.
  func line(_ asks: PendingAsks, view: TaskView?, mono: CGFloat = 13) -> Text {
    if case .task(let task) = kind { return TaskNeedWords.line(taskNeed(view), view: view, task: task, host: host) }
    if let suggestion = suggestion(asks) {
      return Text("Suggests a workflow: \(suggestion.title ?? suggestion.task)")
    }
    if let ask = ask(asks) { return ask.headline(computer: host.displayName, folder: folder, mono: mono) }
    return host.state.isConnected ? Text("Reading the request…") : Text("Waiting for you")
  }

  /// The Bot a chat or work session belongs to, which its request is answered for and opens.
  func bot(in app: AppModel) -> NeedBot? {
    guard case .session(let summary) = kind,
      summary.origin == .botMain || summary.origin == .botWork,
      let ref = summary.bot
    else { return nil }
    let homeId = ref.homeHostId ?? host.id
    let bot = app.host(homeId)?.bot(ref.botId) ?? host.bot(ref.botId)
    let name = bot?.name ?? ref.botName ?? String(localized: "Bot")
    let chatId = summary.origin == .botMain ? bot?.chat(forSessionId: summary.id)?.id : nil
    return NeedBot(ref: BotRef(hostId: homeId, botId: ref.botId), bot: bot, name: name, chatId: chatId)
  }

  /// The agents that ask, for the marks before a count of requests.
  var agentIds: [String] {
    switch kind {
    case .session(let summary): [summary.agentId]
    case .task(let task): task.steps.filter { $0.state == .needsYou }.compactMap(\.agentId)
    case .run(let need): [need.routine.agentId]
    }
  }

  /// Its name where several are listed: a Bot's request goes by the Bot's name.
  func name(in app: AppModel) -> String { bot(in: app)?.name ?? title }

  /// Opens where it is answered in full: its session, its Bot's chat for a Bot's work, its task.
  func open(in app: AppModel, regular: Bool) {
    switch kind {
    case .session(let summary):
      if let bot = bot(in: app), app.host(bot.ref.hostId) != nil {
        if let chatId = bot.chatId {
          app.open(.botChat(BotChatRoute(hostId: bot.ref.hostId, botId: bot.ref.botId, chatId: chatId)))
        } else {
          app.open(bot.ref)
        }
      } else {
        app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: regular)
      }
    case .task(let task):
      app.open(TaskRef(hostId: host.id, taskId: task.id))
    case .run(let need):
      need.open()
    }
  }
}

extension NeedItem: Equatable {
  /// Whether both read the same on screen and open the same thing.
  static func == (a: NeedItem, b: NeedItem) -> Bool {
    guard a.host === b.host, a.askedAt == b.askedAt, a.entryId == b.entryId, a.suggestionId == b.suggestionId,
      a.parentTitle == b.parentTitle
    else { return false }
    switch (a.kind, b.kind) {
    case (.session(let one), .session(let other)): return one == other && a.node == b.node
    case (.task(let one), .task(let other)): return one == other && a.node == b.node
    case (.run(let one), .run(let other)):
      return one.routine == other.routine && one.run == other.run && one.sessionId == other.sessionId
    default: return false
    }
  }
}
