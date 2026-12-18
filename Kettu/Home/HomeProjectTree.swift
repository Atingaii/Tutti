import KettuKit
import SwiftUI

/// 展开树模式下（方案 B2）的单个项目展开块：项目标题行 + 展开后的紧凑子会话行 + 底部内联脚标行。
/// 使用轻量独立子视图拆分层级，避免 Release 编译下过深 SwiftUI 泛型修饰链。
struct HomeTreeProjectSection: View {
  let item: HomeProject
  let isOpen: Bool
  let showHostPill: Bool
  let runs: RunLines
  var drag: HomeProjectDragHandler? = nil
  /// Optional active session ref highlighted in iPad sidebar.
  var selectedSession: SessionRef? = nil
  var onOpenProject: (() -> Void)? = nil
  let onToggle: () -> Void
  @Environment(AppModel.self) private var app

  var body: some View {
    HomeTreeProjectRow(
      item: item,
      isOpen: isOpen,
      showHostPill: showHostPill,
      drag: drag,
      onOpenProject: onOpenProject,
      onToggle: onToggle
    )
    .plainRow()

    if isOpen && !item.nodes.isEmpty {
      let visible = item.visibleTreeNodes
      ForEach(visible) { node in
        let isSelected: Bool = {
          guard let selectedSession, let summary = node.session else { return false }
          return selectedSession.hostId == item.host.id && selectedSession.sessionId == summary.id
        }()
        HomeTreeSessionRow(
          node: node,
          run: node.session.flatMap { runs.line(item.host, $0) },
          selected: isSelected
        )
        .plainRow()
        if let summary = node.session {
          let swarmMembers = item.host.swarmSidebarMembers(for: summary)
          if !swarmMembers.isEmpty {
            ForEach(swarmMembers) { member in
              let memberSelected: Bool = {
                guard let selectedSession, let sid = member.sessionId else { return false }
                return selectedSession.hostId == item.host.id && selectedSession.sessionId == sid
              }()
              SwarmSessionMemberRow(
                member: member,
                selected: memberSelected,
                offline: item.host.isOffline
              ) {
                app.openSwarmSidebarMember(host: item.host, coordinator: summary, member: member)
              }
              .plainRow()
            }
          }
        }
      }
      HomeTreeProjectFooter(item: item, totalCount: item.nodes.count, onOpenProject: onOpenProject)
        .plainRow()
    }
  }
}

/// 展开树模式下的紧凑项目行（约 42pt，方案 B2 极致纯净行尾）：
/// - 左侧 20×20 项目图标（无白底框）+ 16pt 项目名 + 非空项目轻折叠箭；
/// - 展开态：分组/单机彻底留白，平铺态仅显示轻量机器胶囊；
/// - 折叠态：按待审批 > 运行中 > 未读 > 总数展示紧凑聚合摘要，平铺态后接机器胶囊；
/// - 空项目：无折叠箭，行尾显示 `Empty`，点击直接导航进入该项目页。
struct HomeTreeProjectRow: View {
  let item: HomeProject
  let isOpen: Bool
  let showHostPill: Bool
  var compactHostPill = false
  var drag: HomeProjectDragHandler? = nil
  var onOpenProject: (() -> Void)? = nil
  let onToggle: () -> Void
  @Environment(AppModel.self) private var app
  @State private var removing = false
  @State private var archiving = false
  @State private var editingProject = false

  private var host: HostModel { item.host }
  private var live: Bool { host.state.isConnected }
  private var isEmpty: Bool { item.nodes.isEmpty }

