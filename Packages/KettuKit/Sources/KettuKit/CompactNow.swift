import Foundation

/// Guard and standalone sender for Session info's "Compact now" action, keeping `/compact`
/// separate from the composer's draft, attachments, comments, and staged agent switch.
public enum CompactNow {
  public enum Blocked: Equatable, Sendable {
    case offline
    case running
    case editingQueue
    case unsupported
  }

  public static func check(
    isConnected: Bool,
    isCached: Bool,
    isActivelyRunning: Bool,
    isWaitingBackground: Bool,
    isRewinding: Bool,
    isPuttingBack: Bool,
    isEditingQueue: Bool,
    hasCompactCommand: Bool
  ) -> Blocked? {
    guard hasCompactCommand else { return .unsupported }
    guard isConnected, !isCached else { return .offline }
    guard !isActivelyRunning, !isWaitingBackground else { return .running }
    guard !isRewinding, !isPuttingBack, !isEditingQueue else { return .editingQueue }
    return nil
  }

  public static func send(
    sessionId: String,
    client: HostClient,
    requestId: String = PendingSend.next(
      after: nil, scope: "compact", message: PendingSend.message(text: "/compact"), options: "compact"
    ).requestId
  ) async throws {
    try await client.prompt(sessionId, content: [.text("/compact")], requestId: requestId)
  }
}
