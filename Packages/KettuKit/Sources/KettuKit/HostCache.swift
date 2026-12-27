import Foundation

/// What the device keeps of one host's lists: its sessions, projects and agents, as the host last
/// sent them. None of it outlasts the host removing the device.
public struct HostCache: Sendable {
  public private(set) var summaries: [String: SessionSummary] = [:]
  public private(set) var projects: [Project] = []
  /// The No project group's orders; nil until a host that keeps them has said.
  public private(set) var noProject: NoProject?
  public private(set) var agents: [AgentStatus] = []
  public private(set) var agentOptions: [AgentOptions] = []
  /// The host's workflow tasks; empty on a host from before them.
  public private(set) var tasks: [String: TaskSummary] = [:]
  /// The host's Bots, dispatch requests, and installed plugin Bot channels.
  public private(set) var bots: [String: BotView] = [:]
  public private(set) var botRequests: [String: BotRequest] = [:]
  public private(set) var botChannels: [BotChannelView] = []
  /// Bots pinned on this host (`BotGroupsState.pins`), kept beside the Bots' definitions.
  public private(set) var botPins: [String: BotPin] = [:]
  /// 按 Bot ID 索引的外部会话待确认记忆提议列表。
  public private(set) var botMemoryProposals: [String: [BotMemoryProposal]] = [:]
  /// This connection's prepared session, which the host sends to this device alone.
  public private(set) var prepared: SessionSummary?
  /// The lists read at least once, from the host or from what this device saved of it.
  public internal(set) var known: Set<HostList> = []
  /// The sessions are among them, without which the others say little.
  public var loaded: Bool { known.contains(.sessions) }
  /// 主机会话列表的增量同步修订号（仅在收到支持 `session-list-delta` 的响应或带 `rev` 的事件后维护）。
  public private(set) var sessionsRevision: Int?
  private enum PendingEventKey: Hashable, Sendable {
    case session(String)
    case task(String)
    case bot(String)
    case botRequest(String)
    case botChannels
  }

  private struct PendingListEvents: Sendable {
    let epoch: Int
    var inFlight: Int
    private var nextOrder = 0
    private var entries: [PendingEventKey: (order: Int, event: HostEvent)] = [:]

    init(epoch: Int, inFlight: Int = 1) {
      self.epoch = epoch
      self.inFlight = inFlight
    }

    mutating func record(_ key: PendingEventKey, _ event: HostEvent) {
      nextOrder += 1
      entries[key] = (nextOrder, event)
    }

    var ordered: [HostEvent] {
      entries.values.sorted { $0.order < $1.order }.map(\.event)
    }
  }

  /// The latest event of each item since its list was asked for, removed once all in-flight reads
  /// of that list finish. The list may be older than these; for sessions, until it is in they also
  /// say nothing of what changed before them.
  private var sinceAsked: [HostList: PendingListEvents] = [:]
  private var listAskEpoch = 0
  /// Sessions archived here that the host has not answered for yet, with when and any cleared pin.
  private var archiving: [String: (at: Double, pinnedAt: Double?, pinScope: PinScope?)] = [:]
  /// Sub-sessions an archive here leaves in the list, by that archive's time, with their parent and
  /// the parent the host last reported for them.
  private var leaving: [String: (at: Double, parentId: String, reported: String?)] = [:]
  /// 正在执行“灰飞烟灭”占位或等待主机确认删除的会话树事务，按根会话 id 索引。
  private var pendingDeletes: [String: PendingSessionDelete] = [:]
  /// 正在执行“灰飞烟灭”占位或等待主机确认删除的工作流任务事务，按任务 id 索引。
  private var pendingTaskDeletes: [String: PendingTaskDelete] = [:]
  /// Monotonic counter advanced on local Bot chat mutations so older in-flight `bots.list` or
  /// `bots.get` responses cannot erase a newly created empty Bot chat.
  public private(set) var botMutationEpoch = 0
  /// Recently created empty Bot chats held against stale `bot.changed` events or older
  /// `bots.list` / `bots.get` snapshots that predate the `bots.newChat` response.
  private var pendingCreatedBotChats: [String: [String: PendingCreatedBotChat]] = [:]

  private struct PendingCreatedBotChat: Sendable {
    var chat: BotChat
    var freshness: Double
    var epoch: Int
  }

  private struct PendingSessionDelete: Sendable {
    let at: Double
    /// 为 true 时表示清扫波尚未结束，会话树继续暂留在 summaries 中维持列表行高占位。
    var holding: Bool
    /// 主机是否已通过 RPC 成功或 sessionRemoved 事件确认根会话已删除。
    var hostConfirmed: Bool
    /// 被删根会话及其所有后代会话的快照，用于失败回滚或全量刷新期间的占位恢复。
    var saved: [String: SessionSummary]
  }

  private struct PendingTaskDelete: Sendable {
    let at: Double
    /// 为 true 时表示清扫波尚未结束，任务与步骤会话继续暂留在缓存中维持行高占位。
    var holding: Bool
    /// 主机是否已确认该任务删除。
    var hostConfirmed: Bool
    var task: TaskSummary
    var steps: [String: SessionSummary]
  }
  /// Counts the changes to `summaries`, which `changedSessions(since:)` reads.
  public private(set) var summaryRevision = 0
  /// The sessions each of the latest changes to `summaries` touched, by revision; nil for one that
  /// may have touched any of them.
  private var touches: [(revision: Int, ids: Set<String>?)] = []
  /// Moves on with every change to how many requests a session waits with, one that is undone in
  /// the same moment too, since another request may then wait in place of the one before.
  public private(set) var requestRounds = RequestRounds()

