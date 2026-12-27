import Foundation

// Non-blocking Agent inbox messages (`agentInbox.*` RPCs and `agentInbox.changed` events),
// matching the KettuAI/Kettu#5400 wire contract (`src/shared/agent-inbox.ts`).

/// Semantic kind of a non-blocking message posted by an agent or generated on turn completion/failure.
public enum AgentInboxKind: String, Codable, CaseIterable, Hashable, Sendable {
  case handOff = "hand_off"
  case defaultChosen = "default_chosen"
  case report = "report"
  case failed = "failed"

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = AgentInboxKind(rawValue: raw) ?? .report
  }

  /// Semantic UI tone for list tags and reading header pills.
  public var tone: AgentInboxTone {
    switch self {
    case .handOff, .defaultChosen: .info
    case .report: .ok
    case .failed: .danger
    }
  }
}

/// Detail renderer layout requested for an `AgentInboxItem`.
public enum AgentInboxRenderKind: String, Codable, CaseIterable, Hashable, Sendable {
  case question
  case pick
  case approval
  case decision

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = AgentInboxRenderKind(rawValue: raw) ?? .question
  }
}

/// Visual tone shared across blocking and non-blocking Inbox tags.
public enum AgentInboxTone: String, Codable, CaseIterable, Hashable, Sendable {
  case wait
  case danger
  case info
  case ok
}

/// Lifecycle state of an `AgentInboxItem`.
public enum AgentInboxStatus: String, Codable, Hashable, Sendable {
  case open
  case done

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = AgentInboxStatus(rawValue: raw) ?? .open
  }
}

/// Filter parameter for `agentInbox.list`.
public enum AgentInboxListStatus: String, Codable, Hashable, Sendable {
  case open
  case done
  case all
}

/// Visual preview attached to an `AgentInboxOption`.
/// Blobs are loaded through `sessions.blob({ sessionId, hash })`, identical to `DecisionEntry`.
public struct AgentInboxOptionPreview: Codable, Hashable, Sendable {
  public enum Kind: String, Codable, Hashable, Sendable {
    case artifact
    case image
    case html
    case unknown

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = Kind(rawValue: raw) ?? .unknown
    }
  }

  public var kind: Kind
  /// Artifact id when `kind == .artifact`.
  public var artifactId: String?
  /// Artifact version locked at post time.
  public var artifactVersion: Int?
  /// Canvas frame id when `kind == .artifact`.
  public var frame: String?
  /// Session blob SHA-256 of the copied source image (`kind == .image`).
  public var blob: String?
  /// MIME type of `blob`.
  public var mimeType: String?
  /// Session blob SHA-256 of the copied HTML document (`kind == .html`).
  public var htmlBlob: String?
  /// Inline HTML string when supplied directly without a blob hash.
  public var html: String?
  /// Session blob SHA-256 of the rendered PNG preview image.
  public var pngBlob: String?
  /// Natural pixel dimensions when known.
  public var width: Int?
  public var height: Int?

  public init(
    kind: Kind,
    artifactId: String? = nil,
    artifactVersion: Int? = nil,
    frame: String? = nil,
    blob: String? = nil,
    mimeType: String? = nil,
    htmlBlob: String? = nil,
    html: String? = nil,
    pngBlob: String? = nil,
    width: Int? = nil,
    height: Int? = nil
  ) {
    self.kind = kind
    self.artifactId = artifactId
    self.artifactVersion = artifactVersion
    self.frame = frame
    self.blob = blob
    self.mimeType = mimeType
    self.htmlBlob = htmlBlob
    self.html = html
    self.pngBlob = pngBlob
    self.width = width
    self.height = height
  }

  /// Best session blob hash for displaying a raster image preview (`pngBlob` or `blob`).
  public var preferredImageBlob: String? {
    if let pngBlob, !pngBlob.isEmpty { return pngBlob }
    if let blob, !blob.isEmpty { return blob }
    return nil
  }

  private enum CodingKeys: String, CodingKey {
    case kind, artifactId, artifactVersion, version, frame, blob, blobId, mimeType, mime, htmlBlob, html, pngBlob,
      width,
      height
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .unknown
    artifactId = try c.decodeIfPresent(String.self, forKey: .artifactId)
    artifactVersion =
      try c.decodeIfPresent(Int.self, forKey: .artifactVersion) ?? c.decodeIfPresent(Int.self, forKey: .version)
    frame = try c.decodeIfPresent(String.self, forKey: .frame)
    blob = try c.decodeIfPresent(String.self, forKey: .blob) ?? c.decodeIfPresent(String.self, forKey: .blobId)
    mimeType =
      try c.decodeIfPresent(String.self, forKey: .mimeType) ?? c.decodeIfPresent(String.self, forKey: .mime)
    htmlBlob = try c.decodeIfPresent(String.self, forKey: .htmlBlob)
    html = try c.decodeIfPresent(String.self, forKey: .html)
    pngBlob = try c.decodeIfPresent(String.self, forKey: .pngBlob)
    width = try c.decodeIfPresent(Int.self, forKey: .width)
    height = try c.decodeIfPresent(Int.self, forKey: .height)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(kind, forKey: .kind)
    try c.encodeIfPresent(artifactId, forKey: .artifactId)
    try c.encodeIfPresent(artifactVersion, forKey: .artifactVersion)
    try c.encodeIfPresent(frame, forKey: .frame)
    try c.encodeIfPresent(blob, forKey: .blob)
    try c.encodeIfPresent(mimeType, forKey: .mimeType)
    try c.encodeIfPresent(htmlBlob, forKey: .htmlBlob)
    try c.encodeIfPresent(html, forKey: .html)
    try c.encodeIfPresent(pngBlob, forKey: .pngBlob)
    try c.encodeIfPresent(width, forKey: .width)
    try c.encodeIfPresent(height, forKey: .height)
  }
}

