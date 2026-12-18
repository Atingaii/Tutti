import Foundation

// Workflows and the tasks that run through them, as the host shares them: a workflow is a
// flowchart of steps, a task runs one requirement through it, each agent step in a session of its
// own. Field names match the host's JSON; times are milliseconds since 1970. Kinds and states this
// version does not know decode as `unknown`, so a newer host never fails a whole task.

extension RawRepresentable where RawValue == String {
  init(lenient decoder: any Decoder, or fallback: Self) throws {
    self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? fallback
  }
}

/// How fast or careful a task should be; handed to every agent that picks, nothing more.
public enum Pace: String, Codable, Hashable, Sendable, CaseIterable {
  case quick, balanced, thorough

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .balanced) }
}

public enum StepBy: String, Codable, Hashable, Sendable {
  case agent, you, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

/// What a step must hand in: a document artifact, a conclusion among its outcomes, or a note.
public enum HandIn: String, Codable, Hashable, Sendable {
  case document, outcome, note, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

public enum TaskEnd: String, Codable, Hashable, Sendable {
  case done, dropped, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

/// One arrow of a step: where an outcome goes, to steps or to the task's end.
public struct WorkflowOutcome: Codable, Hashable, Sendable {
  public var name: String
  /// The steps it starts, several at once for parallel work; empty when it ends the task.
  public var to: [String]
  public var end: TaskEnd?
  /// This arrow's own send-back limit, when it points back; the workflow's otherwise.
  public var limit: Int?
}

/// The MCP servers and Skills a step's session is handed, by the names Kettu knows them by.
public struct StepTools: Codable, Hashable, Sendable {
  public var mcp: [String]
  public var skills: [String]
}

public struct WorkflowStep: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  /// What to do; on a person's step, what to ask them.
  public var prompt: String
  public var by: StepBy
  public var handIn: HandIn
  public var outcomes: [WorkflowOutcome]
  /// The person approves what it hands in before its arrow is followed.
  public var youReview: Bool
  /// Free text for whoever picks the step's agent.
  public var hint: String?
  /// The steps it reviews, whose agent and model it must not share.
  public var reviewOf: [String]
  public var tools: StepTools
}

/// A workflow's name, description and step names in another language.
public struct WorkflowLocale: Codable, Hashable, Sendable {
  public var name: String?
  public var description: String?
  public var steps: [String: String]?
}

public struct Workflow: Codable, Hashable, Sendable {
  public var format: Int
  public var name: String
  public var description: String
  public var locales: [String: WorkflowLocale]
  public var sendBackLimit: Int
  /// In forward order; the first is the start. An arrow to itself or an earlier step sends back.
  public var steps: [WorkflowStep]

  /// The step's index, nil when the workflow has none by that id.
  public func stepIndex(_ stepId: String) -> Int? { steps.firstIndex { $0.id == stepId } }

  /// Whether an outcome of `from` points back: to itself or an earlier step.
  public func isBack(from stepId: String, _ outcome: WorkflowOutcome) -> Bool {
    guard let at = stepIndex(stepId) else { return false }
    return outcome.to.contains { (stepIndex($0) ?? .max) <= at }
  }

  /// A step's name in `locale` when the workflow has one, else the file's own.
  public func stepName(_ stepId: String, locale: String? = nil) -> String {
    if let locale, let own = locales[locale]?.steps?[stepId] { return own }
    return steps.first { $0.id == stepId }?.name ?? stepId
  }

  /// The workflow's name and description in `locale`, falling back to the file's own.
  public func text(locale: String? = nil) -> (name: String, description: String) {
    let own = locale.flatMap { locales[$0] }
    return (own?.name ?? name, own?.description ?? description)
  }
}

/// Where the validator found a problem: a path such as `steps[2].outcomes[0].to`, and why.
public struct WorkflowProblem: Codable, Hashable, Sendable {
  public var at: String
  public var message: String
}

/// Official workflows ship with Kettu; the rest are the user's, by how they came.
public enum WorkflowSource: String, Codable, Hashable, Sendable {
  case official, github, file, agent, user, community, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

public enum WorkflowOrigin: Hashable, Sendable, Decodable {
  /// The file's page or raw URL as given.
  case github(url: String)
  /// The file name the user picked.
  case file(name: String)
  case agent(sessionId: String, agentId: String)
  /// A listing of the Kettu Marketplace, at the version written into the library.
  case community(listingId: String, version: String, handle: String, slug: String)
  case unknown

