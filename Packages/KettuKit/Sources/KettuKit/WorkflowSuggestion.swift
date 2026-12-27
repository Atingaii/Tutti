import Foundation

// The cards the workflow tools leave in a session, and what a task started from one delivers back
// to it, as `src/shared/workflow.ts` and `src/shared/thread.ts` shape them. Hosts before 0.1.15
// have neither.

/// A card an agent's workflow tool shows in its session: a workflow suggested to run a
/// requirement through (`start`), or one it wrote for the user to keep (`save`).
public struct WorkflowSuggestion: Decodable, Hashable, Sendable, Identifiable {
  public enum Purpose: String, Codable, Hashable, Sendable {
    case start, save
    case unknown

    public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
  }

  /// Where the workflow comes from: the library, a Marketplace listing, or a draft the agent wrote
  /// for this one requirement.
  public enum Source: Hashable, Sendable, Decodable {
    case library(workflowId: String)
    case marketplace(
      listingId: String, version: String, handle: String, slug: String, official: Bool, installs: Int?)
    case draft(draftId: String)
    case unknown

    private enum Keys: String, CodingKey {
      case kind, workflowId, listingId, version, handle, slug, official, installs, draftId
    }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: Keys.self)
      switch try c.decode(String.self, forKey: .kind) {
      case "library": self = .library(workflowId: try c.decode(String.self, forKey: .workflowId))
      case "marketplace":
        self = .marketplace(
          listingId: try c.decode(String.self, forKey: .listingId),
          version: try c.decode(String.self, forKey: .version),
          handle: try c.decode(String.self, forKey: .handle), slug: try c.decode(String.self, forKey: .slug),
          official: try c.decode(Bool.self, forKey: .official),
          installs: try c.decodeIfPresent(Int.self, forKey: .installs))
      case "draft": self = .draft(draftId: try c.decode(String.self, forKey: .draftId))
      default: self = .unknown
      }
    }
  }

  /// A tool the workflow names, as the card shows it.
  public struct Tool: Decodable, Hashable, Sendable {
    /// `mcp` or `skill`.
    public var kind: String
    /// As the workflow names it: a name the host keeps, or a Marketplace entry's id.
    public var ref: String
    public var title: String
    public var description: String?
    /// What the user does on the card before Start: `none`, `sign-in` or `keys`.
    public var setup: String
    /// The server Start installs or the host keeps, as the host listed it; nil for a skill, and
    /// when it does not read.
    public var server: CatalogServer?

    enum CodingKeys: String, CodingKey { case kind, ref, title, description, setup, server }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      kind = try c.decode(String.self, forKey: .kind)
      ref = try c.decode(String.self, forKey: .ref)
      title = try c.decode(String.self, forKey: .title)
      description = try c.decodeIfPresent(String.self, forKey: .description)
      setup = try c.decode(String.self, forKey: .setup)
      server = try? c.decodeIfPresent(CatalogServer.self, forKey: .server)
    }
  }

  /// What the card says under the chart.
  public struct Facts: Codable, Hashable, Sendable {
    /// How long the workflow took on this host, the middle of its finished runs; nil before one.
    public var pastMs: Double?
    public var runs: Int
    /// The task works in a new worktree; false in the project folder; nil for one to keep.
    public var worktree: Bool?
  }

  /// One thing Start does, in order, which the card ticks off.
  public struct Progress: Decodable, Hashable, Sendable {
    public enum Item: Hashable, Sendable, Decodable {
      /// A tool that signs in is connected.
      case connected(ref: String, title: String)
      /// A Marketplace workflow goes into the library.
      case add(name: String, version: String)
      case install(ref: String, tool: String, title: String)
      /// Approves what the card drew and starts the task.
      case start(step: String)
      case unknown

      private enum Keys: String, CodingKey { case kind, ref, title, name, version, tool, step }

      public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "connected":
          self = .connected(
            ref: try c.decode(String.self, forKey: .ref), title: try c.decode(String.self, forKey: .title))
        case "add":
          self = .add(
            name: try c.decode(String.self, forKey: .name), version: try c.decode(String.self, forKey: .version))
        case "install":
          self = .install(
            ref: try c.decode(String.self, forKey: .ref), tool: try c.decode(String.self, forKey: .tool),
            title: try c.decode(String.self, forKey: .title))
        case "start": self = .start(step: try c.decode(String.self, forKey: .step))
        default: self = .unknown
        }
      }
    }

    public enum State: String, Codable, Hashable, Sendable {
      case waiting, running, done, failed
      case unknown

      public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
    }

    public var item: Item
    public var state: State
    public var error: String?
  }

  /// The user's answer, kept on the host.
  public enum Answer: Hashable, Sendable, Decodable {
    case waiting
    case starting([Progress])
    /// Stopped at a failed item; Start again retries from it.
    case failed([Progress])
    case started(taskId: String, items: [Progress])
    /// Do it here.
    case declined
    case saved(workflowId: String)
    case notSaved
    case unknown

    private enum Keys: String, CodingKey { case kind, items, taskId, workflowId }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: Keys.self)
      let items = { try c.decode([Progress].self, forKey: .items) }
      switch try c.decode(String.self, forKey: .kind) {
      case "waiting": self = .waiting
      case "starting": self = .starting(try items())
      case "failed": self = .failed(try items())
      case "started": self = .started(taskId: try c.decode(String.self, forKey: .taskId), items: try items())
      case "declined": self = .declined
      case "saved": self = .saved(workflowId: try c.decode(String.self, forKey: .workflowId))
      case "not_saved": self = .notSaved
      default: self = .unknown
      }
    }
  }

  /// What a client may answer: Start (Retry after a failed item), Do it here (`decline`), another
  /// workflow, Use it instead (`reconsider`), and Save or Don't save for a workflow to keep.
  public enum Reply: String, Hashable, Sendable {
    case start, decline, another, reconsider, save
    case notSave = "not_save"
  }

  public var id: String
  public var sessionId: String
  public var purpose: Purpose
  public var source: Source
  /// The workflow the card draws; Start and Save approve this and nothing else.
  public var workflow: Workflow
  public var hash: String
  /// The library lacks an approval of `hash`, so Start or Save approves it.
  public var approves: Bool
  public var task: String
  public var title: String?
  /// Only hosts that still pick a pace send one, and its reason with it.
  public var pace: Pace?
  public var paceReason: String?
  /// The agent that suggested or wrote it.
  public var agentId: String
  public var tools: [Tool]
  public var facts: Facts
  public var answer: Answer
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?
  public var createdAt: Double

  /// The card a `workflows.suggestion` event carries: an answer, or Start's progress.
  public init?(event json: JSONValue) {
    guard json["type"]?.stringValue == "workflows.suggestion",
      let card = try? (json["suggestion"] ?? .null).decode(as: Self.self)
    else { return nil }
    self = card
  }
}

