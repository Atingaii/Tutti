import KettuKit
import SwiftUI
import UIKit

/// 项目会话页（含无项目会话页）：按桌面侧栏排序展示该项目的全部置顶与分组会话；
/// 顶栏采用居中项目标志与下拉切换菜单（方案 D），可原地切换同电脑其他项目或自定义项目图标。
struct ProjectPage: View {
  let host: HostModel
  /// 初始路由传入的项目路径；无项目页为 nil。
  let path: String?
  @Environment(AppModel.self) private var app
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  /// 当前展示的项目路径，支持通过顶栏菜单原地切换同电脑的其他项目而不堆叠导航栈。
  @State private var activePath: String?
  @State private var runs = RunLines()
  @State private var views = TaskViews()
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
  @State private var showingActiveBots = false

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
  private var showsBadgedBackButton: Bool { !splitSidebarDocked && waitingElsewhere > 0 }

  /// Current project aggregate row matching Home and Sidebar.
  private var item: HomeProject {
    HomeProject.rows([host], hiddenBotIds: app.hiddenProjectBotIds).first { $0.project?.path == activePath }
      ?? HomeProject(host: host, project: project, nodes: [])
  }

  /// Same-host project switcher choices matching Home and Sidebar ordering.
  private var switcherChoices: [HomeProject] {
    var rows = HomeProject.rows([host], hiddenBotIds: app.hiddenProjectBotIds)
    if !rows.contains(where: { $0.project?.path == activePath }) {
      rows.insert(item, at: 0)
    }
    return rows
  }