/// One selectable option inside a non-blocking Inbox message.
public struct AgentInboxOption: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var summary: String?
  public var recommended: Bool?
  public var pros: [String]?
  public var cons: [String]?
  public var preview: AgentInboxOptionPreview?

  public init(
    id: String,
    title: String,
    summary: String? = nil,
    recommended: Bool? = nil,
    pros: [String]? = nil,
    cons: [String]? = nil,
    preview: AgentInboxOptionPreview? = nil
  ) {
    self.id = id
    self.title = title
    self.summary = summary
    self.recommended = recommended
    self.pros = pros
    self.cons = cons
    self.preview = preview
  }
}

/// One structured key-value fact row displayed in the grouped facts card.
public struct AgentInboxFact: Codable, Hashable, Sendable {
  public var label: String
  public var value: String
  public var mono: Bool?

  public init(label: String, value: String, mono: Bool? = nil) {
    self.label = label
    self.value = value
    self.mono = mono
  }
}

/// Optional external action link card attached to a message (e.g., App Store Connect or PR URL).
public struct AgentInboxLink: Codable, Hashable, Sendable {
  public var label: String
  public var url: String
  public var subtitle: String?

  public init(label: String, url: String, subtitle: String? = nil) {
    self.label = label
    self.url = url
    self.subtitle = subtitle
  }
}

/// Artifact summary attached to an Inbox message or its completion outcome.
public struct AgentInboxArtifact: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var title: String
  public var kind: String?
  public var version: Int?

  public init(id: String, title: String, kind: String? = nil, version: Int? = nil) {
    self.id = id
    self.title = title
    self.kind = kind
    self.version = version
  }
}

/// User answer submitted via `agentInbox.answer` or recorded in `AgentInboxDone`.
/// Encodes as `"approve" | "decline" | "archive"` OR `{ "option"?: String, "text"?: String }`.
public enum AgentInboxAnswer: Codable, Hashable, Sendable {
  case approve
  case decline
  case archive
  case reply(option: String? = nil, text: String? = nil)

  private enum CodingKeys: String, CodingKey {
    case option, text
  }

