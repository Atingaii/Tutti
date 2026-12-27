/// Coalesces rapid switch edits for one plugin property and sends them serially until the server
/// matches the latest choice, reverting to the last confirmed value when a save fails.
public struct PluginSwitchQueue<Value: Equatable & Sendable>: Sendable {
  public enum Step: Equatable, Sendable {
    case send(Value)
    case settled
    case done
  }

  public private(set) var pending: Value?
  public private(set) var confirmed: Value?
  public private(set) var dirty = false
  public private(set) var running = false
  public private(set) var error: String?

  public init() {}

  /// The value the UI should show: the latest queued choice while saving, otherwise `stored`.
  public func effective(_ stored: Value) -> Value {
    pending ?? stored
  }

  /// Records `next` against `stored`. Returns `true` when the caller should start draining.
  public mutating func enqueue(stored: Value, next: Value) -> Bool {
    if !running {
      if stored == next {
        error = nil
        return false
      }
      confirmed = stored
    }
    pending = next
    dirty = true
    error = nil
    if running { return false }
    running = true
    return true
  }

  /// Returns the next drain action: send `pending`, stop cleanly when it already matches
  /// `confirmed`, or finish once no newer edit is queued.
  public mutating func nextStep() -> Step {
    guard dirty, let pending else { return .done }
    dirty = false
    if let confirmed, pending == confirmed {
      return .settled
    }
    return .send(pending)
  }

  /// Updates the confirmed baseline after the server accepted `saved`.
  public mutating func markSaved(_ saved: Value) {
    confirmed = saved
  }

  /// Ends draining and clears `pending`, so `effective(_:)` falls back to the last confirmed
  /// server state, keeping `failure` when the last request failed.
  public mutating func finish(error failure: String?) {
    _ = finish(error: failure, keepingErrorInQueue: true)
  }

  /// Ends draining and clears `pending`. Keeps `failure` in `error` while an inline surface is
  /// open; otherwise clears `error` and returns `failure` so the caller can show a page toast.
  @discardableResult
  public mutating func finish(error failure: String?, keepingErrorInQueue: Bool) -> String? {
    pending = nil
    confirmed = nil
    dirty = false
    running = false
    if keepingErrorInQueue {
      error = failure
      return nil
    }
    error = nil
    return failure
  }

  /// Deduplicates notice kinds and places known kinds in canonical order, keeping unknown kinds
  /// sorted at the end so newer hosts' values are never dropped.
  public static func normalizeChannelKinds(_ kinds: [String]) -> [String] {
    let set = Set(kinds)
    let knownOrder = PluginNoticeKind.allCases.map(\.rawValue)
    let known = knownOrder.filter(set.contains)
    let knownSet = Set(knownOrder)
    let unknown = set.filter { !knownSet.contains($0) }.sorted()
    return known + unknown
  }

  /// Toggles one notice kind while preserving any unknown kinds reported by newer hosts.
  public static func togglingChannelKind(_ kind: String, on: Bool, in current: [String]) -> [String] {
    var next = Set(current)
    if on { next.insert(kind) } else { next.remove(kind) }
    return normalizeChannelKinds(Array(next))
  }
}
