/// The one load a page is waiting on: a later one replaces it, so an earlier answer or failure that
/// arrives late is dropped, and one that stays unanswered is asked about once.
public struct LatestLoad: Equatable, Sendable {
  public struct Ticket: Equatable, Sendable {
    let number: Int
    /// What is being loaded; nil where the page does not know yet, as on its first load.
    public let target: String?
  }

  /// How long a load goes unanswered before the page says it is still waiting.
  public static let noticeAfter: Duration = .seconds(3)

  public private(set) var pending: Ticket?
  /// Whether to ask now about waiting longer.
  public private(set) var asks = false
  private var count = 0

  public init() {}

  /// Starts a load, or gives nil where the same target is on its way already. `again` asks anew,
  /// for a load that has to see what just changed.
  public mutating func begin(_ target: String?, again: Bool = false) -> Ticket? {
    if !again, let pending, pending.target == target { return nil }
    count += 1
    let ticket = Ticket(number: count, target: target)
    pending = ticket
    asks = false
    return ticket
  }

  /// Ends a load as it is answered; false where it was replaced or given up, so the answer is dropped.
  public mutating func finish(_ ticket: Ticket) -> Bool {
    guard pending == ticket else { return false }
    cancel()
    return true
  }

  /// The notice's delay ran out for a load.
  public mutating func overdue(_ ticket: Ticket) {
    if pending == ticket { asks = true }
  }

  public mutating func keepWaiting() { asks = false }

  public mutating func cancel() {
    pending = nil
    asks = false
  }

  /// Target to re-read when refreshing the page: mutating the current folder refreshes what is on
  /// screen rather than repeating a pending subfolder load; retrying an empty initial load keeps
  /// any pending target.
  public func reloadTarget(currentPath: String, preferPending: Bool) -> String? {
    let current = currentPath.isEmpty ? nil : currentPath
    return preferPending ? (pending?.target ?? current) : current
  }
}
