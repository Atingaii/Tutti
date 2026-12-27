import Foundation

/// An agent's installation of a plugin, skill or theme, or its switches of installed ones: a card
/// while it waits for the user, then the line it leaves.
public struct ExtensionChangeEntry: Decodable, Hashable, Sendable {
  public enum Action: String, Decodable, Hashable, Sendable { case install, `switch` }
  public enum Kind: String, Decodable, Hashable, Sendable { case plugin, skill, theme }

  public enum Trust: String, Decodable, Hashable, Sendable {
    case official, verified, community, `private`, external

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .external)
    }
  }

  /// What a plugin brings, by what it is.
  public struct Counts: Decodable, Hashable, Sendable {
    public var skills: Int?
    public var servers: Int?
    public var commands: Int?
    public var roles: Int?
    public var workflows: Int?
    public var themes: Int?
    public var templates: Int?
  }

  /// An MCP server a plugin brings, and what it runs.
  public struct Server: Decodable, Hashable, Sendable {
    public var name: String
    public var runs: String
  }

  /// What the agent asks to install, as its card shows it.
  public struct Install: Decodable, Hashable, Sendable {
    public var kind: Kind
    public var name: String
    public var title: String
    public var trust: Trust
    /// `kettu`, `catalog`, `github` or `local`.
    public var sourceKind: String
    public var sourceLabel: String
    /// A theme is turned on at once.
    public var activates: Bool
    /// The agents a skill goes to; nil for every agent.
    public var agents: [String]?
    /// 1 for content only, 2 for a script in the sandbox, 3 for native code.
    public var runtimeTier: Int?
    public var counts: Counts?
    public var servers: [Server]
    public var permissions: [String]
    public var hasHooks: Bool
    public var allowedTools: [String]

    /// It comes from outside the Marketplace, where nobody looked at it.
    public var unreviewed: Bool { sourceKind == "github" || sourceKind == "local" }

    private enum CodingKeys: String, CodingKey {
      case kind, name, title, trust, sourceKind, sourceLabel, activate, agents, runtimeTier, counts, servers
      case permissions, hasHooks, allowedTools
    }
    private struct Permission: Decodable { var permission: String }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      kind = try c.decode(Kind.self, forKey: .kind)
      name = try c.decode(String.self, forKey: .name)
      title = try c.decode(String.self, forKey: .title)
      trust = try c.decode(Trust.self, forKey: .trust)
      sourceKind = try c.decode(String.self, forKey: .sourceKind)
      sourceLabel = try c.decode(String.self, forKey: .sourceLabel)
      activates = try c.decodeIfPresent(Bool.self, forKey: .activate) ?? true
      // `"all"` or a list of agent ids.
      agents = try? c.decode([String].self, forKey: .agents)
      runtimeTier = try c.decodeIfPresent(Int.self, forKey: .runtimeTier)
      counts = try c.decodeIfPresent(Counts.self, forKey: .counts)
      servers = try c.decodeIfPresent([Server].self, forKey: .servers) ?? []
      permissions = try c.decodeIfPresent([Permission].self, forKey: .permissions)?.map(\.permission) ?? []
      hasHooks = try c.decodeIfPresent(Bool.self, forKey: .hasHooks) ?? false
      allowedTools = try c.decodeIfPresent([String].self, forKey: .allowedTools) ?? []
    }
  }

  /// What a switch goes from or to: on or off, or a name such as a theme's.
  public enum Value: Hashable, Sendable, Decodable {
    case on(Bool)
    case word(String)

    public init(from decoder: any Decoder) throws {
      let c = try decoder.singleValueContainer()
      if let on = try? c.decode(Bool.self) { self = .on(on) } else { self = .word(try c.decode(String.self)) }
    }
  }

  public struct Switch: Decodable, Hashable, Sendable {
    public enum Field: String, Decodable, Hashable, Sendable { case enabled, agents, theme }
    public var kind: Kind
    public var id: String
    public var title: String
    public var field: Field
    public var from: Value
    public var to: Value
  }

  /// What became of it: done (undone later, or changed again since, which takes its Undo away), not
  /// done for Don't, no answer in time or the turn ending first, or refused when it was applied.
  public enum Outcome: Hashable, Sendable {
    case done(needsSetup: Bool, undone: Bool, stale: Bool)
    case declined, expired, ended
    case failed(message: String)
  }

  /// What a client may answer.
  public enum Decision: String, Sendable { case confirm, decline }

  public var id: String
  public var action: Action
  public var install: Install?
  /// For switches, each switch, made all together or not at all.
  public var items: [Switch]
  /// It was done and can be put back.
  public var undoable: Bool
  /// When an unanswered card counts as declined, in the host's milliseconds.
  public var expiresAt: Double
  /// Nil while it waits.
  public var outcome: Outcome?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?

  private enum CodingKeys: String, CodingKey { case id, action, install, items, restore, expiresAt, outcome, device }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    action = try c.decode(Action.self, forKey: .action)
    install = try c.decodeIfPresent(Install.self, forKey: .install)
    items = try c.decode([Switch].self, forKey: .items)
    guard action == .install ? install != nil : !items.isEmpty else {
      throw DecodingError.dataCorruptedError(forKey: .action, in: c, debugDescription: "Nothing to change")
    }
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
      var setup = false
      if case .array(let left)? = raw["needsSetup"] { setup = !left.isEmpty }
      outcome = .done(needsSetup: setup, undone: raw["undone"] == .bool(true), stale: raw["stale"] == .bool(true))
    case "declined": outcome = .declined
    case "expired": outcome = .expired
    case "ended": outcome = .ended
    case "failed": outcome = .failed(message: raw["message"]?.stringValue ?? "")
    default:
      // An outcome this version does not know leaves the entry to the host-only card.
      throw DecodingError.dataCorruptedError(forKey: .outcome, in: c, debugDescription: "Unknown outcome")
    }
  }

  /// Undo still applies: it was done, not undone, and nothing changed it since.
  public var canUndo: Bool {
    guard undoable, case .done(_, let undone, let stale)? = outcome else { return false }
    return !undone && !stale
  }
}

extension HostClient {
  /// Answers an agent's card that installs or switches an extension; the first answer counts.
  public func answerExtensionChange(
    _ sessionId: String, entryId: String, decision: ExtensionChangeEntry.Decision
  ) async throws {
    try await send(
      "market.answerExtensionChange",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(decision.rawValue)])
  }

  /// Puts back what an agent's installation or switches did, unless it changed since.
  public func undoExtensionChange(_ sessionId: String, entryId: String) async throws {
    try await send("market.undoExtensionChange", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }
}
