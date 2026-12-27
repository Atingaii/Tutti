import Foundation

/// 套餐限额小组件展示用的快照数据：记录每个订阅账号的全部窗口与最紧窗口，
/// 由主 App 写入 App Group 共享容器，小组件自身不直连主机。
public struct UsageSnapshot: Codable, Hashable, Sendable {
  public struct Account: Codable, Hashable, Sendable {
    /// 读取到该账号的主机标识，点击小组件时用于打开对应主机的用量页。
    public var hostId: String
    public var agentId: String
    public var agentName: String
    /// 底层智能体框架标识（如 "codex"、"claude-code"），用于自定义账号 ID 时稳定解析供应商图标；旧快照中可能为空。
    public var harnessId: String?
    /// 账号邮箱或自定义标签，用于区分同一智能体的多个账号。
    public var account: String?
    /// 跨电脑唯一账号键，旧版本快照中可能为空。
    public var accountKey: String?
    /// The key by email, which older apps and widgets went by; nil in older snapshots.
    public var emailKey: String?
    /// What tells it from another workspace of its email, such as "Business 2"; nil when it is the only one.
    public var workspace: String?
    /// 完整套餐名称（如 "Claude Max"）；无订阅或旧快照中为空。
    public var plan: String?
    /// 精简套餐档位胶囊（如 "Max"、"Plus"、"Pro"），旧快照中为空。
    public var tier: String?
    /// 当前最紧的限额窗口，保留以兼容旧版本数据与单环展示。
    public var limit: PlanLimit
    /// 该账号上报的所有有效限额窗口，供同心多窗口环展示；旧快照中为空。
    public var limits: [PlanLimit]?
    /// 账号当前剩余的可手动重置次数（如 Codex 重置额），无则为空。
    public var resetsCount: Int?
    /// The account is signed out, so its numbers are the last ones read; nil in older snapshots.
    public var signedOut: Bool?

    /// 返回用于同心环绘制的窗口列表，旧快照自动回退为单窗口数组。
    public var allLimits: [PlanLimit] {
      if let limits, !limits.isEmpty { return limits }
      return [limit]
    }

    /// 用于绘制供应商图标的标识：优先使用明确的 `harnessId`，缺失时回退为 `agentId`。
    public var markAgentId: String {
      if let harnessId, !harnessId.isEmpty { return harnessId }
      return agentId
    }

    init(
      hostId: String, agentId: String, agentName: String, harnessId: String? = nil, account: String?,
      accountKey: String? = nil, plan: String? = nil, tier: String? = nil, limit: PlanLimit,
      limits: [PlanLimit]? = nil, resetsCount: Int? = nil
    ) {
      self.hostId = hostId
      self.agentId = agentId
      self.agentName = agentName
      self.harnessId = harnessId
      self.account = account
      self.accountKey = accountKey
      self.plan = plan
      self.tier = tier
      self.limit = limit
      self.limits = limits
      self.resetsCount = resetsCount
    }

    init?(hostId: String, agent: AgentStatus, now: Double = Date.now.timeIntervalSince1970 * 1000) {
      guard let limit = agent.tightestLimit(now: now) else { return nil }
      let account = agent.account.map { $0.email ?? $0.label }
      let all = agent.limits.filter { $0.usedPercent != nil }
      let resets = agent.resets.flatMap { $0.count > 0 ? $0.count : nil }
      let identity = agent.accountIdentity
      self.init(
        hostId: hostId, agentId: agent.id, agentName: agent.name, harnessId: agent.harnessId, account: account,
        accountKey: identity.key, plan: agent.account?.planName, tier: agent.account?.planTier, limit: limit,
        limits: all.isEmpty ? nil : all, resetsCount: resets)
      emailKey = identity.byEmail
    }

    /// Its keys as they were read, without another computer's.
    var identity: AccountIdentity {
      AccountIdentity(
        byId: accountKey == emailKey || emailKey == nil ? nil : accountKey, byEmail: emailKey ?? accountKey)
    }

    /// The badge beside its name: its workspace among several of its email, else its plan.
    public var badge: String? { workspace ?? tier }

    /// 同一账号在多台电脑上视为同一项；缺乏账号键时按主机加智能体区分。
    public var key: String { accountKey ?? "\(agentId)\n\(account ?? "host:" + hostId)" }
  }

  /// 按最紧程度降序排列的账号列表。
  public var accounts: [Account]
  /// 按主机 ID 映射的主机名称，旧快照中可能为空。
  public var hostNames: [String: String]?
  /// 按主机 ID 映射的操作系统名称（如 "macOS"），用于绘制系统图标。
  public var hostSystems: [String: String]?
  /// 今日累计 Token 用量（可选），有值时用于 Large 看板标题。
  public var todayTokens: Int?
  /// What the last weeks used, for the Usage widget; nil until a computer has answered.
  public var spend: Spend?

