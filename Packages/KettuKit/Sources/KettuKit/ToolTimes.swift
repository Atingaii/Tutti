import Foundation

/// When this device saw each tool call start and finish, for the time its row shows. The thread
/// carries no times for tool calls, so a call already running or done when its thread was first
/// read has none, and shows no time rather than a guess.
public struct ToolTimes: Sendable {
  private struct Seen: Sendable {
    var running: Bool
    var start: Date?
    var end: Date?
  }

  /// Statuses change near the thread's end, so a change is read no further back.
  private static let lookback = 64

  private var seen: [String: Seen] = [:]
  private var read = false

  public init() {}

  public mutating func observe(_ thread: ThreadState, at now: Date = .now) {
    let order = thread.order
    let from = read ? max(0, order.count - Self.lookback) : 0
    for id in order[from...] {
      guard case .tool(let tool)? = thread.byId[id] else { continue }
      // A call waiting for the user's permission has not started yet.
      let running = (tool.status == .pending || tool.status == .inProgress) && tool.permission == nil
      guard read else {
        seen[id] = Seen(running: running)
        continue
      }
      guard var known = seen[id] else {
        seen[id] = Seen(running: running, start: running ? now : nil)
        continue
      }
      guard known.running != running else { continue }
      if running, known.start == nil { known.start = now }
      if !running, known.start != nil { known.end = now }
      known.running = running
      seen[id] = known
    }
    read = true
  }

  /// How long the call took, when this device saw both its start and its end.
  public func duration(of id: String) -> TimeInterval? {
    guard let known = seen[id], let start = known.start, let end = known.end else { return nil }
    return end.timeIntervalSince(start)
  }

  /// Keeps only the calls this device timed or saw running, for a thread let go: no snapshot gives
  /// their times back, while a call forgotten here is read as it was when next seen.
  public mutating func compact() {
    seen = seen.filter { $0.value.running || $0.value.start != nil }
  }

  /// When the call started, while it still runs and this device saw it start.
  public func start(of id: String) -> Date? {
    guard let known = seen[id], known.end == nil else { return nil }
    return known.start
  }
}
