import KettuKit
import SwiftUI
import UIKit

/// A project's page, or the page of the sessions without one: its files, changes, terminal and
/// routines a tap away, then its sessions with what waits for the user first, what runs next and the
/// rest as the desktop's sidebar orders them. The title switches to the computer's other projects.
struct ProjectPage: View {
  let host: HostModel
  /// 初始路由传入的项目路径；无项目页为 nil。
  let path: String?
  @Environment(AppModel.self) private var app
  @Environment(\.isSplitRoot) private var isSplitRoot
  /// 当前展示的项目路径，支持通过顶栏菜单原地切换同电脑的其他项目而不堆叠导航栈。
  @State private var activePath: String?
  @State private var runs = RunLines()
  @State private var asks = PendingAsks()
  @State private var query = ""
  /// The reads stop while another page covers this one, so they do not hold up the session
  /// opened from it.
  @State private var onScreen = false
  /// What showed when another page covered it, drawn until it is back, so a session streaming in
  /// front does not draw this page again behind it.
  @State private var covered: [HomeNode]?
  @State private var status: GitStatus?
  @State private var importing = false
  @State private var editingProject = false
  @State private var askingArchive = false
  @State private var askingRemove = false
  @State private var removing = false
  @State private var failure: String?
  @State private var pushed: Pushed?
  @FocusState private var searching: Bool

  init(host: HostModel, path: String?) {
    self.host = host
    self.path = path
    _activePath = State(initialValue: path)
  }

  private enum Pushed: Hashable { case terminal, worktreeSettings, worktrees, archived }

  private var project: Project? { activePath.flatMap { path in host.projects.first { $0.path == path } } }
  private var online: Bool { host.state.isConnected }
  private var repo: Bool { status?.repo != nil || project?.isRepository == true }
  private var name: Text { project.map { Text(verbatim: $0.name) } ?? Text("No project") }

  /// 当前项目之外（含其他项目与其余电脑）仍在等待审批的会话数。
  private var waitingElsewhere: Int {
    let total = app.hosts.reduce(0) { $0 + $1.cachedPermissionCount }
    let local = host.cachedPermissionCount(inProject: activePath)
    return ExternalNavigationPlanner.waitingPermissionCountElsewhere(totalCount: total, excludedCount: local)
  }

  /// 外部仍有其他会话等待审批时，用带狐狸橙角标的液态玻璃返回按钮透传全局提醒；
  /// 侧边栏常驻展示时已自带全局总览角标与请求条，保持原生返回按钮避免重复提醒。
  private var showsBadgedBackButton: Bool { !isSplitRoot && waitingElsewhere > 0 }

  /// Current project aggregate row matching Home and Sidebar.
  private var item: HomeProject {
    HomeProject.rows([host], shownBotIds: app.shownProjectBotIds).first { $0.project?.path == activePath }
      ?? HomeProject(host: host, project: project, nodes: [])
  }

  /// Same-host project switcher choices matching Home and Sidebar ordering.
  private var switcherChoices: [HomeProject] {
    var rows = HomeProject.rows([host], shownBotIds: app.shownProjectBotIds)
    if !rows.contains(where: { $0.project?.path == activePath }) {
      rows.insert(item, at: 0)
    }
    return rows
  }

  var body: some View {
    Group {
      if activePath != nil && project == nil {
        ContentUnavailableView("This project is gone", image: .folderSearch)
      } else {
        page(covered ?? item.nodes)
      }
    }
    .onChange(of: path) { _, next in
      switchProject(to: next)
    }
    .failureAlert($failure, title: "Couldn't remove the project")
  }

