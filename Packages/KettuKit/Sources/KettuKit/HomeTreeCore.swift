import Foundation

extension SessionSummary {
  /// It asks the user something, a permission, a question or a plan.
  public var waits: Bool { permissionCount > 0 || attention == .permission }

  /// Its turn runs or starts.
  public var working: Bool { status.isRunning || status == .starting }
}

extension TaskSummary {
  /// The steps that started, in the order they first started, as rows under the task.
  public var startedSteps: [TaskStepSummary] {
    steps.filter { $0.rounds > 0 && $0.startedAt != nil }
      .sorted { ($0.startedAt ?? 0, $0.id) < ($1.startedAt ?? 0, $1.id) }
  }
}

/// A row under a parent on Home: a sub-session, or a task's started step. Sub-agents hang on no
/// row of their own; the row of the session that started them counts them in its badge.
public struct HomeChild: Identifiable, Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case session(SessionSummary)
    /// A started step, with its session's summary once the list has it.
    case step(TaskStepSummary, session: SessionSummary?)
  }

  public let kind: Kind
  /// 1 right under the parent; 2 for everything deeper, which aligns with the second level.
  public let level: Int
  /// Its session's sub-agents, oldest first.
  public var subagents: [SessionSummary] = []
  /// Those and the sub-agents they started in turn, which the row's count and its list show.
  public var allSubagents: [SessionSummary] = []
  /// The conversation whose suggestion card started the task, which hangs first under it.
  public var startedHere = false

  public init(
    kind: Kind,
    level: Int,
    subagents: [SessionSummary] = [],
    allSubagents: [SessionSummary]? = nil,
    startedHere: Bool = false
  ) {
    self.kind = kind
    self.level = level
    self.subagents = subagents
    self.allSubagents = allSubagents ?? subagents
    self.startedHere = startedHere
  }

  public var id: String {
    switch kind {
    case .session(let summary): summary.id
    case .step(let step, _): "step/\(step.id)"
    }
  }

  /// The session it opens; a person's step has none.
  public var sessionId: String? {
    switch kind {
    case .session(let summary): summary.id
    case .step(let step, _): step.sessionId
    }
  }

  public var session: SessionSummary? {
    switch kind {
    case .session(let summary): summary
    case .step(_, let session): session
    }
  }

  /// The session whose request its row shows: its own, else one of its sub-agents'.
  public var asking: SessionSummary? {
    if let session, session.waits { return session }
    return allSubagents.first(where: \.waits)
  }

  /// Its session or one of its sub-agents asks a permission, a question or a plan.
  public var waits: Bool { asking != nil }

  /// It runs, or a sub-agent of its session still does after its turn ended.
  public var running: Bool {
    let own =
      switch kind {
      case .session(let summary): summary.working
      case .step(let step, _): step.state == .running
      }
    return own || allSubagents.contains(where: \.working)
  }

  public var updatedAt: Double {
    switch kind {
    case .session(let summary): summary.updatedAt
    case .step(let step, let session): session?.updatedAt ?? step.endedAt ?? step.startedAt ?? 0
    }
  }

  public var agentId: String? {
    switch kind {
    case .session(let summary): summary.agentId
    case .step(let step, _): step.agentId
    }
  }
}

/// Host-independent data core of a top-level Home parent (a user session or a workflow task)
/// together with its nested children, sub-agents, and scratch classification.
public struct HomeTreeNode: Identifiable, Equatable, Sendable {
  public enum Kind: Equatable, Sendable {
    case session(SessionSummary)
    case task(TaskSummary)
  }

  public let kind: Kind
  /// In tree order: each first-level child followed by what hangs under it.
  public let children: [HomeChild]
  /// A session's own sub-agents, oldest first; a task has none of its own.
  public var subagents: [SessionSummary]
  /// Those and the sub-agents they started in turn, which the row's count and its list show.
  public var allSubagents: [SessionSummary]
  /// True when a `.task` node belongs to "No project" (started from a scratch session or running
  /// in a scratch directory outside any registered project).
  public var taskScratch: Bool

  public init(
    kind: Kind,
    children: [HomeChild],
    subagents: [SessionSummary] = [],
    allSubagents: [SessionSummary]? = nil,
    taskScratch: Bool = false
  ) {
    self.kind = kind
    self.children = children
    self.subagents = subagents
    self.allSubagents = allSubagents ?? subagents
    self.taskScratch = taskScratch
  }

