import CryptoKit
import Foundation

/// A message sent to a session or a Bot whose answer has not come: it may have arrived. Its
/// `requestId` is kept with what was sent, so the same message sent again carries it and the host
/// runs it once, and the host is asked whether the first one arrived.
public struct PendingSend: Codable, Hashable, Sendable {
  public let requestId: String
  /// What it was to, as its host knows it: the id of a session or a Bot.
  public let scope: String
  /// Fingerprints of the message, and of what else decides how it runs, such as the model.
  public let message: String
  public let options: String
  /// It went out and no answer came, so it is neither done nor failed.
  public private(set) var unsure: Bool

  public init(scope: String, message: String, options: String, requestId: String = UUID().uuidString.lowercased()) {
    self.requestId = requestId
    self.scope = scope
    self.message = message
    self.options = options
    unsure = false
  }

  /// The send of a message: the one that waits for its answer when nothing of it changed, else a
  /// new one.
  public static func next(after before: PendingSend?, scope: String, message: String, options: String)
    -> PendingSend
  {
    if let before, before.scope == scope, before.message == message, before.options == options { return before }
    return PendingSend(scope: scope, message: message, options: options)
  }

  /// What to keep of the send after it failed with `error`, for the message sent again; nil once
  /// the host refused it, since it did not run. One that may have arrived before is kept whatever
  /// the next try ends with: the host can refuse that one and still have run the first.
  public func failed(with error: any Error) -> PendingSend? {
    if Self.mayHaveArrived(error) {
      var kept = self
      kept.unsure = true
      return kept
    }
    return unsure ? self : nil
  }

  /// Whether the message went out and nothing is known of what became of it. `offline` is thrown
  /// before anything is sent.
  public static func mayHaveArrived(_ error: any Error) -> Bool {
    switch error {
    case let error as HostRequestError:
      // An answer that could not be read is one the host gave.
      error.reply != nil || ["timeout", "host_restarted", "host_offline", "unavailable"].contains(error.code)
    case is DecodingError: true
    case let error as URLError: [.timedOut, .networkConnectionLost].contains(error.code)
    default: false
    }
  }

  /// A short text that is the same for the same values.
  public static func fingerprint(_ value: some Encodable) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = (try? encoder.encode(value)) ?? Data()
    return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  /// The fingerprint of what the user wrote and put in a box: its text but for the white space
  /// around it, the host's records of its attachments, the words of what it mentions, and its
  /// comments on passages.
  public static func message(
    text: String, attachments: [String] = [], surfaces: [String] = [], comments: [PassageComment] = []
  ) -> String {
    fingerprint([
      [text.trimmingCharacters(in: .whitespacesAndNewlines)], attachments, surfaces,
      comments.flatMap { [$0.passage, $0.note] },
    ])
  }

  /// How long to wait before each time the host is asked, for half an hour in all.
  public static let waits: [Duration] =
    [.zero, .seconds(2), .seconds(5), .seconds(10), .seconds(30)] + Array(repeating: .seconds(60), count: 30)

  /// Asks the host until it says the message arrived. False once `isCurrent` says nobody waits for
  /// it any more, the host is too old to tell, or it took too long. A host that has not got the
  /// message is asked again, since it can still be on its way.
  @MainActor
  public func confirm(
    with client: HostClient,
    isCurrent: @MainActor () -> Bool,
    wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async -> Bool {
    for duration in Self.waits {
      if duration > .zero {
        do { try await wait(duration) } catch { return false }
      }
      guard isCurrent() else { return false }
      do {
        if try await client.checkSend(requestId, to: scope) { return isCurrent() }
      } catch let error as HostRequestError where error.code == "unknown_method" {
        return false
      } catch {
        // Not reached now; asked again.
      }
    }
    return false
  }
}

extension PendingSend {
  /// What became of a send the app closed on, as the host says.
  public enum Fate: Equatable, Sendable {
    case arrived
    /// The host never ran it.
    case missing
    /// The host is too old to tell.
    case unknown
  }

  /// Asks the host until it can say. Nil when cancelled or the host was not reached for too long,
  /// so the send stays kept and is asked about again.
  @MainActor
  public func fate(
    with client: HostClient,
    wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async -> Fate? {
    for duration in Self.waits {
      if duration > .zero {
        do { try await wait(duration) } catch { return nil }
      }
      guard !Task.isCancelled else { return nil }
      do {
        if let ran = try await client.sendRan(requestId, to: scope) { return ran ? .arrived : .missing }
      } catch let error as HostRequestError where error.code == "unknown_method" {
        return .unknown
      } catch {
        // Not reached now; asked again.
      }
    }
    return nil
  }
}

/// Sends from places that keep no draft on disk, each message once: one whose answer never came
/// keeps its `requestId`, which the same message sent again from there carries.
@MainActor
public final class SendOnce {
  public static let shared = SendOnce()

  private struct Key: Hashable {
    let place: String
    let hostId: String
    let scope: String
    let message: String
  }

  private var kept: [Key: PendingSend] = [:]
  private let wait: @MainActor (Duration) async throws -> Void

  public init(wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
    self.wait = wait
  }