  private func page(_ nodes: [HomeNode]) -> some View {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let shown = trimmed.isEmpty ? nodes : nodes.filter { $0.matches(trimmed) }
    let bots = botsAtWork.filter { trimmed.isEmpty || $0.shownTitle.localizedCaseInsensitiveContains(trimmed) }
    let asking = shown.filter(\.needsYou)
    let running = shown.filter { !$0.needsYou && $0.running }
    // A search lists every match by itself, not under its Bot.
    let rest = groups(
      shown.filter { !$0.needsYou && !$0.running }, foldingIn: trimmed.isEmpty ? project?.path : nil)
    let archived = archivedCount
    return List {
      Group {
        if trimmed.isEmpty { tiles }
        if !nodes.isEmpty { search(nodes.count) }
        section(
          Text("Needs you").foregroundStyle(Palette.att), .needsYou, asking, bots.filter(\.waits),
          searching: !trimmed.isEmpty)
        section(Text("Running"), .running, running, bots.filter { !$0.waits }, searching: !trimmed.isEmpty)
        ForEach(rest) { group in
          if let title = title(group.kind, titled: rest.count < 2 && asking.isEmpty && running.isEmpty) {
            SectionTitle(text: title, count: nil) { EmptyView() }
          }
          ForEach(group.rows) { listed($0, searching: !trimmed.isEmpty) }
        }
        if archived > 0 && trimmed.isEmpty { archivedRow(archived) }
        if shown.isEmpty && bots.isEmpty { empty(trimmed) }
      }
      .plainRow()
    }
    .environment(\.defaultMinListRowHeight, 0)
    .plainList()
    .kettuScrollEdgeSoftTop()
    .scrollDismissesKeyboard(.immediately)
    .kettuAnchoredBottomBar(extraBottomMargin: 24, ignoresKeyboardOnContent: false) { newSessionBar }
    .navigationTitle(name)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(showsBadgedBackButton)
    .background {
      InteractivePopEnabler(enabled: showsBadgedBackButton, allowPop: true)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
    .toolbar { toolbar }
    .navigationDestination(item: $pushed) { page in destination(page) }
    .sheet(isPresented: $importing) {
      if let project { ImportSessionsSheet(host: host, project: project).popHost() }
    }
    .sheet(isPresented: $editingProject) {
      if let project { EditProjectSheet(host: host, project: project) { app.goBack() }.popHost() }
    }
    .removeProjectConfirmation($askingRemove, host: host, project: project, remove: remove)
    .alert(
      Text("Archive \u{201C}\(project?.name ?? "")\u{201D}?"),
      isPresented: $askingArchive
    ) {
      Button("Archive", role: .destructive) { archive() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Its sessions are archived and hidden from Home. The folder on \(host.displayName) stays.")
    }
    .onAppear {
      onScreen = true
      covered = nil
    }
    .onDisappear {
      onScreen = false
      covered = nodes
    }
    .task(id: onScreen ? runs.key(followed(nodes)) : nil) {
      if onScreen { await runs.follow(followed(nodes)) }
    }
    .task(id: onScreen ? asks.key(askSources(nodes)) : nil) {
      if onScreen { await asks.refresh(askSources(nodes)) }
    }
    .task(id: "\(online):\(activePath ?? "")") { await readStatus() }
  }

  // MARK: Above the list

  /// Files and Changes open on the project's latest session, in whose folder they work.
  @ViewBuilder private var tiles: some View {
    if let project, !project.missing {
      let session = item.panelSession.map { SessionRef(hostId: host.id, sessionId: $0.id) }
      HStack(spacing: 8) {
        if let session {
          ProjectToolTile(icon: .folder, title: Text("Files")) { app.open(.sessionPanel(session, .files)) }
          if repo {
            ProjectToolTile(icon: .branch, title: Text("Changes")) { app.open(.sessionPanel(session, .changes)) }
          }
        }
        if host.terminalAllowed, online {
          ProjectToolTile(icon: .terminal, title: Text("Terminal")) { pushed = .terminal }
        }
        ProjectToolTile(icon: .routines, title: Text("Routines")) { app.open(.routines(hostId: host.id)) }
      }
      .padding(.horizontal, 16)
      .padding(.top, 4)
      .buttonStyle(.plain)
    }
  }

  private func search(_ count: Int) -> some View {
    HStack(spacing: 8) {
      Image(icon: .search).font(Typography.icon(17)).foregroundStyle(Palette.ink3).accessibilityHidden(true)
      TextField(text: $query) {
        Text("Search ^[\(count) session](inflect: true)").foregroundStyle(Palette.ink3)
      }
      .font(Typography.scaled(16, relativeTo: .callout))
      .foregroundStyle(Palette.ink)
      .submitLabel(.search)
      .focused($searching)
      .autocorrectionDisabled()
      if !query.isEmpty {
        Button {
          query = ""
        } label: {
          Image(icon: .xCircle).font(Typography.icon(17)).foregroundStyle(Palette.ink3)
            .frame(width: 30, height: 38).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear")
      }
    }
    .padding(.leading, 11)
    .padding(.trailing, query.isEmpty ? 11 : 3)
    .frame(minHeight: 38)
    .background(Palette.selected, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .contentShape(Rectangle())
    .onTapGesture { searching = true }
    .padding(.horizontal, 16)
    .padding(.top, 14)
  }

  @ViewBuilder private func empty(_ trimmed: String) -> some View {
    if trimmed.isEmpty, let notice = ListGapNotice(host, of: [.sessions]) {
      notice.padding(.top, 14)
    } else if trimmed.isEmpty {
      ContentUnavailableView("No sessions yet", image: .sessions, description: emptyNote).padding(.top, 60)
    } else {
      ContentUnavailableView.search(text: trimmed).padding(.top, 40)
    }
  }

  /// 原地切换到同电脑的另一个项目（或无项目页），清空临时搜索词并触发新项目 Git 状态刷新。
  private func switchProject(to nextPath: String?) {
    guard nextPath != activePath else { return }
    activePath = nextPath
    query = ""
    status = nil
    covered = nil
  }

  private var emptyNote: Text {
    project == nil
      ? Text("No sessions outside a project on \(host.displayName).")
      : Text("Sessions started in \(project?.name ?? "") show here.")
  }

  // MARK: Rows

  private func groups(_ nodes: [HomeNode], foldingIn path: String?) -> [ProjectSessionGroup] {
    let sort = (project == nil ? host.noProject?.sessionSort : project?.sessionSort) ?? .activity
    let order = project == nil ? host.noProject?.sessionOrder : project?.sessionOrder
    return ProjectSessionOrder.groups(
      nodes, foldingIn: path, sort: sort, order: order, pinnedSort: host.noProject?.pinnedSessionSort ?? .pin,
      pinnedOrder: host.noProject?.pinnedSessionOrder)
  }

  /// A group's title; sessions ordered by name or by hand take none when nothing else is listed.
  private func title(_ kind: ProjectSessionGroup.Kind, titled alone: Bool) -> Text? {
    switch kind {
    case .pinned: Text("Pinned")
    case .today: Text("Today")
    case .yesterday: Text("Yesterday")
    case .thisWeek: Text("Earlier this week")
    case .month(let date):
      Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        ? Text(date, format: .dateTime.month(.wide)) : Text(date, format: .dateTime.month(.wide).year())
    case .all: alone ? nil : Text("Sessions")
    }
  }

  /// What waits or runs: the sessions and tasks, then what Bots do here on their own.
  @ViewBuilder private func section(
    _ title: Text, _ part: ProjectPart, _ nodes: [HomeNode], _ bots: [SessionSummary], searching: Bool = false
  ) -> some View {
    if !nodes.isEmpty || !bots.isEmpty {
      SectionTitle(text: title, count: nodes.count + bots.count) { EmptyView() }
      ForEach(nodes) { row($0, part, searching: searching) }
      ForEach(bots) { summary in
        ProjectSessionRow(host: host, summary: summary, part: part, line: runs.line(host, summary), request: nil)
          .equatable()
      }
    }
  }

  /// A session or a task, or a Bot's work sessions, which open under its row.
  @ViewBuilder private func listed(_ item: HomeRow, searching: Bool = false) -> some View {
    if item.botId == nil {
      ForEach(item.nodes) { row($0, .rest, searching: searching) }
    } else {
      let open = app.folds.isOpen(key: item.id, defaultOpen: false)
      ProjectBotWorkRow(host: host, row: item, open: open) {
        withAnimation(.snappy(duration: 0.22)) { app.folds.set(key: item.id, open: !open) }
      }
      if open {
        ForEach(item.nodes) { row($0, .rest, underBot: true, searching: searching) }
      }
    }
  }

  @ViewBuilder private func row(
    _ node: HomeNode, _ part: ProjectPart, underBot: Bool = false, searching: Bool = false
  ) -> some View {
    let children = node.children
    let hasChildren = !children.isEmpty
    let childMatch = searching && childrenMatchQuery(node)
    let expanded = hasChildren && (childMatch || app.folds.isOpen(node))
    let effectivePart: ProjectPart =
      if expanded {
        node.ownWaits || node.askingSubagent != nil
          ? .needsYou
          : (node.ownRuns || node.allSubagents.contains(where: \.working) ? .running : .rest)
      } else {
        part
      }
    let toggle: (() -> Void)? =
      hasChildren
      ? {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy(duration: 0.22)) {
          app.folds.set(node, open: !expanded)
        }
      }
      : nil

    switch node.kind {
    case .session(let summary):
      ProjectSessionRow(
        host: host,
        summary: summary,
        part: effectivePart,
        line: runs.line(host, summary),
        request: effectivePart == .needsYou ? (expanded ? ownAsker(node) : asker(node)).flatMap(request) : nil,
        underBot: underBot,
        childrenCount: children.count,
        childrenOpen: expanded,
        rolledUpUnread: !expanded && node.core.hasUnread,
        toggleChildren: toggle
      )
      .equatable()
      .padding(.leading, underBot ? 42 : 0)
    case .task(let task):
      ProjectTaskRow(
        host: host,
        task: task,
        part: effectivePart,
        childrenCount: children.count,
        childrenOpen: expanded,
        toggleChildren: toggle
      )
    }

    if expanded {
      let metrics = SessionTreeMetrics.projectPage(underBot: underBot)
      ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
        HomeChildRow(
          node: node,
          child: child,
          place: SessionTreePlace(children, index),
          metrics: metrics,
          run: child.session.flatMap { runs.line(host, $0) }
        )
      }
    }
  }

  private func childrenMatchQuery(_ node: HomeNode) -> Bool {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    return node.children.contains { child in
      let title: String =
        switch child.kind {
        case .session(let summary): summary.shownTitle
        case .step(let step, let session):
          session?.task?.resolvedStepTitle(stepName: step.name, sessionTitle: session?.title) ?? step.name
        }
      if title.localizedStandardContains(trimmed) { return true }
      if let branch = child.session?.branch, branch.localizedStandardContains(trimmed) { return true }
      return false
    }
  }

  private var archivedCount: Int {
    host.archivedSessions.count { summary in
      if let activePath { return !summary.scratch && summary.projectPath == activePath }
      return summary.scratch
    }
  }

  private func archivedRow(_ count: Int) -> some View {
    Button {
      pushed = .archived
    } label: {
      HStack(spacing: 12) {
        Image(icon: .archive).font(Typography.icon(18)).foregroundStyle(Palette.iconInk).frame(width: 30)
        Text("Archived sessions").font(Typography.body).foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        Text(count, format: .number).font(Typography.facts).foregroundStyle(Palette.ink3).monospacedDigit()
        Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 13)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.line).frame(height: 0.5).padding(.horizontal, 20)
      }
      .padding(.top, 14)
      .contentShape(Rectangle())
    }
    .buttonStyle(RowPressStyle())
  }