  public var id: String {
    switch kind {
    case .session(let summary): summary.id
    case .task(let task): task.id
    }
  }

  public var task: TaskSummary? {
    if case .task(let task) = kind { task } else { nil }
  }

  public var session: SessionSummary? {
    if case .session(let summary) = kind { summary } else { nil }
  }

  /// The originating top-level session adopted under a task, if any.
  public var startedHereSession: SessionSummary? {
    children.first(where: \.startedHere)?.session
  }

  public var createdAt: Double {
    switch kind {
    case .session(let summary): summary.createdAt
    case .task(let task): task.createdAt
    }
  }

  public var updatedAt: Double {
    switch kind {
    case .session(let summary): summary.updatedAt
    case .task(let task): max(task.updatedAt, startedHereSession?.updatedAt ?? 0)
    }
  }

  /// Pin timestamp for grouping and ordering: a task inherits its adopted originating session's
  /// pin when the task itself is not pinned, keeping pinned sessions visible at the top.
  public var pinnedAt: Double? {
    switch kind {
    case .session(let summary): summary.pinnedAt
    case .task(let task): task.pinnedAt ?? startedHereSession?.pinnedAt
    }
  }

  /// Pin scope for grouping and placement, inheriting from the originating session when a task
  /// inherits its pin.
  public var pinScope: PinScope? {
    switch kind {
    case .session(let summary): summary.pinScope
    case .task(let task): task.pinnedAt != nil ? task.pinScope : startedHereSession?.pinScope
    }
  }

  /// Effective pin place when pinned (`nil` when unpinned; absent `pinScope` reads as `.global`).
  public var effectivePinScope: PinScope? {
    guard pinnedAt != nil else { return nil }
    return pinScope ?? .global
  }

  public var projectPath: String {
    switch kind {
    case .session(let summary): summary.projectPath
    case .task(let task): task.projectPath
    }
  }

  public var scratch: Bool {
    switch kind {
    case .session(let summary): summary.scratch
    case .task: taskScratch
    }
  }

  public var isTask: Bool {
    if case .task = kind { true } else { false }
  }

  /// The parent itself waits: a session's own request, or what a task waits for besides its
  /// steps' sessions. Read-only `bot_work` sessions delegate their own permissions to their Bot.
  public var ownWaits: Bool {
    switch kind {
    case .session(let summary): return summary.origin != .botWork && summary.waits
    case .task(let task):
      guard task.status == .running && task.needsYou else { return false }
      let stepSessionWaits = children.contains { child in
        if case .step(_, let session) = child.kind { return session?.waits == true }
        return false
      }
      if let kinds = task.needKinds, !kinds.isEmpty {
        if kinds.contains(where: { $0 != "asking" }) { return true }
        // Keep the task waiting when a step that needs the user has no loaded session here
        // (for example, while sessions are missing or the step runs on another host).
        if children.contains(where: \.waits) { return false }
        return task.steps.contains { step in
          step.state == .needsYou
            && !children.contains { child in
              if case .step(let s, let session) = child.kind { return s.id == step.id && session != nil }
              return false
            }
        }
      }
      return !stepSessionWaits
    }
  }

  /// The parent itself runs: a session's turn, or a task with a step at work.
  /// Bot-handled permissions on `bot_work` sessions display as running in project lists.
  public var ownRuns: Bool {
    switch kind {
    case .session(let summary):
      summary.working || (summary.origin == .botWork && (summary.waits || summary.status == .awaitingPermission))
    case .task(let task): task.status == .running && task.running
    }
  }

  /// The parent's own sub-agent that asks, whose request shows on the parent's row.
  public var askingSubagent: SessionSummary? { subagents.first(where: \.waits) }

  /// What waits for the user here or below: what puts the row in Needs you.
  public var needsYou: Bool { ownWaits || askingSubagent != nil || children.contains(where: \.waits) }

  /// It runs, or something under it does: a sub-agent can run on after its session's turn ended.
  public var running: Bool {
    ownRuns || allSubagents.contains(where: \.working) || children.contains(where: \.running)
  }

