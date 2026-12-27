import Foundation
import Observation

/// How a failed delivery of an offline-held message affects the local held queue.
public enum HeldMessageFailureDisposition: Equatable, Sendable {
  /// The message was not transmitted (or draining was cancelled, or it waits for its agent): keep
  /// this message and all trailing messages in the held queue and stop draining until the next
  /// reconnect or trigger.
  case keepAndStop
  /// The delivery outcome is uncertain (for example, the connection dropped mid-flight or timed
  /// out), or the session can no longer drain: remove this message from the held queue, restore it
  /// to the composer so the user can review and retry without risking silent duplicate delivery,
  /// and stop draining so trailing unsent messages remain safely persisted in the held queue.
  case putBackAndStop
  /// The host explicitly refused this message while the session remains live: remove it from the
  /// held queue, restore it to the composer, and continue draining subsequent held messages.
  case putBackAndContinue
}

/// Coordinates offline-held messages for a single session so each message stays in the queue and on
/// disk until the host confirms receipt, preventing data loss on crash/termination and preventing
/// duplicate delivery from re-entrant or concurrent drain triggers.
@Observable
@MainActor
public final class HeldMessageQueue<Message: Identifiable> where Message.ID: Hashable {
  /// Queued messages awaiting host confirmation, oldest first.
  public private(set) var messages: [Message] = []

  /// Identifier of the message currently awaiting host confirmation, if any.
  public private(set) var inFlightId: Message.ID?

  /// Active drain task; non-nil while a serialized drain loop is running so concurrent triggers are
  /// coalesced instead of issuing duplicate RPCs.
  @ObservationIgnored private var drainTask: Task<Void, Never>?

  public init() {}

  /// Whether a drain loop is currently active.
  public var isDraining: Bool { drainTask != nil }

  /// Restores persisted held messages (for example on session initialization) without starting a
  /// drain.
  public func restore(_ restored: [Message]) {
    messages = restored
  }

  /// Appends a new offline-held message at the tail of the queue.
  public func append(_ message: Message) {
    messages.append(message)
  }

  /// Removes a queued message that is not currently in flight, returning it if removed.
  /// Returns nil when the message is missing or currently awaiting host confirmation.
  @discardableResult
  public func remove(id: Message.ID) -> Message? {
    guard inFlightId != id, let index = messages.firstIndex(where: { $0.id == id }) else {
      return nil
    }
    return messages.remove(at: index)
  }

  /// Takes every queued message out, oldest first, as when one they all depend on was refused.
  public func takeAll() -> [Message] {
    let taken = messages.filter { $0.id != inFlightId }
    messages.removeAll { $0.id != inFlightId }
    return taken
  }

  /// Classifies how a delivery failure should update the held queue and whether draining continues.
  public static func failureDisposition(
    for error: any Error,
    canContinue: Bool
  ) -> HeldMessageFailureDisposition {
    if error is CancellationError || error is HeldMessageWaits {
      return .keepAndStop
    }
    if let hostError = error as? HostRequestError {
      switch hostError.code {
      case "offline":
        return .keepAndStop
      case "host_restarted", "timeout":
        return .putBackAndStop
      default:
        return canContinue ? .putBackAndContinue : .putBackAndStop
      }
    }
    if let urlError = error as? URLError {
      switch urlError.code {
      case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
        .dataNotAllowed, .internationalRoamingOff:
        return .keepAndStop
      default:
        return .putBackAndStop
      }
    }
    return canContinue ? .putBackAndContinue : .putBackAndStop
  }

  /// Starts draining `messages` oldest-first when no drain is already running.
  ///
  /// Each message remains in `messages` (and therefore in `DraftStore`) until `send` succeeds.
  /// After each confirmed delivery—or after moving a refused/ambiguous message back to the
  /// composer—`persistAndFlush` is awaited before attempting the next message so disk state stays
  /// consistent across crashes or app suspension.
  ///
  /// Returns the started task, or `nil` when a drain is already active, `canSend()` is false, or
  /// the queue is empty.
  @discardableResult
  public func startDrain(
    canSend: @escaping @MainActor () -> Bool,
    send: @escaping @MainActor (Message) async throws -> Void,
    onPutBack: @escaping @MainActor (Message, any Error) -> Void,
    persistAndFlush: @escaping @MainActor () async -> Void
  ) -> Task<Void, Never>? {
    guard drainTask == nil, canSend(), !messages.isEmpty else { return nil }
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      defer {
        self.inFlightId = nil
        self.drainTask = nil
      }
      while !Task.isCancelled {
        guard canSend(), let next = self.messages.first else { break }
        self.inFlightId = next.id
        do {
          try await send(next)
        } catch {
          self.inFlightId = nil
          switch Self.failureDisposition(for: error, canContinue: canSend()) {
          case .keepAndStop:
            return
          case .putBackAndStop:
            self.removeUnconditionally(id: next.id)
            onPutBack(next, error)
            await persistAndFlush()
            return
          case .putBackAndContinue:
            self.removeUnconditionally(id: next.id)
            onPutBack(next, error)
            await persistAndFlush()
            continue
          }
        }
        self.inFlightId = nil
        self.removeUnconditionally(id: next.id)
        await persistAndFlush()
      }
    }
    drainTask = task
    return task
  }

  /// Requests cancellation of any active drain loop without dropping unconfirmed messages.
  public func cancelDrain() {
    drainTask?.cancel()
  }

  private func removeUnconditionally(id: Message.ID) {
    if let index = messages.firstIndex(where: { $0.id == id }) {
      messages.remove(at: index)
    }
  }
}
