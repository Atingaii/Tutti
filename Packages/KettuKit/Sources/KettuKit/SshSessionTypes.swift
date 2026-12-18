import Foundation

// MARK: - 普通会话托管 SSH（Managed SSH）协议模型
// 与桌面端 `src/shared/ssh-vault.ts` 及 `src/shared/thread.ts` 保持 100% 协议一致，
// 所有条目与结果均实现双向 Codable 往返无损，确保 `ThreadState` 的 `entry.update` 合并后无字段丢失。

/// 托管 SSH 服务器环境等级。
public enum SshServerTier: String, Codable, Hashable, Sendable {
  /// 普通环境服务器。
  case standard
  /// 生产环境服务器（执行命令始终需要显式审批，即使处于 Full Access 模式）。
  case production

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SshServerTier(rawValue: raw) ?? .standard
  }
}

/// 托管 SSH 会话访问权限级别。
public enum SshAccessLevel: String, Codable, Hashable, Sendable {
  /// 仅只读访问（如读取远端文件）。
  case read
  /// 只读 + 命令执行权限。
  case exec

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = SshAccessLevel(rawValue: raw) ?? .read
  }
}

/// 托管 SSH 租约授权时长（分钟）；`0` 表示本次会话有效，允许值为 `15`、`30`、`0`。
public typealias SshLeaseDurationMinutes = Int

/// 托管 SSH 租约可选时长常量及规范化工具。
public enum SshLeaseDuration {
  /// 协议支持的全部授权时长选项：15 分钟、30 分钟、本次会话（0）。
  public static let options: [SshLeaseDurationMinutes] = [15, 30, 0]
  /// 默认授权时长（30 分钟）。
  public static let defaultMinutes: SshLeaseDurationMinutes = 30

  /// 将任意整数规范化为协议合法时长（非法值回落到 30 分钟）。
  public static func normalized(_ value: Int?) -> SshLeaseDurationMinutes {
    guard let value, options.contains(value) else { return defaultMinutes }
    return value
  }
}

/// 回答 SSH 访问申请（`sessions.answerSshAccess`）的审批决策。
public enum SshAccessDecision: String, Codable, Hashable, Sendable {
  /// 按申请权限允许访问。
  case allow
  /// 降级为仅允许只读访问。
  case allowReadOnly = "allow_readonly"
  /// 拒绝访问。
  case deny
}

/// 回答 SSH 命令执行审批（`sessions.answerSshExec`）的决策。
public enum SshExecDecision: String, Codable, Hashable, Sendable {
  /// 允许执行（单台直跑或按试跑开关执行）。
  case run
  /// 拒绝/取消执行。
  case deny
}

/// 回答 SSH 试跑后全量推开审批（`sessions.answerSshRollout`）的决策。
public enum SshRolloutDecision: String, Codable, Hashable, Sendable {
  /// 继续在其余服务器上执行。
  case `continue` = "continue"
  /// 中止全量执行并跳过其余服务器。
  case stop
}

/// SSH 审批卡片中展示的目标服务器快照。
public struct SshEntryTarget: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var alias: String
  public var endpoint: String
  public var tier: SshServerTier
  public var jumpAlias: String?

  public init(
    id: String, alias: String, endpoint: String, tier: SshServerTier = .standard, jumpAlias: String? = nil
  ) {
    self.id = id
    self.alias = alias
    self.endpoint = endpoint
    self.tier = tier
    self.jumpAlias = jumpAlias
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
    endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
    tier = try c.decodeIfPresent(SshServerTier.self, forKey: .tier) ?? .standard
    jumpAlias = try c.decodeIfPresent(String.self, forKey: .jumpAlias)
  }
}

/// 命中高危命令检测规则的条目。
public struct SshHighRiskMatch: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var label: String

  public init(id: String, label: String) {
    self.id = id
    self.label = label
  }
}

