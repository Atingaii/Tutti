import KettuKit
import Observation
import SwiftUI
import os

/// A session open on screen: the device's copy of its thread, kept current by patches.
@Observable
final class SessionModel {
  unowned let host: HostModel
  let id: String
  /// Each change is followed by `threadChanged`, which reads again what it touched.
  private(set) var thread: ThreadState?
  /// The thread's entries in order and its rows, by turn: a batch makes again only the rows of the
  /// turns it changed.
  @ObservationIgnored private var turns = ThreadTurns<ConversationItem, TurnFacts>(
    starts: { entry in
      // A card's answer draws no message, so it starts no turn of rows.
      if case .user(let user) = entry { user.approval != true } else { false }
    },
    make: { entries, runState in
      let items = ConversationItem.build(entries, runState: runState)
      return (items, TurnFacts(entries))
    },
    facts: { TurnFacts($0) })
  /// What the screen compares of the entries from one change to the next.
  private(set) var mark = EntriesMark()
  /// The thread's requests waiting for the user, oldest first, without the workflow cards.
  private(set) var requests: [OpenRequest] = []
  /// The thread's latest plan.
  private(set) var latestPlan: PlanEntry?
  /// The messages of the user's in the thread, of any kind.
  private(set) var userMessages = 0
  /// The thread has a message the composer's history can bring back.
  private(set) var hasSentMessages = false
  /// The thread has a call of a workflow tool, whose cards the host keeps.
  private(set) var callsWorkflow = false
  /// Own user prompt IDs after the latest agent switch that are eligible for Edit from here.
  private(set) var editableOwnPromptIds: Set<String> = []
  /// ID of the latest non-steered user entry in the thread.
  private(set) var lastTurnUserId: String?
  /// ID of the latest `turn_end` entry in the thread.
  private(set) var lastTurnEndId: String?
  /// What the running turn does, as its status line says it.
  private(set) var runActivity = RunActivity()
  /// What the thread's rows read of the session, kept apart from the thread so that a streaming
  /// reply or a changed option does not redraw every row.
  private(set) var origin: SessionOrigin?
  private(set) var agentId: String?
  private(set) var projectPath: String?
  private(set) var status: SessionStatus?
  private(set) var firstEntryId: String?
  /// The session's summary on its host, which the host hands over when it changes.
  private(set) var summary: SessionSummary?
  /// What the rows read of the summary and the parent's, each set only when it changes, since the
  /// summary changes with about every step: the folder it works in, its worktree's when it has one,
  /// which the thread's view does not carry.
  private(set) var folder: String?
  /// The session's pull request.
  private(set) var pr: PullRequestRef?
  /// The agent of the session that started this one, else this session's own.
  private(set) var parentAgentId: String?
  /// Values the user just chose for the session's options, shown until the host's session holds
  /// them too, so a switch moves under the finger instead of waiting for the computer.
  private(set) var pendingOptions: [String: ConfigValue] = [:]
  /// Optimistic provider selection while `sessions.setProvider` is in flight; outer nil means none in flight.
  private(set) var optimisticProvider: SessionProviderView?? = nil
  /// Staged provider target for `sessions.switchAgent` (handoff or cross-agent switch).
  var switchProvider: SessionProviderArg? = nil
  /// Notice banner state for an active next-turn or handoff provider switch.
  private(set) var providerSwitchNotice: SessionProviderNotice? = nil
  /// Monotonic counter guarding optimistic provider state against stale responses.
  @ObservationIgnored private var providerSwitchToken = 0
  /// When this device saw the thread's tool calls start and end.
  @ObservationIgnored private(set) var toolTimes = ToolTimes()
  /// When the thread shown was last current, while it is not live: the time this device saved it,
  /// for a thread drawn from the cache, or when the connection dropped. Nil once the host's
  /// snapshot has replaced it.
  private(set) var cachedAt: Date?
  private(set) var failure: String?
  /// Where the host's earlier entries end, while it has some before the first one here.
  private(set) var older: Int?
  /// Counts the times the thread was replaced as a whole, by a snapshot or a saved copy, as
  /// against patched or given earlier entries.
  private(set) var threadGeneration = 0
  /// The host's earlier page is on its way.
  private(set) var loadingOlder = false
  /// Steps whose whole entry is being read, and those whose read failed.
  private(set) var readingWhole: Set<String> = []
  private(set) var wholeFailed: Set<String> = []
  /// Per-row expand/collapse overrides for tool steps and multi-step work groups; kept
  /// `@ObservationIgnored` at the container level so toggling one row invalidates only that row.
  @ObservationIgnored private let disclosures = SessionDisclosureStore()
  var draft = "" {
    didSet { if draft != oldValue { keepDraft() } }
  }
  /// What goes with the draft.
  let attachments: DraftAttachments
  /// 队列立即发送协调器，确保在途期间防止连点重复派发，并在失败时保留队列条目。
  let queueSend = QueueSendNowCoordinator()
  /// Tracks dismissal and optimistic in-flight suppression for the composer's next-message guess.
  private(set) var suggestionState = PromptSuggestionState()
  /// The values chosen for the agent picked to take over, such as its model, and whether it sums
  /// up the earlier conversation first.
  var switchOptions: [String: ConfigValue] = [:]
  var switchSummarize = false
  /// The last request that failed, said over the composer or the dock until it is closed.
  var actionFailure: ActionFailure?
  /// Tracks whether an older host rejected direct `bot_work` approval with `restricted` without a usable fallback.
  var botWorkDirectRestricted = false
  /// A session forked from this one, to open.
  var forked: String?
  /// The pictures and videos the viewer shows over the conversation.
  var viewing: MediaTarget?
  /// Another agent picked to take over with the next message, between turns.
  var switchingTo: String?
  /// A passage of a reply the user is answering, shown over the reply box until it is sent.
  var replyQuote: String?
  /// A message to scroll to once the thread is on screen, as a search hit opens it: its entry and
  /// its position in the thread.
  var revealOnOpen: (entryId: String, pos: Int)?
  /// The model menu is asked to open on its agents, as a notice's Switch agent does.
  var choosingAgent = false
  /// A report the agent drafted, open in Report a problem to change before it goes.
  var reportDraft: ReportDraft?
  /// A short word at the top of the page that something was done, such as a copy.
  private(set) var flashed: Flash?
  /// What is picked and written so far for the requests in the dock.
  let requestDrafts = RequestDrafts()
  /// The request the dock shows, by its id; the oldest waiting when nil or answered.
  var dockPage: String?
  /// The dock gave way to the composer for a reply, until the requests change.
  var replyingInstead = false
  /// Asks the composer to take the keyboard, with the caret at the end; it clears it once done.
  var focusComposer = false
  /// Session info's sheet, opened from the tray's place/status items or the title menu.
  var infoOpen = false
  /// The side chat's sheet.
  var sideChatOpen = false
  /// A passage of a reply the next side question is about.
  var sideQuote: String?
  /// The find bar over the thread.
  var finding = false
  /// Comments on passages of replies, sent with the next message.
  var comments: [PassageComment] = []
  /// True while `sessions.rewind` is in flight, preventing duplicate Edit from here requests.
  private(set) var rewinding = false
  /// True while `sessions.putBack` is in flight, disabling the Put back button.
  private(set) var puttingBack = false
  /// Pending Edit from here confirmation facts presented as a sheet on `SessionScreen`.
  var pendingEditFacts: EditFromFacts?
  /// Messages written while the computer was being reached again, sent in order once it is back.
  private(set) var held: [HeldMessage] = [] {
    didSet { keepDraft() }
  }

  /// The thread's entries in order.
  var entries: [ThreadEntry] {
    access(keyPath: \.entries)
    return turns.entries
  }

  /// The conversation as its rows draw it.
  var items: [ConversationItem] {
    access(keyPath: \.items)
    return turns.rows
  }

  /// The requests waiting for the user, oldest first, a workflow card the host keeps at its call.
  var openRequests: [OpenRequest] {
    let cards = SuggestionCards.of(host, session: id)
    guard !cards.cards.isEmpty else { return requests }
    // The dock holds only the cards after the last message of the user's.
    let entries = entries
    let start = (entries.lastIndex { if case .user = $0 { true } else { false } }).map { $0 + 1 } ?? 0
    let tail = Array(entries[start...])
    let open = Dictionary(
      cards.waiting(in: tail).map { ($0.tool.id, $0.card) }, uniquingKeysWith: { first, _ in first })
    guard !open.isEmpty else { return requests }
    let before = requests.count - tail.count { OpenRequest($0) != nil }
    return Array(requests.prefix(before))
      + tail.compactMap { entry in
        if case .tool(let tool) = entry, let card = open[tool.id] { return .suggestion(card) }
        return OpenRequest(entry)
      }
  }

  /// 需要在会话底部 dock 展示的待处理请求，排除已在消息流内直接作答的提问卡片。
  var dockRequests: [OpenRequest] {
    openRequests.filter { !$0.answeredInline }
  }

  /// The request the dock shows: the one paged to while it waits, else the oldest.
  var dockRequest: OpenRequest? {
    let open = dockRequests
    // A request that holds the turn goes before one that does not, such as the folder's card.
    return open.first { $0.id == dockPage } ?? open.first { !$0.calm } ?? open.first
  }

  /// Pages the dock by `by` requests, wrapping at the ends.
  func turnDock(_ by: Int) {
    let open = dockRequests
    guard open.count > 1 else { return }
    let at = open.firstIndex { $0.id == dockRequest?.id } ?? 0
    dockPage = open[((at + by) % open.count + open.count) % open.count].id
  }

