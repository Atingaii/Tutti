import Foundation

/// A thread's latest plan and whose it is. Only the latest turn's plan says how far that turn is;
/// one an earlier turn left with steps open does not, as on the desktop.
public struct TurnPlan: Equatable, Sendable {
  public var plan: PlanEntry
  /// Whether the latest turn made it: no message started a turn after it. A message steered into a
  /// running turn starts none.
  public var isLatestTurns: Bool

  public init?(_ entries: [ThreadEntry]) {
    var isLatestTurns = true
    for entry in entries.reversed() {
      switch entry {
      case .plan(let plan):
        self.plan = plan
        self.isLatestTurns = isLatestTurns
        return
      case .user(let user) where user.steered != true: isLatestTurns = false
      default: break
      }
    }
    return nil
  }

  /// The plan of the latest turn, or nil when that turn made none.
  public static func ofLatestTurn(_ entries: [ThreadEntry]) -> PlanEntry? {
    TurnPlan(entries).flatMap { $0.isLatestTurns ? $0.plan : nil }
  }
}