  private enum Keys: String, CodingKey { case kind, url, name, sessionId, agentId, listingId, version, handle, slug }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .kind) {
    case "github": self = .github(url: try c.decode(String.self, forKey: .url))
    case "file": self = .file(name: try c.decode(String.self, forKey: .name))
    case "agent":
      self = .agent(
        sessionId: try c.decode(String.self, forKey: .sessionId), agentId: try c.decode(String.self, forKey: .agentId))
    case "community":
      self = .community(
        listingId: try c.decode(String.self, forKey: .listingId), version: try c.decode(String.self, forKey: .version),
        handle: try c.decode(String.self, forKey: .handle), slug: try c.decode(String.self, forKey: .slug))
    default: self = .unknown
    }
  }
}

/// Whether a workflow may start tasks: an official one always; one of the library only while its
/// content is the one the user approved. `changed` was approved, then changed.
public enum WorkflowApproval: String, Codable, Hashable, Sendable {
  case official, approved, pending, changed, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

/// Who does a step: an agent with its model and effort; nil ones leave the agent's own.
public struct StepPick: Codable, Hashable, Sendable {
  public var agentId: String
  public var model: String?
  public var effort: String?

  public init(agentId: String, model: String?, effort: String?) {
    self.agentId = agentId
    self.model = model
    self.effort = effort
  }

  public func encode(to encoder: any Encoder) throws {
    // The host checks for null, not a missing key, when the agent's own is meant.
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(agentId, forKey: .agentId)
    try c.encode(model, forKey: .model)
    try c.encode(effort, forKey: .effort)
  }
}

public struct WorkflowEntry: Decodable, Hashable, Sendable, Identifiable {
  public var id: String
  public var source: WorkflowSource
  /// Nil when the file does not read; `problems` says why.
  public var workflow: Workflow?
  /// The workflow's name, or the file's when it does not read.
  public var name: String
  /// Empty for one that can be used.
  public var problems: [WorkflowProblem]
  public var approval: WorkflowApproval
  /// SHA-256 of the file as read, hex; what an approval names.
  public var hash: String
  public var origin: WorkflowOrigin?
  /// The file on the host; nil for an official workflow.
  public var file: String?
  public var addedAt: Double?
  /// When the current or last approved version was approved; nil before approval or on an older record or host.
  public var approvedAt: Double?
  /// When an approved workflow's file changed; nil while unchanged, unapproved, or on an older host.
  public var changedAt: Double?
  /// Who does each step for every task of this workflow, by step id; Auto for the rest.
  public var pins: [String: StepPick]
  /// Whether this workflow is enabled in the workflow menu; omitted by older hosts (treated as true).
  public var enabled: Bool?

  /// Whether this workflow is currently enabled.
  public var isEnabled: Bool { enabled ?? true }

  /// It reads, has no problem, is enabled and is approved, so a new task may use it.
  public var usable: Bool {
    workflow != nil && problems.isEmpty && isEnabled && (approval == .official || approval == .approved)
  }
}

/// What a changed workflow was when the user last approved it, returned when the workflow is read
/// so clients can show what changed, when it was approved and when it changed.
public struct ApprovedWorkflow: Decodable, Hashable, Sendable {
  /// SHA-256 of the approved file as read, hex.
  public var hash: String
  /// The approved YAML file; nil when the approval predates keeping a copy.
  public var text: String?
  /// The parsed approved workflow; nil when `text` is absent or no longer reads.
  public var workflow: Workflow?
  /// When this version was approved; nil when the record predates keeping the time.
  public var approvedAt: Double?
  /// When the file changed after approval; nil while unchanged.
  public var changedAt: Double?
}

/// A workflow's entry with the file's text as read, for its page; the text is nil for an official
/// one, and `approved` carries what was approved before the file changed.
public struct WorkflowFile: Decodable, Hashable, Sendable {
  public var entry: WorkflowEntry
  public var text: String?
  /// What was approved before the file changed; nil while unapproved, unchanged, or from an older host.
  public var approved: ApprovedWorkflow?
}

/// A GitHub workflow read again; a changed file waits for approval again.
public struct WorkflowRefresh: Decodable, Hashable, Sendable {
  public var entry: WorkflowEntry
  public var changed: Bool
}

public struct WorkflowSettings: Decodable, Hashable, Sendable {
  public struct Agent: Decodable, Hashable, Sendable {
    public var agentId: String
    /// Auto may pick it.
    public var allowed: Bool
    /// What `allowed` is with no choice made: on for a subscription, off for an API key.
    public var byDefault: Bool
  }

