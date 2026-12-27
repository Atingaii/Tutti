import Foundation

// Non-blocking Agent Inbox RPCs (`agentInbox.*`) over the Noise IK `/channel`.
// Separate from the file-drop `inbox.status` / `inbox.changed` protocol.

private struct AgentInboxListResult: Decodable {
  var items: [AgentInboxItem]
  var muted: [AgentInboxSender]?
}

private struct AgentInboxItemResult: Decodable {
  var item: AgentInboxItem
}

private struct AgentInboxMarkAllReadResult: Decodable {
  var count: Int
}

private struct AgentInboxMuteResult: Decodable {
  var muted: [AgentInboxSender]
}

private struct AgentInboxRestoreSenderResult: Decodable {
  var items: [AgentInboxItem]
}

extension HostClient {
  /// Lists non-blocking Agent messages and muted senders from the host (`agentInbox.list`).
  /// Passes `finished: true` by default so newer hosts include automatic turn-completion reports
  /// and return `muted` to signal sender-action support. Older hosts that do not implement
  /// `agentInbox.list` degrade gracefully to an empty response with `muted == nil`.
  public func agentInboxListResponse(
    status: AgentInboxListStatus = .all,
    limit: Int? = nil,
    finished: Bool = true
  ) async throws -> AgentInboxListResponse {
    var params: JSONObject = ["status": .string(status.rawValue)]
    if let limit { params["limit"] = .int(limit) }
    if finished { params["finished"] = .bool(true) }
    do {
      let result: AgentInboxListResult = try await call("agentInbox.list", .object(params))
      return AgentInboxListResponse(items: result.items, muted: result.muted)
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      return AgentInboxListResponse(items: [], muted: nil)
    }
  }

  /// Lists non-blocking Agent messages from the host (`agentInbox.list`).
  /// Older hosts that do not implement `agentInbox.list` degrade gracefully by returning `[]`.
  public func agentInboxList(
    status: AgentInboxListStatus = .all,
    limit: Int? = nil,
    finished: Bool = true
  ) async throws -> [AgentInboxItem] {
    try await agentInboxListResponse(status: status, limit: limit, finished: finished).items
  }

  /// Mutes or unmutes a sender in the Inbox (`agentInbox.mute`).
  @discardableResult
  public func agentInboxMute(sender: AgentInboxSender, muted: Bool) async throws -> [AgentInboxSender] {
    let result: AgentInboxMuteResult = try await call(
      "agentInbox.mute",
      ["sender": sender.json, "muted": .bool(muted)]
    )
    return result.muted
  }

  /// Removes all messages of a sender from the Inbox (`agentInbox.removeSender`).
  @discardableResult
  public func agentInboxRemoveSender(_ sender: AgentInboxSender) async throws -> AgentInboxRemoveSenderResult {
    try await call("agentInbox.removeSender", ["sender": sender.json])
  }

  /// Restores a recently removed sender's messages (`agentInbox.restoreSender`).
  @discardableResult
  public func agentInboxRestoreSender(_ sender: AgentInboxSender) async throws -> [AgentInboxItem] {
    let result: AgentInboxRestoreSenderResult = try await call("agentInbox.restoreSender", ["sender": sender.json])
    return result.items
  }

  /// Submits a user answer to an open non-blocking Agent message (`agentInbox.answer`).
  @discardableResult
  public func agentInboxAnswer(
    id: String,
    answer: AgentInboxAnswer,
    label: String? = nil
  ) async throws -> AgentInboxItem {
    var params: JSONObject = [
      "id": .string(id),
      "answer": answer.json,
    ]
    if let label, !label.isEmpty { params["label"] = .string(label) }
    let result: AgentInboxItemResult = try await call("agentInbox.answer", .object(params))
    return result.item
  }

  /// Marks one non-blocking Agent message as read or unread (`agentInbox.markRead`).
  @discardableResult
  public func agentInboxMarkRead(id: String, unread: Bool = false) async throws -> AgentInboxItem {
    let result: AgentInboxItemResult = try await call(
      "agentInbox.markRead",
      ["id": .string(id), "unread": .bool(unread)]
    )
    return result.item
  }

  /// Marks all open non-blocking Agent messages on the host as read (`agentInbox.markAllRead`).
  /// Older hosts without `agentInbox.markAllRead` return `0`.
  @discardableResult
  public func agentInboxMarkAllRead() async throws -> Int {
    do {
      let result: AgentInboxMarkAllReadResult = try await call("agentInbox.markAllRead", .object([:]))
      return result.count
    } catch let error as HostRequestError where error.isUnsupportedMethod {
      return 0
    }
  }

  /// Defers an open message to the end of the Messages list (`agentInbox.later`).
  @discardableResult
  public func agentInboxLater(id: String, until: Double? = nil) async throws -> AgentInboxItem {
    var params: JSONObject = ["id": .string(id)]
    if let until { params["until"] = .double(until) }
    let result: AgentInboxItemResult = try await call("agentInbox.later", .object(params))
    return result.item
  }

  /// Moves a completed message back to the Open Messages list (`agentInbox.reopen`).
  @discardableResult
  public func agentInboxReopen(id: String) async throws -> AgentInboxItem {
    let result: AgentInboxItemResult = try await call("agentInbox.reopen", ["id": .string(id)])
    return result.item
  }

  /// Archives an open message without sending a follow-up prompt (`agentInbox.archive`).
  @discardableResult
  public func agentInboxArchive(id: String) async throws -> AgentInboxItem {
    let result: AgentInboxItemResult = try await call("agentInbox.archive", ["id": .string(id)])
    return result.item
  }
}

extension HostRequestError {
  /// True when an older host rejects a newer RPC method as unimplemented.
  public var isUnsupportedMethod: Bool {
    code == "unknown_method" || code == "method_not_found" || code == "not_implemented"
  }
}
