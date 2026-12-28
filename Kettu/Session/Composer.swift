import KettuKit
import SwiftUI
import UIKit

/// The bottom of a session, floating over the end of the thread: the slash menu or a tab on the
/// upper edge, then the composer, a card inset in a glass tray. The card holds the field over +
/// and the mode on the left and the model and send on the right; the tray names the computer, the
/// project, the tightest plan limit and the context. A passage being answered swaps the whole for
/// the small reply box. The mode and model buttons open their menus right at them.
struct ComposerArea: View {
  @Bindable var model: SessionModel
  let session: SessionView
  /// Bot coordinator context forwarded by `BotChatView` when presenting a Bot main session.
  var botContext: BotChatHeaderContext? = nil
  /// 真实底部停靠键盘观察器，用于控制托盘底行与排队栈的折叠态，避免无键盘时因焦点滞留误隐藏主机与项目信息。
  var keyboard: KeyboardInsetObserver? = nil
  /// Whether the enclosing `SessionScreen` is currently visible and should accept hardware keyboard shortcuts.
  var isActiveScreen: Bool = true
  /// Uses a tighter editor line cap on compact-height viewports (e.g. iPhone Duo folded cover or landscape inner display).
  var compactHeight: Bool = false
  @State private var focused = false
  @State private var highlighted = 0
  @State private var slashPopover = SlashPopoverState()
  @State private var completedSlash: CompletedSlash?
  @State private var choosingPhotos = false
  @State private var takingPhoto = false
  @State private var choosingFiles = false
  @State private var attachDialogOpen = false
  /// The drawer of agents and models.
  @State private var modelSheetOpen = false
  @State private var queueOpen = false
  /// Stable global top Y of `ComposerTray` so expanding/collapsing the queue above it never
  /// feeds back into its own height calculation.
  @State private var trayTop: CGFloat = 0
  @State private var caret = 0
  @State private var moveCaret: Int?
  @State private var files = MentionFiles()
  @State private var pluginMentions = PluginMentionSearch()
  @State private var history: InputHistory?
  /// The prompt cache once it has run out, which brings its notice while a message is being written.
  @State private var expiredCache: CacheExpiry?
  /// When the cache was last written that the expiry notice was closed for, so it stays closed until
  /// the next one expires, and the drop its own notice was closed for.
  @State private var closedExpiryNotice: Double?
  @State private var closedDropNotice: Double?
  /// The draft and caret `esc` closed the slash or mention list at, which stays closed until either moves.
  @State private var dismissedList: SlashTriggerInput?
  @AppStorage(RunningSendMode.storageKey) private var runningSendMode = RunningSendMode.queue
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  @AppStorage(ComposerPreferences.cacheExpiryNoticeKey) private var tellsExpiredCache = true
  @AppStorage(ComposerPreferences.cacheDropNoticeKey) private var tellsCacheDrop = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var running: Bool { session.isActivelyRunning }
  private var displayedQueue: [QueuedPrompt] { model.displayedQueue(for: session.queue) }
  private var steersByDefault: Bool {
    runningSendMode.effectiveMode(supportsSteering: model.supportsSteering) == .steer
  }
  private var connected: Bool { model.host.state.isConnected }
  private var reconnecting: Bool { model.host.state == .reconnecting || model.host.state == .connecting }
  private var offline: Bool { !connected && !reconnecting }
  /// 底部是否存在真实停靠软键盘；优先跟随键盘观察器，未传入时回退到输入焦点态。
  private var isKeyboardDocked: Bool {
    ComposerTrayPlaceLayout.shouldFoldTray(keyboardVisible: keyboard?.isVisible, focused: focused)
  }

  /// Whether this composer belongs to a Bot coordinator main session.
  private var isBotMainComposer: Bool {
    session.origin == .botMain
  }

  /// Live `BotView` for the Bot main session, preferring the forwarded context and falling back to host cache.
  private var currentBot: BotView? {
    if let botContext { return botContext.bot }
    guard let botId = session.bot?.botId else { return nil }
    return model.host.bot(botId)
  }

  /// The Bot, when the words go to its account at another service.
  private var externalBot: BotView? {
    currentBot.flatMap { $0.isExternal ? $0 : nil }
  }

  /// Why nothing can be written to that account now.
  private var externalLock: LocalizedStringResource? { externalBot?.externalLock }

  /// The draft can go now.
  private var canSend: Bool {
    guard model.canSend else { return false }
    guard let externalBot else { return true }
    return externalBot.externalLock == nil && externalBot.externalRefusal(model.attachments) == nil
  }

  /// The agent the next message goes to: the one picked to take over, or the session's own.
  private var agentId: String { model.switchingTo ?? session.agentId }
  private var agentName: String { model.host.agentName(agentId) }
  private var switchingOtherAgent: Bool {
    model.switchingTo != nil && model.switchingTo != session.agentId
  }
  /// Active custom provider shown in the composer model chip and model sheet.
  private var activeProvider: SessionProviderView? { model.effectiveProvider }
  private var hideOfficialModel: Bool {
    activeProvider == nil
      && model.host.isOfficialDisabled(for: agentId)
      && (switchingOtherAgent || !model.hasTurns)
  }

  /// The options the controls show: the picked agent's as they will start, or the session's.
  private var options: [ConfigOption] {
    guard let picked = model.switchingTo, picked != session.agentId else { return model.config }
    return model.host.startOptions(of: picked, picks: model.switchOptions, provider: activeProvider)
  }

  private func setOption(_ id: String, _ value: ConfigValue) {
    if let picked = model.switchingTo, picked != session.agentId {
      model.switchOptions[id] = value
    } else {
      model.setOption(id, value)
    }
  }

  /// The permission request a typed reply answers: it is denied with the words as what to do
  /// instead. An external Bot's service takes no words with an answer, so there they are a message.
  private var waiting: ToolEntry? {
    guard externalBot == nil else { return nil }
    if case .permission(let tool) = model.dockRequest { return tool }
    return nil
  }

  /// The draft's GitHub links, with the reference each names.
  private var draftReferences: [(link: String, reference: GitHubReference)] {
    ComposerChip.links(in: model.draft).compactMap { link in
      URL(string: link).flatMap(GitHubReference.init(link:)).map { (link, $0) }
    }
  }

  /// The titles of the pull requests and issues the draft links to, once the host has read them.
  private var chipTitles: [String: String] {
    var titles: [String: String] = [:]
    for (link, reference) in draftReferences {
      if let title = model.host.references.found[reference.url]?.title { titles[link] = title }
    }
    for token in SessionMentionDraft.tokens(in: model.draft) {
      titles[token] = model.host.summary(String(token.dropFirst("@session:".count)))?.shownTitle
    }
    return titles
  }

  /// The agent's commands with Kettu's, those of plugins and of the user's own folder.
  private var commands: [SlashCommand] {
    guard externalBot == nil else { return [] }
    return session.commands.merged(withKettu: HostPlugins.of(model.host).commands)
  }

  /// Active `/word` slash completion query at the caret while focused.
  private var activeSlash: SlashQuery? {
    guard focused, !commands.isEmpty, !isListDismissed else { return nil }
    return SlashQuery.nextPopoverState(
      from: slashPopover,
      text: model.draft,
      caret: caret,
      commands: commands,
      completed: completedSlash
    ).slash
  }