/// 宿主机当前活跃的会话级 SSH 访问租约（来自 `ssh.listLeases` 与 `ssh.leases` 事件）。
public struct SshAccessLease: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var sessionId: String
  public var agentName: String
  public var serverIds: [String]
  public var serverAliases: [String]
  public var groupLabel: String?
  public var tier: SshServerTier
  public var level: SshAccessLevel
  public var createdAt: Double
  /// 过期时间戳（Unix 毫秒）；为 `nil` 表示持续至会话结束或手动撤销。
  public var expiresAt: Double?
  public var approvedByDevice: String

  public init(
    id: String, sessionId: String, agentName: String, serverIds: [String], serverAliases: [String],
    groupLabel: String? = nil, tier: SshServerTier = .standard, level: SshAccessLevel = .read,
    createdAt: Double, expiresAt: Double? = nil, approvedByDevice: String = ""
  ) {
    self.id = id
    self.sessionId = sessionId
    self.agentName = agentName
    self.serverIds = serverIds
    self.serverAliases = serverAliases
    self.groupLabel = groupLabel
    self.tier = tier
    self.level = level
    self.createdAt = createdAt
    self.expiresAt = expiresAt
    self.approvedByDevice = approvedByDevice
  }

  private enum CodingKeys: String, CodingKey {
    case id, sessionId, agentName, serverIds, serverAliases, groupLabel, tier, level
    case createdAt, expiresAt, approvedByDevice
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    sessionId = try c.decode(String.self, forKey: .sessionId)
    agentName = try c.decodeIfPresent(String.self, forKey: .agentName) ?? ""
    serverIds = try c.decodeIfPresent([String].self, forKey: .serverIds) ?? []
    serverAliases = try c.decodeIfPresent([String].self, forKey: .serverAliases) ?? []
    groupLabel = try c.decodeIfPresent(String.self, forKey: .groupLabel)
    tier = try c.decodeIfPresent(SshServerTier.self, forKey: .tier) ?? .standard
    level = try c.decodeIfPresent(SshAccessLevel.self, forKey: .level) ?? .read
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt)
    approvedByDevice = try c.decodeIfPresent(String.self, forKey: .approvedByDevice) ?? ""
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encode(sessionId, forKey: .sessionId)
    try c.encode(agentName, forKey: .agentName)
    try c.encode(serverIds, forKey: .serverIds)
    try c.encode(serverAliases, forKey: .serverAliases)
    try c.encodeIfPresent(groupLabel, forKey: .groupLabel)
    try c.encode(tier, forKey: .tier)
    try c.encode(level, forKey: .level)
    try c.encode(createdAt, forKey: .createdAt)
    if let expiresAt {
      try c.encode(expiresAt, forKey: .expiresAt)
    } else {
      try c.encodeNil(forKey: .expiresAt)
    }
    try c.encode(approvedByDevice, forKey: .approvedByDevice)
  }
}

// MARK: - 卡片 1：SSH 访问申请（ssh_access）

/// SSH 访问申请的结算结果，通过 `"kind"` 判别。
public enum SshAccessOutcome: Codable, Hashable, Sendable {
  case granted(
    leaseId: String, level: SshAccessLevel, durationMinutes: Int, revoked: Bool? = nil, closedConnections: Int? = nil)
  case denied
  case expired
  case ended

  private enum CodingKeys: String, CodingKey {
    case kind, leaseId, level, durationMinutes, revoked, closedConnections
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    switch try c.decode(String.self, forKey: .kind) {
    case "granted":
      let leaseId = try c.decode(String.self, forKey: .leaseId)
      let level = try c.decode(SshAccessLevel.self, forKey: .level)
      let duration = SshLeaseDuration.normalized(try c.decodeIfPresent(Int.self, forKey: .durationMinutes))
      let revoked = try c.decodeIfPresent(Bool.self, forKey: .revoked)
      let closedConnections = try c.decodeIfPresent(Int.self, forKey: .closedConnections)
      self = .granted(
        leaseId: leaseId, level: level, durationMinutes: duration,
        revoked: revoked, closedConnections: closedConnections)
    case "denied": self = .denied
    case "expired": self = .expired
    case "ended": self = .ended
    case let other:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: c, debugDescription: "Unknown ssh_access outcome kind: \(other)")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .granted(let leaseId, let level, let durationMinutes, let revoked, let closedConnections):
      try c.encode("granted", forKey: .kind)
      try c.encode(leaseId, forKey: .leaseId)
      try c.encode(level, forKey: .level)
      try c.encode(durationMinutes, forKey: .durationMinutes)
      try c.encodeIfPresent(revoked, forKey: .revoked)
      try c.encodeIfPresent(closedConnections, forKey: .closedConnections)
    case .denied:
      try c.encode("denied", forKey: .kind)
    case .expired:
      try c.encode("expired", forKey: .kind)
    case .ended:
      try c.encode("ended", forKey: .kind)
    }
  }
}

