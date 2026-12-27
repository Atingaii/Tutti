import Foundation

public enum SessionAttention: String, Codable, Sendable {
  case none, permission, unread, error
}

public struct PullRequestRef: Codable, Hashable, Sendable {
  public var number: Int
  public var state: String
  public var url: String
}

/// One of a session's pull requests: those opened in it, then its branch's.
public struct SessionPullRequest: Codable, Hashable, Sendable, Identifiable {
  public var url: String
  public var owner: String
  public var repo: String
  public var number: Int
  /// `open`, `draft`, `merged` or `closed`; nil until the host's gh has answered.
  public var state: String?
  /// An open one has a failing check.
  public var failing: Bool

  public init(url: String, owner: String, repo: String, number: Int, state: String?, failing: Bool) {
    self.url = url
    self.owner = owner
    self.repo = repo
    self.number = number
    self.state = state
    self.failing = failing
  }

  public var id: String { url }
}

public struct SessionSummary: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var agentId: String
  /// The agent, model and effort the user chose while another agent holds the session after a limit.
  public var home: SessionHome?
  public var projectPath: String
  public var scratch: Bool
  public var title: String?
  public var status: SessionStatus
  public var attention: SessionAttention
  public var permissionCount: Int
  public var createdAt: Double
  public var updatedAt: Double
  public var parentId: String?
  public var origin: SessionOrigin
  /// A workflow step's session: the task, step and round it works for.
  public var task: SessionTaskRef?
  /// Bot ownership metadata for `bot_main` and `bot_work` sessions; nil on older hosts.
  public var bot: BotSessionRef?
  public var description: String?
  public var missing: Bool
  public var branch: String?
  public var pr: PullRequestRef?
  /// Every pull request of it, from hosts that list them; `pr` is the first.
  public var prs: [SessionPullRequest]?
  /// The harness's own id for it, which its CLI resumes; nil until known.
  public var acpSessionId: String?
  public var model: String?
  public var provider: SessionProviderView? = nil
  public var pinnedAt: Double?
  /// Where this session is pinned (`'project'`, `'global'`, or `'sidebar'`); nil reads as `'global'` when pinned.
  public var pinScope: PinScope? = nil
  public var archivedAt: Double?
  /// Set while it is a prepared session: New session's own, off the lists until its first message.
  public var prepared: PreparedInfo?
  /// Its latest plan's progress, while it has a plan and is not closed.
  public var plan: PlanProgress?
  /// When its running turn started, in ms.
  public var turnStartedAt: Double?
  /// 当前正在执行的工具调用摘要（命令首行 / 文件路径 / 搜索词等），旧主机为空。
  public var activity: SessionActivity? = nil
  /// 当前运行回合所处阶段（如 thinking / writing / execute / edit），旧主机为空。
  public var phase: String? = nil
  /// The worktree it works in; nil when it works in `projectPath`, and from older hosts.
  public var worktree: SessionWorktree?
  /// How its last turn ended; nil while a turn runs, before any ended, and from older hosts.
  public var lastTurn: LastTurn?
  /// Main thread's prompt cache snapshot as its last turn or request left it; nil on older hosts.
  public var cache: PromptCache? = nil
  /// Lightweight Swarm summary for Coordinator sessions; nil on non-Swarm sessions and older hosts.
  public var swarm: SwarmBadgeSummary? = nil
  /// The work it left running in the background; nil from older hosts, and all zero for none.
  public var stillRunning: StillRunning? = nil
  /// Set when a restart, an update or a crash cut its running turn off; nil once cleared.
  public var interrupted: SessionInterruption? = nil

  /// The folder it works in: its worktree's when it has one, else its project's, which it stays
  /// grouped and named by.
  public var folder: String { worktree?.path ?? projectPath }

  /// True for a Bot coordinator main session (`bot_main`).
  public var isBotMain: Bool { origin == .botMain || bot?.role == .main }

  /// True for a Bot dispatched work session (`bot_work`).
  public var isBotWork: Bool { origin == .botWork || bot?.role == .work }

  /// True when this non-archived session should appear under a registered project: an ordinary
  /// user session, or a Bot work session (`bot_work`) put in its project. A session that does not
  /// say where it shows follows its Bot, which is in `shownBotIds` when it shows its work.
  public func isProjectListed(shownBotIds: Set<String> = []) -> Bool {
    if origin == .user { return true }
    guard origin == .botWork, !scratch, let bot else { return false }
    return bot.visibility.map { $0 == .project } ?? shownBotIds.contains(bot.botId)
  }

  /// True when this session belongs exclusively to a Bot conversation (`bot_main`)
  /// and must stay hidden from normal project session lists.
  public var isHiddenFromNormalProjectList: Bool {
    origin == .botMain
  }

  /// Effective pin place when pinned (`nil` when unpinned; absent or unknown `pinScope` reads as `.global`).
  public var effectivePinScope: PinScope? {
    guard pinnedAt != nil else { return nil }
    return pinScope ?? .global
  }

  /// True when this archived session should remain visible in archived lists (archived `bot_work`
  /// stays searchable with a Bot badge, while `bot_main` stays hidden).
  public var isVisibleInArchive: Bool {
    archivedAt != nil && origin != .subagent && origin != .botMain
  }

  private enum CodingKeys: String, CodingKey {
    case id, agentId, home, projectPath, scratch, title, status, attention, permissionCount, createdAt, updatedAt
    case parentId, origin, task, bot, description, missing, branch, pr, prs, acpSessionId, model, provider
    case pinnedAt, pinScope, archivedAt, prepared, plan, turnStartedAt, activity, phase, worktree, lastTurn
    case cache, swarm, stillRunning, interrupted
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    agentId = try container.decode(String.self, forKey: .agentId)
    home = try? container.decodeIfPresent(SessionHome.self, forKey: .home)
    projectPath = try container.decode(String.self, forKey: .projectPath)
    scratch = try container.decode(Bool.self, forKey: .scratch)
    title = try container.decodeIfPresent(String.self, forKey: .title)
    status = try container.decode(SessionStatus.self, forKey: .status)
    attention = try container.decode(SessionAttention.self, forKey: .attention)
    permissionCount = try container.decode(Int.self, forKey: .permissionCount)
    createdAt = try container.decode(Double.self, forKey: .createdAt)
    updatedAt = try container.decode(Double.self, forKey: .updatedAt)
    parentId = try container.decodeIfPresent(String.self, forKey: .parentId)
    origin = try container.decode(SessionOrigin.self, forKey: .origin)
    task = try container.decodeIfPresent(SessionTaskRef.self, forKey: .task)
    bot = try container.decodeIfPresent(BotSessionRef.self, forKey: .bot)
    description = try container.decodeIfPresent(String.self, forKey: .description)
    missing = try container.decode(Bool.self, forKey: .missing)
    branch = try container.decodeIfPresent(String.self, forKey: .branch)
    pr = try container.decodeIfPresent(PullRequestRef.self, forKey: .pr)
    prs = try container.decodeIfPresent([SessionPullRequest].self, forKey: .prs)
    acpSessionId = try container.decodeIfPresent(String.self, forKey: .acpSessionId)
    model = try container.decodeIfPresent(String.self, forKey: .model)
    provider = try container.decodeIfPresent(SessionProviderView.self, forKey: .provider)
    pinnedAt = try container.decodeIfPresent(Double.self, forKey: .pinnedAt)
    pinScope = PinScope.decodeLenient(from: container, forKey: .pinScope)
    archivedAt = try container.decodeIfPresent(Double.self, forKey: .archivedAt)
    prepared = try container.decodeIfPresent(PreparedInfo.self, forKey: .prepared)
    plan = try container.decodeIfPresent(PlanProgress.self, forKey: .plan)
    turnStartedAt = try container.decodeIfPresent(Double.self, forKey: .turnStartedAt)
    activity = try container.decodeIfPresent(SessionActivity.self, forKey: .activity)
    phase = try container.decodeIfPresent(String.self, forKey: .phase)
    worktree = try container.decodeIfPresent(SessionWorktree.self, forKey: .worktree)
    lastTurn = try container.decodeIfPresent(LastTurn.self, forKey: .lastTurn)
    cache = try container.decodeIfPresent(PromptCache.self, forKey: .cache)
    swarm = try container.decodeIfPresent(SwarmBadgeSummary.self, forKey: .swarm)
    stillRunning = try container.decodeIfPresent(StillRunning.self, forKey: .stillRunning)
    interrupted = try container.decodeIfPresent(SessionInterruption.self, forKey: .interrupted)
  }
}

