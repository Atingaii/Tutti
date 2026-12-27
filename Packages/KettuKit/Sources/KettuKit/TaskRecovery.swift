/// What a phone can do for a stopped task beyond Retry, as the computer's page offers it.
public enum TaskRecovery: Hashable, Sendable {
  /// Lets a task paused at its limit go on with this many more rounds.
  case extendRounds(Int)
  /// The same for its limit on running time.
  case extendMinutes(Int)
  /// One more send back for a step that was sent back as often as allowed.
  case allowSendBack
}

extension TaskNeed {
  /// Nil when there is nothing to offer: the computer lacks the request, or left out what it needs.
  /// The amounts are the computer's own defaults.
  public func recovery(hostVersion: String?) -> TaskRecovery? {
    switch self {
    // A computer that says which limit paused the task has the request to extend it.
    case .paused(_, let limit?):
      return limit.kind == .rounds ? .extendRounds(5) : .extendMinutes(30)
    // Came with 0.1.53, after stuck steps did; a build from source says 0.0.0.
    case .stuck(_, _, let reason, _):
      guard let version = hostVersion,
        version == "0.0.0" || version.compare("0.1.53", options: .numeric) != .orderedAscending
      else { return nil }
      return reason == .sendBackLimit ? .allowSendBack : nil
    default:
      return nil
    }
  }
}