  /// Agents of ordinary sessions see list_workflows and suggest_workflow.
  public var suggest: Bool
  /// The Claude Code and Codex agents and whether Auto may pick them; disabled ones are left out.
  public var agents: [Agent]
}

// Tasks.

public enum TaskStatus: String, Codable, Hashable, Sendable {
  case running, done, dropped, cancelled, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

/// A step's state as the progress ring draws it: `done` green, `running` fox orange, `needsYou`
/// amber, `error` red, the rest gray.
public enum StepState: String, Codable, Hashable, Sendable {
  case notReached = "not_reached"
  case waiting, running
  case needsYou = "needs_you"
  case error, done, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

/// How a round's agent was chosen.
public enum PickedBy: Hashable, Sendable, Decodable {
  /// New session's tray or the suggestion card.
  case first
  case taskPin
  case workflowPin
  /// The step that handed off to it.
  case agent(stepId: String, roundId: String, agentId: String)
  /// A step sent back keeps its person.
  case previous(roundId: String)
  /// A person's step.
  case person
  case unknown

  private enum Keys: String, CodingKey { case kind, stepId, roundId, agentId }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .kind) {
    case "first": self = .first
    case "task_pin": self = .taskPin
    case "workflow_pin": self = .workflowPin
    case "agent":
      self = .agent(
        stepId: try c.decode(String.self, forKey: .stepId), roundId: try c.decode(String.self, forKey: .roundId),
        agentId: try c.decode(String.self, forKey: .agentId))
    case "previous": self = .previous(roundId: try c.decode(String.self, forKey: .roundId))
    case "person": self = .person
    default: self = .unknown
    }
  }
}

/// A round's state: `queued` waits for a free session, `starting` opens its session, `working` until
/// its report, `picking` until it picked who does the next steps, `reviewing` while the person
/// reviews what it handed in, `person` while a person's step waits for its answer, `stuck` while it
/// waits for Retry, `done` once its arrow was followed, `stopped` when a send back, the end or a
/// cancel stopped it.
public enum RoundState: String, Codable, Hashable, Sendable {
  case queued, starting, working, picking, reviewing, person, stuck, done, stopped, unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

public enum StuckReason: String, Codable, Hashable, Sendable {
  /// An arrow back was taken as often as it may be.
  case sendBackLimit = "send_back_limit"
  /// The session stopped without reporting, once after a reminder.
  case noReport = "no_report"
  /// The session stopped without picking, once after a reminder.
  case noPick = "no_pick"
  /// Three picks in a row did not hold.
  case picksRefused = "picks_refused"
  /// Its session was deleted.
  case sessionGone = "session_gone"
  /// Its session could not start.
  case startFailed = "start_failed"
  /// Merging a branch at the end conflicted or failed.
  case mergeFailed = "merge_failed"
  case unknown

  public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .unknown) }
}

/// What a round was sent back with, shown on top of its session and given to its agent.
public struct SentBack: Decodable, Hashable, Sendable {
  /// The step that sent it back, or its own for a review.
  public var stepId: String
  public var roundId: String
  /// Nil for a review sent back.
  public var outcome: String?
  public var note: String?
  /// The open comments on the document it handed in, for a review sent back.
  public var comments: [String]
  /// `agent` or `person`.
  public var by: String
  /// Times this arrow was taken now, and how often it may be.
  public var count: Int
  public var limit: Int
}

/// The document artifact a round handed in, at the version it handed in.
public struct HandedDocument: Decodable, Hashable, Sendable {
  public var artifactId: String
  public var version: Int
  public var title: String
}

public struct RoundView: Decodable, Hashable, Sendable, Identifiable {
  public struct Stuck: Decodable, Hashable, Sendable {
    public var reason: StuckReason
    public var detail: String?
  }

