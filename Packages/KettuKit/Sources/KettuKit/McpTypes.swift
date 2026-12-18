import Foundation

// Kettu's own MCP library as the host runs it (`src/shared/mcp-discovery.ts`, `mcp-insight.ts`,
// `mcp-terminal.ts` and `marketplace.ts`): what discovery found in the agents' and apps' files, the
// state, tools, calls and logs of each server, and the terminal takeover. No shape here holds a
// key's value, a call's arguments or what it returned.

// MARK: Where a server came from

/// A configuration file an agent, an app or a project keeps MCP servers in.
public struct McpConfigSource: Hashable, Sendable, Codable {
  public var path: String
  public var agentId: String?
  public var app: String?
  public var project: String?
  public var entryName: String?

  public init(path: String, agentId: String? = nil, app: String? = nil, project: String? = nil) {
    self.path = path
    self.agentId = agentId
    self.app = app
    self.project = project
  }
}

/// One file's entry of a server discovery found; `keys` names the values written into it.
public struct McpDiscoverySource: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var name: String
  public var path: String
  public var agentId: String?
  public var app: String?
  public var project: String?
  public var keys: [String]
  public var spec: McpSpec?
  /// Kettu already keeps this file's entry.
  public var imported: Bool?

  public init(
    id: String, name: String, path: String, agentId: String? = nil, app: String? = nil, keys: [String] = [],
    spec: McpSpec? = nil, imported: Bool? = nil
  ) {
    self.id = id
    self.name = name
    self.path = path
    self.agentId = agentId
    self.app = app
    self.keys = keys
    self.spec = spec
    self.imported = imported
  }
}

/// A file discovery could not read, which still counts.
public struct McpDiscoveryFileError: Hashable, Sendable, Codable {
  public var source: McpConfigSource
  /// permission, not-file, too-large, invalid-json, invalid-toml, invalid-yaml, invalid-server or
  /// unreadable.
  public var reason: String
  public var line: Int?
}

/// One server found in the agents' and apps' files, the same server's entries merged.
public struct McpDiscoveryRow: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var name: String
  public var spec: McpSpec
  public var sources: [McpDiscoverySource]
  /// The keys whose values differ between its files; only their names.
  public var differentKeys: [String]
  /// The ids of the library servers it already is.
  public var existing: [String]
  /// Its name is taken in the library by another server.
  public var nameConflict: Bool
  public var isNew: Bool

  public init(
    id: String, name: String, spec: McpSpec, sources: [McpDiscoverySource], differentKeys: [String] = [],
    existing: [String] = [], nameConflict: Bool = false, isNew: Bool = false
  ) {
    self.id = id
    self.name = name
    self.spec = spec
    self.sources = sources
    self.differentKeys = differentKeys
    self.existing = existing
    self.nameConflict = nameConflict
    self.isNew = isNew
  }

  /// Found elsewhere lists it: not in Kettu yet, or kept from one file while another file's
  /// different keys are not.
  public var listedAsFound: Bool {
    existing.isEmpty || (!differentKeys.isEmpty && sources.contains { $0.imported != true })
  }
}

public struct McpDiscovery: Hashable, Sendable, Codable {
  public var servers: [McpDiscoveryRow]
  public var errors: [McpDiscoveryFileError]
  /// The notice's id while there is one to show, for dismissing it.
  public var notice: String?

  public init(servers: [McpDiscoveryRow], errors: [McpDiscoveryFileError] = [], notice: String? = nil) {
    self.servers = servers
    self.errors = errors
    self.notice = notice
  }
}

/// What the host imports or adds for one server.
public struct McpImportChoice: Hashable, Sendable, Codable {
  public var id: String
  /// The file whose values it takes, when files differ.
  public var sourceId: String?
  public var name: String
  public var agents: MarketAgents
  /// A copy beside a server Kettu keeps already.
  public var another: Bool?

  public init(id: String, sourceId: String? = nil, name: String, agents: MarketAgents, another: Bool? = nil) {
    self.id = id
    self.sourceId = sourceId
    self.name = name
    self.agents = agents
    self.another = another
  }
}

// MARK: Checks

/// What the last check of a server found, step by step.
public enum McpCheck: Hashable, Sendable, Decodable {
  case checking
  /// Each step's time in milliseconds.
  case connected(tools: Int, startMs: Double, initializeMs: Double, toolsMs: Double)
  case needsSignIn
  case projectOnly
  /// `reason`: command-not-found, exited, timeout, http, cannot-connect or missing-variable;
  /// `step`: start, initialize or tools.
  case error(reason: String, step: String?, seconds: Double?, status: Int?, detail: String?)

