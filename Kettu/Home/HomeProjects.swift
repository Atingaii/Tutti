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
  static func rows(for host: HostModel, hiddenBotIds: Set<String> = []) -> [HomeProject] {
    let buckets = HomeProjectGrouping.rows(
      homeTree: host.homeTree.map(\.core),
      botWorkNodes: host.projectBotWorkNodes(hiddenBotIds: hiddenBotIds).map(\.core),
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
  static func rows(_ hosts: [HostModel], hiddenBotIds: Set<String> = []) -> [HomeProject] {
    var loose: [HomeProject] = []
    var placed: [HomeProject] = []
    for host in hosts {
      for item in rows(for: host, hiddenBotIds: hiddenBotIds) {
        if item.project == nil { loose.append(item) } else { placed.append(item) }
      }
    }
    return loose + placed
  }

  var name: Text { project.map { Text(verbatim: $0.name) } ?? Text("No project") }

  /// 用于排序比较的纯文本名称（无项目返回空串，由 `isNoProject` 决定归位）。
  var sortName: String { project?.name ?? "" }

  /// Whether this project is pinned on its computer.
  var isPinned: Bool { project?.pinnedAt != nil }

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
  var isEmptyProject: Bool { project != nil && nodes.isEmpty }

  /// 构造供 `HomeProjectSorter` 使用的轻量排序描述符。
  var sortable: HomeSortableProject {
    HomeSortableProject(id: id, isNoProject: project == nil, name: sortName, updatedAt: updatedAt)
  }

  /// 当前项目下等待用户响应的请求数量（供折叠后的主机分组头聚合摘要）。
  var waitingCount: Int {
    guard case .waiting(let waitingNodes) = line else { return 0 }
    return waitingNodes.reduce(0) { $0 + max(1, $1.requests) }
  }

  /// 当前项目下正在运行的会话/任务数量（供折叠后的主机分组头聚合摘要）。
  var runningCount: Int {
    guard case .running(let runningNodes) = line else { return 0 }
    return runningNodes.count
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
    nodes.filter(\.needsYou).reduce(0) { $0 + max(1, $1.requests) }
  }

  /// 展开树折叠态使用的独立运行中会话/任务计数（不受待审批优先级遮蔽）。
  var treeRunningCount: Int {
    nodes.count { HomeGroup($0) == .running }
  }

  /// 供 `HomeTreeExpansion.resolve` 使用的轻量元数据。
  var treeMeta: HomeTreeProjectMeta {
    HomeTreeProjectMeta(id: foldKey, isEmpty: nodes.isEmpty, hasActiveAttention: hasActiveAttention)
  }

  /// 按项目在桌面端保存的会话排序规则（置顶优先，其余遵循 `sessionSort`/`sessionOrder`）排列后的全部根会话。
  var orderedTreeNodes: [HomeNode] {
    let sort = (project == nil ? host.noProject?.sessionSort : project?.sessionSort) ?? .activity
    let order = project == nil ? host.noProject?.sessionOrder : project?.sessionOrder
    let groups = ProjectSessionOrder.groups(
      nodes,
      sort: sort,
      order: order,
      pinnedSort: host.noProject?.pinnedSessionSort ?? .pin,
      pinnedOrder: host.noProject?.pinnedSessionOrder
    )
    return groups.flatMap(\.nodes)
  }

  /// 展开树实际展示的子会话列表：严格按 `ProjectSessionOrder` 排序后应用 5 条截断与活跃保活。
  var visibleTreeNodes: [HomeNode] {
    HomeTreeSessionLimiter.limit(orderedTreeNodes) { node in
      node.needsYou || HomeGroup(node) == .running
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

  /// Pins or unpins this project on its host.
  @MainActor func togglePin() {
    guard let project else { return }
    let host = host
    let nextPinned = project.pinnedAt == nil
    Task {
      do { try await host.client.pinProject(project.path, pinned: nextPinned) } catch {
        host.actionError = host.words(for: error)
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

  var hasUnread: Bool { !unreadSessions.isEmpty || !unreadTasks.isEmpty }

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

/// A project's mark on the tile Home leads its row with: its own icon, else the app's two blue
/// folder, with a branch for a Git repository; No project's folder is dashed.
struct ProjectTile: View {
  let project: Project?

  var body: some View {
    MarkTile(size: .small, white: true) {
      if let project {
        ProjectIconMark(
          icon: project.icon, size: 17, fallback: .folder(repo: project.isRepository), dynamicType: false)
      } else {
        DashedFolder()
      }
    }
  }
}

/// Direct drag-and-drop reorder configuration passed to Home project rows when Sort == Custom.
struct HomeProjectDragHandler {
  let canDrag: Bool
  let isDragging: Bool
  let draggingId: () -> String?
  let onBeginDrag: () -> Void
  let onReorder: (_ sourceId: String, _ target: HomeProject) -> Void
  let onEndDrag: () -> Void
}

/// Live in-place drag-to-reorder delegate for Home project rows.
struct HomeProjectDropDelegate: DropDelegate {
  let target: HomeProject
  let draggingId: () -> String?
  let onReorder: (_ sourceId: String, _ target: HomeProject) -> Void
  let onEndDrag: () -> Void

  func dropEntered(info: DropInfo) {
    guard let sourceId = draggingId(), sourceId != target.id else { return }
    onReorder(sourceId, target)
  }

  func dropUpdated(info: DropInfo) -> DropProposal? {
    DropProposal(operation: .move)
  }

  func performDrop(info: DropInfo) -> Bool {
    onEndDrag()
    return true
  }
}

/// A project on Home, two lines high whatever happens in it: the tile, the name and its latest
/// activity, then one line of its state, with the computer at the end when several are shown.
/// A tap opens the project, a long press shows its latest sessions with what can be done to it
/// (or drags directly to reorder when Sort = Custom), and a swipe marks it read.
struct HomeProjectRow: View, Equatable {
  let item: HomeProject
  /// The running turn the line names, from its session.
  let run: RunLine?
  /// Several computers are shown, so an offline one's projects say so.
  let several: Bool
  /// 是否在第二行末尾展示机器胶囊（平铺多机时开启；按电脑分组或单机时关闭以释放摘要宽度）。
  var showHostPill = true
  /// Tighter host pill width cap for narrow split sidebars (`280pt` / `304pt`).
  var compactHostPill = false
  /// Optional override when tapping a project (e.g. iPad sidebar pushing inside the sidebar).
  var onOpen: (() -> Void)? = nil
  /// Non-nil when direct hold-and-drag reorder is active (Sort == Custom).
  var drag: HomeProjectDragHandler? = nil
  @Environment(AppModel.self) private var app
  @State private var removing = false
  @State private var archiving = false
  @State private var editingProject = false

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.item == rhs.item && lhs.run == rhs.run && lhs.several == rhs.several && lhs.showHostPill == rhs.showHostPill
      && lhs.compactHostPill == rhs.compactHostPill && lhs.drag?.canDrag == rhs.drag?.canDrag
      && lhs.drag?.isDragging == rhs.drag?.isDragging
  }

  private var host: HostModel { item.host }
  private var live: Bool { host.state.isConnected }

  var body: some View {
    let line = item.line
    let waits = if case .waiting = line { true } else { false }
    let runs = if case .running = line { true } else { false }
    let unread = if case .unread = line { true } else { false }
    let rowView = Button(action: open) {
      Row(
        title: item.name,
        time: (waits || runs) && live ? nil : time(at: .now),
        clock: (waits || runs) && live ? RowClock(every: 30) { time(at: $0) } : nil,
        unread: unread,
        pinned: item.isPinned
      ) {
        ProjectTile(project: item.project)
          .overlay(alignment: .topTrailing) {
            if waits { AskDot(ground: Palette.app).offset(x: 3, y: -3) }
          }
          .overlay(alignment: .bottomTrailing) {
            if runs { TypingBadge(live: live).offset(x: 7, y: 4) }
          }
      } extra: {
        HStack(spacing: 0) {
          second(line)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(0)
          if showHostPill {
            Spacer(minLength: 8)
              .layoutPriority(-2)
            HomeHostFact(host: host, compact: compactHostPill)
          }
        }
        .font(Typography.facts)
      }
      .opacity(host.isOffline ? 0.45 : (drag?.isDragging == true ? 0.65 : 1))
      .scaleEffect(drag?.isDragging == true ? 1.01 : 1)
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
    .contextMenu {
      HomeProjectContextMenu(
        item: item,
        includeOpenProject: false,
        onEditProject: { editingProject = true },
        onRequestArchive: { archiving = true },
        onRequestRemove: { removing = true }
      )
    } preview: {
      HomeProjectPeek(item: item, app: app)
        .environment(app)
    }
    .swipeActions(edge: .trailing) {
      if item.hasUnread {
        SwipeButton(title: Text("Mark as read"), icon: .checkDouble, color: Palette.control) {
          item.markAllRead()
        }
      }
    }
    .removeProjectConfirmation($removing, host: host, project: item.project) {
      item.removeProject()
    }
    .alert(
      Text("Archive \u{201C}\(item.project?.name ?? "")\u{201D}?"),
      isPresented: $archiving
    ) {
      Button("Archive", role: .destructive) { item.archiveProject() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Its sessions are archived and hidden from Home. The folder on \(host.displayName) stays.")
    }
    .sheet(isPresented: $editingProject) {
      if let project = item.project { EditProjectSheet(host: host, project: project) }
    }

    if let drag, drag.canDrag {
      rowView
        .onDrag {
          drag.onBeginDrag()
          return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(
          of: [.plainText],
          delegate: HomeProjectDropDelegate(
            target: item,
            draggingId: drag.draggingId,
            onReorder: drag.onReorder,
            onEndDrag: drag.onEndDrag
          )
        )
    } else {
      rowView
    }
  }

  private func time(at now: Date) -> Text {
    let at = item.updatedAt
    guard at > 0 else { return Text(verbatim: "") }
    switch item.line {
    case .waiting, .running: return Text(verbatim: RelativeTime.short(at, now: now))
    default: return Text(verbatim: RelativeTime.clock(at))
    }
  }

  @ViewBuilder private func second(_ line: HomeProject.Line) -> some View {
    if host.signal == .connecting {
      HStack(spacing: 5) {
        ConnectionMark(signal: host.signal, size: 7)
        Text("Connecting to \(host.displayName)…")
      }
      .foregroundStyle(Palette.ink3)
    } else if several && host.isOffline {
      Text("\(host.displayName) is offline").foregroundStyle(Palette.ink3)
    } else {
      switch line {
      case .waiting(let nodes):
        let count = nodes.reduce(0) { $0 + max(1, $1.requests) }
        let title = nodes[0].waitingTitle
        (count == 1 ? Text("Waiting · \(title)") : Text("\(count) waiting · \(title)"))
          .foregroundStyle(Palette.att)
      case .running(let nodes) where nodes.count == 1:
        running(nodes[0]).foregroundStyle(Palette.ink2)
      case .running(let nodes):
        let titles = nodes.map { $0.runningSession?.shownTitle ?? $0.title }.joined(separator: ", ")
        Text("\(nodes.count) running · \(titles)").foregroundStyle(Palette.ink2)
      case .stopped(let node, let summary):
        stopped(node, summary)
      case .unread(let node):
        latest(node).foregroundStyle(Palette.ink2)
      case .latest(let node):
        latest(node).foregroundStyle(Palette.ink3)
      case .empty:
        Text("No sessions yet").foregroundStyle(Palette.faint)
      }
    }
  }

  /// The agent's mark, the session and its plan's step; a task's ring, title and the step it is at.
  @ViewBuilder private func running(_ node: HomeNode) -> some View {
    HStack(spacing: 5) {
      if let task = node.task {
        TaskRing(task: task, size: 13, line: 2)
        Text(verbatim: [task.title, TaskStepWords.at(task)].compactMap { $0 }.joined(separator: " · "))
      } else if let summary = node.runningSession {
        AgentMark(summary.agentId, size: 14)
        if let plan = run?.plan {
          Text(verbatim: "\(summary.shownTitle) · \(plan.number)/\(plan.total)")
        } else {
          Text(verbatim: summary.shownTitle)
        }
      }
    }
  }

  /// "5-hour limit · resets 5:27", or "Failed · " and the session, in red.
  @ViewBuilder private func stopped(_ node: HomeNode, _ summary: SessionSummary) -> some View {
    HStack(spacing: 5) {
      switch RowEnding(summary) {
      case .limit(let limit)?:
        LimitRing(percent: 100, size: 13, width: 2)
        if let limit, let resets = RowEnding.limit(limit).time(now: .now) {
          Text("\(Text("\(limit.label) limit")) · \(resets)")
        } else {
          RowEnding.limit(limit).line
        }
      default:
        Image(icon: .alert).font(Typography.icon(13))
        Text("Failed · \(summary.shownTitle)")
      }
    }
    .foregroundStyle(Palette.danger)
  }

  private func latest(_ node: HomeNode) -> some View {
    HStack(spacing: 5) {
      switch node.kind {
      case .session(let summary): AgentMark(summary.agentId, size: 14)
      case .task(let task): TaskRing(task: task, size: 13, line: 2)
      }
      Text(verbatim: node.title)
    }
  }

  private func open() {
    if let onOpen {
      onOpen()
    } else {
      item.openProjectPage(in: app)
    }
  }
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
      if let project = item.project {
        Button {
          item.togglePin()
        } label: {
          Label {
            project.pinnedAt == nil ? Text("Pin project") : Text("Unpin project")
          } icon: {
            Image(icon: project.pinnedAt == nil ? .pin : .unpin)
          }
        }
        .disabled(!live)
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

/// The step a running task is at, as its row says it: "Build 2/4", or "Frontend +1" while several
/// steps are.
enum TaskStepWords {
  static func at(_ task: TaskSummary) -> String? {
    let current = task.steps.filter { $0.state == .running || $0.state == .needsYou || $0.state == .error }
    guard let first = current.first else { return nil }
    if current.count > 1 { return "\(first.name) +\(current.count - 1)" }
    guard let at = task.at else { return first.name }
    return "\(first.name) \(at)/\(task.steps.count)"
  }
}

/// What a long press on a project shows above its menu: the project, its computer and how many
/// sessions it has, then its latest few.
private struct HomeProjectPeek: View {
  let item: HomeProject
  let app: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        ProjectTile(project: item.project)
        VStack(alignment: .leading, spacing: 1) {
          item.name.font(Typography.body.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
          HStack(spacing: 4) {
            HostIcon(item.host.info, size: 11, relativeTo: .footnote)
            Text("\(Text(verbatim: item.host.displayName)) · \(Text("^[\(item.nodes.count) session](inflect: true)"))")
          }
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
        }
      }
      .padding(.bottom, 8)
      if item.nodes.isEmpty {
        Text("No sessions yet").font(Typography.facts).foregroundStyle(Palette.faint).padding(.vertical, 6)
      }
      ForEach(item.nodes.prefix(4)) { node in row(node) }
    }
    .padding(16)
    .frame(width: 340, alignment: .leading)
    .background(Palette.card)
  }

  private func row(_ node: HomeNode) -> some View {
    let summary = node.session
    let unread = node.unseen
    let runs = node.running && !node.needsYou
    return HStack(spacing: 12) {
      Group {
        if let task = node.task {
          TaskMark(task: task, size: 30)
        } else if let summary {
          Bubble { summary.mark }
        }
      }
      .overlay(alignment: .topTrailing) {
        if node.needsYou { AskDot(ground: Palette.card).offset(x: 3, y: -3) }
      }
      .overlay(alignment: .bottomTrailing) {
        if runs { TypingBadge(live: item.host.state.isConnected).offset(x: 7, y: 4) }
      }
      HStack(spacing: 5) {
        Text(verbatim: node.title)
          .font(Typography.body)
          .fontWeight(unread ? .semibold : .medium)
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        if let summary, summary.isBotWork {
          if let botRef = summary.bot {
            let resolved = app.resolveBot(for: botRef, fallbackHost: item.host)
            BotOriginBadge(ref: botRef, bot: resolved?.bot, botHost: resolved?.host, compact: true)
          } else {
            Image(icon: .bot)
              .font(Typography.icon(12))
              .foregroundStyle(Palette.ink3)
          }
        }
      }
      Spacer(minLength: 8)
      HStack(spacing: 5) {
        if let summary, runs, node.host.reportsRunState, let plan = RunLine(summary: summary).plan {
          PlanProgressRing(done: plan.done, total: plan.total, currentStep: plan.number)
          Text(verbatim: "\(plan.number)/\(plan.total) ·")
        }
        if unread { UnreadDot() }
        Text(verbatim: runs || node.needsYou ? RelativeTime.short(node.updatedAt) : RelativeTime.clock(node.updatedAt))
      }
      .font(Typography.facts)
      .foregroundStyle(Palette.ink3)
      .monospacedDigit()
      .fixedSize()
    }
    .padding(.vertical, 6)
  }
}
