import Foundation

/// Joins a terminal's replay with the output that follows it, so a screen draws each character
/// once. `docs/terminals.md` has the rule, which is the same for every client.
///
/// The host answers `terminals.attach` with everything the terminal has printed until then and
/// sends what it prints next as `terminal.data`, both on one ordered channel. So the place of the
/// answer among the events is where the replay ends: output that came before it is in the replay
/// already, and output after it is not. That place is told by `answered(_:)`, which comes in line
/// with the events, and not by when the request returns, which may be before or after events that
/// came next to it.
public struct TerminalOutput: Sendable {
  /// What the screen does next.
  public enum Step: Hashable, Sendable {
    case nothing
    /// Draws more output, and acknowledges it.
    case draw(String)
    /// Draws the replay, which is never acknowledged, and then the output held since.
    case replay(String, then: String)
  }

  private var mark: UUID?
  /// The answer's place has come: what comes from now on is not in the replay.
  private var isPlaced = false
  private var hasReplay = false
  /// Output that came before the answer's place, kept only for an attach that fails.
  private var before: [String] = []
  /// Output that came after the answer's place, while the replay itself is still on its way.
  private var held: [String] = []
  /// A `terminal.replay` that came after the answer's place, newer than the attach's own.
  private var newer: String?

  public init() {}

  /// An attach goes out; the mark names its answer's place. An earlier attach no longer counts.
  public mutating func attach() -> UUID {
    let mark = UUID()
    self = TerminalOutput()
    self.mark = mark
    return mark
  }

  /// The place of an attach's answer among the events.
  public mutating func answered(_ mark: UUID) {
    if mark == self.mark { isPlaced = true }
  }

  /// A `terminal.data` event.
  public mutating func data(_ data: String) -> Step {
    guard isPlaced else {
      // Once the replay is here it is only output that the replay holds.
      if !hasReplay { before.append(data) }
      return .nothing
    }
    guard hasReplay else {
      held.append(data)
      return .nothing
    }
    return .draw(data)
  }

  /// A `terminal.replay` event: the screen starts over from it. One that came before the answer's
  /// place is older than the attach's replay.
  public mutating func replay(_ replay: String) -> Step {
    guard isPlaced else { return .nothing }
    guard hasReplay else {
      newer = replay
      held = []
      return .nothing
    }
    return .replay(replay, then: "")
  }

  /// An attach returned. `marked` is whether the channel tells the answer's place; where it does
  /// not, the place is now. Nothing when a later attach replaced it.
  public mutating func attached(_ mark: UUID, replay: String, marked: Bool) -> Step {
    guard mark == self.mark, !hasReplay else { return .nothing }
    if !marked { answered(mark) }
    hasReplay = true
    before = []
    defer {
      held = []
      newer = nil
    }
    return .replay(newer ?? replay, then: held.joined())
  }

  /// An attach failed, so no replay holds what came: all of it is drawn, and what comes next.
  /// Nil when a later attach replaced it.
  public mutating func failed(_ mark: UUID) -> Step? {
    guard mark == self.mark, !hasReplay else { return nil }
    let output = (before + held).joined()
    isPlaced = true
    hasReplay = true
    before = []
    held = []
    newer = nil
    return output.isEmpty ? .nothing : .draw(output)
  }
}
