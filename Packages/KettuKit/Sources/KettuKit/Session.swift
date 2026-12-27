import Foundation

// The session model the host shares with its windows and devices. Field names match the host's
// JSON; times are milliseconds since 1970, as the host sends them.

public enum SessionStatus: String, Codable, Sendable {
  case starting
  case authRequired = "auth_required"
  case ready
  case running
  case awaitingPermission = "awaiting_permission"
  case failed
  case closed

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .ready)
  }

  /// A turn is in progress, waiting for a permission answer or not.
  public var isRunning: Bool { self == .running || self == .awaitingPermission }
}

public enum SessionOrigin: String, Codable, Sendable {
  case user, subagent, routine
  /// A workflow step's session, listed under its task.
  case task
  /// A Bot's isolated coordinator main conversation.
  case botMain = "bot_main"
  /// A work session dispatched by a Bot locally or across computers.
  case botWork = "bot_work"
  /// One a newer host started some other way; listed nowhere.
  case unknown

  public init(from decoder: any Decoder) throws {
    self = SessionOrigin(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
  }

  /// True for Bot-owned sessions (`bot_main` or `bot_work`).
  public var isBot: Bool { self == .botMain || self == .botWork }
}

/// Set-aside turns held by an in-progress Edit from here until the next send or Put back.
public struct RewoundView: Codable, Hashable, Sendable {
  /// Number of user turns set aside, which Put back returns to the thread.
  public var turns: Int

  public init(turns: Int) {
    self.turns = turns
  }
}

public struct SessionView: Codable, Hashable, Sendable {
  public var id: String
  public var agentId: String
  public var projectPath: String
  public var status: SessionStatus
  public var title: String?
  public var config: [ConfigOption]
  public var commands: [SlashCommand]
  public var usage: SessionUsage?
  public var error: SessionError?
  public var turnStartedAt: Double?
  public var turnStartUsed: Int?
  public var createdAt: Double
  public var updatedAt: Double
  public var parentId: String?
  public var origin: SessionOrigin
  public var subagent: SubagentInfo?
  /// The routine run it is, for a routine's session.
  public var routine: RoutineRef?
  /// Bot ownership metadata for `bot_main` and `bot_work` sessions; nil on older hosts.
  public var bot: BotSessionRef?
  public var queue: [QueuedPrompt]
  public var queuePaused: Bool
  /// The commands and monitors the agent left running and those that ended since, oldest first;
  /// nil for an agent that reports none.
  public var background: [BackgroundTask]?
  /// 临时态：主回复已收尾，会话仅在空闲等待后台任务、子代理或定时器（旧主机为 nil）。
  public var waitingBackground: Bool?
  /// Set while the session holds the computer, with the app it last used.
  public var computer: ComputerUse?
  /// How fast the model writes, for an agent whose stream times its requests; hosts before 0.1.3
  /// send none.
  public var speed: OutputSpeed?
  /// The main thread's latest request, for an agent whose stream counts its tokens; hosts before
  /// 0.1.12 send none.
  public var lastRequest: LastRequest?
  /// Questions asked beside the session, never part of its conversation; nil for a sub-agent and
  /// from hosts before 0.1.5.
  public var sideChat: SideChatView?
  /// A program outside Kettu, such as a terminal, has the agent's session open, so it takes no
  /// message until that program exits; hosts before 0.1.10 send none.
  public var heldOutside: Bool?
  /// The library's MCP servers added or changed since the agent attached, by name, which reach the
  /// session once it attaches again; hosts before Kettu ran every server send none.
  public var mcpChanged: [String]?
  /// Ephemeral prompt cache hit drop observed after the latest completed turn; nil when none occurred.
  public var cacheDrop: PromptCacheDrop?
  /// Ephemeral next-message guess from the agent after a completed turn; nil once the next turn
  /// starts or from hosts that do not send suggestions.
  public var suggestion: String?
  /// Set while an edit from a message holds set-aside turns until the next send or Put back;
  /// nil otherwise and from older hosts.
  public var rewound: RewoundView?
  /// True when the agent reported this conversation cannot be cut (for example legacy Codex
  /// threads); nil otherwise and from older hosts.
  public var noRewind: Bool?
  /// Active custom model provider for this session; nil when using the agent's official account.
  public var provider: SessionProviderView? = nil
  /// Queued provider switch scheduled while a turn is running; nil when idle or not queued.
  public var pendingProvider: PendingSessionProvider? = nil

  /// 会话当前处于后台任务空闲等待态（底层 prompt 未关，但主回复已暂停）。
  public var isWaitingBackground: Bool { status == .running && waitingBackground == true }

  /// 主回合正在活跃执行或等待审批（排除空闲等待后台任务的 `waitingBackground` 态，与桌面端一致）。
  public var isActivelyRunning: Bool {
    (status == .running && waitingBackground != true) || status == .awaitingPermission
  }

