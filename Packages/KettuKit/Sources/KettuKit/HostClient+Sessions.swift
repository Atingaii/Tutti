import Foundation

// Session calls beyond the thread itself: searching conversations, what ending sessions stops,
// idle sessions and the context estimates, as `src/shared/agent-host.ts` shapes them.

/// The latest message of a session that holds every word of a search.
public struct ConversationHit: Codable, Hashable, Sendable {
  public enum Role: String, Codable, Hashable, Sendable { case user, agent }

  public var sessionId: String
  /// Its position in the thread, which `page(_:before:from:)` reaches back to.
  public var pos: Int
  public var entryId: String
  public var role: Role
  /// The message's text around the first match, on one line and cut at both ends.
  public var snippet: String
  /// How many of the session's messages hold every word; nil from hosts before it was sent.
  public var matches: Int?
}

/// A message of one session that holds every word of a search.
public struct SessionFindMatch: Codable, Hashable, Sendable {
  public var pos: Int
  public var entryId: String
  public var role: ConversationHit.Role
}

/// The search index is still being built: sessions done of those it started with.
public struct SearchIndexing: Codable, Hashable, Sendable {
  public var done: Int
  public var total: Int
}

/// What a search across conversations found: at most 100 sessions, the most recently updated
/// first. While `indexing` is set the hits may be fewer than there are.
public struct ConversationSearch: Codable, Hashable, Sendable {
  public var hits: [ConversationHit]
  public var indexing: SearchIndexing?
}

/// The messages of one session that hold every word of a search, oldest first: at most 500, the
/// newest when there are more (`capped`).
public struct SessionFind: Codable, Hashable, Sendable {
  public var matches: [SessionFindMatch]
  public var capped: Bool
  public var indexing: SearchIndexing?
}

/// A title a model wrote for an outline's message that had none.
public struct OutlineTitle: Codable, Hashable, Sendable {
  public var pos: Int
  public var title: String
}

/// Extended outline entry returned by `sessions.outline`, including optional `body` and `at` timestamp.
public struct DetailedOutlineEntry: Codable, Hashable, Sendable, Identifiable {
  public var pos: Int
  public var entryId: String
  public var text: String
  public var title: String?
  public var body: String?
  public var at: Double?

  public var id: String { entryId }

  public init(pos: Int, entryId: String, text: String, title: String? = nil, body: String? = nil, at: Double? = nil) {
    self.pos = pos
    self.entryId = entryId
    self.text = text
    self.title = title
    self.body = body
    self.at = at
  }
}

/// One compressed segment of an agent's native conversation tree inside a single session (e.g. Pi).
public struct SessionBranchNode: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var parentId: String?
  public var label: String?
  public var preview: String
  public var previewRole: String
  public var timestamp: Double?
  public var turnCount: Int
  public var depth: Int
  public var isLeaf: Bool
  public var isCurrent: Bool
  public var onActivePath: Bool

  private enum CodingKeys: String, CodingKey {
    case id, parentId, label, preview, previewRole, timestamp, turnCount, depth, isLeaf, isCurrent, onActivePath
  }

  public init(
    id: String, parentId: String? = nil, label: String? = nil, preview: String = "",
    previewRole: String = "user", timestamp: Double? = nil, turnCount: Int = 0, depth: Int = 0,
    isLeaf: Bool = false, isCurrent: Bool = false, onActivePath: Bool = false
  ) {
    self.id = id
    self.parentId = parentId
    self.label = label
    self.preview = preview
    self.previewRole = previewRole
    self.timestamp = timestamp
    self.turnCount = turnCount
    self.depth = depth
    self.isLeaf = isLeaf
    self.isCurrent = isCurrent
    self.onActivePath = onActivePath
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
    label = try c.decodeIfPresent(String.self, forKey: .label)
    preview = try c.decodeIfPresent(String.self, forKey: .preview) ?? ""
    previewRole = try c.decodeIfPresent(String.self, forKey: .previewRole) ?? "user"
    timestamp = try c.decodeIfPresent(Double.self, forKey: .timestamp)
    turnCount = try c.decodeIfPresent(Int.self, forKey: .turnCount) ?? 0
    depth = try c.decodeIfPresent(Int.self, forKey: .depth) ?? 0
    isLeaf = try c.decodeIfPresent(Bool.self, forKey: .isLeaf) ?? false
    isCurrent = try c.decodeIfPresent(Bool.self, forKey: .isCurrent) ?? false
    onActivePath = try c.decodeIfPresent(Bool.self, forKey: .onActivePath) ?? false
  }
}