/// How a session's last turn ended. `failed` and `limit` ended with an error, the latter refused
/// by a used-up plan limit window; the others are the agent's own stop reasons.
public struct LastTurn: Codable, Hashable, Sendable {
  public enum Reason: String, Codable, Hashable, Sendable {
    case endTurn = "end_turn"
    case maxTokens = "max_tokens"
    case maxTurnRequests = "max_turn_requests"
    case refusal, cancelled, failed, limit
    /// A reason newer hosts may send.
    case other

    public init(from decoder: any Decoder) throws { try self.init(lenient: decoder, or: .other) }
  }

  /// The window that stopped a `limit` turn.
  public struct Limit: Codable, Hashable, Sendable {
    /// Such as `5h` or `7d`, as the plan limits name it.
    public var window: String
    /// The window's name, such as "5-hour".
    public var label: String
    /// The account as the agent names it, or the agent's name without one.
    public var account: String
    /// When the window resets, in ms; nil when unknown.
    public var resetsAt: Double?
  }

  /// Whether a quota-limited session is scheduled to continue automatically, explicitly stopped,
  /// or unknown (when an older host omits `continuesAt`).
  public enum ContinueSchedule: Hashable, Sendable {
    /// Epoch ms when the host plans to continue the session.
    case at(Double)
    /// The host sent `"continuesAt": null`: stopped without automatic continue.
    case stopped
  }

  public var reason: Reason
  /// Failure sub-reason when `reason == .failed` (e.g. `"usage_limit"`).
  public var failureReason: String?
  /// In ms.
  public var endedAt: Double
  /// How long the turn worked, in ms, when reported by the host.
  public var workedMs: Double?
  /// Number of files changed during the turn, when reported by the host.
  public var changedFiles: Int?
  /// Plain one-line reply summary for a completed turn, when available.
  public var summary: String?
  /// Exit code extracted from a failed turn, when available.
  public var exitCode: Int?
  /// The error's first line, for `failed` and `limit`.
  public var error: String?
  public var limit: Limit?
  /// Future retry timestamp parsed from an agent's error text, in ms, when known.
  public var retryAt: Double?
  /// Auto-continue schedule reported by the host: `.at(ms)`, `.stopped` (`null`), or `nil` when
  /// the key is absent (older hosts or non-limit turns).
  public var continueSchedule: ContinueSchedule?
  /// Agent that will carry the session on at `continuesAt` when it differs from the current one.
  public var continuesBy: String?

  /// Scheduled auto-continue timestamp in ms, or nil when stopped or unreported.
  public var continuesAt: Double? {
    if case .at(let ms) = continueSchedule { ms } else { nil }
  }

  /// True when this turn represents a quota-exhausted stop (never billing, auth, or other errors).
  public var isQuotaLimit: Bool {
    reason == .limit || (reason == .failed && failureReason == "usage_limit")
  }

  private enum CodingKeys: String, CodingKey {
    case reason, failureReason, endedAt, workedMs, changedFiles, summary, exitCode, error, limit
    case retryAt, continuesAt, continuesBy
  }

