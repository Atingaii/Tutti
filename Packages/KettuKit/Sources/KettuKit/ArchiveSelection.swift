/// Several sessions of one computer picked to be archived together.
public struct ArchiveSelection {
  /// The picked sessions and the sub-sessions under them that run, each once.
  public let running: [SessionSummary]
  /// Whether sessions that were not picked hang under the picked ones, so archiving only the
  /// picked ones leaves something behind.
  public let hasUnpickedSubSessions: Bool
  private let picked: [(id: String, depth: Int, underPicked: Bool)]

  public init(_ ids: [String], summaries: [String: SessionSummary]) {
    let children = Dictionary(grouping: summaries.values.filter { $0.parentId != nil }) { $0.parentId! }
    let chosen = Set(ids)
    var picked: [(id: String, depth: Int, underPicked: Bool)] = []
    var covered: [SessionSummary] = []
    var seen: Set<String> = []
    var hasUnpicked = false

    for id in ids {
      var depth = 0
      var underPicked = false
      var walked: Set<String> = [id]
      var parent = summaries[id]?.parentId
      while let next = parent, walked.insert(next).inserted {
        depth += 1
        underPicked = underPicked || chosen.contains(next)
        parent = summaries[next]?.parentId
      }
      picked.append((id, depth, underPicked))

      var queue = [id]
      while !queue.isEmpty {
        let next = queue.removeFirst()
        guard seen.insert(next).inserted else { continue }
        if let summary = summaries[next] {
          // A subagent's work is its session's own; what the user started counts by itself.
          if next == id || (summary.origin == .user && summary.archivedAt == nil) {
            covered.append(summary)
            if !chosen.contains(next) { hasUnpicked = true }
          }
        }
        let kids = (children[next] ?? []).filter { $0.archivedAt == nil }
        queue += kids.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }.map(\.id)
      }
    }
    self.picked = picked
    running = covered.filter(\.working)
    hasUnpickedSubSessions = hasUnpicked
  }

  /// The sessions to ask the computer to archive. With their sub-sessions, one under another
  /// picked one goes with it. Without, each is asked for, the deepest first.
  public func targets(subSessions: Bool) -> [String] {
    if subSessions { return picked.filter { !$0.underPicked }.map(\.id) }
    return picked.enumerated()
      .sorted { ($1.element.depth, $0.offset) < ($0.element.depth, $1.offset) }
      .map(\.element.id)
  }
}
