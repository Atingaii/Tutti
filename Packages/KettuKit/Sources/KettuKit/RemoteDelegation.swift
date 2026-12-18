import Foundation

// Cross-host delegation thread entries matching `RemoteDelegationEntry` in the host thread protocol.

/// Phase of a manual cross-host delegation record stored in the origin session's thread.
public enum RemoteDelegationPhase: String, Codable, Hashable, Sendable {
  case started
  case report
  case other

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .other)
  }
}

/// Outcome reported back from a delegated session running on another paired computer.
public enum RemoteDelegationOutcome: String, Codable, Hashable, Sendable {
  case completed
  case stopped
  case failed
  case other

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .other)
  }
}

/// Kettu's record of a user-initiated cross-host delegation from this session to another paired
/// computer: written once when the target session starts (`phase == .started`) and once when its
/// delegated run finishes, stops, or fails (`phase == .report`).
public struct RemoteDelegationEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  /// Shared id linking the `.started` notice and its `.report` outcome in this thread.
  public var delegationId: String
  public var phase: RemoteDelegationPhase
  /// Target computer id, or nil when targeting the local host from a remote origin session.
  public var targetHostId: String?
  public var targetHostName: String
  public var targetHostPlatform: String?
  public var targetSessionId: String
  /// Unqualified project path on the target computer, or nil for No project (scratch).
  public var targetProjectPath: String?
  /// Project display name at delegation time, or nil for No project.
  public var targetProjectName: String?
  public var targetAgentId: String
  public var targetAgentName: String
  /// Target session title as known when recorded.
  public var targetTitle: String
  /// Short preview of the confirmed task text (set on `.started`).
  public var promptPreview: String?
  /// Final outcome of the remote run (set on `.report`).
  public var outcome: RemoteDelegationOutcome?
  /// Concise summary extracted from the remote reply when available (set on `.report`).
  public var summary: String?
  /// Error or cancellation detail when the remote run failed or stopped (set on `.report`).
  public var error: String?
  /// Epoch ms when the delegation started or settled.
  public var at: Double
  /// The entry before it, to place it back after a replay.
  public var after: String?

  public init(
    id: String,
    delegationId: String,
    phase: RemoteDelegationPhase,
    targetHostId: String? = nil,
    targetHostName: String,
    targetHostPlatform: String? = nil,
    targetSessionId: String,
    targetProjectPath: String? = nil,
    targetProjectName: String? = nil,
    targetAgentId: String,
    targetAgentName: String,
    targetTitle: String,
    promptPreview: String? = nil,
    outcome: RemoteDelegationOutcome? = nil,
    summary: String? = nil,
    error: String? = nil,
    at: Double = 0,
    after: String? = nil
  ) {
    self.id = id
    self.delegationId = delegationId
    self.phase = phase
    self.targetHostId = targetHostId
    self.targetHostName = targetHostName
    self.targetHostPlatform = targetHostPlatform
    self.targetSessionId = targetSessionId
    self.targetProjectPath = targetProjectPath
    self.targetProjectName = targetProjectName
    self.targetAgentId = targetAgentId
    self.targetAgentName = targetAgentName
    self.targetTitle = targetTitle
    self.promptPreview = promptPreview
    self.outcome = outcome
    self.summary = summary
    self.error = error
    self.at = at
    self.after = after
  }

  private enum CodingKeys: String, CodingKey {
    case id, delegationId, phase, targetHostId, targetHostName, targetHostPlatform, targetSessionId
    case targetProjectPath, targetProjectName, targetAgentId, targetAgentName, targetTitle
    case promptPreview, outcome, summary, error, at, after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    delegationId = try c.decode(String.self, forKey: .delegationId)
    phase = try c.decode(RemoteDelegationPhase.self, forKey: .phase)
    targetHostId = try c.decodeIfPresent(String.self, forKey: .targetHostId)
    targetHostName = try c.decodeIfPresent(String.self, forKey: .targetHostName) ?? ""
    targetHostPlatform = try c.decodeIfPresent(String.self, forKey: .targetHostPlatform)
    targetSessionId = try c.decode(String.self, forKey: .targetSessionId)
    targetProjectPath = try c.decodeIfPresent(String.self, forKey: .targetProjectPath)
    targetProjectName = try c.decodeIfPresent(String.self, forKey: .targetProjectName)
    targetAgentId = try c.decode(String.self, forKey: .targetAgentId)
    targetAgentName = try c.decodeIfPresent(String.self, forKey: .targetAgentName) ?? targetAgentId
    targetTitle = try c.decodeIfPresent(String.self, forKey: .targetTitle) ?? ""
    promptPreview = try c.decodeIfPresent(String.self, forKey: .promptPreview)
    outcome = try c.decodeIfPresent(RemoteDelegationOutcome.self, forKey: .outcome)
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}