  /// 供回合渲染使用的运行状态，用于控制中途 `turn_end` 是否允许提前展示收尾块。
  public var turnRunState: TurnRunState {
    if isActivelyRunning { return .running }
    if isWaitingBackground { return .waitingBackground }
    return .idle
  }
}

/// A command or monitor an agent runs beside its turn.
public struct BackgroundTask: Codable, Hashable, Sendable, Identifiable {
  public enum Status: String, Codable, Sendable {
    case running, completed, failed, stopped
    /// One a newer host reports, shown as ended.
    case other

    public init(from decoder: any Decoder) throws {
      self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
  }

  public var id: String
  /// `shell`, `monitor`, `workflow` or `other`.
  public var kind: String
  /// What the agent said it does, or its command.
  public var title: String
  /// The shell command, for a command whose tool call is known.
  public var command: String?
  public var status: Status
  public var startedAt: Double
  public var endedAt: Double?
  /// How it ended, as the agent reported it; nil while it runs.
  public var summary: String?

  public init(
    id: String, kind: String, title: String, command: String? = nil, status: Status, startedAt: Double,
    endedAt: Double? = nil, summary: String? = nil
  ) {
    self.id = id
    self.kind = kind
    self.title = title
    self.command = command
    self.status = status
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.summary = summary
  }
}

/// A session's hold on the computer, which the label on its composer shows.
public struct ComputerUse: Codable, Hashable, Sendable {
  /// The app it last read or drove; nil before its first.
  public var app: String?
  /// Whether its latest call to that app only read the window (`read`) or acted on it (`act`).
  public var action: String?
  /// `agent`, or `you` once the user took the app over at the computer and the agent's calls wait.
  public var control: String?

  public init(app: String?, action: String? = nil, control: String? = nil) {
    self.app = app
    self.action = action
    self.control = control
  }

  /// The user took the app over at the computer.
  public var heldByYou: Bool { control == "you" }
}

public struct SessionError: Codable, Hashable, Sendable {
  public var message: String
  public var detail: String?
}

public struct QueuedPrompt: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var content: [UserContent]
  public var at: Double
  /// Set for a prompt another session's agent sent, or a report of a session this one started.
  public var from: FromSession?
  /// The paired device that queued it; the host's own windows send none.
  public var device: FromDevice?
  /// A message Kettu sends as the answer a card already shows, such as a plan's approval.
  public var approval: Bool?
  /// A message Kettu itself wrote to the agent, such as a workflow step's reminder; from 0.1.15.
  public var kettu: Bool?
  /// A message built from comments on passages, as its queue row reads; from 0.1.15.
  public var comments: QueuedComments?
  /// Channel attribution when sent from a Bot's connected chat channel.
  public var channel: FromChannel?

  public init(
    id: String,
    content: [UserContent],
    at: Double = 0,
    from: FromSession? = nil,
    device: FromDevice? = nil,
    approval: Bool? = nil,
    kettu: Bool? = nil,
    comments: QueuedComments? = nil,
    channel: FromChannel? = nil
  ) {
    self.id = id
    self.content = content
    self.at = at
    self.from = from
    self.device = device
    self.approval = approval
    self.kettu = kettu
    self.comments = comments
    self.channel = channel
  }
}

/// How a message of comments on passages reads in the queue: how many, and the text or else the
/// first one, at most `QueuedComments.maxText` characters.
public struct QueuedComments: Codable, Hashable, Sendable {
  /// The host refuses a longer text.
  public static let maxText = 500

  public var count: Int
  public var text: String

  public init(count: Int, text: String) {
    self.count = count
    self.text = text
  }
}

/// A Bot that wrote into one of the user's own sessions, and the maximum grant level it held.
public struct FromBot: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var avatar: BotAvatar?
  public var level: BotGrantLevel?

  public init(id: String, name: String, avatar: BotAvatar? = nil, level: BotGrantLevel? = nil) {
    self.id = id
    self.name = name
    self.avatar = avatar
    self.level = level
  }
}

/// A file a Bot handed back with a job's result, relative to the Bot's workspace root.
public struct FromHandoffFile: Codable, Hashable, Sendable {
  public var name: String
  public var path: String
  public var bytes: Int

  public init(name: String, path: String, bytes: Int = 0) {
    self.name = name
    self.path = path
    self.bytes = bytes
  }
}