  public init(
    reason: Reason,
    failureReason: String? = nil,
    endedAt: Double,
    workedMs: Double? = nil,
    changedFiles: Int? = nil,
    summary: String? = nil,
    exitCode: Int? = nil,
    error: String? = nil,
    limit: Limit? = nil,
    retryAt: Double? = nil,
    continueSchedule: ContinueSchedule? = nil,
    continuesBy: String? = nil
  ) {
    self.reason = reason
    self.failureReason = failureReason
    self.endedAt = endedAt
    self.workedMs = workedMs
    self.changedFiles = changedFiles
    self.summary = summary
    self.exitCode = exitCode
    self.error = error
    self.limit = limit
    self.retryAt = retryAt
    self.continueSchedule = continueSchedule
    self.continuesBy = continuesBy
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    reason = try c.decode(Reason.self, forKey: .reason)
    failureReason = try c.decodeIfPresent(String.self, forKey: .failureReason)
    endedAt = try c.decode(Double.self, forKey: .endedAt)
    workedMs = try c.decodeIfPresent(Double.self, forKey: .workedMs)
    changedFiles = try c.decodeIfPresent(Int.self, forKey: .changedFiles)
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    exitCode = try c.decodeIfPresent(Int.self, forKey: .exitCode)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    limit = try c.decodeIfPresent(Limit.self, forKey: .limit)
    retryAt = try c.decodeIfPresent(Double.self, forKey: .retryAt)
    if c.contains(.continuesAt) {
      if try c.decodeNil(forKey: .continuesAt) {
        continueSchedule = .stopped
      } else if let ms = try c.decodeIfPresent(Double.self, forKey: .continuesAt), ms.isFinite {
        continueSchedule = .at(ms)
      } else {
        continueSchedule = .stopped
      }
    } else {
      continueSchedule = nil
    }
    continuesBy = try c.decodeIfPresent(String.self, forKey: .continuesBy)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(reason, forKey: .reason)
    try c.encodeIfPresent(failureReason, forKey: .failureReason)
    try c.encode(endedAt, forKey: .endedAt)
    try c.encodeIfPresent(workedMs, forKey: .workedMs)
    try c.encodeIfPresent(changedFiles, forKey: .changedFiles)
    try c.encodeIfPresent(summary, forKey: .summary)
    try c.encodeIfPresent(exitCode, forKey: .exitCode)
    try c.encodeIfPresent(error, forKey: .error)
    try c.encodeIfPresent(limit, forKey: .limit)
    try c.encodeIfPresent(retryAt, forKey: .retryAt)
    switch continueSchedule {
    case .at(let ms): try c.encode(ms, forKey: .continuesAt)
    case .stopped: try c.encodeNil(forKey: .continuesAt)
    case nil: break
    }
    try c.encodeIfPresent(continuesBy, forKey: .continuesBy)
  }
}

/// The worktree a session works in, as its summary carries it.
public struct SessionWorktree: Codable, Hashable, Sendable {
  public var path: String
  public var branch: String
  /// The ref it was cut from, as named when it was created.
  public var base: String
  public var baseOid: String
  /// Such as `ready`, `setup` or `missing`; kept as sent, since newer hosts may add states.
  public var state: String
  /// Why its preparation stopped, with state `setup-failed`.
  public var failure: WorktreeFailure?
  /// The repositories the last removal left on disk, and why; nil when it left none.
  public var kept: [WorktreeKeptRepository]?
  /// The commits its removal left no branch for, until the host restarts; nil when there are none
  /// and from older hosts.
  public var saved: [WorktreeSavedCommits]?

  /// Kettu made it and has not removed it, so it is on disk or should be.
  public var isLive: Bool { !path.isEmpty && state != "removed" && state != "gone" }

  /// The session menu offers Remove worktree: not while it is being made or prepared.
  public var canRemove: Bool { isLive && ["ready", "setup-failed", "missing"].contains(state) }
}

/// Why a worktree's preparation stopped.
public struct WorktreeFailure: Codable, Hashable, Sendable {
  /// `copy` or `setup`.
  public var stage: String
  /// Nil when the command did not exit on its own.
  public var exitCode: Int?
  public var message: String
}

/// How far a session's latest plan got, as its summary carries it.
public struct PlanProgress: Codable, Hashable, Sendable {
  public struct Step: Codable, Hashable, Sendable {
    /// From 0.
    public var index: Int
    /// The step's first line, cut short.
    public var text: String
  }

  public var done: Int
  public var total: Int
  /// The step in progress, if any.
  public var current: Step?
  /// 最近已完成步骤的序号与首行摘要，用于步骤轨迹展示（旧主机为空）。
  public var lastCompleted: Step? = nil
}

/// 运行中会话当前正在执行的工具活动（与桌面端 `SessionActivity` 结构一致）。
public struct SessionActivity: Codable, Hashable, Sendable {
  public var entryId: String
  public var toolKind: ToolEntry.Kind
  public var title: String
  /// 关键参数摘要：命令首行、文件路径、搜索关键词或 URL。
  public var detail: String?
  public var startedAt: Double

  public init(entryId: String, toolKind: ToolEntry.Kind, title: String, detail: String? = nil, startedAt: Double) {
    self.entryId = entryId
    self.toolKind = toolKind
    self.title = title
    self.detail = detail
    self.startedAt = startedAt
  }

  /// 面向灵动岛与小组件的紧凑单行描述（优先具体参数 detail，空则回退工具标题）。
  public var displayText: String? {
    if let detail = detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
      return detail
    }
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

/// What only a prepared session carries: its options as its agent reports them.
public struct PreparedInfo: Codable, Hashable, Sendable {
  public var config: [ConfigOption]
  /// The slash commands its agent reported; nil on older hosts.
  public var commands: [SlashCommand]?
  public var openedAt: Double

  public init(config: [ConfigOption], commands: [SlashCommand]? = nil, openedAt: Double) {
    self.config = config
    self.commands = commands
    self.openedAt = openedAt
  }
}

/// The title a session goes by: the list's, which carries the user's rename over the agent's own,
/// and the open session's only until the list has the session.
public func sessionTitle(summary: SessionSummary?, session: SessionView?) -> String? {
  summary.map(\.title) ?? session?.title
}

/// How a project or the No project group orders its sessions and tasks; `pin`, the order they
/// were pinned in, is the Pinned group's alone.
public enum SessionSort: String, Codable, Hashable, Sendable {
  case activity, created, name, custom, pin
}

/// One folder of a project's repository list: the project folder, a repository found in it, or
/// a folder the user added.
public struct ProjectRepository: Codable, Hashable, Sendable {
  public var path: String
  public var name: String
  /// `root`, `discovered` or `added`.
  public var source: String
  /// False for a project folder or an added folder that is no repository.
  public var git: Bool
  public var missing: Bool?

  public init(path: String, name: String, source: String, git: Bool, missing: Bool? = nil) {
    self.path = path
    self.name = name
    self.source = source
    self.git = git
    self.missing = missing
  }
}

public struct Project: Codable, Hashable, Sendable, Identifiable {
  public var path: String
  public var name: String
  /// True when `name` is a user-defined display name rather than the folder basename.
  public var customName: Bool?
  /// Custom sidebar icon (built-in icon with optional preset color, emoji, or cached custom image);
  /// nil uses the default folder icon.
  public var icon: ProjectIcon?
  /// Every source folder, `path` first, when the project has more than one.
  public var folders: [String]?
  public var missing: Bool
  public var lastOpenedAt: Double
  public var pinnedAt: Double?
  /// `'sidebar'` when pinned globally; nil reads as on its computer when `pinnedAt` is set.
  public var pinScope: PinScope?
  public var archivedAt: Double?
  /// Its place in the host's order; nil until the user moves a project there, when the host
  /// lists the latest opened first.
  public var order: Double?
  /// The host keeps an order of its projects: it sends `order`, null until the user moves one.
  /// An older host leaves it out and cannot move them.
  public var movable: Bool
  /// How its sessions and tasks are ordered; nil on hosts without session sorting.
  public var sessionSort: SessionSort?
  /// Its sessions' and tasks' ids in the order the user put them, for `custom`.
  public var sessionOrder: [String]?
  /// The project folder, the repositories in it and the added folders; nil on older hosts and
  /// until the host has looked.
  public var repositories: [ProjectRepository]?
  /// Relative paths of discovered child repositories excluded by the user; nil when none.
  public var ignoreRepositories: [String]?
  /// Subset of `folders` whose directories do not currently exist on disk; nil when none.
  public var missingFolders: [String]?

