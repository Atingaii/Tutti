/// What archiving a session would stop, and so whether to ask first. Like the desktop's
/// `confirmArchive`, a session that runs is asked about whether or not anything runs under it.
public struct ArchiveStake: Equatable, Sendable {
  /// The session's own turn runs.
  public let own: Bool
  /// A sub-session under it runs.
  public let subSessions: Bool

  public var asks: Bool { own || subSessions }

  public init(_ summary: SessionSummary, subSessions kids: [SessionSummary]) {
    own = summary.working
    subSessions = kids.contains(where: \.working)
  }
}
