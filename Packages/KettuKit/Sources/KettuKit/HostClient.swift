import Foundation

/// Typed host requests over a channel, named and shaped as the host's methods.
public struct HostClient: Sendable {
  public let channel: any HostChannel
  /// Per-host cache and request coalescer for artifact lists, version metadata, and immutable files.
  public let artifactCache: ArtifactCache

  public init(channel: any HostChannel, artifactCache: ArtifactCache = ArtifactCache()) {
    self.channel = channel
    self.artifactCache = artifactCache
  }

  func call<T: Decodable>(_ method: String, _ params: JSONValue = .null, as type: T.Type = T.self) async throws
    -> T
  {
    try await channel.request(method, params).decode()
  }

  func send(_ method: String, _ params: JSONValue) async throws {
    _ = try await channel.request(method, params)
  }

  // MARK: Agents and projects

  public func agents() async throws -> [AgentStatus] { try await call("agents.list") }
  public func agentOptions() async throws -> [AgentOptions] { try await call("agents.options") }
  public func projects() async throws -> [Project] { try await call("projects.list") }

  // MARK: Sessions

  public func sessions() async throws -> [SessionSummary] { try await call("sessions.list", [:]) }

  /// 拉取会话列表并探测运行态字段：
  /// 传入 `since` 时，若主机支持 `session-list-delta` 会返回 `SessionListDelta` 对象；
  /// 对旧主机返回的裸数组 `[SessionSummary]` 保持完全向后兼容。
  public func sessionsSync(since: Int? = nil, projectPath: String? = nil) async throws -> SessionListSync {
    var params: JSONObject = [:]
    if let since { params["since"] = .int(since) }
    if let projectPath { params["projectPath"] = .string(projectPath) }
    let raw = try await channel.request("sessions.list", .object(params))
    return try Self.decodeSessionListSync(raw)
  }

  /// 纯函数：解码 `sessions.list` 响应，兼容 `SessionListDelta` 对象与旧主机裸数组两种格式。
  public static func decodeSessionListSync(_ raw: JSONValue) throws -> SessionListSync {
    switch raw {
    case .object(let object):
      let delta: SessionListDelta = try raw.decode()
      let runState: Bool
      if case .array(let items)? = object["changed"] {
        runState = items.contains { $0["turnStartedAt"] != nil }
      } else {
        runState = false
      }
      return SessionListSync(delta: delta, sessions: delta.changed, runState: runState)
    case .array(let items):
      let runState = items.contains { $0["turnStartedAt"] != nil }
      return SessionListSync(delta: nil, sessions: try raw.decode(), runState: runState)
    default:
      return SessionListSync(delta: nil, sessions: try raw.decode(), runState: false)
    }
  }

  /// The sessions, and whether the host's summaries say how a running turn goes, its start and its
  /// plan's progress, which hosts before that leave out.
  public func sessionsAndRunState() async throws -> (sessions: [SessionSummary], runState: Bool) {
    let sync = try await sessionsSync()
    return (sync.sessions, sync.runState)
  }

  public func createSession(
    agentId: String, projectPath: String?, options: [String: ConfigValue] = [:], prompt: [UserContent]?,
    preparedId: String? = nil, parentId: String? = nil, worktree: NewWorktree? = nil, role: String? = nil,
    provider: SessionProviderArg? = nil
  ) async throws -> SessionSummary {
    var params: JSONObject = [
      "agentId": .string(agentId),
      "projectPath": projectPath.map(JSONValue.string) ?? .null,
      "options": .object(options.mapValues(\.json)),
    ]
    if let prompt { params["prompt"] = try JSONValue(encoding: prompt) }
    if let preparedId { params["preparedId"] = .string(preparedId) }
    // A sub-session of that session, in its project and its worktree.
    if let parentId { params["parentId"] = .string(parentId) }
    if let worktree { params["worktree"] = worktree.json }
    // A role to start as, by its `ref`; hosts before roles drop it.
    if let role { params["role"] = .string(role) }
    if let provider { params["provider"] = provider.json }
    return try await call("sessions.create", .object(params))
  }

  /// Opens this connection's prepared session: the one New session's first message will use, so
  /// its menus show what the agent lists for the values picked. It replaces the one held before.
  public func prepareSession(
    agentId: String, projectPath: String?, options: [String: ConfigValue] = [:],
    provider: SessionProviderArg? = nil
  ) async throws -> SessionSummary {
    var params: JSONObject = [
      "agentId": .string(agentId), "projectPath": projectPath.map(JSONValue.string) ?? .null,
    ]
    if !options.isEmpty { params["options"] = .object(options.mapValues(\.json)) }
    if let provider { params["provider"] = provider.json }
    return try await call("sessions.prepare", .object(params))
  }

  /// Removes a prepared session that no message started; one already started is left.
  public func discardSession(_ sessionId: String) async throws {
    try await send("sessions.discard", ["sessionId": .string(sessionId)])
  }