  public init(from decoder: any Decoder) throws {
    if let single = try? decoder.singleValueContainer(), let raw = try? single.decode(String.self) {
      switch raw {
      case "approve":
        self = .approve
        return
      case "decline":
        self = .decline
        return
      case "archive":
        self = .archive
        return
      default:
        self = .reply(option: nil, text: raw)
        return
      }
    }
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let option = try c.decodeIfPresent(String.self, forKey: .option)
    let text = try c.decodeIfPresent(String.self, forKey: .text)
    self = .reply(option: option, text: text)
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .approve:
      var single = encoder.singleValueContainer()
      try single.encode("approve")
    case .decline:
      var single = encoder.singleValueContainer()
      try single.encode("decline")
    case .archive:
      var single = encoder.singleValueContainer()
      try single.encode("archive")
    case .reply(let option, let text):
      var c = encoder.container(keyedBy: CodingKeys.self)
      if let option, !option.isEmpty { try c.encode(option, forKey: .option) }
      if let text, !text.isEmpty { try c.encode(text, forKey: .text) }
    }
  }

  /// Wire `JSONValue` representation for RPC params.
  public var json: JSONValue {
    switch self {
    case .approve: return .string("approve")
    case .decline: return .string("decline")
    case .archive: return .string("archive")
    case .reply(let option, let text):
      var obj: JSONObject = [:]
      if let option, !option.isEmpty { obj["option"] = .string(option) }
      if let text, !text.isEmpty { obj["text"] = .string(text) }
      return .object(obj)
    }
  }
}

/// Recorded resolution attached to an `AgentInboxItem` once `status == .done`.
public struct AgentInboxDone: Codable, Hashable, Sendable {
  public var answer: AgentInboxAnswer
  /// Completion timestamp in epoch ms.
  public var at: Double
  /// Short localized or user-facing label (e.g., "Kept the default", "Merged", "Archived").
  public var label: String?
  /// Outcome note(s). Decodes both desktop's single `String` and `[String]` arrays.
  public var outcome: [String]?
  /// Artifacts referenced on completion. Decodes both `[AgentInboxArtifact]` and `[String]`.
  public var artifacts: [AgentInboxArtifact]?

  public init(
    answer: AgentInboxAnswer,
    at: Double,
    label: String? = nil,
    outcome: [String]? = nil,
    artifacts: [AgentInboxArtifact]? = nil
  ) {
    self.answer = answer
    self.at = at
    self.label = label
    self.outcome = outcome
    self.artifacts = artifacts
  }

  /// Joined outcome summary lines, or nil when empty.
  public var outcomeText: String? {
    let lines = (outcome ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
  }

  private enum CodingKeys: String, CodingKey {
    case answer, at, label, outcome, artifacts
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    answer = try c.decode(AgentInboxAnswer.self, forKey: .answer)
    at = try c.decode(Double.self, forKey: .at)
    label = try c.decodeIfPresent(String.self, forKey: .label)
    if let singleOutcome = try? c.decodeIfPresent(String.self, forKey: .outcome) {
      let trimmed = singleOutcome.trimmingCharacters(in: .whitespacesAndNewlines)
      outcome = trimmed.isEmpty ? nil : [trimmed]
    } else if let listOutcome = try? c.decodeIfPresent([String].self, forKey: .outcome) {
      let cleaned = listOutcome.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
      outcome = cleaned.isEmpty ? nil : cleaned
    } else {
      outcome = nil
    }
    if let structured = try? c.decodeIfPresent([AgentInboxArtifact].self, forKey: .artifacts) {
      artifacts = structured.isEmpty ? nil : structured
    } else if let ids = try? c.decodeIfPresent([String].self, forKey: .artifacts) {
      let mapped = ids.filter { !$0.isEmpty }.map { AgentInboxArtifact(id: $0, title: $0) }
      artifacts = mapped.isEmpty ? nil : mapped
    } else {
      artifacts = nil
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(answer, forKey: .answer)
    try c.encode(at, forKey: .at)
    try c.encodeIfPresent(label, forKey: .label)
    if let outcome, !outcome.isEmpty {
      if outcome.count == 1, let only = outcome.first {
        try c.encode(only, forKey: .outcome)
      } else {
        try c.encode(outcome, forKey: .outcome)
      }
    }
    try c.encodeIfPresent(artifacts, forKey: .artifacts)
  }
}

/// Sender kind for grouping messages in Inbox (`KettuAI/Kettu#12546`).
public enum AgentInboxSenderKind: String, Codable, CaseIterable, Hashable, Sendable {
  case session
  case routine
  case bot
  case task

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = AgentInboxSenderKind(rawValue: raw) ?? .session
  }
}

/// Identifies one Inbox sender row (a session, routine, Bot, or workflow task).
public struct AgentInboxSender: Codable, Hashable, Sendable {
  public var kind: AgentInboxSenderKind
  public var id: String