  /// Sends the answers to this session's requests; failures show on the session's page.
  var answerer: RequestAnswerer {
    RequestAnswerer(host: host, sessionId: id) { [weak self] in self?.fail($0) }
  }

  struct Flash: Identifiable, Equatable {
    let id = UUID()
    let text: String
  }

  @ObservationIgnored private var seq = 0
  /// 本地挂起中的乐观发送气泡队列，待主机回声后无感原位替换或失败时撤回。
  @ObservationIgnored private var optimisticSends = OptimisticSendQueue()
  /// Batches that wait for a snapshot, or for a thread that is not live to be live again.
  @ObservationIgnored private var early: [PatchBatch] = []
  /// The thread went stale only because the connection dropped, so a resumed session makes it
  /// live again.
  @ObservationIgnored private var droppedLive = false
  /// A snapshot is on its way, so batches wait for it instead of applying to the thread shown,
  /// which may be behind them.
  @ObservationIgnored private var awaitingSnapshot = false
  /// The snapshot being read, which another ask for one waits for.
  @ObservationIgnored private var opening: Task<Bool, Never>?
  /// Monotonic counter invalidating superseded snapshot loads across rapid session switches and reconnects.
  @ObservationIgnored private var readGeneration = 0
  /// The thread missed patches while no screen showed it, so it is read again before it is shown,
  /// and patches meanwhile are dropped.
  @ObservationIgnored private var needsRead = false
  /// The claim a tap holds on the session until its screen appears, so the thread is asked for at
  /// the tap instead of after the screen's first layout.
  @ObservationIgnored private var tapClaim: UUID?
  /// When the session was last tapped, for the time it took to show.
  @ObservationIgnored private var tappedAt: ContinuousClock.Instant?
  /// From the tap to the first frame that draws the live thread, for Instruments.
  @ObservationIgnored private var firstFrame: OSSignpostIntervalState?
  /// The session's screens alive, in front or under a screen pushed over them; while one is, the
  /// thread stays.
  @ObservationIgnored private var screensAlive = 0

  init(host: HostModel, id: String) {
    self.host = host
    self.id = id
    attachments = DraftAttachments(host: host, kept: true)
    summary = host.summaries[id]
    mirrorSummary()
    // Here rather than when the screen appears, so its first frame is the saved thread.
    drawCached()
    if let saved = host.savedDraft(id) {
      attachments.restore(saved)
      draft = saved.text
      held = saved.held.map(HeldMessage.init(saved:))
    }
    attachments.changed = { [weak self] in self?.keepDraft() }
  }

  /// Keeps what the box holds and the messages held on disk, so they outlive the app.
  private func keepDraft() {
    let (items, surfaces) = attachments.saved
    host.keepDraft(
      SessionDraft(text: draft, items: items, surfaces: surfaces, held: held.map(\.saved)), for: id)
  }

  var session: SessionView? { thread?.session }

  /// The session's agent by its harness's name, such as Claude Code for any of its accounts, or
  /// "the agent".
  var agentName: String { host.harnessName(summary?.agentId ?? agentId) }

  /// Whether this session has at least one completed or recorded user turn.
  var hasTurns: Bool { userMessages > 0 || older != nil }

  /// Authoritative provider recorded on the host for this session (nil when official).
  var baseProvider: SessionProviderView? { session?.provider ?? summary?.provider }

  /// Effective provider shown in the composer chip and model sheet.
  var effectiveProvider: SessionProviderView? {
    if let switchingTo {
      if let switchProvider {
        if case .official = switchProvider, host.isOfficialDisabled(for: switchingTo) {
          return host.defaultProviderView(for: switchingTo)
        }
        return switchProvider.view
      }
      if switchingTo != session?.agentId {
        return host.defaultProviderView(for: switchingTo)
      }
      return nil
    }
    return AgentProviderRouting.resolveEffectiveProvider(
      optimistic: optimisticProvider,
      pendingProvider: session?.pendingProvider,
      localSwitch: providerSwitchNotice?.target,
      sessionProvider: baseProvider
    )
  }

  /// The session's options as the controls show them: the host's, with the values just chosen
  /// and dynamic reasoning effort resolved when a custom provider is active.
  var config: [ConfigOption] {
    var shown = session?.config ?? []
    if !pendingOptions.isEmpty {
      shown = shown.map { option in
        var copy = option
        if let value = pendingOptions[option.id] { copy.value = value }
        return copy
      }
    }
    if let activeProvider = effectiveProvider, let currentAgentId = session?.agentId ?? agentId {
      let providerRecord = host.provider(id: activeProvider.providerId)
      let knownLevels = host.agentOptions.first { $0.agentId == currentAgentId }?.levels
      let currentEffort = shown.first { $0.category == .thoughtLevel && !$0.isBoolean }
      let effortId = AgentProviderRouting.effortOptionId(for: currentAgentId)
      let pickedEffort: String? = effortId.flatMap { id in
        if case .string(let value) = pendingOptions[id] { value } else { nil }
      }
      let resolvedEffort = AgentProviderRouting.resolveEffortOption(
        agentId: currentAgentId,
        providerView: activeProvider,
        providerRecord: providerRecord,
        knownLevels: knownLevels,
        fallbackOption: currentEffort,
        pickedValue: pickedEffort
      )
      if let resolvedEffort {
        if let idx = shown.firstIndex(where: { $0.category == .thoughtLevel && !$0.isBoolean }) {
          shown[idx] = resolvedEffort
        } else {
          let insertAt = (shown.firstIndex(where: { $0.category == .model }).map { $0 + 1 }) ?? shown.count
          shown.insert(resolvedEffort, at: insertAt)
        }
      } else {
        let modelMeta = providerRecord?.models.first { $0.id == activeProvider.model }
        if modelMeta?.reasoning == false {
          shown.removeAll { $0.category == .thoughtLevel && !$0.isBoolean }
        }
      }
    }
    return shown
  }

  /// The host's summary of this session changed.
  func summaryChanged(_ next: SessionSummary?) {
    if summary != next { summary = next }
    mirrorSummary()
  }

  /// Copies what the rows read of the summary and of the parent's, each only when it changed.
  private func mirrorSummary() {
    let folder = summary?.folder ?? projectPath
    if self.folder != folder { self.folder = folder }
    if pr != summary?.pr { pr = summary?.pr }
    let session = thread?.session
    let parent = session?.parentId.flatMap { host.summaries[$0]?.agentId } ?? session?.agentId
    if parentAgentId != parent { parentAgentId = parent }
  }

  /// What changed of the thread, so that only what it touched is read again.
  private enum ThreadChange {
    /// Replaced as a whole, reset or truncated.
    case whole
    /// Earlier entries put before the others.
    case prepended
    /// The thread this device saved, whose earlier turns wait for their rows.
    case saved
    /// Entries changed or added at the end, by id; none when only the session changed.
    case entries(Set<String>)
  }

  /// Reads again what a change of the thread touched: the rows of the turns it changed, and what is
  /// worked out of the entries and the session, each set only when it changed.
  private func threadChanged(_ change: ThreadChange) {
    if let thread { toolTimes.observe(thread) } else { toolTimes = ToolTimes() }
    let interval = Signposts.session.beginInterval("Build rows", id: Signposts.session.makeSignpostID())
    let lastRunState = thread?.session.turnRunState ?? .idle
    let changed =
      switch (change, thread) {
      case (.entries(let ids), let thread?):
        (!ids.isEmpty || lastRunState != turns.lastTurnRunState)
          && turns.update(thread, changed: ids, lastTurnRunState: lastRunState)
      case (.saved, let thread?): readSaved(thread, lastTurnRunState: lastRunState)
      default: turns.read(thread, lastTurnRunState: lastRunState)
      }
    Signposts.session.endInterval("Build rows", interval)
    if changed {
      if case .prepended = change { entriesChanged(edit: false) } else { entriesChanged(edit: true) }
    }
    let session = thread?.session
    if origin != session?.origin { origin = session?.origin }
    if agentId != session?.agentId { agentId = session?.agentId }
    if projectPath != session?.projectPath { projectPath = session?.projectPath }
    if status != session?.status { status = session?.status }
    suggestionState.observe(suggestion: session?.suggestion, isActivelyRunning: session?.isActivelyRunning ?? false)
    mirrorSummary()
    // A value the host now holds needs no holding here.
    if !pendingOptions.isEmpty, let config = session?.config {
      for option in config where pendingOptions[option.id] == option.value { pendingOptions[option.id] = nil }
    }
    if let notice = providerSwitchNotice, notice.mode == .sameProtocol, session?.isActivelyRunning == true {
      providerSwitchNotice = nil
    }
    let kept = turns.turns
    let run = RunActivity(
      turns.entries, active: { kind in kept.reduce(0) { $0 + $1.facts.active[kind, default: 0] } },
      subagents: { kept.flatMap(\.facts.subagents) }, waits: session?.status == .awaitingPermission)
    if runActivity != run { runActivity = run }
  }

