import KettuKit
import SwiftUI
import UIKit

/// A Bot on the computer it lives on; its route opens the Bot's main chat.
struct BotRef: Hashable, Codable {
  var hostId: String
  var botId: String
}

/// Tells the column beside a Bot's chat which chat is in front, again when another takes its place.
private struct ShowsBotChat: ViewModifier {
  let chat: ShownBotChat

  @Environment(\.tabletWorkbench) private var tabletWorkbench
  @State private var inFront = false

  func body(content: Content) -> some View {
    content
      .onAppear {
        inFront = true
        tabletWorkbench?.show(chat)
      }
      .onChange(of: chat) { _, chat in
        if inFront { tabletWorkbench?.show(chat) }
      }
      .onDisappear { inFront = false }
  }
}

/// A Bot's chat. It opens on the main chat, and its other chats open in the same place from the
/// button at the bar's end. The Bot's picture, name and state sit over the thread and open About.
/// A chat without a message yet has the same header over a greeting and a few things to ask for.
struct BotChatView: View {
  private struct PendingBotModel: Equatable {
    var agentId: String
    var model: String?
    var effort: String?
    var mode: String? = nil
  }

  let host: HostModel
  let botId: String
  var chatId: String = "main"
  var draftQuote: String? = nil

  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns
  @Environment(\.tabletWorkbench) private var tabletWorkbench
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @AppStorage(TextSizeChoice.replyKey) private var replyTextSize = TextSizeChoice.followsInterface
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false

  @State private var currentChatId: String
  /// Tracks a chat ID that has already been observed with a live session so only remotely deleted
  /// populated chats passively fall back to `defaultChat`, never a newly started empty chat.
  @State private var seenPopulatedChatId: String?
  @State private var asks = PendingAsks()
  @State private var selectedWaitingId: String?
  @State private var messageInstead = false
  @State private var firstDraft = ""
  /// Share IDs whose text has already been placed into `firstDraft`.
  @State private var firstAppliedShares: Set<UUID> = []
  /// The chat `firstDraft` and `firstAttachments` were written for, which they are kept under.
  @State private var firstDraftTarget: BotFirstMessageTarget?
  @State private var firstAttachments: DraftAttachments?
  /// The send of `firstDraft` that got no answer, kept with it as long as it holds something.
  @State private var firstPending: PendingSend?
  /// The names of the attachments each chat's first message took, while it is on its way.
  @State private var outNames: [BotFirstMessageTarget: [String]] = [:]
  /// The same for a starter card, which leaves the draft alone.
  @State private var starterPending: PendingSend?
  @State private var firstChoosingPhotos = false
  @State private var firstTakingPhoto = false
  @State private var firstChoosingFiles = false
  @State private var firstSendState: BotFirstMessageState
  @State private var firstFocused = false
  /// The empty chat is the page in front of the user.
  @State private var emptyOnScreen = false
  @State private var firstCaret = 0
  @State private var firstMoveCaret: Int?
  @State private var firstSlashHighlighted = 0
  @State private var firstSlashPopover = SlashPopoverState()
  @State private var firstCompletedSlash: CompletedSlash?
  @State private var firstPreparedFor: String?
  @State private var choosingFirstModel = false
  @State private var firstKeyboard = KeyboardInsetObserver()
  @State private var pendingModel: PendingBotModel?
  @State private var showPausedCalls = false
  @State private var showAllChats = false
  /// An external Bot's account's conversations, for the menu of its chats.
  @State private var conversations: [ExternalConversation] = []
  @State private var showArchived = false
  @State private var header = BotHeaderState()
  /// The room an empty chat has between its header and the composer.
  @State private var emptyHeight: CGFloat = 0
  @State private var showQuickDispatch = false
  @State private var didApplyQuote = false
  @State private var renameTarget: BotChat?
  @State private var deleteTarget: BotChat?

  init(host: HostModel, botId: String, chatId: String = "main", draftQuote: String? = nil) {
    self.host = host
    self.botId = botId
    self.chatId = chatId
    self.draftQuote = draftQuote
    _currentChatId = State(initialValue: chatId)
    let initialBot = host.bot(botId)
    let initialSeenPopulated = initialBot?.chat(id: chatId)?.sessionId?.isEmpty == false ? chatId : nil
    _seenPopulatedChatId = State(initialValue: initialSeenPopulated)
    let initialTarget = BotFirstMessageTarget(hostId: host.id, botId: botId, chatId: chatId)
    let initialChatId =
      initialBot.map {
        BotChatResolution.resolve(
          bot: $0,
          hostId: host.id,
          requestedChatId: chatId,
          allowDefaultFallback: initialSeenPopulated == chatId,
          firstSendState: BotFirstMessageState(target: initialTarget)
        ).effectiveChatId
      } ?? chatId
    _firstSendState = State(
      initialValue: BotFirstMessageState(
        target: BotFirstMessageTarget(hostId: host.id, botId: botId, chatId: initialChatId)
      )
    )
  }

  private var activeFirstAttachments: DraftAttachments? {
    firstAttachments?.host === host ? firstAttachments : nil
  }

  /// Long pastes above this threshold attach as a "Pasted text" file, matching ComposerArea.
  private static let pastedTextChars = 10_000

  private var bot: BotView? { host.bot(botId) }

  private var chatResolution: BotChatResolution? {
    guard let bot else { return nil }
    return BotChatResolution.resolve(
      bot: bot,
      hostId: host.id,
      requestedChatId: currentChatId,
      allowDefaultFallback: seenPopulatedChatId == currentChatId,
      firstSendState: firstSendState
    )
  }

  private var chat: BotChat? {
    chatResolution?.chat
  }

  private var isDefaultChat: Bool {
    chatResolution?.isDefaultChat ?? false
  }

  private var currentFirstMessageTarget: BotFirstMessageTarget {
    BotFirstMessageTarget(hostId: host.id, botId: botId, chatId: chatResolution?.effectiveChatId ?? currentChatId)
  }

  private var sendingFirst: Bool {
    firstSendState.isSending(for: currentFirstMessageTarget)
  }

  private var sendError: String? {
    firstSendState.sendError(for: currentFirstMessageTarget)
      ?? (firstPending?.unsure == true
        ? host.unsureWords : starterPending?.unsure == true ? host.unsureSentWords : nil)
  }

  private var resolvedSessionId: String? {
    chatResolution?.sessionId
  }

  /// What the menu offers for the chat on screen.
  private var currentChatChoices: BotChatChoices {
    guard let bot, let chat else { return BotChatChoices() }
    return bot.choices(for: chat, sessionId: resolvedSessionId)
  }

  private var canDismissCurrentChat: Bool { currentChatChoices.archive }

  private func displayTitle(for chat: BotChat, bot: BotView) -> String {
    BotDisplay.chatTitle(chat, bot: bot, on: host)
  }

  /// 收集当前 Bot 下全部已升级等待用户审批的工作项（审批必须经由 Home Host 上的 Bot 对话转发）。
  private var waitingWorkItems: [WaitingBotWork] {
    guard let bot else { return [] }
    var seen: Set<String> = []
    var out: [WaitingBotWork] = []

    let botRequests = host.requests(forBot: bot.id).filter { $0.archivedAt == nil }
    for req in botRequests where req.status == .waitingUser {
      let targetHost = req.targetHostId.flatMap { app.host($0) } ?? (req.targetHostId == nil ? host : nil)
      let target = BotWorkApprovalTarget.resolve(bot: bot, request: req)
      let key = target.entryId ?? req.sessionId ?? "req/\(req.id)"
      guard seen.insert(key).inserted else { continue }
      let summary = req.sessionId.flatMap { targetHost?.summary($0) }
      let chatSummary = target.chatSessionId.flatMap { host.summary($0) }
      out.append(
        WaitingBotWork(
          id: key,
          botId: bot.id,
          botName: bot.name,
          request: req,
          homeHost: host,
          approvalSessionId: target.chatSessionId,
          approvalEntryId: target.entryId,
          approvalChatId: target.chatId,
          targetHost: targetHost,
          sessionId: req.sessionId,
          summary: summary,
          title: req.title.isEmpty ? (summary?.shownTitle ?? bot.name) : req.title,
          projectName: req.projectName.isEmpty
            ? (summary.map { targetHost?.projectName($0.projectPath) ?? "" } ?? "")
            : req.projectName,
          hostName: req.targetHostName.isEmpty ? (targetHost?.displayName ?? host.displayName) : req.targetHostName,
          sourceKind: req.source.kind,
          sourceLabel: req.source.badgeLabel,
          updatedAt: max(req.updatedAt, max(summary?.updatedAt ?? 0, chatSummary?.updatedAt ?? 0))
        )
      )
    }

    return out.sorted { $0.updatedAt > $1.updatedAt }
  }

