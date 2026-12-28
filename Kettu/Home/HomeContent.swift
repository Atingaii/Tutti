import KettuKit
import SwiftUI

/// What Home's list is narrowed to.
enum HomeOnly: Hashable, CaseIterable {
  case all, waiting, running, unread

  var name: String {
    switch self {
    case .all: String(localized: "All")
    case .waiting: String(localized: "Needs you")
    case .running: String(localized: "Running")
    case .unread: String(localized: "Unread")
    }
  }

  @MainActor func holds(_ node: HomeNode) -> Bool {
    switch self {
    case .all: true
    case .waiting: node.needsYou
    case .running: HomeGroup(node) == .running
    case .unread: node.core.hasUnread
    }
  }

  @MainActor func holds(_ item: HostBot) -> Bool {
    switch self {
    case .all: true
    case .waiting: HomeBotLine(item).state == .waits
    case .running: HomeBotLine(item).state == .runs
    case .unread: item.bot.unread
    }
  }
}

/// Home's list as it is drawn: the Pinned section (Bots, projects, sessions and tasks), then either
/// one part for each computer (its Bots, computer-pinned projects/sessions, and unpinned projects),
/// or the remaining Bots and projects across all computers shown.
struct HomeContent: Equatable {
  struct Group: Identifiable, Equatable {
    let host: HostModel
    /// Computer-pinned Bots on this host (by local drag order when dragged, else `pinnedAt` asc, then id).
    let pinnedBots: [HostBot]
    /// Remaining unpinned Bots on this host in `HomeBotOrder`.
    let unpinnedBots: [HostBot]
    var bots: [HostBot] { pinnedBots + unpinnedBots }
    /// Projects and No project pinned on this computer (after its Bots, before its unpinned projects).
    let pinnedProjects: [HomeProject]
    /// Sessions and tasks pinned on this computer (after computer-pinned projects, before unpinned projects).
    let pinnedNodes: [HomeNode]
    /// Unpinned projects and No project on this computer.
    let projects: [HomeProject]
    let hiddenEmpty: Int
    /// True when this computer has at least one item in Home's top Pinned section.
    let hasTopPinned: Bool

    var id: String { host.id }

    static func == (a: Self, b: Self) -> Bool {
      a.host === b.host && a.pinnedBots == b.pinnedBots && a.unpinnedBots == b.unpinnedBots
        && a.pinnedProjects == b.pinnedProjects && a.pinnedNodes == b.pinnedNodes
        && a.projects == b.projects && a.hiddenEmpty == b.hiddenEmpty && a.hasTopPinned == b.hasTopPinned
    }

    @MainActor var waiting: Int {
      bots.count { HomeBotLine($0).state == .waits }
        + pinnedProjects.reduce(0) { $0 + $1.treeWaitingCount }
        + pinnedNodes.reduce(0) { $1.needsYou ? $0 + max(1, $1.requests) : $0 }
        + projects.reduce(0) { $0 + $1.treeWaitingCount }
    }
    @MainActor var running: Int {
      bots.count { HomeBotLine($0).state == .runs }
        + pinnedProjects.reduce(0) { $0 + $1.treeRunningCount }
        + pinnedNodes.count { HomeGroup($0) == .running }
        + projects.reduce(0) { $0 + $1.treeRunningCount }
    }
  }

  /// Items in Home's top Pinned section: Bots -> projects -> sessions and tasks.
  /// Global (`.sidebar`) and computer-pinned (`.global`, in flat/single-computer mode) sub-groups
  /// stay distinct so drag-to-reorder stays within one place and never crosses pin scopes.
  var pinnedGlobalBots: [HostBot] = []
  var pinnedComputerBots: [HostBot] = []
  var pinnedBots: [HostBot] { pinnedGlobalBots + pinnedComputerBots }
  var pinnedGlobalProjects: [HomeProject] = []
  var pinnedComputerProjects: [HomeProject] = []
  var pinnedProjects: [HomeProject] { pinnedGlobalProjects + pinnedComputerProjects }
  var pinnedNodes: [HomeNode] = []
  var groups: [Group] = []
  /// Drawn as one list of Bots and one of projects: a single computer, or the flat list of all.
  var parts = true
  /// Remaining unpinned Bots in `parts` mode, preserving cross-computer `HomeBotOrder`.
  var flatBots: [HostBot] = []
  var bots: [HostBot] { parts ? flatBots : groups.flatMap(\.bots) }
  /// The remaining unpinned projects of a flat / single-computer list.
  var projects: [HomeProject] = []

