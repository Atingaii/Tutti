import Foundation

/// One item of a session's conversation. A kind this version cannot draw, or one that does not
/// decode, becomes `unsupported`, shown as a card that says it is only shown on the host.
public indirect enum ThreadEntry: Hashable, Sendable, Identifiable {
  case user(UserEntry)
  case agent(AgentEntry)
  case thought(ThoughtEntry)
  case tool(ToolEntry)
  case subagent(SubagentEntry)
  case plan(PlanEntry)
  case notice(NoticeEntry)
  case compaction(CompactionEntry)
  case turnEnd(TurnEndEntry)
  case git(GitEntry)
  case artifact(ArtifactEntry)
  case deviceAccess(DeviceAccessEntry)
  case projectMcp(ProjectMcpEntry)
  case takeover(TakeoverEntry)
  case hostRequest(HostRequestEntry)
  case memory(MemoryWriteEntry)
  case controlAsk(ControlAskEntry)
  case controlNote(ControlNoteEntry)
  case projectHooks(ProjectHooksEntry)
  case problemReport(ProblemReportEntry)
  case marketPublish(MarketPublishEntry)
  case settingsChange(SettingsChangeEntry)
  case surfaceAccess(SurfaceAccessEntry)
  case taskDelivery(TaskDeliveryEntry)
  case pluginDenial(PluginDenialEntry)
  case mcpChange(McpChangeEntry)
  case extensionChange(ExtensionChangeEntry)
  case botDispatch(BotDispatchEntry)
  case botHandoff(BotHandoffEntry)
  case botChange(BotChangeEntry)
  case botTargetAccess(BotTargetAccessEntry)
  case botSshAccess(BotSshAccessEntry)
  case botWorkRequest(BotWorkRequestEntry)
  case botChannelReply(BotChannelReplyEntry)
  case botReceipt(BotReceiptEntry)
  case botNotice(BotNoticeEntry)
  case botEvent(BotEventEntry)
  case botDelivery(BotDeliveryEntry)
  case routineChange(RoutineChangeEntry)
  /// 普通会话的托管 SSH 访问申请、命令执行审批与主机指纹阻断卡片。
  case sshAccess(SshAccessEntry)
  case sshExec(SshExecEntry)
  case sshAlert(SshAlertEntry)
  case genui(GenUiEntry)
  case decision(DecisionEntry)
  case remoteDelegation(RemoteDelegationEntry)
  case fileAccess(FileAccessEntry)
  case unsupported(id: String, kind: String)

  public var id: String {
    switch self {
    case .user(let e): e.id
    case .agent(let e): e.id
    case .thought(let e): e.id
    case .tool(let e): e.id
    case .subagent(let e): e.id
    case .plan(let e): e.id
    case .notice(let e): e.id
    case .compaction(let e): e.id
    case .turnEnd(let e): e.id
    case .git(let e): e.id
    case .artifact(let e): e.id
    case .deviceAccess(let e): e.id
    case .projectMcp(let e): e.id
    case .takeover(let e): e.id
    case .hostRequest(let e): e.id
    case .memory(let e): e.id
    case .controlAsk(let e): e.id
    case .controlNote(let e): e.id
    case .projectHooks(let e): e.id
    case .problemReport(let e): e.id
    case .marketPublish(let e): e.id
    case .settingsChange(let e): e.id
    case .surfaceAccess(let e): e.id
    case .taskDelivery(let e): e.id
    case .pluginDenial(let e): e.id
    case .mcpChange(let e): e.id
    case .extensionChange(let e): e.id
    case .botDispatch(let e): e.id
    case .botHandoff(let e): e.id
    case .botChange(let e): e.id
    case .botTargetAccess(let e): e.id
    case .botSshAccess(let e): e.id
    case .botWorkRequest(let e): e.id
    case .botChannelReply(let e): e.id
    case .botReceipt(let e): e.id
    case .botNotice(let e): e.id
    case .botEvent(let e): e.id
    case .botDelivery(let e): e.id
    case .routineChange(let e): e.id
    case .sshAccess(let e): e.id
    case .sshExec(let e): e.id
    case .sshAlert(let e): e.id
    case .genui(let e): e.id
    case .decision(let e): e.id
    case .remoteDelegation(let e): e.id
    case .fileAccess(let e): e.id
    case .unsupported(let id, _): id
    }
  }

  public init(json: JSONObject) {
    let value = JSONValue.object(json)
    let id = json["id"]?.stringValue ?? ""
    let kind = json["kind"]?.stringValue ?? ""
    func decode<T: Decodable>(_ make: (T) -> ThreadEntry) -> ThreadEntry {
      (try? value.decode(as: T.self)).map(make) ?? .unsupported(id: id, kind: kind)
    }
    switch kind {
    case "user": self = decode(ThreadEntry.user)
    case "agent": self = decode(ThreadEntry.agent)
    case "thought": self = decode(ThreadEntry.thought)
    case "tool": self = decode(ThreadEntry.tool)
    case "subagent": self = decode(ThreadEntry.subagent)
    case "plan": self = decode(ThreadEntry.plan)
    case "notice": self = decode(ThreadEntry.notice)
    case "compaction": self = decode(ThreadEntry.compaction)
    case "turn_end": self = decode(ThreadEntry.turnEnd)
    case "git": self = decode(ThreadEntry.git)
    case "artifact": self = decode(ThreadEntry.artifact)
    case "device_access": self = decode(ThreadEntry.deviceAccess)
    case "project_mcp": self = decode(ThreadEntry.projectMcp)
    case "takeover": self = decode(ThreadEntry.takeover)
    case "memory": self = decode(ThreadEntry.memory)
    case "control_ask": self = decode(ThreadEntry.controlAsk)
    case "control_note": self = decode(ThreadEntry.controlNote)
    case "project_hooks": self = decode(ThreadEntry.projectHooks)
    case "problem_report": self = decode(ThreadEntry.problemReport)
    case "market_publish": self = decode(ThreadEntry.marketPublish)
    case "settings_change": self = decode(ThreadEntry.settingsChange)
    case "surface_access": self = decode(ThreadEntry.surfaceAccess)
    case "task_delivery": self = decode(ThreadEntry.taskDelivery)
    case "plugin_denial": self = decode(ThreadEntry.pluginDenial)
    case "mcp_change": self = decode(ThreadEntry.mcpChange)
    case "extension_change": self = decode(ThreadEntry.extensionChange)
    case "bot_dispatch": self = decode(ThreadEntry.botDispatch)
    case "bot_handoff": self = decode(ThreadEntry.botHandoff)
    case "bot_change": self = decode(ThreadEntry.botChange)
    case "bot_target_access": self = decode(ThreadEntry.botTargetAccess)
    case "bot_ssh_access": self = decode(ThreadEntry.botSshAccess)
    case "bot_work_request": self = decode(ThreadEntry.botWorkRequest)
    case "bot_channel_reply": self = decode(ThreadEntry.botChannelReply)
    case "bot_receipt": self = decode(ThreadEntry.botReceipt)
    case "bot_notice": self = decode(ThreadEntry.botNotice)
    case "bot_event": self = decode(ThreadEntry.botEvent)
    case "bot_delivery": self = decode(ThreadEntry.botDelivery)
    case "routine_change": self = decode(ThreadEntry.routineChange)
    case "ssh_access": self = decode(ThreadEntry.sshAccess)
    case "ssh_exec": self = decode(ThreadEntry.sshExec)
    case "ssh_alert": self = decode(ThreadEntry.sshAlert)
    case "genui": self = decode(ThreadEntry.genui)
    case "decision": self = decode(ThreadEntry.decision)
    case "remote_delegation": self = decode(ThreadEntry.remoteDelegation)
    case "file_access": self = decode(ThreadEntry.fileAccess)
    // A session the agent started draws as one of its sub-sessions does.
    case "session_started": self = decode(ThreadEntry.subagent)
    case "session_message":
      self = decode { (message: SessionMessage) in
        .user(UserEntry(id: message.id, content: message.content, from: message.sender, sessionMessage: true))
      }
    case "browser_origin", "computer_app", "computer_setup":
      self = HostRequestEntry(kind: kind, json: json).map(ThreadEntry.hostRequest) ?? .unsupported(id: id, kind: kind)
    default: self = .unsupported(id: id, kind: kind)
    }
  }
}