  // MARK: Bars

  @ToolbarContentBuilder private var toolbar: some ToolbarContent {
    if showsBadgedBackButton {
      ToolbarItem(placement: .topBarLeading) {
        SessionBackButton(count: waitingElsewhere) { app.goBack() }
      }
      .kettuSharedBackgroundHidden()
    }
    ToolbarItem(placement: .principal) {
      titleControl
    }
    if let project {
      ToolbarItem(placement: .topBarTrailing) {
        PopButton(items: { menu(project) }) { Image(icon: .more) }
          .accessibilityLabel("Project options")
      }
    }
  }

  /// The project's name over its computer and branch, which opens the list of the others.
  @ViewBuilder private var titleControl: some View {
    let choices = switcherChoices
    if choices.count > 1 {
      PickButton(
        title: Text("Switch project"), prompt: Text("Search projects"), items: switcher(choices)
      ) {
        titleLabel(caret: true)
      }
      .buttonStyle(.plain)
      .accessibilityHint(Text("Switch project"))
    } else {
      titleLabel(caret: false)
    }
  }

  private func switcher(_ choices: [HomeProject]) -> [PopItem] {
    [.head(String(localized: "Projects on \(host.displayName)"))]
      + choices.map { choice in
        .row(
          choice.project?.name ?? String(localized: "No project"),
          art: ProjectIconMark(
            icon: choice.project?.icon, size: 18, fallback: .folder(repo: choice.project?.isRepository == true),
            dynamicType: false),
          value: choice.nodes.isEmpty ? nil : choice.nodes.count.formatted(), on: choice.project?.path == activePath
        ) { switchProject(to: choice.project?.path) }
      }
  }

