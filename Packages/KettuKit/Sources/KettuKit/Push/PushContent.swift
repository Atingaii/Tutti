import Foundation

/// The one-time answer a notification offers, by the agent's own name for it.
public struct PushAnswer: Codable, Hashable, Sendable {
  public var optionId: String
  public var label: String

  public init(optionId: String, label: String) {
    self.optionId = optionId
    self.label = label
  }

  init?(json: JSONValue?) {
    guard let optionId = json?["optionId"]?.stringValue, isPushId(optionId), let label = json?["label"]?.stringValue,
      !label.isEmpty
    else { return nil }
    self.init(optionId: optionId, label: label)
  }
}

/// The answers a permission's notification may give itself: allow once, and deny when the agent
/// has a way to.
public struct PushActions: Codable, Hashable, Sendable {
  public var allow: PushAnswer
  public var deny: PushAnswer?

  public init(allow: PushAnswer, deny: PushAnswer?) {
    self.allow = allow
    self.deny = deny
  }
}

/// 灵动岛与锁屏实时活动中的单条快捷选项（对齐桌面刘海岛 `IslandOptionStyle` 风格语义）。
public struct LiveQuickOption: Codable, Hashable, Sendable, Identifiable {
  public enum Style: String, Codable, Hashable, Sendable {
    case normal, recommended, allow, deny
  }

  public var id: String
  public var label: String
  public var style: Style

  public init(id: String, label: String, style: Style = .normal) {
    self.id = id
    self.label = label
    self.style = style
  }

  init?(json: JSONValue?) {
    guard let id = json?["id"]?.stringValue, isPushId(id),
      let rawLabel = json?["label"]?.stringValue
    else { return nil }
    let label = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !label.isEmpty else { return nil }
    let style = json?["style"]?.stringValue.flatMap(Style.init(rawValue:)) ?? .normal
    self.init(id: id, label: label, style: style)
  }
}

/// 灵动岛展开态与锁屏实时活动卡片的快捷选项集合（严格限制 2–3 项直选，超出自动回退进 App）。
public struct LiveQuickOptions: Codable, Hashable, Sendable {
  public enum Target: String, Codable, Hashable, Sendable {
    /// 回答 Agent 的提问单选卡片，`item.id` 为 0-based 选项索引字符串。
    case question
    /// 回答命令/文件权限审批卡片，`item.id` 为权限 `optionId`。
    case permission
  }

  /// 灵动岛单屏最多直选 3 条，防止挤压文案导致误点。
  public static let maxItems = 3

  public var target: Target
  /// 原始卡片的实际选项总数（用于超过 3 项时展示「查看全部 N 个选项」）。
  public var total: Int
  /// 提问总题数（大于 1 题时直接引导进 App 完整回答）。
  public var questionCount: Int
  /// 是否为多选复选框（多选直接引导进 App，避免岛内误操作）。
  public var multiSelect: Bool
  /// 供灵动岛与锁屏直接点选的精简选项列表（最多 3 项）。
  public var items: [LiveQuickOption]

  public init(
    target: Target, total: Int, questionCount: Int = 1, multiSelect: Bool = false, items: [LiveQuickOption]
  ) {
    self.target = target
    self.total = max(total, items.count)
    self.questionCount = max(1, questionCount)
    self.multiSelect = multiSelect
    self.items = Array(items.prefix(Self.maxItems))
  }

  init?(json: JSONValue?) {
    guard let obj = json,
      let rawTarget = obj["target"]?.stringValue,
      let target = Target(rawValue: rawTarget)
    else { return nil }
    let rawItems: [JSONValue] =
      if case .array(let list) = obj["items"] { list } else { [] }
    let items = Array(rawItems.prefix(Self.maxItems).compactMap { LiveQuickOption(json: $0) })
    let total = max(obj["total"]?.intValue ?? items.count, items.count)
    let questionCount = max(1, obj["questionCount"]?.intValue ?? 1)
    let multiSelect: Bool =
      if case .bool(let flag) = obj["multiSelect"] { flag } else { false }
    // 既无直选项又无有效汇总数时视为无效对象，避免渲染空壳。
    guard !items.isEmpty || total > 0 || questionCount > 1 else { return nil }
    self.init(
      target: target, total: total, questionCount: questionCount, multiSelect: multiSelect, items: items)
  }
}

