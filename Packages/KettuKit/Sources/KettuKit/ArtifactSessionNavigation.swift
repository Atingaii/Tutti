import Foundation

/// Route representation used to plan Artifact -> Session navigation without SwiftUI dependencies.
public enum ArtifactNavigationRoute: Equatable, Hashable, Sendable {
  case session(hostId: String, sessionId: String)
  case bot(hostId: String, botId: String)
  case botChat(hostId: String, botId: String, chatId: String)
  case other
}

/// Resolved destination when jumping from an artifact to the session that created or edits it.
public enum ArtifactSessionTarget: Equatable, Hashable, Sendable {
  case session(hostId: String, sessionId: String)
  case bot(hostId: String, botId: String)
  case botChat(hostId: String, botId: String, chatId: String)

  public var route: ArtifactNavigationRoute {
    switch self {
    case .session(let hostId, let sessionId):
      .session(hostId: hostId, sessionId: sessionId)
    case .bot(let hostId, let botId):
      .bot(hostId: hostId, botId: botId)
    case .botChat(let hostId, let botId, let chatId):
      .botChat(hostId: hostId, botId: botId, chatId: chatId)
    }
  }
}

/// Decides how jumping from an artifact viewer to a session mutates the single root navigation
/// stack so the viewer never registers nested `.navigationDestination(item:)` modifiers or pushes
/// duplicate screens for the session already directly underneath it.
public enum ArtifactSessionNavigation {
  public enum Action: Equatable, Sendable {
    /// Pop the current route to reveal the matching session or Bot chat already directly below.
    case popBack
    /// Push the target route onto the root navigation stack.
    case push(ArtifactSessionTarget)
  }

  /// Resolves the destination route for a session jumped to from an artifact, routing Bot main
  /// chats to `.bot` / `.botChat` and regular/work/subagent sessions to `.session`.
  public static func resolveTarget(
    hostId: String,
    sessionId: String,
    isBotMain: Bool,
    botHomeHostId: String? = nil,
    botId: String? = nil,
    botChatId: String? = nil,
    isDefaultBotChat: Bool = true
  ) -> ArtifactSessionTarget {
    if isBotMain, let botId, !botId.isEmpty {
      let homeId = (botHomeHostId?.isEmpty == false ? botHomeHostId : nil) ?? hostId
      if !isDefaultBotChat, let botChatId, !botChatId.isEmpty {
        return .botChat(hostId: homeId, botId: botId, chatId: botChatId)
      }
      return .bot(hostId: homeId, botId: botId)
    }
    return .session(hostId: hostId, sessionId: sessionId)
  }

  /// Computes whether navigating from the current artifact screen to `target` should pop back to
  /// an existing screen directly below or push a new route on the root stack.
  public static func plan(
    target: ArtifactSessionTarget,
    currentPath: [ArtifactNavigationRoute],
    splitSelection: (hostId: String, sessionId: String)? = nil,
    defaultBotChatId: String? = nil,
    hasBackButton: Bool = true
  ) -> Action {
    guard hasBackButton else { return .push(target) }

    if currentPath.count >= 2 {
      let below = currentPath[currentPath.count - 2]
      if matches(below, target: target, defaultBotChatId: defaultBotChatId) {
        return .popBack
      }
    }

    if currentPath.count == 1,
      let splitSelection,
      case .session(let hostId, let sessionId) = target,
      splitSelection.hostId == hostId,
      splitSelection.sessionId == sessionId
    {
      return .popBack
    }

    return .push(target)
  }

  private static func matches(
    _ route: ArtifactNavigationRoute,
    target: ArtifactSessionTarget,
    defaultBotChatId: String?
  ) -> Bool {
    if route == target.route { return true }
    // `.bot(host, bot)` and `.botChat(host, bot, defaultChatId)` both present the default Bot chat.
    switch (route, target) {
    case (.bot(let h1, let b1), .botChat(let h2, let b2, let chatId)):
      return h1 == h2 && b1 == b2 && defaultBotChatId != nil && chatId == defaultBotChatId
    case (.botChat(let h1, let b1, let chatId), .bot(let h2, let b2)):
      return h1 == h2 && b1 == b2 && (defaultBotChatId == nil || chatId == defaultBotChatId)
    default:
      return false
    }
  }
}