/// Structured Kettu system event carried on `user.from.event` (or `user.event`), matching `FromKettuEvent`
/// in `src/shared/thread.ts`.
public enum FromKettuEvent: Hashable, Sendable {
  case resumed(reason: String, waiting: String?, version: String?)
  case retried
  case fileAccessReopened
  case fileAccessAllowed(label: String)
  case workAsks(ask: String, label: String)
  case decisionAnswer(
    decisionId: String, answer: DecisionAnswerKind, optionId: String?, optionLabel: String?, note: String?)
  case decisionUndo(decisionId: String, title: String?)
  case inboxAnswer(inboxId: String, inboxKind: String, title: String?, label: String?, note: String?)
  case other(kind: String)

  /// True when this event renders as a full-width Kettu divider rather than a user bubble or inline event line.
  public var isKettuDivider: Bool {
    switch self {
    case .retried, .fileAccessReopened, .fileAccessAllowed:
      return true
    case .resumed(let reason, _, _):
      return reason == "update" || reason == "restart" || reason == "crash"
    default:
      return false
    }
  }

  public init?(json: JSONValue) {
    guard let kind = json["kind"]?.stringValue else { return nil }
    switch kind {
    case "resumed":
      let reason = json["reason"]?.stringValue ?? "restart"
      self = .resumed(
        reason: reason,
        waiting: json["waiting"]?.stringValue,
        version: json["version"]?.stringValue)
    case "retried":
      self = .retried
    case "file_access_reopened":
      self = .fileAccessReopened
    case "file_access_allowed":
      self = .fileAccessAllowed(label: json["label"]?.stringValue ?? "")
    case "work_asks":
      self = .workAsks(
        ask: json["ask"]?.stringValue ?? "",
        label: json["label"]?.stringValue ?? "")
    case "decision_answer":
      let rawKind = json["answer"]?.stringValue ?? "pick"
      let answer = DecisionAnswerKind(rawValue: rawKind) ?? .pick
      self = .decisionAnswer(
        decisionId: json["decisionId"]?.stringValue ?? "",
        answer: answer,
        optionId: json["optionId"]?.stringValue,
        optionLabel: json["optionLabel"]?.stringValue,
        note: json["note"]?.stringValue)
    case "decision_undo":
      self = .decisionUndo(
        decisionId: json["decisionId"]?.stringValue ?? "",
        title: json["title"]?.stringValue)
    case "inbox_answer":
      self = .inboxAnswer(
        inboxId: json["inboxId"]?.stringValue ?? "",
        inboxKind: json["inboxKind"]?.stringValue ?? "confirm",
        title: json["title"]?.stringValue,
        label: json["label"]?.stringValue,
        note: json["note"]?.stringValue)
    default:
      self = .other(kind: kind)
    }
  }
}

