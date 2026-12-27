import Foundation

// A session's side chat: questions asked beside it and answered by an agent, never part of its
// conversation. The answers arrive in the session's `sideChat` field through its patches.

/// How a session's side questions are answered: Claude Code's own side question, an ephemeral
/// fork of the Codex thread, a hidden session given carried context, or, for `none`, by another
/// agent the user picks.
public enum SideChatRoute: String, Codable, Hashable, Sendable {
  case claude, codex, fork, hidden, none
  /// One a newer host answers by.
  case other

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .other) }
}

public struct SideChatView: Codable, Hashable, Sendable {
  public var route: SideChatRoute
  /// The agent the user picked to answer for a session whose route is `none`.
  public var answerAgent: String?
  /// Oldest first.
  public var entries: [SideChatEntry]
}

public struct SideChatEntry: Codable, Hashable, Sendable, Identifiable {
  public enum Status: String, Codable, Hashable, Sendable {
    case answering, answered, failed, stopped
    /// One a newer host reports, shown as ended.
    case other

    public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .other) }
  }

  /// What a read-only answer looked at first.
  public struct Step: Codable, Hashable, Sendable {
    /// `read`, `search`, `run` or `other`.
    public var kind: String
    public var title: String
  }

  /// Where the answer got the conversation: the agent's own side question (`agent`), the agent's
  /// fork of the session (`fork`), or a text copy Kettu built (`copy`).
  public struct Saw: Codable, Hashable, Sendable {
    public struct Copy: Codable, Hashable, Sendable {
      /// The turns the copy holds of the conversation's `total`.
      public var turns: Int
      public var total: Int
      /// The first request stands apart in it.
      public var first: Bool
      public var bytes: Int
    }

    public var source: String
    /// The turns the agent's compaction folded into a summary, which it did not see.
    public var compacted: Int
    public var copy: Copy?
    /// The route tried first, when the answer fell back from it: `claude`, `codex` or `fork`.
    public var fellBackFrom: String?
  }

  public var id: String
  public var question: String
  /// A passage of a reply the question is about.
  public var quote: String?
  /// The agent that answers it, another one for a session whose route is `none`.
  public var agentId: String
  public var route: SideChatRoute
  public var status: Status
  /// Markdown; grows while a streamed answer arrives.
  public var answer: String
  public var steps: [Step]
  public var saw: Saw?
  public var error: String?
  public var askedAt: Double
  public var answeredAt: Double?
}

/// An agent that can answer side questions for a session whose own agent cannot.
public struct SideChatAgent: Codable, Hashable, Sendable, Identifiable {
  public var agentId: String
  public var name: String

  public var id: String { agentId }
}

extension HostClient {
  /// Asks a side question; the answer arrives in the session's `sideChat`. `quote` is a passage of
  /// a reply it is about; `agentId` picks the agent that answers for a session whose route is
  /// `none`, and is kept. Hosts before 0.1.5 throw `unknown_method`.
  public func sideAsk(
    _ sessionId: String, question: String, quote: String? = nil, agentId: String? = nil, requestId: String? = nil
  ) async throws {
    var params: JSONObject = ["sessionId": .string(sessionId), "question": .string(question)]
    if let quote { params["quote"] = .string(quote) }
    if let agentId { params["agentId"] = .string(agentId) }
    if let requestId { params["requestId"] = .string(requestId) }
    try await send("sessions.sideAsk", .object(params))
  }

  /// Stops the side question being answered. Hosts before 0.1.5 throw `unknown_method`.
  public func sideStop(_ sessionId: String) async throws {
    try await send("sessions.sideStop", ["sessionId": .string(sessionId)])
  }

  /// Empties the side chat, or with `undo` brings back what the last clear emptied. Hosts before
  /// 0.1.5 throw `unknown_method`.
  public func sideClear(_ sessionId: String, undo: Bool = false) async throws {
    var params: JSONObject = ["sessionId": .string(sessionId)]
    if undo { params["undo"] = .bool(true) }
    try await send("sessions.sideClear", .object(params))
  }

  /// The agents on the host that can answer side questions for a session whose own cannot. Hosts
  /// before 0.1.5 throw `unknown_method`.
  public func sideAgents(_ sessionId: String) async throws -> [SideChatAgent] {
    let result = try await channel.request("sessions.sideAgents", ["sessionId": .string(sessionId)])
    return try (result["agents"] ?? []).decode()
  }
}
