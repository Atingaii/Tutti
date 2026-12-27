import Foundation

/// Which accounts to read again because a window's reset has passed since it was last read. Each
/// reset is asked once, as on the desktop: a computer that still answers with the old figures is not
/// asked again every time the page's clock moves.
public struct ExpiredPlanReads: Sendable {
  /// A card with a window that reset after its reading.
  public struct Card: Hashable, Sendable {
    public let key: String
    /// The expired windows and their reset times.
    public let windows: String
    /// One of its computers is connected.
    public let reachable: Bool

    /// Nil when nothing of `limits` has expired. A window without a share has no row to go stale.
    public init?(key: String, limits: [PlanLimit], reachable: Bool, now: Double) {
      let expired = limits.compactMap { limit -> String? in
        guard limit.usedPercent != nil, let resetsAt = limit.resetsAt, resetsAt <= now, limit.observedAt < resetsAt
        else { return nil }
        return "\(limit.window)@\(resetsAt)"
      }
      guard !expired.isEmpty else { return nil }
      self.key = key
      windows = expired.joined(separator: ",")
      self.reachable = reachable
    }
  }

  private var asked: [String: String] = [:]

  public init() {}

  /// The keys to read now, of all the cards that have expired windows. A card out of reach waits
  /// until it can be asked; one that is read again is forgotten.
  public mutating func due(_ cards: [Card]) -> Set<String> {
    asked = asked.filter { key, _ in cards.contains { $0.key == key } }
    var due: Set<String> = []
    for card in cards where card.reachable && asked[card.key] != card.windows {
      asked[card.key] = card.windows
      due.insert(card.key)
    }
    return due
  }
}

/// Tracks overlapping quiet and visible plan-limit reads per account key so a quiet cooldown
/// answer cannot clear an active forced refresh's progress state early, while coalescing and
/// rate-limiting automatic refreshes per key.
public struct PlanLimitReadTracker: Sendable {
  public enum State: Equatable, Sendable { case reading, failed }

  private struct Entry: Sendable {
    var quiet = 0
    var visible = 0
  }

  /// Minimum interval (in seconds) between successful automatic refreshes of the same key.
  public let autoCooldown: Double

  private var inFlight: [String: Entry] = [:]
  private var lastSucceededAt: [String: Double] = [:]
  public private(set) var states: [String: State] = [:]

  public init(autoCooldown: Double = 15) {
    self.autoCooldown = max(0, autoCooldown)
  }

  public func isAsking(_ key: String) -> Bool {
    guard let entry = inFlight[key] else { return false }
    return entry.quiet + entry.visible > 0
  }

  public func isCoolingDown(_ key: String, now: Double = Date.now.timeIntervalSince1970) -> Bool {
    guard autoCooldown > 0, let last = lastSucceededAt[key] else { return false }
    return now >= last && now - last < autoCooldown
  }

  /// Marks eligible keys as started and returns the keys that should be requested. Non-forced
  /// reads skip keys already in flight or still within `autoCooldown` of their last success
  /// (unless `bypassCooldown` is set, e.g. after a window reset passed); visible reads mark
  /// their keys `.reading`.
  public mutating func start(
    _ keys: [String], force: Bool, quiet: Bool, bypassCooldown: Bool = false,
    now: Double = Date.now.timeIntervalSince1970
  ) -> [String] {
    var started: [String] = []
    var seen: Set<String> = []
    for key in keys {
      guard seen.insert(key).inserted else { continue }
      if !force {
        if isAsking(key) { continue }
        if !bypassCooldown, isCoolingDown(key, now: now) { continue }
      }
      var entry = inFlight[key] ?? Entry()
      if quiet { entry.quiet += 1 } else { entry.visible += 1 }
      inFlight[key] = entry
      if !quiet { states[key] = .reading }
      started.append(key)
    }
    return started
  }

  /// Records completion of one started read for `key`. A quiet read never clears `.reading` while
  /// a visible read is still in flight. A successful completion starts `autoCooldown`; a
  /// non-cancelled failure clears any prior cooldown so a retry is not blocked.
  public mutating func finish(
    _ key: String, ok: Bool, quiet: Bool, cancelled: Bool,
    now: Double = Date.now.timeIntervalSince1970
  ) {
    var entry = inFlight[key] ?? Entry()
    if quiet {
      entry.quiet = max(0, entry.quiet - 1)
    } else {
      entry.visible = max(0, entry.visible - 1)
    }
    if entry.quiet == 0 && entry.visible == 0 {
      inFlight.removeValue(forKey: key)
    } else {
      inFlight[key] = entry
    }
    if ok {
      lastSucceededAt[key] = now
    } else if !cancelled {
      lastSucceededAt.removeValue(forKey: key)
    }
    if entry.visible > 0 { return }
    if quiet {
      if ok { states[key] = nil }
    } else {
      states[key] = ok || cancelled ? nil : .failed
    }
  }

  /// Drops stale `.failed` indicators when leaving a view, keeping active reads and cooldowns.
  public mutating func clearFailures() {
    states = states.filter { $0.value != .failed }
  }
}