  public init() {}

  /// The sessions whose summaries may have changed since `revision`, so a reader of the lists goes
  /// over only those; nil when any of them may have.
  public func changedSessions(since revision: Int) -> Set<String>? {
    guard revision < summaryRevision else { return [] }
    guard let first = touches.first, first.revision <= revision + 1 else { return nil }
    var ids: Set<String> = []
    for touch in touches where touch.revision > revision {
      guard let touched = touch.ids else { return nil }
      ids.formUnion(touched)
    }
    return ids
  }

  private mutating func touched(_ ids: Set<String>?) {
    summaryRevision += 1
    touches.append((summaryRevision, ids))
    if touches.count > 16 { touches.removeFirst(touches.count - 16) }
  }

  /// The requests of `sessionId`, or of every session, may be others than those read before,
  /// though nothing in the lists says so: the connection is new, or an answer came too late.
  public mutating func requestsMayDiffer(_ sessionId: String? = nil) { requestRounds.next(sessionId) }

  private mutating func countRequests(of id: String, now: SessionSummary?) {
    if summaries[id]?.permissionCount ?? 0 != now?.permissionCount ?? 0 { requestRounds.next(id) }
  }

  /// The lists as the host just read them out.
  public mutating func load(
    sessions: [SessionSummary], projects: [Project], agents: [AgentStatus], agentOptions: [AgentOptions]
  ) {
    replace(sessions: sessions)
    self.projects = projects
    self.agents = agents
    self.agentOptions = agentOptions
    dropPrepared()
    known.formUnion([.sessions, .projects, .agents, .agentOptions])
  }

  /// Takes what could be read of the lists: one that failed stays as it was, and so does an item
  /// the host sent that this device could not read.
  public mutating func load(_ reply: HostListsReply) {
    if case .success(let sync) = reply.sessions {
      if let delta = sync.delta {
        apply(delta: delta, unread: sync.unread)
      } else {
        resetSessionsRevision()
        replace(sessions: sync.sessions, keeping: sync.unread)
      }
      listAnswered(.sessions, upTo: sync.delta?.revision)
      known.insert(.sessions)
    }
    if case .success(let items) = reply.projects {
      projects = items.filled { path in projects.first { $0.path == path } }
      known.insert(.projects)
    }
    if case .success(let items) = reply.agents {
      agents = items.filled { id in agents.first { $0.id == id } }
      known.insert(.agents)
    }
    if case .success(let items) = reply.agentOptions {
      agentOptions = items.filled { id in agentOptions.first { $0.agentId == id } }
      known.insert(.agentOptions)
    }
  }

  /// The host drops a connection's prepared session with the connection.
  public mutating func dropPrepared() { prepared = nil }

  /// The sessions as the host listed them all, with what was known of the `unread` ones.
  private mutating func replace(sessions: [SessionSummary], keeping unread: [String] = []) {
    // The host lists no step session, so a reload keeps the ones known, which their task's page
    // and its row read; they go with their task.
    let unread = Set(unread)
    let kept = summaries.filter {
      ($0.value.origin == .task || unread.contains($0.key)) && !isDeletingSession($0.key)
    }
    let shown = sessions.compactMap { item -> SessionSummary? in
      guard !isDeletingSession(item.id) else { return nil }
      return listed(item)
    }
    var next = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
      .merging(kept) { listed, _ in listed }
    reapplyHoldingSessions(into: &next)
    for id in Set(summaries.keys).union(next.keys) { countRequests(of: id, now: next[id]) }
    summaries = next
    touched(nil)
  }

  /// 仅应用一条 `SessionListDelta` 会话列表增量或全量响应；`unread` 中读不出来的会话保留本地已有的摘要。
  public mutating func apply(delta: SessionListDelta, unread: [String] = []) {
    if delta.full {
      // 全量替换时保留步骤会话（origin == .task），并直接采用主机新基线修订号（兼容主机重启后修订号重置）
      replace(sessions: delta.changed, keeping: unread)
      sessionsRevision = delta.revision
    } else {
      var changedIds: Set<String> = []
      for item in delta.changed {
        if prepared?.id == item.id { prepared = nil }
        guard !isDeletingSession(item.id) else { continue }
        let shown = listed(item)
        updateHoldingSnapshot(shown)
        countRequests(of: item.id, now: shown)
        summaries[item.id] = shown
        changedIds.insert(item.id)
      }
      for removedId in delta.removed {
        if interceptHoldingRemoval(sessionId: removedId) {
          if prepared?.id == removedId { prepared = nil }
          continue
        }
        if summaries.removeValue(forKey: removedId) != nil {
          changedIds.insert(removedId)
        }
        if prepared?.id == removedId { prepared = nil }
      }
      if !changedIds.isEmpty { touched(changedIds) }
      sessionsRevision = max(sessionsRevision ?? 0, delta.revision)
    }
  }