/// What an envelope says, as the host sealed it.
public struct PushContent: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    /// A request waits; `requestId` answers it with `permissions.respond`, `actions` when the
    /// request fits in a notification.
    case permission(sessionId: String, requestId: String?, actions: PushActions?)
    case turnEnded(sessionId: String)
    /// A turn failed, a session could not start, or a routine's run failed.
    case error(sessionId: String)
    case routineEnded(sessionId: String)
    /// An agent's routines paused near a plan limit.
    case routinePaused(agentId: String)
    /// The notification of the same tag no longer applies.
    case withdraw(sessionId: String?)
    /// A Live Activity's state: how many requests wait on the host, and the session of the latest.
    case waiting(count: Int, sessionId: String?)
    /// A Live Activity's state while nothing waits: the running session it follows.
    case running(sessionId: String)
    /// A Live Activity's state: a plan limit window of the agent is used up.
    case limit(agentId: String)
    /// Local-only optimistic feedback state shown briefly (~1.2s) after an interactive tap.
    case feedback(tone: String)
    /// Lock Screen plan limit notification (90% warning, 100% reached, or window reset).
    case planLimit(agentId: String)
    /// A Live Activity's attributes, fixed while it runs.
    case activity
    /// A device of the account asks to join the host, by its request's id.
    case deviceRequest(requestId: Int)
    /// A device joined the host, by its id there.
    case deviceJoined(deviceId: String)
  }

  /// The host's id, the first 16 bytes of the SHA-256 of its Ed25519 key in base32.
  public var host: String
  public var hostName: String
  /// When the host sent it.
  public var at: Date
  /// The notification it replaces or withdraws, which is its APNs collapse id.
  public var tag: String
  /// Present only while the device wants details.
  public var title: String?
  public var body: String?
  /// What they are made of; nil where only the text is known.
  public var parts: AttentionParts?
  public var kind: Kind
  /// What a Live Activity's state says beyond its kind, from hosts that send it.
  public var facts = ActivityFacts()

  /// The session it is about, if any.
  public var sessionId: String? {
    switch kind {
    case .permission(let id, _, _), .turnEnded(let id), .error(let id), .routineEnded(let id), .running(let id): id
    case .withdraw(let id), .waiting(_, let id): id
    case .feedback: nil
    case .routinePaused, .limit, .planLimit, .activity, .deviceRequest, .deviceJoined: nil
    }
  }

  /// 解析本地 App Group 写入的同构实时活动 JSON 快照（仅限本地容器，不绕过远程推送验签）。
  public init?(localJSON json: JSONValue) {
    self.init(json: json)
  }

  /// The content of version 1, or nil when it is not one or of a kind this version does not know.
  init?(json: JSONValue) {
    guard json["v"]?.intValue == 1, let host = json["host"]?.stringValue, Relay.isHostId(host),
      let hostName = json["hostName"]?.stringValue, let at = json["at"]?.numberValue, at >= 0,
      let tag = json["tag"]?.stringValue, !tag.isEmpty, tag.utf8.count <= 64, let kind = Self.kind(json)
    else { return nil }
    self.host = host
    self.hostName = hostName
    self.at = Date(timeIntervalSince1970: at / 1000)
    self.tag = tag
    title = json["title"]?.stringValue
    body = json["body"]?.stringValue
    self.kind = kind
    facts = ActivityFacts(json: json)
    parts = Self.parts(json, of: kind)
  }

  /// The parts of a text of this kind; those of another kind say something else than the text.
  private static func parts(_ json: JSONValue, of kind: Kind) -> AttentionParts? {
    guard let parts = AttentionParts(json: json["parts"]) else { return nil }
    let endsTurn = if case .turnEnded = parts { true } else { false }
    switch kind {
    case .permission, .waiting: return endsTurn ? nil : parts
    case .turnEnded: return endsTurn ? parts : nil
    default: return nil
    }
  }

  private static func kind(_ json: JSONValue) -> Kind? {
    let sessionId = json["sessionId"]?.stringValue.flatMap { isPushId($0) ? $0 : nil }
    switch json["kind"]?.stringValue {
    case "permission":
      guard let sessionId else { return nil }
      let requestId = json["requestId"]?.stringValue.flatMap { isPushId($0) ? $0 : nil }
      let actions = PushAnswer(json: json["actions"]?["allow"]).map {
        PushActions(allow: $0, deny: PushAnswer(json: json["actions"]?["deny"]))
      }
      return .permission(sessionId: sessionId, requestId: requestId, actions: requestId == nil ? nil : actions)
    case "turn-ended": return sessionId.map { .turnEnded(sessionId: $0) }
    case "error": return sessionId.map { .error(sessionId: $0) }
    case "routine-ended": return sessionId.map { .routineEnded(sessionId: $0) }
    case "routine-paused":
      return json["agentId"]?.stringValue.flatMap { isPushId($0) ? .routinePaused(agentId: $0) : nil }
    case "withdraw": return .withdraw(sessionId: sessionId)
    case "waiting":
      guard let count = json["count"]?.intValue, count >= 0 else { return nil }
      return .waiting(count: count, sessionId: sessionId)
    case "running": return sessionId.map { .running(sessionId: $0) }
    case "limit":
      return json["agentId"]?.stringValue.flatMap { isPushId($0) ? .limit(agentId: $0) : nil }
    case "feedback":
      let tone = json["tone"]?.stringValue ?? "allow"
      return .feedback(tone: tone)
    case "plan-limit":
      return json["agentId"]?.stringValue.flatMap { isPushId($0) ? .planLimit(agentId: $0) : nil }
    case "activity": return .activity
    case "device-request":
      guard let requestId = json["requestId"]?.intValue, requestId > 0 else { return nil }
      return .deviceRequest(requestId: requestId)
    case "device-joined":
      return json["deviceId"]?.stringValue.flatMap { isPushId($0) ? .deviceJoined(deviceId: $0) : nil }
    default: return nil
    }
  }
}

