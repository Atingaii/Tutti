import Foundation

/// Counts what may have changed the requests a host's sessions wait with. A session's `updatedAt`
/// does not say: the host leaves it alone when a request is withdrawn, replaced or answered on
/// another device.
public struct RequestRounds: Equatable, Sendable {
  private var all = 0
  private var sessions: [String: Int] = [:]

  public init() {}

  /// The requests of `sessionId`, or of every session, may be others now.
  public mutating func next(_ sessionId: String? = nil) {
    if let sessionId { sessions[sessionId, default: 0] += 1 } else { all += 1 }
  }

  /// What a session's requests are read at: they are read again once this is another.
  public func key(_ sessionId: String, changedAt: Double, connected: Bool) -> String {
    "\(changedAt)/\(connected)/\(all).\(sessions[sessionId] ?? 0)"
  }
}

/// Selects the waiting sessions whose request details are read for widgets and the Live Activity.
/// Keeps the focused session first, then orders waiting sessions newest-first across connected
/// hosts by clock-adjusted time, and finally fills remaining slots from fallback candidates.
/// Disconnected hosts take no slots.
public enum AskSourcePicker {
  public struct Candidate<Ref: Hashable & Sendable>: Sendable {
    public let ref: Ref
    public let hostId: String
    public let sessionId: String
    /// Raw host timestamp used as the cache key in `RequestReader`.
    public let changedAt: Double
    /// Clock-adjusted timestamp used only for cross-host ordering.
    public let sortAt: Double
    public let connected: Bool

    public init(
      ref: Ref, hostId: String, sessionId: String, changedAt: Double, sortAt: Double, connected: Bool
    ) {
      self.ref = ref
      self.hostId = hostId
      self.sessionId = sessionId
      self.changedAt = changedAt
      self.sortAt = sortAt
      self.connected = connected
    }
  }

  public static func pick<Ref: Hashable & Sendable>(
    focused: Candidate<Ref>?,
    waiting: [Candidate<Ref>],
    fallback: [Candidate<Ref>] = [],
    limit: Int = 12
  ) -> [Candidate<Ref>] {
    guard limit > 0 else { return [] }
    var picked: [Candidate<Ref>] = []
    var seen: Set<Ref> = []

    func append(_ candidate: Candidate<Ref>) {
      guard candidate.connected, picked.count < limit, seen.insert(candidate.ref).inserted else { return }
      picked.append(candidate)
    }

    if let focused { append(focused) }
    let sortedWaiting = waiting.filter(\.connected).sorted { lhs, rhs in
      if lhs.sortAt != rhs.sortAt { return lhs.sortAt > rhs.sortAt }
      if lhs.hostId != rhs.hostId { return lhs.hostId < rhs.hostId }
      return lhs.sessionId < rhs.sessionId
    }
    for candidate in sortedWaiting {
      append(candidate)
      if picked.count >= limit { return picked }
    }
    for candidate in fallback {
      append(candidate)
      if picked.count >= limit { break }
    }
    return picked
  }
}

/// Reads the requests of the sessions that wait, each again only once its key is another, and
/// keeps an answer given meanwhile from being undone by a read that began before it.
@MainActor
public final class RequestReader<Place: Hashable & Sendable, Read: Sendable> {
  public struct Source: Sendable {
    public var place: Place
    public var key: String
    public var connected: Bool

    public init(place: Place, key: String, connected: Bool) {
      self.place = place
      self.key = key
      self.connected = connected
    }
  }

  public enum Outcome: Sendable {
    case read(Read)
    /// The session no longer waits, or its host is not connected.
    case nothing
    /// The host did not answer; what is shown is still the latest known.
    case failed
  }

  /// What each session was last read at; nil after a read that failed, so the next one reads it.
  private var keys: [Place: String?] = [:]
  private var answers: [Place: Int] = [:]
  private let atOnce: Int

  public init(atOnce: Int = 4) { self.atOnce = atOnce }

  /// A request of the session was answered here: a read under way may still hold it.
  public func answered(_ place: Place) { answers[place, default: 0] += 1 }

  /// Reads the sessions whose key changed, a few at a time, and lets go of those not in `sources`.
  /// `read` returns nil when the host did not answer.
  public func refresh(
    _ sources: [Source], read: @escaping @MainActor @Sendable (Place) async -> Read?,
    take: (Place, Outcome) -> Void
  ) async {
    let waiting = Set(sources.map(\.place))
    for place in keys.keys where !waiting.contains(place) {
      keys[place] = nil
      answers[place] = nil
      take(place, .nothing)
    }
    var seen: Set<Place> = []
    let changed = sources.filter { source in
      guard seen.insert(source.place).inserted else { return false }
      guard let last = keys[source.place] else { return true }
      return last != source.key
    }
    for source in changed where !source.connected {
      keys[source.place] = source.key
      take(source.place, .nothing)
    }
    var pending = changed.filter(\.connected).makeIterator()
    await withTaskGroup(of: (source: Source, answers: Int, read: Read?).self) { group in
      @MainActor func readNext() {
        guard !Task.isCancelled, let source = pending.next() else { return }
        let before = answers[source.place] ?? 0
        group.addTask { (source, before, await read(source.place)) }
      }
      for _ in 0..<atOnce { readNext() }
      for await done in group {
        let place = done.source.place
        // One answered meanwhile is read again once the host says how the answer went.
        if done.answers == answers[place] ?? 0 {
          if let read = done.read {
            keys[place] = .some(done.source.key)
            take(place, .read(read))
          } else if !Task.isCancelled {
            // A read given up as the page went or its sessions changed says nothing.
            keys[place] = .some(nil)
            take(place, .failed)
          }
        }
        readNext()
      }
    }
  }
}