  /// The `list` is about to be asked for, before any event of the request or connection is applied.
  /// Pass `reset: false` when joining an overlapping read (such as `refreshBots` alongside
  /// `readLists`) so the existing event buffer stays intact until every in-flight read settles.
  @discardableResult
  public mutating func listAsked(_ list: HostList, reset: Bool = true) -> Int {
    if !reset, var existing = sinceAsked[list] {
      existing.inFlight += 1
      sinceAsked[list] = existing
      return existing.epoch
    }
    listAskEpoch += 1
    let epoch = listAskEpoch
    sinceAsked[list] = PendingListEvents(epoch: epoch, inFlight: 1)
    return epoch
  }

  /// Ends one in-flight read of `list` that failed or was cancelled without loading a list,
  /// dropping the buffer once no reads remain in flight. Pass the `epoch` from `listAsked` so a
  /// cancelled earlier round does not decrement a newer reconnect round.
  public mutating func listFailed(_ list: HostList, epoch: Int? = nil) {
    guard var pending = sinceAsked[list] else { return }
    if let epoch, pending.epoch != epoch { return }
    pending.inFlight -= 1
    if pending.inFlight <= 0 {
      sinceAsked.removeValue(forKey: list)
    } else {
      sinceAsked[list] = pending
    }
  }

  /// The sessions are about to be asked for, before any event of the connection that asks is applied.
  public mutating func sessionsAsked() { _ = listAsked(.sessions) }

  /// The `list` asked for is in (up to `revision` when the list carries one): what came since is
  /// newer, and goes on top again. When overlapping reads remain in flight, keeps the buffer until
  /// the last one finishes.
  private mutating func listAnswered(_ list: HostList, upTo revision: Int? = nil) {
    guard var pending = sinceAsked.removeValue(forKey: list) else { return }
    pending.inFlight -= 1
    for event in pending.ordered {
      if let revision {
        switch event {
        case .sessionSummary(_, let rev?), .sessionRemoved(_, let rev?):
          if rev <= revision { continue }
        default: break
        }
      }
      apply(event)
    }
    if pending.inFlight > 0 {
      sinceAsked[list] = pending
    }
  }

  /// 清空会话列表增量修订号（用于切换账号、重置缓存或强制下次全量基线拉取）。
  public mutating func resetSessionsRevision() {
    sessionsRevision = nil
  }

  /// 推进本地记录的主机列表修订号，仅在事件携带更高的 `rev` 时前移。
  private mutating func advanceSessionsRevision(_ rev: Int?) {
    guard sinceAsked[.sessions] == nil, let rev, rev > (sessionsRevision ?? 0) else { return }
    sessionsRevision = rev
  }

  /// The tasks as the host just listed them, read apart from the other lists since an older host
  /// has none.
  public mutating func load(tasks: [TaskSummary]) {
    known.insert(.tasks)
    var next = Dictionary(
      tasks.filter { !isDeletingTask($0.id) }.map { ($0.id, $0) },
      uniquingKeysWith: { _, last in last }
    )
    reapplyHoldingTasks(into: &next)
    self.tasks = next
    let live = Set(self.tasks.keys)
    dropSteps { !live.contains($0) }
    listAnswered(.tasks)
  }

  /// The tasks that could be read, with what was known of the others.
  public mutating func load(tasks items: HostItems<TaskSummary>) {
    let known = tasks
    load(tasks: items.filled { known[$0] })
  }

  /// Bots, requests, and installed plugin Bot channels read from `bots.list`.
  /// Pass `startedAtEpoch` captured before issuing `bots.list` so an older in-flight reload
  /// cannot drop a newly created empty Bot chat.
  public mutating func load(bots list: BotList, startedAtEpoch: Int? = nil) {
    known.insert(.bots)
    var nextBots: [String: BotView] = [:]
    for bot in list.bots {
      nextBots[bot.id] = reconcileIncomingBot(bot, startedAtEpoch: startedAtEpoch)
    }
    bots = nextBots
    botRequests = Dictionary(list.requests.map { ($0.id, $0) }) { _, last in last }
    botChannels = list.channels
    listAnswered(.bots)
    pendingCreatedBotChats = pendingCreatedBotChats.filter { bots[$0.key] != nil }
  }

  /// Records the Bot snapshot returned by `bots.newChat`, ensuring the newly created chat slot
  /// is present and protected against older in-flight `bot.changed`, `bots.list`, or `bots.get`
  /// snapshots.
  public mutating func applyNewBotChat(_ result: BotNewChatResult) {
    botMutationEpoch += 1
    let epoch = botMutationEpoch
    var normalizedBot = result.bot
    let createdChat =
      normalizedBot.chat(id: result.chatId)
      ?? BotChat(
        id: result.chatId,
        kind: .user,
        sessionId: nil,
        title: "",
        archived: false,
        createdAt: normalizedBot.updatedAt,
        updatedAt: normalizedBot.updatedAt
      )
    if !(normalizedBot.chats ?? []).contains(where: { $0.id == result.chatId }) {
      var nextChats = normalizedBot.chats ?? []
      nextChats.append(createdChat)
      normalizedBot.chats = nextChats
    }
    var retained: [String: PendingCreatedBotChat] = [:]
    if let existingPending = pendingCreatedBotChats[normalizedBot.id] {
      for (chatId, pending) in existingPending {
        if let live = (normalizedBot.chats ?? []).first(where: { $0.id == chatId }),
          live.sessionId == nil, !live.archived
        {
          retained[chatId] = PendingCreatedBotChat(
            chat: live,
            freshness: max(pending.freshness, Self.botChatFreshness(normalizedBot)),
            epoch: pending.epoch
          )
        }
      }
    }
    if createdChat.sessionId == nil && !createdChat.archived {
      retained[result.chatId] = PendingCreatedBotChat(
        chat: createdChat,
        freshness: max(Self.botChatFreshness(normalizedBot), createdChat.updatedAt),
        epoch: epoch
      )
    }
    pendingCreatedBotChats[normalizedBot.id] = retained.isEmpty ? nil : retained
    bots[normalizedBot.id] = normalizedBot
  }