  public var id: String { path }

  /// One of its folders is a Git repository, as far as the host has looked.
  public var isRepository: Bool { repositories?.contains(where: \.git) ?? false }

  /// Effective pin place when pinned (`nil` when unpinned; `.sidebar` for global, else `.global`).
  public var effectivePinScope: PinScope? {
    guard pinnedAt != nil else { return nil }
    return pinScope == .sidebar ? .sidebar : .global
  }

  public init(
    path: String,
    name: String,
    customName: Bool? = nil,
    icon: ProjectIcon? = nil,
    folders: [String]? = nil,
    missing: Bool,
    lastOpenedAt: Double,
    pinnedAt: Double? = nil,
    pinScope: PinScope? = nil,
    archivedAt: Double? = nil,
    order: Double? = nil,
    movable: Bool = false,
    sessionSort: SessionSort? = nil,
    sessionOrder: [String]? = nil,
    repositories: [ProjectRepository]? = nil,
    ignoreRepositories: [String]? = nil,
    missingFolders: [String]? = nil
  ) {
    self.path = path
    self.name = name
    self.customName = customName
    self.icon = icon
    self.folders = folders
    self.missing = missing
    self.lastOpenedAt = lastOpenedAt
    self.pinnedAt = pinnedAt
    self.pinScope = pinScope == .sidebar ? .sidebar : nil
    self.archivedAt = archivedAt
    self.order = order
    self.movable = movable || order != nil
    self.sessionSort = sessionSort
    self.sessionOrder = sessionOrder
    self.repositories = repositories
    self.ignoreRepositories = ignoreRepositories
    self.missingFolders = missingFolders
  }

  private enum CodingKeys: String, CodingKey {
    case path, name, customName, icon, folders, missing, lastOpenedAt, pinnedAt, pinScope, archivedAt, order
    case sessionSort, sessionOrder, repositories, ignoreRepositories, missingFolders
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    path = try container.decode(String.self, forKey: .path)
    name = try container.decode(String.self, forKey: .name)
    customName = try container.decodeIfPresent(Bool.self, forKey: .customName)
    if let rawIcon = try container.decodeIfPresent(JSONValue.self, forKey: .icon) {
      icon = ProjectIcon.parse(rawIcon)
    } else {
      icon = nil
    }
    folders = try? container.decodeIfPresent([String].self, forKey: .folders)
    missing = try container.decode(Bool.self, forKey: .missing)
    lastOpenedAt = try container.decode(Double.self, forKey: .lastOpenedAt)
    pinnedAt = try? container.decodeIfPresent(Double.self, forKey: .pinnedAt)
    pinScope = PinScope.decodeLenient(from: container, forKey: .pinScope, allowed: [.sidebar])
    archivedAt = try? container.decodeIfPresent(Double.self, forKey: .archivedAt)
    order = try? container.decodeIfPresent(Double.self, forKey: .order)
    movable = container.contains(.order)
    // A sort a later host adds reads as the default rather than failing the whole list.
    sessionSort = try? container.decodeIfPresent(SessionSort.self, forKey: .sessionSort)
    sessionOrder = try? container.decodeIfPresent([String].self, forKey: .sessionOrder)
    repositories = try? container.decodeIfPresent([ProjectRepository].self, forKey: .repositories)
    ignoreRepositories = try? container.decodeIfPresent([String].self, forKey: .ignoreRepositories)
    missingFolders = try? container.decodeIfPresent([String].self, forKey: .missingFolders)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(path, forKey: .path)
    try container.encode(name, forKey: .name)
    try container.encodeIfPresent(customName, forKey: .customName)
    try container.encodeIfPresent(icon, forKey: .icon)
    try container.encodeIfPresent(folders, forKey: .folders)
    try container.encode(missing, forKey: .missing)
    try container.encode(lastOpenedAt, forKey: .lastOpenedAt)
    try container.encodeIfPresent(pinnedAt, forKey: .pinnedAt)
    try container.encodeIfPresent(pinScope, forKey: .pinScope)
    try container.encodeIfPresent(archivedAt, forKey: .archivedAt)
    if let order {
      try container.encode(order, forKey: .order)
    } else if movable {
      try container.encodeNil(forKey: .order)
    }
    try container.encodeIfPresent(sessionSort, forKey: .sessionSort)
    try container.encodeIfPresent(sessionOrder, forKey: .sessionOrder)
    try container.encodeIfPresent(repositories, forKey: .repositories)
    try container.encodeIfPresent(ignoreRepositories, forKey: .ignoreRepositories)
    try container.encodeIfPresent(missingFolders, forKey: .missingFolders)
  }
}

/// The sidebar's No project group, which holds the sessions started without a project, with the
/// orders the desktop keeps for it and for the Pinned group.
public struct NoProject: Codable, Hashable, Sendable {
  public var pinnedAt: Double?
  /// `'sidebar'` when pinned globally; nil reads as on its computer when `pinnedAt` is set.
  public var pinScope: PinScope?
  /// True when the host supports global sidebar pins (`'sidebar'`, project/task pin scopes, and `bots.pin`).
  public var sidebarPins: Bool?
  /// How its sessions are ordered; nil on older hosts.
  public var sessionSort: SessionSort?
  public var sessionOrder: [String]?
  /// How the Pinned group's sessions and tasks are ordered; nil on older hosts.
  public var pinnedSessionSort: SessionSort?
  public var pinnedSessionOrder: [String]?
  /// The Pinned group's projects and No project groups once the user reordered them.
  public var pinnedProjectOrder: [String]?

  /// Effective pin place when pinned (`nil` when unpinned; `.sidebar` for global, else `.global`).
  public var effectivePinScope: PinScope? {
    guard pinnedAt != nil else { return nil }
    return pinScope == .sidebar ? .sidebar : .global
  }