  /// Tokens and their estimated cost over all computers.
  public struct Spend: Codable, Hashable, Sendable {
    /// One day's tokens by agent, in the order of `agents`.
    public var days: [[Int]]
    /// The agents that used the most, at most five; the last stands for the rest when there are more.
    public var agents: [String]
    public var today: Int
    public var todayCost: Double?
    public var month: Int
    public var monthCost: Double?
    /// The day the last entry of `days` stands for, in milliseconds.
    public var day: Double

    public static let shownDays = 14

    public init(
      days: [[Int]], agents: [String], today: Int, todayCost: Double?, month: Int, monthCost: Double?, day: Double
    ) {
      self.days = days
      self.agents = agents
      self.today = today
      self.todayCost = todayCost
      self.month = month
      self.monthCost = monthCost
      self.day = day
    }
  }

  public init(accounts: [Account] = [], todayTokens: Int? = nil) {
    self.accounts = accounts
    self.todayTokens = todayTokens
  }

  /// Puts the picked account first; when `now` is provided, re-sorts accounts using live
  /// non-stale usage so windows whose reset time has passed no longer pin an account to the top.
  public func leading(_ chosen: String?, now: Date? = nil) -> [Account] {
    var ordered =
      if let now {
        accounts.sorted { Self.tighter($0, $1, now: now.timeIntervalSince1970 * 1000) }
      } else {
        accounts
      }
    guard let key = chosen.flatMap(account)?.key, let index = ordered.firstIndex(where: { $0.key == key }) else {
      return ordered
    }
    ordered.insert(ordered.remove(at: index), at: 0)
    return ordered
  }

  /// The account picked by its key, also one saved while only its email told it.
  public func account(_ chosen: String) -> Account? {
    accounts.first { $0.key == chosen }
      ?? accounts.filter { $0.emailKey == chosen }.min { $0.key < $1.key }
  }

  /// Collects plan limits across enabled agents on all hosts, keeping the newest reading for
  /// duplicate accounts across machines.
  public init(
    hosts: [(id: String, agents: [AgentStatus]?)],
    previous: UsageSnapshot?,
    now: Double = Date.now.timeIntervalSince1970 * 1000
  ) {
    var latest: [String: Account] = [:]
    var read: [Account] = []
    for host in hosts {
      let kept = previous?.accounts.filter { $0.hostId == host.id } ?? []
      let accounts =
        host.agents.map { agents in
          agents.listedAgents.compactMap { agent -> Account? in
            let signedOut = agent.signIn == "required" || agent.signIn == "expired"
            // A signed-out account reports no limits, so its last ones stay up beside "Sign in again".
            var account =
              Account(hostId: host.id, agent: agent, now: now)
              ?? (signedOut ? kept.first { $0.agentId == agent.id } : nil)
            account?.signedOut = signedOut ? true : nil
            return account
          }
        } ?? kept
      read += accounts
    }
    let keys = AccountKeys(
      hosts.lazy.flatMap { $0.agents ?? [] }.map(\.accountIdentity) + read.map(\.identity))
    for var account in read {
      account.accountKey = keys.key(of: account.identity)
      let keptAt = latest[account.key].map { $0.allLimits.map(\.observedAt).max() ?? $0.limit.observedAt }
      let nextAt = account.allLimits.map(\.observedAt).max() ?? account.limit.observedAt
      if let keptAt, keptAt >= nextAt { continue }
      latest[account.key] = account
    }
    let marks = WorkspaceEntry.marks(
      latest.values.map {
        WorkspaceEntry(key: $0.key, identity: $0.identity, name: $0.account ?? $0.agentName, plan: $0.tier)
      })
    for key in latest.keys { latest[key]?.workspace = marks[key] }
    accounts = latest.values.sorted { Self.tighter($0, $1, now: now) }
    todayTokens = previous?.todayTokens
    spend = previous?.spend
  }

  private static func tighter(_ a: Account, _ b: Account, now: Double) -> Bool {
    let ta = a.allLimits.tightest(now: now)
    let tb = b.allLimits.tightest(now: now)
    let reachedA = ta?.reached ?? false
    let reachedB = tb?.reached ?? false
    if reachedA != reachedB { return reachedA }
    let usedA = ta?.percent ?? 0
    let usedB = tb?.percent ?? 0
    if usedA != usedB { return usedA > usedB }
    if a.agentName != b.agentName { return a.agentName < b.agentName }
    return a.key < b.key
  }