  /// Applies an authoritative local Bot mutation response (such as send, archive, delete, restore,
  /// or rename) and advances `botMutationEpoch`.
  public mutating func applyBotMutation(_ bot: BotView) {
    botMutationEpoch += 1
    let epoch = botMutationEpoch
    if let existingPending = pendingCreatedBotChats[bot.id] {
      let freshness = Self.botChatFreshness(bot)
      var retained: [String: PendingCreatedBotChat] = [:]
      for (chatId, pending) in existingPending {
        if let live = (bot.chats ?? []).first(where: { $0.id == chatId }),
          live.sessionId == nil, !live.archived
        {
          retained[chatId] = PendingCreatedBotChat(
            chat: live,
            freshness: max(pending.freshness, freshness),
            epoch: epoch
          )
        }
      }
      pendingCreatedBotChats[bot.id] = retained.isEmpty ? nil : retained
    }
    bots[bot.id] = bot
  }

  /// Applies a single Bot snapshot fetched via `bots.get`, reconciling against any newly created
  /// empty chats if `startedAtEpoch` predates the local mutation.
  public mutating func applyBotSnapshot(_ bot: BotView, startedAtEpoch: Int? = nil) {
    bots[bot.id] = reconcileIncomingBot(bot, startedAtEpoch: startedAtEpoch)
  }

  private static func botChatFreshness(_ bot: BotView) -> Double {
    max(bot.updatedAt, bot.chats?.map(\.updatedAt).max() ?? 0)
  }

  private mutating func reconcileIncomingBot(_ incoming: BotView, startedAtEpoch: Int?) -> BotView {
    guard let pendingByChat = pendingCreatedBotChats[incoming.id], !pendingByChat.isEmpty else {
      return incoming
    }
    var merged = incoming
    let incomingFreshness = Self.botChatFreshness(incoming)
    var remaining: [String: PendingCreatedBotChat] = [:]

    for (chatId, pending) in pendingByChat {
      if let existing = (merged.chats ?? []).first(where: { $0.id == chatId }) {
        if existing.sessionId == nil && !existing.archived {
          var updated = pending
          updated.chat = existing
          updated.freshness = max(pending.freshness, incomingFreshness)
          remaining[chatId] = updated
        }
        continue
      }

      let isOlderRequest = startedAtEpoch.map { $0 < pending.epoch } ?? false
      let isAuthoritativeFreshRead = startedAtEpoch.map { $0 >= pending.epoch } ?? false
      let isStaleTimestamp = incomingFreshness <= pending.freshness

      if isOlderRequest || (!isAuthoritativeFreshRead && isStaleTimestamp) {
        var nextChats = merged.chats ?? []
        nextChats.append(pending.chat)
        merged.chats = nextChats
        remaining[chatId] = pending
      }
    }

    pendingCreatedBotChats[incoming.id] = remaining.isEmpty ? nil : remaining
    return merged
  }

  /// 本地乐观清除指定 Bot 的未读标记（在 `bots.show` 回推到达前先消除红/蓝点延迟）。
  /// 仅当该 Bot 当前确实处于未读态时执行更新并返回 `true`。
  @discardableResult
  public mutating func clearBotUnread(_ botId: String) -> Bool {
    guard var bot = bots[botId], bot.unread else { return false }
    bot.unread = false
    bots[botId] = bot
    return true
  }

  /// Replaces the installed plugin Bot channel snapshots with `channels`.
  public mutating func load(botChannels channels: [BotChannelView]) {
    botChannels = channels
  }

  /// Replaces cached per-Bot pin records read from `bots.groups` or `bot.groupsChanged`.
  public mutating func load(botPins pins: [String: BotPin]) {
    botPins = pins
  }

  // MARK: - Optimistic pin mutations & rollback

  /// Optimistically updates a session's pin state and returns its previous values for rollback.
  @discardableResult
  public mutating func setSessionPin(
    _ id: String,
    pinnedAt: Double?,
    pinScope: PinScope?
  ) -> (pinnedAt: Double?, pinScope: PinScope?)? {
    guard var summary = summaries[id] else { return nil }
    let previous = (summary.pinnedAt, summary.pinScope)
    summary.pinnedAt = pinnedAt
    summary.pinScope = pinnedAt != nil ? pinScope : nil
    summaries[id] = summary
    touched([id])
    return previous
  }

  /// Restores a session's previous pin state after a refused optimistic pin, unless a newer pin changed it.
  public mutating func restoreSessionPin(
    _ id: String,
    previous: (pinnedAt: Double?, pinScope: PinScope?),
    ifTimestamp appliedAt: Double?
  ) {
    guard var summary = summaries[id], summary.pinnedAt == appliedAt else { return }
    summary.pinnedAt = previous.pinnedAt
    summary.pinScope = previous.pinScope
    summaries[id] = summary
    touched([id])
  }