  /// Runs `send` with the message's `requestId`. `place` is the control it is sent from, `scope`
  /// the id of what it is to, and `sent` holds everything that decides what runs. `arrived` is
  /// called when the send failed for want of an answer and the host said later that it had come.
  /// With `untilAnswered` the id stays until an answer comes, for a send whose answer the caller
  /// needs, such as the session it made: the host gives it to the same send again.
  public func callAsFunction<T>(
    from place: String, on hostId: String, to scope: String, sent: some Encodable, client: HostClient,
    untilAnswered: Bool = false, arrived: @escaping @MainActor () -> Void = {},
    send: @MainActor (_ requestId: String) async throws -> T
  ) async throws -> T {
    let message = PendingSend.fingerprint(sent)
    let key = Key(place: place, hostId: hostId, scope: scope, message: message)
    let made = PendingSend.next(after: kept[key], scope: scope, message: message, options: "")
    do {
      let result = try await send(made.requestId)
      kept[key] = nil
      return result
    } catch {
      kept[key] = made.failed(with: error)
      if let pending = kept[key], !made.unsure, !untilAnswered { ask(pending, key, client, arrived) }
      throw error
    }
  }

  /// Hands work from the session `origin` to a new one on `hostId`, in a new worktree when one is
  /// given. The same work handed over again after a lost answer gets the session and the worktree
  /// the first try made.
  public func startSession(
    from origin: String, on hostId: String, agentId: String, projectPath: String?, prompt: [UserContent],
    worktree: NewWorktree?, client: HostClient
  ) async throws -> SessionSummary {
    let sent: JSONValue = [
      "origin": .string(origin), "agentId": .string(agentId), "projectPath": projectPath.map(JSONValue.string) ?? .null,
      "prompt": try JSONValue(encoding: prompt), "worktree": worktree?.json ?? .null,
    ]
    return try await self(
      from: "delegate", on: hostId, to: "sessions.create", sent: sent, client: client, untilAnswered: true,
      send: {
        try await client.createSession(
          agentId: agentId, projectPath: projectPath, prompt: prompt, worktree: worktree, requestId: $0)
      })
  }

  /// Starts the session `start` asks for on `hostId`. The same start sent again after a lost answer
  /// gets the session the first try made, with its worktree.
  public func startSession(_ start: SessionStart, on hostId: String, client: HostClient) async throws -> SessionSummary
  {
    try await self(
      from: "new-session", on: hostId, to: "sessions.create", sent: try start.asked, client: client,
      untilAnswered: true,
      send: {
        try await client.createSession(
          agentId: start.agentId, projectPath: start.projectPath, options: start.options, prompt: start.prompt,
          preparedId: start.preparedId, parentId: start.parentId, worktree: start.worktree, role: start.role,
          provider: start.provider, requestId: $0)
      })
  }

  private func ask(
    _ pending: PendingSend, _ key: Key, _ client: HostClient, _ arrived: @escaping @MainActor () -> Void
  ) {
    Task {
      let came = await pending.confirm(
        with: client, isCurrent: { self.kept[key]?.requestId == pending.requestId }, wait: wait)
      guard came else { return }
      kept[key] = nil
      arrived()
    }
  }
}

/// A session the user starts from a page of its own: what the host is sent, and what the user chose
/// of it.
public struct SessionStart: Sendable {
  /// What the user picked. The page fills in the rest from what it last read of the host, which can
  /// be something else after the drop that lost an answer: the host's prepared session goes with
  /// the connection, and its options with it.
  public struct Picks: Hashable, Sendable {
    public var options: [String: ConfigValue]
    public var provider: SessionProviderArg?
    /// What a new worktree is cut from; nil is wherever the project stands.
    public var base: String?

    public init(options: [String: ConfigValue] = [:], provider: SessionProviderArg? = nil, base: String? = nil) {
      self.options = options
      self.provider = provider
      self.base = base
    }
  }

  public var agentId: String
  public var projectPath: String?
  public var prompt: [UserContent]
  public var options: [String: ConfigValue]
  public var preparedId: String?
  public var parentId: String?
  public var worktree: NewWorktree?
  public var role: String?
  public var provider: SessionProviderArg?
  public var picks: Picks

  public init(
    agentId: String, projectPath: String?, prompt: [UserContent], options: [String: ConfigValue] = [:],
    preparedId: String? = nil, parentId: String? = nil, worktree: NewWorktree? = nil, role: String? = nil,
    provider: SessionProviderArg? = nil, picks: Picks
  ) {
    self.agentId = agentId
    self.projectPath = projectPath
    self.prompt = prompt
    self.options = options
    self.preparedId = preparedId
    self.parentId = parentId
    self.worktree = worktree
    self.role = role
    self.provider = provider
    self.picks = picks
  }

  /// What makes two starts the same one: only what the user asked for.
  var asked: JSONValue {
    get throws {
      var asked: JSONObject = [
        "agentId": .string(agentId), "prompt": try JSONValue(encoding: prompt),
        "options": .object(picks.options.mapValues(\.json)),
      ]
      asked["projectPath"] = projectPath.map(JSONValue.string)
      asked["parentId"] = parentId.map(JSONValue.string)
      asked["role"] = role.map(JSONValue.string)
      // Kettu's own models go as null, which is not the same as no pick.
      asked["provider"] = picks.provider.map { ["picked": $0.json] }
      if let worktree {
        asked["worktree"] = [
          "base": picks.base.map(JSONValue.string) ?? .null, "branch": worktree.branch.map(JSONValue.string) ?? .null,
        ]
      }
      return .object(asked)
    }
  }
}