/// Structured result of a job handed off to a Bot, carried on `user.from.handoff`.
public struct FromHandoff: Codable, Hashable, Sendable, Identifiable {
  public enum Status: String, Codable, Hashable, Sendable {
    case completed, failed

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .completed)
    }
  }

  public var id: String
  public var botId: String
  public var name: String
  public var avatar: BotAvatar?
  public var title: String
  public var status: Status
  public var result: String?
  public var tookMs: Double
  public var files: [FromHandoffFile]?
  /// Sent by the Bot on its own after the job's answer had gone back.
  public var later: Bool?

  public init(
    id: String, botId: String, name: String, avatar: BotAvatar? = nil, title: String,
    status: Status, result: String? = nil, tookMs: Double = 0, files: [FromHandoffFile]? = nil,
    later: Bool? = nil
  ) {
    self.id = id
    self.botId = botId
    self.name = name
    self.avatar = avatar
    self.title = title
    self.status = status
    self.result = result
    self.tookMs = tookMs
    self.files = files
    self.later = later
  }

  private enum CodingKeys: String, CodingKey {
    case id, botId, name, avatar, title, status, result, tookMs, files, later
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decode(String.self, forKey: .botId)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    avatar = try? c.decodeIfPresent(BotAvatar.self, forKey: .avatar)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .completed
    result = try c.decodeIfPresent(String.self, forKey: .result)
    tookMs = try c.decodeIfPresent(Double.self, forKey: .tookMs) ?? 0
    files = try c.decodeIfPresent([FromHandoffFile].self, forKey: .files)
    later = try? c.decodeIfPresent(Bool.self, forKey: .later)
  }
}

/// Channel source metadata on a user message received from a Bot's chat channel.
public struct FromChannel: Codable, Hashable, Sendable {
  public struct Quoted: Codable, Hashable, Sendable {
    public var authorLabel: String
    public var text: String

    public init(authorLabel: String, text: String) {
      self.authorLabel = authorLabel
      self.text = text
    }
  }

  public var channelKey: String
  public var title: String
  public var chatTitle: String?
  public var senderLabel: String?
  public var messageId: String?
  public var topicId: String?
  public var deliveryId: String?
  public var quoted: Quoted?

  public init(
    channelKey: String, title: String, chatTitle: String? = nil, senderLabel: String? = nil,
    messageId: String? = nil, topicId: String? = nil, deliveryId: String? = nil, quoted: Quoted? = nil
  ) {
    self.channelKey = channelKey
    self.title = title
    self.chatTitle = chatTitle
    self.senderLabel = senderLabel
    self.messageId = messageId
    self.topicId = topicId
    self.deliveryId = deliveryId
    self.quoted = quoted
  }
}

/// The session that sent a message: one whose agent started or messaged this one through the
/// session tools, or one this session started, reporting that a turn ended.
public struct FromSession: Codable, Hashable, Sendable {
  public var sessionId: String
  /// Its title when it sent the message; none for a sub-agent's instructions, which name only it.
  public var title: String?
  /// Optional origin host id when sent across paired hosts (nil for local host).
  public var hostId: String?
  /// Optional display name of the origin host for cross-host attribution labels.
  public var hostName: String?
  /// False when the sender asked not to be told when the turn this message begins ends.
  public var report: Bool?
  /// Set on Kettu's report of a turn this session asked the sender for, which the thread draws
  /// from these rather than from the message's text; hosts before 0.1.9 send none.
  public var ended: Ended?
  /// Set when a Bot wrote into one of the user's own sessions.
  public var bot: FromBot?
  /// Set on Kettu's report of a job handed to a Bot: drawn as a structured handoff result card.
  public var handoff: FromHandoff?
  /// Set on a job handed to an external Bot, whose account got these words as they are.
  public var job: FromExternalJob?

  /// The agent's name and how its turn ended; a nil reason for a failure.
  public struct Ended: Codable, Hashable, Sendable {
    public var agent: String
    public var stopReason: StopReason?
    public var round: Int?
    public var completedAt: Double?
    public var entryId: String?
    public var pos: Int?

    public init(
      agent: String, stopReason: StopReason?, round: Int? = nil, completedAt: Double? = nil,
      entryId: String? = nil, pos: Int? = nil
    ) {
      self.agent = agent
      self.stopReason = stopReason
      self.round = round
      self.completedAt = completedAt
      self.entryId = entryId
      self.pos = pos
    }
  }

  public init(
    sessionId: String, title: String?, report: Bool? = nil, ended: Ended? = nil,
    hostId: String? = nil, hostName: String? = nil, bot: FromBot? = nil, handoff: FromHandoff? = nil,
    job: FromExternalJob? = nil
  ) {
    self.sessionId = sessionId
    self.title = title
    self.report = report
    self.ended = ended
    self.hostId = hostId
    self.hostName = hostName
    self.bot = bot
    self.handoff = handoff
    self.job = job
  }
}

public struct SessionUsage: Codable, Hashable, Sendable {
  public var used: Int
  public var size: Int
  public var cost: Cost?
  public var tokens: TokenTotals?
  public var cache: PromptCache?
  /// True right after compaction while waiting for the next model request's fresh count.
  public var pending: Bool?

  public struct Cost: Codable, Hashable, Sendable {
    public var amount: Double
    public var currency: String

    public init(amount: Double, currency: String) {
      self.amount = amount
      self.currency = currency
    }
  }

  public init(
    used: Int,
    size: Int,
    cost: Cost? = nil,
    tokens: TokenTotals? = nil,
    cache: PromptCache? = nil,
    pending: Bool? = nil
  ) {
    self.used = used
    self.size = size
    self.cost = cost
    self.tokens = tokens
    self.cache = cache
    self.pending = pending
  }
}