  /// Optimistically updates a task's pin state and returns its previous values for rollback.
  @discardableResult
  public mutating func setTaskPin(
    _ id: String,
    pinnedAt: Double?,
    pinScope: PinScope?
  ) -> (pinnedAt: Double?, pinScope: PinScope?)? {
    guard var task = tasks[id] else { return nil }
    let previous = (task.pinnedAt, task.pinScope)
    task.pinnedAt = pinnedAt
    task.pinScope = pinnedAt != nil ? pinScope : nil
    tasks[id] = task
    return previous
  }

  /// Restores a task's previous pin state after a refused optimistic pin, unless a newer pin changed it.
  public mutating func restoreTaskPin(
    _ id: String,
    previous: (pinnedAt: Double?, pinScope: PinScope?),
    ifTimestamp appliedAt: Double?
  ) {
    guard var task = tasks[id], task.pinnedAt == appliedAt else { return }
    task.pinnedAt = previous.pinnedAt
    task.pinScope = previous.pinScope
    tasks[id] = task
  }

  /// Optimistically updates a task's archived state (clearing any pin when archiving) and returns its previous state.
  @discardableResult
  public mutating func setTaskArchived(_ id: String, archivedAt: Double?) -> TaskSummary? {
    guard var task = tasks[id] else { return nil }
    let previous = task
    task.archivedAt = archivedAt
    if archivedAt != nil {
      task.pinnedAt = nil
      task.pinScope = nil
    }
    tasks[id] = task
    return previous
  }

  /// Optimistically updates a project's (or No project's, when `path == nil`) pin state and returns previous values.
  @discardableResult
  public mutating func setProjectPin(
    _ path: String?,
    pinnedAt: Double?,
    pinScope: PinScope?
  ) -> (pinnedAt: Double?, pinScope: PinScope?)? {
    let normalizedScope: PinScope? = (pinnedAt != nil && pinScope == .sidebar) ? .sidebar : nil
    if let path {
      guard let index = projects.firstIndex(where: { $0.path == path }) else { return nil }
      let previous = (projects[index].pinnedAt, projects[index].pinScope)
      projects[index].pinnedAt = pinnedAt
      projects[index].pinScope = normalizedScope
      return previous
    } else {
      var current = noProject ?? NoProject()
      let previous = (current.pinnedAt, current.pinScope)
      current.pinnedAt = pinnedAt
      current.pinScope = normalizedScope
      noProject = current
      return previous
    }
  }

  /// Restores a project's (or No project's) previous pin state after a refused optimistic pin.
  public mutating func restoreProjectPin(
    _ path: String?,
    previous: (pinnedAt: Double?, pinScope: PinScope?),
    ifTimestamp appliedAt: Double?
  ) {
    if let path {
      guard let index = projects.firstIndex(where: { $0.path == path }),
        projects[index].pinnedAt == appliedAt
      else { return }
      projects[index].pinnedAt = previous.pinnedAt
      projects[index].pinScope = previous.pinScope
    } else {
      guard var current = noProject, current.pinnedAt == appliedAt else { return }
      current.pinnedAt = previous.pinnedAt
      current.pinScope = previous.pinScope
      noProject = current
    }
  }

  /// Optimistically updates a Bot's pin record and returns the previous record for rollback.
  @discardableResult
  public mutating func setBotPin(_ botId: String, pin: BotPin?) -> BotPin? {
    let previous = botPins[botId]
    botPins[botId] = pin
    return previous
  }

  /// Restores a Bot's previous pin record after a refused optimistic pin, unless a newer pin changed it.
  public mutating func restoreBotPin(_ botId: String, previous: BotPin?, ifTimestamp appliedAt: Double?) {
    guard botPins[botId]?.pinnedAt == appliedAt else { return }
    botPins[botId] = previous
  }

  /// Upserts a single updated plugin Bot channel snapshot in place.
  public mutating func upsert(botChannel channel: BotChannelView) {
    if let index = botChannels.firstIndex(where: { $0.channelKey == channel.channelKey }) {
      botChannels[index] = channel
    } else {
      botChannels.append(channel)
    }
  }

  /// 更新指定 Bot 的待确认记忆提议缓存。
  public mutating func load(botMemoryProposals proposals: [BotMemoryProposal], for botId: String) {
    botMemoryProposals[botId] = proposals
  }

  /// Inserts or replaces a single project entry in place without reordering existing items.
  /// The projects as the host just listed them, in its order.
  public mutating func load(projects: [Project]) {
    self.projects = projects
    known.insert(.projects)
  }

  public mutating func load(noProject: NoProject?) {
    self.noProject = noProject
  }

  /// Puts a project just before `before`, or last with nil, as the host's `projects.move` does,
  /// so the new order shows before the host lists it. Every project then has a place. False when
  /// either is not listed or they are the same.
  @discardableResult
  public mutating func moveProject(_ path: String, before: String?) -> Bool {
    guard path != before, let from = projects.firstIndex(where: { $0.path == path }) else { return false }
    var ordered = projects
    let moved = ordered.remove(at: from)
    let at: Int
    if let before {
      guard let index = ordered.firstIndex(where: { $0.path == before }) else { return false }
      at = index
    } else {
      at = ordered.count
    }
    ordered.insert(moved, at: at)
    for index in ordered.indices {
      ordered[index].order = Double(index)
      ordered[index].movable = true
    }
    projects = ordered
    return true
  }