/// Native branches inside a single session, returned by `sessions.branches` and `sessions.switchBranch`.
public struct SessionBranchesResult: Codable, Hashable, Sendable {
  public var activeLeafId: String?
  public var branchCount: Int
  public var hasBranches: Bool
  public var nodes: [SessionBranchNode]

  public init(
    activeLeafId: String? = nil, branchCount: Int = 0, hasBranches: Bool = false, nodes: [SessionBranchNode] = []
  ) {
    self.activeLeafId = activeLeafId
    self.branchCount = branchCount
    self.hasBranches = hasBranches
    self.nodes = nodes
  }
}

/// A permission mode a delegated child session can start in.
public struct DelegateModeOption: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var description: String?
}

/// An agent on the session's host that the user can manually delegate a task to.
public struct DelegateTargetAgent: Codable, Hashable, Sendable, Identifiable {
  public struct InheritedMode: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
  }

  public var id: String
  public var name: String
  public var harnessId: String
  public var harnessName: String
  public var isCurrent: Bool
  public var status: String
  public var modes: [DelegateModeOption]
  public var inheritedMode: InheritedMode?

  private enum CodingKeys: String, CodingKey {
    case id, name, harnessId, harnessName, isCurrent, status, modes, inheritedMode
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
    harnessId = try c.decodeIfPresent(String.self, forKey: .harnessId) ?? ""
    harnessName = try c.decodeIfPresent(String.self, forKey: .harnessName) ?? ""
    isCurrent = try c.decodeIfPresent(Bool.self, forKey: .isCurrent) ?? false
    status = try c.decodeIfPresent(String.self, forKey: .status) ?? "ready"
    modes = try c.decodeIfPresent([DelegateModeOption].self, forKey: .modes) ?? []
    inheritedMode = try c.decodeIfPresent(InheritedMode.self, forKey: .inheritedMode)
  }
}

/// Available delegation targets and eligibility for a parent session on this host.
public struct DelegateAgentsResult: Codable, Hashable, Sendable {
  public var canDelegate: Bool
  public var reason: String?
  public var agents: [DelegateTargetAgent]
}

/// Worktree mode for `sessions.fork`.
public enum ForkWorktreeMode: String, Sendable, Hashable {
  case new
  case same
}

/// Parameters for `sessions.recordRemoteDelegation`.
public struct RemoteDelegationRecord: Sendable, Hashable {
  public var sessionId: String
  public var delegationId: String
  public var phase: String
  public var targetHostId: String?
  public var targetHostName: String
  public var targetHostPlatform: String?
  public var targetSessionId: String
  public var targetProjectPath: String?
  public var targetProjectName: String?
  public var targetAgentId: String
  public var targetAgentName: String
  public var targetTitle: String
  public var promptPreview: String?
  public var at: Double?

  public init(
    sessionId: String, delegationId: String, phase: String = "started", targetHostId: String?,
    targetHostName: String, targetHostPlatform: String? = nil, targetSessionId: String,
    targetProjectPath: String?, targetProjectName: String?, targetAgentId: String,
    targetAgentName: String, targetTitle: String, promptPreview: String? = nil, at: Double? = nil
  ) {
    self.sessionId = sessionId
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
    self.at = at
  }

  var json: JSONObject {
    var obj: JSONObject = [
      "sessionId": .string(sessionId),
      "delegationId": .string(delegationId),
      "phase": .string(phase),
      "targetHostId": targetHostId.map(JSONValue.string) ?? .null,
      "targetHostName": .string(targetHostName),
      "targetSessionId": .string(targetSessionId),
      "targetProjectPath": targetProjectPath.map(JSONValue.string) ?? .null,
      "targetProjectName": targetProjectName.map(JSONValue.string) ?? .null,
      "targetAgentId": .string(targetAgentId),
      "targetAgentName": .string(targetAgentName),
      "targetTitle": .string(targetTitle),
    ]
    if let targetHostPlatform { obj["targetHostPlatform"] = .string(targetHostPlatform) }
    if let promptPreview { obj["promptPreview"] = .string(promptPreview) }
    if let at { obj["at"] = .double(at) }
    return obj
  }
}

