import Foundation

extension HostClient {
  /// Persists debounced local state edits on an inline GenUI card without waking the agent.
  public func genUiSaveState(_ sessionId: String, entryId: String, state: GenUiState) async throws {
    try await send(
      "genui.saveState",
      [
        "sessionId": .string(sessionId),
        "entryId": .string(entryId),
        "state": .object(state.jsonObject),
      ])
  }

  /// Submits a user action from an inline GenUI card (settles blocking wait or sends passive turn).
  public func genUiSubmit(
    _ sessionId: String, entryId: String, action: String, label: String? = nil,
    summary: String? = nil, state: GenUiState, payload: GenUiState? = nil
  ) async throws {
    var params: JSONObject = [
      "sessionId": .string(sessionId),
      "entryId": .string(entryId),
      "action": .string(action),
      "state": .object(state.jsonObject),
    ]
    if let label, !label.isEmpty { params["label"] = .string(label) }
    if let summary, !summary.isEmpty { params["summary"] = .string(summary) }
    if let payload, !payload.isEmpty { params["payload"] = .object(payload.jsonObject) }
    try await send("genui.submit", .object(params))
  }

  /// Dismisses a blocking GenUI card without submitting so the waiting turn can continue cleanly.
  public func genUiDismiss(_ sessionId: String, entryId: String) async throws {
    try await send(
      "genui.dismiss",
      ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }

  /// Promotes an inline GenUI card (such as Tier-2 HTML) into a versioned project Artifact.
  public func genUiPromote(_ sessionId: String, entryId: String) async throws -> GenUiPromoteResult {
    try await call(
      "genui.promote",
      ["sessionId": .string(sessionId), "entryId": .string(entryId)])
  }
}
