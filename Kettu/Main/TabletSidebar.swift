import KettuKit
import SwiftUI

/// What the iPad sidebar pushes inside its own stack (e.g. tapping a project in Project list mode
/// browses its sessions inside the sidebar without disturbing the open session in Column 2).
enum TabletSidebarRoute: Hashable {
  case project(hostId: String, path: String)
  case noProject(hostId: String)
}

/// Real Home view embedded as the iPad sidebar (`g14-tablet-two.png`):
/// - Top bar: Avatar (toggles 360pt You mode), ComputerScope capsule, Overview badge, Search, + New session
/// - 4 section rows (Sessions, Artifacts, Routines, Usage)
/// - Collapsible Bots strip (tapping opens Bot in Column 2)
/// - Projects list (grouped / flat / expandable tree; direct drag reorder in Custom sort; no greeting)
/// - Persistent Request bar pinned at bottom when requests wait
struct TabletSidebar: View {
  @Binding var showingYou: Bool
  let onSelectSection: (AppSection) -> Void
  let onOpenRouteInDetail: (AppRoute) -> Void
  let onSelectSession: (SessionRef) -> Void
  @Environment(AppModel.self) private var app
  @AppStorage(HomeBotsStripStorage.collapsedKey) private var botsCollapsed = false
  @State private var sidebarPath: [TabletSidebarRoute] = []
  @State private var draggingProjectId: String?
  /// True when the sidebar's top-left corner sits directly against the display's physical corner
  /// (e.g. unfolded iPhone Duo landscape with the system vertical bar on the trailing edge, where
  /// both top and leading safe areas are 0 and the 55pt continuous corner radius would crowd or
  /// clip the circular avatar).
  @State private var topLeadingCornerExposed = false

  private var filtered: HostModel? { app.hostFilter.flatMap(app.host) }
  private var hosts: [HostModel] { filtered.map { [$0] } ?? app.hosts }
  private var several: Bool { app.hosts.count > 1 && filtered == nil }
  private var isGrouped: Bool { several && app.homeProjectLayout == .computer }
  private var isTreeStyle: Bool { app.homeProjectStyle == .tree }
  private var isCustomSort: Bool { app.homeProjectSort == .custom }
  private var filteredOffline: Bool { filtered?.isOffline == true }

  private var allHostsCollapsed: Bool {
    !hosts.isEmpty && hosts.allSatisfy { !app.folds.isOpen(key: homeHostFoldKey($0.id), defaultOpen: true) }
  }

