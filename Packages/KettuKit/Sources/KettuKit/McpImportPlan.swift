import Foundation

/// One server's line in the import or add sheet: whether it goes, under which name, to whom, and
/// whose values it takes. Its rules are the desktop's, so the host gets the same choices.
public struct McpImportPick: Hashable, Sendable, Identifiable {
  public var rowId: String
  public var sourceId: String?
  public var name: String
  public var agents: MarketAgents
  public var checked: Bool
  /// A second copy of a server whose files differ, under a name of its own.
  public var copy: Bool
  public var another: Bool

  public var id: String { copy ? "\(rowId)#copy" : rowId }

  /// A row's first pick: checked unless its files' keys differ or its name is taken, which need
  /// the user's choice first, or it is a copy.
  public init(row: McpDiscoveryRow, checked: Bool, copy: Bool = false) {
    rowId = row.id
    sourceId = nil
    name = copy || row.nameConflict ? "" : row.name
    agents = .all
    self.checked = checked && row.differentKeys.isEmpty && !row.nameConflict && !copy
    self.copy = copy
    another = copy || !row.existing.isEmpty
  }
}

public enum McpImportPlan {
  /// The name rule of the library: what agents call a server.
  public static func validName(_ name: String) -> Bool {
    name.wholeMatch(of: /[a-z0-9][a-z0-9_-]{0,47}/) != nil && name != "kettu"
  }

  /// The picks the sheet opens with: every row to add, or the found rows not in Kettu yet, plus
  /// `given` when the sheet opened for one row, which alone starts checked.
  public static func picks(rows: [McpDiscoveryRow], add: Bool, given: String? = nil) -> [McpImportPick] {
    rows.filter { add || $0.existing.isEmpty || $0.id == given }
      .map { McpImportPick(row: $0, checked: given == nil || $0.id == given, copy: !$0.existing.isEmpty) }
  }

  /// Picking whose values to take: the name follows the file's own entry name, and the pick waits
  /// to be checked again, unless the user named it already.
  public static func choose(_ sourceId: String, in row: McpDiscoveryRow, pick: McpImportPick) -> McpImportPick {
    var next = pick
    let chosen = row.sources.first { $0.id == pick.sourceId }
    next.sourceId = sourceId
    if !pick.copy, !row.nameConflict, chosen == nil || pick.name == chosen?.name,
      let source = row.sources.first(where: { $0.id == sourceId })
    {
      next.name = source.name
      next.checked = false
    }
    return next
  }

  /// A file of a row a pick may not take: one already in Kettu, or the one another copy took.
  public static func blocked(_ source: McpDiscoverySource, for pick: McpImportPick, among picks: [McpImportPick])
    -> Bool
  {
    source.imported == true
      || picks.contains { $0.rowId == pick.rowId && $0.id != pick.id && $0.sourceId == source.id }
  }

  /// What goes to the host, or nil while one isn't ready: nothing picked, a name that breaks the
  /// rule, is taken in the library or twice among the picks.
  public static func choices(_ picks: [McpImportPick], add: Bool, keptNames: [String]) -> [McpImportChoice]? {
    let selected = picks.filter { add || $0.checked }
    guard !selected.isEmpty else { return nil }
    var names = Set(keptNames)
    for pick in selected {
      guard validName(pick.name), !names.contains(pick.name) else { return nil }
      names.insert(pick.name)
    }
    return selected.map {
      McpImportChoice(id: $0.rowId, sourceId: $0.sourceId, name: $0.name, agents: $0.agents, another: $0.another)
    }
  }
}