public struct PromptCache: Codable, Hashable, Sendable {
  public var lastRequestAt: Double
  public var ttl: Double?

  public init(lastRequestAt: Double, ttl: Double? = nil) {
    self.lastRequestAt = lastRequestAt
    self.ttl = ttl
  }
}

/// Measured prompt cache hit-rate drop observed after a completed turn compared with the prior baseline.
public struct PromptCacheDrop: Codable, Hashable, Sendable {
  public enum Reason: String, Codable, Hashable, Sendable {
    case modelChanged = "model_changed"
    case compacted
    case expired
    case other

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .other)
    }
  }

  public var at: Double
  public var baselineShare: Double
  public var currentShare: Double
  public var baselineCacheRead: Int
  public var currentCacheRead: Int
  public var currentTotalInput: Int
  public var missedTokens: Int
  public var reason: Reason?
  public var extraCostUsd: Double?

  public init(
    at: Double,
    baselineShare: Double,
    currentShare: Double,
    baselineCacheRead: Int,
    currentCacheRead: Int,
    currentTotalInput: Int,
    missedTokens: Int,
    reason: Reason? = nil,
    extraCostUsd: Double? = nil
  ) {
    self.at = at
    self.baselineShare = baselineShare
    self.currentShare = currentShare
    self.baselineCacheRead = baselineCacheRead
    self.currentCacheRead = currentCacheRead
    self.currentTotalInput = currentTotalInput
    self.missedTokens = missedTokens
    self.reason = reason
    self.extraCostUsd = extraCostUsd
  }
}

public struct TokenTotals: Codable, Hashable, Sendable {
  public var total: Int
  public var input: Int
  public var output: Int
  public var thought: Int?
  public var cacheRead: Int?
  public var cacheWrite: Int?

  public init(
    total: Int,
    input: Int,
    output: Int,
    thought: Int? = nil,
    cacheRead: Int? = nil,
    cacheWrite: Int? = nil
  ) {
    self.total = total
    self.input = input
    self.output = output
    self.thought = thought
    self.cacheRead = cacheRead
    self.cacheWrite = cacheWrite
  }
}

public struct SubagentInfo: Codable, Hashable, Sendable {
  public var description: String?
  public var canCancel: Bool
  public var stateKnown: Bool
  public var stopReason: String?
  /// The model it runs on, as its agent names it; nil from hosts before it and until it is known.
  public var model: String?
  /// How hard that model thinks; nil from hosts before it and when the agent tells none.
  public var effort: String?
  /// What its Swarm says of it; nil for a sub-agent of no Swarm.
  public var swarmMember: SwarmMember?

  public struct SwarmMember: Codable, Hashable, Sendable {
    /// Its model, which can end with the effort.
    public var model: String?
  }
}

public enum ConfigValue: Codable, Hashable, Sendable {
  case string(String)
  case bool(Bool)

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else {
      self = .string(try container.decode(String.self))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .string(let value): try container.encode(value)
    case .bool(let value): try container.encode(value)
    }
  }

  public var json: JSONValue {
    switch self {
    case .string(let value): .string(value)
    case .bool(let value): .bool(value)
    }
  }
}

/// An active non-standard speed tier on a session's configuration, whether driven by a multi-tier
/// `service-tier` select option or a legacy boolean `fast` / `fast-mode` switch.
public struct ActiveSpeed: Hashable, Sendable {
  public enum Tier: String, Hashable, Sendable {
    case fast
    case ultrafast
  }

  public var tier: Tier
  /// Display label from the host (the active choice name for `service-tier`, or the switch name
  /// for boolean `fast`), suitable for trigger badges and accessibility labels.
  public var label: String
  /// True when driven by a multi-tier `service-tier` select rather than a boolean fast toggle.
  public var isSelect: Bool

  public init(tier: Tier, label: String, isSelect: Bool = false) {
    self.tier = tier
    self.label = label
    self.isSelect = isSelect
  }

  public var isUltrafast: Bool { tier == .ultrafast }
}