  public func open(_ sessionId: String) async throws -> SessionSnapshot {
    try await call("sessions.open", ["sessionId": .string(sessionId)])
  }

  /// Watches a session and opens it in one round trip: the watch goes out first, so the host sends
  /// every batch after the snapshot, and the open right behind it without waiting for its answer.
  public func watchAndOpen(_ sessionId: String) async throws -> SessionSnapshot {
    let params: JSONValue = ["sessionId": .string(sessionId)]
    let results = await channel.requests([("sessions.watch", params), ("sessions.open", params)])
    _ = try results[0].get()
    return try results[1].get().decode()
  }

  public func snapshot(_ sessionId: String) async throws -> SessionSnapshot {
    try await call("sessions.snapshot", ["sessionId": .string(sessionId)])
  }

  /// One entry whole, as a step the host sent as a digest.
  public func entry(_ sessionId: String, entryId: String) async throws -> JSONObject {
    try await call("sessions.entry", ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// The entries of a session that wait for the user's answer, in thread order.
  public func openRequests(_ sessionId: String) async throws -> [JSONObject] {
    let result = try await channel.request("sessions.requests", ["sessionId": .string(sessionId)])
    return try (result["entries"] ?? []).decode()
  }

  /// What waits for the user's answer in a session, with when each began to wait and its workflow
  /// suggestions; hosts before them leave those out.
  public func requests(_ sessionId: String) async throws -> OpenRequests {
    try await call("sessions.requests", ["sessionId": .string(sessionId)])
  }

  /// The page before `before`; with `from`, reaching back to the turn holding that position, as a
  /// jump to a search hit or an outline row needs.
  public func page(_ sessionId: String, before: Int, from: Int? = nil) async throws -> OlderPage {
    var params: JSONObject = ["sessionId": .string(sessionId), "before": .int(before)]
    if let from { params["from"] = .int(from) }
    return try await call("sessions.page", .object(params))
  }

  public func watch(_ sessionId: String) async throws {
    try await send("sessions.watch", ["sessionId": .string(sessionId)])
  }
  public func unwatch(_ sessionId: String) async throws {
    try await send("sessions.unwatch", ["sessionId": .string(sessionId)])
  }

  /// The sessions this device shows in front, which count as seen.
  public func show(_ sessionIds: [String]) async throws {
    try await send("sessions.show", ["sessionIds": .array(sessionIds.map(JSONValue.string))])
  }

  public func prompt(_ sessionId: String, content: [UserContent]) async throws {
    try await send("sessions.prompt", ["sessionId": .string(sessionId), "content": try JSONValue(encoding: content)])
  }

  /// Queues a prompt behind the running turn; nil when the host sent it at once. `comments` marks
  /// a message built from comments on passages, for its queue row; hosts before 0.1.15 drop it.
  public func queue(_ sessionId: String, content: [UserContent], comments: QueuedComments? = nil) async throws
    -> String?
  {
    var params: JSONObject = ["sessionId": .string(sessionId), "content": try JSONValue(encoding: content)]
    if let comments { params["comments"] = try JSONValue(encoding: comments) }
    let result = try await channel.request("sessions.queue", .object(params))
    return result["itemId"]?.stringValue
  }

  public func unqueue(_ sessionId: String, itemId: String) async throws {
    try await send("sessions.unqueue", ["sessionId": .string(sessionId), "itemId": .string(itemId)])
  }

  public func steer(_ sessionId: String, itemId: String) async throws {
    try await send("sessions.steer", ["sessionId": .string(sessionId), "itemId": .string(itemId)])
  }

  /// Steers a queued prompt into the turn where the agent can; otherwise stops the turn and sends it
  /// as the next one.
  public func sendNow(_ sessionId: String, itemId: String) async throws {
    try await send("sessions.sendNow", ["sessionId": .string(sessionId), "itemId": .string(itemId)])
  }

  /// Sends the queue on again after it paused, as when a turn was stopped or failed.
  public func resumeQueue(_ sessionId: String) async throws {
    try await send("sessions.resumeQueue", ["sessionId": .string(sessionId)])
  }

  public func cancel(_ sessionId: String) async throws {
    try await send("sessions.cancel", ["sessionId": .string(sessionId)])
  }

  /// Runs again what failed: a turn the agent stopped in or its provider refused for want of
  /// credit, a resume, or a sign-in.
  public func retry(_ sessionId: String) async throws {
    try await send("sessions.retry", ["sessionId": .string(sessionId)])
  }

  public func setConfigOption(_ sessionId: String, optionId: String, value: ConfigValue) async throws {
    try await send(
      "sessions.setConfigOption", ["sessionId": .string(sessionId), "optionId": .string(optionId), "value": value.json])
  }

  /// Reads the agent's models again, so the session's config lists one added since it attached; the
  /// new list comes with the session's next update. Hosts before 0.1.10 have no such call and keep
  /// the list the session attached with.
  public func refreshModels(_ sessionId: String) async throws {
    do {
      _ = try await send("sessions.refreshModels", ["sessionId": .string(sessionId)])
    } catch let error as HostRequestError where error.code == "unknown_method" {
      return
    }
  }

  /// A nil title goes back to the agent's own.
  public func rename(_ sessionId: String, title: String?) async throws {
    try await send("sessions.rename", ["sessionId": .string(sessionId), "title": title.map(JSONValue.string) ?? .null])
  }

  public func pin(_ sessionId: String, pinned: Bool) async throws {
    try await send("sessions.pin", ["sessionId": .string(sessionId), "pinned": .bool(pinned)])
  }

  /// Archives the session with its sub-sessions, or with `subSessions` false only it and its
  /// sub-agents, the sub-sessions staying in the list. Hosts before 0.1.13 drop `subSessions` and
  /// archive the whole tree.
  public func archive(_ sessionId: String, subSessions: Bool = true) async throws {
    var params: JSONObject = ["sessionId": .string(sessionId)]
    if !subSessions { params["subSessions"] = .bool(false) }
    try await send("sessions.archive", .object(params))
  }
  public func unarchive(_ sessionId: String) async throws {
    try await send("sessions.unarchive", ["sessionId": .string(sessionId)])
  }
  public func delete(_ sessionId: String) async throws {
    try await send("sessions.delete", ["sessionId": .string(sessionId)])
  }

  public func markUnread(_ sessionId: String, unread: Bool) async throws {
    try await send("sessions.markUnread", ["sessionId": .string(sessionId), "unread": .bool(unread)])
  }

  public func fork(_ sessionId: String, entryId: String? = nil) async throws -> SessionSummary {
    var params: JSONObject = ["sessionId": .string(sessionId)]
    if let entryId { params["entryId"] = .string(entryId) }
    return try await call("sessions.fork", .object(params))
  }

  /// Takes the session back to before `entryId`, one of the user's messages: the turns from it on
  /// are set aside until the next send, and its content comes back for the composer. `draft` is
  /// what the composer held, which `putBack` returns.
  public func rewind(_ sessionId: String, entryId: String, draft: [UserContent]) async throws -> [UserContent] {
    let result = try await channel.request(
      "sessions.rewind",
      [
        "sessionId": .string(sessionId),
        "entryId": .string(entryId),
        "draft": try JSONValue(encoding: draft),
      ])
    return try (result["content"] ?? .array([])).decode()
  }

  /// Brings back the turns an edit set aside, returning the draft the composer held before it.
  public func putBack(_ sessionId: String) async throws -> [UserContent] {
    let result = try await channel.request("sessions.putBack", ["sessionId": .string(sessionId)])
    return try (result["draft"] ?? .array([])).decode()
  }

  /// Answers a request with one of its options; `note` goes with an option that takes one, such as
  /// keeping on planning.
  public func respondToPermission(_ sessionId: String, requestId: String, optionId: String, note: String? = nil)
    async throws
  {
    var params: JSONObject = [
      "sessionId": .string(sessionId), "requestId": .string(requestId), "optionId": .string(optionId),
    ]
    if let note, !note.isEmpty { params["note"] = .string(note) }
    try await send("permissions.respond", .object(params))
  }

  /// Answers an ask's questions together, only those given; none at all skips every one.
  public func respondToQuestions(_ sessionId: String, requestId: String, answers: [QuestionAnswer]) async throws {
    try await send(
      "permissions.respond",
      [
        "sessionId": .string(sessionId), "requestId": .string(requestId),
        "answers": try JSONValue(encoding: answers),
      ])
  }

  /// Hands the session to another agent between turns, with `content` as its first turn; the
  /// conversation so far carries over. `options` are the values chosen for that agent, such as its
  /// model, and `summarize` has it sum up the earlier conversation first.
  public func switchAgent(
    _ sessionId: String, agentId: String, content: [UserContent], options: [String: ConfigValue] = [:],
    summarize: Bool = false, provider: SessionProviderArg? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId), "agentId": .string(agentId), "content": try JSONValue(encoding: content),
    ]
    if !options.isEmpty { params["options"] = .object(options.mapValues(\.json)) }
    if summarize { params["summarize"] = .bool(true) }
    if let provider { params["provider"] = provider.json }
    try await send("sessions.switchAgent", .object(params))
  }

  /// Answers an agent's request to use a mobile device. One answered already, here or elsewhere,
  /// throws `not_found`.
  public func answerDeviceAccess(_ sessionId: String, entryId: String, choice: DeviceAccessEntry.Choice)
    async throws
  {
    try await send(
      "devices.answerAccess",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }

  /// Answers the card holding the MCP servers a session's folder declares. One answered already,
  /// here or elsewhere, throws `not_found`.
  public func answerProjectMcp(_ sessionId: String, entryId: String, choice: ProjectMcpEntry.Choice) async throws {
    try await send(
      "sessions.answerProjectMcp",
      ["sessionId": .string(sessionId), "entryId": .string(entryId), "decision": .string(choice.rawValue)])
  }
}
