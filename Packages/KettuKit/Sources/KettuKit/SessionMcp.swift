import Foundation

// A session's MCP servers as the agent host hands them to its agent (`SessionMcpServer` in its
// `mcp-insight`), and an agent's card that adds or switches a library server (`McpChangeEntry` in
// its `thread`), with the calls a device makes on them.

/// A server's state as the host knows it, without asking the server.
public enum McpRunState: Hashable, Sendable, Decodable {
  case running(instances: Int)
  case idle
  case starting
  case needsSignIn
  /// The agent runs it itself, so Kettu neither starts it nor sees it.
  case byAgent
  case error(reason: String)
  /// A state a newer host reports.
  case other

  enum CodingKeys: String, CodingKey { case state, instances, reason }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .state) {
    case "running": self = .running(instances: try c.decodeIfPresent(Int.self, forKey: .instances) ?? 1)
    case "idle": self = .idle
    case "starting": self = .starting
    case "needs-sign-in": self = .needsSignIn
    case "by-agent": self = .byAgent
    case "error": self = .error(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
    default: self = .other
    }
  }
}

/// One server a session's agent was handed, as Session info lists it.
public struct SessionMcpServer: Decodable, Hashable, Sendable, Identifiable {
  public var serverId: String
  public var name: String
  public var title: String
  /// A remote server's address, whose site's icon stands for it; nil for a command.
  public var site: String?
  public var state: McpRunState
  /// Its tools agents get, once it has listed them.
  public var tools: Int?
  /// What its tools take of the context each turn, once it has listed them.
  public var tokens: Int?
  /// Turned off for this session only.
  public var off: Bool
  /// Kettu runs it for this session, so it can be turned off and reconnected here.
  public var routed: Bool
  /// One of the session folder's own servers the user allowed on its card; it has no server page.
  public var project: Bool
  /// For a folder's server, its tools that changed since accepted.
  public var changes: McpToolChanges?

  public var id: String { serverId }

  enum CodingKeys: String, CodingKey {
    case serverId, name, title, site, state, tools, tokens, off, routed, project, changes
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    serverId = try c.decode(String.self, forKey: .serverId)
    name = try c.decode(String.self, forKey: .name)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? name
    site = try c.decodeIfPresent(String.self, forKey: .site)
    state = (try? c.decode(McpRunState.self, forKey: .state)) ?? .other
    tools = try c.decodeIfPresent(Int.self, forKey: .tools)
    tokens = try c.decodeIfPresent(Int.self, forKey: .tokens)
    off = try c.decodeIfPresent(Bool.self, forKey: .off) ?? false
    routed = try c.decodeIfPresent(Bool.self, forKey: .routed) ?? false
    project = try c.decodeIfPresent(Bool.self, forKey: .project) ?? false
    changes = try? c.decodeIfPresent(McpToolChanges.self, forKey: .changes)
  }

  public init(
    serverId: String, name: String, title: String, site: String? = nil, state: McpRunState, tools: Int? = nil,
    tokens: Int? = nil, off: Bool = false, routed: Bool = true, project: Bool = false, changes: McpToolChanges? = nil
  ) {
    self.serverId = serverId
    self.name = name
    self.title = title
    self.site = site
    self.state = state
    self.tools = tools
    self.tokens = tokens
    self.off = off
    self.routed = routed
    self.project = project
    self.changes = changes
  }

  /// A folder's server whose tools wait for the user, reviewed from Session info since it has no
  /// server page.
  public var heldChanges: McpToolChanges? {
    guard project, let changes, changes.holds else { return nil }
    return changes
  }
}

/// What a session's server can be asked to do here.
public enum SessionMcpAction: String, Sendable { case reconnect, off, on }

/// An agent's addition of a server to Kettu's MCP library, or its switches of library servers: a
/// card while it waits for the user, then the line it leaves. Every one asks, in Full access too.
public struct McpChangeEntry: Decodable, Hashable, Sendable {
  public enum Action: String, Decodable, Hashable, Sendable { case add, `switch` }

  /// An environment variable or header of the server, by its name; a value is never sent.
  public struct Value: Decodable, Hashable, Sendable {
    public enum State: String, Decodable, Hashable, Sendable {
      case reference, unset, fixed

      public init(from decoder: any Decoder) throws {
        try self.init(lenient: decoder, or: .fixed)
      }
    }
    public var name: String
    public var state: State
    /// The reference to the environment, such as `${GITHUB_TOKEN}`.
    public var reference: String?
  }

  /// The server an agent adds, as its card shows it.
  public struct Server: Decodable, Hashable, Sendable {
    public var serverId: String
    public var name: String
    public var title: String
    /// `stdio` for a command, `http` for a remote server.
    public var type: String
    /// A remote server's transport, `streamable-http` or `sse`; nil for a command.
    public var transport: String?
    /// The program and its arguments, or the address, with what reads as a key masked.
    public var target: String
    /// Kettu signs in with OAuth; nil when the address could not be asked.
    public var oauth: Bool?
    public var values: [Value]
    /// The agents it goes to; nil for every agent.
    public var agents: [String]?

    enum CodingKeys: String, CodingKey { case serverId, name, title, type, transport, target, oauth, values, agents }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      serverId = try c.decode(String.self, forKey: .serverId)
      name = try c.decode(String.self, forKey: .name)
      title = try c.decode(String.self, forKey: .title)
      type = try c.decode(String.self, forKey: .type)
      transport = try c.decodeIfPresent(String.self, forKey: .transport)
      target = try c.decode(String.self, forKey: .target)
      oauth = try c.decodeIfPresent(Bool.self, forKey: .oauth)
      values = try c.decode([Value].self, forKey: .values)
      // `"all"` or a list of agent ids.
      agents = try? c.decode([String].self, forKey: .agents)
    }