/// A task started from this session's suggestion card ended: what it delivered, as it stood then.
/// It waits for no answer. `written` names the agent that wrote the task's workflow, which offers
/// Save and Publish once the task is done.
public struct TaskDeliveryEntry: Decodable, Hashable, Sendable {
  public enum Status: String, Codable, Hashable, Sendable {
    case done, dropped, cancelled

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .done)
    }
  }

  public enum Deliverable: Hashable, Sendable, Decodable {
    case pullRequest(url: String)
    /// The latest document of a step.
    case document(artifactId: String, version: Int, title: String)
    /// A file a step made, at its absolute path on the host.
    case file(title: String, detail: String?, path: String)
    case link(title: String, detail: String?, url: String)

    private enum Keys: String, CodingKey { case kind, url, artifactId, version, title, detail, path }

    public init(from decoder: any Decoder) throws {
      let c = try decoder.container(keyedBy: Keys.self)
      switch try c.decode(String.self, forKey: .kind) {
      case "pull_request": self = .pullRequest(url: try c.decode(String.self, forKey: .url))
      case "document":
        self = .document(
          artifactId: try c.decode(String.self, forKey: .artifactId), version: try c.decode(Int.self, forKey: .version),
          title: try c.decode(String.self, forKey: .title))
      case "file":
        self = .file(
          title: try c.decode(String.self, forKey: .title), detail: try c.decodeIfPresent(String.self, forKey: .detail),
          path: try c.decode(String.self, forKey: .path))
      case "link":
        self = .link(
          title: try c.decode(String.self, forKey: .title), detail: try c.decodeIfPresent(String.self, forKey: .detail),
          url: try c.decode(String.self, forKey: .url))
      case let kind:
        throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown deliverable \(kind)")
      }
    }
  }

  public struct Written: Codable, Hashable, Sendable {
    public var agentId: String
  }

  public var id: String
  public var taskId: String
  public var title: String
  public var status: Status
  /// The steps that ran, and how long the task took from its start.
  public var steps: Int
  public var durationMs: Double
  public var deliverables: [Deliverable]
  public var written: Written?
  /// When the user last asked the session's agent to publish that workflow.
  public var publishAsked: Double?
}

extension HostClient {
  /// The workflow cards the session's agent left. Hosts before 0.1.15 throw `unknown_method`.
  public func workflowSuggestions(_ sessionId: String) async throws -> [WorkflowSuggestion] {
    let list: [JSONValue] = try await call("workflows.suggestions", ["sessionId": .string(sessionId)])
    return list.compactMap { try? $0.decode(as: WorkflowSuggestion.self) }
  }

  /// The file a card drew, for View file. Hosts before 0.1.15 throw `unknown_method`.
  public func workflowSuggestionFile(_ id: String) async throws -> String {
    let result = try await channel.request("workflows.suggestionFile", ["id": .string(id)])
    return result["text"]?.stringValue ?? ""
  }

  /// Answers a card. Start answers once it is under way, `workflows.suggestion` events following
  /// its items; `agentId` and `options` are the first step's agent and its values as the session
  /// runs them. Hosts before 0.1.15 throw `unknown_method`.
  public func answerWorkflowSuggestion(
    _ id: String, reply: WorkflowSuggestion.Reply, agentId: String? = nil, options: [String: ConfigValue] = [:]
  ) async throws -> WorkflowSuggestion {
    var params: JSONObject = ["id": .string(id), "answer": .string(reply.rawValue)]
    if let agentId { params["agentId"] = .string(agentId) }
    if !options.isEmpty { params["options"] = .object(options.mapValues(\.json)) }
    return try await call("workflows.answerSuggestion", .object(params))
  }

  /// Save as my workflow: the workflow an agent wrote for a task that ended done, into the
  /// library. Hosts before 0.1.15 throw `unknown_method`.
  public func saveTaskWorkflow(_ taskId: String) async throws -> WorkflowEntry {
    try await call("tasks.saveWorkflow", ["taskId": .string(taskId)])
  }

  /// Publish to the Marketplace: asks the agent of the conversation the task started from to make
  /// that workflow general and publish it, which waits for the user in its card. Hosts before
  /// 0.1.15 throw `unknown_method`.
  public func publishTaskWorkflow(_ taskId: String) async throws {
    try await send("tasks.publishWorkflow", ["taskId": .string(taskId)])
  }
}