  /// The requests waiting here and below, each session that asks counting one; a task counts
  /// each step that waits for the user, and one when it is stuck.
  public var requests: Int {
    var count = children.count { child in
      // A step's own request is counted with the task's steps below; its sub-agent's is not.
      if case .step = child.kind { return child.session?.waits == false && child.waits }
      return child.waits
    }
    count += subagents.count(where: \.waits)
    switch kind {
    case .session(let summary):
      if summary.origin != .botWork && summary.waits { count += 1 }
    case .task(let task):
      if task.status == .running && task.needsYou {
        if ownWaits {
          count += max(1, task.steps.count { $0.state == .needsYou })
        } else {
          count += children.count { child in
            if case .step(_, let session) = child.kind { return session?.waits == true }
            return false
          }
        }
      }
    }
    return count
  }

  /// The agents of what waits for the user here and below.
  public var requestAgents: [String] {
    var agents: [String] = []
    switch kind {
    case .session(let summary): if summary.origin != .botWork && summary.waits { agents.append(summary.agentId) }
    case .task(let task):
      if task.status == .running {
        agents += task.steps.filter { $0.state == .needsYou }.compactMap(\.agentId)
      }
    }
    agents += subagents.filter(\.waits).map(\.agentId)
    agents += children.compactMap { $0.asking?.agentId }
    return agents
  }

  /// The agents at work here and below; a task counts by the agent of its working step.
  public var runningAgents: [String] {
    var agents: [String] = []
    switch kind {
    case .session(let summary): if ownRuns { agents.append(summary.agentId) }
    case .task(let task):
      if task.status == .running {
        agents += task.steps.filter { $0.state == .running || $0.state == .needsYou }.compactMap(\.agentId)
      }
    }
    agents += subagents.filter(\.working).map(\.agentId)
    agents += children.filter(\.running).compactMap(\.agentId)
    return agents
  }

  /// The parent and what hangs under it failed, for the iPad sidebar's count.
  public var failed: Bool {
    switch kind {
    case .session(let summary): summary.attention == .error || summary.status == .failed
    case .task(let task): task.status == .running && task.error
    }
  }

  /// Folded by default, a session opens on its own while something under it runs or waits.
  public var opensByItself: Bool {
    if isTask { return false }
    return children.contains { $0.running || $0.waits }
  }

  /// The session that asks on the parent's row while it is folded: its own, else the first child's.
  public var askingChild: HomeChild? {
    children.first(where: \.waits)
  }

  /// The sessions its row and the rows under it show, which a change to builds it again.
  public var sessionIds: [String] {
    var ids = allSubagents.map(\.id)
    if let session { ids.append(session.id) }
    for child in children {
      if let id = child.session?.id ?? child.sessionId { ids.append(id) }
      ids += child.allSubagents.map(\.id)
    }
    return ids
  }

  /// Unread sessions directly on this node or nested under it (originating session, sub-sessions, steps).
  public var unreadSessions: [SessionSummary] {
    ([session].compactMap { $0 } + children.compactMap(\.session)).filter { $0.attention == .unread }
  }

  /// Done and not seen yet here or in any child session under it.
  public var hasUnread: Bool { !unreadSessions.isEmpty || task?.unread == true }

  /// Display title used for sorting and search.
  public func title(untitledSessionTitle: String = "New session") -> String {
    switch kind {
    case .session(let summary): summary.title ?? untitledSessionTitle
    case .task(let task): task.title
    }
  }

  /// Its title or branch, or one of the rows under it, holds `query`.
  public func matches(_ query: String, untitledSessionTitle: String = "New session") -> Bool {
    let sessions = [session].compactMap { $0 } + children.compactMap(\.session)
    let words =
      [title(untitledSessionTitle: untitledSessionTitle)]
      + sessions.flatMap { [$0.title ?? untitledSessionTitle, $0.branch ?? ""] }
      + [task?.branch ?? ""]
    return words.contains { $0.localizedStandardContains(query) }
  }
}

/// What Home's tree is made of besides the summaries and tasks themselves, kept between builds so
/// a summary that moves no session builds again only the parent it hangs under.
public struct HomeTreeIndex: Equatable, Sendable {
  /// The sub-sessions and the sub-agents right under each session, oldest first.
  public var kids: [String: [String]] = [:]
  public var agents: [String: [String]] = [:]
  /// The conversation each task was started from, which hangs first under it.
  public var origins: [String: String] = [:]
  /// The parent each session shows under, by the parent's id.
  public internal(set) var parents: [String: String] = [:]
  /// Each parent's place in the tree, by its id.
  public internal(set) var places: [String: Int] = [:]
  /// Normalized paths of all registered projects (including archived projects) when the tree was built.
  public var registeredProjectPaths: Set<String> = []
  /// Normalized paths known to hold at least one scratch session when the tree was built.
  public var scratchSessionPaths: Set<String> = []

