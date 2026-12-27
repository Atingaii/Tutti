import Foundation

/// A row of a project's list: a session or a task, or the work sessions one Bot has there folded
/// into a row of the Bot.
public struct HomeTreeRow: Identifiable, Equatable, Sendable {
  /// The fewest work sessions of one Bot in a project that fold.
  public static let foldsFrom = 2

  /// The session's or the task's id, else the fold's own, which the computer's hand-made order
  /// names it by too.
  public let id: String
  /// The Bot whose work sessions these are; nil for a session or a task on its own.
  public let botId: String?
  /// One session or task, or the Bot's sessions, the latest first. Never empty.
  public let nodes: [HomeTreeNode]

  init(_ node: HomeTreeNode) {
    id = node.id
    botId = nil
    nodes = [node]
  }

  init(botId: String, nodes: [HomeTreeNode], projectPath: String) {
    id = "bot-work:\(botId):\(projectPath)"
    self.botId = botId
    self.nodes = nodes.sorted { a, b in a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : a.id < b.id }
  }

  /// `nodes` as rows, the work sessions of each Bot that has several among them as one, in the
  /// first one's place. Without a project nothing folds.
  public static func rows(_ nodes: [HomeTreeNode], foldingIn projectPath: String?) -> [HomeTreeRow] {
    guard let projectPath else { return nodes.map(HomeTreeRow.init) }
    let work = Dictionary(grouping: nodes.filter { $0.workBotId != nil }) { $0.workBotId ?? "" }
      .filter { $0.value.count >= foldsFrom }
    guard !work.isEmpty else { return nodes.map(HomeTreeRow.init) }
    return nodes.compactMap { node in
      guard let botId = node.workBotId, let group = work[botId] else { return HomeTreeRow(node) }
      return group.first?.id == node.id ? HomeTreeRow(botId: botId, nodes: group, projectPath: projectPath) : nil
    }
  }

  // MARK: What it is ordered by

  /// A fold goes by the newest of its sessions, whatever the order.
  public var updatedAt: Double { nodes.map(\.updatedAt).max() ?? 0 }
  public var createdAt: Double { nodes.map(\.createdAt).max() ?? 0 }
  var pinnedAt: Double? { botId == nil ? nodes.first?.pinnedAt : nil }

  func title(untitledSessionTitle: String) -> String {
    guard let first = nodes.first else { return "" }
    guard let botId else { return first.title(untitledSessionTitle: untitledSessionTitle) }
    return first.session?.bot?.botName ?? botId
  }
}

extension HomeTreeNode {
  /// The Bot whose work session it is; nil for any other session and for a task.
  public var workBotId: String? {
    guard let session, session.origin == .botWork, let id = session.bot?.botId, !id.isEmpty else { return nil }
    return id
  }
}
