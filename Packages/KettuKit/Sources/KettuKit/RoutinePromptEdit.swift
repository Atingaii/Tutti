/// Tracks edits to a routine's prompt so leaving the editor only saves real changes and follows
/// newer text from the computer when untouched.
public struct RoutinePromptEdit: Equatable, Sendable {
  public struct SaveAttempt: Equatable, Sendable {
    public let id: Int
    public let prompt: String
  }

  public var text: String
  public private(set) var base: String
  private var confirmed: String
  private var lastSaveId: Int?
  private var lastConfirmedId = 0
  private var nextSaveId = 0

  public init(prompt: String) {
    text = prompt
    base = prompt
    confirmed = prompt
  }

  /// Follows a newer prompt from the computer when the text is untouched and not being edited.
  public mutating func sync(remote: String, focused: Bool) {
    guard !focused, text == base, remote != base else { return }
    text = remote
    base = remote
    confirmed = remote
  }

  /// Returns the prompt to save with its attempt id, or nil when nothing changed or the draft was
  /// cleared.
  public mutating func commit(remote: String, canSync: Bool) -> SaveAttempt? {
    guard text != base else {
      if canSync, remote != base {
        text = remote
        base = remote
        confirmed = remote
      }
      return nil
    }
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      text = remote
      base = remote
      confirmed = remote
      lastSaveId = nil
      return nil
    }
    nextSaveId += 1
    let id = nextSaveId
    let prompt = text
    base = prompt
    lastSaveId = id
    return SaveAttempt(id: id, prompt: prompt)
  }

  /// Records a confirmed save so a late failure or response from an earlier attempt cannot undo it.
  /// Returns true when this response is the newest confirmed save and may update the shared store.
  @discardableResult
  public mutating func succeeded(id: Int, prompt: String) -> Bool {
    let isLatest = id > lastConfirmedId
    if isLatest {
      lastConfirmedId = id
      confirmed = prompt
    }
    if lastSaveId == id {
      lastSaveId = nil
    }
    return isLatest
  }

  /// Marks a failed save attempt so the latest unconfirmed text counts as unsaved again without
  /// disturbing a newer save.
  public mutating func failed(id: Int) {
    guard lastSaveId == id else { return }
    lastSaveId = nil
    base = confirmed
  }
}