  /// 存在可切换项目或当前为真实项目（支持自定义图标）时展示标题切换菜单。
  private var hasTitleMenu: Bool { switcherChoices.count > 1 || project != nil }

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
    let groups = groups(shown)
    let archived = archivedCount
    return List {
      Group {
        ForEach(groups) { group in
          if let title = title(group.kind, pinnedShown: groups.first?.kind == .pinned) {
            SectionTitle(text: title, count: group.nodes.count) { EmptyView() }
          }
          ForEach(group.nodes) { node in rows(node) }
        }
        if archived > 0 && trimmed.isEmpty {
          archivedRow(archived)
        }
      }
      .plainRow()
    }
    .environment(\.defaultMinListRowHeight, 0)
    .plainList()
    .overlay {
      if shown.isEmpty {
        if !trimmed.isEmpty {
          ContentUnavailableView.search(text: trimmed)
        } else {
          ContentUnavailableView("No sessions yet", image: .sessions, description: emptyNote)
        }
      }
    }
    .kettuAnchoredBottomBar(extraBottomMargin: 24, ignoresKeyboardOnContent: false) { newSessionBar }
    .searchable(
      text: $query, placement: .navigationBarDrawer(displayMode: .always),
      prompt: Text("Search ^[\(nodes.count) session](inflect: true)")
    )
    .navigationTitle(name)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(showsBadgedBackButton)
    .background {
      InteractivePopEnabler(enabled: showsBadgedBackButton, allowPop: true)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
    .toolbar { toolbar(sessionCount: nodes.count) }
    .navigationDestination(item: $pushed) { page in destination(page) }
    .sheet(isPresented: $importing) {
      if let project { ImportSessionsSheet(host: host, project: project) }
    }
    .sheet(isPresented: $editingProject) {
      if let project { EditProjectSheet(host: host, project: project) { dismiss() } }
    }
    .sheet(isPresented: $showingActiveBots) {
      ProjectBotsAtWorkSheet(host: host, projectName: project?.name ?? String(localized: "Project"), items: botsAtWork)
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
    .task(id: onScreen ? views.key(opened(nodes)) : nil) {
      if onScreen { await views.refresh(opened(nodes)) }
    }
    .task(id: onScreen ? asks.key(askSources(nodes)) : nil) {
      if onScreen { await asks.refresh(askSources(nodes)) }
    }
    .task(id: onScreen ? missingSteps(nodes) : nil) {
      if onScreen { await loadSteps(nodes) }
    }
    .task(id: "\(online):\(activePath ?? "")") { await readStatus() }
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

  private func groups(_ nodes: [HomeNode]) -> [ProjectSessionGroup] {
    let sort = (project == nil ? host.noProject?.sessionSort : project?.sessionSort) ?? .activity
    let order = project == nil ? host.noProject?.sessionOrder : project?.sessionOrder
    return ProjectSessionOrder.groups(
      nodes, sort: sort, order: order, pinnedSort: host.noProject?.pinnedSessionSort ?? .pin,
      pinnedOrder: host.noProject?.pinnedSessionOrder)
  }

  /// A group's title; the rest ordered by name or by hand take one only under Pinned.
  private func title(_ kind: ProjectSessionGroup.Kind, pinnedShown: Bool) -> Text? {
    switch kind {
    case .pinned: Text("Pinned")
    case .today: Text("Today")
    case .yesterday: Text("Yesterday")
    case .thisWeek: Text("Earlier this week")
    case .month(let date):
      Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        ? Text(date, format: .dateTime.month(.wide)) : Text(date, format: .dateTime.month(.wide).year())
    case .all: pinnedShown ? Text("Sessions") : nil
    }
  }

  /// A parent's row, and what hangs under it as the row below.
  @ViewBuilder private func rows(_ node: HomeNode) -> some View {
    let open = app.folds.isOpen(node)
    let group = HomeGroup(node)
    switch node.kind {
    case .session(let summary):
      SessionNodeRow(
        node: node, summary: summary, group: group, line: runs.line(host, summary), open: open, inProject: true,
        request: asker(node).flatMap { request($0) }
      ) {
        app.folds.set(node, open: !open)
      }
      .equatable()
      let swarmMembers = host.swarmSidebarMembers(for: summary)
      if !swarmMembers.isEmpty {
        ForEach(swarmMembers) { member in
          SwarmSessionMemberRow(
            member: member,
            leadingIndent: 52,
            trailingPadding: 20,
            offline: host.isOffline
          ) {
            app.openSwarmSidebarMember(host: host, coordinator: summary, member: member)
          }
        }
      }
    case .task(let task):
      TaskNodeRow(node: node, task: task, group: group, open: open, view: views.view(host, task.id), inProject: true) {
        app.folds.set(node, open: !open)
      }
    }
    if open, !node.children.isEmpty {
      TreeKidsRow(node: node, views: views, runs: runs)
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

  @ToolbarContentBuilder private func toolbar(sessionCount: Int) -> some ToolbarContent {
    if showsBadgedBackButton {
      ToolbarItem(placement: .topBarLeading) {
        SessionBackButton(count: waitingElsewhere) { dismiss() }
      }
      .kettuSharedBackgroundHidden()
    }
    ToolbarItem(placement: .principal) {
      titleControl(sessionCount: sessionCount)
    }
    let activeBots = botsAtWork
    if let first = activeBots.first {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          showingActiveBots = true
        } label: {
          BotAvatarView(
            avatar: first.bot.avatar,
            size: 28,
            isPrivate: first.bot.isPrivate,
            host: first.home,
            botId: first.bot.id,
            fallbackName: first.bot.name
          )
          .overlay(alignment: .bottomTrailing) {
            if activeBots.count > 1 {
              Text("\(activeBots.count)")
                .font(Typography.scaled(9.5, .bold, relativeTo: .caption2))
                .foregroundStyle(.white)
                .frame(minWidth: 15, minHeight: 15)
                .background(Palette.primaryInk, in: Circle())
                .offset(x: 6, y: 4)
            } else {
              TypingBadge(live: first.home.state.isConnected).scaleEffect(0.8).offset(x: 6, y: 4)
            }
          }
        }
        .accessibilityLabel(Text("\(first.bot.name) is working here"))
      }
      KettuToolbarSpacer()
    }
    if let project {
      ToolbarItem(placement: .topBarTrailing) {
        menu(project)
      }
    }
  }

  /// 方案 D 顶栏中部控件：居中项目标志 + 名称 + 下拉箭，点击弹出原生系统项目切换与自定义图标菜单。
  @ViewBuilder private func titleControl(sessionCount: Int) -> some View {
    let maxWidth: CGFloat = botsAtWork.isEmpty ? 238 : 184
    if hasTitleMenu {
      let choices = switcherChoices
      let duplicateNames = Set(
        Dictionary(grouping: choices.compactMap(\.project), by: \.name)
          .filter { $0.value.count > 1 }
          .keys
      )
      let menuInk = UIColor(Palette.ink).resolvedColor(
        with: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
      )
      let selection = Binding<String?>(
        get: { activePath },
        set: { switchProject(to: $0) }
      )
      Menu {
        Picker("Projects on \(host.displayName)", selection: selection) {
          ForEach(choices) { choice in
            let sessionLine = Text("^[\(choice.nodes.count) session](inflect: true)")
            let subtitleText: Text =
              if let itemProject = choice.project, duplicateNames.contains(itemProject.name) {
                Text("\(Text(verbatim: NewSessionView.shortPath(itemProject.path))) · \(sessionLine)")
              } else {
                sessionLine
              }
            Label {
              choice.name
              subtitleText
            } icon: {
              Image(
                projectIcon: choice.project?.icon,
                repo: choice.project?.isRepository == true,
                dashed: choice.project == nil,
                colorScheme: colorScheme
              )
            }
            .tag(choice.project?.path as String?)
          }
        }
        .pickerStyle(.inline)
        if project != nil {
          Section {
            Button {
              editingProject = true
            } label: {
              Label {
                Text("Edit project…")
              } icon: {
                Image(icon: .edit, tint: menuInk)
              }
            }
            .disabled(!online)
          }
        }
      } label: {
        titleLabel(sessionCount: sessionCount, showsCaret: true)
          .frame(maxWidth: maxWidth)
          .contentShape(Rectangle())
      }
      .menuOrder(.fixed)
      .menuIndicator(.hidden)
      .buttonStyle(.plain)
      .tint(Palette.ink)
      .accessibilityHint(Text("Switch project"))
    } else {
      titleLabel(sessionCount: sessionCount, showsCaret: false)
        .frame(maxWidth: maxWidth)
    }
  }

  /// 居中双行项目标题视图：主行项目图标 + 项目名 + 可选下拉箭，副行恢复宿主机 OS 图标 + 会话数。
  private func titleLabel(sessionCount: Int, showsCaret: Bool) -> some View {
    VStack(spacing: 1) {
      HStack(spacing: 6) {
        if let project {
          ProjectIconMark(
            icon: project.icon,
            size: 17,
            fallback: .folder(repo: repo),
            dynamicType: false
          )
          .fixedSize()
        } else {
          DashedFolder(size: 17)
            .fixedSize()
        }
        name
          .font(.headline)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.tail)
        if showsCaret {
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
        Text("\(Text(verbatim: host.displayName)) · \(Text("^[\(sessionCount) session](inflect: true)"))")
          .lineLimit(1)
          .truncationMode(.middle)
      }
      .font(.caption)
      .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .combine)
  }

  /// The project's panels, opened on its latest session in its own folder, and what the desktop's
  /// project menu does.
  private func menu(_ project: Project) -> some View {
    Menu {
      if let session = item.panelSession {
        Section {
          ForEach([SessionPanel.files, .changes, .artifacts]) { panel in
            Button {
              app.open(.sessionPanel(SessionRef(hostId: host.id, sessionId: session.id), panel))
            } label: {
              Label(panel.title, image: panel.icon)
            }
          }
        }
      }
      Section {
        Button {
          importing = true
        } label: {
          Label("Import sessions…", image: .download)
        }
        .disabled(!online || project.missing)
        if host.terminalAllowed {
          Button {
            pushed = .terminal
          } label: {
            Label("Open in terminal", image: .terminal)
          }
          .disabled(!online || project.missing)
        }
        if repo {
          Button {
            pushed = .worktreeSettings
          } label: {
            Label("Worktree settings…", image: .gitFork)
          }
          .disabled(!online || project.missing)
        }
        if !worktrees.isEmpty {
          Button {
            pushed = .worktrees
          } label: {
            Label("Worktrees \(worktrees.count)", image: .branch)
          }
        }
        Button {
          editingProject = true
        } label: {
          Label("Edit project…", image: .edit)
        }
        .disabled(!online)
      }
      Section {
        Button {
          askingArchive = true
        } label: {
          Label("Archive project…", image: .archive)
        }
        .disabled(!online)
        Button("Remove project…", image: .trash, role: .destructive) { askingRemove = true }
          .destructiveMenuIcon()
          .disabled(!online || removing)
      }
    } label: {
      Image(icon: .more)
    }
    .menuOrder(.fixed)
    .accessibilityLabel("Project options")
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

  /// 当前项目下正在运行或待审批的 Bot 工作会话清单（按最近更新时间倒序），供右上角只读活跃任务浮层展示。
  private var botsAtWork: [ProjectBotWorkItem] {
    guard let activePath else { return [] }
    let activeSummaries = host.summaries.values
      .filter {
        $0.origin == .botWork && $0.archivedAt == nil && ($0.working || $0.waits) && !$0.scratch
          && $0.projectPath == activePath
      }
      .sorted { $0.updatedAt > $1.updatedAt }
    return activeSummaries.compactMap { summary -> ProjectBotWorkItem? in
      guard let ref = summary.bot else { return nil }
      let homes = ([ref.homeHostId.flatMap(app.host)].compactMap { $0 }) + [host] + app.hosts
      for home in homes {
        if let bot = home.bot(ref.botId) {
          return ProjectBotWorkItem(bot: bot, home: home, summary: summary)
        }
      }
      return nil
    }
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
  private var startAgent: (id: String, model: String)? {
    let agents = host.agents.menuAgents
    let last = app.lastSessionPlace
    let wanted = last?.host === host ? last?.agentId ?? "claude-code" : "claude-code"
    guard let id = agents.contains(where: { $0.id == wanted }) ? wanted : agents.first?.id else { return nil }
    let options = host.agentOptions.first { $0.agentId == id }?.startConfig(picks: [:]) ?? []
    let model = options.first { $0.category == .model && !$0.isBoolean }?.valueName
    return (id, model ?? host.agentName(id))
  }

  // MARK: What the rows read

  /// The session whose request a parent's row names: its own, its sub-agent's, else a child's.
  private func asker(_ node: HomeNode) -> SessionSummary? {
    guard let session = node.session else { return nil }
    if session.waits { return session }
    return node.askingSubagent ?? node.askingChild?.asking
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

  /// The running sessions a row shows: the parents' own, and the children of open ones.
  private func followed(_ nodes: [HomeNode]) -> [HomeSession] {
    nodes.flatMap { node -> [HomeSession] in
      var rows: [HomeSession] = []
      if let summary = node.session, summary.status.isRunning { rows.append((host, summary)) }
      guard app.folds.isOpen(node) else { return rows }
      for child in node.children {
        if case .session(let summary) = child.kind, summary.status.isRunning { rows.append((host, summary)) }
      }
      return rows
    }
  }

  /// The tasks whose steps hang open, whose rounds the rows show.
  private func opened(_ nodes: [HomeNode]) -> [HomeNode] {
    nodes.filter { $0.isTask && app.folds.isOpen($0) }
  }

  /// The step sessions of the tasks shown that the list does not have yet.
  private func missingSteps(_ nodes: [HomeNode]) -> String {
    guard online else { return "" }
    return nodes.compactMap { node -> String? in
      guard let task = node.task else { return nil }
      let missing = task.steps.compactMap(\.sessionId).filter { host.summaries[$0] == nil }
      return missing.isEmpty ? nil : "\(task.id):\(missing.joined(separator: ","))"
    }
    .joined(separator: ";")
  }

  private func loadSteps(_ nodes: [HomeNode]) async {
    for node in nodes {
      guard let task = node.task, online,
        task.steps.contains(where: { $0.sessionId.map { host.summaries[$0] == nil } ?? false })
      else { continue }
      await host.loadTaskSessions(task.id)
    }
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
        dismiss()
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
        dismiss()
      } catch {
        failure = error.localizedDescription
      }
    }
  }

  /// 读取当前项目是否为 Git 仓库以及 Worktree 分支模板；切换项目时忽略已取消或过期的回调。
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
  let agent: (id: String, model: String)?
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
            Text(verbatim: agent.model)
              .font(Typography.scaled(14.5, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
          }
          .padding(.horizontal, 12)
          .frame(height: 38)
          .background(Palette.subtle, in: Capsule())
        }
      }
      .padding(.leading, 18)
      .padding(.trailing, 8)
      .frame(height: 54)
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

/// 项目内活跃 Bot 工作会话条目。
private struct ProjectBotWorkItem: Identifiable {
  let bot: BotView
  let home: HostModel
  let summary: SessionSummary

  var id: String { summary.id }
}

/// 项目右上角活跃 Bot 头像点开的只读活跃任务浮层：列出正在此项目干活的 Bot，
/// 可进入只读工作会话查看进展，或一键打开对应 Bot 主页。
private struct ProjectBotsAtWorkSheet: View {
  let host: HostModel
  let projectName: String
  let items: [ProjectBotWorkItem]

  @Environment(AppModel.self) private var app
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked
  @Environment(\.dismiss) private var dismiss
  @Environment(\.inSplitLayout) private var inSplitLayout

  var body: some View {
    NavigationStack {
      List {
        if items.isEmpty {
          ContentUnavailableView(
            "No Bots working here",
            image: .taskDaily,
            description: Text("Active Bot tasks in \(projectName) appear here.")
          )
          .listRowBackground(Color.clear)
        } else {
          Section {
            ForEach(items) { item in
              VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 11) {
                  BotAvatarView(
                    avatar: item.bot.avatar,
                    size: 40,
                    status: item.summary.waits ? .needsYou : .running,
                    isPrivate: item.bot.isPrivate,
                    host: item.home,
                    botId: item.bot.id,
                    fallbackName: item.bot.name,
                    ground: Palette.card
                  )
                  VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                      Text(verbatim: item.bot.name)
                        .font(Typography.scaled(15, .semibold, relativeTo: .callout))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                      if item.summary.waits {
                        Text("Needs you")
                          .font(Typography.scaled(10.5, .semibold, relativeTo: .caption2))
                          .foregroundStyle(Palette.att)
                          .padding(.horizontal, 6)
                          .padding(.vertical, 2)
                          .background(Palette.attTint, in: Capsule())
                      } else {
                        DotMatrix(phase: .chase, size: 12)
                      }
                    }
                    Text(verbatim: item.summary.shownTitle)
                      .font(Typography.scaled(13.5, relativeTo: .footnote))
                      .foregroundStyle(Palette.ink2)
                      .lineLimit(2)
                  }
                  Spacer(minLength: 4)
                }

                HStack(spacing: 8) {
                  Button {
                    dismiss()
                    app.open(SessionRef(hostId: host.id, sessionId: item.summary.id), regular: inSplitLayout)
                  } label: {
                    Label("View work session", image: .external)
                  }
                  .buttonStyle(.secondary(.small))

                  Button {
                    dismiss()
                    app.open(BotRef(hostId: item.home.id, botId: item.bot.id))
                  } label: {
                    Text("Open \(item.bot.name)")
                  }
                  .buttonStyle(.primary(.small))
                }
              }
              .padding(.vertical, 4)
            }
          } footer: {
            Text("Bot work sessions are read-only. Tell the Bot from its page or the session footer to steer.")
          }
        }
      }
      .navigationTitle("Bots active in \(projectName)")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .fontWeight(.semibold)
        }
      }
    }
    .presentationDetents([.medium, .large])
    .kettuSheet(desk: true)
  }
}
