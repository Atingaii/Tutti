import Foundation

/// Pure lookup helpers for resolving a session's unarchived sub-agents and child sub-sessions
/// from a host's session summary map, shared across Home, project views, and wide split sidebars.
public enum SessionSubagents {
  /// One descendant row rendered under a parent session in wide-layout sidebars and project lists.
  public struct ExpandableChild: Identifiable, Hashable, Sendable {
    public var summary: SessionSummary
    /// Visual indentation depth: `1` for direct children/sub-agents, `2` for deeper descendants.
    public var depth: Int

    public init(summary: SessionSummary, depth: Int) {
      self.summary = summary
      self.depth = max(1, min(2, depth))
    }

    public var id: String { summary.id }
    public var isSubagent: Bool { summary.origin == .subagent }
  }

  /// Pre-indexed parent-to-child adjacency table built in O(N) so wide sidebars avoid repeated
  /// full-dictionary scans for every parent row.
  public struct TreeIndex: Sendable {
    private let summaries: [String: SessionSummary]
    private let userKidsByParent: [String: [SessionSummary]]
    private let subagentsByParent: [String: [SessionSummary]]
    private let allKidsByParent: [String: [SessionSummary]]

    public init(summaries: [String: SessionSummary]) {
      self.summaries = summaries
      var userKids: [String: [SessionSummary]] = [:]
      var subagents: [String: [SessionSummary]] = [:]
      var allKids: [String: [SessionSummary]] = [:]

      for summary in summaries.values where summary.archivedAt == nil {
        guard let parentId = summary.parentId, summary.id != parentId else { continue }
        switch summary.origin {
        case .user:
          userKids[parentId, default: []].append(summary)
          allKids[parentId, default: []].append(summary)
        case .subagent:
          subagents[parentId, default: []].append(summary)
          allKids[parentId, default: []].append(summary)
        default:
          break
        }
      }

      for key in userKids.keys { userKids[key]?.sort(by: SessionSubagents.oldestFirst) }
      for key in subagents.keys { subagents[key]?.sort(by: SessionSubagents.oldestFirst) }
      for key in allKids.keys { allKids[key]?.sort(by: SessionSubagents.oldestFirst) }

      self.userKidsByParent = userKids
      self.subagentsByParent = subagents
      self.allKidsByParent = allKids
    }

    /// Direct unarchived sub-agents (`origin == .subagent`) of `sessionId`, ordered oldest first.
    public func directSubagents(of sessionId: String) -> [SessionSummary] {
      subagentsByParent[sessionId] ?? []
    }

    /// The unarchived sub-agents `sessionId` started and the ones those started in turn, each
    /// followed by its own, siblings oldest first.
    public func allSubagents(of sessionId: String) -> [SessionSummary] {
      SessionSubagents.walk(under: sessionId) { subagentsByParent[$0] ?? [] }
    }

    /// Unarchived user-originated child sub-sessions (`origin == .user`) hanging under `sessionId`
    /// at any depth (including ones spawned by intermediate sub-agents), in depth-first order.
    public func childSessions(of sessionId: String) -> [SessionSummary] {
      var seen: Set<String> = [sessionId]
      var out: [SessionSummary] = []

      func walk(under id: String) {
        for kid in userKidsByParent[id] ?? [] where seen.insert(kid.id).inserted {
          out.append(kid)
          walk(under: kid.id)
        }
        for agent in subagentsByParent[id] ?? [] where seen.insert(agent.id).inserted {
          walk(under: agent.id)
        }
      }

      walk(under: sessionId)
      return out
    }

    /// All unarchived child sub-sessions (`origin == .user`) and sub-agents (`origin == .subagent`)
    /// hanging under `sessionId` in depth-first tree order with siblings ordered oldest first.
    /// Depth is capped at `2` to keep narrow sidebar columns readable.
    public func expandableChildren(of sessionId: String) -> [ExpandableChild] {
      var seen: Set<String> = [sessionId]
      var out: [ExpandableChild] = []

      func walk(under id: String, depth: Int) {
        for child in allKidsByParent[id] ?? [] where seen.insert(child.id).inserted {
          out.append(ExpandableChild(summary: child, depth: depth))
          walk(under: child.id, depth: min(depth + 1, 2))
        }
      }

      walk(under: sessionId, depth: 1)
      return out
    }

    /// Whether any descendant sub-agent or child sub-session under `sessionId` is waiting on user
    /// input or ended with an error attention flag.
    public func hasWaitingDescendant(of sessionId: String) -> Bool {
      expandableChildren(of: sessionId).contains { SessionSubagents.isWaiting($0.summary) }
    }

    /// Whether any descendant sub-agent or child sub-session under `sessionId` is running or starting.
    public func hasRunningDescendant(of sessionId: String) -> Bool {
      expandableChildren(of: sessionId).contains { SessionSubagents.isWorking($0.summary) }
    }

    /// Whether a parent row should unfold by default when the user has no explicit fold preference.
    public func shouldDefaultOpen(parentId: String) -> Bool {
      expandableChildren(of: parentId).contains {
        SessionSubagents.isWorking($0.summary) || SessionSubagents.isWaiting($0.summary)
      }
    }