  /// 需由底部 `BotWorkApprovalDock` 跨对话承接的待审批项：
  /// 若某项正上报在当前已打开的 Bot 对话中，则交由 `SessionScreen` 原生 `RequestDock` 处理，避免双 Dock 冲突与回闪。
  /// Only the main chat gives its composer up for them: another chat was opened to write in, and the
  /// dot on the chats button says that something waits.
  private var dockWaitingWorkItems: [WaitingBotWork] {
    guard isDefaultChat else { return [] }
    return waitingWorkItems.filter { item in
      guard let currentSid = resolvedSessionId, let approvalSid = item.approvalSessionId else { return true }
      return currentSid != approvalSid
    }
  }

  private var askSources: [AskSource] {
    dockWaitingWorkItems.compactMap { item in
      guard let approvalSessionId = item.approvalSessionId else { return nil }
      let chatUpdated = item.homeHost.summary(approvalSessionId)?.updatedAt ?? 0
      return AskSource(
        host: item.homeHost,
        sessionId: approvalSessionId,
        changedAt: max(item.updatedAt, chatUpdated)
      )
    }
  }

  private var shouldShowApprovalDock: Bool {
    !dockWaitingWorkItems.isEmpty && !messageInstead
  }

  var body: some View {
    Group {
      if let bot {
        let headerCtx = makeHeaderContext(bot: bot)
        Group {
          if let sessionId = resolvedSessionId {
            SessionScreen(
              model: host.session(sessionId),
              botHeader: headerCtx,
              botApprovalDock: shouldShowApprovalDock ? AnyView(approvalDock) : nil
            )
            .id("\(host.id)/\(sessionId)")
            .onAppear { applyQuoteIfNeeded(sessionId: sessionId) }
            .onScrollGeometryChange(for: Bool.self) { scroll in
              // A thread that fits stays at its top, however far a finger pulls it.
              let topInset = scroll.contentInsets.top
              let bottomInset = scroll.contentInsets.bottom
              let contentHeight = scroll.contentSize.height
              let containerHeight = scroll.containerSize.height
              let offsetY = scroll.contentOffset.y
              guard topInset.isFinite, bottomInset.isFinite, contentHeight.isFinite, containerHeight.isFinite,
                offsetY.isFinite
              else {
                return false
              }
              let insets = topInset + bottomInset
              let room = contentHeight + insets - containerHeight
              return min(offsetY + topInset, room) < 24
            } action: { _, atTop in
              header.setAtTop(atTop)
            }
          } else {
            emptyChatView(bot)
          }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
          VStack(spacing: 0) {
            BotChatHeader(bot: bot, host: host, line: headline(bot), state: header, open: headerCtx.onOpenAbout)
              .zIndex(1)
            if bot.isExternal {
              ExternalStateBar(host: host, bot: bot).underBotHeader()
            } else if bot.paused, host.state.isConnected {
              pausedBar(bot).underBotHeader()
            }
          }
        }
        .environment(\.botHeader, header)
        .onChange(of: resolvedSessionId) { header.startOver() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
          header.setTyping(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
          header.setTyping(false)
        }
      } else {
        ContentUnavailableView(
          "Bot not found",
          image: .bot,
          description: Text("This Bot was removed or its computer is not available.")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.app)
      }
    }
    .task(id: conversationsKey) { await readConversations() }
    .drawer(isPresented: $showPausedCalls) {
      if let bot { BotPausedCallsDrawer(bot: bot) }
    }
    .overlay(alignment: .topTrailing) {
      // Under the chats button, where these hang as cards beside a split layout.
      Color.clear.frame(width: 44, height: 1)
        .padding(.trailing, 12)
        .drawer(isPresented: $showAllChats) {
          BotAllChatsDrawer(
            host: host, botId: botId, current: shownChatId, conversations: conversations,
            openConversation: openConversation
          ) { switchToChat($0) }
        }
        .drawer(isPresented: $showArchived) {
          BotArchivedChatsDrawer(host: host, botId: botId) { switchToChat($0) }
        }
    }
    .drawer(isPresented: $showQuickDispatch) {
      if let bot { BotJobDrawer(host: host, bot: bot) }
    }
    .botChatDialogs(
      renaming: $renameTarget, deleting: $deleteTarget, bot: bot, host: host, sessionId: resolvedSessionId,
      archived: { switchToChat($0.defaultChat?.id ?? "main") },
      deleted: { chat, updated in
        if firstDraftTarget == BotFirstMessageTarget(hostId: host.id, botId: updated.id, chatId: chat.id) {
          firstDraftTarget = nil
        }
        switchToChat(updated.defaultChat?.id ?? "main")
      }
    )
    .task(id: asks.key(askSources)) {
      await asks.refresh(askSources)
    }
    .onAppear {
      if firstDraftTarget == nil {
        restoreFirstDraft(for: currentFirstMessageTarget)
      } else {
        applyEmptyBotShares()
      }
      if let draftQuote, !didApplyQuote, resolvedSessionId == nil {
        firstDraft = firstDraft.isEmpty ? draftQuote : "\(draftQuote)\n\n\(firstDraft)"
        let endOffset = (draftQuote as NSString).length
        firstCaret = endOffset
        firstMoveCaret = endOffset
        didApplyQuote = true
        firstFocused = true
      }
    }
    .onChange(of: app.sharedInboxRevision) { _, _ in
      applyEmptyBotShares()
    }
    .onChange(of: host.id, initial: true) { oldId, newId in
      if oldId != newId {
        switchToChat(chatId)
      }
    }
    .onChange(of: resolvedSessionId, initial: true) { _, sid in
      if let sid, !sid.isEmpty {
        if bot?.chat(id: currentChatId)?.sessionId?.isEmpty == false {
          seenPopulatedChatId = currentChatId
        }
      }
    }
    .trackBotVisibility(host: host, botId: botId, chatSessionId: resolvedSessionId)
    .modifier(
      ShowsBotChat(chat: ShownBotChat(hostId: host.id, botId: botId, sessionId: resolvedSessionId))
    )
    .onChange(of: dockWaitingWorkItems.map(\.id)) { old, new in
      if new.contains(where: { !old.contains($0) }) || new.isEmpty {
        messageInstead = false
      }
    }
    .onChange(of: host.state.isConnected) { _, isConnected in
      if !isConnected { choosingFirstModel = false }
    }
    .onChange(of: shouldShowApprovalDock) { _, shown in
      if shown { choosingFirstModel = false }
    }
    .onChange(of: botId) {
      switchToChat(chatId)
    }
    .onChange(of: app.botChatGone) { _, gone in
      guard let gone, gone.chat.hostId == host.id, gone.chat.botId == botId,
        gone.chat.chatId == chat?.id || gone.chat.chatId == currentChatId
      else { return }
      if firstDraftTarget == gone.chat, bot?.chat(id: gone.chat.chatId) == nil { firstDraftTarget = nil }
      switchToChat(gone.next)
    }
    .onChange(of: app.botChatAsked) { _, asked in
      guard let asked, asked.chat.hostId == host.id, asked.chat.botId == botId,
        asked.chat.chatId != currentChatId, asked.chat.chatId != chatResolution?.effectiveChatId
      else { return }
      switchToChat(asked.chat.chatId)
    }
    .onChange(of: chatId) { _, next in
      if currentChatId != next {
        switchToChat(next)
      }
    }
    .onChange(of: currentFirstMessageTarget) { _, next in
      firstSendState.syncTarget(to: next)
      moveFirstDraft(to: next)
    }
    .modifier(FirstDraftKeeper(text: firstDraft, attachments: activeFirstAttachments, keep: keepFirstDraft))
    .task(id: FirstSendCheck(pending: firstPending, connected: host.state.isConnected)) {
      await checkFirstSend()
    }
    .task(id: FirstSendCheck(pending: starterPending, connected: host.state.isConnected)) {
      guard let pending = starterPending, pending.unsure else { return }
      let arrived = await pending.confirm(
        with: host.client, isCurrent: { starterPending?.requestId == pending.requestId })
      if arrived { starterPending = nil }
    }
    .attachmentPickers(
      activeFirstAttachments, photos: $firstChoosingPhotos, camera: $firstTakingPhoto, files: $firstChoosingFiles
    )
    .onChange(of: firstChoosingPhotos) { wasOpen, open in
      if wasOpen && !open { firstKeyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: firstTakingPhoto) { wasOpen, open in
      if wasOpen && !open { firstKeyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: firstChoosingFiles) { wasOpen, open in
      if wasOpen && !open { firstKeyboard.scheduleReconcileAfterModalDismiss() }
    }
  }

  private func keepFirstDraft() {
    guard let target = firstDraftTarget else { return }
    if firstDraft.isEmpty, firstAttachments?.isEmpty ?? true {
      firstPending = nil
      firstAppliedShares = []
    }
    app.draftStore.save(
      SessionDraft(
        text: firstDraft,
        items: firstAttachments?.saved.items ?? [],
        pending: firstPending,
        appliedShares: firstAppliedShares.isEmpty ? nil : Array(firstAppliedShares)
      ),
      for: target.draftKey, on: target.hostId)
  }

  /// What is written for an empty chat now, by the fingerprint a send of it has.
  private var firstMessage: String {
    PendingSend.message(
      text: firstDraft,
      attachments: (firstAttachments?.items ?? []).map { $0.record?.id ?? $0.id.uuidString },
      surfaces: (firstAttachments?.surfaces ?? []).map(\.token))
  }

  /// Asks the computer whether a first message without an answer arrived. The draft then goes if it
  /// still is what was sent, and stays as it is otherwise.
  private func checkFirstSend() async {
    guard let pending = firstPending, pending.unsure else { return }
    let arrived = await pending.confirm(
      with: host.client, isCurrent: { firstPending?.requestId == pending.requestId })
    guard arrived else { return }
    let untouched = firstMessage == pending.message
    firstPending = nil
    if untouched {
      firstDraft = ""
      firstCaret = 0
      firstMoveCaret = nil
      firstAttachments?.sent()
    }
    keepFirstDraft()
  }

  /// Puts what was written for an empty chat and not sent back in its box.
  private func restoreFirstDraft(for target: BotFirstMessageTarget) {
    let saved = app.draftStore.draft(target.draftKey, on: target.hostId)
    let attachments = DraftAttachments(host: host, kept: true)
    if let saved { attachments.restore(saved) }
    attachments.namesOut = outNames[target] ?? []
    firstDraftTarget = target
    firstDraft = saved?.text ?? ""
    firstAppliedShares = Set(saved?.appliedShares ?? [])
    firstAttachments = attachments
    firstPending = saved?.pending
    starterPending = nil
    firstCaret = (firstDraft as NSString).length
    firstMoveCaret = saved == nil ? nil : firstCaret
    Self.bindPersistNow(to: attachments, target: target, draftStore: app.draftStore)
    applyEmptyBotShares(using: attachments, target: target)
  }

  /// Binds `persistNow` without capturing `self` or strongly retaining `attachments`, preventing
  /// a retain cycle through `@State` or `DraftAttachments` when the chat view leaves or switches.
  private static func bindPersistNow(
    to attachments: DraftAttachments, target: BotFirstMessageTarget, draftStore: DraftStore
  ) {
    attachments.persistNow = { [weak attachments] in
      guard let attachments else { return }
      var existing = draftStore.draft(target.draftKey, on: target.hostId) ?? SessionDraft(text: "")
      existing.items = attachments.saved.items
      await draftStore.saveAndFlush(existing, for: target.draftKey, on: target.hostId)
    }
  }

  /// Places pending shares targeting this Bot into its empty main chat draft and attachments,
  /// keeping files on disk until uploaded and persisted (or sent in the first message).
  private func applyEmptyBotShares(
    using attachments: DraftAttachments? = nil,
    target: BotFirstMessageTarget? = nil
  ) {
    guard resolvedSessionId == nil, let store = PendingShareStore.appGroup else { return }
    let activeTarget = target ?? firstDraftTarget ?? currentFirstMessageTarget
    let defaultChatId = bot?.defaultChat?.id ?? "main"
    guard activeTarget.chatId == defaultChatId else { return }
    guard let attachments = attachments ?? activeFirstAttachments else { return }
    let entries = PendingSharePlanner.emptyBotEntries(store.pendingEntries(), hostId: host.id, botId: botId)
    guard !entries.isEmpty else { return }
    for entry in entries {
      let plan = PendingSharePlanner.plan(
        entry: entry,
        appliedShareIds: firstAppliedShares,
        uploadedShareKeys: attachments.uploadedShareKeys,
        attachedShareKeys: attachments.shareKeys,
        existingAttachmentCount: attachments.items.count
      )
      if plan.addText {
        firstAppliedShares.insert(entry.share.id)
        firstDraft = firstDraft.isEmpty ? entry.share.text : firstDraft + "\n\n" + entry.share.text
        firstCaret = (firstDraft as NSString).length
        firstMoveCaret = firstCaret
        keepFirstDraft()
        let shareId = entry.share.id
        Task {
          await app.draftStore.flushAndWait()
          store.markTextPlaced(shareId)
        }
      } else if plan.markTextAlreadyPlaced {
        store.markTextPlaced(entry.share.id)
      }
      if !plan.alreadyUploadedFiles.isEmpty {
        let shareId = entry.id
        let indices = plan.alreadyUploadedFiles
        Task {
          await app.draftStore.flushAndWait()
          for index in indices { store.markFileCompleted(shareId, index: index) }
        }
      }
      attachments.addShared((plan.filesToAttach + plan.overflowFiles).map { SharedFile(entry, $0) })
    }
  }

  /// The computer may only now have said which chat this is. What was written goes along, unless
  /// that chat has a draft of its own.
  private func moveFirstDraft(to target: BotFirstMessageTarget) {
    guard let current = firstDraftTarget, current != target else { return }
    guard current.hostId == target.hostId, current.botId == target.botId,
      app.draftStore.draft(target.draftKey, on: target.hostId) == nil
    else {
      restoreFirstDraft(for: target)
      return
    }
    app.draftStore.remove(current.draftKey, on: current.hostId)
    firstDraftTarget = target
    if let firstAttachments {
      Self.bindPersistNow(to: firstAttachments, target: target, draftStore: app.draftStore)
    }
    keepFirstDraft()
  }

  private func resolvedTarget(for nextChatId: String, allowDefaultFallback: Bool) -> BotFirstMessageTarget {
    let fallbackTarget = BotFirstMessageTarget(hostId: host.id, botId: botId, chatId: nextChatId)
    let resolvedChatId =
      bot.map {
        BotChatResolution.resolve(
          bot: $0,
          hostId: host.id,
          requestedChatId: nextChatId,
          allowDefaultFallback: allowDefaultFallback,
          firstSendState: BotFirstMessageState(target: fallbackTarget)
        ).effectiveChatId
      } ?? nextChatId
    return BotFirstMessageTarget(hostId: host.id, botId: botId, chatId: resolvedChatId)
  }

  private func switchToChat(_ nextChatId: String) {
    currentChatId = nextChatId
    let nextSeenPopulated = bot?.chat(id: nextChatId)?.sessionId?.isEmpty == false ? nextChatId : nil
    seenPopulatedChatId = nextSeenPopulated
    let target = resolvedTarget(for: nextChatId, allowDefaultFallback: nextSeenPopulated == nextChatId)
    firstSendState.switchTarget(to: target)
    restoreFirstDraft(for: target)
    firstFocused = false
    firstSlashHighlighted = 0
    firstSlashPopover = SlashPopoverState()
    firstCompletedSlash = nil
    pendingModel = nil
    firstKeyboard.reconcileNow()
  }

  private func startNewChat(_ bot: BotView) {
    let target = BotNewChatTarget(hostId: host.id, botId: bot.id)
    guard let token = firstSendState.beginNewChat(for: target) else { return }
    let requestHost = host
    Task {
      do {
        let result = try await requestHost.newBotChat(target.botId)
        guard firstSendState.completeNewChat(token) else { return }
        switchToChat(result.chatId)
      } catch {
        guard firstSendState.failNewChat(token) else { return }
        requestHost.actionError = requestHost.words(for: error)
      }
    }
  }

  private func headline(_ bot: BotView) -> BotStateLine {
    guard host.state.isConnected else {
      return BotDisplay.stateLine(for: bot, on: host, computers: app.hosts.count)
    }
    if isDefaultChat {
      let state = BotDisplay.stateLine(for: bot, on: host, computers: app.hosts.count)
      let summaryTitle = chat?.sessionId.flatMap { host.summary($0)?.title }
      guard !bot.isExternal, let renamed = chat?.resolvedTitle(summaryTitle: summaryTitle, isDefault: true) else {
        return state
      }
      let text = state.text.isEmpty ? renamed : "\(renamed) · \(state.text)"
      return BotStateLine(text: text, working: state.working, warm: state.warm)
    }
    return BotStateLine(text: chat.map { displayTitle(for: $0, bot: bot) } ?? String(localized: "New chat"))
  }

  /// The chats that are not this one and have something the user has not seen or must answer.
  private func hasNewElsewhere(_ bot: BotView) -> Bool {
    let shown = shownChatId
    return bot.allChats.contains { other in
      guard !other.archived, other.id != shown, let id = other.sessionId else { return false }
      let attention = host.summary(id)?.attention
      return attention == .unread || attention == .permission
    }
  }

  private func openSettings(_ bot: BotView, _ page: BotSettingsRoute.Tab) {
    app.open(.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id, tab: page)))
  }

  private func openAbout(_ bot: BotView) {
    // Beside the chat only where the list keeps its place too; else over the chat, beside the list.
    if let tabletWorkbench, tabletWorkbench.canDock, !tabletWorkbench.slides {
      tabletWorkbench.toggle()
    } else {
      app.open(.botAbout(BotRef(hostId: host.id, botId: bot.id), chatSessionId: resolvedSessionId))
    }
  }

  private func makeHeaderContext(bot: BotView) -> BotChatHeaderContext {
    BotChatHeaderContext(
      bot: bot,
      host: host,
      head: header,
      chatCeiling: bot.chatCeiling(for: chat),
      isOutsideGroup: chat?.isOutsideGroup == true,
      hasNewElsewhere: hasNewElsewhere(bot),
      chats: { chatItems(bot) },
      onOpenAbout: { openAbout(bot) },
      onQuickDispatch: { showQuickDispatch = true },
      onOpenProjects: { openSettings(bot, .projects) },
      onOpenEntries: { openSettings(bot, .channels) }
    )
  }

  // MARK: - Chats

  private func chatItems(_ bot: BotView) -> [PopItem] {
    BotChatsMenu.items(
      bot, on: host, current: shownChatId, conversations: conversations, pick: { switchToChat($0) },
      open: openConversation, new: { startNewChat(bot) }, all: { showAllChats = true },
      archived: { showArchived = true }, this: thisChatItems(bot))
  }

  /// When the account's conversations are read anew: once it can be reached, and with each chat
  /// opened or put away.
  private var conversationsKey: String? {
    guard let bot, bot.external?.provider.abilities.conversations == true, host.state.isConnected,
      bot.externalTrouble == nil
    else { return nil }
    return "\(bot.id)/\(bot.allChats.count { !$0.archived })"
  }

  private func readConversations() async {
    guard conversationsKey != nil, let list = try? await host.client.externalConversations(botId) else { return }
    conversations = list
  }

  private func openConversation(_ id: String) {
    Task {
      do {
        switchToChat(try await host.openExternalConversation(botId, id))
      } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  private var shownChatId: String { chatResolution?.effectiveChatId ?? currentChatId }

  /// What can be done with the chat on screen.
  private func thisChatItems(_ bot: BotView) -> [PopItem] {
    let choices = currentChatChoices
    guard let chat, choices.rename || bot.isExternal else { return [] }
    let offline = !host.state.isConnected
    var items: [PopItem] = []
    if choices.rename {
      items.append(
        .row(String(localized: "Rename"), icon: .rename, disabled: offline) {
          renameTarget = chat
        })
    }
    if choices.makeMain {
      items.append(
        .row(String(localized: "Make it the main chat"), icon: .home, disabled: offline) {
          setCurrentChatAsDefault(chat, bot: bot)
        })
    }
    // No session yet means no first message, so there is no ID to copy.
    if let sessionId = resolvedSessionId {
      items.append(
        .row(String(localized: "Copy session ID"), icon: .copy) {
          app.copySessionID(host.summary(sessionId)?.copyableID ?? sessionId)
        })
    }
    if canDismissCurrentChat {
      items.append(
        .row(String(localized: "Archive"), icon: .archiveBox, disabled: offline) { archiveCurrentChat(chat, bot: bot) })
    }
    if choices.delete {
      items.append(
        .row(String(localized: "Delete…"), icon: .trash, danger: true, disabled: offline) { deleteTarget = chat })
    }
    return items
  }

  private func setCurrentChatAsDefault(_ target: BotChat, bot: BotView) {
    app.makeMainBotChat(target, of: bot, on: host)
  }

  private func archiveCurrentChat(_ target: BotChat, bot: BotView) {
    app.archiveBotChat(target, of: bot, on: host, sessionId: resolvedSessionId) {
      switchToChat($0.defaultChat?.id ?? "main")
    }
  }

  private func applyQuoteIfNeeded(sessionId: String) {
    guard let draftQuote, !draftQuote.isEmpty, !didApplyQuote else { return }
    didApplyQuote = true
    let model = host.session(sessionId)
    if model.draft.isEmpty {
      model.draft = draftQuote
    } else if !model.draft.contains(draftQuote) {
      model.draft = draftQuote + "\n" + model.draft
    }
    model.focusComposer = true
  }

  /// Under the header while the Bot is paused: what it turned away, and Resume.
  private func pausedBar(_ bot: BotView) -> some View {
    let calls = bot.pausedCalls?.count ?? 0
    return HStack(spacing: 12) {
      if calls > 0 {
        Button {
          showPausedCalls = true
        } label: {
          HStack(spacing: 2) {
            Text("\(calls) calls turned away")
            Image(icon: .chevronRight).font(Typography.icon(12))
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      } else {
        Text("Takes no new work")
      }
      Button {
        host.setBotPaused(bot.id, paused: false)
      } label: {
        Label("Resume", image: .play).labelStyle(.titleAndIcon)
      }
      .buttonStyle(.secondary(.small))
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.bottom, 10)
    .frame(maxWidth: .infinity)
    .background(Palette.app)
  }

  @ViewBuilder private var approvalDock: some View {
    BotWorkApprovalDock(
      items: dockWaitingWorkItems,
      selectedId: $selectedWaitingId,
      asks: asks,
      onOpenApprovalChat: { item in
        app.open(.botChat(BotChatRoute(hostId: item.homeHost.id, botId: item.botId, chatId: item.approvalChatId)))
      },
      onOpenSession: { targetHost, sessionId in
        app.open(SessionRef(hostId: targetHost.id, sessionId: sessionId), regular: splitCanDockColumns)
      },
      onReplyInstead: {
        withAnimation(.easeOut(duration: 0.2)) { messageInstead = true }
      }
    )
    .padding(.horizontal, 8)
    .padding(.bottom, 6)
  }

  // MARK: - 空白新对话 / 首次主对话空态

  private func emptyChatView(_ bot: BotView) -> some View {
    let headerCtx = makeHeaderContext(bot: bot)
    return ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if let provider = bot.external?.provider {
          Text(
            chat.map(bot.isExternalMain) == true
              ? "Talking to it here is talking to your account there."
              : "This starts a new conversation in your \(provider.name) account, which the \(provider.name) app shows too."
          )
          .font(Typography.scaled(14.5, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .lineSpacing(2)
          .padding(.horizontal, 40)
          .frame(maxWidth: .infinity)
          .padding(.top, 6)
        } else if isDefaultChat {
          let _ = dynamicTypeSize
          Text(
            "Hi, I’m \(bot.name). I split work into jobs, hand each to a session, and report back here. What should I take care of first?"
          )
          .font(Font(ReplyType.font(sizeChoice: replyTextSize)))
          .foregroundStyle(Palette.prose)
          .lineSpacing(5)
          .padding(.horizontal, 20)
          .padding(.top, 6)
        } else {
          Text("Shares \(bot.name)’s memory and access, from a clean page.")
            .font(Typography.scaled(14.5, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .lineSpacing(2)
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
        }
        Spacer(minLength: 24)
        if !bot.isExternal { starters(bot) }
      }
      .frame(maxWidth: 680)
      .frame(minHeight: emptyHeight, alignment: .top)
      .frame(maxWidth: .infinity)
    }
    .scrollBounceBehavior(.basedOnSize)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.height
    } action: { next in
      if GeometrySafety.valueChangedMeaningfully(from: emptyHeight, to: next) { emptyHeight = next }
    }
    // 底部使用自管键盘垫高底栏，采用滚动即收起键盘并在拖拽开始时兜底释放焦点。
    .scrollDismissesKeyboard(.immediately)
    .onScrollPhaseChange { oldPhase, phase in
      if oldPhase != .interacting && phase == .interacting {
        firstKeyboard.dismissKeyboard()
      }
      if phase == .idle { firstKeyboard.reconcileIfNeeded() }
    }
    .background { Palette.app.ignoresSafeArea() }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      KeyboardSafeBottomBar(observer: firstKeyboard) {
        Group {
          if shouldShowApprovalDock {
            approvalDock
              .transition(.move(edge: .bottom).combined(with: .opacity))
          } else {
            firstComposerStack(bot, header: headerCtx)
          }
        }
        .frame(maxWidth: .infinity)
        // The dock holds its own answers as it moves from one job to the next, and reads them out.
        .holdsAnswers(
          shouldShowApprovalDock ? "work" : nil,
          place: AnswersPlace(
            page: "\(host.id)/\(botId)/\(currentChatId)", onScreen: emptyOnScreen, live: host.state.isConnected,
            writing: firstFocused, keyboard: firstKeyboard),
          answeredHere: { _ in false }, says: { nil })
      }
      .frame(maxWidth: .infinity)
    }
    .onAppear { emptyOnScreen = true }
    .onDisappear { emptyOnScreen = false }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .background { KeyboardInsetAnchor(observer: firstKeyboard).ignoresSafeArea() }
    .navigationBarTitleDisplayMode(.inline)
    .toolbarVisibility(.hidden, for: .tabBar)
    .toolbar {
      ToolbarItem(placement: .principal) {
        BotNavTitleView(context: headerCtx)
      }
      BotNavTrailingActions(context: headerCtx)
    }
    .task(id: host.id) {
      await HostPlugins.of(host).follow()
    }
    .task(id: firstPreparedKey(for: bot)) {
      await followFirstPrepared(for: bot)
    }
  }

  /// Things to ask for, on cards over the composer, while the chat is empty.
  private func starters(_ bot: BotView) -> some View {
    VStack(spacing: 8) {
      if isDefaultChat {
        starter(.pr, String(localized: "Go through the open pull requests"), for: bot)
        starter(.flask, String(localized: "Find out why CI is red"), for: bot)
        if let project = BotDisplay.firstPlace(of: bot) {
          starter(.folder, String(localized: "Get to know \(project)"), for: bot)
        }
      } else {
        StarterCard(icon: .taskDaily, text: String(localized: "See what’s on its plate")) {
          app.open(.botPanel(BotPanelRoute(hostId: host.id, botId: bot.id, tab: .tasks)))
        }
        starter(.calendar, String(localized: "Summarize this week’s changes"), for: bot)
      }
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
  }

  private func starter(_ icon: ImageResource, _ text: String, for bot: BotView) -> some View {
    StarterCard(icon: icon, text: text) { sendFirstMessage(bot: bot, text: text, includeAttachments: false) }
      .disabled(sendingFirst || !host.state.isConnected)
  }

  private func firstPreparedKey(for bot: BotView) -> String {
    "\(host.id)\n\(firstAgentId(for: bot))\n"
  }

  private func firstPreparedSession(for bot: BotView) -> SessionSummary? {
    let key = firstPreparedKey(for: bot)
    let agent = firstAgentId(for: bot)
    guard firstPreparedFor == key, let held = host.prepared, held.agentId == agent else { return nil }
    return held
  }

  private func followFirstPrepared(for bot: BotView) async {
    let agent = firstAgentId(for: bot)
    guard !agent.isEmpty, !bot.isExternal else { return }
    let key = firstPreparedKey(for: bot)
    host.claimPrepared(key)
    defer { host.releasePrepared(key) }
    let updates = host.updates()
    if host.state.isConnected {
      await openFirstPrepared(agent: agent, key: key)
    }
    for await update in updates {
      if case .connected = update {
        await openFirstPrepared(agent: agent, key: key)
      }
    }
  }

  private func openFirstPrepared(agent: String, key: String) async {
    let opening = Task {
      try? await host.client.prepareSession(agentId: agent, projectPath: nil)
    }
    guard let summary = await opening.value else { return }
    guard let currentBot = bot, resolvedSessionId == nil,
      key == firstPreparedKey(for: currentBot), !Task.isCancelled
    else {
      if !host.preparedClaimedByOthers(key) { try? await host.client.discardSession(summary.id) }
      return
    }
    host.hold(prepared: summary, for: key)
    firstPreparedFor = key
  }

  private func firstAgentCommands(for bot: BotView) -> [SlashCommand] {
    let agent = firstAgentId(for: bot)
    if let preparedCommands = firstPreparedSession(for: bot)?.prepared?.commands, !preparedCommands.isEmpty {
      return preparedCommands
    }
    for existing in bot.allChats {
      guard let sid = existing.sessionId,
        let session = host.loadedThread(sid)?.session,
        session.agentId == agent,
        !session.commands.isEmpty
      else { continue }
      return session.commands
    }
    return []
  }

  private func firstCommands(for bot: BotView) -> [SlashCommand] {
    guard !bot.isExternal else { return [] }
    return SlashQuery.botEmptyCommands(
      agentCommands: firstAgentCommands(for: bot),
      kettuCommands: HostPlugins.of(host).commands
    )
  }

  private func firstActiveSlash(commands: [SlashCommand]) -> SlashQuery? {
    guard host.state.isConnected, firstFocused, !commands.isEmpty else { return nil }
    return SlashQuery.nextPopoverState(
      from: firstSlashPopover,
      text: firstDraft,
      caret: firstCaret,
      commands: commands,
      completed: firstCompletedSlash
    ).slash
  }

  private func syncFirstSlashPopover(text: String, caret: Int, commands: [SlashCommand]) {
    let raw = SlashQuery.at(text, caret: caret)
    if !SlashQuery.keepsCompleted(text, completed: firstCompletedSlash, raw: raw) {
      firstCompletedSlash = nil
    }
    firstSlashPopover =
      SlashQuery.nextPopoverState(
        from: firstSlashPopover,
        text: text,
        caret: caret,
        commands: commands,
        completed: firstCompletedSlash
      ).state
  }

  private func pickFirstSlashCommand(_ command: SlashCommand, replacing slash: SlashQuery?) {
    let insertedStart: Int
    let next: (text: String, caret: Int)
    if let slash {
      insertedStart = slash.start
      next = slash.replaced(in: firstDraft, with: command.name)
    } else {
      let inserted = SlashQuery.insertCommand(command.name, in: firstDraft, at: firstCaret)
      insertedStart = max(0, inserted.caret - (command.name as NSString).length - 2)
      next = inserted
    }
    firstCompletedSlash = CompletedSlash(start: insertedStart, name: command.name)
    firstSlashPopover = SlashPopoverState(text: next.text, caret: next.caret, activeStart: nil)
    firstSlashHighlighted = 0
    firstDraft = next.text
    firstCaret = next.caret
    firstMoveCaret = next.caret
    firstFocused = true
  }

  private func startFirstCommand() {
    let (text, at) = SlashQuery.insert(in: firstDraft, at: firstCaret)
    firstCompletedSlash = nil
    firstSlashHighlighted = 0
    firstSlashPopover = SlashPopoverState(
      text: text,
      caret: at,
      activeStart: SlashQuery.at(text, caret: at)?.start
    )
    firstDraft = text
    firstCaret = at
    firstMoveCaret = at
    firstFocused = true
  }

  private func firstComposerStack(_ bot: BotView, header: BotChatHeaderContext) -> some View {
    let commands = firstCommands(for: bot)
    let activeSlash = firstActiveSlash(commands: commands)
    let matches = activeSlash.map { SlashQuery.matching(commands, query: $0.query) } ?? []
    return VStack(spacing: 0) {
      if let activeSlash, !matches.isEmpty {
        SlashMenu(
          commands: matches,
          query: activeSlash.query,
          highlighted: min(firstSlashHighlighted, matches.count - 1),
          agentId: firstAgentId(for: bot)
        ) { command in
          pickFirstSlashCommand(command, replacing: activeSlash)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
      }
      if let words = sendError ?? bot.externalRefusal(activeFirstAttachments) { ComposerRefusal(words: words) }
      firstMessageComposer(
        bot,
        header: header,
        commands: commands,
        activeSlash: activeSlash,
        slashMatches: matches
      )
      .zIndex(1)
    }
    .keyboardAway(while: choosingFirstModel, focused: $firstFocused)
  }

  private func insertFirstPastedText(_ pasted: String) {
    let draft = firstDraft as NSString
    let at = min(max(0, firstCaret), draft.length)
    let next = draft.replacingCharacters(in: NSRange(location: at, length: 0), with: pasted)
    let nextCaret = at + (pasted as NSString).length
    firstDraft = next
    firstCaret = nextCaret
    firstMoveCaret = nextCaret
  }

  private func handleFirstComposerKey(_ key: UIKeyboardHIDUsage, for bot: BotView) -> Bool {
    let currentCommands = firstCommands(for: bot)
    let currentSlash = firstActiveSlash(commands: currentCommands)
    let currentMatches = currentSlash.map { SlashQuery.matching(currentCommands, query: $0.query) } ?? []
    guard !currentMatches.isEmpty else { return false }
    switch key {
    case .keyboardUpArrow:
      firstSlashHighlighted = max(0, min(firstSlashHighlighted, currentMatches.count - 1) - 1)
    case .keyboardDownArrow:
      firstSlashHighlighted = min(currentMatches.count - 1, firstSlashHighlighted + 1)
    case .keyboardReturnOrEnter, .keyboardTab:
      pickFirstSlashCommand(
        currentMatches[min(firstSlashHighlighted, currentMatches.count - 1)],
        replacing: currentSlash
      )
    default: return false
    }
    return true
  }

  private func firstMessageComposer(
    _ bot: BotView,
    header: BotChatHeaderContext,
    commands: [SlashCommand],
    activeSlash: SlashQuery?,
    slashMatches: [SlashCommand]
  ) -> some View {
    let connected = host.state.isConnected
    let trimmed = firstDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachments = activeFirstAttachments
    let hasAttachments = !(attachments?.isEmpty ?? true)
    let attachmentsReady = attachments?.isReady ?? true
    let lock = bot.externalLock
    let canSend =
      (!trimmed.isEmpty || hasAttachments) && attachmentsReady && !sendingFirst && connected && lock == nil
      && bot.externalRefusal(attachments) == nil
    let placeholderText: LocalizedStringResource =
      "Message \(bot.name)…"
    let agentId = firstAgentId(for: bot)
    let options = firstOptions(for: bot)
    let modeOption = options.first { $0.category == .mode }

    // No row under the box: the header already says where the Bot is and what it does.
    return ComposerTray(dimmed: !connected, folded: true) {
      VStack(alignment: .leading, spacing: 10) {
        if let attachments, AttachmentTray.shows(attachments) {
          AttachmentTray(
            attachments: attachments,
            pasteAsText: insertFirstPastedText
          )
          .padding(.horizontal, 8)
        }
        Group {
          if connected, lock == nil {
            PlainTextEditor(
              placeholder: placeholderText,
              text: $firstDraft,
              lines: 2...6,
              isFocused: $firstFocused,
              onKey: { handleFirstComposerKey($0, for: bot) },
              style: .callout,
              references: SlashQuery.committedTokens(in: firstDraft, commands: commands, active: activeSlash),
              tinted: slashMatches.isEmpty ? nil : activeSlash?.range,
              caret: $firstCaret,
              moveCaret: $firstMoveCaret,
              onPaste: { text in
                !bot.isExternal && (text as NSString).length > Self.pastedTextChars
                  && (activeFirstAttachments?.attachPastedText(text) ?? false)
              },
              returnToSend: returnToSend,
              canSubmit: canSend,
              onSubmit: { sendFirstMessage(bot: bot, text: trimmed) }
            )
            .onChange(of: firstDraft) { firstSlashHighlighted = 0 }
            .onChange(of: SlashTriggerInput(text: firstDraft, caret: firstCaret)) { _, input in
              syncFirstSlashPopover(text: input.text, caret: input.caret, commands: firstCommands(for: bot))
            }
          } else {
            Text(connected ? lock ?? "" : "\(host.displayName) is offline")
              .font(.callout)
              .foregroundStyle(Palette.faint)
              .lineLimit(2, reservesSpace: true)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(.horizontal, 8)

        HStack(spacing: 6) {
          if let provider = bot.external?.provider {
            ExternalComposerControls(
              bot: bot, provider: provider, attachments: attachments, open: connected && lock == nil,
              choosePhotos: { firstChoosingPhotos = true }, takePhoto: { firstTakingPhoto = true })
          } else {
            AttachMenu(
              attachments: attachments,
              commands: commands,
              addCommand: { pickFirstSlashCommand($0, replacing: activeSlash) },
              choosePhotos: { firstChoosingPhotos = true },
              takePhoto: { firstTakingPhoto = true },
              chooseFiles: { firstChoosingFiles = true },
              command: commands.isEmpty ? nil : { startFirstCommand() },
              quickDispatch: header.onQuickDispatch
            )
            .layoutPriority(3)
            .disabled(!connected)
            .opacity(connected ? 1 : 0.38)
          }

          if let modeOption, !bot.isExternal {
            ModeButton(mode: modeOption) { firstModeItems(for: bot, header: header) }
              .layoutPriority(1)
              .disabled(!connected)
              .opacity(connected ? 1 : 0.38)
          }

          Spacer(minLength: 0)

          if !bot.isExternal {
            let chip = ModelChipLabel(host: host, agentId: agentId, options: options, online: connected)
            Button {
              choosingFirstModel = true
            } label: {
              chip
            }
            .buttonStyle(ComposerChipStyle(open: choosingFirstModel, inset: 10))
            .drawer(isPresented: $choosingFirstModel) {
              AgentPanel(
                host: host, agentId: agentId, options: options,
                set: { setFirstModelOption($0, value: $1, for: bot) },
                choose: { picked, values, _ in
                  switchFirstAgent(picked, for: bot)
                  for (id, value) in values { setFirstModelOption(id, value: value, for: bot) }
                })
            }
            .layoutPriority(2)
            .disabled(!connected)
            .opacity(connected ? 1 : 0.38)
            .accessibilityLabel(chip.words)
          }

          Button {
            sendFirstMessage(bot: bot, text: trimmed)
          } label: {
            if sendingFirst {
              DotMatrix(phase: .chase, size: 16, tint: Palette.primaryInk)
                .frame(width: 34, height: 34)
            } else {
              SendFace(face: canSend ? .send : .idle)
            }
          }
          .buttonStyle(.plain)
          .disabled(!canSend)
          .opacity(connected && lock == nil ? 1 : 0.38)
          .accessibilityLabel("Send")
        }
      }
    } row: {
      EmptyView()
    }
    .typing(connected && lock == nil ? $firstFocused : nil)
  }

  private func firstModeItems(for bot: BotView, header: BotChatHeaderContext) -> [PopItem] {
    guard let mode = firstOptions(for: bot).first(where: { $0.category == .mode }) else { return [] }
    let ceiling = header.chatCeiling
    let agentId = firstAgentId(for: bot)
    let capped = header.isOutsideGroup && ceiling != .full
    return ModeMenu.items(
      mode,
      isDisabled: ceiling == .full
        ? nil : { !BotPermissionMode.isAllowed(agentId: agentId, mode: $0, ceiling: ceiling) },
      limits: capped
        ? (String(localized: "Settings › Triggers"), header.onOpenEntries)
        : (String(localized: "Settings › Access"), header.onOpenProjects)
    ) { setFirstModelOption(mode.id, value: .string($0), for: bot) }
  }

  private func activeBotModel(for bot: BotView) -> PendingBotModel {
    pendingModel ?? PendingBotModel(agentId: bot.agentId, model: bot.model, effort: bot.effort, mode: nil)
  }

  private func firstAgentId(for bot: BotView) -> String {
    activeBotModel(for: bot).agentId
  }

  private func firstOptions(for bot: BotView) -> [ConfigOption] {
    let active = activeBotModel(for: bot)
    guard let entry = host.agentOptions.first(where: { $0.agentId == active.agentId }) else { return [] }
    var picks: [String: ConfigValue] = [:]
    let modelOption = entry.config.first { $0.category == .model && !$0.isBoolean }
    if let model = active.model, !model.isEmpty, let modelOption {
      picks[modelOption.id] = .string(model)
    }
    let selectedModel =
      active.model.flatMap { $0.isEmpty ? nil : $0 }
      ?? modelOption?.stringValue
    let effortOption = entry.effortOption(for: selectedModel)
    if let effort = active.effort, !effort.isEmpty, let effortOption {
      picks[effortOption.id] = .string(effort)
      if let baseEffort = entry.config.first(where: { $0.category == .thoughtLevel && !$0.isBoolean }) {
        picks[baseEffort.id] = .string(effort)
      }
    }
    if let modeOption = entry.config.first(where: { $0.category == .mode && !$0.isBoolean }) {
      let choices = modeOption.choices ?? []
      let ceiling = bot.chatCeiling(for: chat)
      let pickedMode: String? = {
        if let m = active.mode, !m.isEmpty,
          choices.contains(where: { $0.value == m }),
          BotPermissionMode.isAllowed(agentId: active.agentId, mode: m, ceiling: ceiling)
        {
          return m
        }
        return BotPermissionMode.defaultMode(choices: choices, level: bot.effectiveChatLevel(for: chat))
      }()
      if let pickedMode {
        picks[modeOption.id] = .string(pickedMode)
      }
    }
    return entry.startConfig(picks: picks).filter { option in
      option.category == .mode
        || option.category == .model
        || (option.category == .thoughtLevel && !option.isBoolean)
    }
  }

  private func setFirstModelOption(_ optionId: String, value: ConfigValue, for bot: BotView) {
    guard case .string(let stringValue) = value else { return }
    let options = firstOptions(for: bot)
    guard let option = options.first(where: { $0.id == optionId }) else { return }
    let active = activeBotModel(for: bot)
    switch option.category {
    case .mode:
      let ceiling = bot.chatCeiling(for: chat)
      guard BotPermissionMode.isAllowed(agentId: active.agentId, mode: stringValue, ceiling: ceiling) else {
        return
      }
      pendingModel = PendingBotModel(
        agentId: active.agentId, model: active.model, effort: active.effort, mode: stringValue)
    case .model:
      guard active.model != stringValue else { return }
      let entry = host.agentOptions.first { $0.agentId == active.agentId }
      let nextEffortOption = entry?.effortOption(for: stringValue)
      let keepEffort: Bool
      if entry?.hasNoLevels(for: stringValue) == true {
        // 目标模型已知不支持思考等级，切模型时同步清空原 effort 配置。
        keepEffort = false
      } else if let effort = active.effort, !effort.isEmpty {
        keepEffort = nextEffortOption?.takes(.string(effort)) ?? true
      } else {
        keepEffort = true
      }
      let nextEffort = keepEffort ? active.effort : nil
      pendingModel = PendingBotModel(
        agentId: active.agentId, model: stringValue, effort: nextEffort, mode: active.mode)
    case .thoughtLevel:
      guard active.effort != stringValue else { return }
      pendingModel = PendingBotModel(
        agentId: active.agentId, model: active.model, effort: stringValue, mode: active.mode)
    default:
      break
    }
  }

  private func switchFirstAgent(_ picked: String, for bot: BotView) {
    let active = activeBotModel(for: bot)
    guard active.agentId != picked else { return }
    if host.agentOptions.first(where: { $0.agentId == picked }) == nil {
      Task { await host.refreshAgentOptions() }
    }
    pendingModel = PendingBotModel(agentId: picked, model: nil, effort: nil, mode: nil)
  }

  private func sendFirstMessage(bot: BotView, text: String, includeAttachments: Bool = true) {
    let target = BotFirstMessageTarget(hostId: host.id, botId: bot.id, chatId: chat?.id ?? currentChatId)
    guard !firstSendState.isSending(for: target) else { return }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachments = activeFirstAttachments
    let shouldTakeAttachments =
      includeAttachments && (attachments?.isReady ?? false) && !(attachments?.isEmpty ?? true)
    let taken = shouldTakeAttachments ? (attachments?.take() ?? .empty) : .empty
    let attachmentBlocks = taken.content
    guard !trimmed.isEmpty || !attachmentBlocks.isEmpty else { return }
    guard let token = firstSendState.beginSend(for: target) else {
      if shouldTakeAttachments {
        attachments?.putBack(taken)
      }
      return
    }

    let content: [UserContent]? =
      attachmentBlocks.isEmpty
      ? nil
      : (trimmed.isEmpty ? [] : [.text(trimmed)]) + attachmentBlocks
    let previousDraft = firstDraft
    let chosenStart = pendingModel.map {
      BotChatStart(agentId: $0.agentId, model: $0.model, effort: $0.effort, mode: $0.mode)
    }
    let made = PendingSend.next(
      after: includeAttachments ? firstPending : starterPending, scope: target.botId,
      message: PendingSend.message(
        text: trimmed, attachments: taken.records, surfaces: taken.saved.surfaces.map(\.token)),
      options: PendingSend.fingerprint(chosenStart))
    starterPending = nil
    if includeAttachments {
      outNames[target] = taken.attachmentRecords.map(\.name)
      attachments?.namesOut = outNames[target] ?? []
      firstPending = nil
      firstDraft = ""
      firstCaret = 0
      firstMoveCaret = nil
      firstSlashHighlighted = 0
      firstSlashPopover = SlashPopoverState()
      firstCompletedSlash = nil
    }
    // `bots.sendMain` keeps no ids of messages, so it is only for hosts that list no chats.
    let isMainRoute = isDefaultChat && target.chatId == "main" && bot.chats?.contains { $0.id == "main" } != true
    let requestHost = host
    Task {
      do {
        let result: BotSendMainResult
        if isMainRoute {
          result = try await requestHost.sendBotMain(
            botId: target.botId, text: trimmed, content: content, start: chosenStart)
        } else {
          result = try await requestHost.sendBotChat(
            botId: target.botId, chatId: target.chatId, text: trimmed, content: content, start: chosenStart,
            requestId: made.requestId)
        }
        firstSendState.completeSend(token, sessionId: result.sessionId)
        if includeAttachments {
          attachments?.finishShares(taken.uploadedShares)
          if firstDraftTarget == target { firstAppliedShares = [] }
          forgetNamesOut(of: target)
        }
      } catch {
        let pending = made.failed(with: error)
        let unsure = PendingSend.mayHaveArrived(error) || pending != nil && !requestHost.state.isConnected
        // While its send is kept, the page says so by itself, until the computer tells.
        let shown = firstSendState.failSend(token, message: unsure ? nil : requestHost.words(for: error))
        guard includeAttachments else {
          if shown { starterPending = pending }
          return
        }
        forgetNamesOut(of: target)
        // Kept first, since the chat or the page may have been left while the message was on its way.
        let key = target.draftKey
        var kept = app.draftStore.draft(key, on: target.hostId) ?? SessionDraft(text: "")
        kept.putBack(text: previousDraft, items: taken.saved.items, pending: pending)
        app.draftStore.save(kept, for: key, on: target.hostId, immediate: true)
        if firstDraftTarget == target {
          let merged = SessionDraft.text(previousDraft, aheadOf: firstDraft)
          // The caret stays where the user is writing.
          let caret = firstCaret + (merged as NSString).length - (firstDraft as NSString).length
          firstDraft = merged
          firstPending = kept.pending
          firstCaret = caret
          firstMoveCaret = caret
          activeFirstAttachments?.putBack(taken)
        }
      }
    }
  }

  private func forgetNamesOut(of target: BotFirstMessageTarget) {
    outNames[target] = nil
    if firstDraftTarget == target { activeFirstAttachments?.namesOut = [] }
  }
}

/// When the computer is asked about a first message without an answer: once there is one, and again
/// each time the computer is back.
private struct FirstSendCheck: Hashable {
  let pending: PendingSend?
  let connected: Bool
}

/// Keeps an empty chat's draft as it changes, and asks the computer whether it still holds the
/// attachments of one put back.
private struct FirstDraftKeeper: ViewModifier {
  let text: String
  let attachments: DraftAttachments?
  let keep: () -> Void

  func body(content: Content) -> some View {
    content
      .onChange(of: text) { keep() }
      .onChange(of: attachments?.saved.items) { keep() }
      .task(id: attachments.map(ObjectIdentifier.init)) { await attachments?.confirmRestored() }
  }
}

// MARK: - 共享 Bot 对话头部上下文与停靠栏组件

/// What a Bot's chat hands to the session screen and its composer.
struct BotChatHeaderContext {
  let bot: BotView
  let host: HostModel
  let head: BotHeaderState
  var chatCeiling: BotGrantLevel = .full
  var isOutsideGroup = false
  var hasNewElsewhere = false
  /// The chats button's menu.
  let chats: () -> [PopItem]
  let onOpenAbout: () -> Void
  let onQuickDispatch: () -> Void
  let onOpenProjects: () -> Void
  let onOpenEntries: () -> Void
}

/// One thing to ask a Bot for, on a card over the composer (`.sug span`).
private struct StarterCard: View {
  let icon: ImageResource
  let text: String
  let action: () -> Void

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    Button(action: action) {
      HStack(spacing: 11) {
        Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 20)
        Text(verbatim: text).font(Typography.scaled(15.5, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .frame(minHeight: 47)
      .background(Palette.app, in: shape)
      .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 0.5))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
  }
}

// MARK: - 拇指区液态玻璃审批停靠栏

/// 待审批的 `bot_work` 工作项模型（审批目标为 Home Host 的 Bot 对话，而非只读的 `workSessionId`）。
struct WaitingBotWork: Identifiable {
  let id: String
  var botId: String = ""
  var botName: String = ""
  let request: BotRequest?
  /// Bot 所属宿主机：读取 `sessions.requests` 与提交 `permissions.respond` 必须发往此主机。
  let homeHost: HostModel
  /// 承接 `bot_work_request` 的 Bot 对话会话 ID（绝非只读工作会话 ID）。
  let approvalSessionId: String?
  /// 上报卡片在 Bot 对话中的 `bot_work_request` 条目 ID（用于多并发上报精确匹配）。
  let approvalEntryId: String?
  /// 承接审批的 Bot 对话 ID（用于「查看并审批」跳转）。
  let approvalChatId: String
  /// 只读工作会话所在的目标主机（仅用于「打开会话」查看）。
  let targetHost: HostModel?
  /// 只读工作会话 ID（仅用于「打开会话」查看，严禁用于审批）。
  let sessionId: String?
  let summary: SessionSummary?
  let title: String
  let projectName: String
  let hostName: String
  let sourceKind: BotRequestSourceKind
  let sourceLabel: String?
  let updatedAt: Double
}

struct BotWorkApprovalDock: View {
  let items: [WaitingBotWork]
  @Binding var selectedId: String?
  let asks: PendingAsks
  /// 打开承接该上报请求的 Bot 对话页进行完整审批。
  let onOpenApprovalChat: (WaitingBotWork) -> Void
  /// 只读打开底层工作会话查看进度。
  let onOpenSession: (HostModel, String) -> Void
  let onReplyInstead: () -> Void
  /// The job the user last turned to, by its `answersId`.
  @State private var chosenId: String?

  /// A job with its request, once it is read: Approve then stands where Review did.
  private func answersId(_ item: WaitingBotWork) -> String {
    let ask = item.approvalSessionId.flatMap { asks.ask(item.homeHost, $0, entryId: item.approvalEntryId) }
    return "\(item.id)\t\(ask?.id ?? "")"
  }

  private var currentIndex: Int {
    guard let selectedId, let idx = items.firstIndex(where: { $0.id == selectedId }) else { return 0 }
    return idx
  }

  private var current: WaitingBotWork? {
    items.indices.contains(currentIndex) ? items[currentIndex] : items.first
  }

  var body: some View {
    if let item = current {
      let ask = item.approvalSessionId.flatMap {
        asks.ask(item.homeHost, $0, entryId: item.approvalEntryId)
      }
      let answerer = item.approvalSessionId.map {
        asks.answerer(item.homeHost, $0, entryId: item.approvalEntryId)
      }
      let failure = item.approvalSessionId.flatMap {
        asks.failure(item.homeHost, $0, entryId: item.approvalEntryId)
      }
      let answers = (ask != nil && answerer != nil) ? (ask?.answers(answerer!) ?? []) : []
      // Without room for all it would allow, the chat's own card is where it is allowed.
      let whole = ask?.isWholeInHeadline(folder: item.summary?.projectPath) == true
      let approve = whole ? answers.first { $0.role == .main } : nil
      let reject = answers.first { $0.role == .decline }
      let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 7) {
          WaitDot(size: 7, still: false).frame(width: 14, height: 14)
          Text(verbatim: headerLine(item))
            .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
            .foregroundStyle(Palette.att)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)

          if item.sourceKind.isExternal {
            BotSourceBadge(kind: item.sourceKind, label: item.sourceLabel, compact: true)
          }
          if items.count > 1 {
            DockPager(index: currentIndex, count: items.count) { delta in
              let next = (currentIndex + delta + items.count) % items.count
              selectedId = items[next].id
              chosenId = answersId(items[next])
            }
          }
        }
        .padding(.horizontal, 4)

        VStack(alignment: .leading, spacing: 4) {
          if let ask {
            ask.headline(computer: item.hostName, folder: item.summary?.projectPath, mono: 13)
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(whole ? nil : 2)
            if !item.title.isEmpty {
              Text(verbatim: item.title)
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
          } else {
            Text(verbatim: item.title)
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.ink)
              .lineLimit(2)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.codeBlock, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))

        if let failure {
          Banner(tone: .bad, icon: .alert) {
            Text(verbatim: failure).fixedSize(horizontal: false, vertical: true)
          }
          .transition(.opacity)
        }

        HStack(spacing: 8) {
          if let reject {
            Button("Deny", image: .close, action: reject.action)
              .buttonStyle(BotAnswerStyle(role: .decline, large: true))
          }
          if let approve {
            Button(action: approve.action) {
              Label {
                approve.title
              } icon: {
                Image(icon: approve.icon)
              }
            }
            .buttonStyle(BotAnswerStyle(role: .main, large: true))
          } else if !item.botId.isEmpty {
            Button("Review", image: .external) { onOpenApprovalChat(item) }
              .buttonStyle(.secondary(.regular, fill: true))
          }
        }
        .disabled(!item.homeHost.state.isConnected)

        if let targetHost = item.targetHost, let sessionId = item.sessionId {
          Button("Open session", image: .external) { onOpenSession(targetHost, sessionId) }
            .buttonStyle(.quiet(.regular, fill: true))
        }

        HStack(spacing: 8) {
          Text("Approvals stay inside Tutti")
            .font(Typography.scaled(11.5, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
          Spacer(minLength: 4)
          Button(action: onReplyInstead) {
            Text("Message Bot")
              .font(Typography.scaled(11.5, .semibold, relativeTo: .caption2))
              .foregroundStyle(Palette.primaryInk)
          }
          .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
        .overlay(alignment: .top) { Rectangle().fill(Palette.lineSubtle).frame(height: 0.5) }
      }
      .padding(.horizontal, 12)
      .padding(.top, 14)
      .padding(.bottom, 12)
      .kettuGlass(in: shape, fallback: .tray)
      .overlay(shape.strokeBorder(Palette.attRing, lineWidth: 1))
      .animation(.easeOut(duration: 0.2), value: failure)
      .holdsAnswers(
        answersId(item), chosen: chosenId,
        answeredHere: { asks.answeredHere(itemId: $0, now: [answersId(item)]) }
      ) {
        ask?.spoken(folder: item.summary?.projectPath) ?? item.title
      }
    }
  }

  private func headerLine(_ item: WaitingBotWork) -> String {
    var parts = [String(localized: "Needs approval")]
    if !item.hostName.isEmpty { parts.append(item.hostName) }
    if !item.projectName.isEmpty { parts.append(item.projectName) }
    return parts.joined(separator: " · ")
  }
}