/// What waits for the user's answer in one session, in thread order: what its summary's
/// `permissionCount` counts.
public struct OpenRequests: Decodable, Sendable {
  /// The thread entries that wait, as `ThreadEntry(json:)` reads them.
  public var entries: [JSONObject]
  /// When each entry began to wait, in ms, by entry id; nil from older hosts.
  public var askedAt: [String: Double]?
  /// The workflow suggestions that wait for Start or Do it here; nil from older hosts.
  public var suggestions: [WorkflowSuggestion]?
  /// The session's last agent message when reported by the host; nil from older hosts.
  public var lastAgentMessage: String?
}

/// What ending a session's agent stops: its turn, what waits for the user's answer and what it
/// runs in the background, its sub-agents counted with it. Its terminals are not here.
public struct RunningWork: Codable, Hashable, Sendable, Identifiable {
  public var sessionId: String
  public var agentId: String
  public var title: String?
  public var turn: Bool
  /// Requests waiting for the user: approvals, questions, plan approvals and MCP requests.
  public var waiting: Int
  /// Background commands, by what the agent said they do or their command.
  public var commands: [String]
  /// Other background tasks, such as monitors.
  public var tasks: [String]
  /// Its sub-agents that run or wait for the user, by what they were started for.
  public var subagents: [String]
  /// Jobs that wake the session later, such as cron and loop wakeups.
  public var scheduled: Int
  /// The agent said work runs on in the background without naming it.
  public var unnamed: Bool

  public var id: String { sessionId }
}

/// What idle Claude Code sessions follow on the host now.
public struct IdleReleaseState: Codable, Hashable, Sendable {
  /// `plenty`, `tight`, `critical` or `unknown`, as the host last read the system's memory.
  public var memory: String
  /// Nil under Never.
  public var rule: Rule?
  /// Claude Code versions whose resumes lost the prompt cache twice in a row: their sessions keep
  /// their agent until the cache expires, unless memory is critical.
  public var fallback: [String]

  /// In minutes.
  public struct Rule: Codable, Hashable, Sendable {
    public var outOfView: Double
    public var inView: Double
    /// The most idle processes kept, the least recently used going first; nil for no limit.
    public var limit: Int?
    /// Memory is critical: every idle session lets its agent go at once.
    public var now: Bool
  }
}

/// Estimates of what the session's skills and MCP servers' definitions take of its context; nil
/// lists where the agent gives none.
public struct ContextEstimates: Codable, Hashable, Sendable {
  public struct Item: Codable, Hashable, Sendable {
    public var name: String
    public var tokens: Int?
  }

  public var skills: [Item]?
  public var mcpServers: [Item]?
}

extension HostClient {
  /// The sessions whose messages hold every word of `query`, each with its latest such message;
  /// empty for fewer than 2 characters. Hosts before 0.1.8 throw `unknown_method`.
  public func searchConversations(_ query: String) async throws -> ConversationSearch {
    try await call("sessions.search", ["query": .string(query)])
  }

  /// The messages of one session that hold every word of `query`, for finding in it; empty for
  /// fewer than 2 characters. Hosts before 0.1.9 throw `unknown_method`.
  public func find(_ sessionId: String, query: String) async throws -> SessionFind {
    try await call("sessions.find", ["sessionId": .string(sessionId), "query": .string(query)])
  }

  /// Titles the model wrote for the outline's messages that had none; empty while a summary of the
  /// session runs.
  public func outlineTitles(_ sessionId: String) async throws -> [OutlineTitle] {
    let result = try await channel.request("sessions.outlineTitles", ["sessionId": .string(sessionId)])
    return try (result["titles"] ?? []).decode()
  }

  /// What ending these sessions and their sub-sessions would stop, for the ones with any. Hosts
  /// before 0.1.3 throw `unknown_method`.
  public func runningWork(_ sessionIds: [String]) async throws -> [RunningWork] {
    let result = try await channel.request(
      "sessions.runningWork", ["sessionIds": .array(sessionIds.map(JSONValue.string))])
    return try (result["sessions"] ?? []).decode()
  }

  /// The memory state, the rule idle Claude Code sessions follow and any version in fallback.
  /// Hosts before 0.1.4 throw `unknown_method`.
  public func idleRelease() async throws -> IdleReleaseState { try await call("sessions.idleRelease") }