/// 普通会话内的托管 SSH 访问租约申请卡片（`kind: "ssh_access"`）。
public struct SshAccessEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var targets: [SshEntryTarget]
  public var groupLabel: String?
  public var requestedLevel: SshAccessLevel
  public var reason: String
  public var defaultDurationMinutes: Int
  public var expiresAt: Double
  public var outcome: SshAccessOutcome?
  public var device: FromDevice?
  public var after: String?

  /// 目标服务器中是否包含任意生产环境节点。
  public var hasProduction: Bool {
    targets.contains { $0.tier == .production }
  }

  /// 已授予且尚未被标记撤销的租约 ID；其他状态返回 `nil`。
  public var activeLeaseId: String? {
    if case .granted(let leaseId, _, _, let revoked, _) = outcome, revoked != true {
      return leaseId
    }
    return nil
  }

  public init(
    id: String, targets: [SshEntryTarget], groupLabel: String? = nil, requestedLevel: SshAccessLevel,
    reason: String = "", defaultDurationMinutes: Int = SshLeaseDuration.defaultMinutes,
    expiresAt: Double = 0, outcome: SshAccessOutcome? = nil, device: FromDevice? = nil, after: String? = nil
  ) {
    self.id = id
    self.targets = targets
    self.groupLabel = groupLabel
    self.requestedLevel = requestedLevel
    self.reason = reason
    self.defaultDurationMinutes = SshLeaseDuration.normalized(defaultDurationMinutes)
    self.expiresAt = expiresAt
    self.outcome = outcome
    self.device = device
    self.after = after
  }

  private enum CodingKeys: String, CodingKey {
    case kind, id, targets, groupLabel, requestedLevel, reason, defaultDurationMinutes
    case expiresAt, outcome, device, after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    targets = try c.decodeIfPresent([SshEntryTarget].self, forKey: .targets) ?? []
    groupLabel = try c.decodeIfPresent(String.self, forKey: .groupLabel)
    requestedLevel = try c.decode(SshAccessLevel.self, forKey: .requestedLevel)
    reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
    defaultDurationMinutes = SshLeaseDuration.normalized(
      try c.decodeIfPresent(Int.self, forKey: .defaultDurationMinutes))
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
    outcome = try c.decodeIfPresent(SshAccessOutcome.self, forKey: .outcome)
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("ssh_access", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(targets, forKey: .targets)
    try c.encodeIfPresent(groupLabel, forKey: .groupLabel)
    try c.encode(requestedLevel, forKey: .requestedLevel)
    try c.encode(reason, forKey: .reason)
    try c.encode(defaultDurationMinutes, forKey: .defaultDurationMinutes)
    try c.encode(expiresAt, forKey: .expiresAt)
    if let outcome {
      try c.encode(outcome, forKey: .outcome)
    } else {
      try c.encodeNil(forKey: .outcome)
    }
    try c.encodeIfPresent(device, forKey: .device)
    if let after {
      try c.encode(after, forKey: .after)
    } else {
      try c.encodeNil(forKey: .after)
    }
  }
}

// MARK: - 卡片 2 & 3：SSH 命令审批与试跑确认（ssh_exec）

/// SSH 命令执行条目的状态机阶段。
public enum SshExecPhase: String, Codable, Hashable, Sendable {
  /// 等待用户确认是否执行命令。
  case pendingExec = "pending_exec"
  /// 正在单台试跑节点执行命令。
  case canaryRunning = "canary_running"
  /// 试跑完成，等待用户检查输出并决定是否推开至其余节点。
  case pendingRollout = "pending_rollout"
  /// 正在多台服务器上批量滚动执行。
  case rolling = "rolling"
  /// 已结算（完成、熔断、中止、拒绝、超时或中断）。
  case settled = "settled"
}

/// 单台服务器的命令执行结果状态。
public enum SshExecNodeStatus: String, Codable, Hashable, Sendable {
  case ok
  case failed
  case timeout
  case skipped
  case cancelled
}

/// 单台服务器的 SSH 命令执行结果快照。
public struct SshExecNodeOutcome: Codable, Hashable, Sendable, Identifiable {
  public var serverId: String
  public var alias: String
  public var status: SshExecNodeStatus
  public var exitCode: Int?
  public var durationMs: Double
  public var stdout: String?
  public var stderr: String?
  public var truncated: Bool?
  public var error: String?

  public var id: String { serverId }

  /// 该节点是否执行失败（非 `ok` 或退出码非 0）。
  public var isFailed: Bool {
    status != .ok || (exitCode != nil && exitCode != 0)
  }

