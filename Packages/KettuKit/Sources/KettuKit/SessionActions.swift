import Foundation

// What a session page does beside its thread, as the host's methods name it: a session's
// background commands, its worktree, running a reply's code block, the computer it holds and who
// else has it open.

/// Who uses a surface an agent can drive: a terminal, a device, the browser or an app.
public enum SurfaceControl: Hashable, Sendable, Codable {
  /// No turn uses it; the user's input goes through.
  case idle
  /// The agent's turn uses it, and the user's input there is held back until Take over;
  /// `acting` while one of its calls runs on it.
  case agent(acting: Bool)
  /// The user took over at `since`, in ms; the agent's calls wait until Hand back.
  case you(since: Double)
  /// The agent asked the user to do a step only a person can do.
  case asks
  /// A kind a newer host sends, treated as idle.
  case other(String)

  enum CodingKeys: String, CodingKey { case kind, acting, since }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .kind) {
    case "idle": self = .idle
    case "agent": self = .agent(acting: (try? c.decode(Bool.self, forKey: .acting)) ?? false)
    case "you": self = .you(since: (try? c.decode(Double.self, forKey: .since)) ?? 0)
    case "asks": self = .asks
    case let kind: self = .other(kind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .idle: try c.encode("idle", forKey: .kind)
    case .agent(let acting):
      try c.encode("agent", forKey: .kind)
      try c.encode(acting, forKey: .acting)
    case .you(let since):
      try c.encode("you", forKey: .kind)
      try c.encode(since, forKey: .since)
    case .asks: try c.encode("asks", forKey: .kind)
    case .other(let kind): try c.encode(kind, forKey: .kind)
    }
  }

  /// The agent's turn holds it and the user's input is held back.
  public var heldByAgent: Bool {
    if case .agent = self { true } else { false }
  }

  /// The user took it over from the agent's turn.
  public var heldByYou: Bool {
    if case .you = self { true } else { false }
  }
}

/// The agent that started a terminal with its tools and the session it started it from; with
/// `fromReply`, the agent whose reply's code block the user ran.
public struct TerminalOwner: Codable, Hashable, Sendable {
  public var agentId: String
  public var sessionId: String
  public var fromReply: Bool?
}

/// Another client that has the session in front: the host's own window, or a paired device.
public struct SessionViewer: Codable, Hashable, Sendable {
  /// `host` or `device`.
  public var kind: String
  public var id: String?
  /// A device's name, as the host lists it.
  public var name: String?

  public init(kind: String, id: String? = nil, name: String? = nil) {
    self.kind = kind
    self.id = id
    self.name = name
  }

  /// The `session.viewers` event's session and viewers, or nil for any other event.
  public static func event(_ json: JSONValue) -> (sessionId: String, viewers: [SessionViewer])? {
    guard json["type"]?.stringValue == "session.viewers", let sessionId = json["sessionId"]?.stringValue,
      case .array(let list) = json["viewers"]
    else { return nil }
    return (sessionId, list.compactMap { try? $0.decode(as: SessionViewer.self) })
  }
}

/// What removing a session's worktree would lose, as the host read it when asked.
public struct WorktreeInspection: Codable, Hashable, Sendable {
  /// The folder is there and git lists it as a worktree of the project.
  public var exists: Bool
  public var branchExists: Bool
  /// The branch's tip, or nil without a branch.
  public var head: String?
  /// Changed, staged and untracked files in it.
  public var uncommitted: Int
  /// Commits on the branch that no remote branch has.
  public var unpushed: Int
  /// Every change of the branch is in its base already.
  public var merged: Bool
  /// The other sessions still working in it.
  public var others: [String]

  public init(
    exists: Bool, branchExists: Bool, head: String?, uncommitted: Int, unpushed: Int, merged: Bool,
    others: [String] = []
  ) {
    self.exists = exists
    self.branchExists = branchExists
    self.head = head
    self.uncommitted = uncommitted
    self.unpushed = unpushed
    self.merged = merged
    self.others = others
  }

  public enum Choice: Sendable {
    /// Remove the worktree and its merged branch; nothing is lost.
    case branch
    /// Remove only the folder; nothing is lost and the branch stays.
    case worktree
    /// Remove the folder, which loses what the warning says.
    case atStake
  }

  /// The one removal the question offers, as the desktop decides it. Unpushed commits count as
  /// safe once the branch is merged, since its changes are in the base then.
  public var choice: Choice {
    let clean = uncommitted == 0 && (unpushed == 0 || merged)
    if !clean { return .atStake }
    return merged && branchExists ? .branch : .worktree
  }

  /// What `worktrees.remove` checks has not changed since: everything but the other sessions.
  var expected: JSONValue {
    [
      "exists": .bool(exists), "branchExists": .bool(branchExists), "head": head.map(JSONValue.string) ?? .null,
      "uncommitted": .int(uncommitted), "unpushed": .int(unpushed), "merged": .bool(merged),
    ]
  }
}