/// What a Live Activity's state says beyond how many requests wait, from hosts that follow a
/// running session and send the newest request; each is nil from a host that does not.
public struct ActivityFacts: Hashable, Sendable {
  /// A plan's progress: the steps done, all of them, the step at work, and the latest done step.
  public struct Plan: Hashable, Sendable {
    public var done: Int
    public var total: Int
    public var current: String?
    /// 最近完成的步骤标题（如 4/4 全部完成后展示最后一步名称，或进行中展示上一步）。
    public var lastCompleted: String?

    public init(done: Int, total: Int, current: String? = nil, lastCompleted: String? = nil) {
      self.done = done
      self.total = total
      self.current = current
      self.lastCompleted = lastCompleted
    }
  }

  /// The agent of the session, or of the used-up limit.
  public var agentId: String?
  /// The newest waiting request, which the activity answers as its notification would.
  public var requestId: String?
  public var actions: PushActions?
  /// When the newest request began to wait.
  public var since: Date?
  /// The running turn's plan and when the turn began.
  public var plan: Plan?
  public var turnStartedAt: Date?
  /// How long the ended turn worked.
  public var worked: TimeInterval?
  /// The used-up window's name and when it resets.
  public var window: String?
  public var resetsAt: Date?
  /// 当前会话所属的项目目录名，供运行中与结束卡片展示。
  public var projectName: String?
  /// What a request is about in the agent's words, above the command in the body.
  public var ask: String?
  /// What allowing the request leads to beyond the folder.
  public var caution: String?
  /// The pull request a finished session opened.
  public var pullRequest: Int?
  /// The project's folder is a Git repository.
  public var projectIsRepo = false
  /// 请求动作类型（如 execute、edit、review），用于展示对应语义图标。
  public var actionKind: String?
  /// 文件编辑请求的新增与删除行数摘要。
  public var diffAdded: Int?
  public var diffRemoved: Int?
  /// 会话失败时的退出码，用于出错态紧凑标签。
  public var exitCode: Int?
  /// 套餐限额用完时的账号/套餐展示名与受阻会话数量。
  public var planLabel: String?
  public var pausedSessions: Int?
  /// 灵动岛与锁屏实时活动的 2–3 项快捷选项集合（支持单选提问与权限三选一）。
  public var quickOptions: LiveQuickOptions?
  /// 回合完成时改动的文件总数，用于锁屏通知副标题精炼展示。
  public var changedFiles: Int?
  /// 套餐额度通知级别（"warning" / "reached" / "reset"），用于决定中断级别。
  public var limitLevel: String?
  /// 运行中会话所处阶段（如 thinking / writing / execute / edit / compacting）。
  public var phase: String?
  /// 运行中会话当前工具类型（如 execute / edit / read / search / fetch）。
  public var activityKind: String?
  /// The ended turn left work running in the background, and how much when its host counts it.
  public var waitsOnBackground = false
  public var backgroundTasks: Int?
  /// Number of concurrent running sessions across visible hosts (>1 shows "+N running").
  public var runningCount: Int?
  /// Permission risk rating when carried by the host push or local Live Activity snapshot.
  public var risk: PermissionRisk?
  /// Deny-only option carried when Face ID approval lock or a destructive permission hides Allow.
  public var denyOnly: PushAnswer?
  /// True when Face ID approval lock requires opening Kettu to allow a waiting permission.
  public var requireFaceIDToAllow = false
  /// True when details are intentionally redacted for Lock Screen privacy across any state.
  public var redacted = false
  /// Secondary status line shown in the 1.2s optimistic feedback state (e.g. "1 more waiting...").
  public var feedbackSubnote: String?
  /// Short status pill shown on the trailing side of the optimistic feedback state.
  public var feedbackPill: String?
  /// Remaining waiting requests after the answered request, preserved across updates and expiry.
  public var feedbackRemaining: Int?
  /// Stable dismiss key for user-dismissible terminal states (`error`, `ended`, `limit`).
  public var dismissKey: String?
  /// Optional sound scenario override from the host (for example, `bot` or `subtask`).
  public var soundScenario: KettuNotificationSoundScenario?

