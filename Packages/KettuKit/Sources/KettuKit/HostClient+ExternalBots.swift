import Foundation

extension HostClient {
  /// What the computer has for connecting an account at `provider` (`bots.externalOptions`).
  public func externalOptions(_ provider: ExternalProvider) async throws -> ExternalConnectOptions {
    try await call("bots.externalOptions", ["provider": .string(provider.rawValue)])
  }

  /// Starts a sign-in, which goes on at the computer by itself; `HostEvent.externalConnect` tells how
  /// it goes (`bots.externalConnect`).
  public func connectExternal(_ request: ExternalConnectRequest) async throws -> String {
    let answer = try await channel.request("bots.externalConnect", try JSONValue(encoding: request))
    guard let id = answer["connectId"]?.stringValue else {
      throw HostRequestError(code: "internal", message: "bots.externalConnect gave no connectId")
    }
    return id
  }

  /// How a sign-in goes now; nil for one the computer no longer knows (`bots.externalConnectState`).
  public func externalConnectState(_ connectId: String) async throws -> ExternalConnectState? {
    let answer = try await channel.request("bots.externalConnectState", ["connectId": .string(connectId)])
    return answer == .null ? nil : try answer.decode(as: ExternalConnectState.self)
  }

  /// Gives a sign-in up (`bots.externalConnectCancel`).
  public func cancelExternalConnect(_ connectId: String) async throws {
    try await send("bots.externalConnectCancel", ["connectId": .string(connectId)])
  }

  /// The conversations of a Bot's account (`bots.externalConversations`).
  public func externalConversations(_ botId: String) async throws -> [ExternalConversation] {
    let answer = try await channel.request("bots.externalConversations", ["botId": .string(botId)])
    return try (answer["conversations"] ?? .array([])).decode()
  }

  /// Opens a conversation of the account as a chat, bringing back one that was put away
  /// (`bots.externalOpen`).
  public func openExternalConversation(botId: String, _ conversation: String) async throws -> ExternalOpenedChat {
    try await call("bots.externalOpen", ["botId": .string(botId), "conversation": .string(conversation)])
  }

  /// Changes whether what the assistant sends on its own arrives (`bots.externalUpdate`).
  public func setExternalReceive(_ botId: String, _ receive: Bool) async throws -> BotView {
    try await call("bots.externalUpdate", ["botId": .string(botId), "receive": .bool(receive)])
  }

  /// Gives the Bot the service's mark back, on `color`'s ground or the plain one
  /// (`bots.externalUpdate`).
  public func setExternalColor(_ botId: String, _ color: ExternalColor?) async throws -> BotView {
    try await call(
      "bots.externalUpdate",
      ["botId": .string(botId), "color": color.map { .string($0.rawValue) } ?? .null])
  }

  /// Has `other` ask the user again before it hands work to this Bot (`bots.externalUpdate`).
  public func revokeExternalHandoff(_ botId: String, from other: String) async throws -> BotView {
    try await call("bots.externalUpdate", ["botId": .string(botId), "revokeHandoff": .string(other)])
  }

  /// Tries again now to reach the service (`bots.externalRetry`).
  public func retryExternal(_ botId: String) async throws {
    try await send("bots.externalRetry", ["botId": .string(botId)])
  }
}