  public init(kind: AgentInboxSenderKind, id: String) {
    self.kind = kind
    self.id = id
  }

  public var json: JSONValue {
    ["kind": .string(kind.rawValue), "id": .string(id)]
  }
}

/// Pull request reference attached to an automatic turn-completion Inbox report.
public struct AgentInboxPullRequest: Codable, Hashable, Sendable {
  public var url: String
  public var repo: String
  public var number: Int

  public init(url: String, repo: String, number: Int) {
    self.url = url
    self.repo = repo
    self.number = number
  }
}

/// Turn completion metadata attached to automatic Inbox reports (`finished`).
public struct AgentInboxFinished: Codable, Hashable, Sendable {
  public var steps: Int
  public var durationMs: Double
  public var pullRequests: [AgentInboxPullRequest]?

  public init(steps: Int, durationMs: Double, pullRequests: [AgentInboxPullRequest]? = nil) {
    self.steps = steps
    self.durationMs = durationMs
    self.pullRequests = pullRequests
  }
}

/// Result returned by `agentInbox.list`, including `muted` when the host supports sender actions.
public struct AgentInboxListResponse: Equatable, Sendable {
  public var items: [AgentInboxItem]
  /// Present when the host supports sender-grouped Inbox (`mute` / `removeSender` / `restoreSender`).
  /// `nil` indicates an older host.
  public var muted: [AgentInboxSender]?

  public init(items: [AgentInboxItem], muted: [AgentInboxSender]? = nil) {
    self.items = items
    self.muted = muted
  }
}

/// Result returned by `agentInbox.removeSender`.
public struct AgentInboxRemoveSenderResult: Codable, Equatable, Sendable {
  public var removedIds: [String]
  public var undoUntil: Double

  public init(removedIds: [String], undoUntil: Double) {
    self.removedIds = removedIds
    self.undoUntil = undoUntil
  }
}

/// One non-blocking message from an agent in the unified Inbox (`agentInbox.*`).
public struct AgentInboxItem: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var sessionId: String
  public var taskId: String?
  public var routineId: String?
  public var projectPath: String?
  public var agentId: String?
  public var agentName: String?
  public var harness: String?
  public var botId: String?
  public var sender: AgentInboxSender?
  public var kind: AgentInboxKind
  public var renderKind: AgentInboxRenderKind
  public var title: String
  public var context: String?
  public var taskTitle: String
  /// Creation timestamp in epoch ms.
  public var createdAt: Double
  /// Last update timestamp in epoch ms.
  public var updatedAt: Double
  public var unread: Bool
  /// Optional snooze timestamp in epoch ms set by `agentInbox.later`.
  public var laterAt: Double?
  public var status: AgentInboxStatus
  public var options: [AgentInboxOption]?
  public var facts: [AgentInboxFact]?
  public var link: AgentInboxLink?
  public var suggestions: [String]?
  public var artifacts: [AgentInboxArtifact]?
  public var done: AgentInboxDone?
  public var finished: AgentInboxFinished?
  public var autoGenerated: Bool?
  public var turnId: String?