  public init(
    serverId: String, alias: String, status: SshExecNodeStatus, exitCode: Int? = nil,
    durationMs: Double = 0, stdout: String? = nil, stderr: String? = nil,
    truncated: Bool? = nil, error: String? = nil
  ) {
    self.serverId = serverId
    self.alias = alias
    self.status = status
    self.exitCode = exitCode
    self.durationMs = durationMs
    self.stdout = stdout
    self.stderr = stderr
    self.truncated = truncated
    self.error = error
  }

  private enum CodingKeys: String, CodingKey {
    case serverId, alias, status, exitCode, durationMs, stdout, stderr, truncated, error
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    serverId = try c.decode(String.self, forKey: .serverId)
    alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
    status = try c.decode(SshExecNodeStatus.self, forKey: .status)
    exitCode = try c.decodeIfPresent(Int.self, forKey: .exitCode)
    durationMs = try c.decodeIfPresent(Double.self, forKey: .durationMs) ?? 0
    stdout = try c.decodeIfPresent(String.self, forKey: .stdout)
    stderr = try c.decodeIfPresent(String.self, forKey: .stderr)
    truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated)
    error = try c.decodeIfPresent(String.self, forKey: .error)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(serverId, forKey: .serverId)
    try c.encode(alias, forKey: .alias)
    try c.encode(status, forKey: .status)
    if let exitCode {
      try c.encode(exitCode, forKey: .exitCode)
    } else {
      try c.encodeNil(forKey: .exitCode)
    }
    try c.encode(durationMs, forKey: .durationMs)
    try c.encodeIfPresent(stdout, forKey: .stdout)
    try c.encodeIfPresent(stderr, forKey: .stderr)
    try c.encodeIfPresent(truncated, forKey: .truncated)
    try c.encodeIfPresent(error, forKey: .error)
  }
}

/// 批量滚动执行时的进度快照。
public struct SshExecProgress: Codable, Hashable, Sendable {
  public var completed: Int
  public var total: Int
  public var currentAlias: String?

  public init(completed: Int, total: Int, currentAlias: String? = nil) {
    self.completed = completed
    self.total = total
    self.currentAlias = currentAlias
  }
}

/// 已进入执行阶段的终态种类。
public enum SshExecFinishedKind: String, Codable, Hashable, Sendable {
  /// 全部节点执行完成（可能含部分失败）。
  case done
  /// 连续/批量失败触发自动熔断并跳过剩余节点。
  case stoppedOnError = "stopped_on_error"
  /// 试跑后用户中止了全量推开。
  case canaryStopped = "canary_stopped"
  /// 执行过程中被取消中断。
  case cancelled
}

/// SSH 命令执行的结算结果，通过 `"kind"` 判别。
public enum SshExecOutcome: Codable, Hashable, Sendable {
  case finished(kind: SshExecFinishedKind, nodes: [SshExecNodeOutcome], stoppedAtAlias: String?, durationMs: Double)
  case denied
  case expired
  case ended

  private enum CodingKeys: String, CodingKey {
    case kind, nodes, stoppedAtAlias, durationMs
  }

  /// 结算结果中的逐节点执行清单（未进入执行阶段时为空数组）。
  public var nodes: [SshExecNodeOutcome] {
    if case .finished(_, let nodes, _, _) = self { return nodes }
    return []
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let rawKind = try c.decode(String.self, forKey: .kind)
    if let finishedKind = SshExecFinishedKind(rawValue: rawKind) {
      let nodes = try c.decodeIfPresent([SshExecNodeOutcome].self, forKey: .nodes) ?? []
      let stoppedAtAlias = try c.decodeIfPresent(String.self, forKey: .stoppedAtAlias)
      let durationMs = try c.decodeIfPresent(Double.self, forKey: .durationMs) ?? 0
      self = .finished(kind: finishedKind, nodes: nodes, stoppedAtAlias: stoppedAtAlias, durationMs: durationMs)
      return
    }
    switch rawKind {
    case "denied": self = .denied
    case "expired": self = .expired
    case "ended": self = .ended
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: c, debugDescription: "Unknown ssh_exec outcome kind: \(rawKind)")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .finished(let kind, let nodes, let stoppedAtAlias, let durationMs):
      try c.encode(kind.rawValue, forKey: .kind)
      try c.encode(nodes, forKey: .nodes)
      try c.encodeIfPresent(stoppedAtAlias, forKey: .stoppedAtAlias)
      try c.encode(durationMs, forKey: .durationMs)
    case .denied:
      try c.encode("denied", forKey: .kind)
    case .expired:
      try c.encode("expired", forKey: .kind)
    case .ended:
      try c.encode("ended", forKey: .kind)
    }
  }
}

