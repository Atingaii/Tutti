import Foundation
import KettuKit

/// A group of a project's page: its pinned rows, a day or month of the rest, or all of the rest
/// when they are ordered by name or by hand.
struct ProjectSessionGroup: Identifiable {
  typealias Kind = HomeProjectSessionGroup.Kind

  let kind: Kind
  let rows: [HomeRow]

  var id: Kind { kind }
}

/// A row of a project's list: a session or a task, or the work sessions one Bot has there folded
/// into a row of the Bot.
struct HomeRow: Identifiable, Equatable {
  /// The computer's id and the row's, which is also where a fold keeps whether it is open.
  let id: String
  /// The Bot whose work sessions these are; nil for a session or a task on its own.
  let botId: String?
  /// One session or task, or the Bot's sessions, the latest first.
  let nodes: [HomeNode]
}

/// A project's sessions and tasks in the order its computer keeps for it, as the desktop sidebar
/// lists them.
enum ProjectSessionOrder {
  /// The pinned rows first, in the Pinned group's order, then the rest by `sort`: by day while
  /// they follow activity or creation, the dates the sort reads, else as one group. With
  /// `foldingIn`, the project's path, the rest has one row for each Bot with several work sessions.
  static func groups(
    _ nodes: [HomeNode], foldingIn projectPath: String? = nil, sort: SessionSort, order: [String]?,
    pinnedSort: SessionSort, pinnedOrder: [String]?, now: Date = .now, calendar: Calendar = .current
  ) -> [ProjectSessionGroup] {
    guard let host = nodes.first?.host else { return [] }
    let byId = Dictionary(nodes.map { ($0.core.id, $0) }, uniquingKeysWith: { first, _ in first })
    let untitled = String(localized: "New session")
    return HomeProjectSessionOrder.groups(
      nodes.map(\.core),
      foldingIn: projectPath,
      sort: sort,
      order: order,
      pinnedSort: pinnedSort,
      pinnedOrder: pinnedOrder,
      untitledSessionTitle: untitled,
      now: now,
      calendar: calendar
    )
    .map { group in
      ProjectSessionGroup(
        kind: group.kind,
        rows: group.rows.map { row in
          HomeRow(id: "\(host.id)/\(row.id)", botId: row.botId, nodes: row.nodes.compactMap { byId[$0.id] })
        }
      )
    }
  }
}

extension HomeNode {
  var createdAt: Double { core.createdAt }

  /// Its title or branch, or one of the rows under it, holds `query`.
  func matches(_ query: String) -> Bool {
    core.matches(query, untitledSessionTitle: String(localized: "New session"))
  }
}