  public init() {}

  /// Whether going from `old` to `new` moves a session in the tree, changes its project/scratch
  /// membership, or moves it into or out of the tree, so the tree is built again whole.
  public static func moves(_ old: SessionSummary?, _ new: SessionSummary?) -> Bool {
    guard let old, let new else { return true }
    return old.parentId != new.parentId || old.origin != new.origin || old.archivedAt != new.archivedAt
      || old.createdAt != new.createdAt || old.task != new.task || old.scratch != new.scratch
      || old.projectPath != new.projectPath
  }
}

/// Builds and incrementally updates Home's tree from host summaries, tasks, and registered projects.
public enum HomeTreeBuilder {
  /// Archived itself or below an archived parent, matching host archival propagation.
  public static func isArchived(_ id: String, summaries: [String: SessionSummary]) -> Bool {
    var seen: Set<String> = []
    var current = summaries[id]
    while let summary = current, seen.insert(summary.id).inserted {
      if summary.archivedAt != nil { return true }
      current = summary.parentId.flatMap { summaries[$0] }
    }
    return false
  }

  /// Normalized paths belonging to every registered project on the host (active and archived),
  /// including secondary folders of multi-folder projects.
  public static func registeredProjectPaths(for projects: [Project]) -> Set<String> {
    var paths: Set<String> = []
    for project in projects {
      let primary = SessionLocationInfo.normalizePath(project.path)
      if !primary.isEmpty { paths.insert(primary) }
      for folder in project.folders ?? [] {
        let normalized = SessionLocationInfo.normalizePath(folder)
        if !normalized.isEmpty { paths.insert(normalized) }
      }
    }
    return paths
  }

  /// Whether a raw filesystem path matches Kettu's scratch directory layout (`scratch-YYYY-MM-DD-xxxxxx`
  /// or a child folder inside `<Kettu userData>/scratch/...`). Used only as a fallback when no
  /// originating or sibling session summary is present and the path is not a registered project.
  public static func isScratchDirectoryPath(_ path: String) -> Bool {
    let normalized = SessionLocationInfo.normalizePath(path)
    guard !normalized.isEmpty else { return false }
    let segments = normalized.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
    guard !segments.isEmpty else { return false }

    if segments.contains(where: isGeneratedScratchFolderName) {
      return true
    }

    for index in segments.indices {
      guard segments[index].lowercased() == "scratch", index > 0, index + 1 < segments.count else { continue }
      let parent = segments[index - 1].lowercased()
      if parent == "kettu" || parent == ".kettu" || parent.hasPrefix("kettu-") || parent.hasPrefix("kettu ") {
        return true
      }
    }
    return false
  }

  /// Classifies whether a workflow task belongs under "No project" (scratch) rather than a
  /// registered project.
  public static func isScratchTask(
    _ task: TaskSummary,
    origin: SessionSummary?,
    summaries: [String: SessionSummary],
    registeredProjectPaths: Set<String>,
    scratchSessionPaths: Set<String>
  ) -> Bool {
    if let origin {
      return origin.scratch
    }
    if let fromId = task.from?.sessionId, let fromSession = summaries[fromId] {
      return fromSession.scratch
    }

    let normalizedPath = SessionLocationInfo.normalizePath(task.projectPath)
    if !normalizedPath.isEmpty && registeredProjectPaths.contains(normalizedPath) {
      return false
    }

    for step in task.steps {
      if let sid = step.sessionId, summaries[sid]?.scratch == true {
        return true
      }
    }
    if !normalizedPath.isEmpty && scratchSessionPaths.contains(normalizedPath) {
      return true
    }
    return isScratchDirectoryPath(normalizedPath)
  }