public struct ConfigOption: Codable, Hashable, Sendable, Identifiable {
  public enum Category: String, Codable, Sendable {
    case mode, model
    case modelConfig = "model_config"
    case thoughtLevel = "thought_level"
    case other

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .other)
    }
  }

  public struct Choice: Codable, Hashable, Sendable {
    public var value: String
    public var name: String
    public var description: String?
    public var group: String?
    /// The canonical model identifier this choice represents, when reported by the host.
    public var modelId: String?
    /// The choice of the same model that menus show in place of this one.
    public var shownAs: String?

    public init(
      value: String,
      name: String,
      description: String? = nil,
      group: String? = nil,
      modelId: String? = nil,
      shownAs: String? = nil
    ) {
      self.value = value
      self.name = name
      self.description = description
      self.group = group
      self.modelId = modelId
      self.shownAs = shownAs
    }
  }

  public var id: String
  public var name: String
  public var description: String?
  public var category: Category
  public var type: String
  public var value: ConfigValue
  public var choices: [Choice]?
  public var idleOnly: Bool?
  /// A boolean's inherited value; nil until the agent has resolved its settings.
  public var defaultValue: Bool? = nil

  private static let standardSpeedAliases: Set<String> = ["default", "standard", "off", "normal"]

  /// The chosen value of a select option.
  public var stringValue: String? {
    if case .string(let value) = value { value } else { nil }
  }

  /// A switch rather than a choice.
  public var isBoolean: Bool { type == "boolean" }

  /// Effective value of a boolean switch, resolving `"default"` through `defaultValue`.
  public var booleanValue: Bool? {
    switch value {
    case .bool(let on): on
    case .string("default"): defaultValue
    case .string: nil
    }
  }

  /// Whether a boolean switch is effectively on.
  public var isBooleanOn: Bool { booleanValue == true }

  /// A select option with at least one choice to pick from.
  public var isSelect: Bool { type == "select" && choices?.isEmpty == false }

  /// A select option in the model's configuration, such as Codex's `service-tier` speed picker.
  public var isModelConfigSelect: Bool { category == .modelConfig && isSelect }

  /// A switch for a model's faster tier, which each agent names its own way: `fast`, `fast-mode`.
  public var isFast: Bool { isBoolean && id.range(of: "fast", options: .caseInsensitive) != nil }

  /// A multi-tier speed selector (`service-tier`), sent instead of a boolean fast switch when a
  /// model advertises multiple speed tiers (such as Standard / Fast / Ultrafast).
  public var isSpeedSelect: Bool { isSelect && id == "service-tier" }

  /// The currently chosen entry of a select option, when its value matches one of `choices`.
  public var activeChoice: Choice? {
    guard let selected = stringValue else { return nil }
    return choices?.first { $0.value == selected }
  }

  /// Whether a speed-tier value represents the standard (non-accelerated) tier.
  public static func isStandardSpeed(_ value: String) -> Bool {
    let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized.isEmpty || standardSpeedAliases.contains(normalized)
  }

  /// Whether a speed-tier value or choice name represents an ultrafast tier.
  public static func isUltrafastSpeed(_ value: String) -> Bool {
    value.range(of: #"ultra[\s_-]*fast"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// The active non-standard speed tier on this option, or nil when standard/off or not a speed
  /// option.
  public var activeSpeed: ActiveSpeed? {
    if isSpeedSelect {
      guard let selected = stringValue, !Self.isStandardSpeed(selected) else { return nil }
      let choice = activeChoice
      let label = choice?.name ?? selected
      let ultrafast =
        Self.isUltrafastSpeed(selected) || (choice.map { Self.isUltrafastSpeed($0.name) } ?? false)
      return ActiveSpeed(tier: ultrafast ? .ultrafast : .fast, label: label, isSelect: true)
    }
    if isFast, isBooleanOn {
      return ActiveSpeed(tier: .fast, label: name, isSelect: false)
    }
    return nil
  }

  /// Whether the option can be set to `value`: a boolean for a switch, one of its choices otherwise.
  public func takes(_ value: ConfigValue) -> Bool {
    switch value {
    case .bool: isBoolean
    case .string(let value): !isBoolean && choices?.contains { $0.value == value } == true
    }
  }

  /// The name of the chosen value, or the value itself when no choice names it.
  public var valueName: String {
    if isBoolean, let on = booleanValue {
      return on ? "On" : "Off"
    }
    switch value {
    case .bool(let on): return on ? "On" : "Off"
    case .string(let value): return choices?.first(where: { $0.value == value })?.name ?? value
    }
  }

  /// Builds a model option focused on `value`, falling back to a synthetic select option when
  /// cached model choices are not loaded yet so model-pool filtering still runs.
  public static func modelOption(_ option: ConfigOption?, value: String?) -> ConfigOption? {
    guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    if var option {
      option.value = .string(value)
      return option
    }
    return ConfigOption(
      id: "model",
      name: "Model",
      description: nil,
      category: .model,
      type: "select",
      value: .string(value),
      choices: [],
      idleOnly: nil
    )
  }
}

extension [ConfigOption] {
  /// The switches the model menu lists: every one the agent has for the model in use.
  public var switches: [ConfigOption] { filter(\.isBoolean) }

  /// Model-configuration select options (such as Codex's `service-tier` speed picker) rendered as
  /// segmented controls in the model menu.
  public var modelConfigSelects: [ConfigOption] { filter { $0.isModelConfigSelect || $0.isSpeedSelect } }

  /// The active non-standard speed tier across the options, preferring a multi-tier `service-tier`
  /// select over a legacy boolean fast switch.
  public var activeSpeed: ActiveSpeed? {
    if let active = first(where: \.isSpeedSelect)?.activeSpeed { return active }
    return first(where: \.isFast)?.activeSpeed
  }

  /// The options with what was picked and the agent has not answered yet. While another model is
  /// picked, the level is the one that model offered when last seen, since levels differ by model;
  /// for the model in use the options hold the agent's own answer, which what was last seen, and
  /// may be long out of date, never replaces.
  public func showing(
    picks: [String: ConfigValue], levels: [String: ConfigOption], noLevels: [String] = []
  ) -> [ConfigOption] {
    let model = first { $0.category == .model && !$0.isBoolean }
    var picked: String?
    if let model, case .string(let value)? = picks[model.id], value != model.stringValue, model.takes(.string(value)) {
      picked = value
    }
    let hidesLevel = picked.map { noLevels.contains($0) } == true
    let hasLevel = contains { $0.category == .thoughtLevel }
    let addedLevel = !hasLevel && !hidesLevel ? picked.flatMap { levels[$0] } : nil

    var resolved: [ConfigOption] = compactMap { option in
      var option = option
      if option.category == .thoughtLevel {
        // 目标模型已知不提供思考等级时隐藏该选项，避免回退显示默认模型的思考等级。
        if hidesLevel { return nil }
        if let picked, let level = levels[picked] { option = level }
      }
      if let pick = picks[option.id], option.takes(pick) { option.value = pick }
      return option
    }

    if var extra = addedLevel {
      // 默认模型无思考等级但切换到的目标模型已知支持时，补回对应思考等级选项。
      if let pick = picks[extra.id], extra.takes(pick) { extra.value = pick }
      let insertAt = (resolved.firstIndex { $0.category == .model }).map { $0 + 1 } ?? resolved.endIndex
      resolved.insert(extra, at: insertAt)
    }
    return resolved
  }

  /// What `sessions.create` starts a session with: each option New session shows, at the value
  /// picked or else the agent's own, typed as the option is. An option outside the model's and
  /// the mode's categories goes only when it was picked.
  public func startValues(picks: [String: ConfigValue]) -> [String: ConfigValue] {
    var values: [String: ConfigValue] = [:]
    for option in self {
      let pick = picks[option.id].flatMap { option.takes($0) ? $0 : nil }
      if option.category == .other {
        values[option.id] = pick
      } else {
        values[option.id] = pick ?? option.value
      }
    }
    return values
  }
}

/// Whether a slash entry is an exclusive leading command or a stackable skill.
public enum SlashCommandKind: String, Codable, Hashable, Sendable {
  case command
  case skill
}

public struct SlashCommand: Codable, Hashable, Sendable {
  public var name: String
  public var description: String
  public var inputHint: String?
  /// Defaults to `.command` when omitted by older hosts or unannotated agents.
  public var kind: SlashCommandKind?
  /// Set on Kettu's own commands; an agent's carry none. Hosts before them send none.
  public var source: CommandSource?

  /// Whether this entry is explicitly marked as a stackable skill.
  public var isSkill: Bool { kind == .skill }

  public init(
    name: String,
    description: String,
    inputHint: String? = nil,
    kind: SlashCommandKind? = nil,
    source: CommandSource? = nil
  ) {
    self.name = name
    self.description = description
    self.inputHint = inputHint
    self.kind = kind
    self.source = source
  }

  private enum CodingKeys: String, CodingKey {
    case name, description, inputHint, kind, source
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    description = try container.decode(String.self, forKey: .description)
    inputHint = try container.decodeIfPresent(String.self, forKey: .inputHint)
    kind = try? container.decodeIfPresent(SlashCommandKind.self, forKey: .kind)
    source = try container.decodeIfPresent(CommandSource.self, forKey: .source)
  }
}

public enum UserContent: Codable, Hashable, Sendable {
  case text(String)
  /// The text starts with one of Kettu's commands, which the host expanded; the text stays what
  /// the user typed. Hosts before commands send none.
  case command(String, CommandRun)
  case ref(ContentRef)

  enum CodingKeys: String, CodingKey { case type, text, ref, command }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(String.self, forKey: .type) {
    case "ref": self = .ref(try container.decode(ContentRef.self, forKey: .ref))
    default:
      let text = try container.decode(String.self, forKey: .text)
      if let run = try? container.decodeIfPresent(CommandRun.self, forKey: .command) {
        self = .command(text, run)
      } else {
        self = .text(text)
      }
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .text(let text), .command(let text, _):
      try container.encode("text", forKey: .type)
      try container.encode(text, forKey: .text)
    case .ref(let ref):
      try container.encode("ref", forKey: .type)
      try container.encode(ref, forKey: .ref)
    }
  }
}