  var pinnedCount: Int { pinnedBots.count + pinnedProjects.count + pinnedNodes.count }
  var hasPinned: Bool { pinnedCount > 0 }
  var hasAnyBots: Bool { !pinnedBots.isEmpty || !bots.isEmpty }
  var hasAnyProjects: Bool {
    !pinnedProjects.isEmpty || !projects.isEmpty
      || groups.contains { !$0.pinnedProjects.isEmpty || !$0.projects.isEmpty }
  }

  var isEmpty: Bool {
    !hasPinned && flatBots.isEmpty && projects.isEmpty
      && groups.allSatisfy {
        $0.bots.isEmpty && $0.pinnedProjects.isEmpty && $0.pinnedNodes.isEmpty && $0.projects.isEmpty
      }
  }

  @MainActor var pinnedWaiting: Int {
    pinnedBots.count { HomeBotLine($0).state == .waits }
      + pinnedProjects.reduce(0) { $0 + $1.treeWaitingCount }
      + pinnedNodes.reduce(0) { $1.needsYou ? $0 + max(1, $1.requests) : $0 }
  }

  @MainActor var pinnedRunning: Int {
    pinnedBots.count { HomeBotLine($0).state == .runs }
      + pinnedProjects.reduce(0) { $0 + $1.treeRunningCount }
      + pinnedNodes.count { HomeGroup($0) == .running }
  }

