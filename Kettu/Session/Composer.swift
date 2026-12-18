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
  @State private var choosingPhotos = false
  @State private var takingPhoto = false
  @State private var choosingFiles = false
  @State private var attachDialogOpen = false
  @State private var card: ComposerCard?
  /// Model & agent picker bottom sheet state (`g3-session/model.html`).
  @State private var modelSheetOpen = false
  @State private var queueOpen = false
  @State private var area: CGRect = .zero
  /// Stable global top Y of `ComposerTray` so expanding/collapsing the queue above it never
  /// feeds back into its own height calculation.
  @State private var trayTop: CGFloat = 0
  @State private var controlTop: CGFloat = 0
  @State private var caret = 0
  @State private var moveCaret: Int?
  @State private var files = MentionFiles()
  @State private var pluginMentions = PluginMentionSearch()
  @State private var history: InputHistory?
  /// The expired cache's pop was closed, or the message it warned about went.
  @State private var cachePopDismissed = false
  /// When enabled from the expired-cache pop, compacts the conversation before sending the draft.
  @State private var summarizeBeforeSend = false
  @State private var historyOpen = false
  /// The model button's press that slides onto a row of the model menu.
  @State private var slide = ModelSlide()
  @AppStorage(RunningSendMode.storageKey) private var runningSendMode = RunningSendMode.queue
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.menuSafeTop) private var menuSafeTop

  private var running: Bool { session.isActivelyRunning }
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

  /// Active background `bot_work` request rendered as a single-line live strip above the composer tray.
  private var activeBotWorkRequest: BotRequest? {
    if let req = botContext?.activeWorkRequest { return req }
    guard let bot = currentBot else { return nil }
    return model.host.requests(forBot: bot.id)
      .filter { $0.archivedAt == nil && ($0.status == .running || $0.status == .queued || $0.status == .received) }
      .sorted { $0.updatedAt > $1.updatedAt }
      .first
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
  private var activeProviderName: String? {
    activeProvider.map { view in
      model.host.provider(id: view.providerId)?.name ?? view.providerId
    }
  }
  private var activeProviderModelName: String? {
    guard let activeProvider else { return nil }
    let record = model.host.provider(id: activeProvider.providerId)
    let entry = record?.models.first { $0.id == activeProvider.model }
    return AgentProviderRouting.displayModelName(modelId: activeProvider.model, modelName: entry?.name)
  }

  /// The options the controls show: the picked agent's as they will start, or the session's.
  private var options: [ConfigOption] {
    guard let picked = model.switchingTo, picked != session.agentId else { return model.config }
    return model.host.agentOptions.first { $0.agentId == picked }?.startConfig(picks: model.switchOptions) ?? []
  }

  private func setOption(_ id: String, _ value: ConfigValue) {
    if let picked = model.switchingTo, picked != session.agentId {
      model.switchOptions[id] = value
    } else {
      model.setOption(id, value)
    }
  }

  /// The permission request a typed reply answers: it is denied with the words as what to do instead.
  private var waiting: ToolEntry? {
    if case .permission(let tool) = model.dockRequest { tool } else { nil }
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
    return titles
  }

  /// The agent's commands with Kettu's, those of plugins and of the user's own folder.
  private var commands: [SlashCommand] {
    session.commands.merged(withKettu: HostPlugins.of(model.host).commands)
  }

  /// The command the draft starts with, drawn in blue like the desktop's.
  private var leadingCommand: [String] {
    guard model.draft.hasPrefix("/") else { return [] }
    let word = String(model.draft.dropFirst().prefix { !$0.isWhitespace })
    return commands.contains { $0.name == word } && model.draft.count > word.count + 1 ? ["/" + word] : []
  }

  /// Commands matching a draft that is only a slash and part of a name, prefix matches first.
  private var slashMatches: [SlashCommand] {
    let draft = model.draft
    guard draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) else { return [] }
    let query = draft.dropFirst().lowercased()
    let all = commands
    let prefix = all.filter { $0.name.lowercased().hasPrefix(query) }
    let inside = all.filter {
      !$0.name.lowercased().hasPrefix(query) && $0.name.lowercased().contains(query)
    }
    return prefix + inside
  }

  /// Whether project files can be listed and attached via `@`.
  private var canMentionFiles: Bool {
    model.folder != nil && model.attachments.canMention
  }

  /// Whether the `@` mention picker can offer files, session browser tabs, terminals, devices, or plugins.
  private var canOpenMention: Bool {
    guard model.host.state.isConnected else { return false }
    return canMentionFiles
      || !model.host.browserTabs.tabs(for: model.id).isEmpty
      || !SessionResource.of(model, matching: "").isEmpty
      || !HostPlugins.of(model.host).mentionSources.isEmpty
  }

  /// The `@` word being typed, while files or session surfaces can be mentioned.
  private var mention: MentionQuery? {
    guard focused, canOpenMention else { return nil }
    return MentionQuery.at(model.draft, caret: caret)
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
      guard isActiveScreen, connected, model.attachments.canAttach else { return }
      choosingFiles = true
    }
    .onReceive(NotificationCenter.default.publisher(for: .kettuOpenAttachMenu)) { _ in
      guard isActiveScreen, connected else { return }
      attachDialogOpen = true
    }
    .confirmationDialog("Attach", isPresented: $attachDialogOpen, titleVisibility: .hidden) {
      if model.attachments.canAttach {
        Button("Photos") { choosingPhotos = true }
        if CameraPicker.isAvailable {
          Button("Take photo") { takingPhoto = true }
        }
        Button("Choose files") { choosingFiles = true }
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
    let matches = slashMatches
    let mention = matches.isEmpty ? self.mention : nil
    return VStack(spacing: 0) {
      if !matches.isEmpty {
        SlashMenu(
          commands: matches, query: String(model.draft.dropFirst()), highlighted: min(highlighted, matches.count - 1),
          agentId: agentId, pick: pick
        )
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
      } else if let mention {
        let folder = canMentionFiles ? model.folder : nil
        let fileRows = folder.map { files.rows(mention.query, used: MentionFiles.used(in: model.entries, folder: $0)) }
        MentionList(
          rows: fileRows ?? [],
          loading: folder != nil && files.paths == nil,
          browserTabs: model.host.browserTabs.matching(mention.query, for: model.id),
          resources: SessionResource.of(model, matching: mention.query),
          plugins: pluginMentions.groups
        ) {
          if let folder { pickMention($0, at: mention, in: folder) }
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
            withAnimation(.easeOut(duration: 0.22)) { model.replyingInstead = false }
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
      } else if !session.queue.isEmpty {
        let canTuckUnderTray =
          model.held.isEmpty && !(isBotMainComposer && activeBotWorkRequest != nil)
        ComposerQueue(
          model: model,
          queue: session.queue,
          paused: session.queuePaused,
          running: running,
          open: $queueOpen,
          composerTopY: trayTop,
          keyboardFocused: isKeyboardDocked,
          tuckedUnderTray: canTuckUnderTray
        )
        .zIndex(0)
      }
      if !model.held.isEmpty {
        HeldMessages(model: model).transition(.move(edge: .bottom).combined(with: .opacity))
      }
      if isBotMainComposer, let activeReq = activeBotWorkRequest {
        BotLiveWorkStrip(request: activeReq) {
          botContext?.onOpenActiveWork()
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 7)
        .transition(.move(edge: .bottom).combined(with: .opacity))
      }
      ComposerTray(dimmed: !connected && !reconnecting, folded: isKeyboardDocked) {
        if historyOpen {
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
              historyOpen = false
            },
            close: { historyOpen = false }
          )
        } else {
          field
        }
      } row: {
        trayRow
      }
      .onGeometryChange(for: CGFloat?.self) {
        let frame = $0.frame(in: .global)
        return GeometrySafety.isValidRect(frame) ? frame.minY : nil
      } action: { top in
        guard let top, GeometrySafety.valueChangedMeaningfully(from: trayTop, to: top) else { return }
        trayTop = top
      }
      .zIndex(1)
    }
    .onChange(of: session.id) { queueOpen = false }
    .animation(.easeOut(duration: 0.22), value: model.switchingTo)
    .animation(.easeOut(duration: 0.22), value: historyOpen)
    .animation(.easeOut(duration: 0.22), value: session.computer)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: session.rewound)
    .animation(.easeOut(duration: 0.22), value: activeBotWorkRequest?.id)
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
    .overlay(alignment: .top) {
      if cachePopShown {
        CacheExpiredPop(
          tokens: cacheSnapshot.cachedContextTokens,
          estimate: cacheSnapshot.expiry?.estimate ?? false,
          summarizeFirst: $summarizeBeforeSend
        ) {
          withAnimation(.easeOut(duration: 0.18)) { cachePopDismissed = true }
        }
        .alignmentGuide(.top) { $0[.bottom] + 8 }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
      }
    }
    .animation(.easeOut(duration: 0.2), value: cachePopShown)
    .onChange(of: session.usage?.cache) {
      cachePopDismissed = false
      summarizeBeforeSend = false
    }
    .coordinateSpace(.named(ComposerCard.space))
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: { frame in
      if GeometrySafety.rectChangedMeaningfully(from: area, to: frame) {
        area = frame
      }
    }
    .overlay(alignment: .bottom) { cardLayer }
    .sheet(isPresented: $modelSheetOpen, onDismiss: { model.choosingAgent = false }) {
      ComposerModelMenu(
        model: model,
        agentId: agentId,
        options: options,
        running: running,
        activeProvider: activeProvider,
        baseProvider: switchingOtherAgent ? activeProvider : model.baseProvider,
        hasTurns: switchingOtherAgent ? false : model.hasTurns,
        providers: model.host.providers,
        agentProviders: model.host.agentProviders,
        startsOnAgents: model.choosingAgent,
        maxHeight: 640,
        slide: slide,
        sheetMode: true,
        set: setOption,
        pickProvider: { selection in model.selectProvider(selection) },
        close: {
          modelSheetOpen = false
          model.choosingAgent = false
        }
      )
      .equatable()
      .presentationDetents([.medium, .large])
      .presentationDragIndicator(.visible)
      .kettuSheet()
    }
    .keyboardAway(while: modelSheetOpen, focused: $focused)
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
        if connected || reconnecting {
          // A hardware keyboard moves through the slash menu, picks with Return or Tab, and accepts
          // an empty-box next-message suggestion on Tab.
          PlainTextEditor(
            placeholder: placeholder, text: $model.draft, lines: compactHeight ? 1...4 : 2...6, isFocused: $focused,
            onKey: { key in
              let matches = slashMatches
              if !matches.isEmpty {
                switch key {
                case .keyboardUpArrow: highlighted = max(0, min(highlighted, matches.count - 1) - 1)
                case .keyboardDownArrow: highlighted = min(matches.count - 1, highlighted + 1)
                case .keyboardReturnOrEnter, .keyboardTab: pick(matches[min(highlighted, matches.count - 1)])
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
            references: leadingCommand, chips: model.attachments.mentionTokens,
            chipTitles: chipTitles,
            tinted: slashMatches.isEmpty
              ? mention.map { NSRange(location: $0.start, length: 1 + ($0.query as NSString).length) }
              : NSRange(location: 0, length: (model.draft as NSString).length),
            caret: $caret, moveCaret: $moveCaret,
            onPaste: { text in
              (text as NSString).length > Self.pastedTextChars && model.attachments.attachPastedText(text)
            },
            returnToSend: returnToSend,
            canSubmit: canReturnSubmit,
            onSubmit: submitFromReturn,
            suggestion: activeSuggestion,
            onAcceptSuggestion: { acceptSuggestion(focus: focused) },
            onEditSuggestion: { acceptSuggestion(focus: true) },
            onSendSuggestion: sendActiveSuggestion,
            onDismissSuggestion: {
              UIImpactFeedbackGenerator(style: .light).impactOccurred()
              model.dismissSuggestion()
            }
          )
          .onChange(of: model.draft) { highlighted = 0 }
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
        .onGeometryChange(for: CGFloat?.self) {
          let frame = $0.frame(in: .named(ComposerCard.space))
          return GeometrySafety.isValidRect(frame) ? frame.minY : nil
        } action: { top in
          guard let top, GeometrySafety.valueChangedMeaningfully(from: controlTop, to: top) else { return }
          controlTop = top
        }
    }
  }

  private var controlRow: some View {
    let mode = options.first { $0.category == .mode }
    return HStack(spacing: 6) {
      AttachMenu(
        attachments: model.attachments, commands: commands,
        addCommand: { model.draft = "/\($0.name) " + model.draft }, choosePhotos: { choosingPhotos = true },
        takePhoto: { takingPhoto = true }, chooseFiles: { choosingFiles = true }, mention: mentionAction,
        history: historyAction, command: commandAction,
        sideChat: session.sideChat == nil ? nil : { model.sideChatOpen = true },
        quickDispatch: isBotMainComposer ? botContext?.onQuickDispatch : nil
      )
      .layoutPriority(3)
      .offline(!connected)
      if let mode {
        Button {
          toggle(.mode)
        } label: {
          // The mode gives way to its icon before the model's name is cut.
          ViewThatFits(in: .horizontal) {
            ModeChipLabel(mode: mode)
            ModeChipLabel(mode: mode, compact: true)
          }
        }
        .buttonStyle(ComposerChipStyle(filled: true, open: card == .mode))
        .layoutPriority(1)
        .offline(!connected)
        .accessibilityLabel(Text("Mode, \(mode.valueName)"))
      }
      Spacer(minLength: 0)
      Button {
        openModelMenu()
      } label: {
        ModelChipLabel(
          agentId: agentId,
          options: options,
          fallback: agentName,
          online: connected,
          providerName: activeProviderName,
          modelOverride: activeProviderModelName,
          hideOfficialModel: hideOfficialModel
        )
      }
      .buttonStyle(ComposerChipStyle(open: modelSheetOpen, inset: 10))
      .layoutPriority(2)
      .offline(!connected)
      .accessibilityLabel(
        ComposerOptions.modelLabel(
          options,
          fallback: agentName,
          providerName: activeProviderName,
          modelOverride: activeProviderModelName,
          hideOfficialModel: hideOfficialModel
        ))
      // While the computer is reached again only Send works, and what it sends is held here.
      actionControls
        .layoutPriority(3)
    }
  }

  /// Whether pressing Return (or Cmd+Return) can submit the current draft.
  private var canReturnSubmit: Bool {
    guard connected || reconnecting else { return false }
    if waiting != nil { return model.canSend }
    return model.canSend
  }

  /// Submits the current draft using the exact same delivery action as the Send button.
  private func submitFromReturn() {
    guard connected || reconnecting else { return }
    if let waiting, model.canSend {
      model.deny(waiting)
      return
    }
    if model.canSend {
      sendCurrentDraft()
    }
  }

  /// Sends the current draft, compacting first when `Summarize first` is active on an expired cache.
  private func sendCurrentDraft() {
    let shouldSummarize = summarizeBeforeSend && cachePopShown && model.switchingTo == nil && !running
    summarizeBeforeSend = false
    if shouldSummarize {
      let hasCompact = commands.contains { $0.name == "compact" }
      if hasCompact {
        Task {
          _ = try? await model.host.client.queue(model.id, content: [.text("/compact")])
          model.send(runningMode: .queue)
        }
        return
      }
      let trimmed = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        model.draft = "First summarize the earlier conversation concisely, then handle this request:\n\n" + trimmed
      }
    }
    model.send(runningMode: runningSendMode)
  }

  /// Resolved state for the primary action button and separate Stop button.
  private var controlsState: ComposerControlsState {
    ComposerControlsState.resolve(
      ComposerControlsInput(
        status: session.status,
        waitingBackground: session.waitingBackground == true,
        queue: session.queue,
        queuePaused: session.queuePaused,
        hasDraftContent: model.hasDraftContent,
        canSendDraft: model.canSend,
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
        Menu {
          Button {
            model.send(runningMode: .queue)
          } label: {
            Label("Queue it", image: .queue)
          }
        } label: {
          SendFace(face: .send, compactHitArea: compactHitArea)
        } primaryAction: {
          model.deny(waiting)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Deny and send")
        .accessibilityHint("Hold to queue instead")
      }
    case .queueDraft:
      Menu {
        Button {
          model.send(runningMode: .queue)
        } label: {
          Label {
            Text("Queue it")
          } icon: {
            Image(icon: .queue)
          }
          Text("Sends when this turn ends")
        }
        Button {
          model.sendIntoTurn()
        } label: {
          Label {
            Text("Send now")
          } icon: {
            Image(icon: .bolt)
          }
          Text("Sends it into this turn straight away")
        }
      } label: {
        SendFace(face: .send, compactHitArea: compactHitArea)
      } primaryAction: {
        model.send(runningMode: .queue)
      }
      .menuOrder(.fixed)
      .tint(Palette.ink)
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .accessibilityLabel("Queue it")
      .accessibilityHint("Hold for Send now")
    case .steerDraft:
      Menu {
        Button {
          model.send(runningMode: .steer)
        } label: {
          Label {
            Text("Send now")
          } icon: {
            Image(icon: .bolt)
          }
          Text("Sends it into this turn straight away")
        }
        Button {
          model.send(runningMode: .queue)
        } label: {
          Label {
            Text("Queue it")
          } icon: {
            Image(icon: .queue)
          }
          Text("Sends when this turn ends")
        }
      } label: {
        SendFace(face: .send, compactHitArea: compactHitArea)
      } primaryAction: {
        model.send(runningMode: .steer)
      }
      .menuOrder(.fixed)
      .tint(Palette.ink)
      .menuIndicator(.hidden)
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
          Text(verbatim: model.host.displayName)
            .lineLimit(1)
            .truncationMode(.tail)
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
            Text(verbatim: model.host.displayName)
              .lineLimit(1)
              .truncationMode(.tail)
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
      PromptCacheClock(expiry: cacheSnapshot.expiry) { nowMs in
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
              .tightest(now: nowMs)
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
    card = nil
    model.refreshModels()
    modelSheetOpen = true
  }

  private func toggle(_ next: ComposerCard) {
    if next == .model {
      openModelMenu()
      return
    }
    withAnimation(cardAnimation(opening: card != next)) { card = card == next ? nil : next }
  }

  private func closeCard() {
    model.choosingAgent = false
    modelSheetOpen = false
    withAnimation(cardAnimation(opening: false)) { card = nil }
  }

  private func cardAnimation(opening: Bool) -> Animation {
    if reduceMotion { return .easeOut(duration: 0.15) }
    return opening ? .spring(response: 0.3, dampingFraction: 0.82) : .easeOut(duration: 0.15)
  }

  /// The open menu over the thread, right above its button, and under it a layer that closes the
  /// menu on a tap without passing the tap on.
  private var cardLayer: some View {
    let bounds = GeometrySafety.overlayVerticalBounds(area: area, controlTop: controlTop)
    let bottom = bounds.bottom
    // What the menu may take: up to under the top bar, so the keyboard takes height from it.
    let room = FloatingMenuLayout.maxHeightAbove(
      anchorY: bounds.anchorY,
      containerTop: menuSafeTop
    )
    let areaWidth = GeometrySafety.isValidRect(area) ? area.width : 0
    let modeMenuLeading = CGFloat(
      SessionViewportLayout.modeMenuLeadingPadding(
        containerWidth: Double(areaWidth)
      )
    )
    return ZStack(alignment: .bottomLeading) {
      if card != nil {
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture(perform: closeCard)
          .accessibilityHidden(true)
      }
      if card == .mode, let mode = options.first(where: { $0.category == .mode }) {
        let botCeiling = botContext?.chatCeiling ?? .full
        let botOutsideCapped = botContext?.isOutsideGroup == true && botCeiling != .full
        let modeDisabled: ((String) -> Bool)? =
          isBotMainComposer && botCeiling != .full
          ? { !BotPermissionMode.isAllowed(agentId: agentId, mode: $0, ceiling: botCeiling) }
          : nil
        let footerNote: String? =
          if isBotMainComposer, botContext != nil {
            botOutsideCapped
              ? String(
                localized:
                  "Outside group chats are capped at \(BotV2Labels.grantLevelTitle(botCeiling)); higher modes are locked."
              )
              : String(
                localized:
                  "Applies to this Bot's chat in its workspace; work sessions dispatched to projects stay within Access."
              )
          } else {
            nil
          }
        let footerActionTitle: String? =
          if isBotMainComposer, botContext != nil {
            botOutsideCapped ? String(localized: "Settings › Triggers") : String(localized: "Settings › Access")
          } else {
            nil
          }
        ModeMenu(
          option: mode,
          running: running,
          maxHeight: room,
          isDisabled: modeDisabled,
          footerNote: footerNote,
          footerActionTitle: footerActionTitle,
          onFooterAction: botContext.map { ctx in
            {
              closeCard()
              if botOutsideCapped {
                ctx.onOpenEntries()
              } else {
                ctx.onOpenProjects()
              }
            }
          }
        ) { value in
          setOption(mode.id, .string(value))
          closeCard()
        }
        .padding(.leading, modeMenuLeading)
        .padding(.trailing, 12)
        .padding(.bottom, bottom)
        .transition(cardTransition(anchor: .bottomLeading))
      }
    }
    .frame(height: bounds.totalHeight, alignment: .bottom)
    .frame(maxWidth: .infinity)
  }

  /// Grows from its button.
  private func cardTransition(anchor: UnitPoint, scale: CGFloat = 0.9) -> AnyTransition {
    reduceMotion ? .opacity : .scale(scale: scale, anchor: anchor).combined(with: .opacity)
  }

  private func pick(_ command: SlashCommand) {
    model.draft = "/\(command.name) "
  }

  // MARK: Mentions and history

  private var mentionAction: (() -> Void)? {
    guard canOpenMention else { return nil }
    return startMention
  }

  private var historyAction: (() -> Void)? {
    guard model.older != nil || model.hasSentMessages else { return nil }
    return { historyOpen = true }
  }

  private var commandAction: (() -> Void)? {
    commands.isEmpty ? nil : { startCommand() }
  }

  /// Commands in the + menu: a slash in the box, which opens their list.
  private func startCommand() {
    if !model.draft.hasPrefix("/") { model.draft = "/" + model.draft }
    moveCaret = 1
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
    let (text, at) = query.replaced(in: model.draft, with: row.name)
    model.attachments.attachMention(projectPath: folder, path: row.path, folder: row.folder, token: "@" + row.name)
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

  /// Once the prompt cache has expired, typing a message brings a pop over the composer that says
  /// what the next message costs; it never stands in the way of Send.
  private var cachePopShown: Bool {
    // A failure says its own pop in the same place.
    guard !cachePopDismissed, !running, !model.draft.isEmpty, model.actionFailure == nil,
      let expiry = cacheSnapshot.expiry, !expiry.estimate
    else {
      return false
    }
    return expiry.phase(now: Date.now.timeIntervalSince1970 * 1000) == .expired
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
        isHistoryOpen: historyOpen,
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
    if reconnecting { return "Reply…" }
    if session.status == .starting { return "Starting \(agentName)…" }
    if waiting != nil { return "Tell \(agentName) what to do instead" }
    if session.status == .awaitingPermission { return "Reply…" }
    if model.switchingTo == nil, let resetsAt = LimitReachedNotice.limit(model, session)?.resetsAt {
      return "Limit resets at \(UsageFormat.reset(resetsAt))"
    }
    if running { return steersByDefault ? "Send into this turn" : "Queue a message" }
    if session.origin == .botMain, let bot = currentBot {
      return bot.handle.isEmpty ? "Message \(bot.name)…" : "Message \(bot.name) (@\(bot.handle))…"
    }
    if session.origin == .task { return "Reply… the flow moves on when it reports" }
    // A task this session's workflow card started runs on its own.
    if SuggestionCards.of(model.host, session: model.id).runningTask != nil {
      return "Keep chatting; this doesn’t change the task"
    }
    return "Reply…"
  }
}

/// Which of the composer's menus is open over the thread.
enum ComposerCard: Equatable {
  case model, mode

  nonisolated static let space = "composer"
}

/// The model menu over a session's composer, redrawn only when what it shows changes: the composer
/// redraws on every batch of a running turn, and the menu's actions only call into the session and
/// the composer's state, so skipping a redraw with the same values never leaves a stale action.
private struct ComposerModelMenu: View, Equatable {
  let model: SessionModel
  let agentId: String
  let options: [ConfigOption]
  let running: Bool
  let activeProvider: SessionProviderView?
  let baseProvider: SessionProviderView?
  let hasTurns: Bool
  let providers: [HostModelProvider]
  let agentProviders: [String: AgentProvidersConfig]
  let startsOnAgents: Bool
  let maxHeight: CGFloat
  let slide: ModelSlide
  var sheetMode = false
  let set: (String, ConfigValue) -> Void
  let pickProvider: (ModelMenuProviderSelection) -> Void
  let close: () -> Void

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.model === rhs.model && lhs.agentId == rhs.agentId && lhs.options == rhs.options
      && lhs.running == rhs.running && lhs.activeProvider == rhs.activeProvider
      && lhs.baseProvider == rhs.baseProvider && lhs.hasTurns == rhs.hasTurns
      && lhs.providers == rhs.providers && lhs.agentProviders == rhs.agentProviders
      && lhs.startsOnAgents == rhs.startsOnAgents && lhs.maxHeight == rhs.maxHeight
      && lhs.slide === rhs.slide && lhs.sheetMode == rhs.sheetMode
  }

  var body: some View {
    ModelMenu(
      agentId: agentId,
      host: model.host,
      options: options,
      running: running,
      set: set,
      activeProvider: activeProvider,
      baseProvider: baseProvider,
      hasTurns: hasTurns,
      onPickProvider: pickProvider,
      agentNote: "Takes over from your next message",
      startsOnAgents: startsOnAgents,
      choose: { agent, values in model.switchTo(agent, options: values) },
      close: close,
      maxHeight: maxHeight,
      slide: slide,
      sheetMode: sheetMode
    )
  }
}

/// Notice tab shown over the composer when switching model provider between turns or handing off.
private struct ProviderSwitchTab: View {
  let agentId: String
  let notice: SessionProviderNotice
  let undo: () -> Void

  var body: some View {
    let targetLabel = "\(notice.targetProviderName) \u{00B7} \(notice.targetModelName)"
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
    Menu {
      if let quickDispatch {
        Section {
          Button(action: quickDispatch) {
            Label {
              Text("Quick dispatch")
            } icon: {
              Image(icon: .bolt)
            }
          }
        }
      }
      Section {
        Button(action: choosePhotos) {
          Label {
            Text("Photos")
          } icon: {
            Image(icon: .image)
          }
        }.disabled(!canAttach)
        Button(action: takePhoto) {
          Label {
            Text("Take photo")
          } icon: {
            Image(icon: .camera)
          }
        }.disabled(!canAttach || !CameraPicker.isAvailable)
        Button(action: chooseFiles) {
          Label {
            Text("Choose files")
          } icon: {
            Image(icon: .folder)
          }
        }.disabled(!canAttach)
      }
      Section {
        Button {
          mention?()
        } label: {
          Label {
            Text("Mention")
          } icon: {
            Image(icon: .at)
          }
        }.disabled(mention == nil)
        if let command {
          Button(action: command) {
            Label {
              Text("Commands")
            } icon: {
              Image(icon: .slash)
            }
          }
        } else {
          Menu {
            ForEach(commands, id: \.name) { command in
              Button {
                addCommand(command)
              } label: {
                Text("/\(command.name)")
                Text(command.description)
              }
            }
          } label: {
            Label {
              Text("Slash commands")
            } icon: {
              Image(icon: .slash)
            }
          }
          .disabled(commands.isEmpty)
        }
        if history != nil {
          Button {
            history?()
          } label: {
            Label {
              Text("History")
            } icon: {
              Image(icon: .history)
            }
          }
        }
      }
      if let sideChat {
        Section {
          Button(action: sideChat) {
            Label {
              Text("Side chat")
            } icon: {
              Image(icon: .sideChat)
            }
          }
        }
      }
      if let workflow {
        Section {
          Button(action: workflow) {
            Label {
              Text("Workflow")
            } icon: {
              Image(icon: .flowchart)
            }
          }
        }
      }
    } label: {
      PlusLabel()
    }
    .menuOrder(.fixed)
    // The rows' icons in ink, as the composer's other menus draw them.
    .tint(Palette.ink)
    .buttonStyle(.plain)
    .accessibilityLabel("Add")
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