/// Utilities for stripping legacy Bot coordinator context preambles injected into older hosts'
/// user messages so system instructions and ROLE.md never leak into UI bubbles, mentions,
/// previews, copy text, or search hits.
public enum BotContextPreamble {
  private static let openTag = "<kettu-bot-context>"
  private static let closeTag = "</kettu-bot-context>"

  /// Strips one or more leading `<kettu-bot-context>...</kettu-bot-context>` blocks along with
  /// their trailing line breaks and blank lines. Non-leading blocks and unclosed tags are left
  /// untouched.
  public static func strip(from text: String) -> String {
    var current = Substring(text)
    var strippedAny = false
    while let rest = stripSingleLeading(current) {
      current = rest
      strippedAny = true
    }
    return strippedAny ? String(current) : text
  }

  private static func stripSingleLeading(_ text: Substring) -> Substring? {
    guard text.hasPrefix(openTag) else { return nil }
    let afterOpen = text.index(text.startIndex, offsetBy: openTag.count)
    var openScan = afterOpen
    while openScan < text.endIndex && (text[openScan] == " " || text[openScan] == "\t") {
      openScan = text.index(after: openScan)
    }
    // Require the opening tag to stand on its own line or close immediately.
    if openScan < text.endIndex {
      let next = text[openScan]
      let validAfterOpen =
        next == "\n" || next == "\r" || next == "\r\n" || text[openScan...].hasPrefix(closeTag)
      if !validAfterOpen { return nil }
    }
    guard let closeRange = text[afterOpen...].range(of: closeTag) else { return nil }
    var scan = closeRange.upperBound
    while scan < text.endIndex && (text[scan] == " " || text[scan] == "\t") {
      scan = text.index(after: scan)
    }
    // Require the closing tag to finish the string or stand at the end of its line.
    guard scan < text.endIndex else { return text[text.endIndex...] }
    let afterClose = text[scan]
    guard afterClose == "\n" || afterClose == "\r" || afterClose == "\r\n" else { return nil }
    var cursor = text.index(after: scan)

    // Consume trailing blank lines (both CRLF and LF) while preserving indentation on the first
    // real line of user content.
    while cursor < text.endIndex {
      var lineScan = cursor
      while lineScan < text.endIndex && (text[lineScan] == " " || text[lineScan] == "\t") {
        lineScan = text.index(after: lineScan)
      }
      if lineScan == text.endIndex {
        return text[text.endIndex...]
      }
      let ch = text[lineScan]
      if ch == "\n" || ch == "\r" || ch == "\r\n" {
        cursor = text.index(after: lineScan)
      } else {
        break
      }
    }
    return text[cursor...]
  }
}

