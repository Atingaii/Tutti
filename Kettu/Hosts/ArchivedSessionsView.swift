import KettuKit
import SwiftUI

/// 单台电脑的已归档会话列表页：按日期分组、支持搜索与项目/Agent 筛选、点行只读预览、
/// 行尾静默恢复/删除双图标按钮，以及多选批量恢复与批量删除。
struct ArchivedSessionsView: View {
  let host: HostModel
  var project: String?
  /// 当从 Git 项目页进入时用于项目筛选胶囊的仓库文件夹样式。
  var repo = false
  /// 是否仅显示未绑定项目的归档会话（优先级高于 `project`）。
  var noProject = false

  @Environment(AppModel.self) private var app
  @Environment(\.splitCanDockColumns) private var splitCanDockColumns
  @State private var projectFilter: ArchivedProjectFilter
  @State private var agentFilter: String?
  @State private var query = ""
  @State private var selecting = false
  @State private var selectedIds: Set<String> = []
  @State private var deletingOne: SessionSummary?
  @State private var confirmingBatchDelete = false

  init(host: HostModel, project: String? = nil, repo: Bool = false, noProject: Bool = false) {
    self.host = host
    self.project = project
    self.repo = repo
    self.noProject = noProject
    let initial: ArchivedProjectFilter =
      if noProject {
        .noProject
      } else if let project {
        .project(project)
      } else {
        .all
      }
    _projectFilter = State(initialValue: initial)
  }

  private var online: Bool { host.state.isConnected }
  private var allArchived: [SessionSummary] { host.archivedSessions }
  private var searchWords: [String] { ArchivedSessionsModel.queryWords(query) }

  private var shown: [SessionSummary] {
    ArchivedSessionsModel.filter(
      allArchived,
      project: projectFilter,
      agentId: agentFilter,
      query: query,
      projectName: { host.projectName($0) },
      agentName: { host.agentName($0) }
    )
  }

  private var groups: [ArchivedDateGroup] {
    ArchivedSessionsModel.groupByDate(shown)
  }

  private var projectFacets: [ArchivedProjectFacet] {
    ArchivedSessionsModel.projectFacets(
      allArchived,
      projectName: { host.projectName($0) },
      noProjectLabel: String(localized: "No project")
    )
  }

  private var agentFacets: [ArchivedAgentFacet] {
    let scoped = ArchivedSessionsModel.filter(
      allArchived,
      project: projectFilter,
      agentId: nil,
      query: "",
      projectName: { host.projectName($0) },
      agentName: { host.agentName($0) }
    )
    return ArchivedSessionsModel.agentFacets(scoped, agentName: { host.agentName($0) })
  }

  /// 当前可见列表中仍处于勾选状态的会话 ID 集合。
  private var activeSelectedIds: Set<String> {
    let visible = Set(shown.map(\.id))
    return selectedIds.intersection(visible)
  }

  private var hasActiveFilter: Bool {
    projectFilter != .all || agentFilter != nil || !searchWords.isEmpty
  }