  /// Nil for an agent that gives no estimates. Hosts before 0.1.12 throw `unknown_method`.
  public func contextEstimates(_ sessionId: String) async throws -> ContextEstimates? {
    try await call("sessions.contextEstimates", ["sessionId": .string(sessionId)])
  }

  /// Detailed message outline including optional full body and send timestamps (`sessions.outline`).
  public func outlineDetailed(_ sessionId: String) async throws -> [DetailedOutlineEntry] {
    let result = try await channel.request("sessions.outline", ["sessionId": .string(sessionId)])
    return try (result["entries"] ?? []).decode()
  }

  /// Reads the native conversation branch tree inside a single session (`sessions.branches`).
  public func branches(_ sessionId: String) async throws -> SessionBranchesResult {
    try await call("sessions.branches", ["sessionId": .string(sessionId)])
  }

  /// Switches the session's active native branch (`sessions.switchBranch`).
  public func switchBranch(_ sessionId: String, branchId: String) async throws -> SessionBranchesResult {
    try await call("sessions.switchBranch", ["sessionId": .string(sessionId), "branchId": .string(branchId)])
  }

  /// Forks a session up to an optional reply entry, choosing a new or shared worktree (`sessions.fork`).
  public func forkSession(
    _ sessionId: String, entryId: String? = nil, worktree: ForkWorktreeMode? = nil
  ) async throws -> SessionSummary {
    var params: JSONObject = ["sessionId": .string(sessionId)]
    if let entryId { params["entryId"] = .string(entryId) }
    if let worktree { params["worktree"] = .string(worktree.rawValue) }
    return try await call("sessions.fork", .object(params))
  }

  /// Cancels a scheduled auto-continue after a rate limit resets (`sessions.cancelContinue`).
  public func cancelContinue(_ sessionId: String) async throws {
    try await send("sessions.cancelContinue", ["sessionId": .string(sessionId)])
  }

  /// Schedules automatic continuation once a stopped session's quota resets (`sessions.planContinue`).
  public func planContinue(_ sessionId: String) async throws {
    try await send("sessions.planContinue", ["sessionId": .string(sessionId)])
  }

  /// Reads `lastTurn.continuesAt` for a rate-limited session directly from `sessions.list` JSON.
  public func sessionContinuesAt(_ sessionId: String) async throws -> Double? {
    let raw = try await channel.request("sessions.list", .null)
    guard case .array(let items) = raw else { return nil }
    for item in items where item["id"]?.stringValue == sessionId {
      return item["lastTurn"]?["continuesAt"]?.numberValue
    }
    return nil
  }

  /// Lists agents on this host eligible for manual task delegation (`sessions.delegateAgents`).
  public func delegateAgents(_ sessionId: String) async throws -> DelegateAgentsResult {
    try await call("sessions.delegateAgents", ["sessionId": .string(sessionId)])
  }

  /// Sends the latest turn's message again, attachments and all, where that turn ended with an
  /// empty reply; `entryId` is its `turn_end`. `requestId` is as in `prompt`. Older hosts throw
  /// `unknown_method`.
  public func retryEmpty(_ sessionId: String, entryId: String, language: String, requestId: String) async throws {
    try await send(
      "sessions.retryEmpty",
      [
        "sessionId": .string(sessionId), "entryId": .string(entryId), "language": .string(language),
        "requestId": .string(requestId),
      ])
  }

  /// Spawns a delegated child session under `sessionId` on the same host (`sessions.delegate`).
  public func delegate(
    _ sessionId: String, agentId: String, content: [UserContent], mode: String? = nil,
    title: String? = nil, language: String? = nil, requestId: String? = nil
  ) async throws -> SessionSummary {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "agentId": .string(agentId),
      "content": try JSONValue(encoding: content),
    ]
    if let mode { params["mode"] = .string(mode) }
    if let title { params["title"] = .string(title) }
    if let language { params["language"] = .string(language) }
    if let requestId { params["requestId"] = .string(requestId) }
    return try await call("sessions.delegate", .object(params))
  }

  /// Records a cross-host delegation notice or report in the origin session (`sessions.recordRemoteDelegation`).
  @discardableResult
  public func recordRemoteDelegation(_ record: RemoteDelegationRecord) async throws -> String? {
    let result = try await channel.request("sessions.recordRemoteDelegation", .object(record.json))
    return result["entryId"]?.stringValue
  }
}
