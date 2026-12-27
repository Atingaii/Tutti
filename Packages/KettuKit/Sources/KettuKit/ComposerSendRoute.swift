import Foundation

/// Delivery route chosen for a live online, non-switching composer send.
public enum ComposerSendRoute: Equatable, Sendable {
  /// Starts a new turn immediately via `sessions.prompt` with an optimistic bubble.
  case prompt
  /// Delivers via `sessions.queue`. When `optimistic` is true (idle commented or waiting-background
  /// sends), inserts an optimistic bubble and rolls it back if the host returns a queue item id.
  /// When `optimistic` is false (a turn is running), queues behind the active turn without inserting
  /// a premature optimistic bubble.
  case queue(optimistic: Bool)
  /// Queues via `sessions.queue` and steers into the running turn via `sessions.steer`.
  case queueAndSteer

  /// Resolves the host delivery route for an online, non-switching composer send.
  public static func resolve(
    isActivelyRunning: Bool,
    isWaitingBackground: Bool,
    hasComments: Bool,
    runningMode: RunningSendMode,
    supportsSteering: Bool
  ) -> ComposerSendRoute {
    if isActivelyRunning {
      let effectiveMode = runningMode.effectiveMode(supportsSteering: supportsSteering)
      return effectiveMode == .steer ? .queueAndSteer : .queue(optimistic: false)
    }
    if hasComments || isWaitingBackground {
      return .queue(optimistic: true)
    }
    return .prompt
  }

  /// True when `trimmedText` targets the ephemeral `/btw` side chat instead of the main turn.
  public static func isSideQuestion(
    trimmedText: String,
    hasSideChat: Bool,
    sessionCommands: [SlashCommand]
  ) -> Bool {
    trimmedText.hasPrefix("/btw ") && hasSideChat && !sessionCommands.contains { $0.name == "btw" }
  }
}
