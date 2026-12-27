import Foundation

/// A held message was written for an agent the session cannot go to yet. It stays where it is, and
/// so does what is behind it.
public struct HeldMessageWaits: Error {
  public init() {}
}

extension SessionDraft.Held {
  /// The agent picked in the composer when a message was written, which runs it however much later
  /// it goes.
  public struct Switch: Codable, Hashable, Sendable {
    public var agentId: String
    /// The values chosen for that agent, such as its model.
    public var options: [String: ConfigValue]
    public var summarize: Bool
    /// Nil leaves the provider to the computer.
    public var provider: SessionProviderArg?

    public init(
      agentId: String, options: [String: ConfigValue] = [:], summarize: Bool = false,
      provider: SessionProviderArg? = nil
    ) {
      self.agentId = agentId
      self.options = options
      self.summarize = summarize
      self.provider = provider
    }

    /// What a message for this switch does next in a session.
    public enum Step: Equatable, Sendable {
      /// The session is where the message wants it, so it queues like any other.
      case queue
      /// Only values differ, which are set before it queues.
      case setOptions([String: ConfigValue])
      case switchAgent
      /// The turn under way is not the picked agent's, or runs with other values.
      case wait
    }

    /// Whether the session already runs on this switch's agent and provider.
    public func matches(agentId current: String, provider currentProvider: SessionProviderView?) -> Bool {
      let sameProvider =
        switch provider {
        case nil: true
        case .official: currentProvider == nil
        case .provider(let view):
          view.providerId == currentProvider?.providerId && view.model == currentProvider?.model
        }
      return agentId == current && sameProvider
    }

    public func step(
      agentId current: String, provider currentProvider: SessionProviderView?, config: [ConfigOption],
      isBusy: Bool, awaitingSwitch: SessionDraft.Held.Switch? = nil
    ) -> Step {
      if let awaitingSwitch, !awaitingSwitch.matches(agentId: current, provider: currentProvider) {
        return .wait
      }
      guard matches(agentId: current, provider: currentProvider) else { return isBusy ? .wait : .switchAgent }
      let differing = options.filter { id, value in
        config.contains { $0.id == id && $0.value != value }
      }
      if differing.isEmpty { return .queue }
      return isBusy ? .wait : .setOptions(differing)
    }
  }
}

/// How a held message with a switch reached the computer.
public enum HeldDelivery: Equatable, Sendable {
  /// It began the picked agent's turn.
  case switched
  /// It joined the queue, by this id unless it had arrived before.
  case queued(String?)
}

extension HostClient {
  /// Sends a held message to the agent it was written for, never to another. `requestId` is one
  /// for both ways, so a message the computer has already runs once.
  public func sendHeld(
    _ sessionId: String, content: [UserContent], comments: QueuedComments? = nil, requestId: String,
    to target: SessionDraft.Held.Switch, step: SessionDraft.Held.Switch.Step
  ) async throws -> HeldDelivery {
    switch step {
    case .wait:
      throw HeldMessageWaits()
    case .switchAgent:
      do {
        try await switchAgent(
          sessionId, agentId: target.agentId, content: content, options: target.options,
          summarize: target.summarize, provider: target.provider, requestId: requestId)
      } catch let error as HostRequestError where error.code == "busy" {
        throw HeldMessageWaits()
      }
      return .switched
    case .setOptions(let values):
      do {
        for (id, value) in values { try await setConfigOption(sessionId, optionId: id, value: value) }
      } catch let error as HostRequestError where error.code == "busy" {
        throw HeldMessageWaits()
      }
    case .queue:
      break
    }
    return .queued(try await queue(sessionId, content: content, comments: comments, requestId: requestId))
  }
}
