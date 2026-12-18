import KettuKit
import SwiftUI

/// Home (Sessions tab root): computer scope top bar + greeting & live status + collapsible cross-host
/// Bots strip + Projects list (Project list / Expandable tree, By computer / Flat list) with direct
/// hold-and-drag reordering in place when Sort = Custom.
struct HomeView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked
  @AppStorage(HomeBotsStripStorage.collapsedKey) private var botsCollapsed = false
  @State private var runs = RunLines()
  /// Home's reads of running sessions stop while another page covers it, so they do not hold up
  /// the session opened from it.
  @State private var onScreen = false
  /// What Home showed when another page covered it. Drawn from this until it is back, so the
  /// summaries of a session streaming in front do not draw Home again behind it.
  @State private var covered: Covered?
  /// Currently dragged project row ID during direct hold-and-drag reorder.
  @State private var draggingProjectId: String?

  private struct Covered {
    let groups: HomeGroups
    let snapshot: HomeProjectsSnapshot
    let empty: Bool
  }

  /// The computer the list is filtered to, while it is still paired.
  private var filtered: HostModel? { app.hostFilter.flatMap(app.host) }
  private var hosts: [HostModel] { filtered.map { [$0] } ?? app.hosts }
  /// Several computers are shown, so each row names its own.
  private var several: Bool { app.hosts.count > 1 && filtered == nil }
  /// Whether Projects are currently grouped by computer.
  private var isGrouped: Bool { several && app.homeProjectLayout == .computer }
  /// Whether Projects are rendered as the desktop-style expandable tree.
  private var isTreeStyle: Bool { app.homeProjectStyle == .tree }
  /// Direct hold-and-drag project reordering is active only in Custom sort.
  private var isCustomSort: Bool { app.homeProjectSort == .custom }
  /// True when a single computer is chosen and offline, dimming the cached content below the banner.
  private var filteredOffline: Bool { filtered?.isOffline == true }

  /// Nothing on any computer: no session, project or Bot. Only once a host has answered: before
  /// that Home is still loading.
  private var isEmpty: Bool {
    if let covered { return covered.empty }
    return app.hosts.allSatisfy { host in
      host.homeTree.isEmpty && host.bots.isEmpty && host.waitingBotWorkSessions.isEmpty
        && !host.projects.contains { $0.archivedAt == nil }
    } && (app.hosts.isEmpty || app.hosts.contains(where: \.loaded))
  }

  /// While none of those shown is connected: the computers still being reached, else all of them.
  private var reaching: [HostModel] {
    guard !hosts.contains(where: { $0.state.isConnected }) else { return [] }
    let busy = hosts.filter { $0.signal.isBusy }
    return busy.isEmpty ? hosts : busy
  }

  /// Whether every visible host group is currently collapsed.
  private var allHostsCollapsed: Bool {
    !hosts.isEmpty && hosts.allSatisfy { !app.folds.isOpen(key: homeHostFoldKey($0.id), defaultOpen: true) }
  }

  var body: some View {
    let groups = covered?.groups ?? HomeGroups(merging: hosts.map(\.homeGroups))
    let nodes = groups.all
    let snapshot =
      covered?.snapshot
      ?? HomeProjectsSnapshot.build(
        hosts: hosts,
        several: several,
        layout: app.homeProjectLayout,
        sort: app.homeProjectSort,
        showEmpty: app.homeShowEmptyProjects,
        flatOrder: app.homeFlatProjectOrder,
        hiddenBotIds: app.hiddenProjectBotIds
      )
    let empty = isEmpty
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

    List {
      Group {
        if !app.pairingRequests.dismissedCards.isEmpty {
          PendingPairingBanner()
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
        if inSplitLayout && !splitSidebarDocked {
          HostFilterChips().padding(.horizontal, 20).padding(.top, 8)
        }
        HomeGreeting(line: greetingLine(nodes: nodes, running: groups.running), chosen: filtered)
          .padding(.bottom, 4)
        if let filtered, filtered.isOffline {
          offline(filtered)
        }
        if showBotsSection {
          HomeBotsStrip(hosts: hosts, several: several)
            .opacity(filteredOffline ? 0.45 : 1)
            .moveDisabled(true)
        }
        if empty {
          HomeEmpty()
        } else {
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
          if snapshot.flatItems.isEmpty && snapshot.hiddenEmptyCount == 0, let filtered {
            Text(
              filtered.state.isConnected
                ? "No projects on \(filtered.displayName) yet."
                : "\(filtered.displayName) is offline. Its projects show here once it is back."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 4)
          }
        }
      }
      .plainRow()
      if !empty {
        browseContent(snapshot: snapshot, treeStates: treeStates)
      }
    }
    // Allow compact rows without forcing a minimum list row height.
    .environment(\.defaultMinListRowHeight, 0)
    .plainList()
    .contentMargins(.bottom, 24, for: .scrollContent)
    .modifier(HomeBars())
    .onChange(of: app.hostFilter) { draggingProjectId = nil }
    .onChange(of: app.homeProjectLayout) { draggingProjectId = nil }
    .onChange(of: app.homeProjectStyle) { draggingProjectId = nil }
    .onChange(of: app.homeProjectSort) { draggingProjectId = nil }
    .onAppear {
      onScreen = true
      covered = nil
    }
    .onDisappear {
      onScreen = false
      draggingProjectId = nil
      covered = Covered(groups: groups, snapshot: snapshot, empty: empty)
    }
    .task(id: onScreen ? runs.key(followed(snapshot.allDisplayedItems, treeStates: treeStates)) : nil) {
      if onScreen { await runs.follow(followed(snapshot.allDisplayedItems, treeStates: treeStates)) }
    }
    .task(id: onScreen ? missingSteps(nodes) : nil) {
      if onScreen { await loadSteps(nodes) }
    }
  }

  /// Running counts sessions at work now and not waiting for the user, who is counted once, under
  /// need you: the requests of the computers shown, as the request bar holds them.
  private func greetingLine(nodes: [HomeNode], running: [HomeNode]) -> HomeGreeting.Line {
    if isEmpty { return .empty }
    if !reaching.isEmpty && filtered == nil { return .reaching(reaching) }
    let ready = nodes.count { OverviewRow.state($0) == .ready }
    let requests = app.requests.items(in: app, on: hosts)
    return .status(
      requests: requests.count, requestAgents: requests.flatMap(\.agentIds),
      running: running.count, runningAgents: running.flatMap(\.runningAgents), ready: ready, host: filtered)
  }

  /// The chosen computer is offline: what shows is what it last synced.
  private func offline(_ host: HostModel) -> some View {
    Banner(tone: .warn, icon: .wifiOff) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text("Showing what it last synced. New sessions and requests appear once it’s back.")
          .frame(maxWidth: .infinity, alignment: .leading)
        Button("Retry") { host.retry() }
          .buttonStyle(.secondary(.small))
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 8)
  }

  // MARK: Projects browse & direct drag reorder

  /// The running turn a project's row names, when it names one session.
  private func run(_ item: HomeProject) -> RunLine? {
    item.runningSession.flatMap { runs.line(item.host, $0) }
  }

  /// Toggles collapse/expand across visible project groups/trees AND the Bots strip together.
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

  @ViewBuilder private func browseContent(snapshot: HomeProjectsSnapshot, treeStates: [String: Bool]) -> some View {
    if isGrouped {
      ForEach(Array(snapshot.groups.enumerated()), id: \.element.id) { index, group in
        let foldKey = homeHostFoldKey(group.host.id)
        let isOpen = app.folds.isOpen(key: foldKey, defaultOpen: true)
        HomeHostSectionHeader(
          group: group,
          isFirst: index == 0,
          collapsed: !isOpen,
          onToggle: {
            withAnimation(.snappy(duration: 0.22)) {
              app.folds.set(key: foldKey, open: !isOpen)
            }
          }
        )
        .plainRow()
        if isOpen {
          if group.items.isEmpty && group.hiddenEmptyCount > 0 {
            HomeHostEmptyProjectsNote(hiddenCount: group.hiddenEmptyCount) {
              withAnimation(.snappy) { app.homeShowEmptyProjects = true }
            }
            .plainRow()
          } else if group.items.isEmpty {
            HomeHostNoProjectsHint(host: group.host)
              .plainRow()
          } else {
            ForEach(group.items) { item in
              projectBrowseItem(
                item: item,
                siblings: group.items,
                showHostPill: false,
                flatAcrossHosts: false,
                treeStates: treeStates
              )
            }
          }
        }
      }
    } else {
      if snapshot.flatItems.isEmpty && snapshot.hiddenEmptyCount > 0 {
        HomeHostEmptyProjectsNote(hiddenCount: snapshot.hiddenEmptyCount) {
          withAnimation(.snappy) { app.homeShowEmptyProjects = true }
        }
        .plainRow()
      } else {
        ForEach(snapshot.flatItems) { item in
          projectBrowseItem(
            item: item,
            siblings: snapshot.flatItems,
            showHostPill: several,
            flatAcrossHosts: several,
            treeStates: treeStates
          )
        }
      }
    }
  }

  @ViewBuilder private func projectBrowseItem(
    item: HomeProject,
    siblings: [HomeProject],
    showHostPill: Bool,
    flatAcrossHosts: Bool,
    treeStates: [String: Bool]
  ) -> some View {
    let dragHandler = makeDragHandler(for: item, siblings: siblings, flatAcrossHosts: flatAcrossHosts)
    if isTreeStyle {
      let open = treeStates[item.foldKey] ?? false
      HomeTreeProjectSection(
        item: item,
        isOpen: open,
        showHostPill: showHostPill,
        runs: runs,
        drag: dragHandler,
        onToggle: {
          withAnimation(.snappy(duration: 0.22)) {
            app.folds.set(key: item.foldKey, open: !open)
          }
        }
      )
    } else {
      HomeProjectRow(item: item, run: run(item), several: several, showHostPill: showHostPill, drag: dragHandler)
        .equatable()
        .plainRow()
    }
  }

  /// Builds direct hold-and-drag reorder handler when Sort == Custom.
  /// `No project` is fixed first; pinned projects reorder among pinned; unpinned among unpinned.
  private func makeDragHandler(
    for item: HomeProject,
    siblings: [HomeProject],
    flatAcrossHosts: Bool
  ) -> HomeProjectDragHandler? {
    guard isCustomSort, item.project != nil else { return nil }
    let canDrag: Bool =
      if flatAcrossHosts {
        true
      } else {
        item.host.state.isConnected && item.project?.movable == true
      }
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
    guard source.project != nil, target.project != nil else { return }
    // Pinned projects reorder only among pinned projects, and unpinned among unpinned.
    guard source.isPinned == target.isPinned else { return }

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
      let beforePath: String? =
        if bucketTo < bucketFrom {
          targetPath
        } else {
          bucketTo + 1 < sameBucket.count ? sameBucket[bucketTo + 1].project?.path : nil
        }
      withAnimation(.snappy(duration: 0.2)) {
        source.host.moveProject(sourcePath, before: beforePath)
      }
    }
  }

  // MARK: What the rows read

  /// The sessions whose running turn Home displays: each project's summary session in drilldown,
  /// or every visible running session under expanded projects in tree mode.
  private func followed(_ projects: [HomeProject], treeStates: [String: Bool]) -> [HomeSession] {
    if isTreeStyle {
      var result: [HomeSession] = []
      for item in projects where treeStates[item.foldKey] == true {
        for node in item.visibleTreeNodes {
          if let summary = node.session, summary.status.isRunning {
            result.append((item.host, summary))
          }
        }
      }
      return result
    }
    return projects.compactMap { item -> HomeSession? in
      guard let summary = item.runningSession, summary.status.isRunning else { return nil }
      return (item.host, summary)
    }
  }

  /// The step sessions of the tasks shown that the lists do not have yet.
  private func missingSteps(_ nodes: [HomeNode]) -> String {
    nodes.compactMap { node -> String? in
      guard let task = node.task, node.host.state.isConnected else { return nil }
      let missing = task.steps.compactMap(\.sessionId).filter { node.host.summaries[$0] == nil }
      return missing.isEmpty ? nil : "\(node.host.id)/\(task.id):\(missing.joined(separator: ","))"
    }
    .joined(separator: ";")
  }

  private func loadSteps(_ nodes: [HomeNode]) async {
    for node in nodes {
      guard let task = node.task, node.host.state.isConnected,
        task.steps.contains(where: { $0.sessionId.map { node.host.summaries[$0] == nil } ?? false })
      else { continue }
      await node.host.loadTaskSessions(task.id)
    }
  }
}

/// Home's bars: the tabs' own top bar on iPhone; on iPad, where Home is the detail column, the
/// navigation bar with search and, when the split sidebar is collapsed, the account entry.
private struct HomeBars: ViewModifier {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked

  func body(content: Content) -> some View {
    if inSplitLayout {
      content
        .navigationTitle("Sessions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .principal) { Text(verbatim: "") }
          AccountToolbarItem()
          if !splitSidebarDocked {
            ToolbarItem(placement: .topBarTrailing) {
              OverviewButton()
            }
            .kettuSharedBackgroundHidden()
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                app.open(.search)
              } label: {
                Image(icon: .search)
              }
              .accessibilityLabel("Search")
            }
          }
        }
    } else {
      content.tabTopBar(overview: true)
    }
  }
}