public struct UserEntry: Codable, Hashable, Sendable {
  public var id: String
  public var content: [UserContent]
  /// When it was sent, for live messages only; a replay carries no times.
  public var at: Double?
  /// Sent into a running turn rather than as a turn of its own.
  public var steered: Bool?
  public var from: FromSession?
  /// The paired device that sent it; the host's own windows send none.
  public var device: FromDevice?
  /// A message Kettu sent as the answer a card already shows, such as a plan's approval: the agent
  /// got it, but it is no message of the user's own. Hosts before 0.1.7 send none.
  public var approval: Bool?
  /// A message Kettu itself wrote to the agent, such as a workflow step's prompt or reminder,
  /// drawn as Kettu's; hosts before 0.1.15 send none.
  public var kettu: Bool?
  /// What plugins attached to the message before it went to the agent; the text stays as written.
  /// Hosts before plugins send none.
  public var attached: [PluginAttached]?
  /// Channel source metadata when sent from a Bot's connected chat channel.
  public var channel: FromChannel?
  /// Structured Kettu system event parsed from `from.event` (e.g. update resume or retry divider).
  public var kettuEvent: FromKettuEvent?
  /// Only shown to the user, and never sent to the agent, such as a Bot's report while reports are
  /// paused.
  public var shown: Bool?
  /// Made from the host's `session_message` entry: another session's message, which started no
  /// turn of its own.
  public var sessionMessage = false
  /// It names a channel this version could not read into `channel`.
  public var channelUnread = false
  /// Set for a message the user wrote in the app of an external Bot's service.
  public var external: FromExternalApp?

  private enum CodingKeys: String, CodingKey {
    case id, content, at, steered, from, device, approval, kettu, attached, channel, event, shown, external
  }

  public init(
    id: String, content: [UserContent], at: Double? = nil, steered: Bool? = nil, from: FromSession? = nil,
    device: FromDevice? = nil, approval: Bool? = nil, kettu: Bool? = nil, attached: [PluginAttached]? = nil,
    channel: FromChannel? = nil, kettuEvent: FromKettuEvent? = nil, shown: Bool? = nil, sessionMessage: Bool = false,
    external: FromExternalApp? = nil
  ) {
    self.id = id
    self.content = content
    self.at = at
    self.steered = steered
    self.from = from
    self.device = device
    self.approval = approval
    self.kettu = kettu
    self.attached = attached
    self.channel = channel
    self.kettuEvent = kettuEvent
    self.shown = shown
    self.sessionMessage = sessionMessage
    self.external = external
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    content = try c.decode([UserContent].self, forKey: .content)
    at = try c.decodeIfPresent(Double.self, forKey: .at)
    steered = try c.decodeIfPresent(Bool.self, forKey: .steered)
    from = try c.decodeIfPresent(FromSession.self, forKey: .from)
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    approval = try c.decodeIfPresent(Bool.self, forKey: .approval)
    kettu = try c.decodeIfPresent(Bool.self, forKey: .kettu)
    attached = try c.decodeIfPresent([PluginAttached].self, forKey: .attached)
    channel = try? c.decodeIfPresent(FromChannel.self, forKey: .channel)
    channelUnread = channel == nil && ((try? c.decodeNil(forKey: .channel)) == false)
    shown = try c.decodeIfPresent(Bool.self, forKey: .shown)
    external = try? c.decodeIfPresent(FromExternalApp.self, forKey: .external)
    if let rawFrom = try? c.decodeIfPresent(JSONValue.self, forKey: .from),
      let rawEvent = rawFrom["event"]
    {
      kettuEvent = FromKettuEvent(json: rawEvent)
    } else if let rawEvent = try? c.decodeIfPresent(JSONValue.self, forKey: .event) {
      kettuEvent = FromKettuEvent(json: rawEvent)
    } else {
      kettuEvent = nil
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(content, forKey: .content)
    try c.encodeIfPresent(at, forKey: .at)
    try c.encodeIfPresent(steered, forKey: .steered)
    try c.encodeIfPresent(from, forKey: .from)
    try c.encodeIfPresent(device, forKey: .device)
    try c.encodeIfPresent(approval, forKey: .approval)
    try c.encodeIfPresent(kettu, forKey: .kettu)
    try c.encodeIfPresent(attached, forKey: .attached)
    try c.encodeIfPresent(channel, forKey: .channel)
    try c.encodeIfPresent(shown, forKey: .shown)
    try c.encodeIfPresent(external, forKey: .external)
  }
}

public struct AgentEntry: Codable, Hashable, Sendable {
  public var id: String
  public var markdown: String
  public var attachments: [ContentRef]
  public var streaming: Bool
  public var at: Double?
  /// An external Bot's assistant wrote on its own, not in answer to a message.
  public var proactive: Bool?
}

public struct ThoughtEntry: Codable, Hashable, Sendable {
  public var id: String
  public var markdown: String
  public var streaming: Bool
  public var durationMs: Double?
}

/// Why a question ended before the user answered it.
public enum QuestionEnd: String, Codable, Sendable {
  /// The user stopped the turn or the question.
  case cancelled
  /// The agent or the computer's Kettu stopped or restarted first.
  case interrupted
  /// A new message took its place.
  case replaced
  /// A reason of a newer host, which counts as none.
  case unknown

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .unknown)
  }
}

public struct ToolEntry: Codable, Hashable, Sendable {
  public enum Kind: String, Codable, Sendable {
    case read, edit, delete, move, search, execute, think, fetch
    case switchMode = "switch_mode"
    case other

    public init(from decoder: any Decoder) throws {
      self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
  }