  /// Optimistically updates the pinned project order so dragging pinned projects reflects
  /// immediately before `projects.setPinnedOrder` settles.
  @discardableResult
  public mutating func setPinnedProjectOrder(_ order: [String]) -> Bool {
    guard noProject?.pinnedProjectOrder != order else { return false }
    if var current = noProject {
      current.pinnedProjectOrder = order
      noProject = current
    } else {
      noProject = NoProject(pinnedProjectOrder: order)
    }
    return true
  }

  /// Restores `noProject.pinnedProjectOrder` after a refused `projects.setPinnedOrder`, without
  /// overwriting concurrent pin-scope or `sidebarPins` updates on `noProject`.
  public mutating func restorePinnedProjectOrder(_ previous: [String]?, ifOrder applied: [String]) {
    guard var current = noProject, current.pinnedProjectOrder == applied else { return }
    current.pinnedProjectOrder = previous
    noProject = current
  }

  public mutating func upsert(project: Project) {
    if let index = projects.firstIndex(where: { $0.path == project.path }) {
      projects[index] = project
    } else {
      projects.append(project)
    }
  }

  /// Sessions read apart from the list, such as a task's steps, which the list leaves out.
  public mutating func add(sessions: [SessionSummary]) {
    for session in sessions { summaries[session.id] = session }
    touched(Set(sessions.map(\.id)))
  }

  /// Lets go of the step sessions of the tasks `gone` names.
  private mutating func dropSteps(of gone: (String) -> Bool) {
    let kept = summaries.filter { $0.value.task.map { !gone($0.taskId) } ?? true }
    guard kept.count != summaries.count else { return }
    let dropped = Set(summaries.keys).subtracting(kept.keys)
    summaries = kept
    touched(dropped)
  }

  /// An event that changes one of the lists; the others are left to the screens that read them.
  public mutating func apply(_ event: HostEvent) {
    switch event {
    case .sessionSummary(let summary, let rev):
      advanceSessionsRevision(rev)
      if let info = summary.prepared {
        // One the host opened in place of the one held is newer; a late answer of an older one is not.
        let newer = prepared.map { $0.id == summary.id || ($0.prepared?.openedAt ?? 0) <= info.openedAt } ?? true
        if newer && summary.status == .ready { prepared = summary }
      } else {
        if prepared?.id == summary.id { prepared = nil }
        sinceAsked[.sessions]?.record(.session(summary.id), event)
        guard !isDeletingSession(summary.id) else { return }
        let shown = listed(summary)
        updateHoldingSnapshot(shown)
        countRequests(of: summary.id, now: shown)
        summaries[summary.id] = shown
        touched([summary.id])
      }
    case .sessionRemoved(let id, let rev):
      advanceSessionsRevision(rev)
      sinceAsked[.sessions]?.record(.session(id), event)
      if prepared?.id == id { prepared = nil }
      if interceptHoldingRemoval(sessionId: id) { return }
      summaries[id] = nil
      touched([id])
    case .agentStatus(let status):
      if let index = agents.firstIndex(where: { $0.id == status.id }) {
        agents[index] = status
      } else {
        agents.append(status)
      }
    case .agentOptions(let options):
      if let index = agentOptions.firstIndex(where: { $0.agentId == options.agentId }) {
        agentOptions[index] = options
      } else {
        agentOptions.append(options)
      }
    case .projectsChanged(let projects, let noProject):
      load(projects: projects)
      if let noProject { self.noProject = noProject }
    case .taskChanged(let task):
      sinceAsked[.tasks]?.record(.task(task.id), event)
      guard !isDeletingTask(task.id) else { return }
      if pendingTaskDeletes[task.id]?.holding == true {
        pendingTaskDeletes[task.id]?.task = task
      }
      tasks[task.id] = task
    case .taskRemoved(let id):
      sinceAsked[.tasks]?.record(.task(id), event)
      if pendingTaskDeletes[id]?.holding == true {
        pendingTaskDeletes[id]?.hostConfirmed = true
        return
      }
      tasks[id] = nil
      dropSteps { $0 == id }
    case .botChanged(let bot):
      sinceAsked[.bots]?.record(.bot(bot.id), event)
      bots[bot.id] = reconcileIncomingBot(bot, startedAtEpoch: nil)
    case .botRemoved(let id):
      sinceAsked[.bots]?.record(.bot(id), event)
      bots[id] = nil
      botPins[id] = nil
      pendingCreatedBotChats[id] = nil
      botRequests = botRequests.filter { $0.value.botId != id }
      botMemoryProposals[id] = nil
    case .botRequest(let request):
      sinceAsked[.bots]?.record(.botRequest(request.id), event)
      botRequests[request.id] = request
    case .botMemoryProposals(let botId, let proposals):
      botMemoryProposals[botId] = proposals
    case .botChannelsChanged(let channels):
      sinceAsked[.bots]?.record(.botChannels, event)
      botChannels = channels
    case .botGroupsChanged(let state):
      botPins = state.pins
    case .botTargetsChanged, .externalConnect, .botHostOnline, .agentInboxChanged, .providersChanged,
      .agentProvidersChanged,
      .sessionPatches, .sshLeases, .other:
      break
    }
  }