  /// Tells the views that read the entries and the rows, and works out again what they hold.
  private func entriesChanged(edit: Bool) {
    withMutation(keyPath: \.entries) {}
    withMutation(keyPath: \.items) {}
    let entries = turns.entries
    let lastIsUser = if case .user = entries.last { true } else { false }
    mark = EntriesMark(
      changes: mark.changes + 1, edits: mark.edits + (edit ? 1 : 0), count: entries.count, rows: turns.rows.count,
      lastIsUser: lastIsUser)
    if firstEntryId != entries.first?.id { firstEntryId = entries.first?.id }
    let facts = turns.turns.map(\.facts)
    let requests = facts.flatMap(\.requests)
    if self.requests != requests {
      self.requests = requests
      if requests.isEmpty && botWorkDirectRestricted {
        botWorkDirectRestricted = false
      }
    }
    let plan = facts.last { $0.plan != nil }?.plan
    if latestPlan != plan { latestPlan = plan }
    let users = facts.reduce(0) { $0 + $1.users }
    if userMessages != users { userMessages = users }
    let sent = facts.contains { $0.sent }
    if hasSentMessages != sent { hasSentMessages = sent }
    let workflow = facts.contains { $0.callsWorkflow }
    if callsWorkflow != workflow { callsWorkflow = workflow }
    let editable = Rewind.editableOwnPromptIds(in: entries)
    if editableOwnPromptIds != editable { editableOwnPromptIds = editable }
    let lastUser = Rewind.lastUserEntryId(in: entries)
    if lastTurnUserId != lastUser { lastTurnUserId = lastUser }
    let lastEnd = Rewind.lastTurnEndId(in: entries)
    if lastTurnEndId != lastEnd { lastTurnEndId = lastEnd }
    // 当会话中出现已授予的 SSH 访问租约时，按需触发一次租约快照拉取以精确显示「撤销」按钮。
    if host.state.isConnected,
      entries.contains(where: {
        if case .sshAccess(let ask) = $0 { return ask.activeLeaseId != nil }
        return false
      })
    {
      let sessionId = id
      Task { [weak host] in
        await host?.ensureSshLeasesLoaded(for: sessionId)
      }
    }
  }

  /// The session was tapped and its screen is on its way: the host is asked for it now, under a
  /// claim of the tap's own that the screen takes over, or that lapses if it never comes.
  func prefetch() {
    tappedAt = .now
    if let firstFrame { Signposts.session.endInterval("First frame", firstFrame) }
    firstFrame = Signposts.session.beginInterval("First frame", id: Signposts.session.makeSignpostID())
    guard tapClaim == nil else { return }
    let claim = UUID()
    tapClaim = claim
    host.screens.appear(claim, sessionId: id)
    Task { await load() }
    Task {
      try? await Task.sleep(for: .seconds(10))
      releaseTap(claim)
    }
  }

  private func releaseTap(_ claim: UUID) {
    guard tapClaim == claim else { return }
    tapClaim = nil
    host.screens.disappear(claim)
  }

  /// `screen` shows this session; each screen that does holds its own watch on it.
  func appear(_ screen: UUID) async {
    host.screens.appear(screen, sessionId: id)
    host.screenChanged(id)
    if let tapClaim { releaseTap(tapClaim) }
    if thread == nil { drawCached() }
    await load()
    // What was held when the app last ran, or while no screen showed the session, goes now.
    if cachedAt == nil { sendHeld() }
    await attachments.confirmRestored()
  }

  /// The screen drew the live thread for the first time since the tap.
  func drewLive() {
    guard let tappedAt, thread != nil, cachedAt == nil else { return }
    self.tappedAt = nil
    if let firstFrame { Signposts.session.endInterval("First frame", firstFrame) }
    firstFrame = nil
    let ms = (ContinuousClock.now - tappedAt) / .milliseconds(1)
    Logger.timing.notice("session \(self.id, privacy: .private) shown in \(Int(ms)) ms")
    #if DEBUG
      SessionBench.firstFrameMs = ms
    #endif
  }

  /// Draws the session this device just started, with its first message, until the host's
  /// snapshot replaces it.
  func started(_ summary: SessionSummary, config: [ConfigOption], prompt: [UserContent]) {
    guard thread == nil, let first = try? ThreadState(started: summary, config: config, prompt: prompt, at: .now)
    else { return }
    thread = first
    threadChanged(.whole)
    threadGeneration += 1
    cachedAt = .now
  }

  /// Draws the thread this device saved, until the host's snapshot replaces it. Only its latest
  /// turns get their rows at once, so the push is not held up making rows the screen does not
  /// show; what it reads of the thread as a whole is read whole. The other rows are made once the
  /// push is over, unless the host's snapshot came first.
  private func drawCached() {
    #if DEBUG
      let started = ContinuousClock.now
      defer { SessionBench.savedThreadMs = (ContinuousClock.now - started) / .milliseconds(1) }
    #endif
    guard let cached = host.cachedThread(id), let saved = try? ThreadState(cached: cached) else { return }
    thread = saved
    threadChanged(.saved)
    threadGeneration += 1
    cachedAt = cached.savedAt
    if turns.waiting > 0 { makeWaitingRowsLater() }
  }

  /// The latest entries of a saved thread whose turns get their rows at once.
  private static let entriesAtOnce = 30

  /// Reads a saved thread with the rows of the turns of its latest entries, and of earlier turns
  /// until there are more rows than the screen first draws, so it draws what the whole thread's
  /// rows would make it draw.
  private func readSaved(_ thread: ThreadState, lastTurnRunState: TurnRunState) -> Bool {
    let changed = turns.read(thread, rowsForLast: Self.entriesAtOnce, lastTurnRunState: lastTurnRunState)
    while turns.waiting > 0, turns.rows.count <= SessionScreen.firstDrawn { turns.makeRows(turns: 1) }
    return changed
  }

  /// Makes the rows of a saved thread that still wait for them, as the screen is about to look for
  /// rows before those it draws. They go before the rows there, and the screen draws from its
  /// latest rows again, which are those it drew.
  func makeWaitingRows() {
    guard turns.waiting > 0 else { return }
    turns.makeRows()
    threadGeneration += 1
    withMutation(keyPath: \.items) {}
  }

  /// Makes them once the push and the rows' entrance are over, unless the thread was replaced
  /// meanwhile.
  private func makeWaitingRowsLater() {
    let generation = threadGeneration
    Task {
      try? await Task.sleep(for: .milliseconds(600))
      guard threadGeneration == generation else { return }
      makeWaitingRows()
    }
  }

  /// The connection dropped at `date`, so the thread shown is no longer live.
  func dropped(at date: Date) {
    guard thread != nil, cachedAt == nil, !needsRead else { return }
    cachedAt = date
    droppedLive = true
  }

  /// The host stopped sending patches for this session while it was off screen, so reopening it
  /// must watch and read a fresh snapshot, and any late patches meanwhile are ignored.
  func unwatched() {
    needsRead = true
    droppedLive = false
    early = []
  }

  /// The host kept the session through the drop: the thread is live again, and what it sends
  /// meanwhile applies on top.
  func resumed() {
    guard droppedLive else { return }
    droppedLive = false
    cachedAt = nil
    let held = early
    early = []
    receive(held)
  }

  /// The host dropped patches for this device, which fell behind: the thread is read again, and
  /// the batches that come meanwhile wait for the snapshot.
  func resync() async {
    awaitingSnapshot = true
    await open()
  }

  func disappear(_ screen: UUID) {
    host.screens.disappear(screen)
    host.screenChanged(id)
  }

  func screenMade() {
    screensAlive += 1
  }

  func screenGone() {
    screensAlive = max(0, screensAlive - 1)
    // After the update that let the screen go.
    if screensAlive == 0 { host.scheduleReleaseThreads() }
  }

  /// Lets the thread go, and the rows made of it, while no screen holds the session and the host
  /// no longer sends it; the draft and what was held to send stay. A screen that shows it again
  /// draws the copy saved on this device, then reads the host's.
  func releaseThread() {
    guard thread != nil, screensAlive == 0, opening == nil, !awaitingSnapshot else { return }
    host.settleThread(of: self)
    // The times this device saw its calls take, which no snapshot gives back.
    var times = toolTimes
    times.compact()
    thread = nil
    threadChanged(.whole)
    toolTimes = times
    older = nil
    cachedAt = nil
    droppedLive = false
    early = []
    optimisticSends.clear()
    needsRead = true
  }

  /// Drops the conversation, which the host no longer lets this device see.
  func forget(because reason: ClosingReason) {
    cancelOpening()
    thread = nil
    threadChanged(.whole)
    cachedAt = nil
    droppedLive = false
    early = []
    optimisticSends.clear()
    failure = reason.notice
  }

  /// Cancels any in-flight snapshot read and invalidates its generation so stale responses are ignored.
  func cancelOpening() {
    readGeneration += 1
    opening?.cancel()
    opening = nil
    awaitingSnapshot = false
  }

  /// Watches and opens the session in one round trip, the watch first, so no batch after the
  /// snapshot is missed; earlier ones are dropped by seq. A thread kept from an earlier visit stays
  /// on screen meanwhile, though the batches that come now may be ahead of it. A thread still live
  /// and watched, as one left a moment ago, is current already and not read again.
  func load() async {
    if let opening {
      if await opening.value { return }
      guard !Task.isCancelled else { return }
    } else if thread != nil, cachedAt == nil, !awaitingSnapshot, !needsRead, host.screens.isWatched(id) {
      return
    }
    awaitingSnapshot = true
    let interval = Signposts.session.beginInterval("Open session", id: Signposts.session.makeSignpostID())
    #if DEBUG
      let started = ContinuousClock.now
    #endif
    await read { model in try await model.host.screens.watchAndOpen(model.id) }
    Signposts.session.endInterval("Open session", interval)
    #if DEBUG
      SessionBench.openSessionMs = (ContinuousClock.now - started) / .milliseconds(1)
    #endif
  }