  public enum Status: String, Codable, Sendable {
    case pending
    case inProgress = "in_progress"
    case completed, failed, cancelled

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .completed)
    }
  }

  public struct Location: Codable, Hashable, Sendable {
    public var path: String
    public var line: Int?
  }

  public var id: String
  public var title: String
  public var toolKind: Kind
  public var status: Status
  public var content: [ToolContent]
  public var locations: [Location]
  public var permission: PendingPermission?
  public var permissionResult: PermissionResult?
  public var rawInput: String?
  /// Stands for an input too long for the host to send with the thread, while `rawInput` is nil.
  public var rawInputDigest: InputDigest?
  public var description: String?
  /// The agent's own name for the work this call is part of.
  public var label: String?
  /// The agent's question, when the call asks the user to pick an answer rather than to allow it.
  public var question: String?
  /// Why its question ended with no answer; read it through `unanswered`.
  public var questionEnd: QuestionEnd?
  /// A plan to approve: its number since the last approved plan, from 1.
  public var planVersion: Int?
  /// What a call of one of Kettu's workflow tools returned beside its text, which its card draws;
  /// absent where the harness did not pass it on.
  public var structured: JSONValue?
  /// An MCP server's request, kept once answered: what it asked, without a form's fields.
  public var elicitation: AskedElicitation?
  /// The assistant of an external Bot set this going beside the conversation.
  public var subtask: ExternalSubtask?
}

extension ToolEntry {
  public struct InputDigest: Codable, Hashable, Sendable {
    public var size: Int
    public var lines: Int
  }

  /// Why its question is over without an answer; nil while it is open, once the user answered it,
  /// and when the agent went on without one.
  public var unanswered: QuestionEnd? {
    if case .answered = permissionResult { return nil }
    return questionEnd == .unknown ? nil : questionEnd
  }

  /// The first line of what its question asked.
  public var askedLine: String {
    let asked = question ?? title
    let lines = asked.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }
    return lines.first { !$0.isEmpty } ?? asked
  }

  /// The host left long parts out, which `sessions.entry` reads whole.
  public var isDigested: Bool {
    (rawInput == nil && rawInputDigest != nil) || content.contains { if case .digest = $0 { true } else { false } }
  }

  /// Local fallback check for older hosts that do not send `permission.risk`.
  /// Never escalates to `.destructive`.
  public var localRiskyPermission: Bool {
    guard toolKind == .execute || toolKind == .delete else { return false }
    if toolKind == .delete { return true }
    let command = (rawInput ?? "").lowercased()
    return ["rm -rf", "rm -r ", "git push --force", "git push -f", "git reset --hard", "sudo ", "mkfs", "dd if="]
      .contains { command.contains($0) }
  }

  /// Effective permission risk: host `risk` takes precedence over legacy `risky` and the local check.
  public var effectivePermissionRisk: PermissionRisk {
    if let risk = permission?.risk { return risk }
    if permission?.risky == true || localRiskyPermission { return .risky }
    return .safe
  }

  /// Whether this tool entry is a plain unflagged permission eligible for batch Allow once / Deny:
  /// one whose line in the batch's list says all it allows.
  public func isBatchSafePermission(folder: String? = nil) -> Bool {
    guard let permission, permissionResult == nil else { return false }
    if permission.elicitation != nil || permission.plan != nil || permission.questions?.isEmpty == false {
      return false
    }
    guard effectivePermissionRisk == .safe, AskedSubject(self, folder: folder).isWholeInLine else { return false }
    return permission.options.contains { $0.kind == .allowOnce }
  }
}

/// What stands for a tool's output or change too long for the host to send with the thread: its
/// size, and its lines or the lines a change adds and removes. Nil counts are too costly to work out.
public struct ContentDigest: Codable, Hashable, Sendable {
  public enum Of: String, Codable, Sendable {
    case markdown, diff, other

    public init(from decoder: any Decoder) throws {
      self = Of(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
  }

  public var of: Of
  public var size: Int
  public var lines: Int?
  public var path: String?
  public var added: Int?
  public var removed: Int?
}

/// One structured change hunk inside a multi-hunk tool diff (with 1-based line numbers).
public struct DiffHunk: Codable, Hashable, Sendable {
  public var oldStart: Int
  public var newStart: Int
  public var oldText: String
  public var newText: String
  public var atStart: Bool?
  public var atEnd: Bool?

  public init(
    oldStart: Int,
    newStart: Int,
    oldText: String,
    newText: String,
    atStart: Bool? = nil,
    atEnd: Bool? = nil
  ) {
    self.oldStart = oldStart
    self.newStart = newStart
    self.oldText = oldText
    self.newText = newText
    self.atStart = atStart
    self.atEnd = atEnd
  }
}

/// Structured diff payload for `ToolContent.diff`, supporting both legacy/single-hunk and multi-hunk diffs.
public struct ToolDiff: Hashable, Sendable {
  public struct Segment: Hashable, Sendable {
    public var oldStart: Int?
    public var newStart: Int?
    public var oldText: String?
    public var newText: String
    public var atStart: Bool?
    public var atEnd: Bool?

    public init(
      oldStart: Int? = nil,
      newStart: Int? = nil,
      oldText: String?,
      newText: String,
      atStart: Bool? = nil,
      atEnd: Bool? = nil
    ) {
      self.oldStart = oldStart
      self.newStart = newStart
      self.oldText = oldText
      self.newText = newText
      self.atStart = atStart
      self.atEnd = atEnd
    }

    public func lineDiff(context: Int = 3) -> LineDiff {
      LineDiff(old: oldText, new: newText, context: context, oldStart: oldStart ?? 1, newStart: newStart ?? 1)
    }
  }

  public var path: String
  public var oldText: String?
  public var newText: String
  public var oldStart: Int?
  public var newStart: Int?
  public var atStart: Bool?
  public var atEnd: Bool?
  public var hunks: [DiffHunk]?
  public var oldLineCount: Int?
  public var newLineCount: Int?