  /// Builds the tree whole, returning the top-level nodes and the index used by incremental rebuilds.
  public static func build(
    summaries: [String: SessionSummary],
    tasks: [String: TaskSummary],
    projects: [Project]
  ) -> (nodes: [HomeTreeNode], index: HomeTreeIndex) {
    var index = HomeTreeIndex()
    index.registeredProjectPaths = registeredProjectPaths(for: projects)

    var scratchPaths: Set<String> = []
    var kids: [String: [SessionSummary]] = [:]
    var agents: [String: [SessionSummary]] = [:]
    for summary in summaries.values {
      if summary.scratch {
        let normalized = SessionLocationInfo.normalizePath(summary.projectPath)
        if !normalized.isEmpty { scratchPaths.insert(normalized) }
      }
      guard summary.archivedAt == nil, let parent = summary.parentId else { continue }
      switch summary.origin {
      case .user: kids[parent, default: []].append(summary)
      case .subagent: agents[parent, default: []].append(summary)
      default: break
      }
    }
    index.scratchSessionPaths = scratchPaths

    let oldestFirst = { (a: SessionSummary, b: SessionSummary) in (a.createdAt, a.id) < (b.createdAt, b.id) }
    index.kids = kids.mapValues { $0.sorted(by: oldestFirst).map(\.id) }
    index.agents = agents.mapValues { $0.sorted(by: oldestFirst).map(\.id) }

    let liveTasks = tasks.values.filter { $0.archivedAt == nil }
    let stepSessions = Set(tasks.values.flatMap { $0.steps.compactMap(\.sessionId) })

    // A task started from a top-level conversation takes its row, the conversation hanging first
    // under it; one conversation goes under one task, the latest.
    var startedFrom: [String: String] = [:]
    let newestTaskFirst = liveTasks.sorted {
      $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.id < $1.id
    }
    for task in newestTaskFirst {
      guard let id = task.from?.sessionId, startedFrom[id] == nil, let summary = summaries[id],
        summary.origin == .user, summary.parentId == nil, !isArchived(id, summaries: summaries)
      else { continue }
      startedFrom[id] = task.id
    }
    index.origins = Dictionary(startedFrom.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

    var nodes: [HomeTreeNode] = []
    for summary in summaries.values where summary.origin == .user && !isArchived(summary.id, summaries: summaries) {
      if let parent = summary.parentId, summaries[parent] != nil || stepSessions.contains(parent) { continue }
      if startedFrom[summary.id] != nil { continue }
      nodes.append(sessionNode(summary, summaries: summaries, index: index))
    }
    for task in liveTasks {
      nodes.append(taskNode(task, summaries: summaries, index: index))
    }
    for (place, node) in nodes.enumerated() {
      index.places[node.id] = place
      for id in node.sessionIds { index.parents[id] = node.id }
    }
    return (nodes, index)
  }

  /// Rebuilds a single parent node against updated summaries/tasks using the existing index;
  /// returns nil once the parent is gone.
  public static func rebuild(
    _ node: HomeTreeNode,
    summaries: [String: SessionSummary],
    tasks: [String: TaskSummary],
    index: HomeTreeIndex
  ) -> HomeTreeNode? {
    switch node.kind {
    case .session(let summary):
      summaries[summary.id].map { sessionNode($0, summaries: summaries, index: index) }
    case .task(let task):
      tasks[task.id].map { taskNode($0, summaries: summaries, index: index) }
    }
  }

  public static func sessionNode(
    _ summary: SessionSummary,
    summaries: [String: SessionSummary],
    index: HomeTreeIndex
  ) -> HomeTreeNode {
    var seen: Set<String> = [summary.id]
    let children = homeRows(under: summary.id, level: 1, summaries: summaries, seen: &seen, index: index)
    return HomeTreeNode(
      kind: .session(summary),
      children: children,
      subagents: subagents(summary.id, summaries: summaries, index: index),
      allSubagents: SessionSubagents.walk(under: summary.id) { subagents($0, summaries: summaries, index: index) }
    )
  }

  public static func taskNode(
    _ task: TaskSummary,
    summaries: [String: SessionSummary],
    index: HomeTreeIndex
  ) -> HomeTreeNode {
    var seen: Set<String> = []
    var children: [HomeChild] = []
    var originSummary: SessionSummary?
    if let id = index.origins[task.id], let origin = summaries[id] {
      originSummary = origin
      seen.insert(id)
      children.append(
        HomeChild(
          kind: .session(origin),
          level: 1,
          subagents: subagents(id, summaries: summaries, index: index),
          allSubagents: allSubagents(id, summaries: summaries, index: index),
          startedHere: true
        )
      )
      children += homeRows(under: id, level: 2, summaries: summaries, seen: &seen, index: index)
    }
    children += task.startedSteps.flatMap { step -> [HomeChild] in
      let session = step.sessionId.flatMap { summaries[$0] }
      let stepSubagents = step.sessionId.map { subagents($0, summaries: summaries, index: index) } ?? []
      let stepAllSubagents = step.sessionId.map { allSubagents($0, summaries: summaries, index: index) } ?? []
      let row = HomeChild(
        kind: .step(step, session: session),
        level: 1,
        subagents: stepSubagents,
        allSubagents: stepAllSubagents
      )
      guard let sessionId = step.sessionId, seen.insert(sessionId).inserted else { return [row] }
      return [row] + homeRows(under: sessionId, level: 2, summaries: summaries, seen: &seen, index: index)
    }
    let scratch = isScratchTask(
      task,
      origin: originSummary,
      summaries: summaries,
      registeredProjectPaths: index.registeredProjectPaths,
      scratchSessionPaths: index.scratchSessionPaths
    )
    return HomeTreeNode(kind: .task(task), children: children, taskScratch: scratch)
  }

  private static func homeRows(
    under id: String,
    level: Int,
    summaries: [String: SessionSummary],
    seen: inout Set<String>,
    index: HomeTreeIndex
  ) -> [HomeChild] {
    var out: [HomeChild] = []
    for kidId in index.kids[id] ?? [] {
      guard let kid = summaries[kidId], seen.insert(kidId).inserted else { continue }
      out.append(
        HomeChild(
          kind: .session(kid),
          level: level,
          subagents: subagents(kidId, summaries: summaries, index: index),
          allSubagents: allSubagents(kidId, summaries: summaries, index: index)
        )
      )
      out += homeRows(under: kidId, level: 2, summaries: summaries, seen: &seen, index: index)
    }
    for agentId in index.agents[id] ?? [] {
      guard seen.insert(agentId).inserted else { continue }
      out += homeRows(under: agentId, level: level, summaries: summaries, seen: &seen, index: index)
    }
    return out
  }

  private static func subagents(
    _ id: String,
    summaries: [String: SessionSummary],
    index: HomeTreeIndex
  ) -> [SessionSummary] {
    (index.agents[id] ?? []).compactMap { summaries[$0] }
  }

  private static func allSubagents(
    _ id: String,
    summaries: [String: SessionSummary],
    index: HomeTreeIndex
  ) -> [SessionSummary] {
    SessionSubagents.walk(under: id) { subagents($0, summaries: summaries, index: index) }
  }

  /// Matches `scratch-YYYY-MM-DD-xxxxxx` (case-insensitive hex suffix).
  private static func isGeneratedScratchFolderName(_ segment: String) -> Bool {
    let bytes = Array(segment.utf8)
    guard bytes.count == 25 else { return false }
    let prefix = Array("scratch-".utf8)
    for index in 0..<8 {
      let lower = (bytes[index] >= 65 && bytes[index] <= 90) ? bytes[index] + 32 : bytes[index]
      if lower != prefix[index] { return false }
    }
    let dash = UInt8(ascii: "-")
    guard bytes[12] == dash && bytes[15] == dash && bytes[18] == dash else { return false }
    let isDigit: (UInt8) -> Bool = { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }
    let isHex: (UInt8) -> Bool = {
      isDigit($0)
        || ($0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "f"))
        || ($0 >= UInt8(ascii: "A") && $0 <= UInt8(ascii: "F"))
    }
    for index in [8, 9, 10, 11, 13, 14, 16, 17] where !isDigit(bytes[index]) { return false }
    for index in 19..<25 where !isHex(bytes[index]) { return false }
    return true
  }
}

