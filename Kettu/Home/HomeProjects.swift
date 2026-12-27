import KettuKit
import SwiftUI

/// A row of Home's Projects: a project on a computer, or the computer's sessions started without
/// one, with its parents the latest first.
struct HomeProject: Identifiable, Equatable {
  let host: HostModel
  /// Nil for No project.
  let project: Project?
  let nodes: [HomeNode]

  var id: String { "\(host.id)/\(project?.path ?? ":none")" }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.project == rhs.project && lhs.nodes == rhs.nodes
  }

  /// Builds one host's project rows: `No project` fixed first (when scratch sessions or tasks exist),
  /// then pinned projects (by `pinnedProjectOrder` then `pinnedAt`), then unpinned projects in host order.
  static func rows(for host: HostModel, shownBotIds: Set<String> = []) -> [HomeProject] {
    let buckets = HomeProjectGrouping.rows(
      homeTree: host.homeTree.map(\.core),
      botWorkNodes: host.projectBotWorkNodes(shownBotIds: shownBotIds).map(\.core),
      projects: host.projects,
      noProject: host.noProject
    )
    return buckets.map { bucket in
      HomeProject(
        host: host,
        project: bucket.project,
        nodes: bucket.nodes.map { HomeNode(host: host, core: $0) }
      )
    }
  }

  /// No project first, one for each computer that has such sessions, then each computer's
  /// projects in the order it keeps, the computers in this iPhone's order. Archived projects are
  /// left out; a pinned one keeps its place, as the phone pins none.
  static func rows(_ hosts: [HostModel], shownBotIds: Set<String> = []) -> [HomeProject] {
    var loose: [HomeProject] = []
    var placed: [HomeProject] = []
    for host in hosts {
      for item in rows(for: host, shownBotIds: shownBotIds) {
        if item.project == nil { loose.append(item) } else { placed.append(item) }
      }
    }
    return loose + placed
  }

  var name: Text { project.map { Text(verbatim: $0.name) } ?? Text("No project") }

  /// 用于排序比较的纯文本名称（无项目返回空串，由 `isNoProject` 决定归位）。
  var sortName: String { project?.name ?? "" }

  /// When this project (or No project) was pinned; nil when not pinned.
  var pinnedAt: Double? { project != nil ? project?.pinnedAt : host.noProject?.pinnedAt }

  /// Pin scope for this project (or No project): `.sidebar` for global, else nil when pinned on its computer.
  var pinScope: PinScope? { project != nil ? project?.pinScope : host.noProject?.pinScope }

  /// Effective pin place when pinned (`nil` when unpinned; `.sidebar` for global, else `.global`).
  var effectivePinScope: PinScope? {
    guard pinnedAt != nil else { return nil }
    return pinScope == .sidebar ? .sidebar : .global
  }

  /// Whether this project (or No project) is pinned.
  var isPinned: Bool { pinnedAt != nil }

  /// Archived session count for this project (or No project).
  var archivedCount: Int {
    host.archivedSessions.count { summary in
      if let path = project?.path { return !summary.scratch && summary.projectPath == path }
      return summary.scratch
    }
  }

  /// The per-project session sort mode saved on the host.
  var currentSessionSort: SessionSort {
    (project == nil ? host.noProject?.sessionSort : project?.sessionSort) ?? .activity
  }

  /// 是否尚无任何会话（用于「显示/隐藏无会话项目」过滤）。
  /// 会话列表没能读到时无从判断，不算空项目。
  var isEmptyProject: Bool { project != nil && nodes.isEmpty && host.gaps[.sessions] != .whole }

  /// 构造供 `HomeProjectSorter` 使用的轻量排序描述符。
  var sortable: HomeSortableProject {
    HomeSortableProject(id: id, isNoProject: project == nil, name: sortName, updatedAt: updatedAt)
  }

  /// 当前项目下等待用户响应的请求数量（供折叠后的主机分组头聚合摘要）。
  var waitingCount: Int {
    nodes.reduce(0) { $1.needsYou ? $0 + max(1, $1.requests) : $0 }
  }

  /// 当前项目下正在运行的会话/任务数量（供折叠后的主机分组头聚合摘要）。
  var runningCount: Int {
    nodes.contains(where: \.needsYou) ? 0 : treeRunningCount
  }

  /// 展开树模式下在 `HomeFolds` 中使用的项目折叠键。
  var foldKey: String {
    homeProjectFoldKey(hostId: host.id, projectPath: project?.path)
  }

  /// 当前项目下是否存在等待审批或运行中的活跃会话/任务（用于默认展开判定与保活）。
  var hasActiveAttention: Bool {
    nodes.contains { $0.needsYou || HomeGroup($0) == .running }
  }

  /// 展开树折叠态使用的独立待审批请求计数。
  var treeWaitingCount: Int {
    waitingCount
  }

  /// 展开树折叠态使用的独立运行中会话/任务计数（不受待审批优先级遮蔽）。
  var treeRunningCount: Int {
    nodes.count { HomeGroup($0) == .running }
  }

  /// 供 `HomeTreeExpansion.resolve` 使用的轻量元数据。
  var treeMeta: HomeTreeProjectMeta {
    HomeTreeProjectMeta(id: foldKey, isEmpty: nodes.isEmpty, hasActiveAttention: hasActiveAttention)
  }

  /// Its sessions and tasks in the order its computer keeps for it, the pinned ones first, with one
  /// row for each Bot that has several work sessions here.
  var rows: [HomeRow] {
    let sort = (project == nil ? host.noProject?.sessionSort : project?.sessionSort) ?? .activity
    let order = project == nil ? host.noProject?.sessionOrder : project?.sessionOrder
    return ProjectSessionOrder.groups(
      nodes,
      foldingIn: project?.path,
      sort: sort,
      order: order,
      pinnedSort: host.noProject?.pinnedSessionSort ?? .pin,
      pinnedOrder: host.noProject?.pinnedSessionOrder
    )
    .flatMap(\.rows)
  }

  /// The rows Home shows of it: the first five, and any other that waits for the user or runs.
  var visibleRows: [HomeRow] {
    HomeTreeSessionLimiter.limit(rows) { row in
      row.nodes.contains { $0.needsYou || HomeGroup($0) == .running }
    }
  }

  /// 打开该项目的项目会话页（无项目会话则进入无项目页）。
  @MainActor func openProjectPage(in app: AppModel) {
    if let project {
      app.open(.project(hostId: host.id, path: project.path))
    } else {
      app.open(.noProject(hostId: host.id))
    }
  }

  /// 预选当前主机与项目进入新建会话页。
  @MainActor func startNewSession(in app: AppModel) {
    app.startNewSession(
      NewSessionTarget(hostId: host.id, projectPath: project?.path, noProject: project == nil))
  }

  /// 将该项目下全部未读会话与任务标为已读。
  @MainActor func markAllRead() {
    let host = host
    for summary in unreadSessions { host.markUnread(summary.id, false) }
    for task in unreadTasks {
      Task {
        do { _ = try await host.client.updateTask(task.id, unread: false) } catch {
          host.actionError = host.words(for: error)
        }
      }
    }
  }

  /// Sets per-project session sort order on its host (`projects.setSessionSort`).
  @MainActor func setSessionSort(_ sort: SessionSort) {
    let host = host
    let group: SessionSortGroup = project.map { .project($0.path) } ?? .noProject
    Task {
      do { try await host.client.setSessionSort(sort, for: group) } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  /// Archives this project and its sessions on its host (`projects.archive`).
  @MainActor func archiveProject() {
    guard let project else { return }
    let host = host
    Task {
      do { _ = try await host.client.archiveProject(project.path) } catch {
        host.actionError = host.words(for: error)
      }
    }
  }

  /// 从主机移除该项目（仅从列表移除，不删除磁盘目录）。
  @MainActor func removeProject() {
    guard let project else { return }
    let host = host
    Task {
      do { try await host.client.removeProject(project.path) } catch { host.actionError = host.words(for: error) }
    }
  }

  /// Its latest activity: its latest parent's, else when the project was last opened.
  var updatedAt: Double { nodes.first?.updatedAt ?? project?.lastOpenedAt ?? 0 }

  /// What its second line says, the most pressing first: what waits for the user, what runs, a
  /// turn a plan limit or an error stopped, what the user has not seen, else the latest.
  enum Line: Equatable {
    case waiting([HomeNode])
    case running([HomeNode])
    case stopped(HomeNode, SessionSummary)
    case unread(HomeNode)
    case latest(HomeNode)
    case empty
  }

  var line: Line {
    let waiting = nodes.filter(\.needsYou)
    if !waiting.isEmpty { return .waiting(waiting) }
    let running = nodes.filter { HomeGroup($0) == .running }
    if !running.isEmpty { return .running(running) }
    if let (node, summary) = stopped { return .stopped(node, summary) }
    if let unread = nodes.first(where: \.unseen) { return .unread(unread) }
    return nodes.first.map(Line.latest) ?? .empty
  }

  /// The latest parent a plan limit or an error stopped, while it is the latest here or the user
  /// has not looked at it since.
  private var stopped: (HomeNode, SessionSummary)? {
    for (index, node) in nodes.enumerated() {
      guard let summary = node.session else { continue }
      switch RowEnding(summary) {
      case .limit?, .failed?:
        if index == 0 || summary.attention != .none { return (node, summary) }
      default: continue
      }
    }
    return nil
  }

  /// The one session whose running turn the line names, for its plan.
  var runningSession: SessionSummary? {
    guard case .running(let nodes) = line, nodes.count == 1 else { return nil }
    return nodes[0].runningSession
  }

  /// Its sessions and tasks the user has not seen, sub-sessions included.
  var unreadSessions: [SessionSummary] {
    nodes.flatMap { node in
      ([node.session].compactMap { $0 } + node.children.compactMap(\.session)).filter { $0.attention == .unread }
    }
  }

  var unreadTasks: [TaskSummary] { nodes.compactMap(\.task).filter(\.unread) }

  var hasUnread: Bool {
    nodes.contains { node in
      node.unseen || node.children.contains { $0.session?.attention == .unread }
    }
  }

  /// The session whose panel opens its files, changes and artifacts: the latest that works in the
  /// project's own folder, else the latest.
  var panelSession: SessionSummary? {
    let sessions = nodes.lazy.compactMap(\.session)
    return sessions.first { $0.worktree == nil } ?? sessions.first
  }
}

extension HomeNode {
  var title: String { session?.shownTitle ?? task?.title ?? "" }

  /// The title of what waits for the user: the parent's own, else the child's that asks.
  var waitingTitle: String {
    if ownWaits { return title }
    return askingChild?.session?.shownTitle ?? title
  }

  /// The session whose turn runs here: its own, else the first child's.
  var runningSession: SessionSummary? {
    if let session, session.working { return session }
    return children.first(where: \.running)?.session ?? session
  }

  /// Done and not seen yet.
  var unseen: Bool { session?.attention == .unread || task?.unread == true }
}

/// Shared native long-press menu for Home project rows (both Project list and Expandable tree),
/// aligned 1:1 with `g1-shell-menu-project`:
/// - New session, Mark all as read
/// - Pin/Unpin project, Sort by (per-project session sort), Edit project…, Worktree settings…, Show archived (count)
/// - Files, Changes, Open in terminal
/// - Archive project…, Remove project…
struct HomeProjectContextMenu: View {
  let item: HomeProject
  /// Include "Open project" first in Expandable tree mode.
  let includeOpenProject: Bool
  let onEditProject: () -> Void
  let onRequestArchive: () -> Void
  let onRequestRemove: () -> Void
  @Environment(AppModel.self) private var app

  private var host: HostModel { item.host }
  private var live: Bool { host.state.isConnected }

  var body: some View {
    Section {
      if includeOpenProject {
        Button {
          item.openProjectPage(in: app)
        } label: {
          Label("Open project", image: .folderOpen)
        }
      }
      Button {
        item.startNewSession(in: app)
      } label: {
        Label("New session", image: .newSession)
      }
      .disabled(!live || item.project?.missing == true)
      Button {
        item.markAllRead()
      } label: {
        Label("Mark all as read", image: .checkDouble)
      }
      .disabled(!item.hasUnread)
    }

    Section {
      PinSystemMenuItem(target: PinPickerTarget(subject: .project(host, item.project)), disabled: !live)
      if let project = item.project {
        FollowMenuItem(subject: .project(hostId: host.id, path: project.path))
      }

      Menu {
        Picker(
          "Sort by",
          selection: Binding(
            get: { item.currentSessionSort },
            set: { item.setSessionSort($0) }
          )
        ) {
          Text("Recent").tag(SessionSort.activity)
          Text("Created").tag(SessionSort.created)
          Text("Name").tag(SessionSort.name)
          Text("Custom").tag(SessionSort.custom)
        }
      } label: {
        Label("Sort by", image: .sort)
        Text(sessionSortLabel(item.currentSessionSort))
      }
      .disabled(!live)

      if let project = item.project {
        Button(action: onEditProject) {
          Label("Edit project…", image: .edit)
        }
        .disabled(!live)

        if project.isRepository {
          Button {
            app.open(.projectWorktreeSettings(hostId: host.id, path: project.path))
          } label: {
            Label("Worktree settings…", image: .gitFork)
          }
          .disabled(!live || project.missing)
        }
      }

      let archived = item.archivedCount
      Button {
        app.open(.projectArchived(hostId: host.id, path: item.project?.path, repo: item.project?.isRepository == true))
      } label: {
        if archived > 0 {
          Label("Show archived (\(archived))", image: .archive)
        } else {
          Label("Show archived", image: .archive)
        }
      }
    }

    if let project = item.project {
      Section {
        if let session = item.panelSession {
          Button {
            app.open(.sessionPanel(SessionRef(hostId: host.id, sessionId: session.id), .files))
          } label: {
            Label(SessionPanel.files.title, image: SessionPanel.files.icon)
          }
          Button {
            app.open(.sessionPanel(SessionRef(hostId: host.id, sessionId: session.id), .changes))
          } label: {
            Label(SessionPanel.changes.title, image: SessionPanel.changes.icon)
          }
        }
        if host.terminalAllowed {
          Button {
            app.open(.projectTerminal(hostId: host.id, path: project.path, repo: project.isRepository))
          } label: {
            Label("Open in terminal", image: .terminal)
          }
          .disabled(!live || project.missing)
        }
      }

      Section {
        Button(action: onRequestArchive) {
          Label("Archive project…", image: .archive)
        }
        .disabled(!live)
        Button("Remove project…", image: .trash, role: .destructive, action: onRequestRemove)
          .destructiveMenuIcon()
          .disabled(!live)
      }
    }
  }

  private func sessionSortLabel(_ sort: SessionSort) -> LocalizedStringKey {
    switch sort {
    case .activity: "Recent"
    case .created: "Created"
    case .name: "Name"
    case .custom: "Custom"
    case .pin: "Pin order"
    }
  }
}