/// 普通会话内的托管 SSH 命令审批、试跑确认与执行结果卡片（`kind: "ssh_exec"`）。
public struct SshExecEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var targets: [SshEntryTarget]
  public var command: String
  public var cwd: String?
  public var hasProduction: Bool
  public var highRiskMatches: [SshHighRiskMatch]
  public var defaultCanary: Bool
  public var canaryTargetAlias: String
  public var fullAccessOverride: Bool
  public var expiresAt: Double?
  public var phase: SshExecPhase
  public var canaryResult: SshExecNodeOutcome?
  public var progress: SshExecProgress?
  public var outcome: SshExecOutcome?
  public var device: FromDevice?
  public var after: String?

  /// 是否命中高危命令规则。
  public var isHighRisk: Bool { !highRiskMatches.isEmpty }

  /// 是否支持开启单台试跑（至少 2 台目标服务器）。
  public var supportsCanary: Bool { targets.count >= 2 }

  /// 试跑结果是否失败（无结果、状态非 `ok` 或退出码非 0）。
  public var canaryFailed: Bool {
    guard let canary = canaryResult else { return true }
    return canary.isFailed
  }

  /// 试跑之后剩余待推开的服务器数量。
  public var remainingAfterCanary: Int { max(0, targets.count - 1) }

  /// 默认试跑节点别名（缺失时回落到第一台目标服务器别名）。
  public var resolvedCanaryAlias: String {
    if !canaryTargetAlias.isEmpty { return canaryTargetAlias }
    return targets.first?.alias ?? ""
  }

  public init(
    id: String, targets: [SshEntryTarget], command: String, cwd: String? = nil,
    hasProduction: Bool = false, highRiskMatches: [SshHighRiskMatch] = [],
    defaultCanary: Bool = false, canaryTargetAlias: String = "", fullAccessOverride: Bool = false,
    expiresAt: Double? = nil, phase: SshExecPhase = .pendingExec,
    canaryResult: SshExecNodeOutcome? = nil, progress: SshExecProgress? = nil,
    outcome: SshExecOutcome? = nil, device: FromDevice? = nil, after: String? = nil
  ) {
    self.id = id
    self.targets = targets
    self.command = command
    self.cwd = cwd
    self.hasProduction = hasProduction
    self.highRiskMatches = highRiskMatches
    self.defaultCanary = defaultCanary
    self.canaryTargetAlias = canaryTargetAlias
    self.fullAccessOverride = fullAccessOverride
    self.expiresAt = expiresAt
    self.phase = phase
    self.canaryResult = canaryResult
    self.progress = progress
    self.outcome = outcome
    self.device = device
    self.after = after
  }

  private enum CodingKeys: String, CodingKey {
    case kind, id, targets, command, cwd, hasProduction, highRiskMatches
    case defaultCanary, canaryTargetAlias, fullAccessOverride, expiresAt
    case phase, canaryResult, progress, outcome, device, after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    targets = try c.decodeIfPresent([SshEntryTarget].self, forKey: .targets) ?? []
    command = try c.decode(String.self, forKey: .command)
    cwd = try c.decodeIfPresent(String.self, forKey: .cwd)
    hasProduction = try c.decodeIfPresent(Bool.self, forKey: .hasProduction) ?? false
    highRiskMatches = try c.decodeIfPresent([SshHighRiskMatch].self, forKey: .highRiskMatches) ?? []
    defaultCanary = try c.decodeIfPresent(Bool.self, forKey: .defaultCanary) ?? false
    canaryTargetAlias = try c.decodeIfPresent(String.self, forKey: .canaryTargetAlias) ?? ""
    fullAccessOverride = try c.decodeIfPresent(Bool.self, forKey: .fullAccessOverride) ?? false
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt)
    phase = try c.decode(SshExecPhase.self, forKey: .phase)
    canaryResult = try c.decodeIfPresent(SshExecNodeOutcome.self, forKey: .canaryResult)
    progress = try c.decodeIfPresent(SshExecProgress.self, forKey: .progress)
    outcome = try c.decodeIfPresent(SshExecOutcome.self, forKey: .outcome)
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("ssh_exec", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(targets, forKey: .targets)
    try c.encode(command, forKey: .command)
    try c.encodeIfPresent(cwd, forKey: .cwd)
    try c.encode(hasProduction, forKey: .hasProduction)
    try c.encode(highRiskMatches, forKey: .highRiskMatches)
    try c.encode(defaultCanary, forKey: .defaultCanary)
    try c.encode(canaryTargetAlias, forKey: .canaryTargetAlias)
    try c.encode(fullAccessOverride, forKey: .fullAccessOverride)
    if let expiresAt {
      try c.encode(expiresAt, forKey: .expiresAt)
    } else {
      try c.encodeNil(forKey: .expiresAt)
    }
    try c.encode(phase, forKey: .phase)
    try c.encodeIfPresent(canaryResult, forKey: .canaryResult)
    try c.encodeIfPresent(progress, forKey: .progress)
    if let outcome {
      try c.encode(outcome, forKey: .outcome)
    } else {
      try c.encodeNil(forKey: .outcome)
    }
    try c.encodeIfPresent(device, forKey: .device)
    if let after {
      try c.encode(after, forKey: .after)
    } else {
      try c.encodeNil(forKey: .after)
    }
  }
}