/// Host-independent project row grouping produced by `HomeProjectGrouping.rows`.
public struct HomeProjectBucket: Equatable, Sendable {
  /// Nil for "No project".
  public let project: Project?
  public let nodes: [HomeTreeNode]

  public init(project: Project?, nodes: [HomeTreeNode]) {
    self.project = project
    self.nodes = nodes
  }

  public var unreadSessions: [SessionSummary] {
    nodes.flatMap(\.unreadSessions)
  }

  public var unreadTasks: [TaskSummary] {
    nodes.compactMap(\.task).filter(\.unread)
  }

  public var hasUnread: Bool {
    !unreadSessions.isEmpty || !unreadTasks.isEmpty
  }
}

/// Groups one host's home tree into "No project" (when scratch nodes exist) followed by active
/// pinned and unpinned registered projects.
public enum HomeProjectGrouping {
  public static func rows(
    homeTree: [HomeTreeNode],
    botWorkNodes: [HomeTreeNode] = [],
    projects: [Project],
    noProject: NoProject?
  ) -> [HomeProjectBucket] {
    let active = projects.filter { $0.archivedAt == nil }
    var ownerByNormalizedPath: [String: String] = [:]
    for project in active {
      let normalized = SessionLocationInfo.normalizePath(project.path)
      if !normalized.isEmpty { ownerByNormalizedPath[normalized] = project.path }
    }
    for project in active {
      for folder in project.folders ?? [] {
        let normalized = SessionLocationInfo.normalizePath(folder)
        if !normalized.isEmpty, ownerByNormalizedPath[normalized] == nil {
          ownerByNormalizedPath[normalized] = project.path
        }
      }
    }

    var byPath: [String: [HomeTreeNode]] = [:]
    var scratch: [HomeTreeNode] = []
    for node in homeTree {
      if node.scratch {
        scratch.append(node)
      } else {
        let normalized = SessionLocationInfo.normalizePath(node.projectPath)
        let key = ownerByNormalizedPath[normalized] ?? node.projectPath
        byPath[key, default: []].append(node)
      }
    }
    for node in botWorkNodes {
      let normalized = SessionLocationInfo.normalizePath(node.projectPath)
      let key = ownerByNormalizedPath[normalized] ?? node.projectPath
      byPath[key, default: []].append(node)
    }

    var out: [HomeProjectBucket] = []
    if !scratch.isEmpty || noProject?.pinnedAt != nil {
      out.append(HomeProjectBucket(project: nil, nodes: scratch.sorted(by: latestFirst)))
    }

    let pinnedRaw = active.filter { $0.pinnedAt != nil }
    let unpinned = active.filter { $0.pinnedAt == nil }
    let pinnedOrder = noProject?.pinnedProjectOrder ?? []
    let pinnedRank = Dictionary(pinnedOrder.enumerated().map { ($1, $0) }) { first, _ in first }
    let pinned = pinnedRaw.sorted { a, b in
      switch (pinnedRank[a.path], pinnedRank[b.path]) {
      case (let x?, let y?): return x != y ? x < y : a.path < b.path
      case (_?, nil): return true
      case (nil, _?): return false
      case (nil, nil):
        let ax = a.pinnedAt ?? 0
        let bx = b.pinnedAt ?? 0
        return ax != bx ? ax < bx : a.path < b.path
      }
    }
    for project in pinned + unpinned {
      let nodes = (byPath[project.path] ?? []).sorted(by: latestFirst)
      out.append(HomeProjectBucket(project: project, nodes: nodes))
    }
    return out
  }