  /// Commands matching the active slash word at the caret, prefix matches first.
  private var slashMatches: [SlashCommand] {
    guard let slash = activeSlash else { return [] }
    return SlashQuery.matching(commands, query: slash.query)
  }

  /// Whether project files can be listed and attached via `@`.
  private var canMentionFiles: Bool {
    model.folder != nil && model.attachments.canMention
  }

  /// Whether the `@` mention picker can offer files, session browser tabs, terminals, devices, or plugins.
  private var canOpenMention: Bool {
    guard model.host.state.isConnected, externalBot == nil else { return false }
    return canMentionFiles || session.origin == .user
      || !model.host.browserTabs.tabs(for: model.id).isEmpty
      || !SessionResource.of(model, matching: "").isEmpty
      || !HostPlugins.of(model.host).mentionSources.isEmpty
  }

  /// The `@` word being typed, while files or session surfaces can be mentioned.
  private var mention: MentionQuery? {
    guard focused, canOpenMention, !isListDismissed else { return nil }
    return MentionQuery.at(model.draft, caret: caret)
  }

  private var isListDismissed: Bool { dismissedList == SlashTriggerInput(text: model.draft, caret: caret) }

  /// `esc` in the box puts away the list or the history first, so it does not stop the turn.
  private func dismissForEscape() -> Bool {
    if !slashMatches.isEmpty || mention != nil {
      dismissedList = SlashTriggerInput(text: model.draft, caret: caret)
    } else if history != nil {
      leaveHistory()
    } else {
      return false
    }
    return true
  }

  /// The folder whose files the active `@` mention lists, or nil when no `@` file mention is open.
  private var mentionFolder: String? {
    mention != nil && canMentionFiles ? model.folder : nil
  }

  /// The session id whose browser tabs should refresh when the `@` picker opens.
  private var mentionBrowserSession: String? {
    mention != nil ? model.id : nil
  }

  /// Unified prompt cache snapshot (hit rate, TTL expiry, and hit drop) for the tray and notices.
  private var cacheSnapshot: PromptCacheSnapshot {
    PromptCacheSnapshot.resolve(
      session: session,
      summary: model.summary,
      account: model.host.agents.first { $0.id == session.agentId }?.account
    )
  }

  /// A paste longer than this goes with the message as a "Pasted text" attachment, as on the desktop.
  private static let pastedTextChars = 10_000

  var body: some View {
    Group {
      if let quote = model.replyQuote {
        ReplyBox(model: model, quote: quote, agentName: model.host.agentName(session.agentId))
          .transition(.move(edge: .bottom).combined(with: .opacity))
      } else {
        stack
      }
    }
    .animation(.easeOut(duration: 0.22), value: model.replyQuote == nil)
    .attachmentPickers(model.attachments, photos: $choosingPhotos, camera: $takingPhoto, files: $choosingFiles)
    .onChange(of: model.choosingAgent) { _, asked in
      if asked { openModelMenu() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .kettuAddFiles)) { _ in
      guard isActiveScreen, connected, externalBot == nil, model.attachments.canAttach else { return }
      choosingFiles = true
    }
    .onReceive(NotificationCenter.default.publisher(for: .kettuOpenAttachMenu)) { _ in
      guard isActiveScreen, connected else { return }
      attachDialogOpen = true
    }
    .confirmationDialog("Attach", isPresented: $attachDialogOpen, titleVisibility: .hidden) {
      if model.attachments.canAttach, externalLock == nil, externalBot?.external?.provider.abilities.images != false {
        Button("Photos") { choosingPhotos = true }
        if CameraPicker.isAvailable {
          Button("Take photo") { takingPhoto = true }
        }
        if externalBot == nil { Button("Choose files") { choosingFiles = true } }
      }
      if let mentionAction {
        Button("Mention", action: mentionAction)
      }
      if let commandAction {
        Button("Commands", action: commandAction)
      }
      if let historyAction {
        Button("History", action: historyAction)
      }
      if session.sideChat != nil {
        Button("Side chat") { model.sideChatOpen = true }
      }
      Button("Cancel", role: .cancel) {}
    }
  }

