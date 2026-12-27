/// The Bot chat in front, which the overview in the column beside it belongs to. A Bot's chats open
/// in the same place, so the page's route alone does not say which one is shown.
public struct ShownBotChat: Hashable, Sendable {
  public var hostId: String
  public var botId: String
  /// Nil until the chat's first message.
  public var sessionId: String?

  public init(hostId: String, botId: String, sessionId: String?) {
    self.hostId = hostId
    self.botId = botId
    self.sessionId = sessionId
  }

  /// The chat's session, for an overview of this Bot on this computer only.
  public func session(hostId: String, botId: String) -> String? {
    hostId == self.hostId && botId == self.botId ? sessionId : nil
  }
}

/// The way from a Bot's overview to the terminals of the chat it was opened from.
public enum BotChatTerminals {
  /// The session whose terminals the overview opens; nil where it shows no entry: a chat that has
  /// not started, the Bot's own overview, which belongs to no chat, and a computer that is away,
  /// keeps its terminals from this device or is too old to say.
  public static func session(ofChat sessionId: String?, allowed: Bool, online: Bool) -> String? {
    guard allowed, online, let sessionId, !sessionId.isEmpty else { return nil }
    return sessionId
  }
}

/// What a session's page of terminals and devices was opened for.
public enum SurfacesFocus: Hashable, Sendable {
  case terminal
  case device
  /// The terminals a Bot's chat has, from the Bot's overview.
  case chatTerminals

  /// Whether the page starts a terminal when nothing is open.
  public static func startsTerminal(_ focus: SurfacesFocus?) -> Bool {
    switch focus {
    case .terminal, nil: true
    case .device, .chatTerminals: false
    }
  }

  /// The terminal `chatTerminals` shows first: the one shown last while it is there, else the first.
  public static func chatTerminal(among terminals: [String], last: String?) -> String? {
    if let last, terminals.contains(last) { return last }
    return terminals.first
  }
}
