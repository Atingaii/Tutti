import Foundation

// Harness-agnostic Swarm collaboration models matching `src/shared/swarm.ts`.

public enum SwarmMemberRole: String, Codable, Hashable, Sendable {
  case coordinator, worker, verifier, monitor

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SwarmMemberRole(rawValue: raw) ?? .worker
  }
}

public enum SwarmMemberState: String, Codable, Hashable, Sendable {
  case working, waiting, stopped, killed

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SwarmMemberState(rawValue: raw) ?? .waiting
  }
}

public enum SwarmWorkspaceMode: String, Codable, Hashable, Sendable {
  case inherit, share, branch

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SwarmWorkspaceMode(rawValue: raw) ?? .inherit
  }
}

public enum SwarmPostKind: String, Codable, Hashable, Sendable {
  case brief, done, stall, normal

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SwarmPostKind(rawValue: raw) ?? .normal
  }
}

public enum SwarmStatus: String, Codable, Hashable, Sendable {
  case active, idle, done

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SwarmStatus(rawValue: raw) ?? .idle
  }
}

public enum SwarmSource: String, Codable, Hashable, Sendable {
  case disk
  case acpFallback = "acp_fallback"

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SwarmSource(rawValue: raw) ?? .disk
  }
}

public struct SwarmMember: Codable, Hashable, Sendable, Identifiable {
  public var name: String
  public var conversationId: String
  public var sessionId: String?
  public var role: SwarmMemberRole
  public var state: SwarmMemberState
  public var quotaPaused: Bool?
  public var model: String?
  public var workspaceMode: SwarmWorkspaceMode
  public var channels: [String]
  public var lastReadSeq: Int
  public var lastPostSeq: Int
  public var summary: String?

  public var id: String { name }

  public init(
    name: String, conversationId: String = "", sessionId: String? = nil, role: SwarmMemberRole = .worker,
    state: SwarmMemberState = .waiting, quotaPaused: Bool? = nil, model: String? = nil,
    workspaceMode: SwarmWorkspaceMode = .inherit, channels: [String] = [], lastReadSeq: Int = 0,
    lastPostSeq: Int = 0, summary: String? = nil
  ) {
    self.name = name
    self.conversationId = conversationId
    self.sessionId = sessionId
    self.role = role
    self.state = state
    self.quotaPaused = quotaPaused
    self.model = model
    self.workspaceMode = workspaceMode
    self.channels = channels
    self.lastReadSeq = lastReadSeq
    self.lastPostSeq = lastPostSeq
    self.summary = summary
  }

  private enum CodingKeys: String, CodingKey {
    case name, conversationId, sessionId, role, state, quotaPaused, model, workspaceMode, workspace, channels,
      lastReadSeq, lastPostSeq, summary
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decode(String.self, forKey: .name)
    conversationId = try c.decodeIfPresent(String.self, forKey: .conversationId) ?? ""
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    role = try c.decodeIfPresent(SwarmMemberRole.self, forKey: .role) ?? .worker
    state = try c.decodeIfPresent(SwarmMemberState.self, forKey: .state) ?? .waiting
    quotaPaused = try c.decodeIfPresent(Bool.self, forKey: .quotaPaused)
    model = try c.decodeIfPresent(String.self, forKey: .model)
    workspaceMode =
      try c.decodeIfPresent(SwarmWorkspaceMode.self, forKey: .workspaceMode)
      ?? c.decodeIfPresent(SwarmWorkspaceMode.self, forKey: .workspace)
      ?? .inherit
    channels = try c.decodeIfPresent([String].self, forKey: .channels) ?? []
    lastReadSeq = try c.decodeIfPresent(Int.self, forKey: .lastReadSeq) ?? 0
    lastPostSeq = try c.decodeIfPresent(Int.self, forKey: .lastPostSeq) ?? 0
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(name, forKey: .name)
    try c.encode(conversationId, forKey: .conversationId)
    try c.encodeIfPresent(sessionId, forKey: .sessionId)
    try c.encode(role, forKey: .role)
    try c.encode(state, forKey: .state)
    try c.encodeIfPresent(quotaPaused, forKey: .quotaPaused)
    try c.encodeIfPresent(model, forKey: .model)
    try c.encode(workspaceMode, forKey: .workspaceMode)
    try c.encode(channels, forKey: .channels)
    try c.encode(lastReadSeq, forKey: .lastReadSeq)
    try c.encode(lastPostSeq, forKey: .lastPostSeq)
    try c.encodeIfPresent(summary, forKey: .summary)
  }
}

public struct SwarmPost: Codable, Hashable, Sendable, Identifiable {
  public var seq: Int
  public var agent: String
  public var text: String
  public var time: String
  public var kind: SwarmPostKind
  public var channel: String
  public var mentions: [String]
  public var refs: [Int]