  public init(
    path: String,
    oldText: String?,
    newText: String,
    oldStart: Int? = nil,
    newStart: Int? = nil,
    atStart: Bool? = nil,
    atEnd: Bool? = nil,
    hunks: [DiffHunk]? = nil,
    oldLineCount: Int? = nil,
    newLineCount: Int? = nil
  ) {
    self.path = path
    self.oldText = oldText
    self.newText = newText
    self.oldStart = oldStart
    self.newStart = newStart
    self.atStart = atStart
    self.atEnd = atEnd
    self.hunks = hunks
    self.oldLineCount = oldLineCount
    self.newLineCount = newLineCount
  }

  /// Normalized edit segments: multi-hunk list when `hunks` is non-empty, else a single segment from outer fields.
  public var segments: [Segment] {
    if let hunks, !hunks.isEmpty {
      return hunks.map {
        Segment(
          oldStart: $0.oldStart, newStart: $0.newStart, oldText: $0.oldText, newText: $0.newText,
          atStart: $0.atStart, atEnd: $0.atEnd)
      }
    }
    return [
      Segment(
        oldStart: oldStart, newStart: newStart, oldText: oldText, newText: newText,
        atStart: atStart, atEnd: atEnd)
    ]
  }

  /// True when this diff represents a newly created file rather than modifying an existing one.
  public var isCreated: Bool { (hunks == nil || hunks?.isEmpty == true) && oldText == nil }

  /// Total insertions and deletions aggregated across all hunks/segments.
  public var lineCounts: (added: Int, removed: Int) {
    var added = 0
    var removed = 0
    for segment in segments {
      let diff = segment.lineDiff(context: 0)
      added += diff.insertions
      removed += diff.deletions
    }
    return (added, removed)
  }
}

public enum ToolContent: Codable, Hashable, Sendable {
  /// Tool Markdown or fenced output block; `trailingNewline` preserves streaming newline boundaries.
  case markdown(String, trailingNewline: Bool? = nil)
  case diff(ToolDiff)
  case ref(ContentRef)
  case digest(ContentDigest)

  public static func diff(
    path: String,
    oldText: String?,
    newText: String,
    oldStart: Int? = nil,
    newStart: Int? = nil,
    atStart: Bool? = nil,
    atEnd: Bool? = nil,
    hunks: [DiffHunk]? = nil,
    oldLineCount: Int? = nil,
    newLineCount: Int? = nil
  ) -> ToolContent {
    .diff(
      ToolDiff(
        path: path, oldText: oldText, newText: newText, oldStart: oldStart, newStart: newStart,
        atStart: atStart, atEnd: atEnd, hunks: hunks, oldLineCount: oldLineCount, newLineCount: newLineCount))
  }

  enum CodingKeys: String, CodingKey {
    case type, markdown, trailingNewline, path, oldText, newText, oldStart, newStart, atStart, atEnd
    case hunks, oldLineCount, newLineCount, ref
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .type) {
    case "diff":
      self = .diff(
        ToolDiff(
          path: try c.decode(String.self, forKey: .path),
          oldText: try c.decodeIfPresent(String.self, forKey: .oldText),
          newText: try c.decodeIfPresent(String.self, forKey: .newText) ?? "",
          oldStart: try c.decodeIfPresent(Int.self, forKey: .oldStart),
          newStart: try c.decodeIfPresent(Int.self, forKey: .newStart),
          atStart: try c.decodeIfPresent(Bool.self, forKey: .atStart),
          atEnd: try c.decodeIfPresent(Bool.self, forKey: .atEnd),
          hunks: try c.decodeIfPresent([DiffHunk].self, forKey: .hunks),
          oldLineCount: try c.decodeIfPresent(Int.self, forKey: .oldLineCount),
          newLineCount: try c.decodeIfPresent(Int.self, forKey: .newLineCount)))
    case "ref": self = .ref(try c.decode(ContentRef.self, forKey: .ref))
    case "digest": self = .digest(try ContentDigest(from: decoder))
    default:
      self = .markdown(
        try c.decode(String.self, forKey: .markdown),
        trailingNewline: try c.decodeIfPresent(Bool.self, forKey: .trailingNewline))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .markdown(let markdown, let trailingNewline):
      try c.encode("markdown", forKey: .type)
      try c.encode(markdown, forKey: .markdown)
      try c.encodeIfPresent(trailingNewline, forKey: .trailingNewline)
    case .diff(let diff):
      try c.encode("diff", forKey: .type)
      try c.encode(diff.path, forKey: .path)
      try c.encode(diff.oldText, forKey: .oldText)
      try c.encode(diff.newText, forKey: .newText)
      try c.encodeIfPresent(diff.oldStart, forKey: .oldStart)
      try c.encodeIfPresent(diff.newStart, forKey: .newStart)
      try c.encodeIfPresent(diff.atStart, forKey: .atStart)
      try c.encodeIfPresent(diff.atEnd, forKey: .atEnd)
      try c.encodeIfPresent(diff.hunks, forKey: .hunks)
      try c.encodeIfPresent(diff.oldLineCount, forKey: .oldLineCount)
      try c.encodeIfPresent(diff.newLineCount, forKey: .newLineCount)
    case .ref(let ref):
      try c.encode("ref", forKey: .type)
      try c.encode(ref, forKey: .ref)
    case .digest(let digest):
      try c.encode("digest", forKey: .type)
      try digest.encode(to: encoder)
    }
  }
}

/// Risk level a host assigns to a pending permission request.
public enum PermissionRisk: String, Codable, Hashable, Sendable {
  case safe, risky, destructive

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    // Treat unknown future risk labels conservatively as risky rather than batch-safe or destructive.
    self = PermissionRisk(rawValue: raw) ?? .risky
  }
}

/// Kettu-synthesized option id for session-scoped "Always allow in this session".
public let kettuAllowSessionOptionId = "__kettu_allow_session__"