  public var supportsSidebarPins: Bool { sidebarPins == true }

  public init(
    pinnedAt: Double? = nil, pinScope: PinScope? = nil, sidebarPins: Bool? = nil,
    sessionSort: SessionSort? = nil, sessionOrder: [String]? = nil,
    pinnedSessionSort: SessionSort? = nil, pinnedSessionOrder: [String]? = nil, pinnedProjectOrder: [String]? = nil
  ) {
    self.pinnedAt = pinnedAt
    self.pinScope = pinScope == .sidebar ? .sidebar : nil
    self.sidebarPins = sidebarPins
    self.sessionSort = sessionSort
    self.sessionOrder = sessionOrder
    self.pinnedSessionSort = pinnedSessionSort
    self.pinnedSessionOrder = pinnedSessionOrder
    self.pinnedProjectOrder = pinnedProjectOrder
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    pinnedAt = try? container.decodeIfPresent(Double.self, forKey: .pinnedAt)
    pinScope = PinScope.decodeLenient(from: container, forKey: .pinScope, allowed: [.sidebar])
    sidebarPins = try? container.decodeIfPresent(Bool.self, forKey: .sidebarPins)
    sessionSort = try? container.decodeIfPresent(SessionSort.self, forKey: .sessionSort)
    sessionOrder = try? container.decodeIfPresent([String].self, forKey: .sessionOrder)
    pinnedSessionSort = try? container.decodeIfPresent(SessionSort.self, forKey: .pinnedSessionSort)
    pinnedSessionOrder = try? container.decodeIfPresent([String].self, forKey: .pinnedSessionOrder)
    pinnedProjectOrder = try? container.decodeIfPresent([String].self, forKey: .pinnedProjectOrder)
  }
}

public struct PlanLimit: Codable, Hashable, Sendable {
  public enum State: String, Codable, Sendable { case ok, warning, reached }

  public var window: String
  public var label: String
  public var usedPercent: Double?
  public var resetsAt: Double?
  public var state: State
  public var observedAt: Double
  /// The models a group window counts, by the names the agent reports; nil for whole-plan windows
  /// or older hosts that do not send it.
  public var models: [String]?
  /// What the window counts when it is money, credits or requests rather than a share of the plan.
  public var amount: Amount?
  /// The window is used up and extra usage or credits let requests through.
  public var extraUsage: Bool?

  public struct Amount: Codable, Hashable, Sendable {
    public var used: Double
    public var total: Double
    /// A currency code, or what is counted, such as credits.
    public var unit: String

    public init(used: Double, total: Double, unit: String) {
      self.used = used
      self.total = total
      self.unit = unit
    }
  }

  public init(
    window: String,
    label: String,
    usedPercent: Double?,
    resetsAt: Double?,
    state: State,
    observedAt: Double,
    models: [String]? = nil,
    amount: Amount? = nil,
    extraUsage: Bool? = nil
  ) {
    self.window = window
    self.label = label
    self.usedPercent = usedPercent
    self.resetsAt = resetsAt
    self.state = state
    self.observedAt = observedAt
    self.models = models
    self.amount = amount
    self.extraUsage = extraUsage
  }
}

/// Money left with a model provider, in its own currency.
public struct ProviderBalance: Codable, Hashable, Sendable {
  public var label: String
  public var amount: Double
  public var currency: String
}

/// A provider a harness that signs in to each one itself lists models from, by its own id.
public struct ModelProvider: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var models: Int
}

/// The rate-limit reset credits an account holds: spending one restarts its windows at once.
public struct PlanResets: Codable, Hashable, Sendable {
  /// A credit and when it runs out, nil for never.
  public struct Credit: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var until: Double?
  }

  public var count: Int
  /// The soonest first, those that never run out last; nil when only the count could be read.
  public var each: [Credit]?
  public var observedAt: Double
}

/// A model provider an OpenCode agent reaches, and what it reports of its plan or balance.
public struct AgentProvider: Codable, Hashable, Sendable, Identifiable {
  public struct Usage: Codable, Hashable, Sendable {
    /// ready, unsupported or error.
    public var state: String
    public var limits: [PlanLimit]
    public var balances: [ProviderBalance]
    public var observedAt: Double
    public var error: String?
  }

  public var id: String
  public var name: String
  public var usage: Usage?
  // How it signs in and the credentials OpenCode keeps for it; nil from hosts older than each.
  public var methods: [Method]?
  public var accounts: [Account]?
  /// The terminal command that signs in with a plan; empty when there is none.
  public var loginCommand: String?
}

public struct AgentAccount: Codable, Hashable, Sendable {
  public var kind: String
  public var label: String
  public var email: String?
  public var tier: String?
  /// The vendor's own id for the account as a hash, which tells workspaces of one email apart; nil
  /// from older hosts. Only for comparing: never shown, logged or reported.
  public var id: String?
}

/// The part of an agent's status the app shows.
public struct AgentStatus: Codable, Hashable, Sendable, Identifiable {
  /// The adapter or SDK a start runs, and whether it is installed yet.
  public struct Package: Codable, Hashable, Sendable {
    public var installed: Bool
    /// The agent's SDK, which installs itself on first use beside the user's own CLI.
    public var isSdk: Bool?
    /// Its npm name and version, the pin until one is installed; nil from older hosts.
    public var name: String?
    public var version: String?
    /// The agent's CLI itself, which runs with no adapter.
    public var isCli: Bool?
  }

  /// The user's own Claude Code or Codex.
  public struct Cli: Codable, Hashable, Sendable {
    public struct Installed: Codable, Hashable, Sendable {
      /// As the agent runs it, after resolving shims.
      public var path: String
      public var version: String?
    }

    /// A newer version, and the command that updates it the way it was installed.
    public struct Update: Codable, Hashable, Sendable {
      public var version: String
      public var command: String
    }

    /// Looked up on PATH, such as `claude`.
    public var command: String
    /// Nil when none was found.
    public var installed: Installed?
    /// How it was installed, such as `brew` or `npm`; nil when the host cannot tell.
    public var method: String?
    public var update: Update?
  }

  /// A newer adapter or CLI than the installed one, from the host's last check.
  public struct Update: Codable, Hashable, Sendable {
    public var adapterVersion: String
    public var cliVersion: String?
  }