/// A user message as the host lists it for the outline, which reaches pages not read yet.
public struct OutlineEntry: Codable, Hashable, Sendable {
  public var pos: Int
  public var entryId: String
  public var text: String
  /// A summary of it, when one was asked for.
  public var title: String?
}

extension HostClient {
  // MARK: Background commands

  /// The end of a background command's output, at most 8 KiB.
  public func taskOutput(_ sessionId: String, taskId: String) async throws -> (output: String, truncated: Bool) {
    let result = try await channel.request(
      "sessions.taskOutput", ["sessionId": .string(sessionId), "taskId": .string(taskId)])
    return (result["output"]?.stringValue ?? "", result["truncated"]?.boolValue ?? false)
  }

  public func stopTask(_ sessionId: String, taskId: String) async throws {
    try await send("sessions.stopTask", ["sessionId": .string(sessionId), "taskId": .string(taskId)])
  }

  // MARK: Worktrees

  public func inspectWorktree(_ sessionId: String) async throws -> WorktreeInspection {
    try await call("worktrees.inspect", ["sessionId": .string(sessionId)])
  }

  /// Removes the session's worktree, and its branch when `deleteBranch` and safe; refused with
  /// `conflict` when it changed since `inspected` was read.
  public func removeWorktree(_ sessionId: String, deleteBranch: Bool, inspected: WorktreeInspection) async throws
    -> SessionSummary
  {
    try await call(
      "worktrees.remove",
      [
        "sessionId": .string(sessionId), "branch": .string(deleteBranch ? "delete" : "keep"),
        "expected": inspected.expected,
      ])
  }

  public func retryWorktreeSetup(_ sessionId: String) async throws {
    try await send("worktrees.retrySetup", ["sessionId": .string(sessionId)])
  }

  /// Goes on without the setup command; what waited for it is sent.
  public func skipWorktreeSetup(_ sessionId: String) async throws {
    try await send("worktrees.skipSetup", ["sessionId": .string(sessionId)])
  }

  /// The output kept of the last setup run.
  public func worktreeSetupLog(_ sessionId: String) async throws -> String {
    try await channel.request("worktrees.setupLog", ["sessionId": .string(sessionId)])["log"]?.stringValue ?? ""
  }

  // MARK: Running a reply's code block

  /// Runs a shell code block of the agent's reply in a new terminal of the session; unless
  /// `notify` is false the agent is told which. The terminal's id, and whether the agent was told.
  public func runCommand(_ sessionId: String, command: String, notify: Bool) async throws
    -> (terminalId: String, notified: Bool)
  {
    let result = try await channel.request(
      "sessions.runCommand",
      ["sessionId": .string(sessionId), "command": .string(command), "notify": .bool(notify)])
    guard let terminalId = result["terminalId"]?.stringValue else {
      throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
    }
    return (terminalId, result["notified"]?.boolValue ?? false)
  }

  // MARK: The computer

  /// The session stops using the computer for the rest of its turn.
  public func stopComputer(_ sessionId: String) async throws {
    try await send("computer.stop", ["sessionId": .string(sessionId)])
  }

  /// Gives the app the user took over at the computer back to the session's agent.
  public func handBackComputer(_ sessionId: String) async throws {
    try await send("computer.handBack", ["sessionId": .string(sessionId)])
  }

  // MARK: The composer

  /// A file or folder of the project an `@` mention chose, by its path relative to the project,
  /// which the host reads itself.
  public func addProjectAttachment(projectPath: String, path: String) async throws -> Attachment {
    try await call(
      "attachments.add",
      ["source": ["projectPath": .string(projectPath), "path": .string(path)], "thumb": .null])
  }

  /// The session's user messages, for the outline.
  public func outline(_ sessionId: String) async throws -> [OutlineEntry] {
    try await channel.request("sessions.outline", ["sessionId": .string(sessionId)])["entries"].map {
      try $0.decode()
    } ?? []
  }
}

extension TerminalClient {
  /// Takes a terminal the agent's turn uses; false when no turn has it.
  public func takeOver(_ id: String) async throws -> Bool {
    try await channel.request("terminals.takeOver", ["id": .string(id)]).boolValue ?? false
  }

  /// Hands a terminal the user took over back to the agent's turn; false when no turn has it.
  public func handBack(_ id: String) async throws -> Bool {
    try await channel.request("terminals.handBack", ["id": .string(id)]).boolValue ?? false
  }
}

extension MobileDeviceClient {
  /// `light` or `dark`; nil for a device whose appearance the host cannot read or set.
  public func appearance(_ deviceId: String, sessionId: String) async throws -> String? {
    try await channel.request(
      "devices.appearance", ["deviceId": .string(deviceId), "sessionId": .string(sessionId)])["appearance"]?
      .stringValue
  }

  public func setAppearance(_ deviceId: String, sessionId: String, dark: Bool) async throws {
    _ = try await channel.request(
      "devices.setAppearance",
      ["deviceId": .string(deviceId), "sessionId": .string(sessionId), "appearance": .string(dark ? "dark" : "light")])
  }
}