/// Kettu-synthesized option id for Bot-scoped persistent MCP tool authorization ("Always allow for this Bot").
public let kettuAllowBotMcpOptionId = "__kettu_allow_bot_mcp__"

public struct PendingPermission: Codable, Hashable, Sendable {
  public struct Option: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: PermissionKind
    /// What the option does, or what a question's answer means, in the agent's words.
    public var description: String?
    /// The option a card that confirms starts with chosen, such as the mode a plan builds in.
    public var preferred: Bool?
    /// The option goes with a note the user writes, such as what to change in a plan.
    public var note: Bool?

    public init(
      id: String, name: String, kind: PermissionKind, description: String? = nil, preferred: Bool? = nil,
      note: Bool? = nil
    ) {
      self.id = id
      self.name = name
      self.kind = kind
      self.description = description
      self.preferred = preferred
      self.note = note
    }
  }

  /// A plan to approve: the agent's plan, and the one it revises when the user sent that back.
  public struct Plan: Codable, Hashable, Sendable {
    public var markdown: String
    public var previous: String?

    public init(markdown: String, previous: String? = nil) {
      self.markdown = markdown
      self.previous = previous
    }
  }

  public var requestId: String
  public var options: [Option]
  /// An ask's questions, answered together; `options` then holds the first question's choices for
  /// a client that does not know them.
  public var questions: [PendingQuestion]?
  public var plan: Plan?
  /// An MCP server's request: a form to fill in, or a page to open.
  public var elicitation: PendingElicitation?
  /// Legacy host risk flag; superseded by `risk` when present.
  public var risky: Bool?
  /// Host risk classification; preferred over legacy `risky` when present.
  public var risk: PermissionRisk?
  /// Optional human-readable explanation of why approval is requested.
  public var reason: String?

  public init(
    requestId: String, options: [Option], questions: [PendingQuestion]? = nil, plan: Plan? = nil,
    elicitation: PendingElicitation? = nil, risky: Bool? = nil, risk: PermissionRisk? = nil,
    reason: String? = nil
  ) {
    self.requestId = requestId
    self.options = options
    self.questions = questions
    self.plan = plan
    self.elicitation = elicitation
    self.risky = risky
    self.risk = risk
    self.reason = reason
  }
}

/// One question of an agent's ask.
public struct PendingQuestion: Codable, Hashable, Sendable {
  public struct Choice: Codable, Hashable, Sendable {
    public var label: String
    public var description: String?
  }

  public var header: String
  public var question: String
  public var multiSelect: Bool
  public var options: [Choice]
  /// Whether the user may write an answer of their own.
  public var allowsText: Bool
  /// Typed as dots, never kept.
  public var secret: Bool
}

/// What the user gave one question: the choices' indexes, and the text they wrote instead or as
/// well. `question` is its position in the ask.
public struct QuestionAnswer: Codable, Hashable, Sendable {
  public var question: Int
  public var choices: [Int]
  public var text: String?

  public init(question: Int, choices: [Int], text: String? = nil) {
    self.question = question
    self.choices = choices
    self.text = text
  }
}

/// What a card keeps of one question once the ask is answered; no answer for a secret one.
public struct AnsweredQuestion: Codable, Hashable, Sendable {
  public var question: String
  public var answered: Bool
  public var answer: String?
}

/// How a permission request ended: an answer, or `cancelled` / `withdrawn`.
public enum PermissionResult: Codable, Hashable, Sendable {
  case answered(optionId: String, kind: PermissionKind, details: AnswerDetails? = nil)
  case cancelled
  case withdrawn

  /// What an answer carried besides its option: a question's answer, each question's answer of
  /// an ask, or the note sent with it.
  public struct AnswerDetails: Codable, Hashable, Sendable {
    public var name: String?
    public var questions: [AnsweredQuestion]?
    public var note: String?
    /// The paired device that gave the answer; the host's own windows give none.
    public var device: FromDevice?
    /// What a form sent: each field's title and its value as it read.
    public var fields: [AnsweredField]?

    public init(
      name: String?, questions: [AnsweredQuestion]?, note: String?, device: FromDevice? = nil,
      fields: [AnsweredField]? = nil
    ) {
      self.name = name
      self.questions = questions
      self.note = note
      self.device = device
      self.fields = fields
    }
  }

  enum CodingKeys: String, CodingKey { case optionId, kind, name, questions, note, device, fields }

  public init(from decoder: any Decoder) throws {
    if let single = try? decoder.singleValueContainer(), let word = try? single.decode(String.self) {
      self = word == "withdrawn" ? .withdrawn : .cancelled
      return
    }
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let details = AnswerDetails(
      name: try c.decodeIfPresent(String.self, forKey: .name),
      questions: try c.decodeIfPresent([AnsweredQuestion].self, forKey: .questions),
      note: try c.decodeIfPresent(String.self, forKey: .note),
      device: try c.decodeIfPresent(FromDevice.self, forKey: .device),
      fields: try c.decodeIfPresent([AnsweredField].self, forKey: .fields))
    let given =
      details.name != nil || details.questions != nil || details.note != nil || details.device != nil
      || details.fields != nil
    self = .answered(
      optionId: try c.decode(String.self, forKey: .optionId), kind: try c.decode(PermissionKind.self, forKey: .kind),
      details: given ? details : nil)
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .answered(let optionId, let kind, let details):
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(optionId, forKey: .optionId)
      try c.encode(kind, forKey: .kind)
      try c.encodeIfPresent(details?.name, forKey: .name)
      try c.encodeIfPresent(details?.questions, forKey: .questions)
      try c.encodeIfPresent(details?.note, forKey: .note)
      try c.encodeIfPresent(details?.device, forKey: .device)
      try c.encodeIfPresent(details?.fields, forKey: .fields)
    case .cancelled:
      var c = encoder.singleValueContainer()
      try c.encode("cancelled")
    case .withdrawn:
      var c = encoder.singleValueContainer()
      try c.encode("withdrawn")
    }
  }
}