  /// Reads the conversation again from a snapshot, once the session is watched. A read already on
  /// its way, as when a reconnect and the screen ask together, is waited for instead of asking
  /// again: its batches are checked by seq like any other.
  func open() async {
    if let opening {
      if await opening.value { return }
      guard !Task.isCancelled else { return }
    }
    await read { model in try await model.host.client.open(model.id) }
  }

  /// The connection was made again and the session is about to be watched and opened with the
  /// others on screen, so the batches that come from now on wait for its snapshot.
  func reconnecting() {
    awaitingSnapshot = true
  }

  /// Takes the snapshot the reconnect read with its watch, or watches and reads the session again
  /// when it had none, as when its watch failed.
  func reopened(_ snapshot: Result<SessionSnapshot, any Error>?) async {
    guard let snapshot else {
      await load()
      return
    }
    if let opening {
      if await opening.value { return }
      guard !Task.isCancelled else { return }
    }
    await read { _ in try snapshot.get() }
  }

  private func read(_ snapshot: @escaping (SessionModel) async throws -> SessionSnapshot?) async {
    readGeneration += 1
    let generation = readGeneration
    opening?.cancel()
    awaitingSnapshot = true
    let task = Task { [weak self] in
      guard let self else { return false }
      return await self.readSnapshot(snapshot, generation: generation)
    }
    opening = task
    _ = await task.value
    if readGeneration == generation { opening = nil }
  }

  /// Whether a snapshot replaced the thread; nil from `read` means no screen shows the session any
  /// more, so it was not read.
  private func readSnapshot(
    _ read: (SessionModel) async throws -> SessionSnapshot?, generation: Int
  ) async -> Bool {
    defer {
      if readGeneration == generation { awaitingSnapshot = false }
    }
    do {
      guard let snapshot = try await read(self) else {
        guard !Task.isCancelled, readGeneration == generation else { return false }
        needsRead = true
        early = []
        return false
      }
      guard !Task.isCancelled, readGeneration == generation else { return false }
      var thread = try await ThreadState.reading(snapshot)
      guard !Task.isCancelled, readGeneration == generation else { return false }
      let held = early
      early = []
      seq = try thread.apply(held, after: snapshot.seq, partial: snapshot.older != nil)
      // Reconcile pending optimistic bubbles against the authoritative snapshot so echoed messages
      // settle cleanly without duplicates while unsent ones stay at the tail.
      optimisticSends.reconcileSnapshot(&thread, ownDeviceId: ownDeviceId)
      self.thread = thread
      threadChanged(.whole)
      threadGeneration += 1
      older = snapshot.older
      needsRead = false
      cachedAt = nil
      droppedLive = false
      failure = nil
      host.saveThread(of: self)
      return true
    } catch is CancellationError {
      return false
    } catch is PatchGap {
      guard !Task.isCancelled, readGeneration == generation else { return false }
      // A batch the host merged across the snapshot: start again from another one.
      Task { [weak self] in await self?.load() }
    } catch {
      guard !Task.isCancelled, readGeneration == generation else { return false }
      if needsRead { early = [] }
      if let words = host.words(for: error) { failure = words }
    }
    return false
  }

  /// Puts the host's page of entries before the first one here; false when none was read.
  func loadOlder() async -> Bool {
    guard let before = older, !loadingOlder, cachedAt == nil else { return false }
    loadingOlder = true
    defer { loadingOlder = false }
    guard let page = try? await host.client.page(id, before: before), var thread, older == before, cachedAt == nil
    else { return false }
    thread.prepend(page.entries)
    self.thread = thread
    threadChanged(.prepended)
    older = page.older
    return true
  }

  /// Reads back to the turn holding `pos` in one page, as a jump to a search hit needs; false when
  /// it is already here or nothing was read.
  func loadThrough(_ pos: Int) async -> Bool {
    guard let before = older, pos < before, !loadingOlder, cachedAt == nil else { return false }
    loadingOlder = true
    defer { loadingOlder = false }
    guard let page = try? await host.client.page(id, before: before, from: pos), var thread, older == before,
      cachedAt == nil
    else { return false }
    thread.prepend(page.entries)
    self.thread = thread
    threadChanged(.prepended)
    older = page.older
    return true
  }

  /// Reads a step's whole entry, which the host sent with its long output, input or change left out,
  /// and puts it in place of the digest.
  func readWhole(_ entryId: String) async {
    guard !readingWhole.contains(entryId) else { return }
    readingWhole.insert(entryId)
    wholeFailed.remove(entryId)
    defer { readingWhole.remove(entryId) }
    guard let entry = try? await host.client.entry(id, entryId: entryId) else {
      wholeFailed.insert(entryId)
      return
    }
    guard var thread else { return }
    thread.replace(entry)
    self.thread = thread
    threadChanged(.entries([entryId]))
    host.saveThread(of: self)
  }

  /// Applies the batches that came since the last pass together, so a backlog is one update.
  func receive(_ batches: [PatchBatch]) {
    // A thread waiting for a snapshot holds incoming batches until the snapshot arrives, even if
    // it was previously unwatched, so batches emitted right after the new watch are not lost.
    if awaitingSnapshot {
      early.append(contentsOf: batches)
      return
    }
    if needsRead { return }
    // A thread that is not live waits for the snapshot that replaces it, as no thread does.
    guard var current = thread, cachedAt == nil else {
      early.append(contentsOf: batches)
      return
    }
    guard batches.contains(where: { $0.seq > seq }) else { return }
    let interval = Signposts.session.beginInterval("Apply patches", id: Signposts.session.makeSignpostID())
    defer { Signposts.session.endInterval("Apply patches", interval) }
    do {
      // Apply incremental patches onto a local copy before publishing so a throwing patch never
      // leaves partial state behind and avoids force-unwrapping `thread`.
      let result = try optimisticSends.apply(
        batches, after: seq, partial: older != nil, ownDeviceId: ownDeviceId, to: &current)
      thread = current
      seq = result.lastSeq
      threadChanged(result.structural ? .whole : .entries(result.touchedIds))
      host.saveThread(of: self)
    } catch {
      // A gap, as when something was dropped on the way, or a patch that does not apply: the
      // thread stays on screen until a snapshot replaces it.
      awaitingSnapshot = true
      Task { [weak self] in await self?.load() }
    }
  }

  /// 当前设备在主机上的配对标识，用于区分本机回声与跨设备消息。
  private var ownDeviceId: String? { host.app?.deviceId }

  /// 查询工具/思考步骤是否处于展开状态（按 entryId 持久记忆且仅订阅当前行状态）。
  func isToolExpanded(_ entryId: String, defaultOpen: Bool) -> Bool {
    disclosures.isToolExpanded(entryId, defaultOpen: defaultOpen)
  }

  /// 切换指定工具/思考步骤的展开与折叠状态并按 entryId 记住。
  func toggleToolExpanded(_ entryId: String, defaultOpen: Bool) {
    disclosures.toggleToolExpanded(entryId, defaultOpen: defaultOpen)
  }

  /// 查询多步骤工作组是否展开（按组 ID 持久记忆且仅订阅当前组状态）。
  func isWorkExpanded(_ workId: String) -> Bool {
    disclosures.isWorkExpanded(workId)
  }

  /// 切换多步骤工作组展开与折叠状态。
  func toggleWorkExpanded(_ workId: String) {
    disclosures.toggleWorkExpanded(workId)
  }

  /// 立即在当前线程末尾追加一条本地乐观发送气泡，返回其唯一本地 ID。
  private func appendOptimistic(content: [UserContent], steered: Bool = false) -> String? {
    guard var current = thread,
      let item = try? optimisticSends.enqueue(content: content, steered: steered, into: &current)
    else { return nil }
    thread = current
    threadChanged(.whole)
    return item.id
  }

  /// 撤回指定 ID 的乐观发送气泡（发送 RPC 失败或转入排队队列时调用）。
  private func rollbackOptimistic(_ optimisticId: String?) {
    guard let optimisticId else { return }
    if optimisticSends.rollback(id: optimisticId, from: &thread) {
      threadChanged(.whole)
    }
  }

  /// What the batches after `seq` changed of the thread.
  private static func change(of batches: [PatchBatch], after seq: Int) -> ThreadChange {
    var ids: Set<String> = []
    for batch in batches where batch.seq > seq {
      for patch in batch.patches {
        switch patch {
        case .entryAdd(let entry): if let id = entry["id"]?.stringValue { ids.insert(id) }
        case .entryAppendText(let id, _), .entryAppendOutput(let id, _), .entryUpdate(let id, _): ids.insert(id)
        case .sessionUpdate: continue
        case .threadReset, .threadTruncate: return .whole
        }
      }
    }
    return .entries(ids)
  }

  // MARK: Actions

  private func run(_ action: @escaping () async throws -> Void) {
    Task {
      do { try await action() } catch { fail(error) }
    }
  }

  /// Says why a request failed over the bottom of the page; `notSent` when it was a message, which
  /// is back in the box.
  func fail(_ error: any Error, notSent: Bool = false) {
    fail(host.words(for: error), notSent: notSent)
  }

  func fail(_ words: String?, notSent: Bool = false) {
    guard let words else { return }
    actionFailure = ActionFailure(words: words, notSent: notSent)
  }

  /// 当前是否已有队列消息“立即发送”请求在途。
  var isSendingQueuedNow: Bool { queueSend.isSending }

