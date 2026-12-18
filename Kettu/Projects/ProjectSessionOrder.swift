import Foundation
import KettuKit

/// A group of a project's page: its pinned rows, a day or month of the rest, or all of the rest
/// when they are ordered by name or by hand.
struct ProjectSessionGroup: Identifiable {
  typealias Kind = HomeProjectSessionGroup.Kind

  let kind: Kind
  var nodes: [HomeNode]

  var id: Kind { kind }
}

/// A project's sessions and tasks in the order its computer keeps for it, as the desktop sidebar
/// lists them.
enum ProjectSessionOrder {
  typealias Unlisted = HomeProjectSessionOrder.Unlisted

  /// The pinned rows first, in the Pinned group's order, then the rest by `sort`: by day while
  /// they follow activity or creation, the dates the sort reads, else as one group.
  static func groups(
    _ nodes: [HomeNode], sort: SessionSort, order: [String]?, pinnedSort: SessionSort, pinnedOrder: [String]?,
    now: Date = .now, calendar: Calendar = .current
  ) -> [ProjectSessionGroup] {
    guard !nodes.isEmpty else { return [] }
    let byId = Dictionary(nodes.map { ($0.core.id, $0) }, uniquingKeysWith: { first, _ in first })
    let untitled = String(localized: "New session")
    return HomeProjectSessionOrder.groups(
      nodes.map(\.core),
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
        nodes: group.nodes.compactMap { byId[$0.id] }
      )
    }
  }

  /// Today, Yesterday, earlier this week, else the month, for a time in milliseconds.
  static func day(_ ms: Double, now: Date, calendar: Calendar) -> ProjectSessionGroup.Kind {
    HomeProjectSessionOrder.day(ms, now: now, calendar: calendar)
  }

  static func sorted(_ nodes: [HomeNode], by sort: SessionSort, order: [String]?, unlisted: Unlisted) -> [HomeNode] {
    guard !nodes.isEmpty else { return [] }
    let byId = Dictionary(nodes.map { ($0.core.id, $0) }, uniquingKeysWith: { first, _ in first })
    let untitled = String(localized: "New session")
    return HomeProjectSessionOrder.sorted(
      nodes.map(\.core),
      by: sort,
      order: order,
      unlisted: unlisted,
      untitledSessionTitle: untitled
    )
    .compactMap { byId[$0.id] }
  }
}

extension HomeNode {
  var createdAt: Double { core.createdAt }

  /// Its title or branch, or one of the rows under it, holds `query`.
  func matches(_ query: String) -> Bool {
    core.matches(query, untitledSessionTitle: String(localized: "New session"))
  }
}