  private var stack: some View {
    let slash = activeSlash
    let matches = slash.map { SlashQuery.matching(commands, query: $0.query) } ?? []
    let mention = matches.isEmpty ? self.mention : nil
    return VStack(spacing: 0) {
      if let slash, !matches.isEmpty {
        SlashMenu(
          commands: matches, query: slash.query, highlighted: min(highlighted, matches.count - 1),
          agentId: agentId, pick: { pick($0, replacing: slash) }
        )
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
      } else if let mention {
        let folder = canMentionFiles ? model.folder : nil
        let fileRows = folder.map { files.rows(mention.query, used: MentionFiles.used(in: model.entries, folder: $0)) }
        MentionList(
          model: model, query: mention.query,
          rows: fileRows ?? [],
          loading: folder != nil && files.paths == nil,
          browserTabs: model.host.browserTabs.matching(mention.query, for: model.id),
          resources: SessionResource.of(model, matching: mention.query),
          plugins: pluginMentions.groups
        ) {
          if let folder { pickMention($0, at: mention, in: folder) }
        } write: { word in
          let (text, at) = mention.replaced(in: model.draft, with: word)
          model.draft = text
          moveCaret = at
        } pickBrowserTab: { tab in
          let (text, at) = mention.replaced(in: model.draft, with: tab.mention)
          model.attachments.attachSurface(tab.ref, token: tab.mentionToken)
          model.draft = text
          moveCaret = at
        } pickResource: { resource in
          let (text, at) = mention.replaced(in: model.draft, with: String(resource.token.dropFirst()))
          model.attachments.attachSurface(resource.ref, token: resource.token)
          model.draft = text
          moveCaret = at
        } pickPlugin: { group, item in
          let ref = group.ref(item)
          let (text, at) = mention.replaced(in: model.draft, with: ref.word)
          model.attachments.attachSurface(.plugin(ref), token: "@" + ref.word)
          model.draft = text
          moveCaret = at
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
      } else if model.replyingInstead, model.dockRequest != nil {
        ComposerTab {
          WaitDot(size: 7)
          Text(
            "\(Text(verbatim: agentName).fontWeight(.medium).foregroundStyle(Palette.ink)) is waiting for your answer"
          )
          .foregroundStyle(.secondary)
          .lineLimit(1)
          Spacer(minLength: 4)
          Button("Answer") {
            withAnimation(.easeOut(duration: 0.22)) { model.returnToDock() }
          }
          .fontWeight(.medium)
          .foregroundStyle(Palette.control)
          .buttonStyle(.plain)
          .padding(.trailing, 6)
          .frame(minHeight: 36)
          .contentShape(Rectangle())
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
      } else if let computer = session.computer, computer.app != nil {
        ComputerTab(model: model, agentId: session.agentId, computer: computer)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      } else if let notice = model.providerSwitchNotice {
        ProviderSwitchTab(
          agentId: agentId,
          notice: notice,
          undo: model.undoProviderSwitch
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
      } else if let agent = model.switchingTo, agent != session.agentId {
        SwitchTab(
          agentId: agent, name: model.host.agentName(agent), summarize: $model.switchSummarize,
          undo: model.cancelSwitch
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
      } else if !running, let limit = RateLimitCard.resolve(model, session) {
        RateLimitCard(model: model, session: session, resolved: limit)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      } else if !displayedQueue.isEmpty {
        let canTuckUnderTray =
          model.held.isEmpty && model.unconfirmed.isEmpty
        ComposerQueue(
          model: model,
          queue: displayedQueue,
          paused: session.queuePaused,
          running: running,
          open: $queueOpen,
          composerTopY: trayTop,
          keyboardFocused: isKeyboardDocked,
          tuckedUnderTray: canTuckUnderTray
        )
        .zIndex(0)
      }
      if let refusal = externalBot?.externalRefusal(model.attachments) { ComposerRefusal(words: refusal) }
      if !model.held.isEmpty || !model.unconfirmed.isEmpty {
        HeldMessages(model: model).transition(.move(edge: .bottom).combined(with: .opacity))
      }
      // An external Bot has no project, and its computer is under its name.
      ComposerTray(dimmed: !connected && !reconnecting, folded: isKeyboardDocked || externalBot != nil) {
        if model.historyOpen {
          HistoryList(
            project: isBotMainComposer
              ? (currentBot?.name ?? model.host.displayName)
              : model.host.projectName(session.projectPath),
            messages: InputHistory.timed(model.entries), hasOlder: model.older != nil,
            loadOlder: { Task { _ = await model.loadOlder() } },
            pick: { text in
              model.draft = text
              moveCaret = (text as NSString).length
              focused = true
              model.historyOpen = false
            },
            close: { model.historyOpen = false }
          )
        } else {
          field
        }
      } row: {
        trayRow
      } state: {
        if let cacheNotice {
          cacheNoticeRow(cacheNotice).transition(.opacity)
        }
      }
      .typing(!model.historyOpen && (connected || reconnecting) && externalLock == nil ? $focused : nil)
      .onGeometryChange(for: CGFloat?.self) {
        let frame = $0.frame(in: .global)
        return GeometrySafety.isValidRect(frame) ? frame.minY : nil
      } action: { top in
        guard let top, GeometrySafety.valueChangedMeaningfully(from: trayTop, to: top) else { return }
        trayTop = top
      }
      .zIndex(1)
    }
    .onChange(of: session.id) {
      queueOpen = false
      slashPopover = SlashPopoverState()
      completedSlash = nil
    }
    .animation(.easeOut(duration: 0.22), value: model.switchingTo)
    .animation(.easeOut(duration: 0.22), value: model.historyOpen)
    .animation(.easeOut(duration: 0.22), value: session.computer)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: session.rewound)
    .task(id: mentionFolder) {
      guard let folder = mentionFolder else {
        files.forget()
        return
      }
      await files.follow(model.host.client, folder: folder, updates: model.host.updates())
    }
    .task(id: mentionBrowserSession) {
      guard let sessionId = mentionBrowserSession else { return }
      _ = await model.host.refreshBrowserTabs(for: sessionId)
    }
    .onChange(of: mention?.query) { previous, query in
      if let query {
        pluginMentions.search(query, host: model.host)
        if previous != nil, let folder = mentionFolder {
          files.queryChanged(model.host.client, folder: folder)
        }
      } else {
        pluginMentions.clear()
      }
    }
    .task { await HostPlugins.of(model.host).follow() }
    .onChange(of: model.focusComposer, initial: true) { _, asked in
      // Initial too: the composer may only now replace the dock that asked.
      guard asked else { return }
      model.focusComposer = false
      moveCaret = (model.draft as NSString).length
      focused = true
    }
    .onChange(of: model.draft) {
      for (_, reference) in draftReferences { model.host.references.read(reference) }
      if let history, model.draft != history.text { self.history = nil }
      if history == nil { model.attachments.keepMentions(in: model.draft) }
    }
    .onChange(of: SlashTriggerInput(text: model.draft, caret: caret)) { _, input in
      syncSlashPopover(text: input.text, caret: input.caret)
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: cacheNotice)
    .task(id: CacheWait(expiry: cacheSnapshot.expiry, offset: model.host.clock.offset)) { await followCacheExpiry() }
    .keyboardAway(while: modelSheetOpen, focused: $focused)
    .onChange(of: focused, initial: true) { model.composing = focused }
    .onDisappear {
      model.composing = false
      model.historyOpen = false
    }
  }

  // MARK: The card

  private var field: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let history {
        let messages = InputHistory.messages(model.entries)
        HistoryHeader(
          index: (messages.firstIndex { $0.id == history.entryId } ?? 0) + 1, count: messages.count,
          hasOlder: model.older != nil, older: { browse(older: true) }, newer: { browse(older: false) },
          close: leaveHistory)
      } else if let rewound = session.rewound {
        RewoundHeader(
          turns: rewound.turns,
          busy: model.puttingBack || model.rewinding || !connected,
          putBack: model.putBackRewound)
      }
      if !model.comments.isEmpty {
        CommentsCard(model: model).padding(.horizontal, 6)
      }
      if AttachmentTray.shows(model.attachments) {
        AttachmentTray(attachments: model.attachments, pasteAsText: insertAtCaret).padding(.horizontal, 8)
      }
      Group {
        if (connected || reconnecting) && externalLock == nil {
          // A hardware keyboard moves through the slash menu, picks with Return or Tab, and accepts
          // an empty-box next-message suggestion on Tab.
          let slash = activeSlash
          let matches = slash.map { SlashQuery.matching(commands, query: $0.query) } ?? []
          PlainTextEditor(
            placeholder: placeholder, text: $model.draft, lines: compactHeight ? 1...4 : 2...6, isFocused: $focused,
            onKey: { key in
              if key == .keyboardEscape { return dismissForEscape() }
              let currentSlash = activeSlash
              let currentMatches = currentSlash.map { SlashQuery.matching(commands, query: $0.query) } ?? []
              if !currentMatches.isEmpty {
                switch key {
                case .keyboardUpArrow: highlighted = max(0, min(highlighted, currentMatches.count - 1) - 1)
                case .keyboardDownArrow: highlighted = min(currentMatches.count - 1, highlighted + 1)
                case .keyboardReturnOrEnter, .keyboardTab:
                  pick(currentMatches[min(highlighted, currentMatches.count - 1)], replacing: currentSlash)
                default: return false
                }
                return true
              }
              if key == .keyboardTab, model.draft.isEmpty, activeSuggestion != nil {
                acceptSuggestion(focus: true)
                return true
              }
              return false
            },
            style: .callout,
            references: SlashQuery.committedTokens(in: model.draft, commands: commands, active: slash),
            chips: model.attachments.mentionTokens + SessionMentionDraft.tokens(in: model.draft),
            chipTitles: chipTitles,
            tinted: matches.isEmpty
              ? mention.map { NSRange(location: $0.start, length: 1 + ($0.query as NSString).length) }
              : slash?.range,
            caret: $caret, moveCaret: $moveCaret,
            onPaste: { text in
              externalBot == nil && (text as NSString).length > Self.pastedTextChars
                && model.attachments.attachPastedText(text)
            },
            returnToSend: returnToSend,
            canSubmit: canReturnSubmit,
            onSubmit: { submitFromReturn() },
            onCommandSubmit: { submitFromReturn(now: true) },
            suggestion: activeSuggestion,
            onAcceptSuggestion: { acceptSuggestion(focus: focused) },
            onEditSuggestion: { acceptSuggestion(focus: true) },
            onSendSuggestion: sendActiveSuggestion,
            onDismissSuggestion: {
              UIImpactFeedbackGenerator(style: .light).impactOccurred()
              model.dismissSuggestion()
            }
          )
          .onChange(of: model.draft) {
            highlighted = 0
            dismissedList = nil
          }
        } else {
          // Nothing can be typed while the computer is away; the line says when it can.
          Text(placeholder)
            .font(.callout)
            .foregroundStyle(Palette.faint)
            .lineLimit(2, reservesSpace: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .padding(.horizontal, 8)
      controlRow
    }
  }

  @ViewBuilder private var controlRow: some View {
    if let bot = externalBot, let provider = bot.external?.provider {
      let open = connected && externalLock == nil
      HStack(spacing: 6) {
        ExternalComposerControls(
          bot: bot, provider: provider, attachments: model.attachments, open: open,
          choosePhotos: { choosingPhotos = true }, takePhoto: { takingPhoto = true })
        Spacer(minLength: 0)
        actionControls
          .layoutPriority(3)
          .offline(externalLock != nil)
      }
    } else {
      agentControlRow
    }
  }

  private var agentControlRow: some View {
    let mode = options.first { $0.category == .mode }
    return HStack(spacing: 6) {
      AttachMenu(
        attachments: model.attachments, commands: commands,
        addCommand: { pick($0, replacing: activeSlash) }, choosePhotos: { choosingPhotos = true },
        takePhoto: { takingPhoto = true }, chooseFiles: { choosingFiles = true }, mention: mentionAction,
        history: historyAction, command: commandAction,
        sideChat: session.sideChat == nil ? nil : { model.sideChatOpen = true },
        quickDispatch: isBotMainComposer ? botContext?.onQuickDispatch : nil
      )
      .layoutPriority(3)
      .offline(!connected)
      if let mode {
        ModeButton(mode: mode) { modeItems }
          .layoutPriority(1)
          .offline(!connected)
      }
      Spacer(minLength: 0)
      let chip = ModelChipLabel(
        host: model.host, agentId: agentId, options: options, provider: activeProvider, online: connected,
        hideOfficialModel: hideOfficialModel)
      Button {
        openModelMenu()
      } label: {
        chip
      }
      .buttonStyle(ComposerChipStyle(open: modelSheetOpen, inset: 10))
      .drawer(isPresented: $modelSheetOpen) {
        AgentPanel(
          host: model.host, agentId: agentId, options: options, running: running, activeProvider: activeProvider,
          baseProvider: switchingOtherAgent ? activeProvider : model.baseProvider,
          hasTurns: switchingOtherAgent ? false : model.hasTurns, set: setOption,
          pickProvider: { model.selectProvider($0) },
          choose: { agent, values, selection in
            model.switchTo(agent, options: values)
            if let selection { model.selectProvider(selection) }
          },
          takeoverNote: Text("Takes over from your next message"), startsOnOthers: model.choosingAgent
        )
        .onDisappear { model.choosingAgent = false }
      }
      .layoutPriority(2)
      .offline(!connected)
      .accessibilityLabel(chip.words)
      // While the computer is reached again only Send works, and what it sends is held here.
      actionControls
        .layoutPriority(3)
    }
  }

  /// Whether pressing Return (or Cmd+Return) can submit the current draft.
  private var canReturnSubmit: Bool {
    guard connected || reconnecting else { return false }
    return canSend
  }

  /// Submits the current draft using the exact same delivery action as the Send button, or with
  /// `now` as its Send now does: into the running turn where the agent can steer, else queued.
  private func submitFromReturn(now: Bool = false) {
    guard connected || reconnecting else { return }
    if let waiting, canSend {
      model.deny(waiting)
      return
    }
    if canSend {
      if now { model.send(runningMode: .steer) } else { sendCurrentDraft() }
    }
  }

  private func sendCurrentDraft() {
    model.send(runningMode: runningSendMode)
  }

  /// Resolved state for the primary action button and separate Stop button.
  private var controlsState: ComposerControlsState {
    ComposerControlsState.resolve(
      ComposerControlsInput(
        status: session.status,
        waitingBackground: session.waitingBackground == true,
        queue: displayedQueue,
        queuePaused: session.queuePaused,
        hasDraftContent: model.hasDraftContent,
        canSendDraft: canSend,
        hasWaitingPermission: waiting != nil,
        isSwitchingAgent: model.switchingTo != nil,
        isConnected: connected,
        isLiveThread: model.cachedAt == nil,
        isSendingQueuedNow: model.isSendingQueuedNow,
        runningSendMode: runningSendMode,
        supportsSteering: model.supportsSteering
      )
    )
  }

  /// 输入框右侧操作区：主按钮固定位于最右端；运行中主按钮切换为发送（草稿或队首）时，在其左侧展示独立停止按钮。
  @ViewBuilder private var actionControls: some View {
    let state = controlsState
    let reachable = connected || reconnecting
    HStack(spacing: 8) {
      if state.showsSeparateStop {
        Button(action: model.stop) {
          SendFace(face: .stop, compactHitArea: true)
        }
        .buttonStyle(.plain)
        .disabled(!state.stopEnabled)
        .opacity(state.stopEnabled ? 1 : 0.38)
        .accessibilityLabel("Stop")
        .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
      }
      primarySendControl(state: state, compactHitArea: state.showsSeparateStop)
        .disabled(!reachable || !state.primaryEnabled)
        .opacity(primaryOpacity(state: state, reachable: reachable))
    }
    .animation(.easeOut(duration: 0.16), value: state.showsSeparateStop)
  }

  /// 计算主按钮的不透明度，避免离线或禁用空发送态重复叠加变淡效果。
  private func primaryOpacity(state: ComposerControlsState, reachable: Bool) -> Double {
    guard reachable else { return 0.38 }
    switch state.primary {
    case .stop:
      return state.primaryEnabled ? 1 : 0.38
    case .sendQueuedHead:
      return state.primaryEnabled ? 1 : 0.55
    case .sendDraft, .queueDraft, .steerDraft, .denyAndSend:
      return 1
    }
  }

  /// Trailing primary control: sends/queues/steers a draft or denies a permission request; while
  /// running with an empty draft and a sendable queued head, sends the head; otherwise stops.
  @ViewBuilder private func primarySendControl(state: ComposerControlsState, compactHitArea: Bool) -> some View {
    switch state.primary {
    case .denyAndSend:
      if let waiting {
        PopButton(
          items: { [.row(String(localized: "Queue it"), icon: .queue) { model.send(runningMode: .queue) }] },
          primary: { model.deny(waiting) }
        ) {
          SendFace(face: .send, compactHitArea: compactHitArea)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Deny and send")
        .accessibilityHint("Hold to queue instead")
      }
    case .queueDraft:
      PopButton(
        items: {
          [
            .row(String(localized: "Queue it"), icon: .queue, on: true) { model.send(runningMode: .queue) },
            .row(String(localized: "Send now"), icon: .bolt) { model.sendIntoTurn() },
          ]
        },
        primary: { model.send(runningMode: .queue) }
      ) {
        SendFace(face: .send, compactHitArea: compactHitArea)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Queue it")
      .accessibilityHint("Hold for Send now")
    case .steerDraft:
      PopButton(
        items: {
          [
            .row(String(localized: "Send now"), icon: .bolt, on: true) { model.send(runningMode: .steer) },
            .row(String(localized: "Queue it"), icon: .queue) { model.send(runningMode: .queue) },
          ]
        },
        primary: { model.send(runningMode: .steer) }
      ) {
        SendFace(face: .send, compactHitArea: compactHitArea)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Send now")
      .accessibilityHint("Hold to queue instead")
    case .sendQueuedHead(let itemId):
      Button {
        model.sendNow(itemId)
      } label: {
        SendFace(face: .send, compactHitArea: compactHitArea)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Send now")
    case .stop:
      Button(action: model.stop) {
        SendFace(face: .stop, compactHitArea: compactHitArea)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Stop")
    case .sendDraft(let enabled):
      Button {
        sendCurrentDraft()
      } label: {
        SendFace(face: enabled ? .send : .idle, compactHitArea: compactHitArea)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Send")
    }
  }

  // MARK: The tray

  @ViewBuilder private var trayRow: some View {
    if WorktreeStateCard.waits(model.summary?.worktree) {
      Image(icon: .clock)
      Text("Your first message waits until the worktree is ready.").lineLimit(1).minimumScaleFactor(0.85)
      Spacer(minLength: 0)
    } else {
      placeRow
    }
  }

  @ViewBuilder private var placeRow: some View {
    if isBotMainComposer {
      Button {
        model.infoOpen = true
      } label: {
        HStack(spacing: 5) {
          HostIcon(model.host.info, size: 14, relativeTo: .footnote)
            .overlay(alignment: .topTrailing) { ConnectionMark(signal: model.host.signal, size: 5).offset(x: 5, y: -3) }
            .padding(.trailing, 3)
            .fixedSize()
            .layoutPriority(ComposerTrayPlaceLayout.iconPriority)
          TrayPlaceName(name: model.host.displayName)
            .layoutPriority(ComposerTrayPlaceLayout.hostNamePriority)
        }
        .frame(minHeight: 34, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .layoutPriority(ComposerTrayPlaceLayout.placePriority)
      .accessibilityLabel(Text(verbatim: model.host.displayName))
      .accessibilityHint(Text("Opens session info"))

      if let bot = currentBot {
        let label = BotDisplay.projectsChipText(for: bot)
        Button {
          botContext?.onOpenProjects()
        } label: {
          TrayItem(title: label, picks: botContext != nil) {
            ProjectFolderMark(size: 15).opacity(connected || reconnecting ? 1 : 0.5)
          }
          .frame(minHeight: 34)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!connected || botContext == nil)
        .padding(.leading, 8)
        .layoutPriority(ComposerTrayPlaceLayout.botProjectsPriority)
        .accessibilityLabel(Text("Managed projects, \(label)"))
      }
    } else {
      let isScratch = model.summary?.scratch == true
      let projectName = isScratch ? String(localized: "No project") : model.host.projectName(session.projectPath)
      let projectIcon = isScratch ? nil : model.host.projectIcon(session.projectPath)
      Button {
        model.infoOpen = true
      } label: {
        ComposerBalancedPlaceRow(spacing: 10) {
          HStack(spacing: 5) {
            HostIcon(model.host.info, size: 14, relativeTo: .footnote)
              .overlay(alignment: .topTrailing) {
                ConnectionMark(signal: model.host.signal, size: 5).offset(x: 5, y: -3)
              }
              .padding(.trailing, 3)
              .fixedSize()
              .layoutPriority(ComposerTrayPlaceLayout.iconPriority)
            TrayPlaceName(name: model.host.displayName)
              .layoutPriority(ComposerTrayPlaceLayout.hostNamePriority)
          }
          .layoutPriority(ComposerTrayPlaceLayout.hostNamePriority)

          HStack(spacing: 5) {
            if isScratch {
              DashedFolder(size: 15)
                .opacity(connected || reconnecting ? 1 : 0.5)
                .fixedSize()
                .layoutPriority(ComposerTrayPlaceLayout.iconPriority)
            } else {
              ProjectIconMark(
                icon: projectIcon,
                size: 15,
                fallback: .folder(),
                defaultIconTint: Palette.iconInk,
                dynamicType: false
              )
              .opacity(connected || reconnecting ? 1 : 0.5)
              .fixedSize()
              .layoutPriority(ComposerTrayPlaceLayout.iconPriority)
            }
            Text(verbatim: projectName)
              .lineLimit(1)
              .truncationMode(.tail)
              .layoutPriority(ComposerTrayPlaceLayout.projectNamePriority)
          }
          .layoutPriority(ComposerTrayPlaceLayout.projectNamePriority)
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .layoutPriority(ComposerTrayPlaceLayout.placePriority)
      .accessibilityLabel(
        Text(
          verbatim: ComposerTrayPlaceLayout.accessibilityLabel(
            hostName: model.host.displayName,
            projectName: projectName
          )
        )
      )
      .accessibilityHint(Text("Opens session info"))
    }
    Spacer(minLength: 6)
      .layoutPriority(ComposerTrayPlaceLayout.spacerPriority)
    if !connected {
      TrayConnectionBadge(signal: model.host.signal)
        .layoutPriority(ComposerTrayPlaceLayout.connectionBadgePriority)
    } else {
      PromptCacheClock(expiry: cacheSnapshot.expiry, clock: model.host.clock) { nowMs in
        let cacheAlert = CacheTrayIndicator.showsAlert(snapshot: cacheSnapshot, running: running, nowMs: nowMs)
        HStack(spacing: 8) {
          let showOfficialLimit =
            activeProvider == nil
            && (!model.host.isOfficialDisabled(for: agentId) || (!switchingOtherAgent && model.hasTurns))
          let modelOption =
            options.first { $0.category == .model }
            ?? (model.switchingTo == nil ? ConfigOption.modelOption(nil, value: model.summary?.model) : nil)
          if showOfficialLimit,
            let agent = model.host.agents.first(where: { $0.id == agentId }),
            let window = model.host.planLimits(of: agent).holding(modelOption)
              .tightest(now: Date.now.timeIntervalSince1970 * 1000)
          {
            Button {
              model.infoOpen = true
            } label: {
              LimitGauge(window: window, compactOnly: cacheAlert)
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
          }
          CacheTrayIndicator(snapshot: cacheSnapshot, running: running, nowMs: nowMs) {
            model.infoOpen = true
          }
          .layoutPriority(2)
          if let usage = session.usage, usage.size > 0 || usage.pending == true {
            let pending = usage.pending == true
            let share = !pending && usage.size > 0 ? Double(usage.used) / Double(usage.size) : 0
            let percent = Int((share * 100).rounded())
            Button {
              model.infoOpen = true
            } label: {
              HStack(spacing: 5) {
                ContextPie(share: share, size: 15)
                Text(verbatim: pending ? "\u{2014}" : "\(percent)%")
                  .monospacedDigit()
                  .lineLimit(1)
              }
              .frame(minHeight: 34)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .layoutPriority(3)
            .accessibilityLabel(
              pending ? Text("Context \u{00B7} waiting for next reply") : Text("Context \(percent)% used")
            )
            .accessibilityHint("Opens what fills the context")
          }
        }
      }
      .layoutPriority(ComposerTrayPlaceLayout.metricsPriority)
    }
  }

  // MARK: Menus

  private func openModelMenu() {
    model.refreshModels()
    modelSheetOpen = true
  }

  private var modeItems: [PopItem] {
    guard let mode = options.first(where: { $0.category == .mode }) else { return [] }
    let ceiling = isBotMainComposer ? botContext?.chatCeiling ?? .full : .full
    let capped = botContext?.isOutsideGroup == true && ceiling != .full
    let limits = botContext.flatMap { context -> (title: String, open: () -> Void)? in
      guard isBotMainComposer else { return nil }
      return capped
        ? (String(localized: "Settings › Triggers"), context.onOpenEntries)
        : (String(localized: "Settings › Access"), context.onOpenProjects)
    }
    return ModeMenu.items(
      mode, running: running,
      isDisabled: ceiling == .full
        ? nil : { !BotPermissionMode.isAllowed(agentId: agentId, mode: $0, ceiling: ceiling) },
      limits: limits
    ) { setOption(mode.id, .string($0)) }
  }

  private func syncSlashPopover(text: String, caret: Int) {
    let raw = SlashQuery.at(text, caret: caret)
    if !SlashQuery.keepsCompleted(text, completed: completedSlash, raw: raw) {
      completedSlash = nil
    }
    slashPopover =
      SlashQuery.nextPopoverState(
        from: slashPopover,
        text: text,
        caret: caret,
        commands: commands,
        completed: completedSlash
      ).state
  }

  private func pick(_ command: SlashCommand, replacing slash: SlashQuery?) {
    let insertedStart: Int
    let next: (text: String, caret: Int)
    if let slash {
      insertedStart = slash.start
      next = slash.replaced(in: model.draft, with: command.name)
    } else {
      let inserted = SlashQuery.insertCommand(command.name, in: model.draft, at: caret)
      insertedStart = max(0, inserted.caret - (command.name as NSString).length - 2)
      next = inserted
    }
    completedSlash = CompletedSlash(start: insertedStart, name: command.name)
    slashPopover = SlashPopoverState(text: next.text, caret: next.caret, activeStart: nil)
    highlighted = 0
    model.draft = next.text
    caret = next.caret
    moveCaret = next.caret
    focused = true
  }

  // MARK: Mentions and history

  private var mentionAction: (() -> Void)? {
    guard canOpenMention else { return nil }
    return startMention
  }

  private var historyAction: (() -> Void)? {
    guard model.older != nil || model.hasSentMessages else { return nil }
    return { model.historyOpen = true }
  }

  private var commandAction: (() -> Void)? {
    commands.isEmpty ? nil : { startCommand() }
  }

  /// Commands in the + menu: a slash at the caret on a word boundary, which opens their list.
  private func startCommand() {
    let (text, at) = SlashQuery.insert(in: model.draft, at: caret)
    completedSlash = nil
    highlighted = 0
    slashPopover = SlashPopoverState(
      text: text,
      caret: at,
      activeStart: SlashQuery.at(text, caret: at)?.start
    )
    model.draft = text
    caret = at
    moveCaret = at
    focused = true
  }

  /// Mention a file in the + menu: an `@` at the caret, which opens the list.
  private func startMention() {
    let (text, at) = MentionQuery.insert(in: model.draft, at: caret)
    model.draft = text
    moveCaret = at
    focused = true
  }

  private func pickMention(_ row: MentionRow, at query: MentionQuery, in folder: String) {
    let name = model.attachments.mentionName(for: row)
    let (text, at) = query.replaced(in: model.draft, with: name)
    model.attachments.attachMention(projectPath: folder, path: row.path, folder: row.folder, token: "@" + name)
    model.draft = text
    moveCaret = at
  }

  private func insertAtCaret(_ text: String) {
    let draft = model.draft as NSString
    let at = min(caret, draft.length)
    model.draft = draft.replacingCharacters(in: NSRange(location: at, length: 0), with: text)
    moveCaret = at + (text as NSString).length
  }

  /// Brings the next older or newer sent message into the box, reading the host's earlier page
  /// past the oldest one here; past the newest, the draft comes back.
  private func browse(older: Bool) {
    let messages = InputHistory.messages(model.entries)
    let at = history.flatMap { current in messages.firstIndex { $0.id == current.entryId } } ?? messages.count
    let next = older ? at - 1 : at + 1
    if messages.indices.contains(next) {
      let message = messages[next]
      history = InputHistory(draft: history?.draft ?? model.draft, entryId: message.id, text: message.text)
      model.draft = message.text
      moveCaret = (message.text as NSString).length
    } else if older {
      Task { if await model.loadOlder() { browse(older: true) } }
    } else {
      leaveHistory()
    }
  }

  private func leaveHistory() {
    guard let history else { return }
    self.history = nil
    model.draft = history.draft
    moveCaret = (history.draft as NSString).length
  }

  /// What the tray says about the prompt cache between turns: that a message is started on an expired
  /// one, else that the last turn's hits fell sharply. It never stands in the way of Send, and makes
  /// room for a switch of agent or provider, which writes the cache anew anyway.
  private var cacheNotice: CacheNotice? {
    guard !running, session.status != .starting, !model.historyOpen, model.switchingTo == nil,
      model.providerSwitchNotice == nil
    else { return nil }
    let cache = cacheSnapshot
    if tellsExpiredCache, model.hasDraftContent, let expiry = cache.expiry, expiry == expiredCache,
      expiry.lastRequestAt != closedExpiryNotice, cache.cachedContextTokens >= CacheExpiry.noticeMinTokens
    {
      return .expired(tokens: cache.cachedContextTokens, estimate: expiry.estimate)
    }
    if tellsCacheDrop, let drop = cache.drop, drop.at != closedDropNotice { return .dropped(drop) }
    return nil
  }

  @ViewBuilder private func cacheNoticeRow(_ notice: CacheNotice) -> some View {
    switch notice {
    case .expired:
      CacheNoticeRow(notice: notice, disable: { tellsExpiredCache = false }) {
        closedExpiryNotice = cacheSnapshot.expiry?.lastRequestAt
      }
    case .dropped(let drop):
      CacheNoticeRow(notice: notice) { closedDropNotice = drop.at }
    }
  }

  /// Marks the prompt cache as expired once its time is up, also while a message is being written.
  private func followCacheExpiry() async {
    guard let expiry = cacheSnapshot.expiry else {
      expiredCache = nil
      return
    }
    let left = expiry.remainingMs(now: model.host.clock.hostMs())
    if left > 0 {
      expiredCache = nil
      // Left to itself, the system may end a long wait up to a minute late.
      do {
        try await Task.sleep(for: .milliseconds(Int64(left.rounded(.up))), tolerance: .milliseconds(500))
      } catch {
        return
      }
    }
    expiredCache = expiry
  }

  /// Next-message suggestion shown in the empty box when the session is idle and nothing else
  /// owns the composer's placeholder.
  private var activeSuggestion: String? {
    guard let raw = model.activeSuggestion else { return nil }
    let visible = PromptSuggestion.canDisplay(
      PromptSuggestion.VisibilityInput(
        isConnected: connected,
        status: session.status,
        isActivelyRunning: running,
        origin: session.origin,
        hasWaitingPermission: waiting != nil,
        hasLimitReached: model.switchingTo == nil && LimitReachedNotice.limit(model, session)?.resetsAt != nil,
        isSwitchingAgent: model.switchingTo != nil,
        isRewound: session.rewound != nil,
        hasRunningTask: SuggestionCards.of(model.host, session: model.id).runningTask != nil,
        hasDraftText: !model.draft.isEmpty,
        hasAttachments: AttachmentTray.shows(model.attachments),
        hasComments: !model.comments.isEmpty,
        isHistoryOpen: model.historyOpen,
        isBrowsingHistory: history != nil,
        isPickerOpen: !slashMatches.isEmpty || mention != nil
      )
    )
    return visible ? raw : nil
  }

  /// Inserts the active next-message suggestion into the draft and places the caret at the end.
  private func acceptSuggestion(focus: Bool) {
    guard let text = activeSuggestion else { return }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    model.draft = text
    moveCaret = (text as NSString).length
    if focus { focused = true }
  }

  /// Sends the active next-message suggestion immediately from the pill's long-press menu.
  private func sendActiveSuggestion() {
    guard let text = activeSuggestion else { return }
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    model.sendSuggestion(text, runningMode: runningSendMode)
  }

  private var placeholder: LocalizedStringResource {
    if offline { return "You can send when \(model.host.displayName) is back" }
    if let externalLock { return externalLock }
    if reconnecting { return "Reply…" }
    if session.status == .starting { return "Starting \(agentName)…" }
    if waiting != nil { return "Tell \(agentName) what to do instead" }
    if session.status == .awaitingPermission { return "Reply…" }
    if model.switchingTo == nil, let resetsAt = LimitReachedNotice.limit(model, session)?.resetsAt {
      return "Limit resets at \(UsageFormat.reset(resetsAt))"
    }
    if running { return steersByDefault ? "Send into this turn" : "Queue a message" }
    if session.origin == .botMain, let bot = currentBot {
      return "Message \(bot.name)…"
    }
    if session.origin == .task { return "Reply… the flow moves on when it reports" }
    // A task this session's workflow card started runs on its own.
    if SuggestionCards.of(model.host, session: model.id).runningTask != nil {
      return "Keep chatting; this doesn’t change the task"
    }
    return "Reply…"
  }
}

/// Notice tab shown over the composer when switching model provider between turns or handing off.
private struct ProviderSwitchTab: View {
  let agentId: String
  let notice: SessionProviderNotice
  let undo: () -> Void

  var body: some View {
    let targetLabel = notice.targetTitle.words
    HStack(spacing: 9) {
      AgentMark(agentId, size: 16)
      Group {
        if notice.mode == .handoff {
          Text(
            "Next message hands off to \(Text(verbatim: targetLabel).fontWeight(.semibold).foregroundStyle(Palette.ink))."
          )
        } else {
          Text(
            "Switches to \(Text(verbatim: targetLabel).fontWeight(.semibold).foregroundStyle(Palette.ink)) on next turn."
          )
        }
      }
      .foregroundStyle(Palette.ink2)
      .lineLimit(2)
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      Button(action: undo) {
        Text("Undo")
          .fontWeight(.medium)
          .foregroundStyle(Palette.control)
          .frame(minHeight: 36)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .layoutPriority(1)
    }
    .font(.footnote)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
    )
    .padding(.horizontal, 8)
    .padding(.bottom, 6)
  }
}

/// Header row on the composer card's upper edge after Edit from here: how many turns were set
/// aside, and Put back, which restores them and the draft held before the edit.
private struct RewoundHeader: View {
  let turns: Int
  let busy: Bool
  let putBack: () -> Void

  var body: some View {
    HStack(spacing: 6) {
      Image(icon: .undo)
        .font(Typography.icon(14))
        .foregroundStyle(Palette.ink2)
        .accessibilityHidden(true)
      (turns == 1 ? Text("Rewound 1 turn") : Text("Rewound \(turns) turns"))
        .font(.system(size: 12.5, weight: .medium))
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
      Spacer(minLength: 4)
      Button(action: putBack) {
        Text("Put back")
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(busy ? Palette.ink3 : Palette.control)
          .frame(minHeight: 28)
          .padding(.horizontal, 6)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(busy)
      .opacity(busy ? 0.55 : 1)
    }
    .padding(.leading, 8)
    .padding(.trailing, 2)
    .padding(.bottom, -6)
    .accessibilityElement(children: .contain)
  }
}

/// A card over the composer once another agent is picked: from the next message it takes over
/// with the earlier conversation, whether it sums that up first, and Undo. It goes once the message
/// is sent.
struct SwitchTab: View {
  let agentId: String
  let name: String
  @Binding var summarize: Bool
  let undo: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 9) {
        AgentMark(agentId, size: 16).padding(.top, 1)
        Text(
          "From your next message, \(Text(name).fontWeight(.semibold).foregroundStyle(Palette.ink)) takes over with the earlier conversation."
        )
        .foregroundStyle(Palette.ink2)
        .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 10) {
        HStack(spacing: 10) {
          Text("Summarize first").foregroundStyle(Palette.ink).lineLimit(1)
          Toggle("Summarize first", isOn: $summarize)
            .labelsHidden()
            .toggleStyle(.soft)
        }
        Spacer(minLength: 4)
        Button(action: undo) {
          Label {
            Text("Undo").lineLimit(1)
          } icon: {
            Image(icon: .undo)
          }
          .foregroundStyle(Palette.ink2)
          .frame(minHeight: 36)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
      }
    }
    .font(.system(size: 14))
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .raised(.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .padding(.horizontal, 10)
    .padding(.bottom, 8)
    .accessibilityElement(children: .contain)
  }
}

/// The commands matching what is typed after a slash, above the composer.
struct SlashMenu: View {
  let commands: [SlashCommand]
  let query: String
  let highlighted: Int
  /// The agent whose commands are the ones with no source.
  let agentId: String
  let pick: (SlashCommand) -> Void

  var body: some View {
    ScrollView {
      VStack(spacing: 2) {
        ForEach(Array(commands.enumerated()), id: \.element.name) { index, command in
          Button {
            pick(command)
          } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
              name(command.name)
                .lineLimit(1)
                .frame(width: nameWidth, alignment: .leading)
              Text(command.description)
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
              Spacer(minLength: 0)
              source(command)
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.horizontal, 12)
            .background(
              index == highlighted ? Palette.subtle : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text(verbatim: "/\(command.name)"))
          .accessibilityHint(Text(command.description))
        }
      }
      .padding(6)
    }
    .scrollBounceBehavior(.basedOnSize)
    .frame(maxHeight: 280)
    .fixedSize(horizontal: false, vertical: true)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
    .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
  }

  /// Where a command comes from, at the row's end: its plugin, Yours for the user's own folder, or
  /// the agent's mark.
  @ViewBuilder private func source(_ command: SlashCommand) -> some View {
    switch command.source {
    case .plugin(_, _, let title)?:
      Text(verbatim: title).font(.caption).foregroundStyle(Palette.ink3).lineLimit(1).frame(
        maxWidth: 96, alignment: .trailing)
    case .user?: Text("Yours").font(.caption).foregroundStyle(Palette.ink3).lineLimit(1)
    case .kettu?:
      Image(.appIconPreviewKettu).resizable().frame(width: 15, height: 15).clipShape(
        RoundedRectangle(cornerRadius: 4, style: .continuous))
    case nil: AgentMark(agentId, size: 14)
    }
  }

  /// The names' column: as wide as the longest name, within a third of the list or so.
  private var nameWidth: CGFloat {
    let longest = commands.map { $0.name.count + 1 }.max() ?? 8
    return min(170, max(80, CGFloat(longest) * 8.6))
  }

  /// The name in mono after a gray slash, the typed part in the accent color where it is a prefix.
  private func name(_ name: String) -> Text {
    let matched = name.lowercased().hasPrefix(query.lowercased()) ? query.count : 0
    let font = Typography.mono(13.5, relativeTo: .callout)
    var slash = AttributedString("/")
    slash.foregroundColor = Palette.ink3
    var typed = AttributedString(name.prefix(matched))
    typed.foregroundColor = Palette.control
    var rest = AttributedString(name.dropFirst(matched))
    rest.foregroundColor = Palette.ink
    var whole = slash + typed + rest
    whole.font = font
    return Text(whole)
  }
}

/// The + menu: what a phone can add to a message, each item's icon first. Pictures and files go
/// to the host as uploads, so they wait for a host that takes them; slash commands come from the
/// session, so New session has none. New session's has Workflow last, which opens its sheet.
struct AttachMenu: View {
  let attachments: DraftAttachments?
  let commands: [SlashCommand]
  let addCommand: (SlashCommand) -> Void
  let choosePhotos: () -> Void
  let takePhoto: () -> Void
  let chooseFiles: () -> Void
  /// Puts an `@` at the caret; nil where no folder can be read.
  var mention: (() -> Void)?
  /// Opens the messages sent before; nil without one.
  var history: (() -> Void)?
  /// Starts a slash command in the box, whose list then opens; nil where the menu lists them.
  var command: (() -> Void)?
  /// Opens the side chat; nil where it can't be had.
  var sideChat: (() -> Void)?
  /// Opens New session's Workflow sheet; nil elsewhere.
  var workflow: (() -> Void)?
  /// Opens Bot quick dispatch from a Bot main conversation; nil elsewhere.
  var quickDispatch: (() -> Void)?

  var body: some View {
    PopButton(items: items) { PlusLabel() }
      .buttonStyle(.plain)
      .accessibilityLabel("Add")
  }

  private func items() -> [PopItem] {
    var out: [PopItem] = [
      .tiles([
        .row(String(localized: "Photos"), icon: .image, disabled: !canAttach) { choosePhotos() },
        .row(
          String(localized: "Camera"), icon: .camera, disabled: !canAttach || !CameraPicker.isAvailable
        ) { takePhoto() },
        .row(String(localized: "Files"), icon: .folder, disabled: !canAttach) { chooseFiles() },
      ]),
      .line,
      .row(String(localized: "Mention"), icon: .at, disabled: mention == nil) { mention?() },
    ]
    if let command {
      out.append(.row(String(localized: "Slash commands"), icon: .slash) { command() })
    } else if !commands.isEmpty {
      out.append(
        .more(
          String(localized: "Slash commands"), icon: .slash,
          commands.map { command in .row("/\(command.name)") { addCommand(command) } }))
    }
    if let history { out.append(.row(String(localized: "History"), icon: .history) { history() }) }
    if let sideChat { out.append(.row(String(localized: "Side chat"), icon: .sideChat) { sideChat() }) }
    if let workflow { out.append(.row(String(localized: "Run a workflow"), icon: .flowchart) { workflow() }) }
    if let quickDispatch { out.append(.row(String(localized: "Quick dispatch"), icon: .bolt) { quickDispatch() }) }
    return out
  }

  private var canAttach: Bool { attachments?.canAttach ?? false }
}

extension View {
  /// A composer control that waits for the computer: disabled and faded while it is away.
  fileprivate func offline(_ away: Bool) -> some View {
    disabled(away).opacity(away ? 0.38 : 1)
  }
}

/// 输入托盘底栏左侧的「电脑 + 项目」双段平衡布局：
/// 空间足够时各自按自然宽度展示；空间受限时优先保证项目名清晰可读，同时为电脑名保底合理宽度避免被压成半字。
private struct ComposerBalancedPlaceRow: Layout {
  let spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard !subviews.isEmpty else { return .zero }
    if subviews.count == 1 {
      return subviews[0].sizeThatFits(proposal)
    }
    let nat0 = subviews[0].sizeThatFits(.unspecified)
    let nat1 = subviews[1].sizeThatFits(.unspecified)
    guard let available = proposal.width, available.isFinite else {
      return CGSize(width: nat0.width + spacing + nat1.width, height: max(nat0.height, nat1.height))
    }
    let allocated = ComposerTrayPlaceLayout.allocatePlaceWidths(
      availableWidth: Double(available),
      spacing: Double(spacing),
      hostNaturalWidth: Double(nat0.width),
      projectNaturalWidth: Double(nat1.width)
    )
    let s0 = subviews[0].sizeThatFits(ProposedViewSize(width: CGFloat(allocated.host), height: proposal.height))
    let s1 = subviews[1].sizeThatFits(ProposedViewSize(width: CGFloat(allocated.project), height: proposal.height))
    return CGSize(
      width: min(available, s0.width + spacing + s1.width),
      height: max(s0.height, s1.height)
    )
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard !subviews.isEmpty else { return }
    if subviews.count == 1 {
      subviews[0].place(
        at: CGPoint(x: bounds.minX, y: bounds.midY),
        anchor: .leading,
        proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
      )
      return
    }
    let nat0 = subviews[0].sizeThatFits(.unspecified)
    let nat1 = subviews[1].sizeThatFits(.unspecified)
    let allocated = ComposerTrayPlaceLayout.allocatePlaceWidths(
      availableWidth: Double(bounds.width),
      spacing: Double(spacing),
      hostNaturalWidth: Double(nat0.width),
      projectNaturalWidth: Double(nat1.width)
    )
    let w0 = CGFloat(allocated.host)
    let w1 = CGFloat(allocated.project)
    subviews[0].place(
      at: CGPoint(x: bounds.minX, y: bounds.midY),
      anchor: .leading,
      proposal: ProposedViewSize(width: w0, height: bounds.height)
    )
    subviews[1].place(
      at: CGPoint(x: bounds.minX + w0 + spacing, y: bounds.midY),
      anchor: .leading,
      proposal: ProposedViewSize(width: w1, height: bounds.height)
    )
  }
}

/// The computer's name after its mark in the tray. Where not even a few letters fit, the mark stands
/// alone rather than before a bare "…".
private struct TrayPlaceName: View {
  let name: String

  var body: some View {
    ViewThatFits(in: .horizontal) {
      Text(verbatim: name).lineLimit(1).fixedSize()
      Text(verbatim: name).lineLimit(1).truncationMode(.tail)
        .frame(minWidth: 46, idealWidth: 46, maxWidth: .infinity, alignment: .leading)
      Color.clear.frame(width: 0, height: 1)
    }
  }
}