  public init() {}

  init(json: JSONValue) {
    agentId = json["agentId"]?.stringValue.flatMap { isPushId($0) ? $0 : nil }
    requestId = json["requestId"]?.stringValue.flatMap { isPushId($0) ? $0 : nil }
    actions = PushAnswer(json: json["actions"]?["allow"]).map {
      PushActions(allow: $0, deny: PushAnswer(json: json["actions"]?["deny"]))
    }
    risk = json["risk"]?.stringValue.flatMap(PermissionRisk.init(rawValue:))
    denyOnly = PushAnswer(json: json["denyOnly"]) ?? (actions == nil ? PushAnswer(json: json["actions"]?["deny"]) : nil)
    if case .bool(let flag) = json["requireFaceIDToAllow"] { requireFaceIDToAllow = flag }
    if case .bool(let flag) = json["redacted"] { redacted = flag }
    feedbackSubnote = json["feedbackSubnote"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    feedbackPill = json["feedbackPill"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    feedbackRemaining = json["feedbackRemaining"]?.intValue.flatMap { $0 >= 0 ? $0 : nil }
    dismissKey = json["dismissKey"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    since = Self.date(json["since"])
    if let done = json["plan"]?["done"]?.intValue, let total = json["plan"]?["total"]?.intValue, total > 0,
      (0...total).contains(done)
    {
      plan = Plan(
        done: done,
        total: total,
        current: json["plan"]?["current"]?.stringValue,
        lastCompleted: json["plan"]?["lastCompleted"]?.stringValue)
    }
    turnStartedAt = Self.date(json["turnStartedAt"])
    worked = json["workedMs"]?.numberValue.flatMap { $0 >= 0 ? $0 / 1000 : nil }
    window = json["label"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    resetsAt = Self.date(json["resetsAt"])
    projectName = json["project"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    ask = json["ask"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    caution = json["caution"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    projectIsRepo = json["repo"]?.boolValue == true
    pullRequest = json["pullRequest"]?.intValue.flatMap { $0 > 0 ? $0 : nil }
    actionKind = json["actionKind"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    diffAdded = json["diffAdded"]?.intValue.flatMap { $0 >= 0 ? $0 : nil }
    diffRemoved = json["diffRemoved"]?.intValue.flatMap { $0 >= 0 ? $0 : nil }
    exitCode = json["exitCode"]?.intValue
    planLabel = json["planLabel"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    pausedSessions = json["pausedSessions"]?.intValue.flatMap { $0 > 0 ? $0 : nil }
    quickOptions = LiveQuickOptions(json: json["quickOptions"])
    changedFiles = json["changedFiles"]?.intValue.flatMap { $0 > 0 ? $0 : nil }
    limitLevel = json["limitLevel"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    phase = json["phase"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    activityKind = json["activityKind"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    backgroundTasks = json["backgroundTasks"]?.intValue.flatMap { $0 > 0 ? $0 : nil }
    waitsOnBackground = backgroundTasks != nil || json["waitsOnBackground"]?.boolValue == true
    runningCount = json["runningCount"]?.intValue.flatMap { $0 > 0 ? $0 : nil }
    soundScenario = json["soundScenario"]?.stringValue.flatMap(KettuNotificationSoundScenario.init(rawValue:))
  }

  private static func date(_ json: JSONValue?) -> Date? {
    json?.numberValue.flatMap { $0 >= 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
  }
}

/// An id as the hosts allow one in a push: 1 to 200 characters.
func isPushId(_ text: String) -> Bool { (1...200).contains(text.utf16.count) }

#if DEBUG
  extension PushContent {
    /// Content as a debug gallery writes it, unsealed, for pictures of states hosts do not send yet.
    public static func unsealed(_ json: JSONValue) -> PushContent? { PushContent(json: json) }
  }
#endif