  @MainActor static func build(
    _ app: AppModel, hosts: [HostModel], botOrder: String, pinnedBotOrder: String = ""
  ) -> HomeContent {
    let several = app.hosts.count > 1 && hosts.count > 1
    let byComputer = several && app.homeProjectLayout == .computer
    let snapshot = HomeProjectsSnapshot.build(
      hosts: hosts, several: several, layout: app.homeProjectLayout, sort: app.homeProjectSort,
      showEmpty: app.homeShowEmptyProjects && app.homeOnly == .all, flatOrder: app.homeFlatProjectOrder,
      shownBotIds: app.shownProjectBotIds)
    let only = app.homeOnly

    // 1. Partition Bots: global -> top Pinned; computer-pinned -> host's top Bots (or top Pinned in parts mode).
    let pinnedBotRank = Dictionary(BotOrder.parse(pinnedBotOrder).enumerated().map { ($1, $0) }) { first, _ in first }
    let orderedBots = HomeBotOrder.ordered(
      hosts.flatMap { host in host.bots.map { HostBot(host: host, bot: $0) } }, saved: botOrder
    )
    .filter(only.holds)
    let botPartition = HomePinPlacement.partitionBots(
      orderedBots.map { item in
        HomePinPlacement.BotEntry(
          id: item.id, hostId: item.host.id, pin: item.host.botPins[item.bot.id],
          orderRank: pinnedBotRank[item.id], item: item)
      },
      byComputer: byComputer
    )

    // 2. Partition sessions & tasks: `.sidebar` -> top Pinned, `.global` -> computer-pinned (or top Pinned),
    //    `.project` and unpinned stay inside their projects.
    let allNodes = snapshot.allFlatEditableItems.flatMap(\.nodes).filter(only.holds)
    let nodePartition = HomePinPlacement.partitionNodes(
      allNodes.map { node in
        HomePinPlacement.NodeEntry(
          id: node.id, hostId: node.host.id, pinnedAt: node.pinnedAt, pinScope: node.pinScope, item: node)
      },
      byComputer: byComputer
    )

    /// Rebuilds project buckets keeping only unpinned and `.project`-pinned sessions/tasks matching `only`.
    func projectRows(_ items: [HomeProject]) -> [HomeProject] {
      let shown = items.compactMap { item -> HomeProject? in
        let nodes = item.nodes.filter { node in
          let scope = node.effectivePinScope
          return (scope == nil || scope == .project) && only.holds(node)
        }
        if nodes.isEmpty && ((item.project == nil && !item.isPinned) || only != .all) { return nil }
        return HomeProject(host: item.host, project: item.project, nodes: nodes)
      }
      return shown.filter { $0.project != nil } + shown.filter { $0.project == nil }
    }

    let pinnedProjectRank = Dictionary(app.homePinnedProjectOrder.enumerated().map { ($1, $0) }) { first, _ in first }
    let useCustomRank = app.homeProjectSort == .custom

    func projectEntry(_ item: HomeProject) -> HomePinPlacement.ProjectEntry<HomeProject> {
      let hostRank: Int? =
        if let path = item.project?.path, let order = item.host.noProject?.pinnedProjectOrder {
          order.firstIndex(of: path)
        } else {
          nil
        }
      let topRank: Int? = useCustomRank ? (several ? pinnedProjectRank[item.id] : hostRank) : nil
      return HomePinPlacement.ProjectEntry(
        id: item.id,
        hostId: item.host.id,
        pinnedAt: item.pinnedAt,
        pinScope: item.pinScope,
        topPinRank: topRank,
        computerPinRank: useCustomRank ? hostRank : nil,
        item: item
      )
    }

    var content = HomeContent()
    content.parts = !byComputer
    content.pinnedGlobalBots = botPartition.topGlobal
    content.pinnedComputerBots = botPartition.topComputer
    content.pinnedNodes = nodePartition.topPinned

    if content.parts {
      let flatRows = projectRows(snapshot.flatItems)
      let projectPartition = HomePinPlacement.partitionProjects(
        flatRows.map(projectEntry),
        byComputer: false
      )
      content.pinnedGlobalProjects = projectPartition.topGlobal
      content.pinnedComputerProjects = projectPartition.topComputer
      content.projects = projectPartition.unpinned
      content.flatBots = botPartition.unpinned
      content.groups = hosts.map { host in
        Group(
          host: host, pinnedBots: [], unpinnedBots: [], pinnedProjects: [], pinnedNodes: [], projects: [],
          hiddenEmpty: 0, hasTopPinned: false)
      }
    } else {
      let allGroupRows = snapshot.groups.flatMap { projectRows($0.items) }
      let projectPartition = HomePinPlacement.partitionProjects(
        allGroupRows.map(projectEntry),
        byComputer: true
      )
      content.pinnedGlobalProjects = projectPartition.topGlobal
      content.pinnedComputerProjects = projectPartition.topComputer
      let topHosts = botPartition.hostsWithTopPinned
        .union(projectPartition.hostsWithTopPinned)
        .union(nodePartition.hostsWithTopPinned)
      let unpinnedByHost = Dictionary(grouping: projectPartition.unpinned, by: \.host.id)

      content.groups = snapshot.groups.compactMap { group in
        let hostId = group.host.id
        let computerBots = botPartition.computerPinnedByHost[hostId] ?? []
        let freeBots = botPartition.unpinned.filter { $0.host === group.host }
        let hostPinnedProjects = projectPartition.computerPinnedByHost[hostId] ?? []
        let hostPinnedNodes = nodePartition.computerPinnedByHost[hostId] ?? []
        let hostProjects = unpinnedByHost[hostId] ?? []
        let made = Group(
          host: group.host,
          pinnedBots: computerBots,
          unpinnedBots: freeBots,
          pinnedProjects: hostPinnedProjects,
          pinnedNodes: hostPinnedNodes,
          projects: hostProjects,
          hiddenEmpty: group.hiddenEmptyCount,
          hasTopPinned: topHosts.contains(hostId)
        )
        let emptyGroup =
          made.bots.isEmpty && made.pinnedProjects.isEmpty && made.pinnedNodes.isEmpty && made.projects.isEmpty
        return only != .all && emptyGroup ? nil : made
      }
    }
    return content
  }

  /// Every project drawn, in either arrangement (Pinned, computer-pinned, and unpinned).
  var allProjects: [HomeProject] {
    pinnedProjects + (parts ? projects : groups.flatMap { $0.pinnedProjects + $0.projects })
  }

  /// Every top-level pinned session or task row (in top Pinned and under each computer).
  var allPinnedNodes: [HomeNode] {
    pinnedNodes + groups.flatMap(\.pinnedNodes)
  }
}
