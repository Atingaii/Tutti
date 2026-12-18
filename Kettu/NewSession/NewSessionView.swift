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
  var files: [SharedFile] = []

  static func == (a: NewSessionTarget, b: NewSessionTarget) -> Bool { a.id == b.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Top-level mode of New session: a single agent Session or a multi-step Workflow task.
enum NewSessionKind: Hashable {
  case session, workflow
}

/// New session (v21 block-based layout):
/// - Top segmented toggle: Session | Workflow
/// - Compact inline fox + serif greeting
/// - Pick up where you left off (horizontal cards across all paired computers)
/// - Computer capsules (hidden with 1 computer; 2–4 inline; 5+ top 3 + "All N ›")
/// - Project card (Project + Working directory) with inline explanation on computer switch
/// - Agent grid (1 full width, 2–4 two-column, 5+ top 4 + "All N ›") with inline switch note
/// - Streamlined composer with +, @ Mention, / Slash commands, Permission mode, Model · Effort, Send
struct NewSessionView: View {
  let target: NewSessionTarget
  /// Pushed on a stack, which gives it its bar and the way back; else it brings its own.
  var pushed = false
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(ComposerPreferences.returnToSendKey) private var returnToSend = false
  @AppStorage(AppLock.fullAccessKey) private var beforeFullAccess = false

  @State private var prompt = ""
  @State private var hostId: String?
  @State private var projectPath: String?
  /// No project: the session runs in a scratch folder of its own, as on a host with no projects yet.
  @State private var noProject = false
  /// True after switching to a computer that does not have the previous project.
  @State private var projectNeedsChoice = false
  @State private var projectSwitchNote: String?
  @State private var agentId = "claude-code"
  /// True after switching to a computer that does not have the previous agent.
  @State private var agentNeedsChoice = false
  @State private var agentSwitchNote: String?
  /// The role the session starts as, and the model and effort it suggested that are still to set.
  @State private var role: KettuRole?
  @State private var roleModel: String?
  @State private var roleEffort: String?
  @State private var values: [String: ConfigValue] = [:]
  /// Explicit provider selection for this new session draft (nil uses the agent's default).
  @State private var draftProvider: SessionProviderArg? = nil
  /// What the host's prepared session was opened for; its options show while that is still shown.
  @State private var preparedFor: String?
  /// The picks on their way to the prepared session, which the first message waits for.
  @State private var setting: [Task<Void, Never>] = []
  @State private var starting = false
  @State private var failure: String?
  @State private var focused = false
  /// Floating composer card open on compact screens (mode or model); iPad uses popovers.
  @State private var card: Card?
  @State private var area: CGRect = .zero
  @State private var controlTop: CGFloat = 0
  @State private var safeTop: CGFloat?
  @State private var pageHeight: CGFloat = 0
  @State private var keyboard = KeyboardInsetObserver()
  /// The pictures and files for the first message, added on the host they were picked for.
  @State private var drafts: DraftAttachments?
  /// Whether the box is kept on this device as New session's draft.
  @State private var keeping = Keeping.notYet
  @State private var sharedAdded = false
  @State private var choosingPhotos = false
  @State private var takingPhoto = false
  @State private var choosingFiles = false
  /// `@` mention and `/` slash command state for New session's composer.
  @State private var caret = 0
  @State private var moveCaret: Int?
  @State private var highlighted = 0
  @State private var files = MentionFiles()
  @State private var pluginMentions = PluginMentionSearch()
  /// Session vs Workflow mode and per-project workflow choice.
  @State private var kind = NewSessionKind.session
  @State private var workflowChoice = WorkflowChoice()
  @State private var pace = Pace.balanced
  /// Who does steps of the task being written, for this task only, by step id.
  @State private var taskPins: [String: StepPick] = [:]
  /// Where the project's checkout is: its branch, or a detached commit; nil outside Git.
  @State private var gitBase: String?
  /// The project's repository as last read, which the worktree choice cuts from.
  @State private var gitStatus: GitStatus?
  /// Sheets / popovers for v21 pickers.
  @State private var choosingComputer = false
  @State private var choosingProject = false
  @State private var choosingAgent = false
  @State private var choosingWorktree = false
  @State private var choosingWorkflow = false
  @State private var choosingModePopover = false
  @State private var choosingModelPopover = false
  @State private var openingFolder = false
  @State private var importingProject: Project?
  @State private var picking: StepChoice?
  /// A page opened from the page's menus, over it.
  @State private var route: AppRoute?

  private enum Card { case model, mode }
  private enum Keeping { case notYet, on, sent }

  private var regular: Bool { sizeClass == .regular }
  private var hosts: [HostModel] { app.hosts.filter { $0.state.isConnected } }
  /// The hosts this device is paired with, in Home's `hostOrder`.
  private var paired: [HostModel] { app.hosts.filter { !$0.wasRemoved } }
  private var host: HostModel? { hosts.first { $0.id == hostId } ?? hosts.first }
  /// The active project path, nil when No project or waiting for the user to choose after a host switch.
  private var project: String? {
    guard !noProject, !projectNeedsChoice else { return nil }
    return projectPath ?? host?.projects.first?.path
  }
  private var agents: [AgentStatus] { host?.agents.menuAgents ?? [] }
  /// The selected agent id, nil while waiting for the user to pick after a host switch or when none exist.
  private var agent: String? {
    guard !agentNeedsChoice else { return nil }
    return agents.contains { $0.id == agentId } ? agentId : agents.first?.id
  }
  /// The draft's attachments while their host is the one the session starts on.
  private var attachments: DraftAttachments? { drafts?.host === host ? drafts : nil }
  /// The computer, agent and folder the session would start with.
  private var startKey: String { "\(host?.id ?? "")\n\(agent ?? "")\n\(project ?? "")" }
  /// The host's prepared session, once it answered for what the page shows.
  private var preparedSession: SessionSummary? {
    guard preparedFor == startKey, let held = host?.prepared, held.agentId == agent else { return nil }
    return held
  }
  /// The agent's options at the values picked here.
  private var options: [ConfigOption] {
    let known = host?.agentOptions.first { $0.agentId == agent }
    if let config = preparedSession?.prepared?.config {
      return config.showing(picks: values, levels: known?.levels ?? [:], noLevels: known?.noLevels ?? [])
    }
    return known?.startConfig(picks: values) ?? []
  }
  private var mode: ConfigOption? { options.first { $0.category == .mode } }
  private var library: WorkflowLibrary? { host.map(WorkflowLibrary.of) }
  /// The workflow the message starts a task through when Workflow mode is active.
  private var workflow: (entry: WorkflowEntry, workflow: Workflow)? {
    guard kind == .workflow, let host, let project else { return nil }
    let rememberedId = workflowChoice.chosen(host: host.id, project: project)
    if let id = rememberedId, let entry = library?.entry(id), entry.block == nil, let wf = entry.workflow {
      return (entry, wf)
    }
    if let first = library?.entries.first(where: { $0.block == nil && $0.workflow != nil }),
      let wf = first.workflow
    {
      return (first, wf)
    }
    return nil
  }
  /// The project's checkout while it can have a worktree.
  private var worktreePlace: WorktreePlace? {
    guard kind == .session, let host, let project, let gitStatus, gitStatus.projectPath == project,
      gitStatus.repo != nil, gitStatus.head.oid != nil
    else { return nil }
    return WorktreePlace(host: host.id, project: project, status: gitStatus)
  }

  /// The project's next session starts in a new worktree.
  private var inWorktree: Bool {
    guard kind == .session, let host, let project else { return false }
    return WorktreeChoice.shared.inWorktree(host: host.id, project: project)
  }

  /// The first step goes to the agent the page shows, which must be one that works on steps.
  private var firstOff: Bool {
    guard let workflow, workflow.workflow.steps.first?.by == .agent else { return false }
    return !(agent.map(StepAgents.canDoSteps) ?? false)
  }

  /// The chosen computer has no agent to start with, so the install guide shows.
  private var noAgent: Bool { host != nil && agents.isEmpty && kind == .session }

  // MARK: Slash commands & @ Mentions

  /// Prepared session slash commands merged with Kettu, plugin, and user commands.
  private var commands: [SlashCommand] {
    guard let host else { return [] }
    return (preparedSession?.prepared?.commands ?? []).merged(withKettu: HostPlugins.of(host).commands)
  }

  /// Highlighted leading `/command` token in the draft.
  private var leadingCommand: [String] {
    guard kind == .session, prompt.hasPrefix("/") else { return [] }
    let word = String(prompt.dropFirst().prefix { !$0.isWhitespace })
    return commands.contains { $0.name == word } && prompt.count > word.count + 1 ? ["/" + word] : []
  }

  /// Slash commands matching a draft that begins with `/`.
  private var slashMatches: [SlashCommand] {
    guard kind == .session, prompt.hasPrefix("/"), !prompt.contains(where: \.isWhitespace) else { return [] }
    let query = prompt.dropFirst().lowercased()
    let all = commands
    let prefix = all.filter { $0.name.lowercased().hasPrefix(query) }
    let inside = all.filter {
      !$0.name.lowercased().hasPrefix(query) && $0.name.lowercased().contains(query)
    }
    return prefix + inside
  }

  private var canMentionFiles: Bool {
    project != nil && (attachments?.canMention ?? false)
  }

  private var canOpenMention: Bool {
    guard kind == .session, let host, host.state.isConnected else { return false }
    return canMentionFiles || !HostPlugins.of(host).mentionSources.isEmpty
  }

  private var mention: MentionQuery? {
    guard focused, canOpenMention else { return nil }
    return MentionQuery.at(prompt, caret: caret)
  }

  private var mentionFolder: String? {
    mention != nil && canMentionFiles ? project : nil
  }

  private var mentionAction: (() -> Void)? {
    guard canOpenMention else { return nil }
    return startMention
  }

  private var commandAction: (() -> Void)? {
    guard kind == .session, !commands.isEmpty else { return nil }
    return startCommand
  }

  var body: some View {
    Group {
      if pushed {
        page
      } else {
        NavigationStack {
          page.toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Close", image: .close) { dismiss() }
            }
          }
        }
      }
    }
    .alert(
      kind == .session ? "Couldn't start the session" : "Couldn't start the task",
      isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
    .attachmentPickers(attachments, photos: $choosingPhotos, camera: $takingPhoto, files: $choosingFiles)
    .onAppear {
      if keeping == .notYet, target.draft.isEmpty, target.files.isEmpty {
        restoreDraft()
        keeping = .on
      }
      if prompt.isEmpty { prompt = target.draft }
      let last = app.lastSessionPlace
      if hostId == nil {
        hostId =
          target.hostId ?? last.flatMap { place in hosts.contains { $0.id == place.host.id } ? place.host.id : nil }
          ?? hosts.first?.id
      }
      if projectPath == nil && !projectNeedsChoice {
        if target.noProject { noProject = true }
        projectPath =
          target.projectPath
          ?? (last?.host.id == hostId ? last?.projectPath : nil) ?? host?.projects.first?.path
        if projectPath == nil && !target.noProject && host?.projects.isEmpty == true {
          noProject = true
        }
      }
      if let picked = target.agentId {
        agentId = picked
      } else if let last, last.host.id == hostId {
        agentId = last.agentId
      }
      // Restore remembered Workflow mode for this project when present.
      if let host, let project, workflowChoice.chosen(host: host.id, project: project) != nil {
        kind = .workflow
      }
      if !pushed, Self.hasRoomForInitialKeyboard { focused = true }
    }
    .onChange(of: host?.id, initial: true) { followHost() }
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
        if previous != nil, let folder = mentionFolder {
          files.queryChanged(host.client, folder: folder)
        }
      } else {
        pluginMentions.clear()
      }
    }
    .onChange(of: options) { applyRoleSuggests() }
    .onChange(of: workflow?.entry.id, initial: true) { firstToStepAgent() }
    .onChange(of: agents.map(\.id)) { firstToStepAgent() }
    .sheet(item: $picking) { choice in
      if let host { stepSheet(choice, host: host) }
    }
    .sheet(isPresented: $choosingWorkflow) {
      if let host, let library {
        WorkflowSheet(
          library: library, chosen: workflow?.entry.id, pace: $pace, choose: chooseWorkflow,
          open: { route = .workflow(hostId: host.id, workflowId: $0) },
          findMore: { route = .marketplace(hostId: host.id, tab: .workflows) })
      }
    }
    .sheet(isPresented: $openingFolder) {
      if let host {
        HostFolderBrowser(
          host: host,
          note: Text(
            "The project stays on \(host.displayName) and is not copied to this \(UIDevice.current.model); the agent reads and writes it there."
          )
        ) { path in
          let added = try await host.client.addProject(path)
          projectPath = added.path
          noProject = false
          projectNeedsChoice = false
          projectSwitchNote = nil
        }
      }
    }
    .sheet(item: $importingProject) { item in
      if let host {
        ImportSessionsSheet(host: host, project: item)
      }
    }
    .task(id: "\(host?.id ?? "")/\(project ?? "")/\(inWorktree)") {
      guard inWorktree, let host, let project, WorktreeChoice.shared.template(host: host.id, project: project) == nil
      else { return }
      await WorktreeChoice.shared.readTemplate(host.client, host: host.id, project: project)
    }
  }

  private var page: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        if kind == .workflow, let host {
          workflowBody(host: host)
        } else {
          sessionBody
        }
      }
      .frame(maxWidth: regular ? 680 : .infinity, alignment: .leading)
      .frame(maxWidth: .infinity)
      .padding(.bottom, 28)
    }
    .scrollDismissesKeyboard(.immediately)
    .onScrollPhaseChange { oldPhase, phase in
      if oldPhase != .interacting && phase == .interacting {
        keyboard.dismissKeyboard()
      }
      if phase == .idle { keyboard.reconcileIfNeeded() }
    }
    .listGround()
    .allowsHitTesting(card == nil)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      KeyboardSafeBottomBar(observer: keyboard) {
        VStack(spacing: 10) {
          if let host, noAgent {
            AgentGuide(host: host) { route = $0 }
          } else if app.star.shown(app) && prompt.isEmpty && (attachments?.isEmpty ?? true) {
            StarLine()
              .padding(.horizontal, 20)
              .transition(.opacity.combined(with: .offset(y: 4)))
          }
          composer
            .frame(maxWidth: regular ? 720 : .infinity)
        }
        .frame(maxWidth: .infinity)
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .onGeometryChange(for: CGFloat.self) {
      GeometrySafety.nonNegativeFinite($0.size.height)
    } action: { height in
      if GeometrySafety.valueChangedMeaningfully(from: pageHeight, to: height) {
        pageHeight = height
      }
    }
    .background { KeyboardInsetAnchor(observer: keyboard).ignoresSafeArea() }
    .navigationTitle("New session")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if host != nil {
        ToolbarItem(placement: .principal) {
          kindToggle
        }
      }
    }
    .measureMenuSafeTop($safeTop)
    .navigationDestination(item: $route) { RouteView(route: $0) }
    .onChange(of: route) { _, next in if next != nil { card = nil } }
    .onChange(of: openingFolder) { wasOpen, open in
      if open { card = nil } else if wasOpen { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingWorktree) { wasOpen, open in
      if open { card = nil } else if wasOpen { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingWorkflow) { wasOpen, open in
      if open { card = nil } else if wasOpen { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingComputer) { wasOpen, open in
      if open { card = nil } else if wasOpen { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingProject) { wasOpen, open in
      if open { card = nil } else if wasOpen { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingAgent) { wasOpen, open in
      if open { card = nil } else if wasOpen { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingPhotos) { wasOpen, open in
      if wasOpen && !open { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: takingPhoto) { wasOpen, open in
      if wasOpen && !open { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onChange(of: choosingFiles) { wasOpen, open in
      if wasOpen && !open { keyboard.scheduleReconcileAfterModalDismiss() }
    }
    .onDisappear { card = nil }
    .animation(.easeOut(duration: 0.2), value: kind)
    .task { if app.star.shown(app) { await app.star.refresh(app) } }
    .onChange(of: prompt) {
      highlighted = 0
      attachments?.keepMentions(in: prompt)
      keepDraft()
    }
    .onChange(of: drafts?.saved.items) { keepDraft() }
    .task(id: attachments.map(ObjectIdentifier.init)) { await attachments?.confirmRestored() }
  }

  // MARK: Top Segmented Control

  private var kindToggle: some View {
    Segmented(
      selection: Binding(
        get: { kind },
        set: { next in switchKind(to: next) }
      ),
      options: [NewSessionKind.session, NewSessionKind.workflow],
      small: true
    ) { option in
      switch option {
      case .session: Text("Session")
      case .workflow: Text("Workflow")
      }
    }
    .frame(width: 186)
    .accessibilityLabel("Session type")
  }

  private func switchKind(to next: NewSessionKind) {
    guard next != kind else { return }
    card = nil
    kind = next
    guard let host else { return }
    if next == .session {
      if let project { workflowChoice.choose(nil, host: host.id, project: project) }
    } else if let project {
      if workflowChoice.chosen(host: host.id, project: project) == nil {
        if let first = library?.entries.first(where: { $0.block == nil && $0.workflow != nil }) {
          workflowChoice.choose(first.id, host: host.id, project: project)
        } else {
          choosingWorkflow = true
        }
      }
      firstToStepAgent()
    }
  }

  // MARK: Block Bodies

  @ViewBuilder private var sessionBody: some View {
    NewSessionHero()
    if let host, let sharedBy = host.info.sharedBy {
      Text("Runs on \(sharedBy)'s host, signed in with \(sharedBy)'s agent account.")
        .font(Typography.facts)
        .foregroundStyle(Palette.ink3)
        .padding(.horizontal, 18)
        .padding(.top, -10)
    }
    if hosts.isEmpty {
      noHost
    } else if let host {
      PickUpList(onOpen: pushed ? nil : { dismiss() })
      computerBlock
      projectBlock(host: host, workflowMode: false)
      agentBlock(host: host)
    }
  }

  @ViewBuilder private func workflowBody(host: HostModel) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      computerBlock
      projectBlock(host: host, workflowMode: true)
      if project == nil || projectNeedsChoice {
        Text("Choose a project above to run a workflow.")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 20)
      } else {
        NewSessionWorkflowBlock(
          entry: workflow?.entry,
          workflow: workflow?.workflow,
          onChoose: { choosingWorkflow = true }
        )
        if let workflow {
          TaskSteps(
            entry: workflow.entry, workflow: workflow.workflow, host: host, base: gitBase, pace: $pace,
            taskPins: taskPins, first: firstPick, notes: taskNotes, showIntro: false,
            choose: { picking = $0 },
            pinEvery: { route = .workflow(hostId: host.id, workflowId: workflow.entry.id) }
          )
        }
      }
    }
    .padding(.top, 12)
  }

  private var computerBlock: some View {
    NewSessionComputerBlock(
      paired: paired,
      selectedId: host?.id,
      onSelect: { switchHost(to: $0) },
      onOpenAll: { choosingComputer = true }
    )
    .adaptivePicker(isPresented: $choosingComputer, regular: regular) {
      NewSessionComputerSheet(
        paired: paired,
        selectedId: host?.id,
        onSelect: { switchHost(to: $0) }
      )
    }
  }

  private func projectBlock(host: HostModel, workflowMode: Bool) -> some View {
    NewSessionProjectBlock(
      host: host,
      projectPath: projectPath,
      noProject: noProject,
      projectNeedsChoice: projectNeedsChoice,
      workflowMode: workflowMode,
      gitBase: gitBase,
      worktreePlace: worktreePlace,
      inWorktree: inWorktree,
      switchNote: projectSwitchNote,
      onOpenProject: { choosingProject = true },
      onOpenWorktree: { choosingWorktree = true }
    )
    .adaptivePicker(isPresented: $choosingProject, regular: regular) {
      NewSessionProjectSheet(
        host: host,
        selectedPath: projectPath,
        noProject: noProject,
        projectNeedsChoice: projectNeedsChoice,
        onSelect: { choose(project: $0) },
        onOpenFolder: { openingFolder = true },
        onImportSessions: {
          if let chosen = project.flatMap({ path in host.projects.first { $0.path == path } })
            ?? host.projects.first
          {
            importingProject = chosen
          }
        }
      )
    }
    .adaptivePicker(isPresented: $choosingWorktree, regular: regular) {
      if let worktreePlace {
        WorktreeSheet(host: host, place: worktreePlace)
      }
    }
  }

  private func agentBlock(host: HostModel) -> some View {
    NewSessionAgentBlock(
      host: host,
      agents: agents,
      selectedAgentId: agent,
      agentNeedsChoice: agentNeedsChoice,
      role: role,
      switchNote: agentSwitchNote,
      onSelect: { choose(agent: $0) },
      onSignIn: { status in route = .manage(host.id, .agent(status.id)) },
      onOpenAll: { choosingAgent = true }
    )
    .adaptivePicker(isPresented: $choosingAgent, regular: regular) {
      NewSessionAgentSheet(
        host: host,
        selectedAgentId: agent,
        agentNeedsChoice: agentNeedsChoice,
        activeRole: role?.ref,
        onSelectAgent: { choose(agent: $0) },
        onSelectRole: { chooseRole($0) },
        onSignIn: { status in route = .manage(host.id, .agent(status.id)) },
        onManage: { route = .manage(host.id, .agents) },
        onOpenAgentPage: { status in route = .manage(host.id, .agent(status.id)) }
      )
    }
  }

  // MARK: Switching Computer, Project, Agent

  /// Switches to another computer: keeps the project and agent when the new computer has them,
  /// otherwise clears and shows an inline explanation under the affected section; drops attachments.
  private func switchHost(to next: HostModel) {
    guard next.id != host?.id else { return }
    let prevHost = host
    let prevNoProject = noProject
    let prevProjectPath = projectNeedsChoice ? nil : (projectPath ?? prevHost?.projects.first?.path)
    let prevProjectName = prevProjectPath.map {
      prevHost?.projectName($0) ?? URL(fileURLWithPath: $0).lastPathComponent
    }
    let prevAgentId = agentNeedsChoice ? nil : agent
    let prevAgentName = prevAgentId.map { prevHost?.agentName($0) ?? $0 }

    drafts?.removeAll()
    drafts = nil
    values = [:]
    draftProvider = nil
    role = nil
    roleModel = nil
    roleEffort = nil
    taskPins = [:]
    hostId = next.id

    // Project retention vs inline explanation
    if prevNoProject {
      noProject = true
      projectPath = nil
      projectNeedsChoice = false
      projectSwitchNote = nil
    } else if let prevProjectPath, let prevProjectName {
      let prevFolder = URL(fileURLWithPath: prevProjectPath).lastPathComponent
      if let matched = next.projects.first(where: { $0.path == prevProjectPath })
        ?? next.projects.first(where: {
          $0.name == prevProjectName || URL(fileURLWithPath: $0.path).lastPathComponent == prevFolder
        })
      {
        projectPath = matched.path
        noProject = false
        projectNeedsChoice = false
        projectSwitchNote = nil
      } else {
        projectPath = nil
        noProject = false
        projectNeedsChoice = true
        projectSwitchNote = String(
          localized: "\(prevProjectName) isn't on \(next.displayName). Choose a project, or pick No project, to start."
        )
      }
    } else {
      projectPath = next.projects.first?.path
      noProject = projectPath == nil
      projectNeedsChoice = false
      projectSwitchNote = nil
    }

    // Agent retention vs inline explanation
    let nextAgents = next.agents.menuAgents
    if nextAgents.isEmpty {
      agentNeedsChoice = false
      agentSwitchNote = nil
    } else if let prevAgentId, let prevAgentName {
      let harness = AgentMark.harness(prevAgentId)
      if let matched = nextAgents.first(where: { $0.id == prevAgentId })
        ?? nextAgents.first(where: { AgentMark.harness($0.id) == harness })
      {
        agentId = matched.id
        agentNeedsChoice = false
        agentSwitchNote = nil
      } else {
        agentNeedsChoice = true
        agentSwitchNote = String(
          localized: "\(prevAgentName) isn't on \(next.displayName). Choose an agent to start."
        )
      }
    } else {
      agentId = nextAgents.first?.id ?? "claude-code"
      agentNeedsChoice = false
      agentSwitchNote = nil
    }
  }

  private func choose(project path: String?) {
    projectPath = path
    noProject = path == nil
    projectNeedsChoice = false
    projectSwitchNote = nil
  }

  private func choose(agent status: AgentStatus) {
    if status.id != agentId || agentNeedsChoice {
      agentId = status.id
      values = [:]
      draftProvider = nil
      role = nil
      roleModel = nil
      roleEffort = nil
    }
    agentNeedsChoice = false
    agentSwitchNote = nil
  }

  // MARK: The composer

  private var composer: some View {
    let matches = slashMatches
    let activeMention = matches.isEmpty ? mention : nil
    return VStack(spacing: 0) {
      if !matches.isEmpty, let agent {
        SlashMenu(
          commands: matches, query: String(prompt.dropFirst()), highlighted: min(highlighted, matches.count - 1),
          agentId: agent, pick: pickSlashCommand
        )
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
      } else if let activeMention {
        let folder = canMentionFiles ? project : nil
        let fileRows = folder.map { _ in files.rows(activeMention.query, used: []) }
        MentionList(
          rows: fileRows ?? [],
          loading: folder != nil && files.paths == nil,
          plugins: pluginMentions.groups
        ) { row in
          if let folder { pickMention(row, at: activeMention, in: folder) }
        } pickPlugin: { group, item in
          let ref = group.ref(item)
          let (text, at) = activeMention.replaced(in: prompt, with: ref.word)
          attachments?.attachSurface(.plugin(ref), token: "@" + ref.word)
          prompt = text
          moveCaret = at
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
      }
      if inWorktree, let worktreePlace, !prompt.isEmpty {
        WorktreeTrayNote(place: worktreePlace)
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .padding(.horizontal, 20)
          .padding(.bottom, 6)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      ComposerTray(folded: true) {
        VStack(alignment: .leading, spacing: 10) {
          if let attachments, !attachments.isEmpty {
            AttachmentTray(attachments: attachments).padding(.horizontal, 8)
          }
          PlainTextEditor(
            placeholder: "Describe a task…", text: $prompt,
            lines: (pageHeight > 0 && pageHeight < 720) ? 1...4 : 2...6, isFocused: $focused,
            onKey: { key in
              let matches = slashMatches
              guard !matches.isEmpty else { return false }
              switch key {
              case .keyboardUpArrow: highlighted = max(0, min(highlighted, matches.count - 1) - 1)
              case .keyboardDownArrow: highlighted = min(matches.count - 1, highlighted + 1)
              case .keyboardReturnOrEnter, .keyboardTab: pickSlashCommand(matches[min(highlighted, matches.count - 1)])
              default: return false
              }
              return true
            },
            style: .callout,
            references: leadingCommand,
            chips: attachments?.mentionTokens ?? [],
            caret: $caret,
            moveCaret: $moveCaret,
            returnToSend: returnToSend,
            canSubmit: canStart,
            onSubmit: start
          )
          .padding(.horizontal, 8)
          controls
            .onGeometryChange(for: CGFloat?.self) {
              let frame = $0.frame(in: .named(ComposerCard.space))
              return GeometrySafety.isValidRect(frame) ? frame.minY : nil
            } action: { top in
              guard let top, GeometrySafety.valueChangedMeaningfully(from: controlTop, to: top) else { return }
              controlTop = top
            }
        }
      } row: {
        EmptyView()
      }
      .coordinateSpace(.named(ComposerCard.space))
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: { frame in
        if GeometrySafety.rectChangedMeaningfully(from: area, to: frame) {
          area = frame
        }
      }
      .overlay(alignment: .bottom) {
        if !regular { cardLayer }
      }
      .keyboardAway(while: card == .model, focused: $focused)
    }
  }

  /// Streamlined v21 controls: +, Permission mode, Model · Effort, and Send (Workflow mode shows + and Send).
  private var controls: some View {
    HStack(spacing: 6) {
      AttachMenu(
        attachments: kind == .session ? attachments : nil,
        commands: kind == .session ? commands : [],
        addCommand: pickSlashCommand,
        choosePhotos: { choosingPhotos = true },
        takePhoto: { takingPhoto = true },
        chooseFiles: { choosingFiles = true },
        mention: mentionAction,
        command: commandAction,
        workflow: workflowAction
      )
      if kind == .session {
        if let mode {
          modeButton(mode)
        } else if noAgent {
          HStack(spacing: 6) {
            Image(icon: .shield).font(Typography.icon(16))
            Text("Ask")
          }
          .font(.system(size: 14))
          .foregroundStyle(Palette.threadText)
          .padding(.horizontal, 8)
          .frame(height: 34)
          .opacity(0.45)
          .accessibilityHidden(true)
        }
      }
      Spacer(minLength: 0)
      if kind == .session {
        if let agent, let host {
          modelButton(agent: agent, host: host)
        } else if agentNeedsChoice {
          Button("Choose agent") { choosingAgent = true }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Palette.control)
            .padding(.horizontal, 8)
            .buttonStyle(.plain)
        } else if noAgent {
          Text("No agent").font(.system(size: 14)).foregroundStyle(Palette.faint).padding(.horizontal, 8)
        }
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
      .accessibilityLabel(kind == .session ? "Start session" : "Start task")
    }
    .disabled(host == nil)
    .opacity(host == nil ? 0.38 : 1)
  }

  private func modeButton(_ mode: ConfigOption) -> some View {
    Button {
      if regular {
        choosingModePopover.toggle()
      } else {
        toggle(.mode)
      }
    } label: {
      ViewThatFits(in: .horizontal) {
        ModeChipLabel(mode: mode)
        ModeChipLabel(mode: mode, compact: true)
      }
    }
    .buttonStyle(ComposerChipStyle(filled: true, open: card == .mode || choosingModePopover))
    .layoutPriority(1)
    .accessibilityLabel(Text("Mode, \(mode.valueName)"))
    .popover(isPresented: $choosingModePopover) {
      ModeMenu(
        option: mode,
        maxHeight: 420,
        footerNote: beforeFullAccess ? AppLock.fullAccessChoosingNote : nil
      ) { value in
        pick(mode.id, .string(value))
        choosingModePopover = false
      }
      .frame(width: 330)
      .padding(8)
    }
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

  private var activeNewSessionProvider: SessionProviderView? {
    guard let host, let agent else { return draftProvider?.view }
    return effectiveProviderArg(for: agent, on: host)?.view
  }

  private func providerName(for view: SessionProviderView?, on host: HostModel) -> String? {
    view.map { host.provider(id: $0.providerId)?.name ?? $0.providerId }
  }

  private func providerModelName(for view: SessionProviderView?, on host: HostModel) -> String? {
    guard let view else { return nil }
    let entry = host.provider(id: view.providerId)?.models.first { $0.id == view.model }
    return AgentProviderRouting.displayModelName(modelId: view.model, modelName: entry?.name)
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

  private func modelButton(agent: String, host: HostModel) -> some View {
    let activeProv = activeNewSessionProvider
    let provName = providerName(for: activeProv, on: host)
    let provModel = providerModelName(for: activeProv, on: host)
    let hideOfficial = activeProv == nil && host.isOfficialDisabled(for: agent)
    return Button {
      if regular {
        choosingModelPopover.toggle()
      } else {
        toggle(.model)
      }
    } label: {
      ModelChipLabel(
        agentId: agent,
        options: options,
        fallback: host.agentName(agent),
        role: role?.title,
        providerName: provName,
        modelOverride: provModel,
        hideOfficialModel: hideOfficial
      )
    }
    .buttonStyle(ComposerChipStyle(open: card == .model || choosingModelPopover, inset: 10))
    .layoutPriority(2)
    .accessibilityLabel(
      ComposerOptions.modelLabel(
        options,
        fallback: host.agentName(agent),
        providerName: provName,
        modelOverride: provModel,
        hideOfficialModel: hideOfficial
      )
    )
    .popover(isPresented: $choosingModelPopover) {
      ModelMenu(
        agentId: agent,
        host: host,
        options: options,
        running: false,
        set: pick,
        activeProvider: activeProv,
        baseProvider: activeProv,
        hasTurns: false,
        onPickProvider: { pickProvider($0, agent: agent, host: host) },
        switchTo: { picked in
          agentId = picked
          values = [:]
          draftProvider = nil
          role = nil
          agentNeedsChoice = false
          agentSwitchNote = nil
          choosingModelPopover = false
        },
        agentTitle: "Agent",
        agentNote: nil,
        roles: HostPlugins.of(host).roles,
        activeRole: role?.ref,
        pickRole: {
          chooseRole($0)
          choosingModelPopover = false
        },
        close: { choosingModelPopover = false },
        maxHeight: 520
      )
      .frame(width: 400)
      .padding(8)
    }
  }

  // MARK: Slash & Mention Actions

  private func pickSlashCommand(_ command: SlashCommand) {
    prompt = "/\(command.name) "
    moveCaret = (prompt as NSString).length
    focused = true
  }

  private func startCommand() {
    if !prompt.hasPrefix("/") { prompt = "/" + prompt }
    moveCaret = 1
    focused = true
  }

  private func startMention() {
    let (text, at) = MentionQuery.insert(in: prompt, at: caret)
    prompt = text
    moveCaret = at
    focused = true
  }

  private func pickMention(_ row: MentionRow, at query: MentionQuery, in folder: String) {
    let (text, at) = query.replaced(in: prompt, with: row.name)
    attachments?.attachMention(projectPath: folder, path: row.path, folder: row.folder, token: "@" + row.name)
    prompt = text
    moveCaret = at
  }

  // MARK: Compact Floating Menus

  private func toggle(_ next: Card) {
    withAnimation(cardAnimation(opening: card != next)) { card = card == next ? nil : next }
  }

  private func closeCard() {
    withAnimation(cardAnimation(opening: false)) { card = nil }
  }

  private func cardAnimation(opening: Bool) -> Animation {
    if reduceMotion { return .easeOut(duration: 0.15) }
    return opening ? .spring(response: 0.3, dampingFraction: 0.82) : .easeOut(duration: 0.15)
  }

  private var cardLayer: some View {
    let bounds = GeometrySafety.overlayVerticalBounds(area: area, controlTop: controlTop)
    let above = bounds.above
    let bottom = bounds.bottom
    let controlRoom = FloatingMenuLayout.maxHeightAbove(
      anchorY: bounds.anchorY,
      containerTop: safeTop
    )
    return ZStack(alignment: card == .model ? .bottomTrailing : .bottomLeading) {
      if card == .model {
        ModelMenuScrim()
          .frame(height: above)
          .frame(maxHeight: .infinity, alignment: .top)
          .transition(.opacity)
      }
      if card != nil {
        Color.clear
          .contentShape(Rectangle())
          .onTapGesture(perform: closeCard)
          .simultaneousGesture(DragGesture(minimumDistance: 6).onChanged { _ in closeCard() })
          .accessibilityHidden(true)
      }
      if card == .model, let agent, let host {
        let activeProv = activeNewSessionProvider
        ModelMenu(
          agentId: agent,
          host: host,
          options: options,
          running: false,
          set: pick,
          activeProvider: activeProv,
          baseProvider: activeProv,
          hasTurns: false,
          onPickProvider: { pickProvider($0, agent: agent, host: host) },
          switchTo: { picked in
            agentId = picked
            values = [:]
            draftProvider = nil
            role = nil
            agentNeedsChoice = false
            agentSwitchNote = nil
            closeCard()
          },
          agentTitle: "Agent",
          agentNote: nil,
          roles: HostPlugins.of(host).roles,
          activeRole: role?.ref,
          pickRole: chooseRole,
          close: closeCard,
          maxHeight: controlRoom
        )
        .frame(maxWidth: ModelMenuScrim.cardWidth)
        .padding(.horizontal, 12)
        .padding(.bottom, bottom)
        .transition(cardTransition(anchor: .bottomTrailing))
      } else if card == .mode, let mode {
        ModeMenu(
          option: mode,
          maxHeight: controlRoom,
          footerNote: beforeFullAccess ? AppLock.fullAccessChoosingNote : nil
        ) { value in
          pick(mode.id, .string(value))
          closeCard()
        }
        .padding(.leading, 44)
        .padding(.trailing, 12)
        .padding(.bottom, bottom)
        .transition(cardTransition(anchor: .bottomLeading))
      }
    }
    .frame(height: bounds.totalHeight, alignment: .bottom)
    .frame(maxWidth: .infinity)
  }

  private func cardTransition(anchor: UnitPoint) -> AnyTransition {
    reduceMotion ? .opacity : .scale(scale: 0.9, anchor: anchor).combined(with: .opacity)
  }

  /// Only auto-focus the composer on sheets with enough vertical room (standard phones & iPads) so
  /// short displays (folded/unfolded iPhone Duo) keep project & agent pickers visible on open.
  private static var hasRoomForInitialKeyboard: Bool {
    let scene =
      UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard let height = scene?.coordinateSpace.bounds.height, height > 0 else {
      return true
    }
    return height >= 740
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
    agentNeedsChoice = false
    agentSwitchNote = nil
    if let wanted = picked.suggests.agent,
      let found = agents.first(where: { $0.id == wanted })
        ?? agents.first(where: { AgentMark.harness($0.id) == wanted })
    {
      if found.id != agent {
        agentId = found.id
        values = [:]
        draftProvider = nil
      }
    }
    applyRoleSuggests()
  }

  private func applyRoleSuggests() {
    guard role != nil, !options.isEmpty else { return }
    if let wanted = roleModel {
      roleModel = nil
      if let host, let agent, host.isOfficialDisabled(for: agent) {
        // Official models are disabled for this agent; keep the bound provider instead of applying an official model.
      } else if let model = options.first(where: { $0.category == .model }),
        let value = RoleSuggests.choice(wanted, in: model)
      {
        pick(model.id, .string(value))
        return
      }
    }
    if let wanted = roleEffort {
      roleEffort = nil
      if let effort = options.first(where: { $0.category == .thoughtLevel && !$0.isBoolean }),
        let value = RoleSuggests.choice(wanted, in: effort)
      {
        pick(effort.id, .string(value))
      }
    }
  }

  private func pick(_ id: String, _ value: ConfigValue) {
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
    setting.append(
      Task {
        try? await host.client.setConfigOption(sessionId, optionId: id, value: value)
        if values[id] == value, preparedSession?.id == sessionId { values[id] = nil }
      })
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
    guard !starting, host != nil, !projectNeedsChoice, !agentNeedsChoice else { return false }
    let hasText = !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let attached = attachments.map { !$0.isEmpty } ?? false
    if kind == .workflow {
      return workflow != nil && agent != nil && hasText && !attached && !firstOff
    }
    return agent != nil && (hasText || attached) && (attachments?.isReady ?? true) && worktreeHold == nil
  }

  private var worktreeHold: WorktreeChoice.Hold? {
    guard inWorktree, let host, let project else { return nil }
    return WorktreeChoice.shared.hold(host: host.id, project: project)
  }

  private func restoreDraft() {
    guard let saved = app.draftStore.newSessionDraft() else { return }
    prompt = saved.draft.text
    guard !saved.draft.items.isEmpty, let owner = saved.hostId.flatMap(app.host) else { return }
    let restored = DraftAttachments(host: owner, kept: true)
    restored.restore(saved.draft)
    if let other = target.hostId, other != owner.id {
      restored.removeAll()
      return
    }
    drafts = restored
    hostId = owner.id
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
    guard let host, drafts?.host !== host, drafts?.isEmpty ?? true || drafts?.host == nil else { return }
    let made = DraftAttachments(host: host, kept: true)
    drafts = made
    if !sharedAdded && host.id == target.hostId && !target.files.isEmpty {
      sharedAdded = true
      made.addShared(target.files)
    }
  }

  /// No computer connected state: lists paired computers with explicit offline/update reasons, or Add a computer.
  @ViewBuilder private var noHost: some View {
    VStack(alignment: .leading, spacing: 8) {
      NewSessionSectionHeader(title: "No computer is connected")
      if paired.isEmpty {
        Button {
          app.pairing = PairingStart()
        } label: {
          HStack(spacing: 12) {
            Bubble { Image(icon: .plus).font(Typography.icon(14.5)).foregroundStyle(.secondary) }
            Text("Add a computer").foregroundStyle(Palette.control)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 12)
          .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
      } else {
        VStack(spacing: 0) {
          ForEach(Array(paired.enumerated()), id: \.element.id) { index, item in
            if index > 0 {
              Rectangle().fill(Palette.line).frame(height: 0.5).padding(.leading, 46)
            }
            HStack(spacing: 11) {
              ComputerMark(info: item.info, online: false).frame(width: 24)
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.displayName)
                  .font(Typography.body)
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                  let reason =
                    item.needsKettuUpdate
                    ? String(localized: "Update Tutti on this computer to connect")
                    : item.pickerConnection(at: context.date)
                  Text(verbatim: reason)
                    .font(Typography.scaled(12.5, relativeTo: .caption))
                    .foregroundStyle(item.needsKettuUpdate ? Palette.warning : Palette.ink3)
                    .lineLimit(1)
                }
              }
              Spacer(minLength: 6)
              Button("Retry") { item.retry() }
                .buttonStyle(.secondary(.small))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 54)
            .accessibilityElement(children: .combine)
          }
        }
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
      }
    }
  }

  private func start() {
    if kind == .workflow, let workflow {
      startTask(workflow.entry)
      return
    }
    guard let host, let agent, !projectNeedsChoice, !agentNeedsChoice else { return }
    let projectPath = project
    starting = true
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachments = attachments
    let content: [UserContent] = (text.isEmpty ? [] : [.text(text)]) + (attachments?.content ?? [])
    let config = options
    let waiting = setting
    let worktree = projectPath.flatMap { path in
      gitStatus == nil || worktreePlace != nil
        ? WorktreeChoice.shared.request(host: host.id, project: path, current: worktreePlace?.current) : nil
    }
    Task {
      defer { starting = false }
      for task in waiting { await task.value }
      do {
        let providerArg = effectiveProviderArg(for: agent, on: host)
        let summary = try await host.client.createSession(
          agentId: agent, projectPath: projectPath, options: options.startValues(picks: values), prompt: content,
          preparedId: preparedSession?.id, worktree: worktree, role: role?.ref, provider: providerArg)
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

  private var workflowAction: (() -> Void)? {
    guard host != nil, library != nil, project != nil else { return nil }
    return { choosingWorkflow = true }
  }

  private func chooseWorkflow(_ id: String?) {
    guard let host, let project else { return }
    if id != workflow?.entry.id { taskPins = [:] }
    workflowChoice.choose(id, host: host.id, project: project)
    kind = id == nil ? .session : .workflow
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
    agentNeedsChoice = false
    agentSwitchNote = nil
    values = [:]
    draftProvider = nil
  }

  private func chose(_ pick: StepPick?, for choice: StepChoice, host: HostModel) {
    guard choice.index > 0 else {
      guard let pick else { return }
      if pick.agentId != agent {
        agentId = pick.agentId
        agentNeedsChoice = false
        agentSwitchNote = nil
        draftProvider = nil
        values = StepPicks.values(pick, on: host)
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
    guard let host, let agent, let project else { return }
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

/// A computer row with unified connection wording (`Local network` / `Official relay · Region`) and live load.
struct HostMenuItem: View {
  let host: HostModel
  let selected: Bool
  var disabled = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 11) {
        HostIcon(host.info, size: 18, relativeTo: .body).foregroundStyle(Palette.iconInk).frame(width: 20)
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 8) {
            Text(verbatim: host.displayName)
              .font(Typography.body.weight(selected ? .medium : .regular))
              .foregroundStyle(Palette.ink)
              .layoutPriority(1)
            Spacer(minLength: 0)
            if let live = host.load.shownLive { LoadFigures(load: live.load) }
          }
          if let note {
            Text(verbatim: note).font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
          }
        }
        .lineLimit(1)
        Image(icon: .check)
          .font(Typography.icon(16, .semibold))
          .foregroundStyle(Palette.control)
          .opacity(selected ? 1 : 0)
      }
      .padding(.horizontal, 12)
      .frame(minHeight: 48)
      .background(selected ? Palette.hover : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(MenuCardRowStyle())
    .disabled(disabled)
    .followsLoad(host)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var note: String? {
    if host.info.sharedBy != nil { return String(localized: "Shared") }
    if host.needsKettuUpdate { return String(localized: "Update Tutti to connect") }
    return host.pickerConnection()
  }
}