  /// Branches still to merge at a join, and the files that conflict.
  public struct Merge: Decodable, Hashable, Sendable {
    public var branches: [String]
    public var conflicts: [String]
    public var error: String?
  }

  public var id: String
  public var stepId: String
  /// The step's round, from 1.
  public var n: Int
  public var state: RoundState
  /// Nil on a person's step.
  public var by: StepPick?
  public var pickedBy: PickedBy
  /// Why the picking agent chose it.
  public var reason: String?
  public var sessionId: String?
  /// The branch it works on: the task's, or a parallel branch's; nil outside Git.
  public var branch: String?
  public var queuedAt: Double
  public var startedAt: Double?
  public var endedAt: Double?
  public var outcome: String?
  public var note: String?
  public var document: HandedDocument?
  public var sentBack: SentBack?
  public var stuck: Stuck?
  /// The session asks the person something: a permission, a question or a plan.
  public var asking: Bool
  public var merge: Merge?
}

/// Why a step that should start cannot.
public enum BlockedReason: Hashable, Sendable, Decodable {
  /// The agent's plan limit is reached; the step starts at the reset.
  case limit(agentId: String, resetsAt: Double?)
  /// `why` is disabled, removed, harness, model, effort, no_kettu or not_ready.
  case unusable(agentId: String, why: String)
  /// No agent Auto may pick.
  case noAgent
  /// No agent handed off to it, so it needs a pin.
  case noPicker
  /// It waits for that round's agent to pick.
  case picking(roundId: String)
  case unknown

  private enum Keys: String, CodingKey { case kind, agentId, resetsAt, why, roundId }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .kind) {
    case "limit":
      self = .limit(
        agentId: try c.decode(String.self, forKey: .agentId),
        resetsAt: try c.decodeIfPresent(Double.self, forKey: .resetsAt))
    case "unusable":
      self = .unusable(
        agentId: try c.decode(String.self, forKey: .agentId), why: try c.decode(String.self, forKey: .why))
    case "no_agent": self = .noAgent
    case "no_picker": self = .noPicker
    case "picking": self = .picking(roundId: try c.decode(String.self, forKey: .roundId))
    default: self = .unknown
    }
  }
}

/// A pick made for a step ahead of its start.
public struct HeldPick: Decodable, Hashable, Sendable {
  public var by: StepPick
  public var pickedBy: PickedBy
  public var reason: String?
}

/// A step waiting to start: at a join, for a pick, or blocked.
public struct WaitingView: Decodable, Hashable, Sendable {
  public var stepId: String
  public var since: Double
  public var blocked: BlockedReason?
  /// The pick it will start with, when one was made ahead.
  public var pick: HeldPick?
}

/// What waits for the person on a task, newest last.
public enum TaskNeed: Hashable, Sendable, Decodable {
  /// A person's step waits for its answer.
  case person(stepId: String, roundId: String)
  /// What a step handed in waits for the person's review.
  case review(stepId: String, roundId: String)
  /// A step's session asks a permission, a question or a plan.
  case asking(stepId: String, roundId: String, sessionId: String)
  case blocked(stepId: String, reason: BlockedReason)
  case stuck(stepId: String, roundId: String, reason: StuckReason, detail: String?)
  /// Merging the branches at the end conflicted or failed.
  case endMerge(stepId: String, conflicts: [String], error: String?)
  case unknown