  /// 输入框是否包含草稿内容（非空白文本、附件或批注评论，包含尚未上传完成的附件）。
  var hasDraftContent: Bool {
    let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return hasText || !attachments.isEmpty || !comments.isEmpty
  }

  /// Whether the draft can go: text or attachments, every attachment added, to a live thread.
  var canSend: Bool {
    hasDraftContent && attachments.isReady && (cachedAt == nil || host.signal.isBusy)
  }

  /// What a message took out of the box, to put back as it was if the computer refuses it.
  private struct Taken {
    /// The box's text as typed.
    let draft: String
    let attachments: DraftAttachments.Taken
    let comments: [PassageComment]
    /// The agent picked to take over with it, and its values.
    var switchTo: (agentId: String, options: [String: ConfigValue], summarize: Bool, provider: SessionProviderArg?)?
  }

  /// Empties the box for a message.
  private func take() -> Taken {
    let taken = Taken(draft: draft, attachments: attachments.take(), comments: comments)
    draft = ""
    comments = []
    return taken
  }

  /// Puts back a message that did not go, ahead of anything written since, and says why.
  private func putBack(_ taken: Taken, because error: any Error) {
    draft = draft.isEmpty ? taken.draft : "\(taken.draft)\n\(draft)"
    attachments.putBack(taken.attachments)
    comments = taken.comments + comments
    if let picked = taken.switchTo, switchingTo == nil {
      switchingTo = picked.agentId
      switchOptions = picked.options
      switchSummarize = picked.summarize
      switchProvider = picked.provider
    }
    fail(error, notSent: true)
  }

  /// Current next-message suggestion eligible to display, accounting for dismissal and in-flight
  /// sends.
  var activeSuggestion: String? {
    suggestionState.visible(from: session?.suggestion)
  }

  /// Hides the current next-message suggestion on this device until the host emits a new one.
  func dismissSuggestion() {
    suggestionState.dismiss(current: session?.suggestion)
  }

  /// Fills the composer with `text` and sends it immediately via the standard send pipeline.
  func sendSuggestion(_ text: String, runningMode: RunningSendMode? = nil) {
    guard let accepted = PromptSuggestion.acceptedText(text) else { return }
    draft = accepted
    send(runningMode: runningMode)
  }

  /// Runs what sends a message the box held; a failure puts the message back.
  private func send(_ taken: Taken, _ action: @escaping () async throws -> Void) {
    let hold = suggestionState.beginSend(current: session?.suggestion)
    Task {
      do {
        try await action()
        suggestionState.endSend(hold, failed: false)
      } catch {
        suggestionState.endSend(hold, failed: true)
        putBack(taken, because: error)
      }
    }
  }

  /// The session's active agent status from the host's agent list, if known.
  var currentAgent: AgentStatus? {
    guard let id = session?.agentId ?? agentId else { return nil }
    return host.agents.first { $0.id == id }
  }

  /// Whether the session's active agent supports steering messages into a running turn.
  var supportsSteering: Bool {
    currentAgent?.capabilities?.steering == true
  }

  /// Whether this session currently accepts Edit from here requests.
  var canEditSession: Bool {
    guard host.state.isConnected, cachedAt == nil else { return false }
    guard session?.heldOutside != true, summary?.worktree?.state != "gone" else { return false }
    return Rewind.canEditSession(session, agent: currentAgent, archived: host.isArchived(id))
  }

  /// Whether `entryId` can be edited from right now.
  func canEditFrom(_ entryId: String) -> Bool {
    !rewinding && !puttingBack && canEditSession && editableOwnPromptIds.contains(entryId)
  }

  /// Returns the last turn's user entry ID when `turnEndId` is the latest turn end and that user
  /// message can be edited from.
  func canEditCancelledTurn(turnEndId: String) -> String? {
    guard turnEndId == lastTurnEndId, let userId = lastTurnUserId, canEditFrom(userId) else { return nil }
    return userId
  }

  /// Starts Edit from here for `entryId`: rewinds immediately when trivial, or presents the
  /// confirmation sheet with the affected turns, work, files, and prompt cache facts.
  func requestEditFrom(_ entryId: String) {
    guard !rewinding, !puttingBack, canEditSession, let thread else { return }
    guard let facts = Rewind.facts(in: entries, session: thread.session, agent: currentAgent, entryId: entryId)
    else { return }
    if facts.needsConfirmation {
      pendingEditFacts = facts
    } else {
      editFromMessage(entryId)
    }
  }

  /// Rewinds the session to before `entryId`, saving the current composer draft on the host for
  /// Put back and prepending the rewound message above what the composer already holds.
  func editFromMessage(_ entryId: String) {
    guard !rewinding, !puttingBack else { return }
    guard host.state.isConnected else {
      fail(host.words(for: HostRequestError(code: "offline", message: "")))
      return
    }
    pendingEditFacts = nil
    actionFailure = nil
    let draftSnapshot = currentDraftContent()
    rewinding = true
    Task {
      defer { rewinding = false }
      do {
        let content = try await host.client.rewind(id, entryId: entryId, draft: draftSnapshot)
        let payload = Rewind.extractDraftPayload(from: content)
        draft = Rewind.prependMessage(payload.text, to: draft)
        attachments.prependRestored(attachments: payload.attachments, surfaces: payload.surfaces)
        replyingInstead = false
        focusComposer = true
      } catch is CancellationError {
        return
      } catch {
        let reason = host.words(for: error) ?? error.localizedDescription
        fail(String(localized: "Could not edit from here: \(reason)"))
      }
    }
  }

  /// Restores turns set aside by Edit from here and restores the composer draft saved before it.
  func putBackRewound() {
    guard !puttingBack, !rewinding else { return }
    guard host.state.isConnected else {
      fail(host.words(for: HostRequestError(code: "offline", message: "")))
      return
    }
    actionFailure = nil
    puttingBack = true
    Task {
      defer { puttingBack = false }
      do {
        let returned = try await host.client.putBack(id)
        let payload = Rewind.extractDraftPayload(from: returned)
        draft = payload.text
        comments = []
        attachments.replaceRestored(attachments: payload.attachments, surfaces: payload.surfaces)
      } catch is CancellationError {
        return
      } catch {
        let reason = host.words(for: error) ?? error.localizedDescription
        fail(String(localized: "Could not put back: \(reason)"))
      }
    }
  }

  private func currentDraftContent() -> [UserContent] {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    let message = Self.commentedMessage(comments, text)
    return (message.isEmpty ? [] : [.text(message)]) + attachments.content
  }