  /// Shows a session archived before the host has closed it, clearing any pin and with the
  /// sub-sessions it leaves in the list on their own when `subSessions` is false; `archiveSettled`
  /// says how the host's went.
  public mutating func archiveNow(_ id: String, subSessions: Bool, at: Double) {
    let previousPin = (pinnedAt: summaries[id]?.pinnedAt, pinScope: summaries[id]?.pinScope)
    archiving[id] = (at, previousPin.pinnedAt, previousPin.pinScope)
    var ids: Set<String> = [id]
    defer { touched(ids) }
    if summaries[id]?.archivedAt == nil {
      summaries[id]?.archivedAt = at
      summaries[id]?.pinnedAt = nil
      summaries[id]?.pinScope = nil
    }
    guard !subSessions else { return }
    for kid in listedSubSessions(of: id) {
      guard let parentId = kid.parentId else { continue }
      leaving[kid.id] = (at, parentId, parentId)
      summaries[kid.id]?.parentId = nil
      ids.insert(kid.id)
    }
  }

  /// How the host's archive asked for `at` went; one that failed brings the session and its pin back.
  public mutating func archiveSettled(_ id: String, at: Double, archived: Bool) {
    guard let entry = archiving[id], entry.at == at else { return }
    archiving[id] = nil
    var ids: Set<String> = [id]
    defer { touched(ids) }
    if !archived && summaries[id]?.archivedAt == at {
      summaries[id]?.archivedAt = nil
      summaries[id]?.pinnedAt = entry.pinnedAt
      summaries[id]?.pinScope = entry.pinScope
    }
    for (kidId, left) in leaving where left.at == at {
      leaving[kidId] = nil
      // A host from before archiving alone archives the whole tree and keeps its sub-sessions
      // under the session.
      if !archived || left.reported != nil {
        summaries[kidId]?.parentId = left.parentId
        ids.insert(kidId)
      }
    }
  }

  /// A summary as the list shows it: one archived here stays archived, and a sub-session it leaves
  /// stays on its own, until the host answers.
  private mutating func listed(_ summary: SessionSummary) -> SessionSummary {
    var shown = summary
    if let entry = archiving[summary.id], shown.archivedAt == nil {
      shown.archivedAt = entry.at
      shown.pinnedAt = nil
      shown.pinScope = nil
    }
    if leaving[summary.id] != nil {
      leaving[summary.id]?.reported = summary.parentId
      shown.parentId = nil
    }
    return shown
  }

  /// The sub-sessions right under a session that the list shows, reached through its sub-agents.
  private func listedSubSessions(of id: String) -> [SessionSummary] {
    summaries.values.filter { $0.parentId == id }.flatMap { kid -> [SessionSummary] in
      if kid.origin == .subagent { return listedSubSessions(of: kid.id) }
      return kid.archivedAt == nil ? [kid] : []
    }
  }

  // MARK: - 乐观删除与粒子清扫暂留

  /// 在“灰飞烟灭”粒子清扫期间暂留会话树，不让主机提前推回的移除事件打断行高占位；
  /// 返回该会话及其全部后代会话的 id 集合。
  @discardableResult
  public mutating func holdDelete(_ id: String, at: Double) -> Set<String> {
    let ids = sessionTreeIds(of: id)
    var saved: [String: SessionSummary] = [:]
    for sessionId in ids {
      if let summary = summaries[sessionId] { saved[sessionId] = summary }
    }
    pendingDeletes[id] = PendingSessionDelete(at: at, holding: true, hostConfirmed: false, saved: saved)
    return ids
  }

  /// 清扫波结束时正式将暂留中的会话树从 `summaries` 中移出，让列表行平滑合拢。
  @discardableResult
  public mutating func commitDelete(_ id: String, at: Double) -> Set<String> {
    guard var pending = pendingDeletes[id], pending.at == at else { return [] }
    guard pending.holding else { return Set(pending.saved.keys) }
    pending.holding = false
    let removed = Set(pending.saved.keys).union([id])
    for sessionId in removed {
      summaries[sessionId] = nil
      if prepared?.id == sessionId { prepared = nil }
    }
    if pending.hostConfirmed {
      pendingDeletes[id] = nil
    } else {
      pendingDeletes[id] = pending
    }
    touched(removed)
    return removed
  }

  /// 立即乐观移除会话树（用于无粒子路径，如减弱动态效果或详情页直接删除）。
  @discardableResult
  public mutating func deleteNow(_ id: String, at: Double) -> Set<String> {
    _ = holdDelete(id, at: at)
    return commitDelete(id, at: at)
  }

  /// 主机返回会话删除结果；若失败则自动恢复被乐观移除的整棵会话树。
  public mutating func deleteSettled(_ id: String, at: Double, deleted: Bool) {
    guard let pending = pendingDeletes[id], pending.at == at else { return }
    if deleted {
      if pending.holding {
        pendingDeletes[id]?.hostConfirmed = true
      } else {
        pendingDeletes[id] = nil
      }
      return
    }
    pendingDeletes[id] = nil
    guard !pending.holding else { return }
    var restored: Set<String> = []
    for (sessionId, summary) in pending.saved where summaries[sessionId] == nil {
      summaries[sessionId] = summary
      restored.insert(sessionId)
    }
    if !restored.isEmpty { touched(restored) }
  }

  /// 在粒子清扫期间暂留工作流任务及其步骤会话。
  @discardableResult
  public mutating func holdDeleteTask(_ id: String, at: Double) -> Set<String> {
    guard let task = tasks[id] else { return [] }
    let steps = summaries.filter { $0.value.task?.taskId == id }
    pendingTaskDeletes[id] = PendingTaskDelete(at: at, holding: true, hostConfirmed: false, task: task, steps: steps)
    return Set(steps.keys)
  }