  private func titleLabel(caret: Bool) -> some View {
    VStack(spacing: 1) {
      HStack(spacing: 6) {
        name.font(.headline).foregroundStyle(Palette.ink)
        if caret {
          Image(icon: .chevronDown)
            .font(Typography.icon(13))
            .foregroundStyle(.secondary)
            .frame(width: Typography.iconSpace(17), height: Typography.iconSpace(17))
            .background(Palette.selected, in: Circle())
            .fixedSize()
        }
      }
      HStack(spacing: 4) {
        HostIcon(host.info, size: 11, relativeTo: .caption)
        if let branch = status?.head.branch, repo {
          Text(verbatim: "\(host.displayName) \u{00B7} \(branch)")
        } else {
          Text(verbatim: host.displayName)
        }
      }
      .font(.caption)
      .foregroundStyle(.secondary)
      .truncationMode(.middle)
    }
    .lineLimit(1)
    .modifier(TitleGround())
    .frame(maxWidth: 238)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private func menu(_ project: Project) -> [PopItem] {
    let ready = online && !project.missing
    var items: [PopItem] = []
    if let session = item.panelSession {
      items.append(
        .row(String(localized: "Artifacts"), icon: .artifacts) {
          app.open(.sessionPanel(SessionRef(hostId: host.id, sessionId: session.id), .artifacts))
        })
    }
    if !worktrees.isEmpty {
      items.append(
        .row(String(localized: "Worktrees"), icon: .branch, value: worktrees.count.formatted()) {
          pushed = .worktrees
        })
    }
    if repo {
      items.append(
        .row(String(localized: "Worktree settings"), icon: .gitFork, disabled: !ready) { pushed = .worktreeSettings })
    }
    if !items.isEmpty { items.append(.line) }
    items += [
      .row(String(localized: "Edit project…"), icon: .edit, disabled: !online) { editingProject = true },
      .row(String(localized: "Import sessions…"), icon: .download, disabled: !ready) { importing = true },
      .line,
      .row(String(localized: "Archive project…"), icon: .archive, disabled: !online) { askingArchive = true },
      .row(String(localized: "Remove project…"), icon: .trash, danger: true, disabled: !online || removing) {
        askingRemove = true
      },
    ]
    return items
  }

  @ViewBuilder private func destination(_ page: Pushed) -> some View {
    switch page {
    case .terminal:
      if let activePath { TerminalPage(host: host, cwd: activePath, repo: repo) }
    case .worktreeSettings:
      if let project { WorktreeSettingsPage(host: host, project: project) }
    case .worktrees:
      ProjectWorktreesPage(host: host, worktrees: worktrees)
    case .archived:
      ArchivedSessionsView(host: host, project: activePath, repo: repo, noProject: activePath == nil)
    }
  }

  /// What Bots do here in sessions of their own, the latest first.
  private var botsAtWork: [SessionSummary] {
    guard let activePath else { return [] }
    let listed = Set(item.nodes.compactMap(\.session?.id))
    return host.summaries.values
      .filter {
        $0.origin == .botWork && $0.archivedAt == nil && ($0.working || $0.waits) && !$0.scratch
          && $0.projectPath == activePath && !listed.contains($0.id)
      }
      .sorted { $0.updatedAt > $1.updatedAt }
  }

  private var newSessionBar: some View {
    ProjectNewSessionBar(
      title: project.map { Text("New session in \($0.name)") } ?? Text("New session"),
      agent: startAgent,
      enabled: online && project?.missing != true
    ) {
      app.startNewSession(NewSessionTarget(hostId: host.id, projectPath: activePath, noProject: activePath == nil))
    }
  }

  /// The agent New session starts with here and its model: the last session's on this computer,
  /// else the first in its menu, as New session picks it.
  private var startAgent: (id: String, model: ModelTitle)? {
    let agents = host.agents.menuAgents
    let last = app.lastSessionPlace
    let wanted = last?.host === host ? last?.agentId ?? "claude-code" : "claude-code"
    guard let id = agents.contains(where: { $0.id == wanted }) ? wanted : agents.first?.id else { return nil }
    let provider = host.defaultProviderView(for: id)
    let options = host.startOptions(of: id, picks: [:], provider: provider)
    return (
      id, host.modelTitle(options, provider: provider, agentId: id) ?? ModelTitle(name: host.agentName(id))
    )
  }

  // MARK: What the rows read

  /// The session whose request a parent's row names: its own, its sub-agent's, else a child's.
  private func asker(_ node: HomeNode) -> SessionSummary? {
    ownAsker(node) ?? node.askingChild?.asking
  }

  /// The session whose request the parent itself owns (excluding expanded child sessions).
  private func ownAsker(_ node: HomeNode) -> SessionSummary? {
    guard let session = node.session else { return nil }
    return session.waits ? session : node.askingSubagent
  }

  /// What the session asks, as this page read it, else as the request bar last did.
  private func request(_ summary: SessionSummary) -> OpenRequest? {
    asks.ask(host, summary.id) ?? app.requests.asks.ask(host, summary.id)
  }

  private func askSources(_ nodes: [HomeNode]) -> [AskSource] {
    nodes.compactMap { node in
      guard node.needsYou, let summary = asker(node) else { return nil }
      return AskSource(host: host, sessionId: summary.id, changedAt: summary.updatedAt)
    }
  }

  /// The sessions with a turn running, whose rows say what it is at.
  private func followed(_ nodes: [HomeNode]) -> [HomeSession] {
    var out: [HomeSession] = []
    for node in nodes {
      if let summary = node.session, summary.status.isRunning {
        out.append((host, summary))
      }
      if !node.children.isEmpty && app.folds.isOpen(node) {
        for child in node.children {
          if let summary = child.session, summary.status.isRunning {
            out.append((host, summary))
          }
        }
      }
    }
    return out
  }

  // MARK: The project

  /// The worktrees Kettu made for its sessions here, by folder.
  private var worktrees: [String: [SessionWorktree]] {
    guard let activePath else { return [:] }
    let live = ProjectRemoval.sessions(host, activePath).filter { !host.isArchived($0.id) }
    return Dictionary(grouping: live.compactMap(\.worktree), by: \.path)
  }

  private func archive() {
    guard let project else { return }
    Task {
      do {
        _ = try await host.client.archiveProject(project.path)
        app.goBack()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func remove() {
    guard let project else { return }
    removing = true
    Task {
      defer { removing = false }
      do {
        try await host.client.removeProject(project.path)
        app.goBack()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// Reads whether the project is a repository and how its worktree branches are named, ignoring an
  /// answer that comes after the page moved to another project.
  private func readStatus() async {
    guard online, let targetPath = activePath else { return }
    let watch = GitWatch(client: host.client, projectPath: targetPath)
    defer { Task { try? await watch.stop() } }
    let nextStatus = try? await watch.status()
    guard !Task.isCancelled, activePath == targetPath else { return }
    status = nextStatus
    if repo { await WorktreeChoice.shared.readTemplate(host.client, host: host.id, project: targetPath) }
  }
}

/// The glass bar at the foot of a project's page that starts a session in it, naming the agent and
/// model New session starts with.
private struct ProjectNewSessionBar: View {
  let title: Text
  let agent: (id: String, model: ModelTitle)?
  let enabled: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(icon: .newSession).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
        title
          .font(Typography.scaled(16, relativeTo: .callout))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 8)
        if let agent {
          HStack(spacing: 6) {
            AgentMark(agent.id, size: 15)
            ModelName(model: agent.model, ink: Palette.ink)
              .font(Typography.scaled(14.5, relativeTo: .subheadline))
              .lineLimit(1)
          }
        }
      }
      .padding(.horizontal, 18)
      .frame(minHeight: 56)
      .contentShape(Capsule())
      .kettuGlass(in: Capsule(), interactive: true, fallback: .tray)
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.5)
    .padding(.horizontal, 12)
    .padding(.bottom, 4)
  }
}

/// The worktrees Kettu made for a project's sessions: each branch with its folder and how many
/// sessions work there.
private struct ProjectWorktreesPage: View {
  let host: HostModel
  let worktrees: [String: [SessionWorktree]]

  var body: some View {
    Form {
      Section {
        ForEach(worktrees.keys.sorted(), id: \.self) { path in
          if let group = worktrees[path], let tree = group.first {
            HStack(spacing: 12) {
              Image(icon: .gitFork).font(Typography.icon(19)).foregroundStyle(Palette.iconInk).frame(width: 30)
              VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: tree.branch).font(Typography.scaled(16, .medium, relativeTo: .callout)).lineLimit(1)
                Text(verbatim: NewSessionView.shortPath(path)).font(Typography.mono(12, relativeTo: .caption))
                  .foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
              }
              Spacer(minLength: 8)
              HStack(spacing: 6) {
                Image(icon: .sessions).font(Typography.icon(14)).foregroundStyle(Palette.faint)
                Text(group.count, format: .number)
              }
              .font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink2)
            }
          }
        }
      } footer: {
        FormFootnoteMark {
          Text("Made by Tutti for its sessions.")
        }
      }
    }
    .formPage(Text("Worktrees"))
  }
}
