import Foundation

// A session's exchanges with its model: how fast it writes and its latest request, which the
// session's view carries, and the Requests pane's pages, read from the agent's own record when
// asked (`src/shared/output-speed.ts`, `src/shared/model-requests.ts`).

/// How fast the model writes in a session, one reading per request of the main thread. A request
/// whose output did not stream is timed from when it was sent, waiting included, and `approx`.
public struct OutputSpeed: Codable, Hashable, Sendable {
  public struct Sample: Codable, Hashable, Sendable {
    /// Output tokens, thinking included.
    public var tokens: Int
    public var ms: Double
    public var approx: Bool
    /// From when it was sent to its first output; nil when that is not known.
    public var firstTokenMs: Double?
  }

  public struct Reading: Codable, Hashable, Sendable {
    /// Tokens per second.
    public var rate: Double
    public var approx: Bool
  }

  public struct Totals: Codable, Hashable, Sendable {
    public var tokens: Int
    public var ms: Double
    public var requests: Int
    /// How many of them were timed from when they were sent.
    public var approx: Int
    /// For the turn: the session's `turnStartedAt` its readings count from.
    public var since: Double?

    public var rate: Double { ms > 0 ? Double(tokens) * 1000 / ms : 0 }
  }

  public var last: Sample
  /// The latest readings, oldest first, at most 12.
  public var recent: [Reading]
  public var turn: Totals
  public var session: Totals
}

/// The main thread's latest request as the stream reported it, kept only while the session is open.
public struct LastRequest: Codable, Hashable, Sendable {
  /// When it went out.
  public var at: Double
  public var input: Int?
  public var cacheRead: Int?
  public var cacheWrite: Int?
  /// Nil while it runs.
  public var output: Int?
  public var ms: Double?

  public init(
    at: Double,
    input: Int? = nil,
    cacheRead: Int? = nil,
    cacheWrite: Int? = nil,
    output: Int? = nil,
    ms: Double? = nil
  ) {
    self.at = at
    self.input = input
    self.cacheRead = cacheRead
    self.cacheWrite = cacheWrite
    self.output = output
    self.ms = ms
  }
}

/// Where a session's requests are read from: `claude`, `codex`, `opencode`, `cline` or `acp`.
public typealias RequestsSource = String

public struct RequestTokens: Codable, Hashable, Sendable {
  /// Input not read from the cache.
  public var input: Int?
  public var cacheRead: Int?
  public var cacheWrite: Int?
  /// The part of `cacheWrite` kept for an hour, the rest for five minutes.
  public var cacheWrite1h: Int?
  public var output: Int?
  /// Thinking or reasoning, counted in `output`.
  public var reasoning: Int?

  /// All input, read from the cache or not; nil when none is known.
  public var inputTotal: Int? {
    if input == nil, cacheRead == nil, cacheWrite == nil { return nil }
    return (input ?? 0) + (cacheRead ?? 0) + (cacheWrite ?? 0)
  }
}

/// One request of a session to its model.
public struct ModelRequest: Codable, Hashable, Sendable, Identifiable {
  public enum Status: String, Codable, Hashable, Sendable {
    case done, running, failed
    case other

    public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .other) }
  }

  /// What a request did, such as one tool it called; repeats of one tool are counted.
  public struct Action: Codable, Hashable, Sendable {
    /// `thinking`, `read`, `search`, `edit`, `run`, `web`, `agent`, `reply` or `tool`.
    public var kind: String
    public var label: String
    public var count: Int
  }

  /// One thing it sent or received, shown as a line.
  public struct Part: Codable, Hashable, Sendable {
    /// `prompt`, `tool-result`, `attachment`, `thinking`, `text`, `tool-call` or `other`.
    public var kind: String
    public var label: String
    public var preview: String
    /// Its size in UTF-8 bytes, when it has one worth showing.
    public var bytes: Int?
    public var error: Bool?
    /// How many messages the line stands for, where it groups several of one kind.
    public var count: Int?
  }

  public struct Param: Codable, Hashable, Sendable {
    public var name: String
    public var value: String
  }

  /// The agent's own id for the request, stable within the session.
  public var id: String
  public var turnId: String
  public var sentAt: Double?
  public var endedAt: Double?
  public var model: String?
  public var params: [Param]
  public var requestId: String?
  public var stop: String?
  public var tokens: RequestTokens
  public var actions: [Action]
  public var sent: [Part]
  public var received: [Part]
  /// Messages carried over from the request before, and added by this one, when recorded.
  public var kept: Int?
  public var added: Int?
  public var status: Status
  public var error: String?
  /// How many of the agent's records Raw holds for it.
  public var records: Int
  /// What `modelRequestRaw(_:raw:full:)` reads its records by.
  public var raw: String
}