  private enum Keys: String, CodingKey {
    case state, tools, startMs, initializeMs, toolsMs, reason, step, seconds, status, detail
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .state) {
    case "checking": self = .checking
    case "connected":
      self = .connected(
        tools: try c.decode(Int.self, forKey: .tools), startMs: try c.decode(Double.self, forKey: .startMs),
        initializeMs: try c.decode(Double.self, forKey: .initializeMs),
        toolsMs: try c.decode(Double.self, forKey: .toolsMs))
    case "needs-sign-in": self = .needsSignIn
    case "project-only": self = .projectOnly
    default:
      self = .error(
        reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "exited",
        step: try c.decodeIfPresent(String.self, forKey: .step),
        seconds: try c.decodeIfPresent(Double.self, forKey: .seconds),
        status: try c.decodeIfPresent(Int.self, forKey: .status),
        detail: try c.decodeIfPresent(String.self, forKey: .detail))
    }
  }

  /// The state a library row shows, as the desktop picks it from the check and the sign-in: a
  /// remote server with OAuth that is not connected needs signing in unless its check failed.
  public static func shown(check: McpCheck?, oauth: Bool, connection: MarketConnection?) -> McpCheck? {
    if check == .checking { return check }
    if check == .needsSignIn, case .connected? = connection { return nil }
    if oauth, let connection {
      if case .connected = connection { return check }
      if case .error? = check { return check }
      return .needsSignIn
    }
    return check
  }
}

// MARK: How a server runs and who gets it

/// Which projects a server goes to; none means every project.
public struct McpProjects: Hashable, Sendable, Codable {
  /// `only` or `except`.
  public var mode: String
  public var paths: [String]

  public init(mode: String, paths: [String]) {
    self.mode = mode
    self.paths = paths
  }
}

/// How Kettu runs a server; a field left out is its default.
public struct McpRun: Hashable, Sendable, Codable {
  /// session, folder, all or agent.
  public var mode: String?
  public var idleMinutes: Int?
  public var startSeconds: Int?

  public init(mode: String? = nil, idleMinutes: Int? = nil, startSeconds: Int? = nil) {
    self.mode = mode
    self.idleMinutes = idleMinutes
    self.startSeconds = startSeconds
  }

  public static let modes = ["session", "folder", "all", "agent"]
  public static let defaultMode = "session"
  public static let defaultIdleMinutes = 10
  public static let defaultStartSeconds = 30

  /// The run with each default dropped, as the desktop writes it; nil once nothing is left.
  public var trimmed: McpRun? {
    var out = self
    if out.mode == Self.defaultMode { out.mode = nil }
    if out.idleMinutes == Self.defaultIdleMinutes { out.idleMinutes = nil }
    if out.startSeconds == Self.defaultStartSeconds { out.startSeconds = nil }
    return out == McpRun() ? nil : out
  }
}

extension MarketServer {
  private func restField<T: Decodable>(_ key: String) -> T? { try? rest[key]?.decode(as: T.self) }

  private mutating func setRest<T: Encodable>(_ key: String, _ value: T?) {
    rest[key] = value.flatMap { try? JSONValue(encoding: $0) }
  }

  public var run: McpRun? {
    get { restField("run") }
    set { setRest("run", newValue?.trimmed) }
  }

  public var toolsOff: [String] {
    get { restField("toolsOff") ?? [] }
    set { setRest("toolsOff", newValue.isEmpty ? nil : newValue) }
  }

  public var projects: McpProjects? {
    get { restField("projects") }
    set { setRest("projects", newValue) }
  }

  public var importedFrom: [McpConfigSource] { restField("importedFrom") ?? [] }

  public var runMode: String { run?.mode ?? McpRun.defaultMode }
  public var idleMinutes: Int { run?.idleMinutes ?? McpRun.defaultIdleMinutes }
  /// How long it has to start: a remote server's default is 60 s.
  public var startSeconds: Int { run?.startSeconds ?? (spec.isRemote ? 60 : McpRun.defaultStartSeconds) }
}

/// 单个 MCP 服务器“同时在终端中使用”开关（D5）的状态计算与切换动作，与桌面端 `mcp-server-page.tsx` 保持一致。
public enum McpServerTerminalToggle {
  /// 切换开关后应执行的动作。
  public enum Action: Equatable, Sendable {
    /// 已开启终端接管时，仅更新当前服务器的 `terminal` 字段。
    case updateServer(terminal: Bool)
    /// 尚未开启任何终端接管且用户打开开关时，按需先清除单服排除标志并跳转至终端接管管理页。
    case openTerminalManagement(clearExclusion: Bool)
    /// 无需动作（尚未开启任何终端接管且目标值为关闭）。
    case none
  }

  /// 当前开关的勾选态：至少有一个终端接管已开启，且本服务器未显式设为 `false`。
  public static func isOn(server: MarketServer, hasTakeover: Bool) -> Bool {
    hasTakeover && server.terminal != false
  }

  /// 根据当前接管状态、服务器原状态与目标值，返回下一步动作。
  public static func action(for server: MarketServer, hasTakeover: Bool, next: Bool) -> Action {
    guard hasTakeover else {
      guard next else { return .none }
      return .openTerminalManagement(clearExclusion: server.terminal == false)
    }
    return .updateServer(terminal: next)
  }
}

// MARK: Insight

/// One tool of a server as it listed it last.
public struct McpToolInfo: Hashable, Sendable, Codable, Identifiable {
  public var name: String
  public var summary: String
  /// Its definition's size as JSON, in bytes.
  public var bytes: Int
  /// read-only, changes or deletes.
  public var tags: [String]
  public var off: Bool
  /// added or changed, since the user accepted its definition.
  public var change: String?
  /// Kept from agents until the change is accepted.
  public var held: Bool?

