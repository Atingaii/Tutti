import KettuKit
import SwiftUI

/// A parent on Home: a top-level session with every session under it, or a workflow task with
/// its started steps and what their sessions started.
struct HomeNode: Identifiable, Equatable {
  typealias Kind = HomeTreeNode.Kind

  let host: HostModel
  let core: HomeTreeNode

  init(host: HostModel, core: HomeTreeNode) {
    self.host = host
    self.core = core
  }

  init(
    host: HostModel,
    kind: Kind,
    children: [HomeChild],
    subagents: [SessionSummary] = [],
    taskScratch: Bool = false
  ) {
    self.host = host
    self.core = HomeTreeNode(kind: kind, children: children, subagents: subagents, taskScratch: taskScratch)
  }

  var kind: Kind { core.kind }
  /// In tree order: each first-level child followed by what hangs under it.
  var children: [HomeChild] { core.children }
  /// A session's own sub-agents, oldest first; a task has none of its own.
  var subagents: [SessionSummary] { core.subagents }
  /// Those and the sub-agents they started in turn.
  var allSubagents: [SessionSummary] { core.allSubagents }

  var id: String { "\(host.id)/\(parentId)" }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.host === rhs.host && lhs.core == rhs.core
  }

  var parentId: String { core.id }
  var updatedAt: Double { core.updatedAt }
  var pinnedAt: Double? { core.pinnedAt }
  var pinScope: PinScope? { core.pinScope }
  var effectivePinScope: PinScope? { core.effectivePinScope }
  var projectPath: String { core.projectPath }
  var scratch: Bool { core.scratch }
  var isTask: Bool { core.isTask }
  var startedHereSession: SessionSummary? { core.startedHereSession }

  /// The parent itself waits: a session's own request, or what a task waits for besides its
  /// steps' sessions. Read-only `bot_work` sessions delegate their own permissions to their Bot.
  var ownWaits: Bool { core.ownWaits }

  /// The parent itself runs: a session's turn, or a task with a step at work.
  /// Bot-handled permissions on `bot_work` sessions display as running in project lists.
  var ownRuns: Bool { core.ownRuns }

  /// The parent's own sub-agent that asks, whose request shows on the parent's row.
  var askingSubagent: SessionSummary? { core.askingSubagent }

  /// What waits for the user here or below: what puts the row in Needs you.
  var needsYou: Bool { core.needsYou }

  /// It runs, or something under it does: a sub-agent can run on after its session's turn ended.
  var running: Bool { core.running }

  /// The requests waiting here and below, each session that asks counting one; a task counts
  /// each step that waits for the user, and one when it is stuck.
  var requests: Int { core.requests }

  /// The agents of what waits for the user here and below.
  var requestAgents: [String] { core.requestAgents }

  /// The agents at work here and below; a task counts by the agent of its working step.
  var runningAgents: [String] { core.runningAgents }

  /// The parent and what hangs under it failed, for the iPad sidebar's count.
  var failed: Bool { core.failed }

  /// Folded by default, a session opens on its own while something under it runs or waits.
  var opensByItself: Bool { core.opensByItself }

  /// The session that asks on the parent's row while it is folded: its own, else the first child's.
  var askingChild: HomeChild? { core.askingChild }
}

/// Home's groups, in the order they show; a parent sits in the first that holds it or anything
/// under it, as the desktop's status priority has it. Pinned ones lead Recent.
enum HomeGroup {
  case needsYou, running, recent

  init(_ node: HomeNode) {
    if node.needsYou {
      self = .needsYou
    } else if node.running || node.task?.status == .running {
      self = .running
    } else {
      self = .recent
    }
  }
}

extension HomeNode {
  var task: TaskSummary? { core.task }

  var session: SessionSummary? { core.session }
}

/// Home's parents on one computer by group, each in the order it shows: Needs you and Running the
/// latest first, Recent with the pinned ones leading in the order they were pinned.
struct HomeGroups {
  var needsYou: [HomeNode] = []
  var running: [HomeNode] = []
  var recent: [HomeNode] = []

  init() {}

  init(_ nodes: [HomeNode]) {
    for node in nodes { self[HomeGroup(node)].append(node) }
    needsYou.sort(by: Self.latestFirst)
    running.sort(by: Self.latestFirst)
    recent.sort(by: Self.pinnedFirst)
  }

  /// Several computers' groups as one.
  init(merging groups: [HomeGroups]) {
    guard groups.count != 1 else {
      self = groups[0]
      return
    }
    needsYou = groups.flatMap(\.needsYou).sorted(by: Self.latestFirst)
    running = groups.flatMap(\.running).sorted(by: Self.latestFirst)
    recent = groups.flatMap(\.recent).sorted(by: Self.pinnedFirst)
  }