  /// An install or update the host runs for the agent.
  public struct AgentTask: Codable, Hashable, Sendable {
    /// `install` or `update`.
    public var kind: String
    /// `running` or `failed`.
    public var state: String
    public var command: String
    public var error: String?
    /// The route a binary agent's install or a program's update took; nil for Kettu's package.
    public var method: String?
    /// The latest output lines.
    public var progress: [String]?
  }

  /// A way the host can install the harness's program, in the order it prefers them.
  public struct InstallMethod: Codable, Hashable, Sendable {
    public var id: String
    public var label: String
    public var command: String
    public var available: Bool
  }

  /// The configuration folder a start uses; `created` when Kettu made it.
  public struct ConfigDir: Codable, Hashable, Sendable {
    public var runs: String
    public var created: Bool
  }

  public struct Capabilities: Codable, Hashable, Sendable {
    /// It reports plan limits from its own report, such as Claude Code's `/usage`.
    public var reports: Bool?
    /// It lists the sessions it has for a folder, which can be imported.
    public var listSessions: Bool?
    /// It forks a whole session.
    public var forkSession: Bool?
    /// It forks a session up to one of its messages.
    public var forkAtMessage: Bool?
    /// It accepts a steered message into a running turn.
    public var steering: Bool?
    /// It cuts a session's conversation before a turn, for Edit from here.
    public var rewind: Bool?
    /// That cut also takes back the files the agent changed since.
    public var rewindFiles: Bool?
    /// 是否支持 HTTP MCP（Bot 协调器工具所必需）。
    public var mcpHttp: Bool?

    public init(
      reports: Bool? = nil,
      listSessions: Bool? = nil,
      forkSession: Bool? = nil,
      forkAtMessage: Bool? = nil,
      steering: Bool? = nil,
      rewind: Bool? = nil,
      rewindFiles: Bool? = nil,
      mcpHttp: Bool? = nil
    ) {
      self.reports = reports
      self.listSessions = listSessions
      self.forkSession = forkSession
      self.forkAtMessage = forkAtMessage
      self.steering = steering
      self.rewind = rewind
      self.rewindFiles = rewindFiles
      self.mcpHttp = mcpHttp
    }
  }

  public var id: String
  public var name: String
  public var state: String
  public var version: String?
  public var account: AgentAccount?
  public var limits: [PlanLimit]
  /// A default agent the host's owner hid from the agent menu.
  public var hidden: Bool?
  public var package: Package?
  public var cli: Cli?
  // What Settings › Agents shows; nil from hosts older than each.
  public var harnessId: String?
  public var harnessName: String?
  public var isDefault: Bool?
  /// False for a catalog entry that is not an agent yet.
  public var registered: Bool?
  /// Removed from Kettu; Install brings it back.
  public var uninstalled: Bool?
  /// Turned off: never starts, and keeps everything it has.
  public var disabled: Bool?
  /// `unknown`, `signed-in` or `required`.
  public var signIn: String?
  public var canLogout: Bool?
  /// The program picked on the host, if any.
  public var binaryOverride: String?
  /// The command a binary agent's launch runs.
  public var binaryCommand: String?
  public var update: Update?
  public var task: AgentTask?
  public var installMethods: [InstallMethod]?
  /// The vendor's install guide, for a program the host cannot install itself.
  public var installUrl: String?
  public var configDir: ConfigDir?
  public var capabilities: Capabilities?
  /// OpenCode's model providers, each with its own plan windows or balances.
  public var providers: [AgentProvider]?
  // What Settings › Harnesses and an agent's page show; nil from hosts older than each.
  /// Why the providers could not be read.
  public var providersError: String?
  /// Whether Kettu handed the harness an API key; nil for a harness that takes none.
  public var apiKey: ApiKey?
  /// An added agent's dot, one of `AgentStatus.colors`; nil for a harness's default agent.
  public var color: String?
  /// The command that removes the user's own program, when its install route has one.
  public var uninstallCommand: String?
  /// When the last update check finished, in ms.
  public var updateCheckedAt: Double?
  /// The user skipped the current update, until a newer one.
  public var updateSkipped: Bool?
  /// An install hint or an error message.
  public var detail: String?
  /// The latest output lines while it is `installing` or `starting`, outside a task.
  public var progress: [String]?
  /// The providers a harness that signs in to each one itself has models from, with how many
  /// models each lists (Pi); nil until it first listed them, for the others and from hosts up to
  /// 0.1.16.
  public var modelProviders: [ModelProvider]?
  /// A harness's balance at its vendor, read on its own, such as DeepSeek Harness's; from 0.1.2.
  public var balance: AgentProvider.Usage?
  public var balances: [ProviderBalance]?
  /// Codex's rate-limit reset credits on a ChatGPT sign-in; nil when none were read or it holds
  /// none, and from hosts before 0.1.13.
  public var resets: PlanResets?
  /// Why the last read of the reset credits fell short: `sign-in-expired`, `details` or `failed`.
  public var resetsError: String?
  /// Why the last read of the plan limits failed; the limits stay as they were last read.
  public var limitsError: String?
  /// The harness's program as its page names it, and whether Kettu looks for the user's own on
  /// PATH first; nil for a harness that runs none of its own, and from hosts before 0.1.16.
  public var program: Program?
  /// Kettu's own install that a start runs, and its version; nil while the user's own program
  /// runs or nothing is installed, and from hosts before 0.1.6.
  public var release: Release?
  /// The user's own program of a harness Kettu installs too, found but not run, and why; nil
  /// when there is none, and from hosts before 0.1.16.
  public var unusedProgram: UnusedProgram?
  /// How Kettu's own install follows the versions it is given; nil for the other harnesses and
  /// from hosts before 0.1.9.
  public var automatic: Automatic?
  /// The ways the agent offers to sign in.
  public var authMethods: [AuthMethod]?
  /// The account's sign-in was refused and has to be made again.
  public var credentialExpired: Bool?