  public var id: Int { seq }

  public init(
    seq: Int, agent: String, text: String, time: String, kind: SwarmPostKind = .normal,
    channel: String = "general", mentions: [String] = [], refs: [Int] = []
  ) {
    self.seq = seq
    self.agent = agent
    self.text = text
    self.time = time
    self.kind = kind
    self.channel = channel
    self.mentions = mentions
    self.refs = refs
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    seq = try c.decode(Int.self, forKey: .seq)
    agent = try c.decodeIfPresent(String.self, forKey: .agent) ?? ""
    text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
    time = try c.decodeIfPresent(String.self, forKey: .time) ?? ""
    kind = try c.decodeIfPresent(SwarmPostKind.self, forKey: .kind) ?? .normal
    channel = try c.decodeIfPresent(String.self, forKey: .channel) ?? "general"
    mentions = try c.decodeIfPresent([String].self, forKey: .mentions) ?? []
    refs = try c.decodeIfPresent([Int].self, forKey: .refs) ?? []
  }

  /// Single-line preview matching `formatPostPreview` in `src/shared/swarm.ts`.
  public var preview: String {
    let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if collapsed.count <= 120 { return collapsed }
    return String(collapsed.prefix(120)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
  }
}

public struct SwarmWorkstream: Codable, Hashable, Sendable, Identifiable {
  public enum Status: String, Codable, Hashable, Sendable {
    case pending, active, done

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = Status(rawValue: raw) ?? .pending
    }
  }

  public var id: String
  public var title: String
  public var goal: String?
  public var members: [String]
  public var doneCount: Int
  public var totalCount: Int
  public var status: Status

  public init(
    id: String, title: String, goal: String? = nil, members: [String] = [], doneCount: Int = 0, totalCount: Int = 0,
    status: Status = .pending
  ) {
    self.id = id
    self.title = title
    self.goal = goal
    self.members = members
    self.doneCount = doneCount
    self.totalCount = totalCount
    self.status = status
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    goal = try c.decodeIfPresent(String.self, forKey: .goal)
    members = try c.decodeIfPresent([String].self, forKey: .members) ?? []
    doneCount = try c.decodeIfPresent(Int.self, forKey: .doneCount) ?? 0
    totalCount = try c.decodeIfPresent(Int.self, forKey: .totalCount) ?? 0
    status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .pending
  }
}

public struct SwarmOverview: Codable, Hashable, Sendable {
  public var goal: String?
  public var doneCount: Int
  public var totalCount: Int
  public var streams: [SwarmWorkstream]

  private enum CodingKeys: String, CodingKey {
    case goal, doneCount, totalCount, streams, workstreams
  }

  public init(goal: String? = nil, doneCount: Int = 0, totalCount: Int = 0, streams: [SwarmWorkstream] = []) {
    self.goal = goal
    self.doneCount = doneCount
    self.totalCount = totalCount
    self.streams = streams
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    goal = try c.decodeIfPresent(String.self, forKey: .goal)
    doneCount = try c.decodeIfPresent(Int.self, forKey: .doneCount) ?? 0
    totalCount = try c.decodeIfPresent(Int.self, forKey: .totalCount) ?? 0
    streams =
      try c.decodeIfPresent([SwarmWorkstream].self, forKey: .streams)
      ?? c.decodeIfPresent([SwarmWorkstream].self, forKey: .workstreams)
      ?? []
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encodeIfPresent(goal, forKey: .goal)
    try c.encode(doneCount, forKey: .doneCount)
    try c.encode(totalCount, forKey: .totalCount)
    try c.encode(streams, forKey: .streams)
  }

  public var progress: Double {
    guard totalCount > 0 else { return 0 }
    return min(1, max(0, Double(doneCount) / Double(totalCount)))
  }
}

public struct SwarmSnapshot: Codable, Hashable, Sendable {
  public var swarmId: String
  public var title: String
  public var status: SwarmStatus
  public var createdAt: String?
  public var source: SwarmSource
  public var members: [SwarmMember]
  public var posts: [SwarmPost]
  public var channels: [String]
  public var overview: SwarmOverview

  private enum CodingKeys: String, CodingKey {
    case swarmId, id, title, status, createdAt, source, members, posts, channels, overview
  }