  var all: [HomeNode] { needsYou + running + recent }

  subscript(group: HomeGroup) -> [HomeNode] {
    get {
      switch group {
      case .needsYou: needsYou
      case .running: running
      case .recent: recent
      }
    }
    set {
      switch group {
      case .needsYou: needsYou = newValue
      case .running: running = newValue
      case .recent: recent = newValue
      }
    }
  }

  /// Puts a parent built again where it now belongs, in place of the one it replaces.
  mutating func replace(_ old: HomeNode, with new: HomeNode) {
    let from = HomeGroup(old)
    if let at = self[from].firstIndex(where: { $0.id == old.id }) { self[from].remove(at: at) }
    let to = HomeGroup(new)
    let order = to == .recent ? Self.pinnedFirst : Self.latestFirst
    let at = self[to].partitioningIndex { order(new, $0) }
    self[to].insert(new, at: at)
  }

  private static func latestFirst(_ a: HomeNode, _ b: HomeNode) -> Bool {
    a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : a.id < b.id
  }

  private static func pinnedFirst(_ a: HomeNode, _ b: HomeNode) -> Bool {
    switch (a.pinnedAt, b.pinnedAt) {
    case (let x?, let y?): x != y ? x < y : a.id < b.id
    case (_?, nil): true
    case (nil, _?): false
    case (nil, nil): latestFirst(a, b)
    }
  }
}

extension Array {
  /// The first index whose element `belongsAfter` holds for, in an array where it holds for a tail.
  fileprivate func partitioningIndex(where belongsAfter: (Element) -> Bool) -> Int {
    var low = 0
    var high = count
    while low < high {
      let middle = (low + high) / 2
      if belongsAfter(self[middle]) { high = middle } else { low = middle + 1 }
    }
    return low
  }
}

/// The counts the notifications and the Overview follow of one computer's parents, kept as
/// parents change.
struct HomeTotals: Equatable {
  /// The requests below the parents that need the user.
  var needsYou = 0
  /// The parents ready to look at or waiting for the user, as the Overview marks them.
  var overview = 0
  /// The parents ready to deliver, for the Overview badge fallback when nothing waits.
  var ready = 0

  init(_ nodes: [HomeNode] = []) {
    for node in nodes { add(node, 1) }
  }

  mutating func replace(_ old: HomeNode, with new: HomeNode) {
    add(old, -1)
    add(new, 1)
  }

  private mutating func add(_ node: HomeNode, _ sign: Int) {
    if node.needsYou { needsYou += sign * node.requests }
    let state = OverviewRow.state(node)
    if state == .ready || state == .you { overview += sign }
    if state == .ready { ready += sign }
  }
}

extension HostModel {
  /// Home's parents on this computer: the top-level sessions the user started and the tasks, each
  /// with what hangs under it. Archived ones and what is under them are left out.
  var homeTree: [HomeNode] { cachedHomeTree }

  /// The Bot work sessions put in their projects here, running or done, but the archived ones.
  func projectBotWorkNodes(shownBotIds: Set<String> = []) -> [HomeNode] {
    var nodes: [HomeNode] = []
    for summary in summaries.values
    where summary.origin == .botWork && summary.isProjectListed(shownBotIds: shownBotIds)
      && !isArchived(summary.id)
    {
      if let parent = summary.parentId, summaries[parent] != nil { continue }
      let core = HomeTreeBuilder.sessionNode(summary, summaries: summaries, index: homeIndex)
      nodes.append(HomeNode(host: self, core: core))
    }
    return nodes
  }

  /// Builds the tree whole, as `HostModel.publish()` does when a session moved, projects changed,
  /// or the tasks changed, with what lets a later change build again only the parent it touched.
  func buildHomeTree() -> (nodes: [HomeNode], index: HomeTreeIndex) {
    let built = HomeTreeBuilder.build(summaries: summaries, tasks: tasks, projects: projects)
    return (built.nodes.map { HomeNode(host: self, core: $0) }, built.index)
  }

  /// `node` built again from the summaries and tasks as they are now; nil once it is gone.
  func rebuilt(_ node: HomeNode, _ index: HomeTreeIndex) -> HomeNode? {
    HomeTreeBuilder.rebuild(node.core, summaries: summaries, tasks: tasks, index: index)
      .map { HomeNode(host: self, core: $0) }
  }
}