  private enum Keys: String, CodingKey { case kind, stepId, roundId, sessionId, reason, detail, conflicts, error }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let step = { try c.decode(String.self, forKey: .stepId) }
    let round = { try c.decode(String.self, forKey: .roundId) }
    switch try c.decode(String.self, forKey: .kind) {
    case "person": self = .person(stepId: try step(), roundId: try round())
    case "review": self = .review(stepId: try step(), roundId: try round())
    case "asking":
      self = .asking(stepId: try step(), roundId: try round(), sessionId: try c.decode(String.self, forKey: .sessionId))
    case "blocked": self = .blocked(stepId: try step(), reason: try c.decode(BlockedReason.self, forKey: .reason))
    case "stuck":
      self = .stuck(
        stepId: try step(), roundId: try round(), reason: try c.decode(StuckReason.self, forKey: .reason),
        detail: try c.decodeIfPresent(String.self, forKey: .detail))
    case "end_merge":
      self = .endMerge(
        stepId: try step(), conflicts: try c.decode([String].self, forKey: .conflicts),
        error: try c.decodeIfPresent(String.self, forKey: .error))
    default: self = .unknown
    }
  }

  /// The step it is about; nil for one this version does not know.
  public var stepId: String? {
    switch self {
    case .person(let id, _), .review(let id, _), .asking(let id, _, _), .blocked(let id, _), .stuck(let id, _, _, _),
      .endMerge(let id, _, _):
      id
    case .unknown: nil
    }
  }
}

/// An arrow the task took: solid lines on the flowchart; a send back counts its trips.
public struct ArrowView: Decodable, Hashable, Sendable {
  public var from: String
  public var outcome: String
  public var to: [String]
  public var back: Bool
  public var taken: Int
  /// For an arrow back.
  public var limit: Int?
}

public struct TaskNote: Decodable, Hashable, Sendable {
  public var at: Double
  public var text: String
}

public struct TaskStepSummary: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var state: StepState
  public var rounds: Int
  /// The agent of its latest round; nil before one, or on a person's step.
  public var agentId: String?
  public var sessionId: String?
  public var startedAt: Double?
  public var endedAt: Double?
}

/// A task as a list row shows it.
public struct TaskSummary: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var projectPath: String
  public var title: String
  public var workflowId: String
  public var workflowName: String
  public var status: TaskStatus
  public var end: TaskEnd?
  public var steps: [TaskStepSummary]
  /// The step furthest along the workflow that started, 1-based, for step/total; nil before any.
  public var at: Int?
  public var needsYou: Bool
  public var error: Bool
  public var running: Bool
  /// The task's own branch and worktree; nil outside Git.
  public var branch: String?
  public var worktreePath: String?
  public var agents: [String]
  public var pinnedAt: Double?
  public var archivedAt: Double?
  public var unread: Bool
  public var createdAt: Double
  public var updatedAt: Double
  /// When it ended; nil while it runs and from an older host.
  public var endedAt: Double?
  /// The session whose suggestion card started it; nil from an older host.
  public var from: TaskView.From?
}

/// A task with everything its page shows; its summary's fields read through it.
@dynamicMemberLookup
public struct TaskView: Decodable, Hashable, Sendable, Identifiable {
  public struct From: Codable, Hashable, Sendable {
    public var sessionId: String
  }

  public var summary: TaskSummary
  public var text: String
  public var pace: Pace
  public var paceReason: String?
  /// The workflow as it was when the task started; later changes never reach it.
  public var workflow: Workflow
  public var workflowHash: String
  public var pins: [String: StepPick]
  public var notes: [TaskNote]
  public var rounds: [RoundView]
  public var waiting: [WaitingView]
  public var arrows: [ArrowView]
  public var needs: [TaskNeed]
  /// The session whose agent suggested it, when it came from a suggestion card.
  public var from: From?
  /// What it delivered so far: its pull requests, each step's latest document, then the files and
  /// links the steps reported; nil from an older host.
  public var deliverables: [TaskDeliveryEntry.Deliverable]?

  private enum Keys: String, CodingKey {
    case text, pace, paceReason, workflow, workflowHash, pins, notes, rounds, waiting, arrows, needs, from,
      deliverables
  }