  public init(
    swarmId: String, title: String, status: SwarmStatus = .active, createdAt: String? = nil,
    source: SwarmSource = .disk, members: [SwarmMember] = [], posts: [SwarmPost] = [],
    channels: [String] = [], overview: SwarmOverview = SwarmOverview()
  ) {
    self.swarmId = swarmId
    self.title = title
    self.status = status
    self.createdAt = createdAt
    self.source = source
    self.members = members
    self.posts = posts
    self.channels = channels
    self.overview = overview
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    swarmId =
      try c.decodeIfPresent(String.self, forKey: .swarmId)
      ?? c.decodeIfPresent(String.self, forKey: .id)
      ?? ""
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    status = try c.decodeIfPresent(SwarmStatus.self, forKey: .status) ?? .active
    createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
    source = try c.decodeIfPresent(SwarmSource.self, forKey: .source) ?? .disk
    members = try c.decodeIfPresent([SwarmMember].self, forKey: .members) ?? []
    posts = try c.decodeIfPresent([SwarmPost].self, forKey: .posts) ?? []
    channels = try c.decodeIfPresent([String].self, forKey: .channels) ?? []
    overview = try c.decodeIfPresent(SwarmOverview.self, forKey: .overview) ?? SwarmOverview()
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(swarmId, forKey: .swarmId)
    try c.encode(title, forKey: .title)
    try c.encode(status, forKey: .status)
    try c.encodeIfPresent(createdAt, forKey: .createdAt)
    try c.encode(source, forKey: .source)
    try c.encode(members, forKey: .members)
    try c.encode(posts, forKey: .posts)
    try c.encode(channels, forKey: .channels)
    try c.encode(overview, forKey: .overview)
  }

  public var activeMembers: [SwarmMember] { members.filter { $0.state == .working } }
  public var liveMembers: [SwarmMember] { members.filter { $0.state != .killed } }
  public var workerMembers: [SwarmMember] {
    members.filter { $0.role != .coordinator && $0.state != .killed }
  }
  public var activeCount: Int { members.filter { $0.state == .working }.count }
  public var latestPost: SwarmPost? { posts.max { $0.seq < $1.seq } }

  /// Lightweight summary matching `deriveSwarmBadgeSummary` in `src/shared/swarm.ts`.
  public func badgeSummary(waitingApprovalCount: Int = 0) -> SwarmBadgeSummary {
    let live = liveMembers
    let latest = latestPost.map {
      SwarmBadgeSummary.LatestPost(seq: $0.seq, agent: $0.agent, preview: $0.preview)
    }
    return SwarmBadgeSummary(
      title: title,
      activeCount: live.count { $0.state == .working },
      totalCount: live.count,
      postCount: posts.count,
      waitingApprovalCount: max(0, waitingApprovalCount),
      latestPost: latest)
  }

  /// Extracts a `SwarmSnapshot` from a raw `session.patch` or `sessions.snapshot` event JSON.
  public static func fromEvent(_ json: JSONValue, sessionId: String) -> SwarmSnapshot? {
    if json["type"]?.stringValue == "session.patch",
      json["sessionId"]?.stringValue == sessionId,
      case .array(let patches) = json["patches"]
    {
      for patch in patches.reversed() {
        if patch["op"]?.stringValue == "session",
          let swarm = patch["session"]?["swarm"],
          swarm != .null,
          let decoded = try? swarm.decode(as: SwarmSnapshot.self)
        {
          return decoded
        }
      }
    }
    return nil
  }
}

public struct SwarmBadgeSummary: Codable, Hashable, Sendable {
  public struct LatestPost: Codable, Hashable, Sendable {
    public var seq: Int
    public var agent: String
    public var preview: String

    public init(seq: Int, agent: String, preview: String) {
      self.seq = seq
      self.agent = agent
      self.preview = preview
    }
  }

  public var title: String
  public var activeCount: Int
  public var totalCount: Int
  public var postCount: Int
  public var waitingApprovalCount: Int
  public var latestPost: LatestPost?

  public init(
    title: String, activeCount: Int, totalCount: Int, postCount: Int, waitingApprovalCount: Int = 0,
    latestPost: LatestPost? = nil
  ) {
    self.title = title
    self.activeCount = activeCount
    self.totalCount = totalCount
    self.postCount = postCount
    self.waitingApprovalCount = waitingApprovalCount
    self.latestPost = latestPost
  }
}

public struct SwarmMemberInfo: Codable, Hashable, Sendable {
  public var coordinatorSessionId: String
  public var name: String
  public var role: SwarmMemberRole
  public var model: String?
  public var workspaceMode: SwarmWorkspaceMode
  public var killed: Bool
  public var directPromptable: Bool

  public init(
    coordinatorSessionId: String, name: String, role: SwarmMemberRole, model: String? = nil,
    workspaceMode: SwarmWorkspaceMode = .inherit, killed: Bool = false, directPromptable: Bool = true
  ) {
    self.coordinatorSessionId = coordinatorSessionId
    self.name = name
    self.role = role
    self.model = model
    self.workspaceMode = workspaceMode
    self.killed = killed
    self.directPromptable = directPromptable
  }
}