  public var id: String { name }
  public var isHeld: Bool { held == true }
}

public struct McpAgentCost: Hashable, Sendable, Codable {
  public var agentId: String
  /// full, names or gateway.
  public var carry: String
  public var tokens: Int

  public init(agentId: String, carry: String, tokens: Int) {
    self.agentId = agentId
    self.carry = carry
    self.tokens = tokens
  }
}

/// A library server's tools and what each agent carries of it. Its run state is left out: the
/// pages show the state of its last check, as the desktop does.
public struct McpServerInsight: Hashable, Sendable, Decodable {
  public var serverId: String
  /// Nil until it listed its tools once.
  public var tools: [McpToolInfo]?
  public var agents: [McpAgentCost]
}

/// A process or connection the router keeps for a server. Times are Unix milliseconds.
public struct McpInstanceInfo: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  /// session, folder, all or link.
  public var sharing: String
  public var sessionId: String?
  public var folder: String
  public var startedAt: Double?
  public var lastCallAt: Double?
  public var stopsAt: Double?
  public var running: Bool
}

/// One tool call through the router: its metadata only.
public struct McpCallRecord: Hashable, Sendable, Codable {
  public var at: Double
  public var serverId: String
  public var sessionId: String?
  public var agentId: String?
  public var tool: String
  public var ms: Double
  public var bytes: Int
  /// ok, tool-error, error, refused or cancelled.
  public var result: String
  public var error: String?
  /// For a call from a terminal: the folder the agent ran in.
  public var folder: String?
  /// For a call from an app's own file.
  public var app: String?
}

/// The last stderr of one instance of a command server, keys masked.
public struct McpServerLog: Hashable, Sendable, Codable, Identifiable {
  public var instance: String
  public var serverId: String
  public var sessionId: String?
  public var folder: String
  public var running: Bool
  public var text: String

  public var id: String { instance }
}

// MARK: Terminal and apps

/// The apps whose MCP file Kettu can take over, by the id discovery lists them under.
public enum McpTerminalApps {
  public static let names: [String: String] = [
    "claude-desktop": "Claude Desktop", "cursor": "Cursor", "vscode": "VS Code", "windsurf": "Windsurf",
    "devin": "Devin Desktop", "zed": "Zed",
  ]

  /// The app a target is (`app:<id>`), or nil for an agent.
  public static func app(of target: String) -> String? {
    guard target.hasPrefix("app:") else { return nil }
    let id = String(target.dropFirst(4))
    return names[id] == nil ? nil : id
  }
}

/// An agent's CLI in a terminal, or an app, and whether it uses Kettu's servers.
public struct McpTerminalRow: Hashable, Sendable, Codable, Identifiable {
  /// An agent's id, or `app:<id>`.
  public var target: String
  public var file: String
  public var on: Bool
  /// format or no-bridge: Kettu cannot write it, so its switch is off and disabled.
  public var unsupported: String?
  /// The servers its file sets up that are not Kettu's entries.
  public var own: Int
  /// Unix milliseconds.
  public var backedUpAt: Double?
  /// Entries Kettu wrote that were changed outside Kettu.
  public var changed: Int
  /// The file cannot be read now; a discovery error's reason.
  public var error: String?
  /// Apps reading the same file.
  public var shared: [String]?

  public var id: String { target }

  /// The switch cannot be moved, as the desktop has it.
  public var switchDisabled: Bool { unsupported != nil || (error != nil && !on) }
}

public struct McpTerminalFileChange: Hashable, Sendable, Codable {
  public var path: String
  public var keys: [String]
  /// servers or tools.
  public var kind: String
  public var tools: Int?
  public var before: String
  public var after: String
}

/// What turning a takeover on will do, before anything is written.
public struct McpTerminalPlan: Hashable, Sendable, Codable {
  public struct Import: Hashable, Sendable, Codable {
    public var name: String
    public var command: String
    public var keys: Bool
  }

  public struct Entry: Hashable, Sendable, Codable {
    public var name: String
    public var replaces: Bool
  }

  public var target: String
  /// Confirms the plan: the host refuses it once the file changed since.
  public var id: String
  public var files: [McpTerminalFileChange]
  public var imports: [Import]
  public var entries: [Entry]
}

/// What turning a takeover off puts back and removes.
public struct McpTerminalOffPlan: Hashable, Sendable, Codable {
  public var target: String
  public var back: [McpTerminalPlan.Import]
  public var removed: [String]
  public var tools: Int
}

public struct McpTerminalBackup: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  /// Unix milliseconds.
  public var at: Double
  /// takeover, update, apply, restore or off.
  public var reason: String
  public var servers: Int
  /// The copy from before the takeover; restoring it turns it off.
  public var first: Bool
}

/// An entry Kettu wrote that changed outside Kettu.
public struct McpTerminalDrift: Hashable, Sendable, Codable, Identifiable {
  public var name: String
  /// changed or removed.
  public var kind: String
  public var command: String?
  public var keys: Bool?

  public var id: String { name }
}