  public init(from decoder: any Decoder) throws {
    summary = try TaskSummary(from: decoder)
    let c = try decoder.container(keyedBy: Keys.self)
    text = try c.decode(String.self, forKey: .text)
    pace = try c.decode(Pace.self, forKey: .pace)
    paceReason = try c.decodeIfPresent(String.self, forKey: .paceReason)
    workflow = try c.decode(Workflow.self, forKey: .workflow)
    workflowHash = try c.decode(String.self, forKey: .workflowHash)
    pins = try c.decode([String: StepPick].self, forKey: .pins)
    notes = try c.decode([TaskNote].self, forKey: .notes)
    rounds = try c.decode([RoundView].self, forKey: .rounds)
    waiting = try c.decode([WaitingView].self, forKey: .waiting)
    arrows = try c.decode([ArrowView].self, forKey: .arrows)
    needs = try c.decode([TaskNeed].self, forKey: .needs)
    from = try c.decodeIfPresent(From.self, forKey: .from)
    // A kind this app does not know is left out rather than failing the page.
    deliverables = try c.decodeIfPresent([JSONValue].self, forKey: .deliverables)?.compactMap {
      try? $0.decode(as: TaskDeliveryEntry.Deliverable.self)
    }
  }

  public var id: String { summary.id }

  public subscript<T>(dynamicMember keyPath: KeyPath<TaskSummary, T>) -> T { summary[keyPath: keyPath] }
}

/// What starts a task, as New session or a suggestion card chose it.
public struct TaskStart: Encodable, Hashable, Sendable {
  public struct Worktree: Encodable, Hashable, Sendable {
    /// The ref to cut from.
    public var base: String
    /// The branch's name; the host names it when nil.
    public var branch: String?

    public init(base: String, branch: String?) {
      self.base = base
      self.branch = branch
    }
  }

  public struct From: Encodable, Hashable, Sendable {
    public var sessionId: String
  }

  public var projectPath: String
  public var workflowId: String
  public var text: String
  public var title: String?
  public var pace: Pace
  public var paceReason: String?
  /// The first step's agent and its option values, as New session's tray chose them.
  public var agentId: String
  public var options: [String: ConfigValue]
  /// Who does steps for this task only, by step id.
  public var pins: [String: StepPick]?
  /// The task's worktree in a Git repository.
  public var worktree: Worktree?
  /// The session whose agent suggested it.
  public var from: From?

  public init(
    projectPath: String, workflowId: String, text: String, title: String? = nil, pace: Pace,
    paceReason: String? = nil, agentId: String, options: [String: ConfigValue] = [:],
    pins: [String: StepPick]? = nil, worktree: Worktree? = nil, fromSession: String? = nil
  ) {
    self.projectPath = projectPath
    self.workflowId = workflowId
    self.text = text
    self.title = title
    self.pace = pace
    self.paceReason = paceReason
    self.agentId = agentId
    self.options = options
    self.pins = pins
    self.worktree = worktree
    from = fromSession.map { From(sessionId: $0) }
  }
}

/// A step session's link to its task, on its summary.
public struct SessionTaskRef: Codable, Hashable, Sendable {
  public var taskId: String
  public var stepId: String
  public var roundId: String
}

// The checks Kettu shows on a report's or a pick's card.

/// One check of a report or a pick: `check` names it, as `step_open` or `model`.
public struct CheckLine: Decodable, Hashable, Sendable {
  public var check: String
  public var ok: Bool
  /// What did not hold, for the agent and the card.
  public var detail: String?
}

/// What happens after an accepted report or pick, for the card's last line.
public enum CheckNext: Hashable, Sendable, Decodable {
  /// The person reviews what it handed in.
  case review
  /// It picks who does these.
  case pick(steps: [String])
  case start(steps: [String])
  /// These wait for other branches.
  case wait(steps: [String])
  case person(steps: [String])
  case end(TaskEnd)
  /// Refused: fix and report or pick again.
  case retry
  /// Refused too often: the task waits for the person.
  case stuck
  case unknown

  private enum Keys: String, CodingKey { case kind, steps, end }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let steps = { try c.decode([String].self, forKey: .steps) }
    switch try c.decode(String.self, forKey: .kind) {
    case "review": self = .review
    case "pick": self = .pick(steps: try steps())
    case "start": self = .start(steps: try steps())
    case "wait": self = .wait(steps: try steps())
    case "person": self = .person(steps: try steps())
    case "end": self = .end(try c.decode(TaskEnd.self, forKey: .end))
    case "retry": self = .retry
    case "stuck": self = .stuck
    default: self = .unknown
    }
  }
}
