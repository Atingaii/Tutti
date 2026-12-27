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
  private(set) var thread: ThreadState? {
    didSet {
      if session != thread?.session { session = thread?.session }
      let swarm = thread?.swarm != nil
      if hasSwarm != swarm { hasSwarm = swarm }
    }
  }
  /// The thread's session, kept apart from its entries: a view that reads this is drawn again when
  /// the session changes, not for each piece of a reply.
  private(set) var session: SessionView?
  /// The thread carries a swarm's state.
  private(set) var hasSwarm = false
  /// The first decision that holds the session up until the user makes it.
  private(set) var waitingDecision: DecisionEntry?
  /// How many rows the thread has.
  private(set) var rowCount = 0
  /// Whether earlier turns in the loaded thread are waiting to materialize their rows on demand.
  private(set) var hasWaitingRows = false
  /// The thread's last entry says something went wrong.
  private(set) var endsInError = false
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
  private(set) var latestPlan: TurnPlan?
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
  /// The entry the latest turn's rows begin at.
  private(set) var latestTurnStartId: String?
  /// Turn ends a message steered in after them, which leaves no empty reply to speak of. Each is
  /// found from the turn before the one that message starts.
  private(set) var overtakenEndIds: Set<String> = []
  /// The empty replies whose Retry is on its way, by their turn end, and why one did not go.
  private(set) var retryingReplies: Set<String> = []
  private(set) var retryFailures: [String: String] = [:]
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
  /// Monotonic counter incremented when disk-backed `.file` media in this session should revalidate.
  /// Only views rendering `.file` media observe this property.
  private(set) var mediaGeneration: UInt64 = 0
  @ObservationIgnored private var mediaRefreshTask: Task<Void, Never>?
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
  @ObservationIgnored var appliedShares: Set<UUID> = []
  /// The send of the draft that got no answer, which the same message sent again goes on from; kept
  /// as long as the draft holds something.
  @ObservationIgnored private var pendingSend: PendingSend?
  /// Messages sent from the box and not answered yet, as they are kept on disk.
  @ObservationIgnored private var inFlight: [SessionDraft.Held] = []
  /// Messages that were on their way when the app last closed, until the computer says whether they
  /// arrived.
  private(set) var unconfirmed: [SessionDraft.Held] = []
  @ObservationIgnored private var arrivalCheck: Task<Void, Never>?
  /// Asks the computer whether that send arrived.
  @ObservationIgnored private var sendCheck: Task<Void, Never>?
  /// The agent that send switches to.
  @ObservationIgnored private var pendingSwitch: String?
  /// 队列立即发送协调器，确保在途期间防止连点重复派发，并在失败时保留队列条目。
  let queueSend = QueueSendNowCoordinator()
  /// Coordinates editing queued prompts back into the composer without dropping non-text payloads.
  let queueEdit = QueueEditCoordinator()
  /// Locally tracked optimistic queued prompts awaiting host `session.patches` reconciliation.
  private(set) var optimisticQueue = OptimisticQueue()
  /// Tracks dismissal and optimistic in-flight suppression for the composer's next-message guess.
  private(set) var suggestionState = PromptSuggestionState()
  /// The values chosen for the agent picked to take over, such as its model, and whether it sums
  /// up the earlier conversation first.
  var switchOptions: [String: ConfigValue] = [:]
  var switchSummarize = false
  /// A held agent switch sent to the host, waiting for the session event to confirm it before
  /// draining another held message.
  @ObservationIgnored private var awaitingHeldSwitch: SessionDraft.Held.Switch?
  @ObservationIgnored private var heldBaseProvider: SessionProviderView?
  @ObservationIgnored private var heldConfig: [ConfigOption] = []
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
  var replyingInstead = false {
    didSet { if replyingInstead { dockChosen = nil } }
  }
  /// The request the user turned the dock to.
  private(set) var dockChosen: String?
  /// What the user did with the dock of a waiting step, in a step's session.
  var stepDock = StepDockChoice()
  /// The composer has the keyboard.
  var composing = false
  /// Asks the composer to take the keyboard, with the caret at the end; it clears it once done.
  var focusComposer = false
  /// Session info's sheet, opened from the tray's place/status items or the title menu.
  var infoOpen = false
  /// The side chat's sheet.
  var sideChatOpen = false
  /// The list of sent messages in the composer's place.
  var historyOpen = false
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
  /// Coordinates offline-held messages so each message stays persisted until confirmed by the host.
  private let heldQueue = HeldMessageQueue<HeldMessage>()
  /// Messages written while the computer was being reached again, sent in order once it is back.
  var held: [HeldMessage] { heldQueue.messages }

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
    dockChosen = dockPage
  }

  /// The dock shows `id` now. Moved on by itself, it no longer shows what the user chose, even when
  /// that one comes back.
  func dockShows(_ id: String?) {
    if id != dockChosen { dockChosen = nil }
  }

  /// Takes the user back from the composer to the request that waits.
  func returnToDock() {
    replyingInstead = false
  }

  /// The requests of the dock answered on this device a moment ago.
  @ObservationIgnored private var ownAnswers = OwnAnswers()

  func answeredInDock(_ id: String) { ownAnswers.note(id, at: Date.now.timeIntervalSinceReferenceDate) }

  func answeredHere(_ id: String) -> Bool { ownAnswers.has(id, at: Date.now.timeIntervalSinceReferenceDate) }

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
  /// Logical tick captured when `reconnecting()` begins before `HostModel` requests a reconnect snapshot.
  @ObservationIgnored private var pendingReconnectSnapshotTick: UInt64?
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
      appliedShares = Set(saved.appliedShares ?? [])
      let options = runsWith
      heldQueue.restore(saved.held.map { HeldMessage(saved: $0, in: id, options: options) })
      pendingSend = saved.pending
      unconfirmed = saved.sending.filter { $0.pending != nil }
      if saved.pending?.unsure == true { actionFailure = .unsure(host.unsureWords) }
      // Last, since setting it saves the draft, which has to hold all of the above by then.
      draft = saved.text
    }
    attachments.changed = { [weak self] in self?.keepDraft() }
    attachments.persistNow = { [weak self] in await self?.persistDraftNow() }
    checkPendingSend()
    checkUnconfirmed()
  }

  private func currentSessionDraft() -> SessionDraft {
    let (items, surfaces) = attachments.saved
    return SessionDraft(
      text: draft, items: items, surfaces: surfaces, held: held.map(\.saved), pending: pendingSend,
      appliedShares: appliedShares.isEmpty ? nil : Array(appliedShares), sending: unconfirmed + inFlight)
  }

  /// Keeps what the box holds and the messages held on disk, so they outlive the app.
  private func keepDraft(immediate: Bool = false) {
    if !hasDraftContent {
      pendingSend = nil
      appliedShares = []
    }
    host.keepDraft(currentSessionDraft(), for: id, immediate: immediate)
  }

  /// Saves the draft and held queue and waits until `DraftStore` writes them to disk.
  func persistDraftNow() async {
    await host.saveAndFlushDraft(currentSessionDraft(), for: id)
  }

  /// Effective queue rendered in `ComposerQueue`, overlaying optimistic local queue entries onto
  /// `hostQueue` while filtering out items already confirmed removed via `sessions.unqueue`.
  func displayedQueue(for hostQueue: [QueuedPrompt]) -> [QueuedPrompt] {
    optimisticQueue.merged(with: hostQueue)
  }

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
    guard let currentAgentId = session?.agentId ?? agentId else { return shown }
    return host.served(
      shown, by: effectiveProvider, agentId: currentAgentId, picks: pendingOptions,
      reportedOn: switchingTo == nil ? baseProvider : nil)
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
    /// A fresh host snapshot whose earlier turns materialize rows lazily as the user scrolls up.
    case snapshot
    /// Entries changed or added at the end, by id; none when only the session changed.
    case entries(Set<String>)
  }

  /// Reads again what a change of the thread touched: the rows of the turns it changed, and what is
  /// worked out of the entries and the session, each set only when it changed.
  private func threadChanged(_ change: ThreadChange) {
    if let thread { toolTimes.observe(thread) } else { toolTimes = ToolTimes() }
    let interval = Signposts.session.beginInterval("Build rows", id: Signposts.session.makeSignpostID())
    let lastRunState = session?.turnRunState ?? .idle
    let changed =
      switch (change, thread) {
      case (.entries(let ids), let thread?):
        (!ids.isEmpty || lastRunState != turns.lastTurnRunState)
          && turns.update(thread, changed: ids, lastTurnRunState: lastRunState)
      case (.saved, let thread?), (.snapshot, let thread?):
        readLazy(thread, lastTurnRunState: lastRunState)
      case (.whole, let thread?):
        readWhole(thread, lastTurnRunState: lastRunState)
      default:
        turns.read(thread, lastTurnRunState: lastRunState)
      }
    Signposts.session.endInterval("Build rows", interval)
    if changed {
      if case .prepended = change { entriesChanged(edit: false) } else { entriesChanged(edit: true) }
    } else if hasWaitingRows != (turns.waiting > 0) {
      hasWaitingRows = turns.waiting > 0
    }
    if origin != session?.origin { origin = session?.origin }
    let agentChanged = agentId != session?.agentId
    if agentChanged { agentId = session?.agentId }
    if projectPath != session?.projectPath { projectPath = session?.projectPath }
    let turned = status != session?.status
    if turned { status = session?.status }
    let providerChanged = heldBaseProvider != baseProvider
    if providerChanged { heldBaseProvider = baseProvider }
    let configChanged = heldConfig != (session?.config ?? [])
    if configChanged { heldConfig = session?.config ?? [] }
    if let waiting = awaitingHeldSwitch, let session,
      waiting.matches(agentId: session.agentId, provider: baseProvider)
    {
      awaitingHeldSwitch = nil
    }
    // Written only when it changed: the composer reads it, and would be drawn again for each piece of
    // a reply.
    var suggestion = suggestionState
    suggestion.observe(suggestion: session?.suggestion, isActivelyRunning: session?.isActivelyRunning ?? false)
    if suggestionState != suggestion { suggestionState = suggestion }
    if let queue = session?.queue { queueEdit.reconcileQueue(queue) }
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
    // A held message may wait for the turn to end or for a prior switch to update the session.
    if (turned || agentChanged || providerChanged || configChanged), cachedAt == nil,
      held.first?.switchTo != nil
    {
      sendHeld()
    }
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
    if rowCount != turns.rows.count { rowCount = turns.rows.count }
    let waitingRows = turns.waiting > 0
    if hasWaitingRows != waitingRows { hasWaitingRows = waitingRows }
    if firstEntryId != entries.first?.id { firstEntryId = entries.first?.id }
    let decision = entries.lazy.compactMap { entry -> DecisionEntry? in
      if case .decision(let decision) = entry, decision.isBlockingWaiting { decision } else { nil }
    }.first
    if waitingDecision != decision { waitingDecision = decision }
    let failed = if case .notice(let notice) = entries.last { notice.severity == .error } else { false }
    if endsInError != failed { endsInError = failed }
    let facts = turns.turns.map(\.facts)
    let requests = facts.flatMap(\.requests)
    if self.requests != requests {
      self.requests = requests
      if requests.isEmpty && botWorkDirectRestricted {
        botWorkDirectRestricted = false
      }
    }
    let plan = TurnPlan(entries)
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
    let latestStart = turns.turns.last.map { entries[$0.entries.lowerBound].id }
    if latestTurnStartId != latestStart { latestTurnStartId = latestStart }
    var overtaken: Set<String> = []
    for (before, turn) in zip(turns.turns, turns.turns.dropFirst()) {
      guard case .user(let user) = entries[turn.entries.lowerBound], user.steered == true else { continue }
      let end = entries[before.entries].last { if case .turnEnd = $0 { true } else { false } }
      if let end { overtaken.insert(end.id) }
    }
    if overtakenEndIds != overtaken { overtakenEndIds = overtaken }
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
    let generationBeforeLoad = threadGeneration
    await load()
    // Re-entering a session whose thread is still live does not trigger `readSnapshot`, so
    // invalidate here once to ensure any overwritten disk files revalidate via `length: 0`.
    if threadGeneration == generationBeforeLoad {
      invalidateSessionMedia(immediate: true)
    }
    // What was held when the app last ran, or while no screen showed the session, goes now.
    if cachedAt == nil { sendHeld() }
    await attachments.confirmRestored()
  }

  /// Marks disk-backed `.file` media in this session stale and notifies mounted media views to
  /// revalidate (debounced for bursts of tool completions, or immediate on session entry/snapshot).
  func invalidateSessionMedia(immediate: Bool = false) {
    MediaLoading.invalidateSession(hostId: host.id, sessionId: id)
    if immediate {
      bumpMediaGeneration()
    } else {
      scheduleMediaRefresh()
    }
  }

  /// Notifies mounted `.file` media views to revalidate after an external/host-wide invalidation.
  func bumpMediaGeneration() {
    mediaRefreshTask?.cancel()
    mediaRefreshTask = nil
    mediaGeneration &+= 1
  }

  private func scheduleMediaRefresh() {
    mediaRefreshTask?.cancel()
    mediaRefreshTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled, let self else { return }
      self.mediaRefreshTask = nil
      self.mediaGeneration &+= 1
    }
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
  /// turns get their rows at once, so opening a long session is not held up making rows the screen
  /// does not show; earlier turns materialize on demand as the user scrolls up or jumps to an entry.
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
  }

  /// The latest entries of a cached or freshly opened snapshot whose turns get their rows at once.
  private static let entriesAtOnce = 30

  /// Reads a thread with rows for its latest turns, pulling in earlier turns until there are more
  /// rows than the screen first draws so initial presentation renders only the visible tail.
  private func readLazy(
    _ thread: ThreadState, lastTurnRunState: TurnRunState, minEntries: Int = SessionModel.entriesAtOnce
  ) -> Bool {
    let changed = turns.read(thread, rowsForLast: minEntries, lastTurnRunState: lastTurnRunState)
    while turns.waiting > 0, turns.rows.count <= SessionScreen.firstDrawn { turns.makeRows(turns: 1) }
    return changed
  }

  /// Re-reads the thread after a structural change while preserving the lazy window whenever
  /// earlier turns are still waiting for their rows.
  private func readWhole(_ thread: ThreadState, lastTurnRunState: TurnRunState) -> Bool {
    if turns.waiting > 0, turns.waiting <= turns.turns.count {
      let materializedEntries = max(
        Self.entriesAtOnce,
        turns.entries.count - turns.turns[turns.waiting - 1].entries.upperBound
      )
      return readLazy(thread, lastTurnRunState: lastTurnRunState, minEntries: materializedEntries)
    }
    return turns.read(thread, lastTurnRunState: lastTurnRunState)
  }

  /// Materializes rows for earlier turns deferred during initial cache/snapshot load.
  /// Pass `atLeastRows` to bound main-thread work per scroll-up batch, or `nil` to materialize all
  /// remaining waiting turns (for example before jumping to a search or outline target).
  /// Returns the number of rows prepended ahead of the existing rows.
  @discardableResult
  func makeWaitingRows(atLeastRows targetRows: Int? = nil) -> Int {
    guard turns.waiting > 0 else { return 0 }
    let before = turns.rows.count
    if let targetRows {
      let target = max(1, targetRows)
      while turns.waiting > 0, turns.rows.count - before < target {
        turns.makeRows(turns: 1)
      }
    } else {
      turns.makeRows()
    }
    let added = turns.rows.count - before
    if rowCount != turns.rows.count { rowCount = turns.rows.count }
    let waitingRows = turns.waiting > 0
    if hasWaitingRows != waitingRows { hasWaitingRows = waitingRows }
    if added > 0 {
      withMutation(keyPath: \.items) {}
    }
    return added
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
    heldBatches = []
  }

  /// The host kept the session through the drop: the thread is live again, and what it sends
  /// meanwhile applies on top.
  func resumed() {
    guard droppedLive else { return }
    droppedLive = false
    cachedAt = nil
    let held = early
    early = []
    apply(held)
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
    heldBatches = []
    optimisticSends.clear()
    optimisticQueue.clear()
    pendingReconnectSnapshotTick = nil
    needsRead = true
  }

  /// Drops the conversation, which the host no longer lets this device see.
  func forget(because reason: ClosingReason) {
    cancelOpening()
    mediaRefreshTask?.cancel()
    mediaRefreshTask = nil
    MediaLoading.forgetSession(hostId: host.id, sessionId: id)
    heldQueue.cancelDrain()
    awaitingHeldSwitch = nil
    thread = nil
    threadChanged(.whole)
    cachedAt = nil
    droppedLive = false
    early = []
    heldBatches = []
    optimisticSends.clear()
    optimisticQueue.clear()
    pendingReconnectSnapshotTick = nil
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
    awaitingHeldSwitch = nil
    pendingReconnectSnapshotTick = optimisticQueue.currentTick
  }

  /// Takes the snapshot the reconnect read with its watch, or watches and reads the session again
  /// when it had none, as when its watch failed.
  func reopened(_ snapshot: Result<SessionSnapshot, any Error>?) async {
    guard let snapshot else {
      await load()
      if cachedAt == nil { sendHeld() }
      return
    }
    if let opening {
      if await opening.value {
        if cachedAt == nil { sendHeld() }
        return
      }
      guard !Task.isCancelled else { return }
    }
    await read { _ in try snapshot.get() }
    if cachedAt == nil { sendHeld() }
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
    let snapshotStartTick = pendingReconnectSnapshotTick ?? optimisticQueue.currentTick
    pendingReconnectSnapshotTick = nil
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
      // Reconcile pending optimistic bubbles and queued prompts against the authoritative snapshot
      // so echoed/accepted items settle cleanly without duplicates while unsent ones stay visible.
      let claimedUserEntryIds = optimisticSends.reconcileSnapshot(&thread, ownDeviceId: ownDeviceId)
      let drainedQueuedIds = optimisticQueue.reconcileSnapshot(
        thread,
        snapshotStartTick: snapshotStartTick,
        earlyBatches: held,
        afterSeq: snapshot.seq,
        ownDeviceId: ownDeviceId,
        claimedUserEntryIds: claimedUserEntryIds
      )
      for drainedId in drainedQueuedIds {
        queueEdit.forget(drainedId)
      }
      self.thread = thread
      threadChanged(.snapshot)
      threadGeneration += 1
      invalidateSessionMedia(immediate: true)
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

  /// Puts the host's page of entries before the first one here, once `ready` returns; false when
  /// none was read. The page is the host's own size, or `entries` back to the start of their turn.
  func loadOlder(entries: Int? = nil, ready: () async -> Void = {}) async -> Bool {
    guard let before = older, !loadingOlder, cachedAt == nil else { return false }
    loadingOlder = true
    defer { loadingOlder = false }
    let from = entries.map { max(0, before - $0) }
    guard var page = await readPage(before: before, from: from) else { return false }
    pageEntries = Set(page.entries.compactMap { $0["id"]?.stringValue })
    await ready()
    let changed = pageEntryChanged
    pageEntries = []
    pageEntryChanged = false
    if changed {
      // One of its entries changed while it waited, which the thread could not take in.
      guard let again = await readPage(before: before, from: from) else { return false }
      page = again
    }
    return prepend(page, before: before)
  }

  /// Reads an earlier page. What the host sent before it, which may still wait for the scroll, is
  /// taken in first: the page has it already.
  private func readPage(before: Int, from: Int?) async -> OlderPage? {
    guard let page = try? await host.client.page(id, before: before, from: from) else { return nil }
    applyHeldBatches()
    return page
  }

  /// Puts an earlier page before the first entry, unless the thread was read again meanwhile.
  private func prepend(_ page: OlderPage, before: Int) -> Bool {
    guard var thread, older == before, cachedAt == nil else { return false }
    thread.prepend(page.entries)
    insertingAbove {
      self.thread = thread
      threadChanged(.prepended)
      older = page.older
    }
    return true
  }

  /// Reads back to the turn holding `pos` in one page, as a jump to a search hit needs; false when
  /// it is already here or nothing was read.
  func loadThrough(_ pos: Int) async -> Bool {
    guard let before = older, pos < before, !loadingOlder, cachedAt == nil else { return false }
    loadingOlder = true
    defer { loadingOlder = false }
    guard let page = await readPage(before: before, from: pos) else { return false }
    return prepend(page, before: before)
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

  /// A finger, or its momentum, moves the thread. What the host sends is then taken in a few times a
  /// second rather than as it comes, since each update costs the scroll a frame.
  @ObservationIgnored var isScrolling = false {
    didSet { if !isScrolling { applyHeldBatches() } }
  }
  /// The batches that wait while the thread scrolls.
  @ObservationIgnored private var heldBatches: [PatchBatch] = []
  /// The entries of an earlier page that was read and waits to be put in, and whether the host
  /// changed one of them since.
  @ObservationIgnored private var pageEntries: Set<String> = []
  @ObservationIgnored private var pageEntryChanged = false

  /// Takes in the batches the host sent, at once or a moment later while the thread scrolls.
  func receive(_ batches: [PatchBatch]) {
    guard isScrolling else {
      apply(batches)
      return
    }
    heldBatches += batches
    guard heldBatches.count == batches.count else { return }
    Task {
      try? await Task.sleep(for: .milliseconds(300))
      applyHeldBatches()
    }
  }

  private func applyHeldBatches() {
    guard !heldBatches.isEmpty else { return }
    let held = heldBatches
    heldBatches = []
    apply(held)
  }

  /// Applies the batches that came since the last pass together, so a backlog is one update.
  private func apply(_ batches: [PatchBatch]) {
    // A thread waiting for a snapshot holds incoming batches until the snapshot arrives, even if
    // it was previously unwatched, so batches emitted right after the new watch are not lost.
    if awaitingSnapshot {
      early.append(contentsOf: batches)
      return
    }
    if needsRead { return }
    // A thread that is not live waits for the snapshot that replaces it, as no thread does.
    guard let session, cachedAt == nil else {
      early.append(contentsOf: batches)
      return
    }
    guard batches.contains(where: { $0.seq > seq }) else { return }
    let interval = Signposts.session.beginInterval("Apply patches", id: Signposts.session.makeSignpostID())
    defer { Signposts.session.endInterval("Apply patches", interval) }
    do {
      let oldSeq = seq
      let previousHostQueue = session.queue
      let mayMutateDisk = batches.contains { batch in
        batch.seq > oldSeq
          && batch.patches.contains { patch in
            switch patch {
            case .entryAppendText, .entryAppendOutput, .sessionUpdate: false
            default: true
            }
          }
      }
      let previousEntries = mayMutateDisk ? updatedEntries(batches, after: oldSeq) : [:]
      // In place, since a second copy of a long thread would be made for each piece of a reply; a
      // patch that does not apply leaves the thread as it was.
      let result = try optimisticSends.apply(
        batches, after: seq, partial: older != nil, ownDeviceId: ownDeviceId, to: &thread!)
      seq = result.lastSeq
      var queue = optimisticQueue
      let drainedQueuedIds = queue.reconcilePatches(
        batches,
        after: oldSeq,
        previousHostQueue: previousHostQueue,
        currentHostQueue: self.session?.queue ?? [],
        sessionStatus: self.session?.status ?? session.status,
        ownDeviceId: ownDeviceId,
        claimedUserEntryIds: result.settledUserEntryIds
      )
      if optimisticQueue != queue { optimisticQueue = queue }
      for drainedId in drainedQueuedIds {
        queueEdit.forget(drainedId)
      }
      if !pageEntries.isDisjoint(with: result.touchedIds) { pageEntryChanged = true }
      threadChanged(result.structural ? .whole : .entries(result.touchedIds))
      if mayMutateDisk,
        MediaThreadMutation.mayHaveMutatedMedia(
          previous: previousEntries, current: thread?.byId ?? [:], batches: batches, after: oldSeq)
      {
        invalidateSessionMedia(immediate: false)
      }
      host.saveThread(of: self)
    } catch {
      // A gap, as when something was dropped on the way, or a patch that does not apply: the
      // thread stays on screen until a snapshot replaces it.
      awaitingSnapshot = true
      Task { [weak self] in await self?.load() }
    }
  }

  /// The entries the batches after `seq` update, as they are before those apply.
  private func updatedEntries(_ batches: [PatchBatch], after seq: Int) -> [String: ThreadEntry] {
    var entries: [String: ThreadEntry] = [:]
    for batch in batches where batch.seq > seq {
      for case .entryUpdate(let id, _) in batch.patches { entries[id] = thread?.byId[id] }
    }
    return entries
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
    threadChanged(.entries([item.id]))
    return item.id
  }

  /// 撤回指定 ID 的乐观发送气泡（发送 RPC 失败或转入排队队列时调用）。
  @discardableResult
  private func rollbackOptimistic(_ optimisticId: String?) -> Bool {
    guard let optimisticId else { return false }
    if optimisticSends.rollback(id: optimisticId, from: &thread) {
      threadChanged(.whole)
      return true
    }
    return false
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

  // MARK: Sends without an answer

  /// What the session's own settings decide of how a message in it runs.
  private var runsWith: String {
    let values = (session?.config ?? []).map { option in
      JSONValue.array([.string(option.id), (pendingOptions[option.id] ?? option.value)?.json ?? .null])
    }
    let decides: [JSONValue] = [
      "queue", .string(session?.agentId ?? agentId ?? ""),
      .string(baseProvider.map { "\($0.providerId)/\($0.model)" } ?? ""), .array(values),
    ]
    return PendingSend.fingerprint(decides)
  }

  /// The agent picked in the composer, as a message sent now takes it.
  private var stagedSwitch: SessionDraft.Held.Switch? {
    guard let agent = switchingTo else { return nil }
    let provider: SessionProviderArg? =
      if let switchProvider {
        if case .official = switchProvider, host.isOfficialDisabled(for: agent) {
          host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
        } else {
          switchProvider
        }
      } else if agent != session?.agentId {
        host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
      } else {
        nil
      }
    return .init(agentId: agent, options: switchOptions, summarize: switchSummarize, provider: provider)
  }

  /// The same for a message that switches agents.
  private static func runsWith(_ target: SessionDraft.Held.Switch) -> String {
    let decides: [JSONValue] = [
      "switch", .string(target.agentId), .object(target.options.mapValues(\.json)), .bool(target.summarize),
      target.provider.map { .array([$0.json]) } ?? .null,
    ]
    return PendingSend.fingerprint(decides)
  }

  /// The box as it is now, by the fingerprint a send of it has.
  private var draftMessage: String {
    PendingSend.message(
      text: draft, attachments: attachments.items.map { $0.record?.id ?? $0.id.uuidString },
      surfaces: attachments.surfaces.map(\.token), comments: comments)
  }

  /// Asks the computer whether the draft's send without an answer arrived, from the start when it
  /// is asked already, as once the computer is back.
  private func checkPendingSend() {
    sendCheck?.cancel()
    sendCheck = nil
    guard let pending = pendingSend, pending.unsure else { return }
    let client = host.client
    sendCheck = Task { [weak self] in
      let arrived = await pending.confirm(
        with: client, isCurrent: { self?.pendingSend?.requestId == pending.requestId })
      guard arrived, !Task.isCancelled else { return }
      self?.sendArrived(pending)
    }
  }

  /// The draft's message had arrived: the draft goes if it still is what was sent, and stays as it
  /// is otherwise.
  private func sendArrived(_ pending: PendingSend) {
    let untouched = draftMessage == pending.message
    pendingSend = nil
    if actionFailure?.unsure == true { actionFailure = nil }
    if let pendingSwitch, pendingSwitch == switchingTo { cancelSwitch() }
    pendingSwitch = nil
    if untouched {
      attachments.sent()
      comments = []
      draft = ""
    }
    keepDraft(immediate: true)
  }

  /// Keeps a message on disk from before the box empties until the computer answers its send.
  private func keepSending(_ taken: Taken) {
    let (items, surfaces) = taken.attachments.saved
    inFlight.removeAll { $0.pending?.requestId == taken.send.requestId }
    inFlight.append(
      SessionDraft.Held(
        text: taken.draft, comments: taken.comments.map { .init(passage: $0.passage, note: $0.note) },
        items: items, surfaces: surfaces, pending: taken.send, switchTo: taken.switchTo))
  }

  /// The computer answered the send, so its message needs keeping no longer.
  private func sendAnswered(_ send: PendingSend) {
    guard inFlight.contains(where: { $0.pending?.requestId == send.requestId }) else { return }
    inFlight.removeAll { $0.pending?.requestId == send.requestId }
    keepDraft(immediate: true)
  }

  /// Asks the computer about the messages the app closed on: one that arrived goes, and one that did
  /// not goes back into the box. Nothing is sent again by itself.
  private func checkUnconfirmed() {
    arrivalCheck?.cancel()
    arrivalCheck = nil
    guard !unconfirmed.isEmpty else { return }
    let asked = unconfirmed
    let client = host.client
    arrivalCheck = Task { [weak self] in
      var fates: [(SessionDraft.Held, PendingSend.Fate)] = []
      for message in asked {
        guard let fate = await message.pending?.fate(with: client) else { break }
        fates.append((message, fate))
      }
      guard !Task.isCancelled else { return }
      // The latest first, since each goes ahead of what the box holds.
      for (message, fate) in fates.reversed() {
        switch fate {
        case .arrived: self?.dropUnconfirmed(message)
        case .missing: self?.putBackUnconfirmed(message, missing: true)
        case .unknown: self?.putBackUnconfirmed(message, missing: false)
        }
      }
    }
  }

  private func dropUnconfirmed(_ message: SessionDraft.Held) {
    unconfirmed.removeAll { $0.pending?.requestId == message.pending?.requestId }
    keepDraft(immediate: true)
  }

  /// Puts a message the app closed on back into the box with its send, so one that arrives after
  /// all is not run twice when sent again unchanged.
  func putBackUnconfirmed(_ message: SessionDraft.Held, missing: Bool = false) {
    guard let send = message.pending,
      unconfirmed.contains(where: { $0.pending?.requestId == send.requestId })
    else { return }
    unconfirmed.removeAll { $0.pending?.requestId == send.requestId }
    var taken = Taken(
      draft: message.text,
      attachments: DraftAttachments.Taken(saved: message.items, surfaces: message.surfaces),
      comments: message.comments.map { PassageComment(passage: $0.passage, note: $0.note) }, send: send)
    taken.switchTo = message.switchTo
    putBack(taken, because: HostRequestError(code: "host_restarted", message: ""))
    if missing {
      actionFailure = ActionFailure(
        words: String(localized: "\(host.displayName) never got this message, so it's back in the box."),
        notSent: true)
    }
    Task { await attachments.confirmRestored() }
  }

  /// 当前是否已有队列消息“立即发送”请求在途。
  var isSendingQueuedNow: Bool { queueSend.isSending }

  /// Whether a queued prompt edit (`sessions.unqueue`) is currently in flight.
  var isEditingQueued: Bool { queueEdit.isEditing }

  /// 输入框是否包含草稿内容（非空白文本、附件或批注评论，包含尚未上传完成的附件）。
  var hasDraftContent: Bool {
    let hasText = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    return hasText || !attachments.isEmpty || !comments.isEmpty
  }

  /// Whether the draft can go: text or attachments, every attachment added, to a live thread,
  /// and neither Edit from here, Put back, nor queued-message Edit is in flight.
  var canSend: Bool {
    !rewinding && !puttingBack && !queueEdit.isEditing && hasDraftContent
      && attachments.isReady && (cachedAt == nil || host.signal.isBusy)
  }

  /// What a message took out of the box, to put back as it was if the computer refuses it.
  private struct Taken {
    /// The box's text as typed.
    let draft: String
    let attachments: DraftAttachments.Taken
    let comments: [PassageComment]
    /// The agent picked to take over with it, and its values.
    var switchTo: SessionDraft.Held.Switch?
    /// Its send: the one that got no answer before when nothing changed since, else a new one.
    var send: PendingSend

    /// It is sent again, so it may be in the thread or the queue already.
    var again: Bool { send.unsure }

    /// Captures local composer metadata for lossless queued-message editing on this device.
    func queuedSnapshot(text: String) -> LocalQueuedPromptSnapshot {
      LocalQueuedPromptSnapshot(
        draft: text,
        comments: comments,
        attachmentMentions: attachments.mentionsByRecordId,
        pastedTexts: attachments.pastedByRecordId
      )
    }
  }

  /// Empties the box for a message, keeping unsent tray attachments when `attachmentDisposition`
  /// is `.preserveTrayAttachments`. With `keeps` the message stays on disk until its send is
  /// answered.
  private func take(
    attachmentDisposition: PermissionDenyAttachmentDisposition = .takeAll, options: String? = nil,
    keeps: Bool, switchTo: SessionDraft.Held.Switch? = nil
  ) -> Taken {
    // Emptying the box drops it.
    let before = pendingSend
    let taking = attachments.take(disposition: attachmentDisposition)
    let message = PendingSend.message(
      text: draft, attachments: taking.records, surfaces: taking.saved.surfaces.map(\.token), comments: comments)
    var taken = Taken(
      draft: draft, attachments: taking, comments: comments,
      send: .next(after: before, scope: id, message: message, options: options ?? runsWith)
    )
    taken.switchTo = switchTo
    // Before the box empties, whose save would otherwise remove the file.
    if keeps { keepSending(taken) }
    pendingSend = nil
    draft = ""
    comments = []
    // Emptying the box may not have saved anything: a message of attachments or comments alone
    // leaves the text as it was.
    if keeps { keepDraft(immediate: true) }
    return taken
  }

  /// Puts back a message that did not go, ahead of anything written since, and says why.
  private func putBack(_ taken: Taken, because error: any Error) {
    inFlight.removeAll { $0.pending?.requestId == taken.send.requestId }
    attachments.putBack(taken.attachments)
    comments = taken.comments + comments
    if !taken.draft.isEmpty {
      draft = SessionDraft.text(taken.draft, aheadOf: draft)
    }
    if let picked = taken.switchTo, switchingTo == nil { restore(picked) }
    pendingSend = taken.send.failed(with: error)
    pendingSwitch = taken.switchTo?.agentId
    keepDraft(immediate: true)
    // One that never left the phone this time may still have arrived the time before.
    if PendingSend.mayHaveArrived(error) || (taken.again && (error as? HostRequestError)?.code == "offline") {
      actionFailure = .unsure(host.unsureWords)
    } else {
      fail(error, notSent: true)
    }
    checkPendingSend()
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
    guard !rewinding, !puttingBack, !queueEdit.isEditing else { return }
    guard let accepted = PromptSuggestion.acceptedText(text) else { return }
    draft = accepted
    send(runningMode: runningMode)
  }

  /// Runs what sends a message the box held; a failure puts the message back.
  private func send(
    _ taken: Taken,
    onFailure: (() -> Void)? = nil,
    _ action: @escaping () async throws -> Void
  ) {
    let hold = suggestionState.beginSend(current: session?.suggestion)
    Task {
      do {
        try await action()
        sendAnswered(taken.send)
        suggestionState.endSend(hold, failed: false)
      } catch {
        suggestionState.endSend(hold, failed: true)
        putBack(taken, because: error)
        onFailure?()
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
        draft = Rewind.prependMessage(SessionMentionDraft.draft(from: payload.text), to: draft)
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

  /// Restores turns set aside by Edit from here and restores the composer draft saved before it,
  /// preserving any text, comments, attachments, or mentions added while Put back was in flight.
  func putBackRewound() {
    guard !puttingBack, !rewinding else { return }
    guard host.state.isConnected else {
      fail(host.words(for: HostRequestError(code: "offline", message: "")))
      return
    }
    actionFailure = nil
    let snapshot = PutBackDraftSnapshot(
      text: draft,
      commentIds: Set(comments.map(\.id)),
      attachmentIds: Set(attachments.items.map(\.id)),
      surfaceTokens: Set(attachments.surfaces.map(\.token))
    )
    puttingBack = true
    Task {
      defer { puttingBack = false }
      do {
        let returned = try await host.client.putBack(id)
        let payload = Rewind.extractDraftPayload(from: returned)
        let nextDraft = Rewind.reconcilePutBackDraft(
          restored: SessionMentionDraft.draft(from: payload.text),
          draftAtStart: snapshot.text,
          currentDraft: draft
        )
        attachments.replaceRestored(
          attachments: payload.attachments,
          surfaces: payload.surfaces,
          preserving: snapshot
        )
        comments = Rewind.reconcilePutBackComments(
          current: comments,
          commentIdsAtStart: snapshot.commentIds,
          id: \.id
        )
        if draft != nextDraft {
          draft = nextDraft
        }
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
    let message = Self.commentedMessage(comments, host.namingSessions(in: text))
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
    if ComposerSendRoute.isSideQuestion(
      trimmedText: text,
      hasSideChat: session.sideChat != nil,
      sessionCommands: session.commands
    ) {
      let question = String(text.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
      guard !question.isEmpty else { return }
      // The attachments stay in the box, since a side question takes none.
      let asked = PendingSend.next(
        after: pendingSend, scope: id, message: PendingSend.message(text: draft), options: "side")
      let taken = Taken(draft: draft, attachments: .empty, comments: [], send: asked)
      keepSending(taken)
      pendingSend = nil
      draft = ""
      keepDraft(immediate: true)
      sideChatOpen = true
      send(taken) {
        try await self.host.client.sideAsk(self.id, question: question, requestId: asked.requestId)
      }
      return
    }

    let holds = !host.state.isConnected || !held.isEmpty
    let staged = stagedSwitch
    // One written behind a message that switches goes to the same agent.
    let target = staged ?? (holds ? held.last?.switchTo : nil)
    // A switch made now goes with its message; behind a running turn the pick stays the box's.
    let switches = !holds && staged != nil && !session.isActivelyRunning && !session.isWaitingBackground
    let taken = take(options: target.map(Self.runsWith), keeps: !holds, switchTo: switches ? staged : nil)
    let refs = taken.attachments.content
    let commented = taken.comments
    if holds {
      // Kept on the phone while the computer is reached again (or while earlier held messages are
      // still draining), and sent as typed once it is back.
      heldQueue.append(
        HeldMessage(text: text, taken: taken.attachments, comments: commented, send: taken.send, switchTo: target))
      // The pick is saved with the message now.
      if staged != nil { cancelSwitch() }
      keepDraft(immediate: true)
      if host.state.isConnected { sendHeld() }
      return
    }
    let message = Self.commentedMessage(commented, host.namingSessions(in: text))
    let content: [UserContent] = (message.isEmpty ? [] : [.text(message)]) + refs
    if switches, let target = staged {
      cancelSwitch()
      let requestId = taken.send.requestId
      send(taken) {
        try await self.host.client.switchAgent(
          self.id, agentId: target.agentId, content: content, options: target.options,
          summarize: target.summarize, provider: target.provider, requestId: requestId)
      }
      return
    }

    let marker = switchingTo == nil ? PassageComment.queuedMarker(commented, text: text) : nil
    let route = ComposerSendRoute.resolve(
      isActivelyRunning: session.isActivelyRunning,
      isWaitingBackground: session.isWaitingBackground,
      hasComments: !commented.isEmpty && switchingTo == nil,
      runningMode: runningMode ?? RunningSendMode.current(),
      supportsSteering: supportsSteering
    )

    let requestId = taken.send.requestId
    let again = taken.again
    switch route {
    case .queueAndSteer:
      queueAndSteer(taken, text: text, content: content, comments: marker)
    case .queue(optimistic: false):
      if again {
        send(taken) {
          let queuedId = try await self.host.client.queue(
            self.id, content: content, comments: marker, requestId: requestId)
          self.recordQueued(queuedId, text: text, taken: taken)
        }
        return
      }
      let pendingQueue = optimisticQueue.enqueue(content: content, comments: marker, in: thread)
      send(
        taken,
        onFailure: { [weak self] in self?.optimisticQueue.rollback(localId: pendingQueue.localId) }
      ) {
        let queuedId = try await self.host.client.queue(
          self.id, content: content, comments: marker, requestId: requestId)
        self.recordQueued(queuedId, text: text, taken: taken)
        self.optimisticQueue.confirm(
          localId: pendingQueue.localId,
          itemId: queuedId,
          currentHostQueue: self.session?.queue ?? []
        )
      }
    case .queue(optimistic: true):
      let afterEntryId = thread?.order.last { !PendingOptimisticSend.isOptimistic(id: $0) }
      let optimisticId = again ? nil : appendOptimistic(content: content)
      let hold = suggestionState.beginSend(current: session.suggestion)
      Task {
        do {
          let queuedId = try await self.host.client.queue(
            self.id, content: content, comments: marker, requestId: requestId)
          self.sendAnswered(taken.send)
          self.recordQueued(queuedId, text: text, taken: taken)
          self.suggestionState.endSend(hold, failed: false)
          if let queuedId, !again {
            let wasUnsettled = self.rollbackOptimistic(optimisticId)
            if wasUnsettled {
              self.optimisticQueue.insertConfirmed(
                hostId: queuedId,
                content: content,
                comments: marker,
                afterEntryId: afterEntryId,
                wasEmpty: afterEntryId == nil,
                currentHostQueue: self.session?.queue ?? [],
                currentThread: self.thread,
                ownDeviceId: self.ownDeviceId
              )
            }
          }
        } catch {
          self.suggestionState.endSend(hold, failed: true)
          self.rollbackOptimistic(optimisticId)
          self.putBack(taken, because: error)
        }
      }
    case .prompt:
      let optimisticId = again ? nil : appendOptimistic(content: content)
      let hold = suggestionState.beginSend(current: session.suggestion)
      Task {
        do {
          try await self.host.client.prompt(self.id, content: content, requestId: requestId)
          self.sendAnswered(taken.send)
          self.suggestionState.endSend(hold, failed: false)
        } catch {
          self.suggestionState.endSend(hold, failed: true)
          self.rollbackOptimistic(optimisticId)
          self.putBack(taken, because: error)
        }
      }
    }
  }

  private func recordQueued(_ itemId: String?, text: String, taken: Taken) {
    guard let itemId else { return }
    queueEdit.recordQueued(itemId: itemId, snapshot: taken.queuedSnapshot(text: text))
  }

  /// Queues the message and steers it into the running turn. If queueing fails, the draft is
  /// restored; once queued, a failed steer rolls back the optimistic bubble and leaves the
  /// message safely in the queue.
  private func queueAndSteer(
    _ taken: Taken, text: String, content: [UserContent], comments: QueuedComments? = nil
  ) {
    let afterEntryId = thread?.order.last { !PendingOptimisticSend.isOptimistic(id: $0) }
    let again = taken.again
    let optimisticId = again ? nil : appendOptimistic(content: content, steered: true)
    Task {
      do {
        let queuedId = try await self.host.client.queue(
          self.id, content: content, comments: comments, requestId: taken.send.requestId)
        self.sendAnswered(taken.send)
        guard let itemId = queuedId else { return }
        self.recordQueued(itemId, text: text, taken: taken)
        do {
          try await self.host.client.steer(self.id, itemId: itemId)
        } catch {
          // One sent again may have left the queue already.
          if again { return }
          let wasUnsettled = self.rollbackOptimistic(optimisticId)
          if wasUnsettled {
            self.optimisticQueue.insertConfirmed(
              hostId: itemId,
              content: content,
              comments: comments,
              afterEntryId: afterEntryId,
              wasEmpty: afterEntryId == nil,
              currentHostQueue: self.session?.queue ?? [],
              currentThread: self.thread,
              ownDeviceId: self.ownDeviceId
            )
          }
          self.fail(error)
        }
      } catch {
        self.rollbackOptimistic(optimisticId)
        self.putBack(taken, because: error)
      }
    }
  }

  func stop() { run { try await self.host.client.cancel(self.id) } }

  /// Whether Session info's Compact now can send `/compact` without touching composer state.
  var canCompactNow: Bool {
    guard let session else { return false }
    return CompactNow.check(
      isConnected: host.state.isConnected,
      isCached: cachedAt != nil,
      isActivelyRunning: session.isActivelyRunning,
      isWaitingBackground: session.isWaitingBackground,
      isRewinding: rewinding,
      isPuttingBack: puttingBack,
      isEditingQueue: queueEdit.isEditing,
      hasCompactCommand: session.commands.contains { $0.name == "compact" }
    ) == nil
  }

  /// Sends `/compact` directly without modifying the composer draft, attachments, comments, or
  /// staged agent switch. Returns an error message when blocked or rejected, or nil on success.
  @discardableResult
  func compactNow() async -> String? {
    let blocked = CompactNow.check(
      isConnected: host.state.isConnected,
      isCached: cachedAt != nil,
      isActivelyRunning: session?.isActivelyRunning == true,
      isWaitingBackground: session?.isWaitingBackground == true,
      isRewinding: rewinding,
      isPuttingBack: puttingBack,
      isEditingQueue: queueEdit.isEditing,
      hasCompactCommand: session?.commands.contains { $0.name == "compact" } == true
    )
    if let blocked {
      return switch blocked {
      case .offline:
        host.words(for: HostRequestError(code: "offline", message: ""))
          ?? String(localized: "This computer is offline.")
      case .running:
        String(localized: "Wait for the current turn to finish before compacting.")
      case .editingQueue:
        String(localized: "Finish editing before compacting.")
      case .unsupported:
        String(localized: "This agent doesn't support compacting.")
      }
    }
    do {
      try await CompactNow.send(sessionId: id, client: host.client)
      return nil
    } catch is CancellationError {
      return nil
    } catch {
      return host.words(for: error) ?? error.localizedDescription
    }
  }

  /// Sends the draft into the running turn where the agent can steer; otherwise the host stops the
  /// turn and sends it as the next one. Once queued, a failed steer leaves it in the queue.
  func sendIntoTurn() {
    guard let drafted = takeDraft() else { return }
    let afterEntryId = thread?.order.last { !PendingOptimisticSend.isOptimistic(id: $0) }
    let optimisticId = drafted.taken.again ? nil : appendOptimistic(content: drafted.content, steered: true)
    let snapshot = drafted.taken.queuedSnapshot(text: drafted.text)
    Task {
      do {
        try await self.steer(
          drafted.content,
          as: drafted.taken.send,
          comments: drafted.marker,
          optimisticId: optimisticId,
          afterEntryId: afterEntryId,
          snapshot: snapshot
        )
      } catch {
        self.rollbackOptimistic(optimisticId)
        self.putBack(drafted.taken, because: error)
      }
    }
  }

  /// Denies the request in the dock with the draft as what to do instead: the denial first, then
  /// the words, sent into the turn the denial lets go on. An option that takes a note carries the
  /// text directly while preserving any unsent tray attachments in the composer.
  func deny(_ tool: ToolEntry) {
    guard canSend, let permission = tool.permission else { return }
    guard
      let plan = PermissionDenyPlan.resolve(
        permission: permission,
        draftText: draft,
        comments: comments,
        hasAttachments: !attachments.isEmpty || !attachments.surfaces.isEmpty
      ),
      // An option that takes a note sends no id the computer could be asked about.
      let drafted = takeDraft(attachmentDisposition: plan.attachmentDisposition, keeps: plan.steersDraft)
    else { return }
    let afterEntryId = thread?.order.last { !PendingOptimisticSend.isOptimistic(id: $0) }
    let content = drafted.content
    let marker = drafted.marker
    let snapshot = drafted.taken.queuedSnapshot(text: drafted.text)
    let unusedMentionRecords = PermissionDenyPlan.unsentMentionRecordIdsToCleanUp(
      disposition: plan.attachmentDisposition,
      takenRecords: drafted.taken.attachments.attachmentRecords
    )
    send(drafted.taken) {
      try await plan.execute(sessionId: self.id, using: self.host.client) {
        try await self.steer(
          content, as: drafted.taken.send, comments: marker, afterEntryId: afterEntryId, snapshot: snapshot)
      }
      if !unusedMentionRecords.isEmpty {
        self.host.removeAttachments(unusedMentionRecords)
      }
    }
  }

  /// The draft, comments, and selected attachments as content, emptying the taken parts of the
  /// box; nil when it cannot go.
  private func takeDraft(
    attachmentDisposition: PermissionDenyAttachmentDisposition = .takeAll, keeps: Bool = true
  ) -> (taken: Taken, text: String, content: [UserContent], marker: QueuedComments?)? {
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard canSend else { return nil }
    let taken = take(attachmentDisposition: attachmentDisposition, keeps: keeps)
    let message = Self.commentedMessage(taken.comments, host.namingSessions(in: text))
    let content: [UserContent] = (message.isEmpty ? [] : [.text(message)]) + taken.attachments.content
    let marker = PassageComment.queuedMarker(taken.comments, text: text)
    return (taken, text, content, marker)
  }

  /// Queues the message and sends it now (steering where supported, else stopping and sending next).
  /// Once it is queued only a failed send-now can follow, which leaves it in the queue.
  private func steer(
    _ content: [UserContent],
    as send: PendingSend,
    comments: QueuedComments? = nil,
    optimisticId: String? = nil,
    afterEntryId: String? = nil,
    snapshot: LocalQueuedPromptSnapshot? = nil
  ) async throws {
    let queuedId = try await host.client.queue(
      id, content: content, comments: comments, requestId: send.requestId)
    sendAnswered(send)
    guard let itemId = queuedId else { return }
    if let snapshot { queueEdit.recordQueued(itemId: itemId, snapshot: snapshot) }
    do {
      try await host.client.sendNow(id, itemId: itemId)
    } catch {
      // One sent again may have left the queue already.
      if send.unsure { return }
      let wasUnsettled = optimisticId == nil ? true : rollbackOptimistic(optimisticId)
      if wasUnsettled {
        optimisticQueue.insertConfirmed(
          hostId: itemId,
          content: content,
          comments: comments,
          afterEntryId: afterEntryId,
          wasEmpty: afterEntryId == nil,
          currentHostQueue: session?.queue ?? [],
          currentThread: thread,
          ownDeviceId: ownDeviceId
        )
      }
      fail(error)
    }
  }

  /// Drops a message held while the computer was away, and the attachments it added there.
  /// Messages currently awaiting host confirmation are not dropped mid-flight.
  func removeHeld(_ message: HeldMessage) {
    guard heldQueue.remove(id: message.id) != nil else { return }
    // Withdrawn before its switch was made, with nothing else to make it: the pick is the box's again.
    if let target = message.switchTo, switchingTo == nil, !held.contains(where: { $0.switchTo == target }),
      step(for: target) != .queue
    {
      restore(target)
    }
    keepDraft(immediate: true)
    host.removeAttachments(message.taken.records)
    if host.state.isConnected, cachedAt == nil { sendHeld() }
  }

  private func restore(_ picked: SessionDraft.Held.Switch) {
    switchingTo = picked.agentId
    switchOptions = picked.options
    switchSummarize = picked.summarize
    switchProvider = picked.provider
  }

  /// What a held message that switches does next, waiting while the thread is not live.
  private func step(for target: SessionDraft.Held.Switch) -> SessionDraft.Held.Switch.Step {
    guard cachedAt == nil, let session else { return .wait }
    return target.step(
      agentId: session.agentId, provider: baseProvider, config: session.config,
      isBusy: session.isActivelyRunning || session.isWaitingBackground,
      awaitingSwitch: awaitingHeldSwitch)
  }

  /// Sends what was held while the computer was away, oldest first, through the usual path. Each
  /// message stays persisted until the host confirms receipt; one the computer refuses goes back
  /// into the box.
  func sendHeld() {
    checkPendingSend()
    checkUnconfirmed()
    heldQueue.startDrain(
      canSend: { [weak self] in
        guard let self else { return false }
        return self.host.state.isConnected && self.session != nil
      },
      send: { [weak self] message in
        guard let self else { throw CancellationError() }
        let afterEntryId = self.thread?.order.last { !PendingOptimisticSend.isOptimistic(id: $0) }
        let content: [UserContent] =
          (message.message.isEmpty ? [] : [.text(host.namingSessions(in: message.message))]) + message.taken.content
        // Through the queue, which sends at once when no turn runs and keeps their order.
        let queuedId: String?
        if let target = message.switchTo {
          switch try await self.host.client.sendHeld(
            self.id, content: content, comments: message.marker, requestId: message.send.requestId,
            to: target, step: self.step(for: target))
          {
          case .switched:
            if let session = self.session, !target.matches(agentId: session.agentId, provider: self.baseProvider) {
              self.awaitingHeldSwitch = target
            }
            return
          case .queued(let id): queuedId = id
          }
        } else {
          queuedId = try await self.host.client.queue(
            self.id, content: content, comments: message.marker, requestId: message.send.requestId)
        }
        if let queuedId {
          self.queueEdit.recordQueued(
            itemId: queuedId,
            snapshot: LocalQueuedPromptSnapshot(
              draft: message.text,
              comments: message.comments,
              attachmentMentions: message.taken.mentionsByRecordId,
              pastedTexts: message.taken.pastedByRecordId
            )
          )
          // The app may have closed while it was on its way, and it may have left the queue since.
          if message.restored || message.send.unsure { return }
          self.optimisticQueue.insertConfirmed(
            hostId: queuedId,
            content: content,
            comments: message.marker,
            afterEntryId: afterEntryId,
            wasEmpty: afterEntryId == nil,
            currentHostQueue: self.session?.queue ?? [],
            currentThread: self.thread,
            ownDeviceId: self.ownDeviceId
          )
        }
      },
      onPutBack: { [weak self] message, error in
        guard let self else { return }
        // Behind a refused switch nothing may reach the agent the session still has, so all of it
        // comes back, the latest first since each goes ahead of what the box holds.
        let behind =
          message.switchTo != nil && !PendingSend.mayHaveArrived(error) ? self.heldQueue.takeAll() : []
        for later in behind.reversed() {
          self.putBack(Self.taken(later), because: error)
        }
        var taken = Self.taken(message)
        taken.switchTo = message.switchTo
        self.putBack(taken, because: error)
      },
      persistAndFlush: { [weak self] in
        await self?.persistDraftNow()
      }
    )
  }

  /// A held message as it goes back into the box.
  private static func taken(_ message: HeldMessage) -> Taken {
    Taken(draft: message.text, attachments: message.taken, comments: message.comments, send: message.send)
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
    PassageComment.formatMessage(comments, text: text)
  }

  static func replyMessage(_ passage: String, _ answer: String) -> String {
    PassageComment.formatReply(passage, answer)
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
        targetTitle: host.switchTitle(selection, agentId: currentAgentId),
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
          targetTitle: host.switchTitle(selection, agentId: currentAgentId),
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
    guard !PendingQueuedPrompt.isOptimistic(id: itemId) else { return }
    guard !queueSend.isSending else { return }
    actionFailure = nil
    _ = queueSend.startSendNow(sessionId: id, itemId: itemId, using: host.client) { [weak self] error in
      guard let self else { return }
      if let hostError = error as? HostRequestError, hostError.code == "not_found" {
        if self.optimisticQueue.discardMissing(hostId: itemId) {
          self.queueEdit.forget(itemId)
        }
      }
      self.fail(error)
    }
  }

  func resumeQueue() { run { try await self.host.client.resumeQueue(self.id) } }

  /// Takes a queued message back into the composer to edit, restoring its text, structured passage
  /// comments, attachments, and surface references after removing it from the host queue.
  func edit(_ item: QueuedPrompt) {
    guard !item.isOptimisticPending else { return }
    guard !queueEdit.isEditing, !rewinding, !puttingBack else { return }
    guard queueSend.inFlightItemId != item.id else { return }
    guard host.state.isConnected else {
      fail(host.words(for: HostRequestError(code: "offline", message: "")))
      return
    }
    actionFailure = nil

    let existingAttachmentCount = attachments.items.count
    let existingAttachmentIds = Set(attachments.items.compactMap(\.record?.id))

    _ = queueEdit.startEdit(
      sessionId: id,
      item: item,
      existingAttachmentCount: existingAttachmentCount,
      existingAttachmentIds: existingAttachmentIds,
      using: host.client
    ) { [weak self] outcome in
      guard let self else { return }
      switch outcome {
      case .restored(let payload, let localSnapshot):
        self.optimisticQueue.markRemoved(hostId: item.id)
        let nextDraft = QueuedPromptEdit.mergeDraft(
          restored: SessionMentionDraft.draft(from: payload.text), into: self.draft)
        let mentions = QueuedPromptEdit.resolvedAttachmentMentions(
          for: payload.attachments,
          localSnapshot: localSnapshot,
          draftText: nextDraft
        )
        let pasted = localSnapshot?.pastedTexts ?? [:]
        // Update attachments and comments before assigning `draft` so SwiftUI's mention pruning
        // observes the merged text and preserves restored surface and file mentions.
        self.attachments.prependRestored(
          attachments: payload.attachments,
          surfaces: payload.surfaces,
          mentions: mentions,
          pasted: pasted
        )
        if !payload.comments.isEmpty {
          self.comments = QueuedPromptEdit.mergeComments(restored: payload.comments, into: self.comments)
        }
        if self.draft != nextDraft {
          self.draft = nextDraft
        }
        self.focusComposer = true
      case .blocked(let reason):
        switch reason {
        case .unsupportedRefs:
          self.fail(
            String(
              localized: "This queued message contains attachments that can't be edited back into the composer."))
        case .attachmentLimitExceeded(let limit, _, _):
          self.fail(
            String(
              localized: "Remove some attachments from the draft before editing this queued message (limit \(limit))."))
        }
      case .busy:
        break
      }
    } onError: { [weak self] error in
      guard let self else { return }
      if let hostError = error as? HostRequestError, hostError.code == "not_found" {
        if self.optimisticQueue.discardMissing(hostId: item.id) {
          self.queueEdit.forget(item.id)
        }
      }
      self.fail(error)
    }
  }

  func retry() { run { try await self.host.client.retry(self.id) } }

  /// Sends the latest turn's message again after an empty reply. Only the user's press does this,
  /// since a turn of long thinking costs much of a plan.
  func retryEmptyReply(_ endId: String) {
    guard retryingReplies.insert(endId).inserted else { return }
    retryFailures[endId] = nil
    let client = host.client
    let language = AccountModel.language
    Task { [self] in
      do {
        try await SendOnce.shared(
          from: "empty-reply", on: host.id, to: id, sent: endId, client: client,
          arrived: { [weak self] in self?.retryFailures[endId] = nil },
          send: { try await client.retryEmpty(self.id, entryId: endId, language: language, requestId: $0) })
        // Held: the button goes once the turn that starts reaches the thread.
      } catch {
        retryingReplies.remove(endId)
        if (error as? HostRequestError)?.code == "unknown_method" {
          retryFailures[endId] = String(
            localized: "Tutti on that computer is too old to send it again. Update it there.")
        } else if PendingSend.mayHaveArrived(error) {
          retryFailures[endId] = host.unsureSentWords
        } else {
          retryFailures[endId] = host.words(for: error)
        }
      }
    }
  }

  /// Picks up a turn the agent's exit cut short: "Continue" through the queue, as the desktop's
  /// Resume sends it, which starts the agent again.
  func resume() {
    let text = String(localized: "Continue", comment: "The message Resume sends")
    let client = host.client
    Task { [self] in
      do {
        _ = try await SendOnce.shared(
          from: "continue:\(entries.last?.id ?? "")", on: host.id, to: id, sent: text, client: client,
          arrived: { [weak self] in
            if self?.actionFailure?.unsure == true { self?.actionFailure = nil }
          },
          send: { try await client.queue(self.id, content: [.text(text)], requestId: $0) })
      } catch {
        if PendingSend.mayHaveArrived(error) {
          actionFailure = .unsure(host.unsureSentWords)
        } else {
          fail(error)
        }
      }
    }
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

  /// Answers an agent's card that installs or switches an extension.
  func answerExtensionChange(_ entryId: String, _ decision: ExtensionChangeEntry.Decision) async {
    if decision == .confirm, !(await AppLock.mayAllow()) { return }
    do {
      try await host.client.answerExtensionChange(id, entryId: entryId, decision: decision)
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

  func unqueue(_ itemId: String) {
    guard !PendingQueuedPrompt.isOptimistic(id: itemId) else { return }
    Task {
      do {
        try await self.host.client.unqueue(self.id, itemId: itemId)
        self.queueEdit.forget(itemId)
        self.optimisticQueue.markRemoved(hostId: itemId)
      } catch {
        if let hostError = error as? HostRequestError, hostError.code == "not_found" {
          if self.optimisticQueue.discardMissing(hostId: itemId) {
            self.queueEdit.forget(itemId)
          }
        }
        self.fail(error)
      }
    }
  }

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
  /// It was a message that got no answer, so it may have arrived.
  var unsure = false

  static func unsure(_ words: String) -> ActionFailure { ActionFailure(words: words, unsure: true) }
}

/// A message written while the computer was being reached again.
struct HeldMessage: Identifiable {
  let id = UUID()
  let text: String
  /// Its attachments, which go back into the box if the computer refuses it.
  let taken: DraftAttachments.Taken
  let comments: [PassageComment]
  /// Its send, kept with it on disk, so one the app closed on while it was on its way runs once.
  let send: PendingSend
  /// It was held when the app last ran.
  let restored: Bool
  /// The agent it was written for, when that was not the session's.
  let switchTo: SessionDraft.Held.Switch?

  init(
    text: String, taken: DraftAttachments.Taken, comments: [PassageComment], send: PendingSend,
    switchTo: SessionDraft.Held.Switch? = nil
  ) {
    self.switchTo = switchTo
    self.text = text
    self.taken = taken
    self.comments = comments
    self.send = send
    restored = false
  }

  /// As the session's saved draft kept it.
  init(saved: SessionDraft.Held, in sessionId: String, options: String) {
    text = saved.text
    taken = DraftAttachments.Taken(saved: saved.items, surfaces: saved.surfaces)
    let comments = saved.comments.map { PassageComment(passage: $0.passage, note: $0.note) }
    self.comments = comments
    send =
      saved.pending
      ?? PendingSend(
        scope: sessionId,
        message: PendingSend.message(
          text: saved.text, attachments: saved.items.map(\.attachment.id),
          surfaces: saved.surfaces.map(\.token), comments: comments),
        options: options)
    restored = true
    switchTo = saved.switchTo
  }

  /// What the session's saved draft keeps of it.
  var saved: SessionDraft.Held {
    let (items, surfaces) = taken.saved
    return SessionDraft.Held(
      text: text, comments: comments.map { .init(passage: $0.passage, note: $0.note) }, items: items,
      surfaces: surfaces, pending: send, switchTo: switchTo)
  }

  /// What goes, comments first, as `send` writes it.
  var message: String { SessionModel.commentedMessage(comments, text) }

  var marker: QueuedComments? {
    PassageComment.queuedMarker(comments, text: text)
  }
}
