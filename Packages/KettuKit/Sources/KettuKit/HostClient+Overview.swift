import Foundation

/// What a session made and said last, for the Overview and a session's hover card on the desktop.
public struct SessionOutputs: Decodable, Hashable, Sendable {
  public struct Artifact: Decodable, Hashable, Sendable {
    public var id: String
    public var title: String
  }

  /// The artifacts its turns wrote and did not delete, latest first.
  public var artifacts: [Artifact]
  /// The github.com pull requests and issues its replies link, latest first.
  public var references: [String]
  /// The start of its last reply, in Markdown.
  public var reply: String?
  /// How long its last ended turn took, in ms.
  public var turnMs: Double?
  /// Its latest plan's items; absent from older hosts.
  public var plan: [PlanItem]?
  /// When its running turn started; absent from older hosts.
  public var turnStartedAt: Double?

  public init(
    artifacts: [Artifact] = [], references: [String] = [], reply: String? = nil, turnMs: Double? = nil,
    plan: [PlanItem]? = nil, turnStartedAt: Double? = nil
  ) {
    self.artifacts = artifacts
    self.references = references
    self.reply = reply
    self.turnMs = turnMs
    self.plan = plan
    self.turnStartedAt = turnStartedAt
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    artifacts = (try? container.decodeIfPresent([Artifact].self, forKey: .artifacts)) ?? []
    references = (try? container.decodeIfPresent([String].self, forKey: .references)) ?? []
    reply = try? container.decodeIfPresent(String.self, forKey: .reply)
    turnMs = try? container.decodeIfPresent(Double.self, forKey: .turnMs)
    plan = try? container.decodeIfPresent([PlanItem].self, forKey: .plan)
    turnStartedAt = try? container.decodeIfPresent(Double.self, forKey: .turnStartedAt)
  }

  private enum CodingKeys: String, CodingKey {
    case artifacts, references, reply, turnMs, plan, turnStartedAt
  }
}

/// Kettu's own repository on GitHub as a host's GitHub CLI sees it.
public struct GitHubStarState: Decodable, Hashable, Sendable {
  /// Whether gh can star there; nil until the host has asked it, when a star tries anyway.
  public var gh: Bool?
  public var starred: Bool

  public init(gh: Bool?, starred: Bool) {
    self.gh = gh
    self.starred = starred
  }

  /// The state a `star.changed` event carries.
  public init?(event json: JSONValue) {
    guard json["type"]?.stringValue == "star.changed", let state = try? (json["state"] ?? .null).decode(as: Self.self)
    else { return nil }
    self = state
  }
}

extension HostClient {
  /// What the session made and said last: its artifacts, references, the start of its last reply,
  /// its plan and when its running turn started.
  public func sessionOutputs(_ sessionId: String) async throws -> SessionOutputs {
    try await call("sessions.outputs", ["sessionId": .string(sessionId)])
  }

  /// Whether the host's gh can star Kettu's repository and whether it is starred. The host reads gh
  /// once after this and says what it found with `star.changed`.
  public func starState() async throws -> GitHubStarState {
    try await call("star.state")
  }

  /// Stars Kettu's repository with the host's gh; false when gh could not.
  public func star() async throws -> Bool {
    try await call("star.add")
  }

  /// The user closed the star prompt, which the host's own prompts follow too.
  public func dismissStar() async throws {
    try await send("star.dismiss", .null)
  }

  /// The repository opened in a browser in place of a star, which ends the host's prompts too.
  public func starOpened() async throws {
    try await send("star.opened", .null)
  }
}