public struct SubagentEntry: Codable, Hashable, Sendable {
  public var id: String
  public var sessionId: String
  /// `session_started` for a session the agent started with the session tools, `subagent` for one
  /// of its harness's own sub-agents.
  public var kind: String?

  /// A session the agent started with the session tools, rather than one of its sub-agents.
  public var startedSession: Bool { kind == "session_started" }
}

public struct PlanEntry: Codable, Hashable, Sendable {
  public var id: String
  public var items: [PlanItem]
}

public struct NoticeEntry: Codable, Hashable, Sendable {
  public enum Severity: String, Codable, Sendable {
    case info, warning, error

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .info)
    }
  }

  public var id: String
  public var severity: Severity
  public var title: String
  public var description: String?
  public var cause: String?
  /// What marks a line about the session's setup, or the end of background work before a round it
  /// set off. Hosts that send none leave a notice counting as an answer.
  public var configWarning: JSONValue?
  public var restarted: Bool?
  public var runsOn: JSONValue?
  public var backgroundEnded: Bool?
  /// An external Bot waits for an answer it takes only in its service's own app.
  public var answerThere: FromExternalApp?
}

public struct CompactionEntry: Codable, Hashable, Sendable {
  public var id: String
  public var status: String
  public var summary: String
  /// What initiated compaction: `"idle"`, `"threshold"`, `"user"`, or nil when omitted/older host.
  public var trigger: String?

  private enum CodingKeys: String, CodingKey {
    case id, status, summary, trigger
  }

  public init(id: String, status: String, summary: String, trigger: String? = nil) {
    self.id = id
    self.status = status
    self.summary = summary
    self.trigger = trigger
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    status = try c.decode(String.self, forKey: .status)
    summary = try c.decode(String.self, forKey: .summary)
    trigger = (try? c.decodeIfPresent(String.self, forKey: .trigger)) ?? nil
  }
}

public struct TurnEndEntry: Codable, Hashable, Sendable {
  public var id: String
  public var stopReason: StopReason
  public var durationMs: Double
  /// Context tokens reported when this turn ended, used for prompt cache resend estimates;
  /// nil from older hosts or when omitted.
  public var used: Int?

  /// The host gave a reason this version does not know, which `stopReason` reads as `endTurn`.
  public var reasonUnknown = false

  private enum CodingKeys: String, CodingKey { case id, stopReason, durationMs, used }

  public init(id: String, stopReason: StopReason, durationMs: Double, used: Int? = nil) {
    self.id = id
    self.stopReason = stopReason
    self.durationMs = durationMs
    self.used = used
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    stopReason = try c.decode(StopReason.self, forKey: .stopReason)
    durationMs = try c.decode(Double.self, forKey: .durationMs)
    used = try c.decodeIfPresent(Int.self, forKey: .used)
    reasonUnknown = StopReason(rawValue: try c.decode(String.self, forKey: .stopReason)) == nil
  }
}

public struct GitEntry: Codable, Hashable, Sendable {
  public struct Commit: Codable, Hashable, Sendable {
    public var oid: String
    public var subject: String
  }

  public var id: String
  public var event: String
  public var commits: [Commit]?
  public var more: Int?
  public var upstream: String?
  public var count: Int?
  public var branch: String?
  public var url: String?
}

public struct ArtifactEntry: Codable, Hashable, Sendable {
  public var id: String
  public var artifactId: String
  public var title: String
  public var action: String
  public var version: Int?
  public var writes: Int
}

/// An agent asked to read or operate a mobile device for the first time in its session. The
/// session waits until a client answers or the host gives up; the first answer counts.
public struct DeviceAccessEntry: Codable, Hashable, Sendable {
  /// What a client may answer.
  public enum Choice: String, Codable, Hashable, Sendable, CaseIterable {
    case session, always, deny
  }

  /// How the request ended: a client's choice, or `timeout` when none came in time.
  public enum Answer: String, Codable, Hashable, Sendable {
    case session, always, deny, timeout
  }

  public var id: String
  public var deviceId: String
  public var deviceName: String
  /// Nil while the request waits.
  public var decision: Answer?
  /// When an unanswered request counts as denied, in the host's milliseconds.
  public var expiresAt: Double?
  /// The user took the session's allow back, so the agent's next use of the device asks again.
  public var revoked: Bool?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?
}

/// The MCP servers a session's folder declares itself, or everything its own settings make the
/// agent's harness run or change, held until the user answers; any client that shows the session
/// can. For a harness nothing holds back, a notice that only names them.
public struct ProjectMcpEntry: Codable, Hashable, Sendable {
  public struct Server: Codable, Hashable, Sendable {
    public var name: String
    /// The command or URL it runs on.
    public var target: String
  }

  /// What a client may answer: these servers, every one of the folder's, or none.
  public enum Choice: String, Codable, Hashable, Sendable, CaseIterable {
    case use, all, skip
  }

