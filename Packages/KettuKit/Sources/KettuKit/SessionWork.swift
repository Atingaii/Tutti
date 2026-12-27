import Foundation

/// Whether a session works, waits on what it left running in the background, or has ended, as its
/// Live Activity says it.
public enum SessionWork: Hashable, Sendable {
  /// The agent is at work or asks for something.
  case running
  /// The agent replied and work it started goes on; `tasks` is nil when the host cannot count it.
  case background(tasks: Int?)
  case ended

  public var isBackground: Bool { if case .background = self { true } else { false } }

  /// What several sessions come to: at work when one is, else waiting on all their tasks.
  public static func together(_ all: some Sequence<SessionWork>) -> SessionWork {
    var tasks: Int?
    var waits = false
    for work in all {
      switch work {
      case .running: return .running
      case .background(let count):
        waits = true
        if let count { tasks = (tasks ?? 0) + count }
      case .ended: break
      }
    }
    return waits ? .background(tasks: tasks) : .ended
  }
}

extension StillRunning {
  /// The tasks that end by themselves. Scheduled wake-ups are left out, as a recurring one never ends.
  public var taskCount: Int {
    [commands, subagents, monitors, workflows].reduce(0) { $0 + max(0, $1 ?? 0) }
  }
}

extension SessionSummary {
  /// Whether it works, waits on background tasks or has ended. A host that says nothing about
  /// background work leaves only its status to go by.
  public var work: SessionWork {
    guard let stillRunning else { return status.isRunning ? .running : .ended }
    // Some agents keep the turn open while they wait on their tasks.
    let holdsTurn = status == .running && phase == "waiting_background"
    if status.isRunning && !holdsTurn { return .running }
    if attention == .error || lastTurn?.reason == .failed || lastTurn?.reason == .limit { return .ended }
    let count = stillRunning.taskCount
    if count > 0 { return .background(tasks: count) }
    guard holdsTurn else { return .ended }
    if stillRunning.unnamed == true { return .background(tasks: nil) }
    // With nothing left to wait for the open turn goes on; only a wake-up set for later ends it here.
    return stillRunning.isActive ? .ended : .running
  }
}

/// Remembers which sessions were seen waiting on background tasks, so that one whose last task ends
/// without waking the agent is done from then, not from its reply long before.
public struct BackgroundWaits: Sendable {
  private struct Key: Hashable {
    var host: String
    var session: String
  }

  /// When the reply it waits after ended, by session.
  private var waiting: [Key: Double] = [:]
  private var over: [Key: (reply: Double, at: Double)] = [:]

  public init() {}

  /// Takes in every session of a host as it is now.
  public mutating func note(_ sessions: some Collection<SessionSummary>, host: String, now: Date = .now) {
    let known = Set(sessions.map(\.id))
    waiting = waiting.filter { $0.key.host != host || known.contains($0.key.session) }
    over = over.filter { $0.key.host != host || known.contains($0.key.session) }
    for session in sessions {
      let key = Key(host: host, session: session.id)
      switch session.work {
      case .running:
        waiting[key] = nil
        over[key] = nil
      case .background:
        waiting[key] = session.lastTurn?.endedAt
        over[key] = nil
      case .ended:
        guard let reply = waiting.removeValue(forKey: key), reply == session.lastTurn?.endedAt else { continue }
        over[key] = (reply, now.timeIntervalSince1970 * 1000)
      }
    }
  }

  /// When the session was done, in ms: its last turn's end, or the end of the tasks that turn left.
  public func endedAt(_ session: SessionSummary, host: String) -> Double? {
    guard let reply = session.lastTurn?.endedAt else { return nil }
    guard let last = over[Key(host: host, session: session.id)], last.reply == reply else { return reply }
    return max(reply, last.at)
  }
}