    public var remote: Bool { type == "http" }
  }

  /// What one switch is for.
  public enum Target: Hashable, Sendable, Decodable {
    case server
    case agent(String)
    case project(String)
    case tool(String)

    enum CodingKeys: String, CodingKey { case kind, agentId, path, tool }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      switch try c.decode(String.self, forKey: .kind) {
      case "server": self = .server
      case "agent": self = .agent(try c.decode(String.self, forKey: .agentId))
      case "project": self = .project(try c.decode(String.self, forKey: .path))
      case "tool": self = .tool(try c.decode(String.self, forKey: .tool))
      default: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown target")
      }
    }
  }

  /// One switch the agent asks to turn, with the server's title.
  public struct Switch: Decodable, Hashable, Sendable {
    public var serverId: String
    public var title: String
    public var target: Target
    public var from: Bool
    public var to: Bool
  }

  /// What the check after an addition found.
  public enum Check: Hashable, Sendable {
    case connected(tools: Int)
    case needsSignIn
    case projectOnly
    case error(reason: String)
  }

  /// What became of it: done (a switch later undone, or changed again since, which takes its Undo
  /// away; an addition with what its check found once that ends), not done for Don't, no answer in
  /// time or the turn ending first, or refused when it was applied.
  public enum Outcome: Hashable, Sendable {
    case done(check: Check?, undone: Bool, stale: Bool)
    case declined, expired, ended
    case failed(message: String)
  }

  /// What a client may answer.
  public enum Decision: String, Sendable { case confirm, decline }

  public var id: String
  public var action: Action
  /// For an addition, the server.
  public var server: Server?
  /// For switches, each switch, made all together or not at all.
  public var items: [Switch]
  /// The switches were made and can be put back.
  public var undoable: Bool
  /// When an unanswered card counts as declined, in the host's milliseconds.
  public var expiresAt: Double
  /// Nil while it waits.
  public var outcome: Outcome?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?

  enum CodingKeys: String, CodingKey { case id, action, server, items, restore, expiresAt, outcome, device }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    action = try c.decode(Action.self, forKey: .action)
    server = try c.decodeIfPresent(Server.self, forKey: .server)
    items = try c.decode([Switch].self, forKey: .items)
    if case .array(let restore)? = try c.decodeIfPresent(JSONValue.self, forKey: .restore) {
      undoable = !restore.isEmpty
    } else {
      undoable = false
    }
    expiresAt = try c.decode(Double.self, forKey: .expiresAt)
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    guard let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null else { return }
    switch raw["kind"]?.stringValue {
    case "done":
      outcome = .done(
        check: try raw["check"].flatMap { $0 == .null ? nil : $0 }.map(Self.check),
        undone: raw["undone"] == .bool(true), stale: raw["stale"] == .bool(true))
    case "declined": outcome = .declined
    case "expired": outcome = .expired
    case "ended": outcome = .ended
    case "failed": outcome = .failed(message: raw["message"]?.stringValue ?? "")
    default:
      // An outcome this version does not know leaves the entry to the host-only card.
      throw DecodingError.dataCorruptedError(forKey: .outcome, in: c, debugDescription: "Unknown outcome")
    }
  }

  private static func check(_ raw: JSONValue) throws -> Check {
    switch raw["state"]?.stringValue {
    case "connected": return .connected(tools: raw["tools"]?.intValue ?? 0)
    case "needs-sign-in": return .needsSignIn
    case "project-only": return .projectOnly
    case "error": return .error(reason: raw["reason"]?.stringValue ?? "")
    default: throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Unknown check"))
    }
  }

  /// Turns servers on rather than off: every switch goes on.
  public var turnsOn: Bool { items.allSatisfy(\.to) }

  /// Undo still applies: the switches were made, not undone, and nothing changed them since.
  public var canUndo: Bool {
    guard action == .switch, undoable, case .done(_, let undone, let stale)? = outcome else { return false }
    return !undone && !stale
  }
}

extension HostClient {
  /// The library servers the session's agent was handed, with their state.
  public func sessionMcpServers(_ sessionId: String) async throws -> [SessionMcpServer] {
    try await call("sessions.mcpServers", ["sessionId": .string(sessionId)])
  }

  /// Reconnects one of the session's servers, or turns it off or on for this session alone.
  public func sessionMcpServer(_ sessionId: String, serverId: String, action: SessionMcpAction) async throws {
    try await send(
      "sessions.mcpServer",
      ["sessionId": .string(sessionId), "serverId": .string(serverId), "action": .string(action.rawValue)])
  }

  /// Use now: the agent lets go of the session between turns, so its next attach has the
  /// library's servers as they are.
  public func applyMcp(_ sessionId: String) async throws {
    try await send("sessions.applyMcp", ["sessionId": .string(sessionId)])
  }

  /// Answers an agent's card that adds or switches a library server; the first answer counts.
  public func answerMcpChange(_ sessionId: String, entryId: String, decision: McpChangeEntry.Decision) async throws {
    try await send(
      "market.answerMcpChange",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(decision.rawValue)])
  }

  /// Puts back what an agent's switches did, unless one changed since.
  public func undoMcpChange(_ sessionId: String, entryId: String) async throws {
    try await send("market.undoMcpChange", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }
}