  public init(
    id: String,
    sessionId: String,
    taskId: String? = nil,
    routineId: String? = nil,
    projectPath: String? = nil,
    agentId: String? = nil,
    agentName: String? = nil,
    harness: String? = nil,
    botId: String? = nil,
    sender: AgentInboxSender? = nil,
    kind: AgentInboxKind,
    renderKind: AgentInboxRenderKind,
    title: String,
    context: String? = nil,
    taskTitle: String,
    createdAt: Double,
    updatedAt: Double,
    unread: Bool,
    laterAt: Double? = nil,
    status: AgentInboxStatus = .open,
    options: [AgentInboxOption]? = nil,
    facts: [AgentInboxFact]? = nil,
    link: AgentInboxLink? = nil,
    suggestions: [String]? = nil,
    artifacts: [AgentInboxArtifact]? = nil,
    done: AgentInboxDone? = nil,
    finished: AgentInboxFinished? = nil,
    autoGenerated: Bool? = nil,
    turnId: String? = nil
  ) {
    self.id = id
    self.sessionId = sessionId
    self.taskId = taskId
    self.routineId = routineId
    self.projectPath = projectPath
    self.agentId = agentId
    self.agentName = agentName
    self.harness = harness
    self.botId = botId
    self.sender = sender
    self.kind = kind
    self.renderKind = renderKind
    self.title = title
    self.context = context
    self.taskTitle = taskTitle
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.unread = unread
    self.laterAt = laterAt
    self.status = status
    self.options = options
    self.facts = facts
    self.link = link
    self.suggestions = suggestions
    self.artifacts = artifacts
    self.done = done
    self.finished = finished
    self.autoGenerated = autoGenerated
    self.turnId = turnId
  }

  /// Resolves the sender for grouping: uses `sender` when supplied by the host, otherwise falls
  /// back to `botId`, `routineId`, `taskId`, or `sessionId` for older hosts.
  public var resolvedSender: AgentInboxSender {
    if let sender, !sender.id.isEmpty { return sender }
    if let botId, !botId.isEmpty { return AgentInboxSender(kind: .bot, id: botId) }
    if let routineId, !routineId.isEmpty { return AgentInboxSender(kind: .routine, id: routineId) }
    if let taskId, !taskId.isEmpty { return AgentInboxSender(kind: .task, id: taskId) }
    return AgentInboxSender(kind: .session, id: sessionId)
  }

  /// True when this message was explicitly archived and should be hidden from the Inbox list and
  /// tab indicator. Requires `status == .done`, `done.answer == .archive`, and an English host
  /// `label` or `outcome` equal to `"Archived"`. Terminal closures like `"Handled in session"`,
  /// `"Superseded"`, `"Resolved"`, `"Retried"`, and `"Cancelled"` remain visible.
  public var isArchivedInInbox: Bool {
    guard status == .done, let done, done.answer == .archive else { return false }
    if done.label?.trimmingCharacters(in: .whitespacesAndNewlines) == "Archived" { return true }
    if done.outcome?.contains("Archived") == true { return true }
    return false
  }

  /// True while the item is snoozed via `agentInbox.later` relative to `nowMs`.
  public func isDeferred(nowMs: Double = Date.now.timeIntervalSince1970 * 1000) -> Bool {
    guard let laterAt else { return false }
    return laterAt > nowMs
  }

  /// Completion timestamp for Done tab ordering and day bucketing.
  public var doneAt: Double {
    done?.at ?? updatedAt
  }

  /// Recommended option when available, falling back to the first option.
  public var recommendedOption: AgentInboxOption? {
    guard let options, !options.isEmpty else { return nil }
    return options.first { $0.recommended == true } ?? options.first
  }

  /// True when at least one option includes a visual preview (image, artifact, or html).
  public var hasVisualPreviews: Bool {
    options?.contains { $0.preview != nil } == true
  }
}

/// Live push payload for `{ type: "agentInbox.changed", item?, removedId?, allRead?, muted? }`.
public struct AgentInboxChangedEvent: Codable, Hashable, Sendable {
  public var item: AgentInboxItem?
  public var removedId: String?
  public var allRead: Bool?
  public var muted: [AgentInboxSender]?

  public init(
    item: AgentInboxItem? = nil,
    removedId: String? = nil,
    allRead: Bool? = nil,
    muted: [AgentInboxSender]? = nil
  ) {
    self.item = item
    self.removedId = removedId
    self.allRead = allRead
    self.muted = muted
  }
}