public struct RequestTurn: Codable, Hashable, Sendable, Identifiable {
  /// The agent's id for the prompt that started the turn.
  public var id: String
  /// Its place in the session, from 1, when the agent records it.
  public var index: Int?
  /// The start of the user's message, empty when the page does not reach it.
  public var prompt: String
  public var startedAt: Double?
  public var requests: [ModelRequest]
}

/// What every request starts with: the system prompt and the tools, or the agent's instructions.
public struct RequestsSystem: Codable, Hashable, Sendable {
  public struct Block: Codable, Hashable, Sendable {
    public var preview: String
    public var chars: Int
  }

  public struct ToolGroup: Codable, Hashable, Sendable {
    /// `builtin`, `mcp` or `other`.
    public var kind: String
    public var name: String
    public var tools: [String]
  }

  public struct ToolChange: Codable, Hashable, Sendable {
    public var at: Double?
    public var added: [String]
    public var removed: [String]
  }

  /// `system` or `instructions`.
  public var kind: String
  public var blocks: [Block]
  public var groups: [ToolGroup]
  public var toolCount: Int?
  public var changes: [ToolChange]
}

/// A page of a session's requests, counted back from where it starts.
public struct ModelRequestsPage: Codable, Hashable, Sendable {
  public var source: RequestsSource
  /// Oldest first; the first may continue a turn the next older page starts.
  public var turns: [RequestTurn]
  /// Reads the turns before these; nil at the start of the session.
  public var before: String?
}

/// What the whole record holds beyond its pages.
public struct ModelRequestsOverview: Codable, Hashable, Sendable {
  public var source: RequestsSource
  public var requests: Int?
  /// The agent's own reckoning at API prices, which a subscription is not charged.
  public var costUsd: Double?
  /// Every request's tokens added up.
  public var tokens: RequestTokens?
  public var system: RequestsSystem?
  /// Each turn's place in the session by its id, for an agent whose pages do not say.
  public var turns: [String: Int]?
}

/// The agent's records for one request, or for the system prompt and tools, as it wrote them.
public struct ModelRequestRaw: Codable, Hashable, Sendable {
  /// A string longer than 4096 characters stands as `{"\u{0}folded": <bytes>}` until read `full`.
  public var records: [JSONValue]
  public var folded: Bool
}

extension HostClient {
  /// A page of the session's requests, the latest first unless `before` names an older page's
  /// start; nil for an agent whose record cannot be read. Hosts before 0.1.12 throw
  /// `unknown_method`.
  public func modelRequests(_ sessionId: String, before: String? = nil) async throws -> ModelRequestsPage? {
    var params: JSONObject = ["sessionId": .string(sessionId)]
    if let before { params["before"] = .string(before) }
    return try await call("sessions.modelRequests", .object(params))
  }

  /// The request count, the cost the agent reckons and the system prompt and tools; nil as for
  /// `modelRequests`. Hosts before 0.1.12 throw `unknown_method`.
  public func modelRequestsOverview(_ sessionId: String) async throws -> ModelRequestsOverview? {
    try await call("sessions.modelRequestsOverview", ["sessionId": .string(sessionId)])
  }

  /// A request's records, `raw` as its page gave it or `system` for the system prompt and tools;
  /// long strings folded unless `full`. Hosts before 0.1.12 throw `unknown_method`.
  public func modelRequestRaw(_ sessionId: String, raw: String, full: Bool = false) async throws -> ModelRequestRaw {
    var params: JSONObject = ["sessionId": .string(sessionId), "raw": .string(raw)]
    if full { params["full"] = .bool(true) }
    return try await call("sessions.modelRequestRaw", .object(params))
  }
}