  public struct AuthMethod: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    /// `agent` signs in by itself, `terminal` by a command, `env` by variables.
    public var type: String?
    public var command: String?
    /// The sign-in page may open on another device than the host.
    public var delegated: Bool?
  }

  public struct Program: Codable, Hashable, Sendable {
    public var command: String
    public var onPath: Bool
  }

  public struct Release: Codable, Hashable, Sendable {
    public var version: String
    /// The ACP Registry lists its updates.
    public var registry: Bool
  }

  public struct UnusedProgram: Codable, Hashable, Sendable {
    /// Why it does not run: outside the versions Kettu takes (`range`), refused by Kettu's
    /// compatibility manifest (`manifest`), or not usable (`unusable`, with `detail`).
    public struct Why: Codable, Hashable, Sendable {
      public var kind: String
      public var range: String?
      public var detail: String?
    }

    public var command: String
    public var path: String
    public var version: String?
    public var why: Why
  }

  public struct Automatic: Codable, Hashable, Sendable {
    /// A move from one version to another; `withdrawn` when it went back to an older one.
    public struct Move: Codable, Hashable, Sendable {
      public var from: String
      public var to: String
      public var at: Double
      public var withdrawn: Bool
      /// `registry`, `manifest`, `broken` or `bundled`.
      public var reason: String?
    }

    /// It updates by itself.
    public var on: Bool
    /// Its last move; the host keeps no earlier ones.
    public var moved: Move?
    /// The update on offer goes back to an older version, and why.
    public var back: Bool
    public var backReason: String?
    /// `registry` or `kettu`: where its versions come from.
    public var follows: String?
    /// An archive without a SHA-256 for this platform, which only installs by hand.
    public var noChecksum: Bool?
  }

  /// Its harness's program is missing from the host, or the Node.js it needs.
  private var isMissing: Bool { ["not-installed", "node-missing", "node-outdated"].contains(state) }

  /// It can run now; one whose adapter is still to install is not, though installing is a click away.
  public var listedInstalled: Bool { !isMissing && package?.installed != false }

  /// Whether New session can start the agent, as the desktop decides it: an agent with its program
  /// can, and so can Claude Code or Codex with the user's own CLI, whose first start installs the
  /// SDK; one still to install on the host cannot.
  public var canStart: Bool { !isMissing && (package?.installed != false || cli != nil) }
}

extension AgentStatus {
  /// An agent the owner added and did not turn off; the desktop's pages and menus show no other.
  public var isListed: Bool { registered != false && disabled != true }
}

extension [AgentStatus] {
  /// The agents pages show, as the desktop's do: the owner's own, without the ones turned off.
  public var listedAgents: [AgentStatus] { filter(\.isListed) }

  /// The agents New session's menu lists, as the desktop's does: the computer's own agents that
  /// can start, the installed first, without the ones its owner hid or turned off. The host lists
  /// its whole catalog, so a harness that is no agent there stays out even with its program found.
  public var menuAgents: [AgentStatus] {
    let listed = filter { $0.isListed && $0.canStart && $0.hidden != true }
    return listed.filter(\.listedInstalled) + listed.filter { !$0.listedInstalled }
  }
}

/// What New session shows for an agent before a session exists.
public struct AgentOptions: Codable, Hashable, Sendable {
  public var agentId: String
  public var config: [ConfigOption]
  /// The level option each model offered when last seen, by the model's value.
  public var levels: [String: ConfigOption]?
  /// 已观测到不提供 `thought_level` 选项的模型值列表，避免回退显示默认模型的思考等级。
  public var noLevels: [String]?
  public var remembered: [String: ConfigValue]
  public var observedAt: Double
  /// The permission mode its new sessions start in, as the host's settings name it.
  public var startMode: String?

  /// 判断指定模型是否已被观测为不提供思考等级选项。
  public func hasNoLevels(for model: String?) -> Bool {
    guard let model else { return false }
    return noLevels?.contains(model) == true
  }

  /// 解析指定模型对应的思考等级选项；若该模型已知无思考等级则返回 `nil`，否则优先返回模型专属缓存或默认配置中的思考等级。
  public func effortOption(for model: String?) -> ConfigOption? {
    if hasNoLevels(for: model) { return nil }
    let own = model.flatMap { levels?[$0] }
    let option = own ?? config.first { $0.category == .thoughtLevel && !$0.isBoolean }
    return option?.choices?.isEmpty == false ? option : nil
  }

  /// 该 Agent 在默认配置和各模型缓存中出现过的所有思考等级选项 ID。
  public var thoughtLevelIds: Set<String> {
    let fromConfig = config.filter { $0.category == .thoughtLevel }.map(\.id)
    let fromLevels = levels?.values.filter { $0.category == .thoughtLevel }.map(\.id) ?? []
    return Set(fromConfig).union(fromLevels)
  }

  /// The options a session with the agent starts with before the agent has answered for it: its
  /// own defaults, then the values remembered from earlier sessions, then the picks. The mode is
  /// the start mode, which only a pick of the mode overrides.
  public func startConfig(picks: [String: ConfigValue]) -> [ConfigOption] {
    let carried = Set(
      config.filter { [.model, .modelConfig, .thoughtLevel].contains($0.category) }.map(\.id)
    ).union(thoughtLevelIds)
    var values = remembered.filter { id, _ in carried.contains(id) }
    if let startMode, let mode = config.first(where: { $0.category == .mode && !$0.isBoolean }) {
      values[mode.id] = .string(startMode)
    }
    return config.showing(
      picks: values.merging(picks) { $1 }, levels: levels ?? [:], noLevels: noLevels ?? [])
  }
}

/// `sessions.list` 在支持 `session-list-delta` 的主机上携带 `since` 参数时返回的增量同步负载。
public struct SessionListDelta: Codable, Hashable, Sendable {
  /// 主机当前的列表修订号。
  public var revision: Int
  /// 为 `true` 表示需要用 `changed` 全量替换本地会话列表；为 `false` 表示仅增量 upsert `changed` 并删除 `removed`。
  public var full: Bool
  /// 新增或变更的会话摘要列表（`full == true` 时为完整公开列表）。
  public var changed: [SessionSummary]
  /// 已删除的会话 ID 列表。
  public var removed: [String]

  public init(revision: Int, full: Bool, changed: [SessionSummary], removed: [String]) {
    self.revision = revision
    self.full = full
    self.changed = changed
    self.removed = removed
  }
}

/// `sessions.list` 请求的统一解析结果，同时兼容新主机 `SessionListDelta` 与旧主机裸 `[SessionSummary]` 数组。
public struct SessionListSync: Hashable, Sendable {
  /// 增量或全量结构；当旧主机仅返回裸数组时为 `nil`。
  public var delta: SessionListDelta?
  /// 旧主机裸数组（或新主机的 `changed` 列表）。
  public var sessions: [SessionSummary]
  /// 主机摘要中是否包含运行态字段（如 `turnStartedAt`）。
  public var runState: Bool
  /// The ids of the sessions whose summaries could not be read.
  public var unread: [String]
  /// Why the first of them did not fit; nil when all were read.
  public var failure: ReplyFailure?

