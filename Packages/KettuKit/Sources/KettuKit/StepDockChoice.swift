/// What the person did with the dock of a step that waits, over a step session's composer. A dock
/// they turned themselves answers at once; one that has just come up, or moved on by itself, is held
/// back by `AnswerPause`, which is told what they chose.
public struct StepDockChoice: Equatable, Sendable {
  /// Nil until the person folds or opens it.
  private var folded: Bool?
  /// The need they turned to, by its key.
  public private(set) var turned: String?
  /// The need whose answers need no wait, until the dock moves on from it.
  public private(set) var chosen: String?

  public init() {}

  /// A reply being written in place of a request starts folded, so the composer is there.
  public func isFolded(replying: Bool) -> Bool { folded ?? replying }

  /// The need the dock shows: the one turned to while it waits, else this session's own, else the
  /// first.
  public func shown(of keys: [String], own: String?) -> String? {
    let wanted = turned ?? own
    return keys.first { $0 == wanted } ?? keys.first
  }

  /// Opened from the pill.
  public mutating func open() { folded = false }

  public mutating func fold() { folded = true }

  public mutating func turn(to key: String?) {
    turned = key
    chosen = key
  }

  /// The dock shows `key` now, or nothing. Moved on by itself, it no longer shows what was chosen,
  /// even when that one comes back.
  public mutating func shows(_ key: String?) {
    if key != chosen { chosen = nil }
  }
}