  var body: some View {
    let rowView = Button(action: handleTap) {
      HStack(spacing: 10) {
        projectIcon
          .frame(width: 20, height: 20)

        HStack(spacing: 6) {
          item.name
            .font(Typography.scaled(16, (!isOpen && item.hasUnread) ? .semibold : .medium, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .truncationMode(.tail)
          if !isEmpty {
            Image(icon: isOpen ? .chevronDown : .chevronRight)
              .font(Typography.icon(13, .medium))
              .foregroundStyle(Palette.faint)
              .fixedSize()
          }
        }
        .layoutPriority(1)

        Spacer(minLength: 8)

        HStack(spacing: 6) {
          if item.isPinned {
            Image(icon: .pin)
              .font(Typography.icon(12))
              .foregroundStyle(Palette.faint)
              .fixedSize()
              .accessibilityLabel("Pinned")
          }
          trailingView
        }
      }
      .padding(.horizontal, 20)
      .frame(minHeight: 42)
      .contentShape(Rectangle())
      .opacity(host.isOffline ? 0.5 : (drag?.isDragging == true ? 0.65 : 1))
      .scaleEffect(drag?.isDragging == true ? 1.01 : 1)
    }
    .buttonStyle(RowPressStyle())
    .accessibilityElement(children: .combine)
    .accessibilityHint(
      isEmpty ? Text("") : (isOpen ? Text("Double-tap to collapse") : Text("Double-tap to expand"))
    )
    .contextMenu {
      HomeProjectContextMenu(
        item: item,
        includeOpenProject: true,
        onEditProject: { editingProject = true },
        onRequestArchive: { archiving = true },
        onRequestRemove: { removing = true }
      )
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

  @ViewBuilder private var projectIcon: some View {
    if let project = item.project {
      ProjectIconMark(
        icon: project.icon,
        size: 20,
        fallback: .folder(repo: project.isRepository),
        dynamicType: false
      )
    } else {
      DashedFolder(size: 20)
    }
  }

  @ViewBuilder private var trailingView: some View {
    if isEmpty {
      HStack(spacing: 6) {
        Text("Empty")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.faint)
          .fixedSize()
        if showHostPill {
          HomeHostFact(host: host, compact: compactHostPill)
        }
      }
    } else if isOpen {
      if showHostPill {
        HomeHostFact(host: host, compact: compactHostPill)
      }
    } else {
      collapsedSummary
    }
  }

  /// 折叠态行尾紧凑聚合：待审批橙点 + 数量、运行中九点 + 数量、未读蓝点 + 会话数、常规总会话数。
  private var collapsedSummary: some View {
    let waiting = item.treeWaitingCount
    let running = item.treeRunningCount
    return HStack(spacing: 6) {
      HStack(spacing: 6) {
        if waiting > 0 && running > 0 {
          HStack(spacing: 4) {
            Circle().fill(Palette.attDot).frame(width: 7, height: 7)
            Text(waiting, format: .number)
              .fontWeight(.medium)
              .foregroundStyle(Palette.att)
          }
          Text(verbatim: "·")
            .foregroundStyle(Palette.faint)
          HStack(spacing: 4) {
            DotMatrix(phase: .chase, size: 11, tint: Palette.fox, live: live)
            Text(running, format: .number)
              .fontWeight(.medium)
              .foregroundStyle(Palette.ink2)
          }
        } else if waiting > 0 {
          HStack(spacing: 4) {
            Circle().fill(Palette.attDot).frame(width: 7, height: 7)
            Text(waiting, format: .number)
              .fontWeight(.medium)
              .foregroundStyle(Palette.att)
          }
        } else if running > 0 {
          HStack(spacing: 4) {
            DotMatrix(phase: .chase, size: 11, tint: Palette.fox, live: live)
            Text(running, format: .number)
              .fontWeight(.medium)
              .foregroundStyle(Palette.ink2)
          }
        } else if item.hasUnread {
          UnreadDot()
          Text(item.nodes.count, format: .number)
            .foregroundStyle(Palette.faint)
        } else {
          Text(item.nodes.count, format: .number)
            .foregroundStyle(Palette.faint)
        }
      }
      .fixedSize()

      if showHostPill {
        HomeHostFact(host: host, compact: compactHostPill)
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .monospacedDigit()
  }

  private func handleTap() {
    if isEmpty {
      if let onOpenProject { onOpenProject() } else { item.openProjectPage(in: app) }
    } else {
      onToggle()
    }
  }
}

/// 展开树下的高密度单行子会话/任务项（约 40pt）：
/// 复用 `HomeSessionRow` 与 `HomeTaskRow`，完整保留原生左右滑动操作与长按菜单。
struct HomeTreeSessionRow: View {
  let node: HomeNode
  let run: RunLine?
  var selected = false

  private var host: HostModel { node.host }

  var body: some View {
    switch node.kind {
    case .session(let summary):
      HomeSessionRow(host: host, summary: summary, hasKids: !node.children.isEmpty) {
        HomeTreeSessionRowLabel(node: node, run: run, selected: selected)
      }
      .opacity(host.isOffline ? 0.5 : 1)
      .dustAnchor(key: DustKey.session(hostId: host.id, sessionId: summary.id), background: Palette.app)
    case .task(let task):
      HomeTaskRow(host: host, task: task) {
        HomeTreeSessionRowLabel(node: node, run: run, selected: selected)
      }
      .opacity(host.isOffline ? 0.5 : 1)
      .dustAnchor(key: DustKey.task(hostId: host.id, taskId: task.id), background: Palette.app)
    }
  }
}

/// 展开树子会话行内部纯内容视图：精确左缩进 50pt 对齐项目名首字母。
private struct HomeTreeSessionRowLabel: View {
  let node: HomeNode
  let run: RunLine?
  var selected = false
  @Environment(AppModel.self) private var app

  private var host: HostModel { node.host }
  private var live: Bool { host.state.isConnected }
  private var isUnread: Bool { node.unseen }
  private var isWorktree: Bool { node.session?.worktree?.isLive == true }
  private var isMuted: Bool {
    guard let id = node.session?.id else { return false }
    return NotificationsModel.shared.states[host.id]?.choices.muted.contains(id) == true
  }

  private var botBadge: (ref: BotSessionRef, bot: BotView?, host: HostModel?)? {
    guard let summary = node.session, summary.isBotWork, let ref = summary.bot else { return nil }
    let resolved = app.resolveBot(for: ref, fallbackHost: host)
    return (ref, resolved?.bot, resolved?.host)
  }

  var body: some View {
    HStack(spacing: 10) {
      leadingMark
        .frame(width: 20, height: 20)

      HStack(spacing: 5) {
        Text(verbatim: node.title)
          .font(Typography.scaled(15, isUnread ? .semibold : .regular, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          .truncationMode(.tail)
        if isWorktree {
          Image(icon: .gitFork)
            .font(Typography.icon(12.5))
            .foregroundStyle(Palette.faint)
            .accessibilityLabel("In a worktree")
        }
        if let badge = botBadge {
          BotOriginBadge(ref: badge.ref, bot: badge.bot, botHost: badge.host, compact: true)
        } else if node.session?.isBotWork == true {
          Image(icon: .bot)
            .font(Typography.icon(12))
            .foregroundStyle(Palette.ink3)
            .accessibilityLabel("Bot")
        }
      }

      Spacer(minLength: 6)

      HomeTreeSessionTrailing(node: node, run: run, live: live, isMuted: isMuted)
    }
    .padding(.leading, 50)
    .padding(.trailing, 20)
    .frame(minHeight: 40)
    .background {
      if selected {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(Palette.selected)
          .padding(.horizontal, 10)
      }
    }
    .contentShape(Rectangle())
  }

  @ViewBuilder private var leadingMark: some View {
    switch node.kind {
    case .session(let summary):
      AgentMark(summary.agentId, size: 18)
    case .task(let task):
      TaskRing(task: task, size: 18, line: 2.2)
    }
  }
}

/// 展开树子会话行右侧紧凑状态区：待审批 / 运行中（含 Plan 环）/ 出错或限额 / 未读蓝点 + 相对时间（含子会话胶囊）。
private struct HomeTreeSessionTrailing: View {
  let node: HomeNode
  let run: RunLine?
  let live: Bool
  var isMuted = false

  private var group: HomeGroup { HomeGroup(node) }

  private var ending: RowEnding? {
    node.session.flatMap(RowEnding.init)
  }

  private var isTaskFailed: Bool {
    guard let task = node.task else { return false }
    return task.status == .running && task.error
  }

  var body: some View {
    HStack(spacing: 6) {
      if node.needsYou {
        HStack(spacing: 5) {
          Circle()
            .fill(Palette.attDot)
            .frame(width: 7, height: 7)
          Text("Waiting")
            .fontWeight(.medium)
        }
        .foregroundStyle(Palette.att)
      } else if isTaskFailed {
        Text("Failed")
          .fontWeight(.medium)
          .foregroundStyle(Palette.danger)
      } else if group == .running {
        if live, let plan = run?.plan {
          HStack(spacing: 3.5) {
            PlanProgressRing(done: plan.done, total: plan.total, currentStep: plan.number, size: 13, width: 2)
            Text(verbatim: "\(plan.number)/\(plan.total)")
          }
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        } else if let task = node.task, let at = task.at {
          Text(verbatim: "\(at)/\(task.steps.count)")
            .font(Typography.scaled(12, relativeTo: .caption))
            .foregroundStyle(Palette.ink3)
        }
        DotMatrix(phase: .chase, size: 13, tint: Palette.fox, live: live)
      } else if case .limit? = ending {
        HStack(spacing: 4) {
          LimitRing(percent: 100, size: 12, width: 2)
          Text("Limit")
            .fontWeight(.medium)
        }
        .foregroundStyle(Palette.danger)
      } else if case .failed? = ending {
        Text("Failed")
          .fontWeight(.medium)
          .foregroundStyle(Palette.danger)
      } else {
        if !node.children.isEmpty {
          subSessionPill(count: node.children.count)
        }
        if isMuted {
          Image(icon: .bellOff)
            .font(Typography.icon(12.5))
            .foregroundStyle(Palette.faint)
            .accessibilityLabel("Notifications muted")
        }
        if node.unseen {
          UnreadDot()
        }
        if node.updatedAt > 0 {
          Text(verbatim: RelativeTime.short(node.updatedAt))
            .foregroundStyle(Palette.faint)
        }
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption))
    .monospacedDigit()
    .fixedSize()
  }

  /// 子会话折叠计数轻胶囊（`↳ N`），保持展开树最多两层视觉清晰度。
  private func subSessionPill(count: Int) -> some View {
    HStack(spacing: 2.5) {
      Image(icon: .subsession)
        .font(Typography.icon(11))
        .foregroundStyle(Palette.faint)
      Text(count, format: .number)
    }
    .font(Typography.scaled(11, .medium, relativeTo: .caption2))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 5)
    .frame(height: 18)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
  }
}

/// 方案 B2 展开区底部内联脚标行（非空项目展开后必显，约 34pt）：
/// - 左侧对齐子会话 50pt 缩进与 20pt 图标槽，提供「+ New session」常驻新建入口；
/// - 右侧根据总根会话数展示「All N ›」（> 5）或「Open project ›」（≤ 5）直达项目页。
struct HomeTreeProjectFooter: View {
  let item: HomeProject
  let totalCount: Int
  var onOpenProject: (() -> Void)? = nil
  @Environment(AppModel.self) private var app

  private var host: HostModel { item.host }
  private var canCreateSession: Bool { host.state.isConnected && item.project?.missing != true }

  var body: some View {
    HStack(spacing: 10) {
      Button {
        item.startNewSession(in: app)
      } label: {
        HStack(spacing: 10) {
          Image(icon: .plus)
            .font(Typography.icon(15, .medium))
            .foregroundStyle(Palette.faint)
            .frame(width: 20, height: 20)
          Text("New session")
            .font(Typography.scaled(13.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .frame(minHeight: 34)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!canCreateSession)
      .opacity(canCreateSession ? 1 : 0.45)

      Spacer(minLength: 8)

      Button {
        if let onOpenProject { onOpenProject() } else { item.openProjectPage(in: app) }
      } label: {
        HStack(spacing: 3) {
          if totalCount > HomeTreeSessionLimiter.defaultMaxShown {
            Text("All \(totalCount)")
              .monospacedDigit()
              .lineLimit(1)
              .truncationMode(.tail)
          } else {
            Text("Open project")
              .lineLimit(1)
              .truncationMode(.tail)
          }
          Image(icon: .chevronRight)
            .font(Typography.icon(13, .medium))
            .foregroundStyle(Palette.faint)
            .fixedSize()
        }
        .font(Typography.scaled(13, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.ink3)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .opacity(host.isOffline ? 0.7 : 1)
    }
    .padding(.leading, 50)
    .padding(.trailing, 20)
    .padding(.bottom, 4)
  }
}