  public init(
    delta: SessionListDelta?, sessions: [SessionSummary], runState: Bool, unread: [String] = [],
    failure: ReplyFailure? = nil
  ) {
    self.delta = delta
    self.sessions = sessions
    self.runState = runState
    self.unread = unread
    self.failure = failure
  }
}

/// An event the host sends unasked. Events this version does not know are kept by type only.
public enum HostEvent: Sendable {
  case sessionPatches(PatchBatch)
  /// 会话摘要变更事件；支持 `session-list-delta` 的主机可选携带列表修订号 `rev`。
  case sessionSummary(SessionSummary, rev: Int? = nil)
  /// 会话删除事件；支持 `session-list-delta` 的主机可选携带列表修订号 `rev`。
  case sessionRemoved(sessionId: String, rev: Int? = nil)
  case agentStatus(AgentStatus)
  case agentOptions(AgentOptions)
  /// 宿主机当前活跃的托管 SSH 会话租约列表变更（`ssh.leases`）。
  case sshLeases([SshAccessLease])
  /// The projects in the host's order, with the No project group on hosts that send it.
  case projectsChanged([Project], noProject: NoProject? = nil)
  /// A task changed; the event carries its whole view, of which the list keeps the summary.
  case taskChanged(TaskSummary)
  case taskRemoved(taskId: String)
  /// A Bot definition, role, channels, or aggregate status changed.
  case botChanged(BotView)
  case botRemoved(botId: String)
  /// A dispatched Bot work request or offline pending item changed.
  case botRequest(BotRequest)
  /// Bot 外部会话提出的待确认记忆提议列表变更。
  case botMemoryProposals(botId: String, proposals: [BotMemoryProposal])
  /// Installed plugin Bot channel states or shared configuration changed.
  case botChannelsChanged([BotChannelView])
  /// Bot groups and per-Bot pin state changed (`bot.groupsChanged`).
  case botGroupsChanged(BotGroupsState)
  /// 本机目标电脑元数据（如显示名称）变更。
  case botTargetsChanged
  /// How a sign-in at an external Bot's service goes (`bot.externalConnect`).
  case externalConnect(ExternalConnectState)
  /// A target computer reconnected with pending Bot dispatches.
  case botHostOnline(hostId: String, hostName: String, pendingCount: Int, botIds: [String])
  /// Non-blocking Agent Inbox state changed (`agentInbox.changed`).
  case agentInboxChanged(AgentInboxChangedEvent)
  /// Model provider definitions changed (`providers.changed`).
  case providersChanged
  /// One agent's model provider bindings or default selection changed (`agentProviders.changed`).
  case agentProvidersChanged(agentId: String)
  /// An event the app's other parts read themselves, such as `artifacts.changed`.
  case other(type: String, json: JSONValue)

  public init(json: JSONValue) throws {
    let type = json["type"]?.stringValue ?? ""
    switch type {
    case "session.patches": self = .sessionPatches(try (json["batch"] ?? .null).decode())
    case "session.summary":
      self = .sessionSummary(try (json["summary"] ?? .null).decode(), rev: json["rev"]?.intValue)
    case "session.removed":
      self = .sessionRemoved(sessionId: json["sessionId"]?.stringValue ?? "", rev: json["rev"]?.intValue)
    case "agent.status": self = .agentStatus(try (json["status"] ?? .null).decode())
    case "agent.options": self = .agentOptions(try (json["options"] ?? .null).decode())
    case "ssh.leases":
      let leases: [SshAccessLease] = (try? (json["leases"] ?? .array([])).decode()) ?? []
      self = .sshLeases(leases)
    case "projects.changed":
      let noProject = json["noProject"].flatMap { $0 == .null ? nil : try? $0.decode(as: NoProject.self) }
      self = .projectsChanged(try (json["projects"] ?? .null).decode(), noProject: noProject)
    case "task.changed": self = .taskChanged(try (json["task"] ?? .null).decode())
    case "task.removed": self = .taskRemoved(taskId: json["taskId"]?.stringValue ?? "")
    case "bot.changed": self = .botChanged(try (json["bot"] ?? .null).decode())
    case "bot.removed": self = .botRemoved(botId: json["botId"]?.stringValue ?? "")
    case "bot.request": self = .botRequest(try (json["request"] ?? .null).decode())
    case "bot.memoryProposals":
      let botId = json["botId"]?.stringValue ?? ""
      let proposals: [BotMemoryProposal] = (try? (json["proposals"] ?? .array([])).decode()) ?? []
      self = .botMemoryProposals(botId: botId, proposals: proposals)
    case "bot.channelsChanged": self = .botChannelsChanged(try (json["channels"] ?? .array([])).decode())
    case "bot.groupsChanged":
      let raw = json["state"] ?? json
      let state = (try? raw.decode(as: BotGroupsState.self)) ?? BotGroupsState()
      self = .botGroupsChanged(state)
    case "bot.targetsChanged": self = .botTargetsChanged
    case "bot.externalConnect": self = .externalConnect(try (json["state"] ?? .null).decode())
    case "bot.hostOnline":
      let botIds: [String] = (try? (json["botIds"] ?? .array([])).decode()) ?? []
      self = .botHostOnline(
        hostId: json["hostId"]?.stringValue ?? "",
        hostName: json["hostName"]?.stringValue ?? "",
        pendingCount: json["pendingCount"]?.intValue ?? 0,
        botIds: botIds)
    case "agentInbox.changed":
      let item = json["item"].flatMap { $0 == .null ? nil : try? $0.decode(as: AgentInboxItem.self) }
      let removedId = json["removedId"]?.stringValue
      let allRead = json["allRead"]?.boolValue
      let muted = json["muted"].flatMap { $0 == .null ? nil : try? $0.decode(as: [AgentInboxSender].self) }
      self = .agentInboxChanged(
        AgentInboxChangedEvent(item: item, removedId: removedId, allRead: allRead, muted: muted))
    case "providers.changed":
      self = .providersChanged
    case "agentProviders.changed":
      self = .agentProvidersChanged(agentId: json["agentId"]?.stringValue ?? "")
    default: self = .other(type: type, json: json)
    }
  }
}

/// What a screen following its host hears besides the lists.
public enum HostUpdate: Sendable {
  /// An event the lists do not read, such as `git.changed`.
  case event(JSONValue)
  /// The connection was made, again after a drop or a host restart; the host has forgotten what
  /// this device watched before.
  case connected
  /// The connection was made again and the host kept this device's session, watches included.
  case resumed
  /// The app came back to the foreground.
  case foreground
}