    /// Walks up `parentId` links to find the top-level unarchived ancestor of `sessionId`,
    /// returning nil when `sessionId` is already a root session or unknown.
    public func rootParentId(of sessionId: String) -> String? {
      guard let start = summaries[sessionId], start.archivedAt == nil else { return nil }
      var current = start
      var visited: Set<String> = [sessionId]
      while let parentId = current.parentId,
        visited.insert(parentId).inserted,
        let parent = summaries[parentId],
        parent.archivedAt == nil
      {
        current = parent
      }
      return current.id == sessionId ? nil : current.id
    }
  }

  /// Direct unarchived sub-agents (`origin == .subagent`) of `sessionId`, ordered oldest first
  /// by `(createdAt, id)` to match `HomeTree`.
  public static func directSubagents(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> [SessionSummary] {
    summaries.values
      .filter { $0.parentId == sessionId && $0.origin == .subagent && $0.archivedAt == nil && $0.id != sessionId }
      .sorted(by: oldestFirst)
  }

  /// The unarchived sub-agents `sessionId` started and the ones those started in turn, each
  /// followed by its own, siblings oldest first.
  public static func allSubagents(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> [SessionSummary] {
    var agents: [String: [SessionSummary]] = [:]
    for summary in summaries.values where summary.origin == .subagent && summary.archivedAt == nil {
      if let parentId = summary.parentId { agents[parentId, default: []].append(summary) }
    }
    return walk(under: sessionId) { (agents[$0] ?? []).sorted(by: oldestFirst) }
  }

  /// How many of a session's sub-agents run now, the one number shown for them everywhere. The
  /// host's own count can be ahead of the list, which then follows it.
  public static func runningCount(_ subagents: [SessionSummary], of session: SessionSummary?) -> Int {
    max(subagents.count(where: isRunningNow), session?.stillRunning?.subagents ?? 0)
  }

  /// It works, starts, or waits for an answer.
  public static func isRunningNow(_ summary: SessionSummary) -> Bool { isWorking(summary) }

  /// Everything `kids` hangs under `id`, depth first, each session once.
  static func walk(under id: String, _ kids: (String) -> [SessionSummary]) -> [SessionSummary] {
    var seen: Set<String> = [id]
    var out: [SessionSummary] = []
    func visit(_ id: String) {
      for kid in kids(id) where seen.insert(kid.id).inserted {
        out.append(kid)
        visit(kid.id)
      }
    }
    visit(id)
    return out
  }

  /// Unarchived user-originated child sub-sessions (`origin == .user`) hanging under `sessionId`
  /// at any depth (including ones spawned by intermediate sub-agents), in depth-first tree order
  /// with siblings ordered oldest first by `(createdAt, id)`.
  public static func childSessions(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> [SessionSummary] {
    TreeIndex(summaries: summaries).childSessions(of: sessionId)
  }

  /// All unarchived child sub-sessions and sub-agents hanging under `sessionId` in depth-first
  /// order, ready for inline expansion in wide-layout sidebars and project views.
  public static func expandableChildren(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> [ExpandableChild] {
    TreeIndex(summaries: summaries).expandableChildren(of: sessionId)
  }

  /// Whether any direct sub-agent, child sub-session, or nested descendant under `sessionId`
  /// is currently waiting on user input or ended with an error attention flag.
  public static func hasWaitingDescendant(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> Bool {
    TreeIndex(summaries: summaries).hasWaitingDescendant(of: sessionId)
  }

  /// Whether any direct sub-agent, child sub-session, or nested descendant under `sessionId`
  /// is currently running or starting.
  public static func hasRunningDescendant(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> Bool {
    TreeIndex(summaries: summaries).hasRunningDescendant(of: sessionId)
  }

  /// Walks up `parentId` links to find the top-level unarchived ancestor of `sessionId`, or nil
  /// if `sessionId` is already top-level or missing.
  public static func rootParentId(
    of sessionId: String,
    in summaries: [String: SessionSummary]
  ) -> String? {
    TreeIndex(summaries: summaries).rootParentId(of: sessionId)
  }

  /// Resolves the best display title for a session or sub-agent row: prefers a non-empty `title`,
  /// falls back to `description` for sub-agents, then the appropriate localized fallback.
  public static func displayTitle(
    for summary: SessionSummary,
    subagentFallback: String = "Sub-agent",
    sessionFallback: String = "New session"
  ) -> String {
    if let title = summary.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
      return title
    }
    if summary.origin == .subagent,
      let description = summary.description?.trimmingCharacters(in: .whitespacesAndNewlines),
      !description.isEmpty
    {
      return description
    }
    return summary.origin == .subagent ? subagentFallback : sessionFallback
  }

  fileprivate static func isWaiting(_ summary: SessionSummary) -> Bool {
    summary.permissionCount > 0 || summary.attention == .permission || summary.attention == .error
  }

  fileprivate static func isWorking(_ summary: SessionSummary) -> Bool {
    summary.status.isRunning || summary.status == .starting
  }

  fileprivate static func oldestFirst(_ lhs: SessionSummary, _ rhs: SessionSummary) -> Bool {
    (lhs.createdAt, lhs.id) < (rhs.createdAt, rhs.id)
  }
}