  var body: some View {
    List {
      Group {
        if !selecting && !allArchived.isEmpty {
          filterBar
        }
        ForEach(groups) { group in
          SectionTitle(text: bucketTitle(group.bucket), count: group.sessions.count) {
            if selecting {
              groupSelectButton(for: group)
            }
          }
          ForEach(group.sessions) { summary in
            rowView(summary, showSeparator: summary.id != group.sessions.first?.id)
          }
        }
      }
      .plainRow()
    }
    .environment(\.defaultMinListRowHeight, 0)
    .plainList()
    .overlay {
      if shown.isEmpty {
        emptyState
      }
    }
    .kettuAnchoredBottomBar(extraBottomMargin: 24, ignoresKeyboardOnContent: false) {
      if selecting {
        batchActionBar
      }
    }
    .searchable(
      text: $query,
      placement: .navigationBarDrawer(displayMode: .always),
      prompt: Text("Search ^[\(allArchived.count) archived](inflect: true)")
    )
    .kettuNavigationTitle(navTitle, subtitle: navSubtitle)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarBackButtonHidden(selecting)
    .toolbar { toolbarContent }
    .alert(
      deletingOne.map { Text("Delete \u{201C}\($0.shownTitle)\u{201D}?") } ?? Text("Delete this session?"),
      isPresented: Binding(get: { deletingOne != nil }, set: { if !$0 { deletingOne = nil } }),
      presenting: deletingOne
    ) { summary in
      Button("Delete", role: .destructive) {
        deletingOne = nil
        DustCoordinator.shared.deleteSession(host: host, sessionId: summary.id)
      }
      Button("Cancel", role: .cancel) { deletingOne = nil }
    } message: { _ in
      Text("The conversation is deleted from \(host.displayName). This can\u{2019}t be undone.")
    }
    .alert(
      Text("Delete ^[\(activeSelectedIds.count) archived session](inflect: true)?"),
      isPresented: $confirmingBatchDelete
    ) {
      Button("Delete", role: .destructive) { deleteSelected() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("These conversations are permanently deleted from \(host.displayName). This can\u{2019}t be undone.")
    }
    .onChange(of: allArchived.isEmpty) { _, isEmpty in
      if isEmpty && selecting {
        exitSelection()
      }
    }
  }

  // MARK: - 导航栏与工具栏

  private var navTitle: Text {
    if selecting {
      let count = activeSelectedIds.count
      return count > 0 ? Text("\(count) selected") : Text("Select sessions")
    }
    return Text("Archived sessions")
  }

  private var navSubtitle: Text {
    let computer = Text("\(Image(host: host.info, size: 12)) \(host.displayName)")
    if selecting {
      switch projectFilter {
      case .all:
        return computer
      case .noProject:
        return Text("\(computer) · \(Text("No project"))")
      case .project(let path):
        return Text("\(computer) · \(Text(verbatim: host.projectName(path)))")
      }
    }
    if hasActiveFilter {
      return Text("\(computer) · \(Text("^[\(shown.count) match](inflect: true)"))")
    }
    return Text("\(computer) · \(Text(allArchived.count, format: .number))")
  }

  @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
    if selecting {
      ToolbarItem(placement: .topBarLeading) {
        Button("Cancel") { exitSelection() }
      }
      ToolbarItem(placement: .topBarTrailing) {
        let allSelected = !shown.isEmpty && activeSelectedIds.count == shown.count
        Button {
          withAnimation(.snappy(duration: 0.2)) {
            if allSelected {
              selectedIds.removeAll()
            } else {
              selectedIds = Set(shown.map(\.id))
            }
          }
        } label: {
          Text(allSelected ? "None" : "All")
        }
        .disabled(shown.isEmpty)
      }
    } else if !allArchived.isEmpty {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Select") {
          withAnimation(.snappy(duration: 0.2)) {
            selectedIds.removeAll()
            selecting = true
          }
        }
      }
    }
  }

  // MARK: - 筛选胶囊栏（Project + Agent 原生 Menu）

  private var filterBar: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        projectFilterChip
        agentFilterChip
      }
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 2)
    }
  }

  @ViewBuilder private var projectFilterChip: some View {
    switch projectFilter {
    case .all:
      if projectFacets.count > 1 || projectFacets.first?.filter == .noProject {
        Menu {
          Button {
            withAnimation(.snappy) { projectFilter = .all }
          } label: {
            Label {
              Text("All projects (\(allArchived.count))")
            } icon: {
              Image(icon: .check)
            }
          }
          Divider()
          ForEach(projectFacets) { facet in
            Button {
              withAnimation(.snappy) { projectFilter = facet.filter }
            } label: {
              Label {
                Text(verbatim: "\(facet.name) (\(facet.count))")
              } icon: {
                Image(icon: facet.filter == .noProject ? .dashed : .folder)
              }
            }
          }
        } label: {
          HStack(spacing: 5) {
            Image(icon: .folder).font(Typography.icon(13.5)).foregroundStyle(Palette.ink3)
            Text("Project")
            Image(icon: .chevronDown).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
          .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 11)
          .frame(height: 30)
          .background(Palette.subtle, in: Capsule())
        }
      }
    case .project(let path):
      Button {
        withAnimation(.snappy) { projectFilter = .all }
      } label: {
        HStack(spacing: 6) {
          ProjectIconMark(
            icon: host.projectIcon(path),
            size: 13.5,
            fallback: .folder(repo: isRepo(path)),
            defaultIconTint: Palette.primaryInk,
            dynamicType: false
          )
          Text(verbatim: host.projectName(path))
            .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
            .lineLimit(1)
          Image(icon: .xCircle).font(Typography.icon(14)).foregroundStyle(Palette.primaryInk.opacity(0.72))
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Palette.primaryBg, in: Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Show every project's"))
    case .noProject:
      Button {
        withAnimation(.snappy) { projectFilter = .all }
      } label: {
        HStack(spacing: 6) {
          Image(icon: .dashed).font(Typography.icon(13.5)).foregroundStyle(Palette.primaryInk)
          Text("No project")
            .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
            .foregroundStyle(Palette.primaryInk)
          Image(icon: .xCircle).font(Typography.icon(14)).foregroundStyle(Palette.primaryInk.opacity(0.72))
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Palette.primaryBg, in: Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Show every project's"))
    }
  }

  @ViewBuilder private var agentFilterChip: some View {
    if agentFacets.count > 1 || agentFilter != nil {
      Menu {
        Button {
          withAnimation(.snappy) { agentFilter = nil }
        } label: {
          if agentFilter == nil {
            Label {
              Text("All agents (\(agentFacets.reduce(0) { $0 + $1.count }))")
            } icon: {
              Image(icon: .check)
            }
          } else {
            Text("All agents (\(agentFacets.reduce(0) { $0 + $1.count }))")
          }
        }
        Divider()
        ForEach(agentFacets) { facet in
          Button {
            withAnimation(.snappy) { agentFilter = facet.agentId }
          } label: {
            Label {
              let title = "\(facet.name) (\(facet.count))"
              Text(verbatim: agentFilter == facet.agentId ? "\u{2713} \(title)" : title)
            } icon: {
              Image(agent: facet.agentId, size: 18)
            }
          }
        }
      } label: {
        if let agentFilter {
          HStack(spacing: 6) {
            AgentMark(agentFilter, size: 14)
            Text(verbatim: host.agentName(agentFilter))
              .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
              .foregroundStyle(Palette.primaryInk)
              .lineLimit(1)
            Image(icon: .chevronDown).font(Typography.icon(12)).foregroundStyle(Palette.primaryInk.opacity(0.72))
          }
          .padding(.horizontal, 10)
          .frame(height: 30)
          .background(Palette.primaryBg, in: Capsule())
        } else {
          HStack(spacing: 5) {
            Image(icon: .bot).font(Typography.icon(13.5)).foregroundStyle(Palette.ink3)
            Text("Agent")
            Image(icon: .chevronDown).font(Typography.icon(12)).foregroundStyle(Palette.faint)
          }
          .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink2)
          .padding(.horizontal, 11)
          .frame(height: 30)
          .background(Palette.subtle, in: Capsule())
        }
      }
    }
  }

  // MARK: - 列表行与多选分组全选

  private func groupSelectButton(for group: ArchivedDateGroup) -> some View {
    let ids = Set(group.sessions.map(\.id))
    let allChosen = !ids.isEmpty && ids.isSubset(of: selectedIds)
    return Button {
      withAnimation(.snappy(duration: 0.18)) {
        if allChosen {
          selectedIds.subtract(ids)
        } else {
          selectedIds.formUnion(ids)
        }
      }
    } label: {
      Text(allChosen ? "Deselect group" : "Select group")
    }
    .font(Typography.scaled(13, .medium, relativeTo: .footnote))
    .foregroundStyle(Palette.primaryInk)
    .buttonStyle(.borderless)
  }

  @ViewBuilder
  private func rowView(_ summary: SessionSummary, showSeparator: Bool) -> some View {
    let isSelected = selectedIds.contains(summary.id)
    let row = ArchivedSessionRow(
      host: host,
      summary: summary,
      showProject: projectFilter == .all,
      isRepo: !summary.scratch && isRepo(summary.projectPath),
      searchWords: searchWords,
      selecting: selecting,
      selected: isSelected,
      online: online,
      showSeparator: showSeparator,
      onTap: {
        if selecting {
          toggleSelection(summary.id)
        } else {
          openReadOnly(summary)
        }
      },
      onRestore: { restoreOne(summary) },
      onDelete: { deletingOne = summary }
    )
    .dustAnchor(key: DustKey.session(hostId: host.id, sessionId: summary.id), background: Palette.app)

    if selecting {
      row
    } else {
      row
        .swipeActions(edge: .trailing) {
          // 不使用 destructive 角色，防止用户二次确认前全滑提前移走整行。
          Button {
            deletingOne = summary
          } label: {
            Label("Delete", image: .trash)
          }
          .tint(Palette.dangerStrong)
          .disabled(!online)
        }
        .contextMenu {
          Button {
            openReadOnly(summary)
          } label: {
            Label {
              Text("Open read-only")
            } icon: {
              Image(icon: .eye)
            }
          }
          Button {
            restoreOne(summary)
          } label: {
            Label {
              Text("Restore")
            } icon: {
              Image(icon: .undo)
            }
          }
          .disabled(!online)
          Button {
            app.copySessionID(summary.copyableID)
          } label: {
            Label("Copy session ID", image: .copy)
          }
          Divider()
          Button(role: .destructive) {
            deletingOne = summary
          } label: {
            Label {
              Text("Delete\u{2026}")
            } icon: {
              Image(icon: .trash)
            }
          }
          .destructiveMenuIcon()
          .disabled(!online)
        }
    }
  }

  // MARK: - 多选底部液态玻璃操作栏

  private var batchActionBar: some View {
    let count = activeSelectedIds.count
    return HStack(spacing: 8) {
      Text("\(count) selected")
        .font(Typography.scaled(15, .semibold, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
      Button {
        restoreSelected()
      } label: {
        Label {
          Text("Restore")
        } icon: {
          Image(icon: .undo)
        }
      }
      .buttonStyle(.primary(.regular, pill: true))
      .disabled(count == 0 || !online)
      Button {
        confirmingBatchDelete = true
      } label: {
        Label {
          Text("Delete")
        } icon: {
          Image(icon: .trash)
        }
      }
      .buttonStyle(.danger(.regular, pill: true))
      .disabled(count == 0 || !online)
    }
    .padding(.leading, 16)
    .padding(.trailing, 8)
    .frame(height: 58)
    .kettuGlass(in: Capsule(), fallback: .surface)
    .padding(.horizontal, 12)
    .padding(.top, 8)
    .padding(.bottom, 6)
  }

  // MARK: - 空状态

  @ViewBuilder private var emptyState: some View {
    if allArchived.isEmpty {
      ContentUnavailableView("No archived sessions", image: .archive)
    } else {
      ContentUnavailableView {
        Label("No matching archived sessions", image: .archive)
      } description: {
        Text("Try clearing the search or filter to see more archived sessions.")
      } actions: {
        Button("Clear filters") {
          withAnimation(.snappy) {
            query = ""
            projectFilter = .all
            agentFilter = nil
          }
        }
        .buttonStyle(.primary(.small, pill: true))
      }
    }
  }

  // MARK: - 操作与辅助

  private func openReadOnly(_ summary: SessionSummary) {
    app.open(SessionRef(hostId: host.id, sessionId: summary.id), regular: splitCanDockColumns)
  }

  private func restoreOne(_ summary: SessionSummary) {
    guard online else { return }
    host.unarchive(summary.id)
    app.toast = Toast(message: String(localized: "Restored \u{201C}\(summary.shownTitle)\u{201D}")) {
      host.archive(summary.id)
    }
  }

  private func restoreSelected() {
    guard online else { return }
    let ids = Array(activeSelectedIds)
    guard !ids.isEmpty else { return }
    for id in ids {
      host.unarchive(id)
    }
    exitSelection()
    app.toast = Toast(message: String(counted: "Restored ^[\(ids.count) session](inflect: true)")) {
      for id in ids { host.archive(id) }
    }
  }

  private func deleteSelected() {
    guard online else { return }
    let ids = Array(activeSelectedIds)
    guard !ids.isEmpty else { return }
    for id in ids {
      host.delete(id)
    }
    exitSelection()
  }

  private func toggleSelection(_ id: String) {
    withAnimation(.snappy(duration: 0.16)) {
      if selectedIds.contains(id) {
        selectedIds.remove(id)
      } else {
        selectedIds.insert(id)
      }
    }
  }

  private func exitSelection() {
    withAnimation(.snappy(duration: 0.2)) {
      selecting = false
      selectedIds.removeAll()
    }
  }

  private func isRepo(_ path: String) -> Bool {
    if path == project && repo { return true }
    return host.projects.first(where: { $0.path == path })?.isRepository ?? false
  }

  private func bucketTitle(_ bucket: ArchivedDateBucket) -> Text {
    switch bucket {
    case .today:
      Text("Today")
    case .yesterday:
      Text("Yesterday")
    case .thisWeek:
      Text("Earlier this week")
    case .month(let date):
      Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        ? Text(date, format: .dateTime.month(.wide))
        : Text(date, format: .dateTime.month(.wide).year())
    }
  }
}

/// 单条归档会话行（方案 B1）：左侧 `Bubble(30) + summary.mark`，中间标题与轻事实行，
/// 右侧无底静默恢复/删除双图标按钮。
private struct ArchivedSessionRow: View {
  let host: HostModel
  let summary: SessionSummary
  let showProject: Bool
  let isRepo: Bool
  let searchWords: [String]
  let selecting: Bool
  let selected: Bool
  let online: Bool
  let showSeparator: Bool
  let onTap: () -> Void
  let onRestore: () -> Void
  let onDelete: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      Button(action: onTap) {
        HStack(spacing: 12) {
          if selecting {
            selectionCheckbox
          }
          Bubble(size: 30) { summary.mark }
          VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
              titleText
                .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              if let botRef = summary.bot {
                BotOriginBadge(
                  ref: botRef, bot: host.bot(botRef.botId), sourceLabel: host.botSourceLabel(for: summary))
              }
            }
            factsLine
            if let parent = summary.parentId.flatMap({ host.summaries[$0] }) {
              HStack(spacing: 4) {
                Image(icon: .subsession).font(Typography.icon(12)).foregroundStyle(Palette.faint)
                Text("Sub-session of \u{201C}\(parent.shownTitle)\u{201D}")
                  .font(Typography.scaled(12.5, relativeTo: .caption))
                  .foregroundStyle(Palette.faint)
                  .lineLimit(1)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .padding(.leading, 20)
        .padding(.trailing, selecting ? 20 : 8)
        .contentShape(Rectangle())
      }
      .buttonStyle(RowPressStyle())

      if !selecting {
        HStack(spacing: 2) {
          Button(action: onRestore) {
            Image(icon: .undo)
              .font(Typography.icon(16.5))
              .foregroundStyle(Palette.iconInk)
              .frame(width: 30, height: 30)
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .disabled(!online)
          .opacity(online ? 1 : 0.4)
          .accessibilityLabel(Text("Restore"))

          Button(action: onDelete) {
            Image(icon: .trash)
              .font(Typography.icon(16.5))
              .foregroundStyle(Palette.ink3)
              .frame(width: 30, height: 30)
              .contentShape(Rectangle())
          }
          .buttonStyle(.borderless)
          .disabled(!online)
          .opacity(online ? 1 : 0.4)
          .accessibilityLabel(Text("Delete"))
        }
        .padding(.trailing, 16)
      }
    }
    .background(selecting && selected ? Palette.controlTint : Color.clear)
    .overlay(alignment: .top) {
      if showSeparator {
        Rectangle()
          .fill(Palette.lineSubtle)
          .frame(height: 0.5)
          .padding(.leading, selecting ? 94 : 62)
          .padding(.trailing, 20)
      }
    }
  }

  private var titleText: Text {
    if searchWords.isEmpty {
      Text(summary.shownTitle)
    } else {
      Text(marked(summary.shownTitle, searchWords))
    }
  }

  /// 左侧圆角复选框（多选态）。
  private var selectionCheckbox: some View {
    let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
    return ZStack {
      if selected {
        shape.fill(Palette.control)
        Image(icon: .check)
          .font(Typography.icon(12.5, .semibold))
          .foregroundStyle(.white)
      } else {
        shape.strokeBorder(Palette.lineStrong, lineWidth: 1.5)
      }
    }
    .frame(width: 20, height: 20)
    .accessibilityHidden(true)
  }

  /// 第二行轻事实行：已有彩色 AgentMark，不再重复 Agent 名称。
  private var factsLine: some View {
    HStack(spacing: 5) {
      if showProject {
        if summary.scratch {
          Image(icon: .dashed).font(Typography.icon(12.5)).foregroundStyle(Palette.faint)
          Text("No project").lineLimit(1)
        } else {
          ProjectIconMark(
            icon: host.projectIcon(summary.projectPath),
            size: 12.5,
            fallback: .folder(repo: isRepo),
            defaultIconTint: Palette.ink3,
            relativeTo: .footnote
          )
          .fixedSize()
          Text(verbatim: host.projectName(summary.projectPath)).lineLimit(1)
        }
        if let when = archivedWhen {
          Text(verbatim: "·").foregroundStyle(Palette.faint)
          Text(verbatim: when).lineLimit(1)
        }
      } else {
        if let branch = summary.branch, !branch.isEmpty {
          Image(icon: .branch).font(Typography.icon(12.5)).foregroundStyle(Palette.faint)
          Text(verbatim: branch).lineLimit(1)
          if let when = archivedWhen {
            Text(verbatim: "·").foregroundStyle(Palette.faint)
            Text(verbatim: when).lineLimit(1)
          }
        } else if let when = archivedWhen {
          Text(verbatim: when).lineLimit(1)
        }
      }
    }
    .font(Typography.facts)
    .foregroundStyle(Palette.ink3)
  }

  private var archivedWhen: String? {
    let ms = summary.archivedAt ?? summary.updatedAt
    guard ms > 0 else { return nil }
    return RelativeTime.short(host.clock.local(ms))
  }
}