extension [UserContent] {
  /// Content sanitized for display, copy, mentions, previews, and search: strips any leading
  /// legacy `<kettu-bot-context>...</kettu-bot-context>` preamble from the first text block and
  /// omits that block if it becomes empty.
  public var displayContent: [UserContent] {
    var result: [UserContent] = []
    result.reserveCapacity(count)
    var handledFirstText = false
    for part in self {
      if !handledFirstText, case .text(let text) = part {
        handledFirstText = true
        let stripped = BotContextPreamble.strip(from: text)
        if !stripped.isEmpty {
          result.append(.text(stripped))
        }
        continue
      }
      result.append(part)
    }
    return result
  }

  /// The text parts joined, for a row or a notification.
  public var plainText: String {
    displayContent.compactMap {
      switch $0 {
      case .text(let text), .command(let text, _): text
      default: nil
      }
    }.joined(separator: "\n")
  }

  /// The command the message starts with, as the host expanded it.
  public var commandRun: CommandRun? {
    for content in self {
      if case .command(_, let run) = content { return run }
    }
    return nil
  }
}

public enum ContentRef: Codable, Hashable, Sendable {
  /// A picture with its bytes, or one the thread store keeps, named by `blob`, whose bytes
  /// `sessions.blob` gives.
  case image(mimeType: String, data: String?, blob: String?)
  case audio(mimeType: String, data: String, size: Int, name: String?)
  case video(mimeType: String, data: String, size: Int, name: String?)
  case link(uri: String, name: String)
  case attachment(Attachment)
  /// A terminal, browser tab or device of the session the user referenced, which lets its agent
  /// use it; `name` as it read then. Hosts before 0.1.14 take none.
  case terminal(id: String, name: String)
  case page(tabId: String, name: String)
  case device(id: String, name: String)
  /// An item a plugin's mention source offered that the user chose; the plugin adds its content to
  /// the message when it is sent. Hosts before plugins take none.
  case plugin(PluginMentionRef)
  case unsupported(label: String)