  /// How the request ended: a client's choice, or `timeout` when none came.
  public enum Answer: String, Codable, Hashable, Sendable {
    case use, all, skip, timeout

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .skip)
    }
  }

  /// Something other than an MCP server that the folder's own settings make the agent's harness
  /// run or change: a hook, plugin or command by what it runs, an environment variable by its name
  /// alone, a provider by its address, or another setting by its key.
  public struct Item: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
      case hook, plugin, command, env, provider, setting
      /// A kind a newer host names.
      case other

      public init(from decoder: any Decoder) throws {
        self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
      }
    }

    public var kind: Kind
    public var target: String

    public init(kind: Kind, target: String) {
      self.kind = kind
      self.target = target
    }
  }

  public var id: String
  public var servers: [Server]
  /// Set on a card that asks for the folder's settings as a whole, with `files`; one without them
  /// asks for MCP servers alone, as hosts before every harness's card did.
  public var items: [Item]?
  /// The folder's files they come from, relative to it.
  public var files: [String]?
  /// The servers the harness runs itself once allowed, which Kettu neither runs nor watches.
  public var selfRun: [String]?
  /// Only names what the harness runs anyway, with nothing to answer: a muted line, not a card.
  public var notice: Bool?
  /// Nil while the request waits.
  public var decision: Answer?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?

  /// It waits for an answer: not a notice, and not answered yet.
  public var waits: Bool { notice != true && decision == nil }

  /// The card asks for the folder's settings as a whole and names their files.
  public var whole: Bool { files != nil }
}

/// Where another agent took the session over: from here on its turns are that agent's.
public struct TakeoverEntry: Codable, Hashable, Sendable {
  public var id: String
  public var agentId: String
  /// How many of the earlier turns it was given.
  public var turns: Int
  /// How many were left out, for it to read with the history tool; older hosts send none.
  public var omitted: Int?
  /// What it was given of the earlier conversation, as it was given it.
  public var carried: String?
  /// It was asked to summarize the earlier conversation before carrying on.
  public var summarize: Bool?
  /// Structured details for an automatic quota-limit takeover; nil for manual handoffs.
  public var atLimit: AtLimitTakeoverDetails?

  private enum CodingKeys: String, CodingKey {
    case id, agentId, turns, omitted, carried, summarize, atLimit
  }

  public init(
    id: String, agentId: String, turns: Int, omitted: Int? = nil, carried: String? = nil,
    summarize: Bool? = nil, atLimit: AtLimitTakeoverDetails? = nil
  ) {
    self.id = id
    self.agentId = agentId
    self.turns = turns
    self.omitted = omitted
    self.carried = carried
    self.summarize = summarize
    self.atLimit = atLimit
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    agentId = try c.decode(String.self, forKey: .agentId)
    turns = try c.decode(Int.self, forKey: .turns)
    omitted = try c.decodeIfPresent(Int.self, forKey: .omitted)
    carried = try c.decodeIfPresent(String.self, forKey: .carried)
    summarize = try c.decodeIfPresent(Bool.self, forKey: .summarize)
    atLimit = try? c.decodeIfPresent(AtLimitTakeoverDetails.self, forKey: .atLimit)
  }
}

/// A message another session sent to this one: a sub-agent's instructions from its parent.
private struct SessionMessage: Decodable {
  var id: String
  var content: [UserContent]
  var senderId: String?
  var from: FromSession?

  /// Who sent it: as the host names it, else the sender's id alone.
  var sender: FromSession? { from ?? senderId.map { FromSession(sessionId: $0, title: nil) } }
}

/// A request about the host's own computer: opening a new site in its browser, a first use of a
/// desktop app, or setting up computer use. Any client can answer the first two; the setup is
/// done only on that computer, so a client can only put it off.
public struct HostRequestEntry: Hashable, Sendable {
  public enum Subject: Hashable, Sendable {
    case site(origin: String)
    case app(name: String)
    case computerSetup
  }

  public enum Answer: String, Hashable, Sendable {
    case session, project, always, deny, timeout, ready, declined
  }

  /// What a client may answer a new site: this session, this project from now on, or no.
  public enum SiteChoice: String, Hashable, Sendable { case session, project, deny }

  /// What a client may answer a first use of an app: this session, from now on, or no.
  public enum AppChoice: String, Hashable, Sendable { case session, always, deny }

  /// A step of computer use's setup: the switch, or a macOS permission.
  public enum SetupStep: String, Hashable, Sendable {
    case enable, accessibility
    case screenRecording = "screen-recording"
  }

  public var id: String
  public var subject: Subject
  /// Nil while the request waits.
  public var answer: Answer?
  /// The paired device that answered; nil when one of the host's own windows did.
  public var device: FromDevice?
  /// When an unanswered request counts as denied, in the host's milliseconds, where it says.
  public var expiresAt: Double?
  /// The setup's steps missing when the call came, and those done since.
  public var steps: [SetupStep] = []
  public var done: [SetupStep] = []

  init?(kind: String, json: JSONObject) {
    guard let id = json["id"]?.stringValue else { return nil }
    self.id = id
    switch kind {
    case "browser_origin":
      guard let origin = json["origin"]?.stringValue else { return nil }
      subject = .site(origin: origin)
    case "computer_app":
      guard let name = json["appName"]?.stringValue else { return nil }
      subject = .app(name: name)
    case "computer_setup": subject = .computerSetup
    default: return nil
    }
    let raw = (kind == "computer_setup" ? json["outcome"] : json["decision"])?.stringValue
    if let raw {
      // An answer this version does not know leaves the entry to the host-only card.
      guard let known = Answer(rawValue: raw) else { return nil }
      answer = known
    }
    if let device = json["device"] { self.device = try? device.decode(as: FromDevice.self) }
    expiresAt = try? json["expiresAt"]?.decode(as: Double.self)
    steps = Self.steps(json["steps"])
    done = Self.steps(json["done"])
  }

  /// The steps this version knows, in the host's order.
  private static func steps(_ value: JSONValue?) -> [SetupStep] {
    guard case .array(let items) = value else { return [] }
    return items.compactMap { $0.stringValue.flatMap(SetupStep.init(rawValue:)) }
  }
}

/// A paired device, as the host names it in what that device did.
public struct FromDevice: Codable, Hashable, Sendable {
  public var id: String
  public var name: String

  public init(id: String, name: String) {
    self.id = id
    self.name = name
  }
}