// MARK: - 卡片 4：SSH 主机指纹安全拦截（ssh_alert）

/// SSH 硬安全阻断原因。
public enum SshAlertKind: String, Codable, Hashable, Sendable {
  /// 远端主机公钥指纹与本机已固定指纹不匹配（疑似中间人攻击）。
  case hostKeyMismatch = "host_key_mismatch"
  /// 目标主机尚未在设置中测试并信任主机公钥指纹。
  case unverifiedHost = "unverified_host"
}

/// 普通会话内的 SSH 主机安全阻断警告卡片（`kind: "ssh_alert"`）。
public struct SshAlertEntry: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var alertKind: SshAlertKind
  public var serverId: String
  public var alias: String
  public var endpoint: String
  public var expectedAlgorithm: String?
  public var expectedFingerprint: String?
  public var receivedAlgorithm: String?
  public var receivedFingerprint: String?
  public var after: String?

  public init(
    id: String, alertKind: SshAlertKind, serverId: String, alias: String, endpoint: String,
    expectedAlgorithm: String? = nil, expectedFingerprint: String? = nil,
    receivedAlgorithm: String? = nil, receivedFingerprint: String? = nil, after: String? = nil
  ) {
    self.id = id
    self.alertKind = alertKind
    self.serverId = serverId
    self.alias = alias
    self.endpoint = endpoint
    self.expectedAlgorithm = expectedAlgorithm
    self.expectedFingerprint = expectedFingerprint
    self.receivedAlgorithm = receivedAlgorithm
    self.receivedFingerprint = receivedFingerprint
    self.after = after
  }

  private enum CodingKeys: String, CodingKey {
    case kind, id, alertKind, serverId, alias, endpoint
    case expectedAlgorithm, expectedFingerprint, receivedAlgorithm, receivedFingerprint, after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    alertKind = try c.decode(SshAlertKind.self, forKey: .alertKind)
    serverId = try c.decode(String.self, forKey: .serverId)
    alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
    endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
    expectedAlgorithm = try c.decodeIfPresent(String.self, forKey: .expectedAlgorithm)
    expectedFingerprint = try c.decodeIfPresent(String.self, forKey: .expectedFingerprint)
    receivedAlgorithm = try c.decodeIfPresent(String.self, forKey: .receivedAlgorithm)
    receivedFingerprint = try c.decodeIfPresent(String.self, forKey: .receivedFingerprint)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("ssh_alert", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(alertKind, forKey: .alertKind)
    try c.encode(serverId, forKey: .serverId)
    try c.encode(alias, forKey: .alias)
    try c.encode(endpoint, forKey: .endpoint)
    try c.encodeIfPresent(expectedAlgorithm, forKey: .expectedAlgorithm)
    try c.encodeIfPresent(expectedFingerprint, forKey: .expectedFingerprint)
    try c.encodeIfPresent(receivedAlgorithm, forKey: .receivedAlgorithm)
    try c.encodeIfPresent(receivedFingerprint, forKey: .receivedFingerprint)
    if let after {
      try c.encode(after, forKey: .after)
    } else {
      try c.encodeNil(forKey: .after)
    }
  }
}