  private static func latestFirst(_ a: HomeTreeNode, _ b: HomeTreeNode) -> Bool {
    a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : a.id < b.id
  }
}

/// A group of a project's page: its pinned rows, a day or month of the rest, or all of the rest
/// when they are ordered by name or by hand.
public struct HomeProjectSessionGroup: Identifiable, Equatable, Sendable {
  public enum Kind: Hashable, Sendable {
    case pinned, today, yesterday, thisWeek
    /// The first moment of the month.
    case month(Date)
    case all
  }

  public let kind: Kind
  public var rows: [HomeTreeRow]

  public var id: Kind { kind }
  /// The sessions and tasks of its rows, folded or not.
  public var nodes: [HomeTreeNode] { rows.flatMap(\.nodes) }

  public init(kind: Kind, rows: [HomeTreeRow]) {
    self.kind = kind
    self.rows = rows
  }
}

/// Pure ordering and grouping of a project's (or No project's) sessions and tasks, shared between
/// the iOS app and unit tests.
public enum HomeProjectSessionOrder {
  /// Where rows a hand-made order does not name go: a project's new rows lead it, the Pinned
  /// group's newly pinned ones follow it.
  public enum Unlisted: Sendable { case top, bottom }

  /// The pinned rows first, in the Pinned group's order, then the rest by `sort`: by day while
  /// they follow activity or creation, the dates the sort reads, else as one group. With
  /// `foldingIn`, the project's path, the rest has one row for each Bot with several work sessions.
  public static func groups(
    _ nodes: [HomeTreeNode],
    foldingIn projectPath: String? = nil,
    sort: SessionSort,
    order: [String]?,
    pinnedSort: SessionSort,
    pinnedOrder: [String]?,
    untitledSessionTitle: String = "New session",
    now: Date = .now,
    calendar: Calendar = .current
  ) -> [HomeProjectSessionGroup] {
    let pinned = HomeTreeRow.rows(nodes.filter { $0.pinnedAt != nil }, foldingIn: nil)
    let rest = HomeTreeRow.rows(nodes.filter { $0.pinnedAt == nil }, foldingIn: projectPath)
    var groups: [HomeProjectSessionGroup] = []
    if !pinned.isEmpty {
      groups.append(
        HomeProjectSessionGroup(
          kind: .pinned,
          rows: sorted(
            pinned,
            by: pinnedSort,
            order: pinnedOrder,
            unlisted: .bottom,
            untitledSessionTitle: untitledSessionTitle
          )
        )
      )
    }
    let ordered = sorted(
      rest,
      by: sort,
      order: order,
      unlisted: .top,
      untitledSessionTitle: untitledSessionTitle
    )
    switch sort {
    case .activity, .created:
      for row in ordered {
        let at = sort == .created ? row.createdAt : row.updatedAt
        let kind = day(at, now: now, calendar: calendar)
        if groups.last?.kind == kind {
          groups[groups.count - 1].rows.append(row)
        } else {
          groups.append(HomeProjectSessionGroup(kind: kind, rows: [row]))
        }
      }
    default:
      if !ordered.isEmpty { groups.append(HomeProjectSessionGroup(kind: .all, rows: ordered)) }
    }
    return groups
  }

