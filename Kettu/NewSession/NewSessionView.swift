import KettuKit
import SwiftUI

/// Where New session opens: anywhere, or in one host's project.
struct NewSessionTarget: Identifiable, Hashable {
  let id = UUID()
  var hostId: String?
  var projectPath: String?
  /// Starts on No project instead of a project.
  var noProject = false
  /// The agent picked where the session was asked for, as in a share.
  var agentId: String?
  /// What was shared to Kettu for this session: the first message, and pictures and files that go
  /// with it once its host is connected.
  var draft = ""
  var shareId: UUID?

  static func == (a: NewSessionTarget, b: NewSessionTarget) -> Bool { a.id == b.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// New session: write first. The keyboard is up when the page opens; who does it, where and on which
/// branch are already filled in from last time, each in one place of the composer. While nothing is
/// written the page greets and offers the latest sessions; choosing a workflow shows its steps there.
struct NewSessionView: View {
  let target: NewSessionTarget
  @Environment(AppModel.self) private var app
  @Environment(\.horizontalSizeClass) private var sizeClass
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false

  @State private var prompt = ""
  @State private var hostId: String?
  @State private var projectPath: String?
  /// No project: the session runs in a scratch folder of its own, as on a host with no projects yet.
  @State private var noProject = false
  @State private var agentId = "claude-code"
  /// The role the session starts as, and the model and effort it suggested that are still to set.
  @State private var role: KettuRole?
  @State private var roleModel: String?
  @State private var roleEffort: String?
  @State private var values: [String: ConfigValue] = [:]
  /// Every option the user picked, kept once the prepared session has it and `values` lets it go:
  /// a start with the same ones is the same start.
  @State private var picks: [String: ConfigValue] = [:]
  /// Explicit provider selection for this new session draft (nil uses the agent's default).
  @State private var draftProvider: SessionProviderArg? = nil
  /// What the host's prepared session was opened for; its options show while that is still shown.
  @State private var preparedFor: String?
  /// The picks on their way to the prepared session, which the first message waits for.
  @State private var setting: [Task<Void, Never>] = []
  @State private var starting = false
  @State private var failure: String?
  @State private var focused = false
  @State private var pageHeight: CGFloat = 0
  @State private var openingHeight: CGFloat = 0
  @State private var scrolled = false
  @State private var composerHeight: CGFloat = 0
  @State private var keyboard = KeyboardInsetObserver()
  /// The pictures and files for the first message, added on the host they were picked for.
  @State private var drafts: DraftAttachments?
  /// A New session share waiting while another computer still holds unsent attachments here.
  @State private var deferredShare: (id: UUID, hostId: String, draft: String)?
  /// Whether the box is kept on this device as New session's draft.
  @State private var keeping = Keeping.notYet
  @State private var choosingPhotos = false
  @State private var takingPhoto = false
  @State private var choosingFiles = false
  /// `@` mention and `/` slash command state for New session's composer.
  @State private var caret = 0
  @State private var moveCaret: Int?
  @State private var highlighted = 0
  @State private var slashPopover = SlashPopoverState()
  @State private var completedSlash: CompletedSlash?
  @State private var files = MentionFiles()
  @State private var pluginMentions = PluginMentionSearch()
  /// The workflow chosen per project; a task starts through it instead of a session.
  @State private var workflowChoice = WorkflowChoice()
  @State private var pace = Pace.balanced
  /// Who does steps of the task being written, for this task only, by step id.
  @State private var taskPins: [String: StepPick] = [:]
  /// Where the project's checkout is: its branch, or a detached commit; nil outside Git.
  @State private var gitBase: String?
  /// The project's repository as last read, which the worktree choice cuts from.
  @State private var gitStatus: GitStatus?
  @State private var choosingProject = false
  @State private var choosingAgent = false
  @State private var choosingWorktree = false
  @State private var openingFolder: HostModel?
  @State private var importingProject: Project?
  @State private var editingWorktree: Project?
  @State private var picking: StepChoice?
  /// What opens once the drawer in front is away.
  @State private var next: (() -> Void)?
  /// The page was filled in from the last session, once.
  @State private var ready = false
  @State private var settled = false

  private enum Keeping { case notYet, on, sent }

  private var wide: Bool { sizeClass == .regular }
  private var hosts: [HostModel] { app.hosts.filter { $0.state.isConnected } }
  /// The hosts this device is paired with, in Home's `hostOrder`.
  private var paired: [HostModel] { app.hosts.filter { !$0.wasRemoved } }
  /// The computer the page shows, which may be away: the one chosen, else the first that answers.
  private var place: HostModel? {
    paired.first { $0.id == hostId } ?? hosts.first ?? paired.first
  }
  /// The computer the session starts on; nil while it is away.
  private var host: HostModel? { place.flatMap { $0.state.isConnected ? $0 : nil } }
  private var project: String? { noProject ? nil : projectPath ?? place?.projects.first?.path }
  private var agents: [AgentStatus] { place?.agents.menuAgents ?? [] }
  /// The agent the session starts with; nil while the computer has none.
  private var agent: String? { agents.contains { $0.id == agentId } ? agentId : agents.first?.id }
  /// The draft's attachments while their host is the one the session starts on.
  private var attachments: DraftAttachments? { drafts?.host === host ? drafts : nil }
  /// The computer still holding what was attached, while the page shows another one.
  private var holder: HostModel? {
    guard let drafts, !drafts.isEmpty, drafts.host !== place else { return nil }
    return drafts.host
  }
  private var isEmpty: Bool { prompt.isEmpty && (drafts?.isEmpty ?? true) }
  /// The computer, agent and folder the session would start with.
  private var startKey: String { "\(host?.id ?? "")\n\(agent ?? "")\n\(project ?? "")" }
  /// The host's prepared session, once it answered for what the page shows.
  private var preparedSession: SessionSummary? {
    guard preparedFor == startKey, let held = host?.prepared, held.agentId == agent else { return nil }
    return held
  }
  /// The agent's options at the values picked here.
  private var options: [ConfigOption] {
    guard let place, let agent else { return [] }
    let provider = effectiveProviderArg(for: agent, on: place)?.view
    guard let config = preparedSession?.prepared?.config else {
      return place.startOptions(of: agent, picks: values, provider: provider)
    }
    let known = place.agentOptions.first { $0.agentId == agent }
    let shown = config.showing(picks: values, levels: known?.levels ?? [:], noLevels: known?.noLevels ?? [])
    return place.served(
      shown, by: provider, agentId: agent, picks: values, reportedOn: preparedSession?.provider)
  }
  private var mode: ConfigOption? { options.first { $0.category == .mode } }

  private var library: WorkflowLibrary? { host.map(WorkflowLibrary.of) }
  private struct WorkflowChoiceSyncKey: Equatable {
    let hostId: String?
    let project: String?
    let loaded: Bool
    let error: String?
    let entries: [WorkflowEntry]
  }

  private var workflowChoiceSyncKey: WorkflowChoiceSyncKey {
    WorkflowChoiceSyncKey(
      hostId: host?.id,
      project: project,
      loaded: library?.loaded ?? false,
      error: library?.error,
      entries: library?.entries ?? []
    )
  }

  /// The workflow the message starts a task through, when the project has one chosen.
  private var workflow: (entry: WorkflowEntry, workflow: Workflow)? {
    guard let host, let project, workflowChoice.chosen(host: host.id, project: project) != nil,
      let entries = library?.entries
    else { return nil }
    return workflowChoice.resolve(host: host.id, project: project, entries: entries)
  }

  /// The project's checkout while it can have a worktree.
  private var worktreePlace: WorktreePlace? {
    guard let host, let project, let gitStatus, gitStatus.projectPath == project, gitStatus.repo != nil,
      gitStatus.head.oid != nil
    else { return nil }
    return WorktreePlace(host: host.id, project: project, status: gitStatus)
  }

  /// The project's next session starts in a new worktree.
  private var inWorktree: Bool {
    guard workflow == nil, let place, let project else { return false }
    return WorktreeChoice.shared.inWorktree(host: place.id, project: project)
  }

  /// The first step goes to the agent the page shows, which must be one that works on steps.
  private var firstOff: Bool {
    guard let workflow, workflow.workflow.steps.first?.by == .agent else { return false }
    return !(agent.map(StepAgents.canDoSteps) ?? false)
  }

  /// The chosen computer has no agent to start with, so the install guide shows.
  private var noAgent: Bool { host?.known.contains(.agents) == true && agents.isEmpty && !agentsMissing }
  /// Its agents could not be read, so whether it has one is not known.
  private var agentsMissing: Bool { agents.isEmpty && host?.gaps[.agents] != nil }

  // MARK: Slash commands & @ Mentions

  /// Prepared session slash commands merged with Kettu, plugin, and user commands.
  private var commands: [SlashCommand] {
    guard let host else { return [] }
    return (preparedSession?.prepared?.commands ?? []).merged(withKettu: HostPlugins.of(host).commands)
  }

  /// Active `/word` slash completion query at the caret while focused in Session mode.
  private var activeSlash: SlashQuery? {
    guard workflow == nil, focused, !commands.isEmpty else { return nil }
    return SlashQuery.nextPopoverState(
      from: slashPopover,
      text: prompt,
      caret: caret,
      commands: commands,
      completed: completedSlash
    ).slash
  }

  private var canMentionFiles: Bool {
    project != nil && (attachments?.canMention ?? false)
  }

  private var canOpenMention: Bool {
    guard workflow == nil, let host, host.state.isConnected else { return false }
    return canMentionFiles || !HostPlugins.of(host).mentionSources.isEmpty
  }

  private var mention: MentionQuery? {
    guard focused, canOpenMention else { return nil }
    return MentionQuery.at(prompt, caret: caret)
  }

  private var mentionFolder: String? {
    mention != nil && canMentionFiles ? project : nil
  }

  // MARK: The page

  var body: some View {
    follow(page)
      .kettuNavigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
      .alert(
        workflow == nil ? "Couldn't start the session" : "Couldn't start the task",
        isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(failure ?? "")
      }
      .attachmentPickers(attachments, photos: $choosingPhotos, camera: $takingPhoto, files: $choosingFiles)
      .drawer(item: $picking) { choice in
        if let host { stepSheet(choice, host: host) }
      }
      .sheet(item: $openingFolder) { folderBrowser($0) }
      .sheet(item: $importingProject) { item in
        if let host { ImportSessionsSheet(host: host, project: item) }
      }
      .sheet(item: $editingWorktree) { item in
        if let host { NavigationStack { WorktreeSettingsPage(host: host, project: item) }.kettuSheet() }
      }
      .onAppear(perform: opened)
      .onDisappear(perform: releaseDeferredShare)
      .onChange(of: hosts.map(\.id)) { settle() }
      .onChange(of: paired.map(\.id)) { dropRemoved() }
  }

  private var title: Text {
    if workflow != nil { return Text("New task") }
    return isEmpty ? Text(verbatim: "") : Text("New session")
  }

  private var page: some View {
    ScrollView {
      opening
        .onGeometryChange(for: CGFloat.self) {
          GeometrySafety.nonNegativeFinite($0.size.height)
        } action: {
          openingHeight = $0
        }
        .frame(maxWidth: wide && workflow == nil ? 370 : 720, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
    .defaultScrollAnchor(wide ? .bottom : .top, for: .alignment)
    // The keyboard moves the insets by a hair as it comes up, which the system takes for a scroll and
    // then blurs the greeting at the page's top.
    .onScrollGeometryChange(for: Bool.self) {
      $0.contentOffset.y + $0.contentInsets.top > 1
    } action: { _, now in
      scrolled = now
    }
    .kettuScrollEdgeTopHidden(!scrolled)
    .scrollBounceBehavior(.basedOnSize)
    .scrollDismissesKeyboard(.immediately)
    .onScrollPhaseChange { oldPhase, phase in
      if oldPhase != .interacting && phase == .interacting { keyboard.dismissKeyboard() }
      if phase == .idle { keyboard.reconcileIfNeeded() }
    }
    .listGround()
    .safeAreaInset(edge: .bottom, spacing: 0) {
      KeyboardSafeBottomBar(observer: keyboard) {
        VStack(spacing: 0) {
          suggestions
          if app.star.shown(app), isEmpty, host != nil, !noAgent {
            StarLine().padding(.horizontal, 20).padding(.bottom, 10).transition(.opacity)
          }
          composer
        }
        .frame(maxWidth: wide ? 760 : .infinity)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) {
          GeometrySafety.nonNegativeFinite($0.size.height)
        } action: {
          composerHeight = $0
        }
        .padding(.bottom, lift)
      }
    }
    // Read inside the page that ignores the keyboard, so the keyboard never makes it look short.
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { height in
      if GeometrySafety.valueChangedMeaningfully(from: pageHeight, to: height) { pageHeight = height }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .background { KeyboardInsetAnchor(observer: keyboard).ignoresSafeArea() }
    .animation(.easeOut(duration: 0.2), value: isEmpty)
    .animation(.easeOut(duration: 0.2), value: workflow?.entry.id)
  }

  /// In a wide window the greeting and the composer stand together in the middle of the page; the
  /// keyboard takes the composer down to it.
  private var lift: CGFloat {
    guard wide, !keyboard.isVisible, pageHeight > 0 else { return 0 }
    return max(0, (pageHeight - openingHeight - composerHeight) / 2)
  }

  /// What the page shows over the composer: the workflow's steps, why nothing can start yet, or
  /// the greeting while nothing is written.
  @ViewBuilder private var opening: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let workflow, let host {
        TaskSteps(
          entry: workflow.entry, workflow: workflow.workflow, host: host, taskPins: taskPins, first: firstPick,
          notes: taskNotes, choose: { picking = $0 })
      } else if isEmpty || wide || host == nil || noAgent || agentsMissing {
        // A wide page keeps the greeting's room, so the composer stays where it is.
        Group {
          NewSessionHero()
          if let sharedBy = host?.info.sharedBy {
            Text("Runs on \(sharedBy)'s host, signed in with \(sharedBy)'s agent account.")
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .padding(.horizontal, 16)
              .padding(.top, -6)
              .padding(.bottom, 10)
          }
        }
        .opacity(isEmpty ? 1 : 0)
        .accessibilityHidden(!isEmpty)
        if host == nil {
          AwayComputers(hosts: place.map { hosts.isEmpty ? paired : [$0] } ?? [])
        } else if agentsMissing, let notice = host.flatMap({ ListGapNotice($0, of: [.agents]) }) {
          notice
        } else if let host, noAgent {
          AgentGuide(host: host) { app.open($0) }
        } else {
          PickUpList().opacity(isEmpty ? 1 : 0).accessibilityHidden(!isEmpty).disabled(!isEmpty)
        }
      }
    }
    .padding(.bottom, 12)
  }

  /// What the page keeps up to date while it is open.
  private func follow(_ page: some View) -> some View {
    follow2(page)
      .onChange(of: place?.id, initial: true) { followHost() }
      .task(id: "\(host?.id ?? "")/\(project ?? "")") { await readBranch() }
      .task(id: startKey) { await followPrepared() }
      .task(id: host?.id) { await library?.follow() }
      .task(id: host?.id) {
        guard let host else { return }
        await HostPlugins.of(host).follow()
      }
      .task(id: mentionFolder) {
        guard let folder = mentionFolder, let host else {
          files.forget()
          return
        }
        await files.follow(host.client, folder: folder, updates: host.updates())
      }
      .onChange(of: mention?.query) { previous, query in
        if let query, let host {
          pluginMentions.search(query, host: host)
          if previous != nil, let folder = mentionFolder { files.queryChanged(host.client, folder: folder) }
        } else {
          pluginMentions.clear()
        }
      }
      .task(id: "\(host?.id ?? "")/\(project ?? "")/\(inWorktree)") {
        guard inWorktree, let host, let project, WorktreeChoice.shared.template(host: host.id, project: project) == nil
        else { return }
        await WorktreeChoice.shared.readTemplate(host.client, host: host.id, project: project)
      }
  }

  private func follow2(_ page: some View) -> some View {
    page
      .onChange(of: options) { applyRoleSuggests() }
      .onChange(of: workflowChoiceSyncKey) { reconcileWorkflowChoice() }
      .onChange(of: workflow?.entry.id, initial: true) { firstToStepAgent() }
      .onChange(of: agents.map(\.id)) { firstToStepAgent() }
      .task { if app.star.shown(app) { await app.star.refresh(app) } }
      .onChange(of: prompt) {
        highlighted = 0
        attachments?.keepMentions(in: prompt)
        keepDraft()
      }
      .onChange(of: drafts?.saved.items) {
        keepDraft()
        finishUploadedShares()
      }
      .task(id: attachments.map(ObjectIdentifier.init)) { await attachments?.confirmRestored() }
      .onChange(of: covered) { _, covered in
        guard !covered else { return }
        keyboard.scheduleReconcileAfterModalDismiss()
        if let next {
          self.next = nil
          Task {
            try? await Task.sleep(for: .milliseconds(60))
            next()
          }
        }
      }
  }

  /// Something is over the page, whose keyboard the page cannot follow.
  private var covered: Bool {
    choosingProject || choosingAgent || choosingWorktree || openingFolder != nil || importingProject != nil
      || editingWorktree != nil || picking != nil || choosingPhotos || takingPhoto || choosingFiles
  }

  private func folderBrowser(_ host: HostModel) -> some View {
    HostFolderBrowser(
      host: host,
      note: Text(
        "The project stays on \(host.displayName) and is not copied to this \(UIDevice.current.model); the agent reads and writes it there."
      )
    ) { path in
      let added = try await host.client.addProject(path)
      choose(project: added.path, on: host)
    }
  }

  // MARK: Where it starts

  private func opened() {
    guard !ready else { return }
    ready = true
    // A share joins the draft left here before, so neither is lost.
    if target.draft.isEmpty || target.shareId != nil {
      restoreDraft()
      keeping = .on
    }
    settle()
    if let id = target.shareId,
      !PendingSharePlanner.canTakeNewSessionShare(shareHostId: target.hostId, holderHostId: holder?.id),
      let shareHost = target.hostId
    {
      // Another computer holds unsent attachments here: keep this share intact until those go.
      deferredShare = (id: id, hostId: shareHost, draft: target.draft)
    } else {
      if !target.draft.isEmpty {
        prompt = prompt.isEmpty ? target.draft : prompt + "\n\n" + target.draft
      }
      if let id = target.shareId { takeOver(share: id) }
    }
    followHost()
    if UIDevice.current.userInterfaceIdiom == .phone, Self.hasRoomForKeyboard { focused = true }
  }

  /// Fills in the computer, project and agent: those asked for, else those of the last session the
  /// user started. Waits for a computer to answer when none is asked for.
  private func settle() {
    guard ready, !settled else { return }
    let last = app.lastSessionPlace
    if hostId == nil {
      hostId = target.hostId ?? last.flatMap { place in hosts.first { $0.id == place.host.id }?.id } ?? hosts.first?.id
    }
    guard let hostId else { return }
    settled = true
    noProject = target.noProject
    if !noProject { projectPath = target.projectPath ?? (last?.host.id == hostId ? last?.projectPath : nil) }
    if let picked = target.agentId ?? (last?.host.id == hostId ? last?.agentId : nil) { agentId = picked }
  }

  /// Takes a project on a computer, or none with nil.
  private func choose(project path: String?, on next: HostModel) {
    if next.id != place?.id { switchHost(to: next) }
    projectPath = path
    noProject = path == nil
  }

  /// Takes another computer: the same agent when it has one, else its first. What was attached
  /// on the computer the page leaves goes; what another one still holds stays there.
  private func switchHost(to next: HostModel) {
    let harness = agent.map(AgentMark.harness)
    if holder == nil {
      drafts?.removeAll()
      drafts = nil
    }
    values = [:]
    picks = [:]
    draftProvider = nil
    role = nil
    roleModel = nil
    roleEffort = nil
    taskPins = [:]
    hostId = next.id
    let theirs = next.agents.menuAgents
    if !theirs.contains(where: { $0.id == agentId }),
      let same = theirs.first(where: { AgentMark.harness($0.id) == harness }) ?? theirs.first
    {
      agentId = same.id
    }
  }

  private func goBack(to owner: HostModel) {
    releaseDeferredShare()
    switchHost(to: owner)
    let last = app.lastSessionPlace
    projectPath = last?.host.id == owner.id ? last?.projectPath : nil
    noProject = false
  }

  private func removeHeld() {
    drafts?.removeAll()
    drafts = nil
    followHost()
  }

  /// A computer this device no longer pairs with takes what it held with it.
  private func dropRemoved() {
    guard drafts?.host?.wasRemoved ?? true else { return }
    drafts = nil
    followHost()
  }

  private func applyDeferredShareIfReady() {
    guard let deferred = deferredShare, deferred.hostId == place?.id else { return }
    deferredShare = nil
    if !deferred.draft.isEmpty {
      prompt = prompt.isEmpty ? deferred.draft : prompt + "\n\n" + deferred.draft
    }
    takeOver(share: deferred.id)
  }

  private func releaseDeferredShare() {
    guard let deferred = deferredShare else { return }
    deferredShare = nil
    app.deferShare(deferred.id)
  }

  private func choose(agent id: String, values chosen: [String: ConfigValue] = [:]) {
    agentId = id
    values = chosen
    picks = chosen
    draftProvider = nil
    role = nil
    roleModel = nil
    roleEffort = nil
  }

  // MARK: The composer

  /// The commands or files matching the word at the caret, right over the composer.
  @ViewBuilder private var suggestions: some View {
    let slash = activeSlash
    let matches = slash.map { SlashQuery.matching(commands, query: $0.query) } ?? []
    if let slash, !matches.isEmpty, let agent {
      SlashRows(
        commands: matches, query: slash.query, highlighted: min(highlighted, matches.count - 1),
        agent: place?.agentName(agent) ?? agent
      ) { pickSlashCommand($0, replacing: slash) }
    } else if let mention {
      let folder = canMentionFiles ? project : nil
      let fileRows = folder.map { _ in files.rows(mention.query, used: []) }
      MentionList(
        rows: fileRows ?? [], loading: folder != nil && files.paths == nil, plugins: pluginMentions.groups
      ) { row in
        if let folder { pickMention(row, at: mention, in: folder) }
      } pickPlugin: { group, item in
        let ref = group.ref(item)
        let (text, at) = mention.replaced(in: prompt, with: ref.word)
        attachments?.attachSurface(.plugin(ref), token: "@" + ref.word)
        prompt = text
        moveCaret = at
      }
      .padding(.horizontal, 8)
      .padding(.bottom, 8)
    }
  }

  /// The same box as in a session. Its row stays while the keyboard is up, because it holds the
  /// project and working copy still to pick.
  private var composer: some View {
    ComposerTray {
      VStack(alignment: .leading, spacing: 10) {
        if let holder {
          heldNotice(holder).padding(.horizontal, 8)
        } else if let drafts, AttachmentTray.shows(drafts) {
          AttachmentTray(attachments: drafts).padding(.horizontal, 8)
        }
        field.padding(.horizontal, 8)
        controls
      }
    } row: {
      tray
    }
    .typing($focused)
    .keyboardAway(while: choosingAgent || choosingProject || choosingWorktree, focused: $focused)
  }

  private func heldNotice(_ owner: HostModel) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("What you attached is still on \(owner.displayName). Send it from there, or remove it.")
        .font(Typography.facts)
        .foregroundStyle(Palette.warning)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) {
        Button("Switch to \(owner.displayName)") { goBack(to: owner) }.buttonStyle(.secondary(.small))
        Button("Remove", action: removeHeld).buttonStyle(.quiet(.small))
      }
      .lineLimit(1)
    }
  }

  private var field: some View {
    let slash = activeSlash
    let matches = slashMatches
    return PlainTextEditor(
      placeholder: workflow == nil ? "Describe a task…" : "What should it build?", text: $prompt,
      lines: pageHeight > 0 && pageHeight < 720 ? 1...4 : 2...6, isFocused: $focused,
      onKey: { key in
        let slash = activeSlash
        let matches = slashMatches
        guard !matches.isEmpty else { return false }
        switch key {
        // The nearest command stands right over the box, so up goes away from it.
        case .keyboardUpArrow: highlighted = min(matches.count - 1, highlighted + 1)
        case .keyboardDownArrow: highlighted = max(0, min(highlighted, matches.count - 1) - 1)
        case .keyboardReturnOrEnter, .keyboardTab:
          pickSlashCommand(matches[min(highlighted, matches.count - 1)], replacing: slash)
        default: return false
        }
        return true
      },
      style: .callout,
      references: SlashQuery.committedTokens(in: prompt, commands: commands, active: slash),
      chips: attachments?.mentionTokens ?? [],
      tinted: matches.isEmpty
        ? mention.map { NSRange(location: $0.start, length: 1 + ($0.query as NSString).length) }
        : slash?.range,
      caret: $caret,
      moveCaret: $moveCaret,
      onPaste: { text in
        workflow == nil && (text as NSString).length > 10_000 && (attachments?.attachPastedText(text) ?? false)
      },
      returnToSend: returnToSend,
      canSubmit: canStart,
      onSubmit: start
    )
    .onChange(of: SlashTriggerInput(text: prompt, caret: caret)) { _, input in
      syncSlashPopover(text: input.text, caret: input.caret)
    }
  }

  /// Plus, the mode, the agent and model, and Send; a workflow stands in place of the mode and model.
  private var controls: some View {
    HStack(spacing: 6) {
      PopButton(items: { plusItems }) { PlusLabel() }
        .buttonStyle(.plain)
        .disabled(host == nil)
        .accessibilityLabel("Add")
      if workflow == nil, let mode {
        ModeButton(mode: mode) { ModeMenu.items(mode) { pick(mode.id, .string($0)) } }.layoutPriority(1)
      }
      Spacer(minLength: 0)
      if let workflow {
        PopButton(items: { workflowItems }) {
          HStack(spacing: 5) {
            Image(icon: .flow).font(Typography.icon(16))
            Text(verbatim: workflow.entry.shownName).fontWeight(.medium).lineLimit(1)
            Image(icon: .chevronDown).font(Typography.icon(14)).foregroundStyle(Palette.threadFaint)
          }
        }
        .buttonStyle(ComposerChipStyle(inset: 10))
        .layoutPriority(2)
      } else if let agent, let place {
        agentButton(agent, on: place)
      } else if noAgent {
        Text("No agent").foregroundStyle(Palette.faint)
      }
      Button(action: start) {
        if starting {
          ProgressView().frame(width: 34, height: 34)
        } else {
          SendFace(face: canStart ? .send : .idle)
        }
      }
      .buttonStyle(.plain)
      .disabled(!canStart)
      .accessibilityLabel(workflow == nil ? "Start session" : "Start task")
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
    .foregroundStyle(Palette.ink)
  }

  private func agentButton(_ agent: String, on place: HostModel) -> some View {
    let provider = effectiveProviderArg(for: agent, on: place)?.view
    let chip = ModelChipLabel(
      host: place, agentId: agent, options: options, provider: provider, role: role?.title,
      hideOfficialModel: provider == nil && place.isOfficialDisabled(for: agent))
    return Button {
      choosingAgent = true
    } label: {
      chip
    }
    .buttonStyle(ComposerChipStyle(open: choosingAgent, inset: 10))
    .layoutPriority(2)
    .accessibilityLabel(chip.words)
    .drawer(isPresented: $choosingAgent) {
      AgentPanel(
        host: place, agentId: agent, options: options, activeProvider: provider, baseProvider: provider,
        set: { pick($0, $1) },
        pickProvider: { pickProvider($0, agent: agent, host: place) },
        choose: { picked, chosen, selection in
          choose(agent: picked, values: chosen)
          if let selection { pickProvider(selection, agent: picked, host: place) }
        },
        roles: HostPlugins.of(place).roles, activeRole: role?.ref, pickRole: chooseRole)
    }
  }

  /// Where it works: the project with its computer is one choice, the working copy the other.
  @ViewBuilder private var tray: some View {
    Group {
      if let place {
        Button {
          choosingProject = true
        } label: {
          HStack(spacing: 6) {
            projectMark(on: place)
            Text(verbatim: project.map(place.projectName) ?? String(localized: "No project"))
              .lineLimit(1)
              .layoutPriority(1)
            if paired.count > 1 {
              HStack(spacing: 4) {
                HostIcon(place.info, size: 14, relativeTo: .footnote)
                Text(verbatim: place.displayName).lineLimit(1)
              }
              .padding(.leading, 4)
            }
            Image(icon: .chevronDown).font(Typography.icon(11)).foregroundStyle(Palette.faint)
          }
          .frame(minHeight: 34)
          .contentShape(Rectangle())
        }
        .disabled(hosts.isEmpty)
        .accessibilityHint("Chooses the project and the computer")
        .drawer(isPresented: $choosingProject) {
          ProjectDrawer(
            hosts: paired, selectedHost: place.id, selectedPath: project,
            hasAttachments: holder == nil && drafts?.isEmpty == false,
            pick: { choose(project: $1, on: $0) },
            openFolder: { host in next = { openingFolder = host } },
            importSessions: chosenProject.map { chosen in { next = { importingProject = chosen } } })
        }
      } else {
        Button {
          app.pairing = PairingStart()
        } label: {
          Label("Add a computer", image: .plus).foregroundStyle(Palette.control).frame(minHeight: 34)
            .contentShape(Rectangle())
        }
      }
      Spacer(minLength: 8)
      if workflow != nil {
        if gitBase != nil { workingCopy(worktree: true, picks: false) }
      } else if let host, let worktreePlace {
        Button {
          choosingWorktree = true
        } label: {
          workingCopy(worktree: inWorktree, picks: true)
        }
        .layoutPriority(1)
        .accessibilityHint("Chooses where it works")
        .drawer(isPresented: $choosingWorktree) {
          WorktreeDrawer(host: host, place: worktreePlace) { project in next = { editingWorktree = project } }
        }
      }
    }
    .buttonStyle(.plain)
    .opacity(host == nil && place != nil ? 0.5 : 1)
  }

  private func workingCopy(worktree: Bool, picks: Bool) -> some View {
    HStack(spacing: 5) {
      if worktree, picks, worktreeHold == .invalid || worktreeHold == .failed {
        Image(icon: .alert).font(Typography.icon(14)).foregroundStyle(Palette.danger)
      } else {
        Image(icon: .branch).font(Typography.icon(14))
      }
      Text(worktree ? "Worktree" : "Local").fixedSize()
      if picks { Image(icon: .chevronDown).font(Typography.icon(11)).foregroundStyle(Palette.faint) }
    }
    .frame(minHeight: 34)
    .contentShape(Rectangle())
  }

  private var chosenProject: Project? { host?.projects.first { $0.path == project } }

  @ViewBuilder private func projectMark(on place: HostModel) -> some View {
    if let project {
      let known = place.projects.first { $0.path == project }
      ProjectIconMark(
        icon: known?.icon, size: 15, fallback: .folder(repo: known?.isRepository ?? (gitBase != nil)),
        relativeTo: .footnote)
    } else {
      Image(icon: .dashed).font(Typography.icon(15)).foregroundStyle(Palette.ink2)
    }
  }

  // MARK: Plus

  private var plusItems: [PopItem] {
    let takes = attachments != nil
    var items: [PopItem] = []
    if workflow == nil {
      items += [
        .tiles([
          .row(String(localized: "Photos"), icon: .image, disabled: !takes) { choosingPhotos = true },
          .row(String(localized: "Camera"), icon: .camera, disabled: !takes || !CameraPicker.isAvailable) {
            takingPhoto = true
          },
          .row(String(localized: "Files"), icon: .file, disabled: !takes) { choosingFiles = true },
        ]),
        .line,
        .row(String(localized: "Mention"), icon: .at, disabled: !canOpenMention, action: startMention),
        .row(String(localized: "Slash commands"), icon: .slash, disabled: commands.isEmpty, action: startCommand),
      ]
    }
    if library != nil, project != nil {
      items.append(.more(String(localized: "Run a workflow"), icon: .flow, workflowRows))
    }
    return items
  }

  /// The computer's workflows, one that waits for approval opening its page to give it.
  private var workflowRows: [PopItem] {
    guard let library, let host else { return [] }
    let chosen = workflow?.entry.id
    var items = WorkflowMenu.entries(from: library.entries).map { entry in
      PopItem.row(
        entry.shownName, icon: .flow, value: entry.block.map(Self.words), warm: entry.block?.waits == true,
        on: entry.id == chosen
      ) {
        if entry.usable, entry.block == nil {
          chooseWorkflow(entry.id)
        } else {
          app.open(.workflow(hostId: host.id, workflowId: entry.id))
        }
      }
    }
    if !library.loaded {
      items.append(.row(String(localized: "Reading the workflows…"), disabled: true) {})
    } else if let error = library.error, library.entries.isEmpty {
      items.append(.row(String(localized: "Couldn't read the workflows: \(error)"), disabled: true) {})
    }
    if !items.isEmpty { items.append(.line) }
    items.append(
      .row(String(localized: "Find more in the Marketplace"), icon: .marketplace) {
        app.open(.marketplace(hostId: host.id, tab: .workflows))
      })
    return items
  }

  /// Why a workflow cannot start a task, in a word.
  private static func words(_ block: WorkflowBlock) -> String {
    switch block {
    case .pending: String(localized: "Needs approval")
    case .changed: String(localized: "Changed")
    case .unreadable, .problems: String(localized: "Has problems")
    case .unavailable: String(localized: "Unavailable")
    }
  }

  /// What the workflow chip opens: another workflow, how thorough it is, its page, or no workflow.
  private var workflowItems: [PopItem] {
    guard let workflow, let host else { return [] }
    return [
      .row(String(localized: "No workflow"), icon: .chat) { chooseWorkflow(nil) },
      .more(String(localized: "Other workflows"), icon: .flow, workflowRows),
      .line,
      .more(
        String(localized: "Pace"), icon: .speed, value: pace.name,
        Pace.allCases.map { option in .row(option.name, on: option == pace) { pace = option } }),
      .row(String(localized: "Open workflow"), icon: .settings) {
        app.open(.workflow(hostId: host.id, workflowId: workflow.entry.id))
      },
    ]
  }

  private func effectiveProviderArg(for agent: String, on host: HostModel) -> SessionProviderArg? {
    if let draftProvider {
      if case .official = draftProvider, host.isOfficialDisabled(for: agent) {
        return host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
      }
      return draftProvider
    }
    return host.defaultProviderView(for: agent).map(SessionProviderArg.provider)
  }

  private func pickProvider(_ selection: ModelMenuProviderSelection, agent: String, host: HostModel) {
    if selection.provider == nil, host.isOfficialDisabled(for: agent) {
      return
    }
    let nextArg: SessionProviderArg =
      if let provider = selection.provider {
        .provider(
          SessionProviderView(
            providerId: provider.id, model: selection.modelId, protocol: selection.protocol))
      } else {
        .official
      }
    draftProvider = nextArg
    if let provider = selection.provider {
      let agentCfg = host.agentProviderConfig(for: agent)
      if agentCfg.bindings.contains(where: { $0.providerId == provider.id }) {
        host.rememberAgentModelSelection(
          agentId: agent, choice: .provider(provider.id, model: selection.modelId))
      }
    } else {
      if let modelOpt = options.first(where: { $0.category == .model }) {
        pick(modelOpt.id, .string(selection.modelId))
      }
      let agentCfg = host.agentProviderConfig(for: agent)
      if !host.isOfficialDisabled(for: agent),
        agentCfg.defaultSelection?.kind == .provider || !agentCfg.bindings.isEmpty
      {
        host.rememberAgentModelSelection(agentId: agent, choice: .official(model: selection.modelId))
      }
    }
    if let preparedId = preparedSession?.id {
      let nextView = nextArg.view
      Task {
        _ = try? await host.client.setSessionProvider(preparedId, provider: nextView, sameProtocol: false)
      }
    }
  }

  // MARK: Slash & Mention Actions

  /// Slash commands matching the active slash word at the caret.
  private var slashMatches: [SlashCommand] {
    guard let slash = activeSlash else { return [] }
    return SlashQuery.matching(commands, query: slash.query)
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

  private func pickSlashCommand(_ command: SlashCommand, replacing slash: SlashQuery?) {
    let insertedStart: Int
    let next: (text: String, caret: Int)
    if let slash {
      insertedStart = slash.start
      next = slash.replaced(in: prompt, with: command.name)
    } else {
      let inserted = SlashQuery.insertCommand(command.name, in: prompt, at: caret)
      insertedStart = max(0, inserted.caret - (command.name as NSString).length - 2)
      next = inserted
    }
    completedSlash = CompletedSlash(start: insertedStart, name: command.name)
    slashPopover = SlashPopoverState(text: next.text, caret: next.caret, activeStart: nil)
    highlighted = 0
    prompt = next.text
    caret = next.caret
    moveCaret = next.caret
    focused = true
  }

  private func startCommand() {
    let (text, at) = SlashQuery.insert(in: prompt, at: caret)
    completedSlash = nil
    highlighted = 0
    slashPopover = SlashPopoverState(
      text: text,
      caret: at,
      activeStart: SlashQuery.at(text, caret: at)?.start
    )
    prompt = text
    caret = at
    moveCaret = at
    focused = true
  }

  private func startMention() {
    let (text, at) = MentionQuery.insert(in: prompt, at: caret)
    prompt = text
    moveCaret = at
    focused = true
  }

  private func pickMention(_ row: MentionRow, at query: MentionQuery, in folder: String) {
    let name = attachments?.mentionName(for: row) ?? row.name
    let (text, at) = query.replaced(in: prompt, with: name)
    attachments?.attachMention(projectPath: folder, path: row.path, folder: row.folder, token: "@" + name)
    prompt = text
    moveCaret = at
  }

  /// A phone on its side has no room for the page beside the keyboard.
  private static var hasRoomForKeyboard: Bool {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let height = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.coordinateSpace.bounds
      .height
    return (height ?? 0) == 0 || (height ?? 0) >= 500
  }

  /// "~/code/habit-tracker" for a path in the home folder.
  static func shortPath(_ path: String) -> String {
    for prefix in ["/Users/", "/home/"] where path.hasPrefix(prefix) {
      let rest = path.dropFirst(prefix.count)
      guard let slash = rest.firstIndex(of: "/") else { return "~" }
      return "~" + rest[slash...]
    }
    return path
  }

  // MARK: The prepared session

  private func followPrepared() async {
    guard let host, let agent else { return }
    let key = startKey
    let project = project
    setting = []
    host.claimPrepared(key)
    defer { host.releasePrepared(key) }
    let updates = host.updates()
    await openPrepared(on: host, agent: agent, project: project, key: key)
    for await update in updates {
      if case .connected = update { await openPrepared(on: host, agent: agent, project: project, key: key) }
    }
  }

  private func openPrepared(on host: HostModel, agent: String, project: String?, key: String) async {
    let sent = values
    let providerArg = effectiveProviderArg(for: agent, on: host)
    let opening = Task {
      try? await host.client.prepareSession(
        agentId: agent, projectPath: project, options: sent, provider: providerArg)
    }
    guard let summary = await opening.value else { return }
    guard key == startKey, !Task.isCancelled else {
      if !host.preparedClaimedByOthers(key) { try? await host.client.discardSession(summary.id) }
      return
    }
    host.hold(prepared: summary, for: key)
    preparedFor = key
    for (id, value) in values {
      if sent[id] == value { values[id] = nil } else { set(id, value, on: summary.id, host: host) }
    }
  }

  private func chooseRole(_ picked: KettuRole) {
    role = picked
    roleModel = picked.suggests.model
    roleEffort = picked.suggests.effort
    if let wanted = picked.suggests.agent,
      let found = agents.first(where: { $0.id == wanted })
        ?? agents.first(where: { AgentMark.harness($0.id) == wanted })
    {
      if found.id != agent {
        agentId = found.id
        values = [:]
        picks = [:]
        draftProvider = nil
      }
    }
    applyRoleSuggests()
  }

  private func applyRoleSuggests() {
    // A provider's level shows before the agent's own options are known.
    guard role != nil, options.contains(where: { $0.category != .thoughtLevel }) else { return }
    if let wanted = roleModel {
      roleModel = nil
      if let host, let agent, host.isOfficialDisabled(for: agent) {
        // Official models are disabled for this agent; keep the bound provider instead of applying an official model.
      } else if let model = options.first(where: { $0.category == .model }),
        let value = RoleSuggests.choice(wanted, in: model)
      {
        pick(model.id, .string(value), byUser: false)
        return
      }
    }
    if let wanted = roleEffort {
      roleEffort = nil
      if let effort = options.first(where: { $0.category == .thoughtLevel && !$0.isBoolean }),
        let value = RoleSuggests.choice(wanted, in: effort)
      {
        pick(effort.id, .string(value), byUser: false)
      }
    }
  }

  /// `byUser` is false for what a role suggests, which can come at any time after the role was picked.
  private func pick(_ id: String, _ value: ConfigValue, byUser: Bool = true) {
    if byUser { picks[id] = value }
    let isModel = options.first(where: { $0.id == id })?.category == .model
    values[id] = value
    if isModel,
      case .string(let modelValue) = value,
      let known = host?.agentOptions.first(where: { $0.agentId == agent }),
      known.hasNoLevels(for: modelValue)
    {
      for levelId in known.thoughtLevelIds { values[levelId] = nil }
    }
    if let host, let session = preparedSession { set(id, value, on: session.id, host: host) }
  }

  private func set(_ id: String, _ value: ConfigValue, on sessionId: String, host: HostModel) {
    let sending = Task {
      do {
        try await host.client.setConfigOption(sessionId, optionId: id, value: value)
        return true
      } catch { return false }
    }
    setting.append(Task { _ = await sending.value })
    Task {
      // The prepared session with the value most often comes before the answer, but can wait behind
      // it on the relay; until it is here the pick stays, or the old value would show in between.
      if await sending.value {
        for _ in 0..<30 where !holds(id, value, sessionId) { try? await Task.sleep(for: .milliseconds(100)) }
      }
      if values[id] == value, preparedSession?.id == sessionId { values[id] = nil }
    }
  }

  /// Whether the prepared session shows the option at the value.
  private func holds(_ id: String, _ value: ConfigValue, _ sessionId: String) -> Bool {
    guard let session = preparedSession, session.id == sessionId else { return true }
    return session.prepared?.config.first { $0.id == id }?.value == value
  }

  // MARK: Start

  private func readBranch() async {
    gitStatus = nil
    gitBase = nil
    guard let host, let project else { return }
    let watch = GitWatch(client: host.client, projectPath: project)
    let updates = host.updates()
    defer { Task { try? await watch.stop() } }
    if let status = try? await watch.status() { show(status) }
    for await update in updates {
      if let status = try? await watch.status(after: update) { show(status) }
    }
  }

  private func show(_ status: GitStatus) {
    gitStatus = status
    gitBase = status.repo != nil && status.head.oid != nil ? status.head.branch ?? status.head.oid : nil
  }

  private var canStart: Bool {
    guard !starting, holder == nil, host != nil, agent != nil else { return false }
    let hasText = !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let attached = attachments.map { !$0.isEmpty } ?? false
    if workflow != nil { return hasText && !attached && !firstOff }
    return (hasText || attached) && (attachments?.isReady ?? true) && worktreeHold == nil
  }

  private var worktreeHold: WorktreeChoice.Hold? {
    guard inWorktree, let host, let project else { return nil }
    return WorktreeChoice.shared.hold(host: host.id, project: project)
  }

  /// Saves a share's text in New session's draft, after which the share does not open again; its
  /// files stay with it until the draft holds them.
  private func takeOver(share id: UUID) {
    keepDraft()
    Task {
      await app.draftStore.flushAndWait()
      PendingShareStore.appGroup?.markOpened(id, textPlaced: true)
    }
  }

  private func restoreDraft() {
    guard let saved = app.draftStore.newSessionDraft() else { return }
    prompt = saved.draft.text
    guard !saved.draft.items.isEmpty, let owner = saved.hostId.flatMap(app.host) else { return }
    let restored = DraftAttachments(host: owner, kept: true)
    restored.restore(saved.draft)
    drafts = restored
    // Asked for on another computer, the page shows that one and the attachments wait on theirs.
    hostId = target.hostId ?? owner.id
    restored.addNewSessionShares(opening: owner.id == target.hostId ? target.shareId : nil)
  }

  /// The local copies of uploaded shares go once the draft holding them is on disk.
  private func finishUploadedShares() {
    guard let drafts, !drafts.uploadedShares.isEmpty else { return }
    let uploaded = drafts.uploadedShares
    Task {
      await app.draftStore.flushAndWait()
      drafts.finishShares(uploaded)
    }
  }

  private func keepDraft() {
    switch keeping {
    case .sent: return
    case .notYet:
      guard prompt != target.draft || !(drafts?.isEmpty ?? true) else { return }
      keeping = .on
    case .on: break
    }
    let items = drafts?.saved.items ?? []
    app.draftStore.saveNewSession(
      SessionDraft(text: prompt, items: items), on: items.isEmpty ? nil : drafts?.host?.id)
  }

  private func followHost() {
    guard ready, let place, drafts?.host !== place, drafts?.isEmpty ?? true || drafts?.host == nil else { return }
    let made = DraftAttachments(host: place, kept: true)
    drafts = made
    made.addNewSessionShares(opening: place.id == target.hostId ? target.shareId : nil)
    applyDeferredShareIfReady()
  }

  private func start() {
    if let workflow {
      startTask(workflow.entry)
      return
    }
    guard canStart, let host, let agent else { return }
    let projectPath = project
    starting = true
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachments = attachments
    let content: [UserContent] = (text.isEmpty ? [] : [.text(text)]) + (attachments?.content ?? [])
    let config = options
    let waiting = setting
    let picked = SessionStart.Picks(
      options: picks, provider: draftProvider,
      base: projectPath.flatMap { WorktreeChoice.shared.base(host: host.id, project: $0) })
    let worktree = projectPath.flatMap { path in
      gitStatus == nil || worktreePlace != nil
        ? WorktreeChoice.shared.request(host: host.id, project: path, current: worktreePlace?.current) : nil
    }
    Task {
      defer { starting = false }
      for task in waiting { await task.value }
      do {
        let providerArg = effectiveProviderArg(for: agent, on: host)
        let summary = try await SendOnce.shared.startSession(
          SessionStart(
            agentId: agent, projectPath: projectPath, prompt: content, options: options.startValues(picks: values),
            preparedId: preparedSession?.id, worktree: worktree, role: role?.ref, provider: providerArg, picks: picked),
          on: host.id, client: host.client)
        if worktree != nil { WorktreeChoice.shared.slug = nil }
        keeping = .sent
        app.draftStore.saveNewSession(SessionDraft(text: ""), on: nil)
        attachments?.sent()
        host.session(summary.id).started(summary, config: config, prompt: content)
        app.openStarted(SessionRef(hostId: host.id, sessionId: summary.id))
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  // MARK: A task

  private func reconcileWorkflowChoice() {
    guard let host, let project, let library else { return }
    let previous = workflowChoice.chosen(host: host.id, project: project)
    let reconciled = workflowChoice.reconcile(
      host: host.id, project: project, entries: library.entries, loaded: library.loaded, error: library.error)
    if reconciled != previous {
      taskPins = [:]
    }
  }

  private func chooseWorkflow(_ id: String?) {
    guard let host, let project else { return }
    let previous = workflow?.entry.id
    guard workflowChoice.chooseUsable(id, host: host.id, project: project, entries: library?.entries ?? []) else {
      return
    }
    if id != previous { taskPins = [:] }
  }

  private var firstPick: StepPick? { agent.map { StepPicks.of(agentId: $0, options: options) } }

  private var taskNotes: [String] {
    var notes: [String] = []
    if firstOff {
      notes.append(String(localized: "Only Claude Code and Codex agents work on workflow steps: choose one of them."))
    }
    if attachments.map({ !$0.isEmpty }) ?? false {
      notes.append(String(localized: "A task takes text only: remove the attachments to send it."))
    }
    return notes
  }

  private func firstToStepAgent() {
    guard firstOff, let capable = agents.first(where: { StepAgents.canDoSteps($0.id) }) else { return }
    agentId = capable.id
    values = [:]
    picks = [:]
    draftProvider = nil
  }

  private func chose(_ pick: StepPick?, for choice: StepChoice, host: HostModel) {
    guard choice.index > 0 else {
      guard let pick else { return }
      if pick.agentId != agent {
        agentId = pick.agentId
        draftProvider = nil
        values = StepPicks.values(pick, on: host)
        picks = values
      } else {
        for (id, value) in StepPicks.values(pick, on: host) { self.pick(id, value) }
      }
      return
    }
    taskPins[choice.step.id] = pick
  }

  private func stepSheet(_ choice: StepChoice, host: HostModel) -> some View {
    let workflow = workflow?.workflow
    let pinned = self.workflow?.entry.pins[choice.step.id]
    let current = choice.index == 0 ? firstPick : taskPins[choice.step.id] ?? pinned
    return StepPickSheet(
      host: host, step: workflow?.shownName(choice.step.id) ?? choice.step.name, current: current,
      allowsAuto: choice.index > 0 && pinned == nil,
      autoNote: String(localized: "Picked by the agent that hands off to it, when it starts"),
      reviews: choice.step.reviewOf.map { workflow?.shownName($0) ?? $0 }
    ) { pick in
      chose(pick, for: choice, host: host)
    }
  }

  private func startTask(_ entry: WorkflowEntry) {
    guard entry.usable, let host, let agent, let project else { return }
    starting = true
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let start = TaskStart(
      projectPath: project, workflowId: entry.id, text: text, pace: pace, agentId: agent,
      options: options.filter { $0.category != .mode }.startValues(picks: values),
      pins: taskPins.isEmpty ? nil : taskPins, worktree: gitBase.map { TaskStart.Worktree(base: $0, branch: nil) })
    let waiting = setting
    Task {
      defer { starting = false }
      for task in waiting { await task.value }
      do {
        let view = try await host.client.startTask(start)
        prompt = ""
        pace = .balanced
        taskPins = [:]
        app.openStarted(TaskRef(hostId: host.id, taskId: view.id))
      } catch {
        failure = error.localizedDescription
      }
    }
  }
}

extension AppModel {
  /// Where the latest session the user started runs: its computer, project and agent, which New
  /// session starts from.
  var lastSessionPlace: (host: HostModel, projectPath: String?, agentId: String)? {
    let latest = hosts.flatMap { host in host.visibleSessions.filter { $0.origin == .user }.map { (host, $0) } }
      .max { $0.1.createdAt < $1.1.createdAt }
    guard let (host, summary) = latest else { return nil }
    return (host, summary.scratch ? nil : summary.projectPath, summary.agentId)
  }
}

/// The computers that are away, in place of the latest sessions: since when, and that what is
/// written stays here until one answers.
private struct AwayComputers: View {
  let hosts: [HostModel]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if hosts.isEmpty {
        PlainHead(Text("Add a computer to start a session"))
      }
      ForEach(hosts) { host in
        HStack(spacing: 10) {
          HostIcon(host.info, size: 18, relativeTo: .callout).foregroundStyle(Palette.ink).frame(width: 20)
          TimelineView(.periodic(from: .now, by: 30)) { _ in
            VStack(alignment: .leading, spacing: 1) {
              name(host).font(Typography.scaled(16, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink)
              note(host).font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(host.needsKettuUpdate ? Palette.warning : Palette.ink3)
            }
          }
          Spacer(minLength: 6)
          Button("Retry") { host.retry() }.buttonStyle(.secondary(.small, pill: true))
        }
        .frame(minHeight: 56)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
      }
    }
  }

  private func name(_ host: HostModel) -> Text {
    switch host.signal {
    case .connecting, .reconnecting: Text("Connecting to \(host.displayName)…")
    default: Text("\(host.displayName) is offline")
    }
  }

  private func note(_ host: HostModel) -> Text {
    if host.needsKettuUpdate { return Text("Update Tutti on this computer to connect") }
    let since: Date? = if case .hostOffline(let date?) = host.state { date } else { host.cachedAt }
    guard let since, host.signal == .offline else { return Text("What you write here is kept.") }
    return Text("Since \(HostModel.seen(since)). What you write here is kept.")
  }
}

/// The agent's commands matching what is typed after a slash, over the composer with the nearest
/// match right above it.
private struct SlashRows: View {
  let commands: [SlashCommand]
  let query: String
  let highlighted: Int
  /// The agent whose commands are the ones with no source.
  let agent: String
  let pick: (SlashCommand) -> Void

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        ForEach(Array(commands.enumerated().reversed()), id: \.element.name) { index, command in
          Button {
            pick(command)
          } label: {
            HStack(spacing: 8) {
              name(command.name).font(Typography.scaled(16, .medium, relativeTo: .callout)).lineLimit(1)
                .layoutPriority(1)
              Text(verbatim: command.description).font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3).lineLimit(1)
              Spacer(minLength: 4)
              source(command).font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.faint)
                .lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 44)
            .background(index == highlighted && highlighted > 0 ? Palette.subtle : .clear)
            .contentShape(Rectangle())
          }
          .buttonStyle(RowPressStyle())
          .accessibilityLabel(Text(verbatim: "/\(command.name)"))
          .accessibilityHint(Text(verbatim: command.description))
        }
      }
    }
    .defaultScrollAnchor(.bottom)
    .scrollBounceBehavior(.basedOnSize)
    .scrollIndicators(.hidden)
    .frame(maxHeight: 264)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.bottom, 6)
  }

  private func source(_ command: SlashCommand) -> Text {
    switch command.source {
    case .plugin(_, _, let title)?: Text(verbatim: title)
    case .user?: Text("Yours")
    case .kettu?: Text(verbatim: "Tutti")
    case nil: Text(verbatim: agent)
    }
  }

  /// The name after its slash, the typed part in the accent color where it is a prefix.
  private func name(_ name: String) -> Text {
    let matched = name.lowercased().hasPrefix(query.lowercased()) ? query.count : 0
    let typed = Text(verbatim: "/" + name.prefix(matched)).foregroundStyle(Palette.control)
    return Text("\(typed)\(Text(verbatim: String(name.dropFirst(matched))).foregroundStyle(Palette.ink))")
  }
}