  /// Sends the draft and its attachments. While a turn is running, respects `runningMode` (or the
  /// device's stored `RunningSendMode` preference when nil), falling back to queueing when the
  /// active agent does not support steering.
  func send(runningMode: RunningSendMode? = nil) {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canSend, let session else { return }
    actionFailure = nil
    // `/btw` asks beside the session, unless the agent has a command of that name.
    if text.hasPrefix("/btw "), session.sideChat != nil, !session.commands.contains(where: { $0.name == "btw" }) {
      let question = String(text.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !question.isEmpty else { return }
      // The attachments stay in the box, since a side question takes none.
      let taken = Taken(draft: draft, attachments: .empty, comments: [])
      draft = ""
      sideChatOpen = true
      send(taken) { try await self.host.client.sideAsk(self.id, question: question) }
      return
    }
    var taken = take()
    let refs = taken.attachments.content
    let commented = taken.comments
    if !host.state.isConnected {
      // Kept on the phone while the computer is reached again, and sent as typed once it is back.
      held.append(HeldMessage(text: text, taken: taken.attachments, comments: commented))
      return
    }
    let message = Self.commentedMessage(commented, text)
    let content: [UserContent] = (message.isEmpty ? [] : [.text(message)]) + refs
    if !commented.isEmpty, switchingTo == nil {
      let marker = QueuedComments(
        count: commented.count, text: String((text.isEmpty ? commented[0].note : text).prefix(QueuedComments.maxText)))
      if session.isActivelyRunning {
        let effectiveMode = (runningMode ?? RunningSendMode.current()).effectiveMode(supportsSteering: supportsSteering)
        if effectiveMode == .steer {
          queueAndSteer(taken, content: content, comments: marker)
        } else {
          send(taken) { _ = try await self.host.client.queue(self.id, content: content, comments: marker) }
        }
      } else {
        let optimisticId = appendOptimistic(content: content)
        let hold = suggestionState.beginSend(current: session.suggestion)
        Task {
          do {
            let queuedId = try await self.host.client.queue(self.id, content: content, comments: marker)
            self.suggestionState.endSend(hold, failed: false)
            if queuedId != nil { self.rollbackOptimistic(optimisticId) }
          } catch {
            self.suggestionState.endSend(hold, failed: true)
            self.rollbackOptimistic(optimisticId)
            self.putBack(taken, because: error)
          }
        }
      }
    } else if session.isActivelyRunning {
      let effectiveMode = (runningMode ?? RunningSendMode.current()).effectiveMode(supportsSteering: supportsSteering)
      if effectiveMode == .steer {
        queueAndSteer(taken, content: content)
      } else {
        send(taken) { _ = try await self.host.client.queue(self.id, content: content) }
      }
    } else if session.isWaitingBackground {
      // 后台任务空闲等待态下，追问直接通过 `sessions.queue` 投递为新回合（与桌面端一致）。
      let optimisticId = appendOptimistic(content: content)
      let hold = suggestionState.beginSend(current: session.suggestion)
      Task {
        do {
          let queuedId = try await self.host.client.queue(self.id, content: content)
          self.suggestionState.endSend(hold, failed: false)
          if queuedId != nil { self.rollbackOptimistic(optimisticId) }
        } catch {
          self.suggestionState.endSend(hold, failed: true)
          self.rollbackOptimistic(optimisticId)
          self.putBack(taken, because: error)
        }
      }
    } else if let agent = switchingTo {
      let options = switchOptions
      let summarize = switchSummarize
      let provider: SessionProviderArg? =
        if let switchProvider {
          if case .official = switchProvider, host.isOfficialDisabled(for: agent) {
            host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
          } else {
            switchProvider
          }
        } else if agent != session.agentId {
          host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
        } else {
          nil
        }
      taken.switchTo = (agent, options, summarize, provider)
      cancelSwitch()
      send(taken) {
        try await self.host.client.switchAgent(
          self.id, agentId: agent, content: content, options: options, summarize: summarize, provider: provider)
      }
    } else {
      let optimisticId = appendOptimistic(content: content)
      let hold = suggestionState.beginSend(current: session.suggestion)
      Task {
        do {
          try await self.host.client.prompt(self.id, content: content)
          self.suggestionState.endSend(hold, failed: false)
        } catch {
          self.suggestionState.endSend(hold, failed: true)
          self.rollbackOptimistic(optimisticId)
          self.putBack(taken, because: error)
        }
      }
    }
  }

  /// Queues the message and steers it into the running turn. If queueing fails, the draft is
  /// restored; once queued, a failed steer rolls back the optimistic bubble and leaves the
  /// message safely in the queue.
  private func queueAndSteer(_ taken: Taken, content: [UserContent], comments: QueuedComments? = nil) {
    let optimisticId = appendOptimistic(content: content, steered: true)
    Task {
      do {
        guard let itemId = try await self.host.client.queue(self.id, content: content, comments: comments) else {
          return
        }
        do {
          try await self.host.client.steer(self.id, itemId: itemId)
        } catch {
          self.rollbackOptimistic(optimisticId)
          self.fail(error)
        }
      } catch {
        self.rollbackOptimistic(optimisticId)
        self.putBack(taken, because: error)
      }
    }
  }

  func stop() { run { try await self.host.client.cancel(self.id) } }

  /// Sends the draft into the running turn where the agent can steer; otherwise the host stops the
  /// turn and sends it as the next one. Once queued, a failed steer leaves it in the queue.
  func sendIntoTurn() {
    guard let drafted = takeDraft() else { return }
    let optimisticId = appendOptimistic(content: drafted.content, steered: true)
    Task {
      do {
        try await self.steer(drafted.content, comments: drafted.marker, optimisticId: optimisticId)
      } catch {
        self.rollbackOptimistic(optimisticId)
        self.putBack(drafted.taken, because: error)
      }
    }
  }

  /// Denies the request in the dock with the draft as what to do instead: the denial first, then
  /// the words, sent into the turn the denial lets go on. An option that takes a note carries them.
  func deny(_ tool: ToolEntry) {
    guard let permission = tool.permission else { return }
    let deny =
      permission.options.first { $0.kind == .rejectOnce } ?? permission.options.first { $0.kind == .rejectAlways }
    guard let deny, let drafted = takeDraft() else { return }
    let content = drafted.content
    let marker = drafted.marker
    let note = deny.note == true ? content.plainText : nil
    send(drafted.taken) {
      try await self.host.client.respondToPermission(
        self.id, requestId: permission.requestId, optionId: deny.id, note: note)
      if note == nil { try await self.steer(content, comments: marker) }
    }
  }

  /// The draft, comments, and attachments as content, emptying the box; nil when it cannot go.
  private func takeDraft() -> (taken: Taken, content: [UserContent], marker: QueuedComments?)? {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canSend else { return nil }
    let taken = take()
    let message = Self.commentedMessage(taken.comments, text)
    let content: [UserContent] = (message.isEmpty ? [] : [.text(message)]) + taken.attachments.content
    let marker = taken.comments.first.map { first in
      QueuedComments(
        count: taken.comments.count,
        text: String((text.isEmpty ? first.note : text).prefix(QueuedComments.maxText)))
    }
    return (taken, content, marker)
  }

  /// Queues the message and sends it now (steering where supported, else stopping and sending next).
  /// Once it is queued only a failed send-now can follow, which leaves it in the queue.
  private func steer(_ content: [UserContent], comments: QueuedComments? = nil, optimisticId: String? = nil)
    async throws
  {
    guard let itemId = try await host.client.queue(id, content: content, comments: comments) else { return }
    do {
      try await host.client.sendNow(id, itemId: itemId)
    } catch {
      rollbackOptimistic(optimisticId)
      fail(error)
    }
  }

  /// Drops a message held while the computer was away, and the attachments it added there.
  func removeHeld(_ message: HeldMessage) {
    held.removeAll { $0.id == message.id }
    host.removeAttachments(message.taken.records)
  }

  /// Sends what was held while the computer was away, oldest first, through the usual path; one
  /// the computer refuses goes back into the box.
  func sendHeld() {
    guard host.state.isConnected, session != nil, !held.isEmpty else { return }
    let waiting = held
    held = []
    Task {
      for message in waiting {
        let content: [UserContent] =
          (message.message.isEmpty ? [] : [.text(message.message)]) + message.taken.content
        do {
          // Through the queue, which sends at once when no turn runs and keeps their order.
          _ = try await host.client.queue(id, content: content, comments: message.marker)
        } catch {
          putBack(Taken(draft: message.text, attachments: message.taken, comments: message.comments), because: error)
        }
      }
    }
  }

  /// Adds a comment on the passage in `replyQuote`; with `send`, sends it with the draft now.
  func addComment(_ note: String, send now: Bool) {
    let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let quote = replyQuote, !words.isEmpty else { return }
    replyQuote = nil
    comments.append(PassageComment(passage: quote, note: words))
    if now { send() }
  }

  /// Each comment as its passage quoted and the note under it, then the message itself.
  static func commentedMessage(_ comments: [PassageComment], _ text: String) -> String {
    let parts = comments.map { replyMessage($0.passage, $0.note) } + (text.isEmpty ? [] : [text])
    return parts.joined(separator: "\n\n")
  }

  static func replyMessage(_ passage: String, _ answer: String) -> String {
    var quoted = passage.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
      .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if quoted.count > 2000 {
      quoted = String(quoted.prefix(2000)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
    let lines = quoted.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> \($0)" }
    return lines.joined(separator: "\n") + "\n\n" + answer
  }

  /// Picks the agent that takes over with the next message, with the values chosen for it; the
  /// session's own agent undoes the switch.
  func switchTo(_ agentId: String, options: [String: ConfigValue], provider: SessionProviderArg? = nil) {
    guard agentId != session?.agentId || provider != nil else {
      cancelSwitch()
      for (id, value) in options { setOption(id, value) }
      return
    }
    if switchingTo != agentId { switchOptions = [:] }
    switchingTo = agentId
    if let provider {
      if case .official = provider, host.isOfficialDisabled(for: agentId) {
        switchProvider = host.defaultProviderView(for: agentId).map(SessionProviderArg.provider)
      } else {
        switchProvider = provider
      }
    } else if agentId != session?.agentId {
      switchProvider = host.defaultProviderView(for: agentId).map(SessionProviderArg.provider)
    } else {
      switchProvider = nil
    }
    switchOptions.merge(options) { $1 }
  }

  func cancelSwitch() {
    switchingTo = nil
    switchOptions = [:]
    switchSummarize = false
    switchProvider = nil
    providerSwitchNotice = nil
  }

  func dismissProviderSwitchNotice() {
    if providerSwitchNotice?.mode == .handoff {
      cancelSwitch()
    } else {
      providerSwitchNotice = nil
    }
  }

  /// Applies a picked custom provider or official model in this session, following desktop policy.
  func selectProvider(_ selection: ModelMenuProviderSelection) {
    guard let currentAgentId = session?.agentId ?? agentId else { return }
    let running = session?.isActivelyRunning == true
    let nextView: SessionProviderView? = selection.provider.map { provider in
      SessionProviderView(providerId: provider.id, model: selection.modelId, protocol: selection.protocol)
    }

    // When already staging a switch to another agent, keep provider staged on that switch.
    if let stagedAgent = switchingTo, stagedAgent != currentAgentId {
      if nextView == nil, host.isOfficialDisabled(for: stagedAgent) {
        return
      }
      switchProvider = nextView.map(SessionProviderArg.provider) ?? .official
      if nextView == nil,
        let modelOptId = host.agentOptions.first(where: { $0.agentId == stagedAgent })?.config
          .first(where: { $0.category == .model })?.id
      {
        switchOptions[modelOptId] = .string(selection.modelId)
      }
      return
    }

    let currentBase = baseProvider
    let officialDisabled = host.isOfficialDisabled(for: currentAgentId)
    // Never switch to official or fall back to official when officialDisabled is set.
    // Only allow cancelling a pending provider switch on an existing historical official session.
    if nextView == nil, officialDisabled {
      guard currentBase == nil, hasTurns else { return }
      if effectiveProvider == nil && session?.pendingProvider == nil && providerSwitchNotice == nil {
        return
      }
    }
    let currentBaseRecord = currentBase.flatMap { host.provider(id: $0.providerId) }
    let currentTarget: SessionProviderTarget =
      if let currentBase {
        .provider(
          providerId: currentBase.providerId,
          protocol: AgentProviderRouting.resolveProtocol(
            agentId: currentAgentId, activeProvider: currentBase, providerRecord: currentBaseRecord),
          model: currentBase.model
        )
      } else {
        .official
      }
    let nextTarget: SessionProviderTarget =
      if let nextView {
        .provider(
          providerId: nextView.providerId,
          protocol: nextView.`protocol`
            ?? AgentProviderRouting.resolveProtocol(
              agentId: currentAgentId, activeProvider: nextView, providerRecord: selection.provider),
          model: nextView.model
        )
      } else {
        .official
      }
    let mode = AgentProviderRouting.classifySwitch(
      agentId: currentAgentId,
      hasTurns: hasTurns,
      current: currentTarget,
      next: nextTarget
    )
    let decision = AgentProviderRouting.decideSelection(
      turnBusy: running,
      sessionProvider: currentBase,
      nextProvider: nextView,
      mode: mode
    )

    // Remember agent default selection when this agent uses custom providers.
    let agentConfig = host.agentProviderConfig(for: currentAgentId)
    if let provider = selection.provider {
      if agentConfig.bindings.contains(where: { $0.providerId == provider.id }) {
        host.rememberAgentModelSelection(
          agentId: currentAgentId,
          choice: .provider(provider.id, model: selection.modelId)
        )
      }
    } else if !officialDisabled,
      agentConfig.defaultSelection?.kind == .provider || !agentConfig.bindings.isEmpty
    {
      host.rememberAgentModelSelection(
        agentId: currentAgentId,
        choice: .official(model: selection.modelId)
      )
    }

    let modelOptionId = session?.config.first { $0.category == .model }?.id
    let previousModelValue = session?.config.first { $0.category == .model }?.stringValue ?? ""

    switch decision {
    case .blockHandoff:
      actionFailure = ActionFailure(
        words: String(localized: "Wait for the current turn to finish before switching to official login.")
      )
      return

    case .stageHandoff:
      var handoffOpts: [String: ConfigValue] = [:]
      if nextView == nil, let modelOptionId {
        handoffOpts[modelOptionId] = .string(selection.modelId)
      }
      switchingTo = currentAgentId
      switchProvider = nextView.map(SessionProviderArg.provider) ?? .official
      switchOptions = handoffOpts
      providerSwitchNotice = SessionProviderNotice(
        target: nextTarget,
        targetProviderName: selection.provider?.name ?? String(localized: "Official"),
        targetModelName: selection.modelName,
        mode: .handoff,
        previousProvider: currentBase,
        previousModelValue: previousModelValue
      )
      return

    case .cancelPending, .queueProvider, .applyInPlace, .applySameProtocol:
      if switchingTo == currentAgentId {
        switchingTo = nil
        switchProvider = nil
        switchOptions = [:]
      }
      let sameProtocol: Bool =
        switch decision {
        case .queueProvider(let sp): sp
        case .applySameProtocol: true
        default: false
        }
      if decision == .applySameProtocol, hasTurns {
        providerSwitchNotice = SessionProviderNotice(
          target: nextTarget,
          targetProviderName: selection.provider?.name ?? String(localized: "Official"),
          targetModelName: selection.modelName,
          mode: .sameProtocol,
          previousProvider: currentBase,
          previousModelValue: previousModelValue
        )
      } else {
        providerSwitchNotice = nil
      }

      providerSwitchToken += 1
      let token = providerSwitchToken
      optimisticProvider = .some(nextView)
      if nextView == nil, let modelOptionId {
        pendingOptions[modelOptionId] = .string(selection.modelId)
      }

      Task {
        do {
          _ = try await host.client.setSessionProvider(id, provider: nextView, sameProtocol: sameProtocol)
          if nextView == nil, let modelOptionId {
            try? await host.client.setConfigOption(id, optionId: modelOptionId, value: .string(selection.modelId))
          }
          try? await Task.sleep(for: .milliseconds(350))
          if providerSwitchToken == token {
            optimisticProvider = nil
          }
        } catch {
          if providerSwitchToken == token {
            optimisticProvider = nil
            providerSwitchNotice = nil
          }
          if nextView == nil, let modelOptionId, pendingOptions[modelOptionId] == .string(selection.modelId) {
            pendingOptions[modelOptionId] = nil
          }
          fail(error)
        }
      }
    }
  }

  /// Reverts a pending next-turn or staged handoff provider switch back to the session's current source.
  func undoProviderSwitch() {
    guard let notice = providerSwitchNotice else {
      cancelSwitch()
      return
    }
    if notice.mode == .handoff {
      cancelSwitch()
      return
    }
    providerSwitchNotice = nil
    let previous = notice.previousProvider
    let providerRecord = previous.flatMap { host.provider(id: $0.providerId) }
    let prevModelId = previous?.model ?? notice.previousModelValue
    let prevModelName =
      if let previous {
        AgentProviderRouting.displayModelName(
          modelId: previous.model,
          modelName: providerRecord?.models.first { $0.id == previous.model }?.name
        )
      } else {
        session?.config.first { $0.category == .model }?.choices?.first { $0.value == prevModelId }?.name
          ?? prevModelId
      }
    selectProvider(
      ModelMenuProviderSelection(
        provider: providerRecord,
        protocol: previous?.`protocol`,
        modelId: prevModelId,
        modelName: prevModelName
      )
    )
  }

  /// 立即发送指定队列消息：若智能体支持实时插入则直接并入当前轮次，否则由主机停止当前轮次并作为下一轮发送。
  /// 在途期间忽略重复触发；操作失败时保留队列消息并展示错误原因。
  func sendNow(_ itemId: String) {
    guard !queueSend.isSending else { return }
    actionFailure = nil
    _ = queueSend.startSendNow(sessionId: id, itemId: itemId, using: host.client) { [weak self] error in
      self?.fail(error)
    }
  }

  func resumeQueue() { run { try await self.host.client.resumeQueue(self.id) } }

  /// Takes a queued message back into the box to change it.
  func edit(_ item: QueuedPrompt) {
    let text = item.content.plainText
    draft = draft.isEmpty ? text : "\(text)\n\(draft)"
    unqueue(item.id)
  }

  func retry() { run { try await self.host.client.retry(self.id) } }

  /// Picks up a turn the agent's exit cut short: "Continue" through the queue, as the desktop's
  /// Resume sends it, which starts the agent again.
  func resume() {
    let content: [UserContent] = [.text(String(localized: "Continue", comment: "The message Resume sends"))]
    run { _ = try await self.host.client.queue(self.id, content: content) }
  }

  /// Shows `text` at the top of the page for a moment.
  func flash(_ text: String) {
    let shown = Flash(text: text)
    flashed = shown
    Task {
      try? await Task.sleep(for: .seconds(1.6))
      if flashed == shown { flashed = nil }
    }
  }

  /// Answers a request; one that allows waits for Face ID first when the user asked for it.
  /// `note` goes with an option that takes one, such as what to change in a plan.
  func answer(requestId: String, optionId: String, allows: Bool, note: String? = nil) {
    run {
      if allows, !(await AppLock.mayAllow()) { return }
      try await self.host.client.respondToPermission(self.id, requestId: requestId, optionId: optionId, note: note)
    }
  }

  /// Answers an ask's questions together; none skips them all.
  func answer(requestId: String, answers: [QuestionAnswer]) {
    run { try await self.host.client.respondToQuestions(self.id, requestId: requestId, answers: answers) }
  }

  /// Answers an agent's request to use a mobile device; allowing waits for Face ID first when the
  /// user asked for it.
  func answerDeviceAccess(_ entryId: String, _ choice: DeviceAccessEntry.Choice) {
    Task {
      if choice != .deny, !(await AppLock.mayAllow()) { return }
      do {
        try await host.client.answerDeviceAccess(id, entryId: entryId, choice: choice)
      } catch let error as HostRequestError where error.code == "not_found" {
        // Answered already, here or on another device; the entry's update shows the answer.
      } catch {
        fail(error)
      }
    }
  }

  /// Answers the card holding the folder's own MCP servers; using them waits for Face ID first when
  /// the user asked for it.
  func answerProjectMcp(_ entryId: String, _ choice: ProjectMcpEntry.Choice) {
    Task {
      if choice != .skip, !(await AppLock.mayAllow()) { return }
      do {
        try await host.client.answerProjectMcp(id, entryId: entryId, choice: choice)
      } catch let error as HostRequestError where error.code == "not_found" {
        // Answered already, here or on another device; the entry's update shows the answer.
      } catch {
        fail(error)
      }
    }
  }

  /// Answers an agent's card that adds or switches a library MCP server; doing it waits for Face ID
  /// first when the user asked for it.
  func answerMcpChange(_ entryId: String, _ decision: McpChangeEntry.Decision) async {
    if decision == .confirm, !(await AppLock.mayAllow()) { return }
    do {
      try await host.client.answerMcpChange(id, entryId: entryId, decision: decision)
    } catch let error as HostRequestError where error.code == "not_found" || error.answeredAlready {
      // Answered already, here or on another device; the entry's update shows the answer.
    } catch {
      fail(error)
    }
  }

  /// Confirms or declines a Bot creation, update, deletion, or role-edit card.
  func answerBotChange(_ entryId: String, decision: BotChangeEntry.Decision, keepSessions: Bool? = nil) async {
    if decision == .confirm, !(await AppLock.mayAllow()) { return }
    do {
      try await host.client.answerBotChange(id, entryId: entryId, decision: decision, keepSessions: keepSessions)
    } catch let error as HostRequestError where error.code == "not_found" || error.answeredAlready {
      // Answered already, here or on another device; the entry's update shows the answer.
    } catch {
      fail(error)
    }
  }

  /// Confirms or declines a routine creation, update, deletion, or run card.
  func answerRoutineChange(_ entryId: String, decision: RoutineChangeEntry.Decision) async {
    if decision == .confirm, !(await AppLock.mayAllow()) { return }
    do {
      try await host.client.answerRoutineChange(id, entryId: entryId, decision: decision)
    } catch let error as HostRequestError where error.code == "not_found" || error.answeredAlready {
      // Answered already, here or on another device; the entry's update shows the answer.
    } catch {
      fail(error)
    }
  }

  /// Persists debounced local state edits on an inline GenUI card without interrupting interaction.
  func genUiSaveState(entryId: String, state: GenUiState) async {
    try? await host.client.genUiSaveState(id, entryId: entryId, state: state)
  }

  /// Submits a GenUI card action to the host.
  func genUiSubmit(
    entryId: String, action: String, label: String?, summary: String?, state: GenUiState,
    payload: GenUiState?
  ) async throws {
    try await host.client.genUiSubmit(
      id, entryId: entryId, action: action, label: label, summary: summary, state: state,
      payload: payload)
  }

  /// Dismisses a blocking GenUI card without submitting.
  func genUiDismiss(entryId: String) async throws {
    try await host.client.genUiDismiss(id, entryId: entryId)
  }

  /// Promotes an inline GenUI card into a versioned project Artifact.
  func genUiPromote(entryId: String) async throws -> GenUiPromoteResult {
    try await host.client.genUiPromote(id, entryId: entryId)
  }

  /// Answers a request by its entry; one answered already, here or on another device, needs no
  /// word, since the entry's update shows the answer. Allowing waits for Face ID first when the
  /// user asked for it.
  private func answerEntry(allows: Bool, _ send: @escaping () async throws -> Void) {
    Task {
      if allows, !(await AppLock.mayAllow()) { return }
      do {
        try await send()
      } catch let error as HostRequestError where error.answeredAlready {
      } catch {
        fail(error)
      }
    }
  }

  func answerProjectHooks(_ entryId: String, _ choice: ProjectHooksEntry.Choice) {
    answerEntry(allows: choice != .skip) {
      try await self.host.client.answerProjectHooks(self.id, entryId: entryId, choice: choice)
    }
  }

  func answerMemory(_ entryId: String, remember: Bool) {
    answerEntry(allows: false) {
      try await self.host.client.answerMemory(self.id, entryId: entryId, remember: remember)
    }
  }

  /// Takes a project memory write back; the host refuses once the entry changed again.
  func undoMemory(_ entryId: String) async {
    do {
      try await host.client.undoMemory(id, entryId: entryId)
    } catch let error as HostRequestError where error.code == "conflict" {
      fail(String(localized: "The memory changed after this write, so it stays as it is."))
    } catch let error as HostRequestError where error.code == "not_found" {
      fail(String(localized: "This write can no longer be undone."))
    } catch {
      fail(error)
    }
  }

  func answerControlAsk(_ entryId: String, _ outcome: ControlAskEntry.Answer) {
    answerEntry(allows: false) {
      try await self.host.client.answerControlAsk(self.id, entryId: entryId, outcome: outcome)
    }
  }

  func answerComputerApp(_ entryId: String, _ choice: HostRequestEntry.AppChoice) {
    answerEntry(allows: choice != .deny) {
      try await self.host.client.answerComputerApp(self.id, entryId: entryId, choice: choice)
    }
  }

  func answerBrowserOrigin(_ entryId: String, _ choice: HostRequestEntry.SiteChoice) {
    answerEntry(allows: choice != .deny) {
      try await self.host.client.answerBrowserOrigin(self.id, entryId: entryId, choice: choice)
    }
  }

  func declineComputerSetup(_ entryId: String) {
    answerEntry(allows: false) { try await self.host.client.declineComputerSetup(self.id, entryId: entryId) }
  }

  func declineFileAccess(_ entryId: String) {
    answerEntry(allows: false) { try await self.host.client.declineFileAccess(self.id, entryId: entryId) }
  }

  func dismissFileAccessFallback(_ entryId: String) {
    answerEntry(allows: false) { try await self.host.client.dismissFileAccessFallback(self.id, entryId: entryId) }
  }

  /// Takes back the session's allow for a device, so the agent's next use asks again.
  func revokeDeviceAccess(_ deviceId: String) async {
    do {
      try await host.client.revokeDeviceAccess(id, deviceId: deviceId)
    } catch {
      fail(error)
    }
  }

  /// Submits an MCP server's form; it waits for Face ID first when the user asked for it.
  func submitForm(requestId: String, values: [String: FormValue]) {
    answerEntry(allows: true) {
      try await self.host.client.respondWithValues(self.id, requestId: requestId, values: values)
    }
  }

  func unqueue(_ itemId: String) { run { try await self.host.client.unqueue(self.id, itemId: itemId) } }

  /// Shows the value at once and sends it; a value the host refuses goes back to the host's.
  func setOption(_ optionId: String, _ value: ConfigValue) {
    pendingOptions[optionId] = value
    Task {
      do {
        try await host.client.setConfigOption(id, optionId: optionId, value: value)
        // The host's patch with the value most often comes first, but can wait behind a long answer
        // on the relay; after that the host's own value shows, whatever it holds.
        try? await Task.sleep(for: .seconds(3))
      } catch {
        fail(error)
      }
      if pendingOptions[optionId] == value { pendingOptions[optionId] = nil }
    }
  }

  /// The agent may offer models it did not list when the session attached.
  func refreshModels() {
    Task { [host, id] in
      do { try await host.client.refreshModels(id) } catch {
        Logger.models.error("Could not read the agent's models again: \(error.localizedDescription, privacy: .public)")
      }
    }
  }

  func rename(_ title: String) {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    run { try await self.host.client.rename(self.id, title: trimmed.isEmpty ? nil : trimmed) }
  }
}

extension Logger {
  /// How long a session took to show after it was tapped, one line per open.
  static let timing = Logger(subsystem: "cn.sparkon.tutti.ios", category: "timing")
  static let models = Logger(subsystem: "cn.sparkon.tutti.ios", category: "models")
}

/// What the session works out of one turn of its thread, once, when the turn's rows are made.
struct TurnFacts {
  /// Its requests still waiting, oldest first.
  var requests: [OpenRequest] = []
  /// Its latest plan.
  var plan: PlanEntry?
  /// Its messages of the user's, of any kind, and whether one can come back in the composer.
  var users = 0
  var sent = false
  var callsWorkflow = false
  /// Its steps still going, by kind, and its sub-agents' sessions, for the running turn's line.
  var active: [ToolEntry.Kind: Int] = [:]
  var subagents: [String] = []

  init(_ entries: ArraySlice<ThreadEntry>) {
    for entry in entries {
      if let request = OpenRequest(entry) { requests.append(request) }
      switch entry {
      case .plan(let plan): self.plan = plan
      case .user(let user):
        users += 1
        if !sent { sent = InputHistory.text(of: user) != nil }
      case .tool(let tool):
        if tool.isActive { active[tool.kind, default: 0] += 1 }
        if !callsWorkflow { callsWorkflow = WorkflowCall.workflowTool(tool.title) != nil }
      case .subagent(let subagent): subagents.append(subagent.sessionId)
      default: break
      }
    }
  }
}

/// What the screen compares of the thread's entries from one change to the next, so it compares
/// no entries.
struct EntriesMark: Equatable {
  /// Counts the changes of the entries, and of those the ones that did more than put earlier
  /// entries before the others.
  var changes = 0
  var edits = 0
  var count = 0
  /// The rows the entries made.
  var rows = 0
  var lastIsUser = false
}

/// A request of the session's that failed, as the bottom of its page says it.
struct ActionFailure: Identifiable, Equatable {
  let id = UUID()
  let words: String
  /// It was a message, which is back in the box.
  var notSent = false
}

/// A note on a passage of a reply, held until the next message.
struct PassageComment: Identifiable, Hashable {
  let id = UUID()
  let passage: String
  let note: String
}

/// A message written while the computer was being reached again.
struct HeldMessage: Identifiable {
  let id = UUID()
  let text: String
  /// Its attachments, which go back into the box if the computer refuses it.
  let taken: DraftAttachments.Taken
  let comments: [PassageComment]

  init(text: String, taken: DraftAttachments.Taken, comments: [PassageComment]) {
    self.text = text
    self.taken = taken
    self.comments = comments
  }

  /// As the session's saved draft kept it.
  init(saved: SessionDraft.Held) {
    text = saved.text
    taken = DraftAttachments.Taken(saved: saved.items, surfaces: saved.surfaces)
    comments = saved.comments.map { PassageComment(passage: $0.passage, note: $0.note) }
  }

  /// What the session's saved draft keeps of it.
  var saved: SessionDraft.Held {
    let (items, surfaces) = taken.saved
    return SessionDraft.Held(
      text: text, comments: comments.map { .init(passage: $0.passage, note: $0.note) }, items: items,
      surfaces: surfaces)
  }

  /// What goes, comments first, as `send` writes it.
  var message: String { SessionModel.commentedMessage(comments, text) }

  var marker: QueuedComments? {
    guard let first = comments.first else { return nil }
    return QueuedComments(
      count: comments.count, text: String((text.isEmpty ? first.note : text).prefix(QueuedComments.maxText)))
  }
}