  /// 清扫波结束后从缓存移出工作流任务及其步骤会话。
  @discardableResult
  public mutating func commitDeleteTask(_ id: String, at: Double) -> Set<String> {
    guard var pending = pendingTaskDeletes[id], pending.at == at else { return [] }
    guard pending.holding else { return Set(pending.steps.keys) }
    pending.holding = false
    tasks[id] = nil
    let stepIds = Set(pending.steps.keys)
    dropSteps { $0 == id }
    if pending.hostConfirmed {
      pendingTaskDeletes[id] = nil
    } else {
      pendingTaskDeletes[id] = pending
    }
    return stepIds
  }

  /// 立即乐观移除工作流任务。
  @discardableResult
  public mutating func deleteTaskNow(_ id: String, at: Double) -> Set<String> {
    _ = holdDeleteTask(id, at: at)
    return commitDeleteTask(id, at: at)
  }

  /// 主机返回任务删除结果；若失败则恢复任务与其步骤会话。
  public mutating func deleteTaskSettled(_ id: String, at: Double, deleted: Bool) {
    guard let pending = pendingTaskDeletes[id], pending.at == at else { return }
    if deleted {
      if pending.holding {
        pendingTaskDeletes[id]?.hostConfirmed = true
      } else {
        pendingTaskDeletes[id] = nil
      }
      return
    }
    pendingTaskDeletes[id] = nil
    guard !pending.holding else { return }
    if tasks[id] == nil { tasks[id] = pending.task }
    var restored: Set<String> = []
    for (stepId, summary) in pending.steps where summaries[stepId] == nil {
      summaries[stepId] = summary
      restored.insert(stepId)
    }
    if !restored.isEmpty { touched(restored) }
  }

  /// 收集根会话及其所有后代会话 id（带访问集合避免异常数据形成环）。
  private func sessionTreeIds(of rootId: String) -> Set<String> {
    var result: Set<String> = [rootId]
    var queue: [String] = [rootId]
    while !queue.isEmpty {
      let current = queue.removeFirst()
      for summary in summaries.values where summary.parentId == current {
        if result.insert(summary.id).inserted {
          queue.append(summary.id)
        }
      }
    }
    return result
  }

  private func isDeletingSession(_ id: String) -> Bool {
    pendingDeletes.values.contains { !$0.holding && ($0.saved[id] != nil) }
      || pendingTaskDeletes.values.contains { !$0.holding && ($0.steps[id] != nil) }
  }

  private func isDeletingTask(_ id: String) -> Bool {
    pendingTaskDeletes[id]?.holding == false
  }

  private mutating func updateHoldingSnapshot(_ summary: SessionSummary) {
    for (rootId, pending) in pendingDeletes where pending.holding && pending.saved[summary.id] != nil {
      pendingDeletes[rootId]?.saved[summary.id] = summary
    }
  }

  /// 拦截正在粒子清扫占位期间提前到达的移除通知，防止下方行过早顶入未扫完的像素区域。
  private mutating func interceptHoldingRemoval(sessionId: String) -> Bool {
    var intercepted = false
    for (rootId, pending) in pendingDeletes
    where pending.holding && (rootId == sessionId || pending.saved[sessionId] != nil) {
      intercepted = true
      if rootId == sessionId {
        pendingDeletes[rootId]?.hostConfirmed = true
      }
    }
    for (taskId, pending) in pendingTaskDeletes where pending.holding && pending.steps[sessionId] != nil {
      intercepted = true
      _ = taskId
    }
    return intercepted
  }

  private mutating func reapplyHoldingSessions(into next: inout [String: SessionSummary]) {
    for (rootId, pending) in pendingDeletes where pending.holding {
      if next[rootId] == nil {
        pendingDeletes[rootId]?.hostConfirmed = true
      }
      for (sessionId, saved) in pending.saved {
        if let fresh = next[sessionId] {
          pendingDeletes[rootId]?.saved[sessionId] = fresh
        } else {
          next[sessionId] = saved
        }
      }
    }
    for (taskId, pending) in pendingTaskDeletes where pending.holding {
      for (stepId, saved) in pending.steps where next[stepId] == nil {
        next[stepId] = saved
        _ = taskId
      }
    }
  }

  private mutating func reapplyHoldingTasks(into next: inout [String: TaskSummary]) {
    for (taskId, pending) in pendingTaskDeletes where pending.holding {
      if let fresh = next[taskId] {
        pendingTaskDeletes[taskId]?.task = fresh
      } else {
        pendingTaskDeletes[taskId]?.hostConfirmed = true
        next[taskId] = pending.task
      }
    }
  }

  /// An agent by the name the host gives it, or "the agent" when the host lists none by its id.
  /// An external Bot is its own agent, which no computer lists.
  public func agentName(_ agentId: String?) -> String {
    if let name = agents.first(where: { $0.id == agentId })?.name { return name }
    guard let service = ExternalProvider(agentId: agentId) else { return t("the agent") }
    return bots.values.first { $0.agentId == agentId }?.name ?? service.name
  }

  /// The host ended the connection for `reason`; one that forgets this device leaves nothing.
  public mutating func closed(_ reason: ClosingReason) {
    guard reason.forgetsDevice else { return }
    let revision = summaryRevision
    var rounds = requestRounds
    rounds.next()
    self = HostCache()
    summaryRevision = revision
    requestRounds = rounds
    touched(nil)
  }
}