  var body: some View {
    let waitingItems = app.requests.items(in: app)
    Group {
      if showingYou {
        youSidebar
      } else {
        homeSidebar
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if !showingYou && !waitingItems.isEmpty {
        RequestBarButton(items: waitingItems)
          .padding(.horizontal, 12)
          .padding(.vertical, 8)
      }
    }
  }

  // MARK: - You Mode Sidebar (360pt)

  private var youSidebar: some View {
    NavigationStack {
      YouView(onOpenRoute: onOpenRouteInDetail)
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            Button {
              withAnimation(.snappy(duration: 0.22)) { showingYou = false }
            } label: {
              HStack(spacing: 4) {
                Image(icon: .chevronLeft).font(Typography.icon(15, .semibold))
                Text("Home")
              }
            }
          }
        }
    }
  }

  // MARK: - Home Sidebar (320pt)

  private var homeSidebar: some View {
    NavigationStack(path: $sidebarPath) {
      VStack(spacing: 0) {
        topBar
        Rectangle().fill(Palette.line).frame(height: 0.5)
        homeList
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Palette.app)
      .onGeometryChange(for: Bool.self) { proxy in
        let frame = proxy.frame(in: .global)
        return GeometrySafety.isValidRect(frame)
          && frame.width > 0 && frame.height > 0
          && frame.minX < 1 && frame.minY < 1
      } action: { exposed in
        if topLeadingCornerExposed != exposed {
          topLeadingCornerExposed = exposed
        }
      }
      .toolbar(.hidden, for: .navigationBar)
      .navigationDestination(for: TabletSidebarRoute.self) { route in
        switch route {
        case .project(let hostId, let path):
          if let host = app.host(hostId) {
            ProjectPage(host: host, path: path)
          }
        case .noProject(let hostId):
          if let host = app.host(hostId) {
            NoProjectPage(host: host)
          }
        }
      }
    }
  }

  private var topBar: some View {
    let badge = OverviewBadgeState.resolve(waitingCount: app.requests.items(in: app).count)
    let badgeCount = badge.count
    let overviewTrailingPad: CGFloat = badgeCount > 99 ? 9 : badgeCount >= 10 ? 7 : badgeCount > 0 ? 4 : 0
    return HStack(spacing: 0) {
      HStack(spacing: 6) {
        Button {
          withAnimation(.snappy(duration: 0.22)) { showingYou = true }
        } label: {
          let profile = app.account.account?.profile
          AccountAvatar(name: profile?.name ?? profile?.email, url: profile?.avatarURL, size: 32)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("You")

        ComputerScope(compact: true)
          .layoutPriority(-1)
      }
      .layoutPriority(-1)

      Spacer(minLength: 4)
        .layoutPriority(-2)

      HStack(spacing: 1) {
        Button {
          onOpenRouteInDetail(.overview)
        } label: {
          Image(icon: .overview)
            .font(Typography.icon(17.5))
            .foregroundStyle(Palette.ink)
            .offset(x: badgeCount > 0 ? -1.5 : 0, y: badgeCount > 0 ? 1 : 0)
            .frame(width: 32, height: 34)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
          if case .waiting(let count) = badge {
            ToolbarCountBadge(count: count, style: .attention, compact: true)
          }
        }
        .padding(.trailing, overviewTrailingPad)
        .accessibilityLabel("Inbox")
        .accessibilityValue(badge.displayText.map { Text(verbatim: $0) } ?? Text(verbatim: ""))

        Button {
          onOpenRouteInDetail(.search)
        } label: {
          Image(icon: .search)
            .font(Typography.icon(17.5))
            .foregroundStyle(Palette.ink)
            .frame(width: 30, height: 34)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Search")

        Button {
          app.startNewSession()
        } label: {
          Image(icon: .plus)
            .font(Typography.icon(17.5, .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: 30, height: 34)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New session")
      }
      .fixedSize(horizontal: true, vertical: false)
    }
    .padding(.leading, topLeadingCornerExposed ? 20 : 10)
    .padding(.trailing, 10)
    .frame(maxWidth: .infinity)
    .frame(height: 52)
    .padding(.top, topLeadingCornerExposed ? 5 : 0)
    .background(Palette.app)
  }

  private var homeList: some View {
    let snapshot = HomeProjectsSnapshot.build(
      hosts: hosts,
      several: several,
      layout: app.homeProjectLayout,
      sort: app.homeProjectSort,
      showEmpty: app.homeShowEmptyProjects,
      flatOrder: app.homeFlatProjectOrder,
      hiddenBotIds: app.hiddenProjectBotIds
    )
    let treeStates: [String: Bool] =
      isTreeStyle
      ? HomeTreeExpansion.resolve(
        projects: snapshot.allDisplayedItems.map(\.treeMeta),
        savedFolds: app.folds.savedStates
      )
      : [:]
    let nonEmptyDisplayed = snapshot.allDisplayedItems.filter { !$0.nodes.isEmpty }
    let hasVisibleBots = hosts.contains { !$0.bots.isEmpty }
    let hasOnlineHost = hosts.contains { $0.state.isConnected }
    let showBotsInMenu = HomeBotsVisibility.resolve(preference: app.homeShowBots, hasBots: hasVisibleBots)
    let showBotsSection = HomeBotsVisibility.shouldShowSection(
      preference: app.homeShowBots,
      hasBots: hasVisibleBots,
      hasOnlineHost: hasOnlineHost
    )
    let projectsAllCollapsed: Bool =
      isTreeStyle
      ? (!nonEmptyDisplayed.isEmpty && nonEmptyDisplayed.allSatisfy { treeStates[$0.foldKey] != true })
      : (isGrouped && hosts.count > 1 ? allHostsCollapsed : true)
    let allCollapsed: Bool = projectsAllCollapsed && (!showBotsSection || botsCollapsed)
    let canToggleCollapseAll =
      showBotsSection || (isTreeStyle ? !nonEmptyDisplayed.isEmpty : (isGrouped && hosts.count > 1))

    return List {
      // 4 Section rows
      sectionRows
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
        .listRowBackground(Color.clear)

      if showBotsSection {
        HomeBotsStrip(hosts: hosts, several: several) { botRef in
          onOpenRouteInDetail(.bot(botRef))
        }
        .opacity(filteredOffline ? 0.45 : 1)
        .moveDisabled(true)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      }

      if snapshot.visibleProjectCount > 0 || !hosts.isEmpty {
        HomeProjectsSectionBar(
          count: snapshot.visibleProjectCount,
          several: several,
          grouped: isGrouped,
          showBots: showBotsInMenu,
          hiddenEmptyCount: snapshot.hiddenEmptyCount,
          allCollapsed: allCollapsed,
          canToggleCollapseAll: canToggleCollapseAll,
          hosts: hosts,
          onToggleCollapseAll: {
            toggleCollapseAll(snapshot: snapshot, treeStates: treeStates, includesBots: showBotsSection)
          }
        )
        .opacity(filteredOffline ? 0.45 : 1)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      }

      if isGrouped {
        ForEach(Array(snapshot.groups.enumerated()), id: \.element.id) { index, group in
          let foldKey = homeHostFoldKey(group.host.id)
          let hostOpen = app.folds.isOpen(key: foldKey, defaultOpen: true)

          HomeHostSectionHeader(
            group: group,
            isFirst: index == 0,
            collapsed: !hostOpen,
            onToggle: {
              withAnimation(.snappy(duration: 0.22)) {
                app.folds.set(key: foldKey, open: !hostOpen)
              }
            }
          )
          .listRowSeparator(.hidden)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)

          if hostOpen {
            ForEach(group.items) { item in
              sidebarProjectEntry(
                item,
                siblings: group.items,
                showHostPill: false,
                flatAcrossHosts: false,
                treeStates: treeStates
              )
            }
          }
        }
      } else {
        ForEach(snapshot.flatItems) { item in
          sidebarProjectEntry(
            item,
            siblings: snapshot.flatItems,
            showHostPill: several,
            flatAcrossHosts: several,
            treeStates: treeStates
          )
          .opacity(filteredOffline ? 0.45 : 1)
        }
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .background(Palette.app)
    .contentMargins(.bottom, 16, for: .scrollContent)
    .environment(\.defaultMinListRowHeight, 1)
  }

  private var sectionRows: some View {
    VStack(spacing: 2) {
      sectionRow(.sessions, icon: .sessions, title: "Sessions")
      sectionRow(.artifacts, icon: .artifacts, title: "Artifacts")
      sectionRow(.routines, icon: .routines, title: "Routines")
      sectionRow(.usage, icon: .usage, title: "Usage")
    }
  }

  private func sectionRow(_ section: AppSection, icon: ImageResource, title: LocalizedStringKey) -> some View {
    let active = app.selection == nil && (app.paths[.sessions]?.isEmpty ?? true) && app.section == section
    return Button {
      onSelectSection(section)
    } label: {
      HStack(spacing: 10) {
        Image(icon: icon)
          .font(Typography.icon(17))
          .foregroundStyle(active ? Palette.ink : Palette.iconInk)
          .frame(width: 22)
        Text(title)
          .font(Typography.scaled(15, active ? .semibold : .regular, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 10)
      .frame(height: 36)
      .background(active ? Palette.selected : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(active ? .isSelected : [])
  }

  @ViewBuilder
  private func sidebarProjectEntry(
    _ item: HomeProject,
    siblings: [HomeProject],
    showHostPill: Bool,
    flatAcrossHosts: Bool,
    treeStates: [String: Bool]
  ) -> some View {
    let drag = makeDragHandler(for: item, siblings: siblings, flatAcrossHosts: flatAcrossHosts)
    if isTreeStyle {
      let open = treeStates[item.foldKey] == true
      HomeTreeProjectRow(
        item: item,
        isOpen: open,
        showHostPill: showHostPill,
        compactHostPill: true,
        drag: drag,
        onOpenProject: { openProjectInDetail(item) },
        onToggle: {
          withAnimation(.snappy(duration: 0.22)) {
            app.folds.set(key: item.foldKey, open: !open)
          }
        }
      )
      .listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)

      if open && !item.nodes.isEmpty {
        ForEach(item.visibleTreeNodes) { node in
          let isSelected: Bool =
            if let summary = node.session, let sel = app.selection {
              sel.hostId == node.host.id && sel.sessionId == summary.id
            } else {
              false
            }
          HomeTreeSessionRow(node: node, run: nil, selected: isSelected)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
          if let summary = node.session {
            let swarmMembers = node.host.swarmSidebarMembers(for: summary)
            if !swarmMembers.isEmpty {
              ForEach(swarmMembers) { member in
                let memberSelected: Bool =
                  if let sid = member.sessionId, let sel = app.selection {
                    sel.hostId == node.host.id && sel.sessionId == sid
                  } else {
                    false
                  }
                SwarmSessionMemberRow(
                  member: member,
                  selected: memberSelected,
                  offline: node.host.isOffline
                ) {
                  app.openSwarmSidebarMember(host: node.host, coordinator: summary, member: member)
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
              }
            }
          }
        }
        HomeTreeProjectFooter(item: item, totalCount: item.nodes.count) {
          openProjectInDetail(item)
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      }
    } else {
      let projectSelected = isProjectSelected(item)
      HomeProjectRow(
        item: item,
        run: nil,
        several: several,
        showHostPill: showHostPill,
        compactHostPill: true,
        onOpen: { openProjectInDetail(item) },
        drag: drag
      )
      .background {
        if projectSelected {
          RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Palette.selected)
            .padding(.horizontal, 10)
        }
      }
      .listRowSeparator(.hidden)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
    }
  }

  private func isProjectSelected(_ item: HomeProject) -> Bool {
    guard app.selection == nil, let top = app.paths[.sessions]?.last else { return false }
    switch top {
    case .project(let hostId, let path):
      return item.host.id == hostId && item.project?.path == path
    case .noProject(let hostId):
      return item.host.id == hostId && item.project == nil
    default:
      return false
    }
  }

  private func openProjectInDetail(_ item: HomeProject) {
    if let path = item.project?.path {
      onOpenRouteInDetail(.project(hostId: item.host.id, path: path))
    } else {
      onOpenRouteInDetail(.noProject(hostId: item.host.id))
    }
  }

  private func toggleCollapseAll(snapshot: HomeProjectsSnapshot, treeStates: [String: Bool], includesBots: Bool) {
    if isTreeStyle {
      let targets = snapshot.allDisplayedItems.filter { !$0.nodes.isEmpty }
      let projectsCollapsed = targets.isEmpty || targets.allSatisfy { treeStates[$0.foldKey] != true }
      let nextOpen = projectsCollapsed && (!includesBots || botsCollapsed)
      withAnimation(.snappy(duration: 0.22)) {
        if includesBots { botsCollapsed = !nextOpen }
        var updates = targets.map { (key: $0.foldKey, open: nextOpen) }
        if nextOpen && isGrouped {
          let hostKeys = Set(targets.map { homeHostFoldKey($0.host.id) })
          updates.append(contentsOf: hostKeys.map { (key: $0, open: true) })
        }
        app.folds.setMany(updates)
      }
    } else if isGrouped && hosts.count > 1 {
      let nextOpen = allHostsCollapsed && (!includesBots || botsCollapsed)
      withAnimation(.snappy(duration: 0.22)) {
        if includesBots { botsCollapsed = !nextOpen }
        app.folds.setMany(hosts.map { (key: homeHostFoldKey($0.id), open: nextOpen) })
      }
    } else if includesBots {
      withAnimation(.snappy(duration: 0.22)) {
        botsCollapsed.toggle()
      }
    }
  }

  private func makeDragHandler(
    for item: HomeProject,
    siblings: [HomeProject],
    flatAcrossHosts: Bool
  ) -> HomeProjectDragHandler? {
    guard isCustomSort, item.project != nil else { return nil }
    let canDrag = flatAcrossHosts || (item.host.state.isConnected && item.project?.movable == true)
    guard canDrag else { return nil }
    return HomeProjectDragHandler(
      canDrag: true,
      isDragging: draggingProjectId == item.id,
      draggingId: { draggingProjectId },
      onBeginDrag: { draggingProjectId = item.id },
      onReorder: { sourceId, target in
        reorderProject(sourceId: sourceId, target: target, in: siblings, flatAcrossHosts: flatAcrossHosts)
      },
      onEndDrag: { draggingProjectId = nil }
    )
  }

  private func reorderProject(
    sourceId: String,
    target: HomeProject,
    in siblings: [HomeProject],
    flatAcrossHosts: Bool
  ) {
    guard let sourceIndex = siblings.firstIndex(where: { $0.id == sourceId }),
      let targetIndex = siblings.firstIndex(where: { $0.id == target.id }),
      sourceIndex != targetIndex
    else { return }
    let source = siblings[sourceIndex]
    guard source.project != nil, target.project != nil, source.isPinned == target.isPinned else { return }

    if flatAcrossHosts {
      let ids = siblings.map(\.id)
      let destination = targetIndex > sourceIndex ? targetIndex + 1 : targetIndex
      withAnimation(.snappy(duration: 0.2)) {
        app.moveFlatProjects(ids, from: IndexSet(integer: sourceIndex), to: destination)
      }
      return
    }

    guard source.host === target.host,
      let sourcePath = source.project?.path,
      let targetPath = target.project?.path
    else { return }

    let sameBucket = siblings.filter { $0.project != nil && $0.isPinned == source.isPinned }
    guard let bucketFrom = sameBucket.firstIndex(where: { $0.id == sourceId }),
      let bucketTo = sameBucket.firstIndex(where: { $0.id == target.id }),
      bucketFrom != bucketTo
    else { return }

    if source.isPinned {
      var paths = sameBucket.compactMap { $0.project?.path }
      let moved = paths.remove(at: bucketFrom)
      paths.insert(moved, at: bucketTo)
      let host = source.host
      Task {
        do { try await host.client.setPinnedProjectOrder(paths) } catch {
          host.actionError = host.words(for: error)
        }
      }
    } else {
      let beforePath: String?
      if bucketTo < bucketFrom {
        beforePath = targetPath
      } else {
        beforePath = bucketTo + 1 < sameBucket.count ? sameBucket[bucketTo + 1].project?.path : nil
      }
      withAnimation(.snappy(duration: 0.2)) {
        source.host.moveProject(sourcePath, before: beforePath)
      }
    }
  }
}