  enum CodingKeys: String, CodingKey {
    case kind, mimeType, data, blob, size, name, uri, attachment, label, terminalId, tabId, deviceId
    case pluginId, source, item, word
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .kind) {
    case "image":
      self = .image(
        mimeType: try c.decode(String.self, forKey: .mimeType), data: try c.decodeIfPresent(String.self, forKey: .data),
        blob: try c.decodeIfPresent(String.self, forKey: .blob))
    case "audio":
      self = .audio(
        mimeType: try c.decode(String.self, forKey: .mimeType), data: try c.decode(String.self, forKey: .data),
        size: try c.decode(Int.self, forKey: .size),
        name: try c.decodeIfPresent(String.self, forKey: .name))
    case "video":
      self = .video(
        mimeType: try c.decode(String.self, forKey: .mimeType), data: try c.decode(String.self, forKey: .data),
        size: try c.decode(Int.self, forKey: .size),
        name: try c.decodeIfPresent(String.self, forKey: .name))
    case "link":
      self = .link(uri: try c.decode(String.self, forKey: .uri), name: try c.decode(String.self, forKey: .name))
    case "attachment":
      self = .attachment(try c.decode(Attachment.self, forKey: .attachment))
    case "terminal":
      self = .terminal(
        id: try c.decode(String.self, forKey: .terminalId), name: try c.decode(String.self, forKey: .name))
    case "page":
      self = .page(tabId: try c.decode(String.self, forKey: .tabId), name: try c.decode(String.self, forKey: .name))
    case "device":
      self = .device(id: try c.decode(String.self, forKey: .deviceId), name: try c.decode(String.self, forKey: .name))
    case "plugin":
      self = .plugin(
        PluginMentionRef(
          pluginId: try c.decode(String.self, forKey: .pluginId), source: try c.decode(String.self, forKey: .source),
          item: try c.decode(String.self, forKey: .item), word: try c.decode(String.self, forKey: .word),
          name: try c.decode(String.self, forKey: .name)))
    case let kind:
      self = .unsupported(label: (try? c.decode(String.self, forKey: .label)) ?? kind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .image(let mimeType, let data, let blob):
      try c.encode("image", forKey: .kind)
      try c.encode(mimeType, forKey: .mimeType)
      try c.encodeIfPresent(data, forKey: .data)
      try c.encodeIfPresent(blob, forKey: .blob)
    case .audio(let mimeType, let data, let size, let name), .video(let mimeType, let data, let size, let name):
      if case .audio = self { try c.encode("audio", forKey: .kind) } else { try c.encode("video", forKey: .kind) }
      try c.encode(mimeType, forKey: .mimeType)
      try c.encode(data, forKey: .data)
      try c.encode(size, forKey: .size)
      try c.encode(name, forKey: .name)
    case .link(let uri, let name):
      try c.encode("link", forKey: .kind)
      try c.encode(uri, forKey: .uri)
      try c.encode(name, forKey: .name)
    case .attachment(let attachment):
      try c.encode("attachment", forKey: .kind)
      try c.encode(attachment, forKey: .attachment)
    case .terminal(let id, let name):
      try c.encode("terminal", forKey: .kind)
      try c.encode(id, forKey: .terminalId)
      try c.encode(name, forKey: .name)
    case .page(let tabId, let name):
      try c.encode("page", forKey: .kind)
      try c.encode(tabId, forKey: .tabId)
      try c.encode(name, forKey: .name)
    case .device(let id, let name):
      try c.encode("device", forKey: .kind)
      try c.encode(id, forKey: .deviceId)
      try c.encode(name, forKey: .name)
    case .plugin(let mention):
      try c.encode("plugin", forKey: .kind)
      try c.encode(mention.pluginId, forKey: .pluginId)
      try c.encode(mention.source, forKey: .source)
      try c.encode(mention.item, forKey: .item)
      try c.encode(mention.word, forKey: .word)
      try c.encode(mention.name, forKey: .name)
    case .unsupported(let label):
      try c.encode("unsupported", forKey: .kind)
      try c.encode(label, forKey: .label)
    }
  }
}

public struct Attachment: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var type: String
  public var name: String
  public var uri: String?
  public var mimeType: String?
  public var size: Int?
  public var sent: String?
  public var thumb: String?
  public var blob: String?

  public init(
    id: String, type: String, name: String, uri: String? = nil, mimeType: String? = nil, size: Int? = nil,
    sent: String? = nil, thumb: String? = nil, blob: String? = nil
  ) {
    self.id = id
    self.type = type
    self.name = name
    self.uri = uri
    self.mimeType = mimeType
    self.size = size
    self.sent = sent
    self.thumb = thumb
    self.blob = blob
  }
}

public struct PlanItem: Codable, Hashable, Sendable {
  public enum Status: String, Codable, Sendable {
    case pending
    case inProgress = "in_progress"
    case completed

    public init(from decoder: any Decoder) throws {
      try self.init(lenient: decoder, or: .pending)
    }
  }

  public var content: String
  public var priority: String
  public var status: Status
}

public enum PermissionKind: String, Codable, Sendable {
  case allowOnce = "allow_once"
  case allowAlways = "allow_always"
  case rejectOnce = "reject_once"
  case rejectAlways = "reject_always"

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .rejectOnce)
  }

  public var allows: Bool { self == .allowOnce || self == .allowAlways }
}

public enum StopReason: String, Codable, Sendable {
  case endTurn = "end_turn"
  case maxTokens = "max_tokens"
  case maxTurnRequests = "max_turn_requests"
  case refusal
  case cancelled

  public init(from decoder: any Decoder) throws {
    try self.init(lenient: decoder, or: .endTurn)
  }
}