  /// 供小组件画廊与占位视图使用的多窗口高保真样例数据。
  public static func sample(now: Date) -> UsageSnapshot {
    let ms = now.timeIntervalSince1970 * 1000
    let hour = 3_600_000.0
    let codex5h = PlanLimit(
      window: "five_hour", label: "5-hour", usedPercent: 100, resetsAt: ms + 2 * hour, state: .reached,
      observedAt: ms)
    let codex7d = PlanLimit(
      window: "seven_day", label: "weekly", usedPercent: 96, resetsAt: ms + 60 * hour, state: .warning,
      observedAt: ms)
    let claude7d = PlanLimit(
      window: "seven_day", label: "weekly", usedPercent: 84, resetsAt: ms + 74 * hour, state: .warning,
      observedAt: ms)
    let claude5h = PlanLimit(
      window: "five_hour", label: "5-hour", usedPercent: 39, resetsAt: ms + 1.6 * hour, state: .ok,
      observedAt: ms)
    let work7d = PlanLimit(
      window: "seven_day", label: "weekly", usedPercent: 90, resetsAt: ms + 52 * hour, state: .warning,
      observedAt: ms)
    let work5h = PlanLimit(
      window: "five_hour", label: "5-hour", usedPercent: 5, resetsAt: ms + 4 * hour, state: .ok,
      observedAt: ms)
    let agyGemini7d = PlanLimit(
      window: "seven_day_gemini_models", label: "Weekly · Gemini Models", usedPercent: 18, resetsAt: ms + 120 * hour,
      state: .ok, observedAt: ms)
    let agyGemini5h = PlanLimit(
      window: "five_hour_gemini_models", label: "5-hour · Gemini Models", usedPercent: 42, resetsAt: ms + 2.5 * hour,
      state: .ok, observedAt: ms)
    let agyClaudeGpt7d = PlanLimit(
      window: "seven_day_claude_and_gpt_models", label: "Weekly · Claude and GPT models", usedPercent: 12,
      resetsAt: ms + 120 * hour, state: .ok, observedAt: ms)
    let agyClaudeGpt5h = PlanLimit(
      window: "five_hour_claude_and_gpt_models", label: "5-hour · Claude and GPT models", usedPercent: 25,
      resetsAt: ms + 2.5 * hour, state: .ok, observedAt: ms)

    var snapshot = UsageSnapshot(
      accounts: [
        Account(
          hostId: "", agentId: "codex", agentName: "Codex", harnessId: "codex", account: nil, plan: "ChatGPT Plus",
          tier: "Plus", limit: codex5h, limits: [codex7d, codex5h], resetsCount: 1),
        Account(
          hostId: "", agentId: "claude-code", agentName: "Personal", harnessId: "claude-code", account: "Personal",
          plan: "Claude Max", tier: "Max", limit: claude7d, limits: [claude7d, claude5h]),
        Account(
          hostId: "", agentId: "claude-code~work", agentName: "Company", harnessId: "claude-code", account: "Company",
          plan: "Claude Ultra", tier: "Ultra", limit: work7d, limits: [work7d, work5h]),
        Account(
          hostId: "", agentId: "antigravity", agentName: "Antigravity", harnessId: "antigravity", account: nil,
          plan: "Google AI Pro", tier: "Pro", limit: agyGemini5h,
          limits: [agyGemini7d, agyGemini5h, agyClaudeGpt7d, agyClaudeGpt5h]),
      ],
      todayTokens: 398_200_000)
    let shares = [[38, 14, 6], [52, 20, 4], [30, 22, 9], [61, 18, 7], [70, 30, 12], [24, 8, 2], [12, 6, 0]]
    let days: [[Int]] = (0..<Spend.shownDays).map { day in
      let scale = 900_000 + day * 40_000
      return shares[day * 3 % shares.count].map { $0 * scale }
    }
    snapshot.spend = Spend(
      days: days,
      agents: ["Claude", "Codex", "Gemini"], today: 105_000_000, todayCost: 43, month: 4_900_000_000, monthCost: 1996,
      day: ms)
    snapshot.hostNames = ["": "MacBook Pro"]
    snapshot.hostSystems = ["": "macOS"]
    return snapshot
  }
}

extension AgentStatus {
  /// Returns the tightest non-stale limit window with a reported percentage.
  public func tightestLimit(now: Double) -> PlanLimit? {
    limits.filter { $0.usedPercent != nil }.max { a, b in
      let reachedA = a.isReached(now: now)
      let reachedB = b.isReached(now: now)
      if reachedA != reachedB { return !reachedA }
      let usedA = a.isStale(now: now) ? 0 : (a.usedPercent ?? 0)
      let usedB = b.isStale(now: now) ? 0 : (b.usedPercent ?? 0)
      if usedA != usedB { return usedA < usedB }
      return (a.usedPercent ?? 0) < (b.usedPercent ?? 0)
    }
  }

  /// Returns the tightest non-stale limit window as of now.
  public var tightestLimit: PlanLimit? {
    tightestLimit(now: Date.now.timeIntervalSince1970 * 1000)
  }
}