  /// Today, Yesterday, earlier this week, else the month, for a time in milliseconds.
  public static func day(_ ms: Double, now: Date, calendar: Calendar) -> HomeProjectSessionGroup.Kind {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if calendar.isDate(date, inSameDayAs: now) || date > now { return .today }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday)
    {
      return .yesterday
    }
    if let week = calendar.dateInterval(of: .weekOfYear, for: now), date >= week.start { return .thisWeek }
    let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    return .month(month)
  }

  private static func sorted(
    _ rows: [HomeTreeRow],
    by sort: SessionSort,
    order: [String]?,
    unlisted: Unlisted,
    untitledSessionTitle: String
  ) -> [HomeTreeRow] {
    switch sort {
    case .activity: return rows.sorted(by: latest)
    case .created: return rows.sorted(by: newest)
    case .pin: return rows.sorted(by: pinOrder)
    case .name:
      return rows.sorted { a, b in
        let compared = a.title(untitledSessionTitle: untitledSessionTitle).compare(
          b.title(untitledSessionTitle: untitledSessionTitle),
          options: [.caseInsensitive, .diacriticInsensitive, .numeric],
          locale: .current
        )
        if compared != .orderedSame { return compared == .orderedAscending }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        return a.id < b.id
      }
    case .custom:
      var rank: [String: Int] = [:]
      for (index, id) in (order ?? []).enumerated() where rank[id] == nil { rank[id] = index }
      let rankOf: (HomeTreeRow) -> Int? = { row in
        rank[row.id] ?? row.nodes.first?.startedHereSession.flatMap { rank[$0.id] }
      }
      return rows.sorted { a, b in
        switch (rankOf(a), rankOf(b)) {
        case (let x?, let y?): return x != y ? x < y : a.id < b.id
        case (_?, nil): return unlisted == .bottom
        case (nil, _?): return unlisted == .top
        case (nil, nil): return unlisted == .top ? newest(a, b) : pinOrder(a, b)
        }
      }
    }
  }

  private static func latest(_ a: HomeTreeRow, _ b: HomeTreeRow) -> Bool {
    if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
    if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
    return a.id < b.id
  }

  private static func newest(_ a: HomeTreeRow, _ b: HomeTreeRow) -> Bool {
    if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
    if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
    return a.id < b.id
  }

  private static func pinOrder(_ a: HomeTreeRow, _ b: HomeTreeRow) -> Bool {
    let x = a.pinnedAt ?? 0
    let y = b.pinnedAt ?? 0
    return x != y ? x < y : a.id < b.id
  }
}
