import Foundation

// Bot v2 领域模型：统一资源授权（项目/文件夹/整机/SSH）、多对话、代码交付、协作与通知、
// 一对一外部渠道与群准入、Webhook、Bot 空间与待确认记忆提议，以及 8 种新增对话内条目。

// MARK: - 资源授权与 SSH 服务器

/// Bot 对项目、文件夹或整台电脑的授权级别，从低到高排列。
public enum BotGrantLevel: String, Codable, Hashable, Sendable, CaseIterable {
  case read
  case write
  case commands
  case full

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotGrantLevel(rawValue: raw) ?? .read
  }

  /// 权限等级序号（0 = 只读，1 = 读写，2 = 读写+命令，3 = 完全访问）。
  public var rank: Int {
    switch self {
    case .read: 0
    case .write: 1
    case .commands: 2
    case .full: 3
    }
  }

  /// 返回不高于给定上限的级别列表（如渠道/Webhook 最高到 commands）。
  public static func upTo(_ ceiling: BotGrantLevel) -> [BotGrantLevel] {
    allCases.filter { $0.rank <= ceiling.rank }
  }

  public static func minLevel(_ a: BotGrantLevel, _ b: BotGrantLevel) -> BotGrantLevel {
    a.rank <= b.rank ? a : b
  }

  public static func maxLevel(_ a: BotGrantLevel, _ b: BotGrantLevel) -> BotGrantLevel {
    a.rank >= b.rank ? a : b
  }
}

/// Bot 对 Kettu 托管 SSH 服务器的授权级别。
public enum BotSshGrantLevel: String, Codable, Hashable, Sendable, CaseIterable {
  case read
  case exec

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotSshGrantLevel(rawValue: raw) ?? .read
  }

  public var rank: Int { self == .exec ? 1 : 0 }
}

/// 额外文件夹的访问级别（兼容旧 authorizedHosts.extraFolders 字段）。
public enum BotFolderAccess: String, Codable, Hashable, Sendable {
  case read
  case write

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotFolderAccess(rawValue: raw) ?? .read
  }
}

/// Bot 额外授权的非项目普通文件夹记录。
public struct BotAuthorizedFolder: Codable, Hashable, Sendable {
  public var path: String
  public var name: String?
  public var access: BotFolderAccess

  public init(path: String, name: String? = nil, access: BotFolderAccess = .read) {
    self.path = path
    self.name = name
    self.access = access
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    path = try c.decode(String.self, forKey: .path)
    name = try c.decodeIfPresent(String.self, forKey: .name)
    access = try c.decodeIfPresent(BotFolderAccess.self, forKey: .access) ?? .read
  }
}

/// `bots.checkFolder` 校验本地或远端普通文件夹路径的结果。
public enum BotCheckFolderResult: Decodable, Hashable, Sendable {
  case ok(path: String, name: String)
  case denied(code: String, reason: String)

  private enum CodingKeys: String, CodingKey {
    case ok, path, name, code, reason
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    if (try c.decodeIfPresent(Bool.self, forKey: .ok)) == true {
      self = .ok(
        path: try c.decodeIfPresent(String.self, forKey: .path) ?? "",
        name: try c.decodeIfPresent(String.self, forKey: .name) ?? ""
      )
    } else {
      self = .denied(
        code: try c.decodeIfPresent(String.self, forKey: .code) ?? "check_failed",
        reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
      )
    }
  }
}

/// Unified resource grant for a Bot: project, plain folder, entire computer, managed SSH server, or persistent MCP tool.
public enum BotGrant: Codable, Hashable, Sendable, Identifiable {
  case project(hostId: String?, hostName: String?, path: String, name: String?, level: BotGrantLevel)
  case folder(hostId: String?, hostName: String?, path: String, name: String?, level: BotGrantLevel)
  case computer(hostId: String?, hostName: String?, level: BotGrantLevel)
  case ssh(serverId: String, name: String?, level: BotSshGrantLevel)
  /// Persistent Bot-scoped authorization for one concrete MCP tool (`server` + exact `tool` name).
  case mcpTool(server: String, tool: String, grantedAt: Int64? = nil)

  public var id: String {
    switch self {
    case .project(let hostId, _, let path, _, _): "project:\(hostId ?? "__self__"):\(path)"
    case .folder(let hostId, _, let path, _, _): "folder:\(hostId ?? "__self__"):\(path)"
    case .computer(let hostId, _, _): "computer:\(hostId ?? "__self__")"
    case .ssh(let serverId, _, _): "ssh:\(serverId)"
    case .mcpTool(let server, let tool, _): "mcp_tool:\(server)\u{0000}\(tool)"
    }
  }

  /// True when this grant targets a computer, registered project, or plain folder (not SSH or MCP tool).
  public var isPlaceGrant: Bool {
    switch self {
    case .project, .folder, .computer: true
    case .ssh, .mcpTool: false
    }
  }

  /// True when this grant persistently authorizes one concrete MCP tool for the Bot.
  public var isMcpToolGrant: Bool {
    if case .mcpTool = self { return true }
    return false
  }

  /// Primary human-readable label for this granted resource.
  public var displayName: String {
    switch self {
    case .project(_, _, let path, let name, _), .folder(_, _, let path, let name, _):
      if let name, !name.isEmpty { return name }
      return (path as NSString).lastPathComponent.isEmpty ? path : (path as NSString).lastPathComponent
    case .computer(let hostId, let hostName, _):
      if let hostName, !hostName.isEmpty { return hostName }
      return hostId ?? ""
    case .ssh(let serverId, let name, _):
      if let name, !name.isEmpty { return name }
      return serverId
    case .mcpTool(let server, let tool, _):
      return server.isEmpty ? tool : "\(server) / \(tool)"
    }
  }

  public var isFullAccess: Bool {
    switch self {
    case .project(_, _, _, _, let level), .folder(_, _, _, _, let level), .computer(_, _, let level):
      level == .full
    case .ssh, .mcpTool:
      false
    }
  }

  public func withLevel(_ level: BotGrantLevel) -> BotGrant {
    switch self {
    case .project(let hostId, let hostName, let path, let name, _):
      .project(hostId: hostId, hostName: hostName, path: path, name: name, level: level)
    case .folder(let hostId, let hostName, let path, let name, _):
      .folder(hostId: hostId, hostName: hostName, path: path, name: name, level: level)
    case .computer(let hostId, let hostName, _):
      .computer(hostId: hostId, hostName: hostName, level: level)
    case .ssh, .mcpTool:
      self
    }
  }

  public func withSshLevel(_ level: BotSshGrantLevel) -> BotGrant {
    if case .ssh(let serverId, let name, _) = self {
      return .ssh(serverId: serverId, name: name, level: level)
    }
    return self
  }

  private enum CodingKeys: String, CodingKey {
    case kind, hostId, hostName, path, name, level, serverId, server, tool, grantedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decode(String.self, forKey: .kind)
    switch kind {
    case "project":
      self = .project(
        hostId: try c.decodeIfPresent(String.self, forKey: .hostId),
        hostName: try c.decodeIfPresent(String.self, forKey: .hostName),
        path: try c.decodeIfPresent(String.self, forKey: .path) ?? "",
        name: try c.decodeIfPresent(String.self, forKey: .name),
        level: try c.decodeIfPresent(BotGrantLevel.self, forKey: .level) ?? .read
      )
    case "folder":
      self = .folder(
        hostId: try c.decodeIfPresent(String.self, forKey: .hostId),
        hostName: try c.decodeIfPresent(String.self, forKey: .hostName),
        path: try c.decodeIfPresent(String.self, forKey: .path) ?? "",
        name: try c.decodeIfPresent(String.self, forKey: .name),
        level: try c.decodeIfPresent(BotGrantLevel.self, forKey: .level) ?? .read
      )
    case "computer":
      self = .computer(
        hostId: try c.decodeIfPresent(String.self, forKey: .hostId),
        hostName: try c.decodeIfPresent(String.self, forKey: .hostName),
        level: try c.decodeIfPresent(BotGrantLevel.self, forKey: .level) ?? .read
      )
    case "ssh":
      self = .ssh(
        serverId: try c.decodeIfPresent(String.self, forKey: .serverId) ?? "",
        name: try c.decodeIfPresent(String.self, forKey: .name),
        level: try c.decodeIfPresent(BotSshGrantLevel.self, forKey: .level) ?? .read
      )
    case "mcp_tool":
      let server = try c.decodeIfPresent(String.self, forKey: .server) ?? ""
      let tool = try c.decodeIfPresent(String.self, forKey: .tool) ?? ""
      let grantedAt: Int64?
      if let intVal = try? c.decodeIfPresent(Int64.self, forKey: .grantedAt) {
        grantedAt = intVal
      } else if let doubleVal = try? c.decodeIfPresent(Double.self, forKey: .grantedAt) {
        grantedAt = GeometrySafety.finiteInt64(doubleVal, rounding: .toNearestOrAwayFromZero)
      } else {
        grantedAt = nil
      }
      self = .mcpTool(server: server, tool: tool, grantedAt: grantedAt)
    default:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: c, debugDescription: "Unknown BotGrant kind: \(kind)")
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .project(let hostId, let hostName, let path, let name, let level):
      try c.encode("project", forKey: .kind)
      if let hostId { try c.encode(hostId, forKey: .hostId) } else { try c.encodeNil(forKey: .hostId) }
      try c.encodeIfPresent(hostName, forKey: .hostName)
      try c.encode(path, forKey: .path)
      try c.encodeIfPresent(name, forKey: .name)
      try c.encode(level, forKey: .level)
    case .folder(let hostId, let hostName, let path, let name, let level):
      try c.encode("folder", forKey: .kind)
      if let hostId { try c.encode(hostId, forKey: .hostId) } else { try c.encodeNil(forKey: .hostId) }
      try c.encodeIfPresent(hostName, forKey: .hostName)
      try c.encode(path, forKey: .path)
      try c.encodeIfPresent(name, forKey: .name)
      try c.encode(level, forKey: .level)
    case .computer(let hostId, let hostName, let level):
      try c.encode("computer", forKey: .kind)
      if let hostId { try c.encode(hostId, forKey: .hostId) } else { try c.encodeNil(forKey: .hostId) }
      try c.encodeIfPresent(hostName, forKey: .hostName)
      try c.encode(level, forKey: .level)
    case .ssh(let serverId, let name, let level):
      try c.encode("ssh", forKey: .kind)
      try c.encode(serverId, forKey: .serverId)
      try c.encodeIfPresent(name, forKey: .name)
      try c.encode(level, forKey: .level)
    case .mcpTool(let server, let tool, let grantedAt):
      try c.encode("mcp_tool", forKey: .kind)
      try c.encode(server, forKey: .server)
      try c.encode(tool, forKey: .tool)
      try c.encodeIfPresent(grantedAt, forKey: .grantedAt)
    }
  }

  /// Merges grant lists, keeping the latest entry per resource id (matching host `normalizeBotGrants`).
  public static func merging(_ current: [BotGrant], with added: [BotGrant]) -> [BotGrant] {
    var result: [BotGrant] = []
    var indexById: [String: Int] = [:]
    for grant in current + added {
      if let idx = indexById[grant.id] {
        result[idx] = grant
      } else {
        indexById[grant.id] = result.count
        result.append(grant)
      }
    }
    return result
  }

  /// Replaces only place grants (project/folder/computer) while preserving all existing SSH and MCP tool grants.
  public static func replacingPlaceGrants(_ current: [BotGrant], with nextPlaces: [BotGrant]) -> [BotGrant] {
    let preserved = current.filter { !$0.isPlaceGrant }
    let places = nextPlaces.filter(\.isPlaceGrant)
    return merging(places, with: preserved)
  }

  /// Ensures all existing MCP tool grants from `existing` remain present in `updated` unless explicitly removed.
  public static func preservingMcpTools(in updated: [BotGrant], from existing: [BotGrant]) -> [BotGrant] {
    let existingMcp = existing.filter(\.isMcpToolGrant)
    guard !existingMcp.isEmpty else { return updated }
    return merging(updated, with: existingMcp)
  }
}

/// 宿主机上由 Kettu 托管的 SSH 服务器摘要（只读快照，不含任何密钥或密码）。
public struct ManagedSshServer: Codable, Hashable, Sendable, Identifiable {
  public enum Tier: String, Codable, Hashable, Sendable {
    case standard
    case production

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = Tier(rawValue: raw) ?? .standard
    }
  }

  public var id: String
  public var alias: String
  public var host: String
  public var port: Int
  public var username: String
  public var groups: [String]
  public var tier: Tier
  public var note: String
  public var deletedAt: Double?

  public var endpoint: String {
    port == 22 ? "\(username)@\(host)" : "\(username)@\(host):\(port)"
  }

  public init(
    id: String, alias: String, host: String, port: Int = 22, username: String = "",
    groups: [String] = [], tier: Tier = .standard, note: String = "", deletedAt: Double? = nil
  ) {
    self.id = id
    self.alias = alias
    self.host = host
    self.port = port
    self.username = username
    self.groups = groups
    self.tier = tier
    self.note = note
    self.deletedAt = deletedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
    host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
    port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
    username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
    groups = try c.decodeIfPresent([String].self, forKey: .groups) ?? []
    tier = try c.decodeIfPresent(Tier.self, forKey: .tier) ?? .standard
    note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    deletedAt = try c.decodeIfPresent(Double.self, forKey: .deletedAt)
  }
}

/// 宿主机 SSH 服务器托管库的安全客户端快照（来自 `sshVault.get`）。
public struct SshVaultSnapshot: Codable, Hashable, Sendable {
  public var enabled: Bool
  public var servers: [ManagedSshServer]

  public static let empty = SshVaultSnapshot(enabled: false, servers: [])

  public init(enabled: Bool = false, servers: [ManagedSshServer] = []) {
    self.enabled = enabled
    self.servers = servers
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    servers = try c.decodeIfPresent([ManagedSshServer].self, forKey: .servers) ?? []
  }

  /// 未被软删除的有效托管服务器列表。
  public var activeServers: [ManagedSshServer] {
    servers.filter { $0.deletedAt == nil }
  }
}

// MARK: - Bot 多对话

/// Bot 对话类型：主对话、用户并行对话或外部渠道私聊/群对话。
public enum BotChatKind: String, Codable, Hashable, Sendable {
  case main
  case user
  case channel

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotChatKind(rawValue: raw) ?? .user
  }
}

/// 渠道对话对应的外部聊天元数据。
public struct BotChatChannel: Codable, Hashable, Sendable {
  public var channelKey: String
  public var connectionId: String?
  public var chatId: String
  public var topicId: String?
  public var chatTitle: String?
  /// 为 true 表示主人与该 Bot 专属机器人的私聊；否则为外部群聊。
  public var direct: Bool?

  public init(
    channelKey: String, connectionId: String? = nil, chatId: String,
    topicId: String? = nil, chatTitle: String? = nil, direct: Bool? = nil
  ) {
    self.channelKey = channelKey
    self.connectionId = connectionId
    self.chatId = chatId
    self.topicId = topicId
    self.chatTitle = chatTitle
    self.direct = direct
  }
}

/// Bot 下的一条持久对话（主对话、用户并行对话或渠道群/私聊对话）。
public struct BotChat: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var kind: BotChatKind
  /// 对应会话 ID；新建空白对话尚未发首条消息时为 nil。
  public var sessionId: String?
  public var title: String
  /// True when the user manually renamed this chat; absent/nil when auto-titled or untitled.
  public var titleManuallySet: Bool?
  public var archived: Bool
  public var createdAt: Double
  public var updatedAt: Double
  /// 单条对话覆盖的权限级别；为空时沿用 Bot 的 `chatLevel` 或群上限。
  public var level: BotGrantLevel?
  public var channel: BotChatChannel?
  /// The conversation of the account it stands for, in an external Bot's chats.
  public var external: ExternalChatRef?

  /// 是否可作为 Bot 默认对话候选（未归档且非外部渠道对话）。
  public var isDefaultCandidate: Bool {
    !archived && (kind == .main || kind == .user)
  }

  /// 是否为外部群聊（其他人可见/可说话，受渠道上限约束，不向其他 Bot 交活，记忆写需审批）。
  public var isOutsideGroup: Bool {
    kind == .channel && channel?.direct != true
  }

  /// Resolves the chat's display title, honoring `titleManuallySet`:
  /// - Default (main) chats return a title only when manually renamed; otherwise `nil` so callers
  ///   show the localized "Main chat" label even if an auto-title is present.
  /// - Channel chats prefer `channel.chatTitle` unless manually renamed, in which case `title`
  ///   and `summaryTitle` win.
  /// - Non-default personal chats (and archived chats) prefer `title`, then `summaryTitle`, then
  ///   `channel.chatTitle`.
  public func resolvedTitle(summaryTitle: String? = nil, isDefault: Bool = false) -> String? {
    let manual = titleManuallySet == true
    if isDefault {
      guard manual else { return nil }
      return Self.firstNonEmpty([title, summaryTitle])
    }
    if kind == .channel && !manual {
      return Self.firstNonEmpty([channel?.chatTitle, title, summaryTitle])
    }
    return Self.firstNonEmpty([title, summaryTitle, channel?.chatTitle])
  }

  private static func firstNonEmpty(_ candidates: [String?]) -> String? {
    for candidate in candidates {
      guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        continue
      }
      return trimmed
    }
    return nil
  }

  public init(
    id: String, kind: BotChatKind, sessionId: String? = nil, title: String = "",
    titleManuallySet: Bool? = nil,
    archived: Bool = false, createdAt: Double = 0, updatedAt: Double = 0,
    level: BotGrantLevel? = nil, channel: BotChatChannel? = nil, external: ExternalChatRef? = nil
  ) {
    self.id = id
    self.kind = kind
    self.sessionId = sessionId
    self.title = title
    self.titleManuallySet = titleManuallySet
    self.archived = archived
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.level = level
    self.channel = channel
    self.external = external
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    kind = try c.decodeIfPresent(BotChatKind.self, forKey: .kind) ?? .user
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    titleManuallySet = try c.decodeIfPresent(Bool.self, forKey: .titleManuallySet)
    archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    level = try c.decodeIfPresent(BotGrantLevel.self, forKey: .level)
    channel = try c.decodeIfPresent(BotChatChannel.self, forKey: .channel)
    external = try? c.decodeIfPresent(ExternalChatRef.self, forKey: .external)
  }
}

/// What the menus offer for one of a Bot's chats.
public struct BotChatChoices: Equatable, Sendable {
  public var rename: Bool
  /// Make it the Bot's main chat.
  public var makeMain: Bool
  public var archive: Bool
  public var delete: Bool

  public init(rename: Bool = false, makeMain: Bool = false, archive: Bool = false, delete: Bool = false) {
    self.rename = rename
    self.makeMain = makeMain
    self.archive = archive
    self.delete = delete
  }
}

/// 新对话或外部入口启动时指定的 Agent、模型、推理强度与原生权限模式。
public struct BotChatStart: Codable, Hashable, Sendable {
  public var agentId: String?
  public var model: String?
  public var effort: String?
  /// 首条消息显式选定的原生权限模式（例如 `auto`、`accept-edits`、`full-access`）。
  public var mode: String?

  public init(
    agentId: String? = nil, model: String? = nil, effort: String? = nil, mode: String? = nil
  ) {
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.mode = mode
  }
}

/// Bot 原生权限模式上限校验与默认模式映射（与桌面端 `permission-modes.ts` 保持一致）。
public enum BotPermissionMode {
  private static let rankedModes: [String: [String: Int]] = [
    "claude-code": [
      "plan": 1,
      "default": 1,
      "dontAsk": 1,
      "acceptEdits": 2,
      "auto": 3,
      "bypassPermissions": 4,
    ],
    "codex": [
      "read-only": 1,
      "workspace-write": 2,
      "agent": 3,
      "agent-full-access": 4,
    ],
    "deepseek": [
      "plan": 1,
      "read-only": 1,
      "workspace-write": 2,
      "danger-full-access": 4,
    ],
    "antigravity": [
      "default": 1,
      "plan": 1,
      "accept-edits": 2,
      "auto": 3,
      "full-access": 4,
    ],
  ]

  /// 剥离账号后缀（如 `claude-code~work` -> `claude-code`）。
  public static func harness(of agentId: String) -> String {
    let base = agentId.split(separator: "~", maxSplits: 1).first.map(String.init) ?? agentId
    return base.lowercased()
  }

  /// 是否属于无确认完全访问模式。
  public static func isFullAccess(_ mode: String) -> Bool {
    let lower = mode.lowercased()
    return lower == "bypasspermissions" || lower == "agent-full-access"
      || lower == "danger-full-access" || lower == "full-access"
      || ["bypass", "full", "yolo", "danger"].contains { lower.contains($0) }
  }

  /// 校验指定原生权限模式是否在入口权限上限（`read` / `write` / `commands` / `full`）允许范围内。
  public static func isAllowed(agentId: String, mode: String, ceiling: BotGrantLevel) -> Bool {
    if ceiling == .full { return true }
    if isFullAccess(mode) { return false }
    let harnessId = harness(of: agentId)
    if let table = rankedModes[harnessId] {
      let maxRank: Int =
        switch ceiling {
        case .read: 1
        case .write: 2
        case .commands: 3
        case .full: 4
        }
      if let rank = table[mode] { return rank <= maxRank }
      return ceiling != .read
    }
    if ceiling == .read {
      let lower = mode.lowercased()
      return lower == "plan" || lower == "read" || lower == "read-only" || lower == "ask"
        || lower == "default"
    }
    return true
  }

  /// 根据 Bot 对话预设级别，为尚未启动的空白对话挑选与后端一致的默认原生模式值。
  public static func defaultMode(choices: [ConfigOption.Choice], level: BotGrantLevel) -> String? {
    func firstMatching(_ predicate: (String) -> Bool) -> String? {
      choices.first(where: { predicate($0.value) })?.value
    }
    switch level {
    case .full:
      return firstMatching { isFullAccess($0) }
    case .commands:
      return firstMatching { $0 == "auto" || $0 == "agent" }
    case .write:
      return firstMatching { $0 == "accept-edits" || $0 == "acceptEdits" || $0 == "workspace-write" }
    case .read:
      return firstMatching { $0 == "default" || $0 == "read-only" || $0 == "ask" }
    }
  }
}

/// `bots.newChat` 返回的新对话 ID 与刷新后的 Bot 快照。
public struct BotNewChatResult: Codable, Hashable, Sendable {
  public var chatId: String
  public var bot: BotView

  public init(chatId: String, bot: BotView) {
    self.chatId = chatId
    self.bot = bot
  }
}

// MARK: - 协作、通知、来源、工单与待办

/// Bot 通知开关。
public struct BotNotify: Codable, Hashable, Sendable {
  public var waiting: Bool
  public var done: Bool
  public var failed: Bool

  public static let standard = BotNotify(waiting: true, done: true, failed: true)

  public init(waiting: Bool = true, done: Bool = true, failed: Bool = true) {
    self.waiting = waiting
    self.done = done
    self.failed = failed
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    waiting = try c.decodeIfPresent(Bool.self, forKey: .waiting) ?? true
    done = try c.decodeIfPresent(Bool.self, forKey: .done) ?? true
    failed = try c.decodeIfPresent(Bool.self, forKey: .failed) ?? true
  }
}

/// Bot 协作与私密设置。
public struct BotCollab: Codable, Hashable, Sendable {
  /// 允许其他 Bot 向本 Bot 转交活儿。
  public var acceptHandoffs: Bool
  /// 私密 Bot：对其他 Bot 不可见，只接私聊（不接群聊、Webhook 或外部评论）。
  public var isPrivate: Bool
  /// 私密 Bot 仍允许向其转交活儿的例外 Bot ID 列表。
  public var exceptions: [String]

  public static let standard = BotCollab(acceptHandoffs: true, isPrivate: false, exceptions: [])

  private enum CodingKeys: String, CodingKey {
    case acceptHandoffs
    case isPrivate = "private"
    case exceptions
  }

  public init(acceptHandoffs: Bool = true, isPrivate: Bool = false, exceptions: [String] = []) {
    self.acceptHandoffs = acceptHandoffs
    self.isPrivate = isPrivate
    self.exceptions = exceptions
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    acceptHandoffs = try c.decodeIfPresent(Bool.self, forKey: .acceptHandoffs) ?? true
    isPrivate = try c.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
    exceptions = try c.decodeIfPresent([String].self, forKey: .exceptions) ?? []
  }
}

/// Bot 的创建来源记录（由用户手动、另一个 Bot 提议或普通会话提议）。
public struct BotCreatedBy: Codable, Hashable, Sendable {
  public enum Kind: String, Codable, Hashable, Sendable {
    case user
    case bot
    case session

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = Kind(rawValue: raw) ?? .user
    }
  }

  public var kind: Kind
  public var at: Double
  public var botId: String?
  public var botName: String?
  public var sessionId: String?
  public var sessionTitle: String?
  public var request: String?

  public init(
    kind: Kind, at: Double = 0, botId: String? = nil, botName: String? = nil,
    sessionId: String? = nil, sessionTitle: String? = nil, request: String? = nil
  ) {
    self.kind = kind
    self.at = at
    self.botId = botId
    self.botName = botName
    self.sessionId = sessionId
    self.sessionTitle = sessionTitle
    self.request = request
  }
}

/// Bot 变更确认卡上的提议者信息，包含超出提议者自身权限的授权索引。
public struct BotProposerInfo: Codable, Hashable, Sendable {
  public var botId: String?
  public var botName: String?
  public var avatar: BotAvatar?
  public var widerGrantIndices: [Int]?
  public var createdBy: BotCreatedBy?

  public init(
    botId: String? = nil, botName: String? = nil, avatar: BotAvatar? = nil,
    widerGrantIndices: [Int]? = nil, createdBy: BotCreatedBy? = nil
  ) {
    self.botId = botId
    self.botName = botName
    self.avatar = avatar
    self.widerGrantIndices = widerGrantIndices
    self.createdBy = createdBy
  }
}

/// Bot 间交活工单的执行状态。
public enum BotHandoffStatus: String, Codable, Hashable, Sendable {
  case running
  case completed
  case failed

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotHandoffStatus(rawValue: raw) ?? .running
  }
}

/// Bot 间转交工单视图（用于任务页与协作设置页展示最近交活）。
public struct BotHandoffView: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var fromBotId: String?
  public var toBotId: String
  public var fromSessionId: String
  public var title: String
  public var chain: [String]
  public var status: BotHandoffStatus
  public var createdAt: Double
  public var endedAt: Double?
  public var summary: String?
  public var error: String?
  /// The chat of an external Bot the job was sent in.
  public var chatId: String?

  public init(
    id: String, fromBotId: String? = nil, toBotId: String, fromSessionId: String = "",
    title: String = "", chain: [String] = [], status: BotHandoffStatus = .running,
    createdAt: Double = 0, endedAt: Double? = nil, summary: String? = nil, error: String? = nil,
    chatId: String? = nil
  ) {
    self.id = id
    self.fromBotId = fromBotId
    self.toBotId = toBotId
    self.fromSessionId = fromSessionId
    self.title = title
    self.chain = chain
    self.status = status
    self.createdAt = createdAt
    self.endedAt = endedAt
    self.summary = summary
    self.error = error
    self.chatId = chatId
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    fromBotId = try c.decodeIfPresent(String.self, forKey: .fromBotId)
    toBotId = try c.decodeIfPresent(String.self, forKey: .toBotId) ?? ""
    fromSessionId = try c.decodeIfPresent(String.self, forKey: .fromSessionId) ?? ""
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    chain = try c.decodeIfPresent([String].self, forKey: .chain) ?? []
    status = try c.decodeIfPresent(BotHandoffStatus.self, forKey: .status) ?? .running
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    endedAt = try c.decodeIfPresent(Double.self, forKey: .endedAt)
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    chatId = try c.decodeIfPresent(String.self, forKey: .chatId)
  }
}

/// 会话里正在等待主人审批的就地资源/SSH 授权申请摘要。
public struct BotGrantAsk: Codable, Hashable, Sendable, Identifiable {
  public struct SshAsk: Codable, Hashable, Sendable {
    public var alias: String
    public var level: BotSshGrantLevel

    public init(alias: String, level: BotSshGrantLevel) {
      self.alias = alias
      self.level = level
    }
  }

  public var sessionId: String
  public var entryId: String
  public var projectName: String?
  public var hostName: String
  public var level: BotGrantLevel
  public var expiresAt: Double
  /// True when this ask only requests registering an unregistered local folder as a sidebar project.
  public var registerProjectOnly: Bool
  public var ssh: SshAsk?
  /// Set when it asks instead whether another Bot may be handed a job.
  public var handoff: BotHandoffAsk?

  public var id: String { "\(sessionId):\(entryId)" }

  public init(
    sessionId: String, entryId: String, projectName: String? = nil, hostName: String = "",
    level: BotGrantLevel = .read, expiresAt: Double = 0, registerProjectOnly: Bool = false,
    ssh: SshAsk? = nil, handoff: BotHandoffAsk? = nil
  ) {
    self.sessionId = sessionId
    self.entryId = entryId
    self.projectName = projectName
    self.hostName = hostName
    self.level = level
    self.expiresAt = expiresAt
    self.registerProjectOnly = registerProjectOnly
    self.ssh = ssh
    self.handoff = handoff
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    sessionId = try c.decode(String.self, forKey: .sessionId)
    entryId = try c.decode(String.self, forKey: .entryId)
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName)
    hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? ""
    level = try c.decodeIfPresent(BotGrantLevel.self, forKey: .level) ?? .read
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
    registerProjectOnly = try c.decodeIfPresent(Bool.self, forKey: .registerProjectOnly) ?? false
    ssh = try c.decodeIfPresent(SshAsk.self, forKey: .ssh)
    handoff = try? c.decodeIfPresent(BotHandoffAsk.self, forKey: .handoff)
  }
}

/// 群聊里等待主人审核发送的回复条目摘要。
public struct BotChannelReplyWait: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var chatId: String
  public var sessionId: String
  public var entryId: String
  public var channelKey: String
  public var chatTitle: String
  public var createdAt: Double

  public init(
    id: String, chatId: String, sessionId: String, entryId: String,
    channelKey: String, chatTitle: String = "", createdAt: Double = 0
  ) {
    self.id = id
    self.chatId = chatId
    self.sessionId = sessionId
    self.entryId = entryId
    self.channelKey = channelKey
    self.chatTitle = chatTitle
    self.createdAt = createdAt
  }
}

/// Bot 处于暂停态时被拦下的外部渠道或 Webhook 来电记录。
public struct BotPausedCall: Codable, Hashable, Sendable, Identifiable {
  public enum Source: String, Codable, Hashable, Sendable {
    case channel
    case webhook

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = Source(rawValue: raw) ?? .channel
    }
  }

  public var id: String
  public var at: Double
  public var source: Source
  public var channelKey: String?
  public var title: String
  public var chatTitle: String?
  public var text: String

  public init(
    id: String, at: Double, source: Source, channelKey: String? = nil,
    title: String = "", chatTitle: String? = nil, text: String = ""
  ) {
    self.id = id
    self.at = at
    self.source = source
    self.channelKey = channelKey
    self.title = title
    self.chatTitle = chatTitle
    self.text = text
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
    source = try c.decodeIfPresent(Source.self, forKey: .source) ?? .channel
    channelKey = try c.decodeIfPresent(String.self, forKey: .channelKey)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    chatTitle = try c.decodeIfPresent(String.self, forKey: .chatTitle)
    text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
  }
}

// MARK: - 代码交付

/// ROLE.md 中交付规则可声明的交付步骤。
public enum BotDeliveryStepKind: String, Codable, Hashable, Sendable, CaseIterable {
  case push
  case pr
  case ci
  case merge
  case cleanup

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotDeliveryStepKind(rawValue: raw) ?? .push
  }
}

/// 单个交付步骤的状态。
public enum BotDeliveryStepState: String, Codable, Hashable, Sendable {
  case todo
  case running
  case done
  case failed

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotDeliveryStepState(rawValue: raw) ?? .todo
  }
}

/// 单个代码交付步骤的实时状态与进度细节。
public struct BotDeliveryStep: Codable, Hashable, Sendable {
  public var kind: BotDeliveryStepKind
  public var state: BotDeliveryStepState
  public var pr: Int?
  public var passed: Int?
  public var total: Int?
  public var into: String?

  public init(
    kind: BotDeliveryStepKind, state: BotDeliveryStepState,
    pr: Int? = nil, passed: Int? = nil, total: Int? = nil, into: String? = nil
  ) {
    self.kind = kind
    self.state = state
    self.pr = pr
    self.passed = passed
    self.total = total
    self.into = into
  }
}

/// 交付前执行的一项自检结果（如 typecheck、单元测试等）。
public struct BotDeliveryCheck: Codable, Hashable, Sendable {
  public var name: String
  public var ok: Bool
  public var count: Int?

  public init(name: String, ok: Bool, count: Int? = nil) {
    self.name = name
    self.ok = ok
    self.count = count
  }
}

/// ROLE.md 未约定交付方式时用户做出的选择。
public enum BotDeliveryChoice: String, Codable, Hashable, Sendable {
  case discard
  case pushPr = "push_pr"
  case merge

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotDeliveryChoice(rawValue: raw) ?? .pushPr
  }
}

/// 用户在交付卡片上可执行的操作（`bots.deliveryAction`）。
public enum BotDeliveryAction: String, Codable, Hashable, Sendable {
  case discard
  case pushPr = "push_pr"
  case merge
  case hold
  case `continue`
}

/// 工作会话向主对话回报的代码交付状态（含自动推进、没交代三选一、没交付完三态）。
public struct BotDelivery: Codable, Hashable, Sendable {
  public var summary: String
  public var checks: [BotDeliveryCheck]
  public var checksMs: Double?
  public var rule: String?
  public var steps: [BotDeliveryStep]
  public var base: String?
  public var added: Int?
  public var removed: Int?
  public var files: Int?
  public var held: Bool?
  public var choice: BotDeliveryChoice?
  public var cleanedAt: Double?
  public var empty: Bool?
  public var stoppedAt: Double?
  /// When a stuck rule-based delivery is being triaged by the Bot's owning chat via its work report.
  public var triaging: Bool?
  /// When its result was handed on, which leaves nothing for the user to decide.
  public var passedAt: Double?
  public var reportedAt: Double

  /// Whether the delivery's change has already been merged according to its `merge` step.
  public var isMerged: Bool {
    steps.contains { $0.kind == .merge && $0.state == .done }
  }

  /// Whether the delivery already opened a pull request (by completed `pr` step or recorded number).
  public var hasPr: Bool {
    steps.contains { $0.kind == .pr && ($0.state == .done || $0.pr != nil) }
  }

  /// Whether something may still be decided on it: the user has not gone on in the chat, the Bot
  /// chat is not triaging it, and it is not merged, discarded or cleaned up.
  private var isOpen: Bool {
    empty != true && choice != .discard && cleanedAt == nil && passedAt == nil && triaging != true && !isMerged
  }

  /// Whether the user went on in the chat, or its session is back at work, so nothing is answered on it any more.
  public var isPassed: Bool {
    passedAt != nil && choice != .discard && cleanedAt == nil && !isMerged
  }

  /// First non-cleanup step that failed, or (after `stoppedAt`) remains unfinished while not held.
  public var stuckStep: (step: BotDeliveryStep, failed: Bool)? {
    guard isOpen else { return nil }
    let nonCleanup = steps.filter { $0.kind != .cleanup }
    if let failed = nonCleanup.first(where: { $0.state == .failed }) {
      return (failed, true)
    }
    guard stoppedAt != nil else { return nil }
    if let left = nonCleanup.first(where: { $0.state != .done && !(held == true && $0.kind == .merge) }) {
      return (left, false)
    }
    return nil
  }

  /// Whether the delivery stopped short or failed on a non-cleanup step (and still needs user action).
  public var isUnfinished: Bool {
    stuckStep != nil
  }

  /// Whether no step delivers the change by itself and the user has not picked what happens to it.
  public var awaitsChoice: Bool {
    isOpen && choice == nil && !steps.contains { $0.kind != .cleanup }
  }

  /// Whether the delivery waits for the user, as the desktop's `botDeliveryWaits` says. The cards,
  /// the tasks, the counts and the marks of references all go by this.
  public var waits: Bool {
    awaitsChoice || isUnfinished
  }

  /// Whether the user holds it before its merge.
  public var isHeld: Bool {
    isOpen && held == true
  }

  /// Whether the delivery is auto-advancing and can still be held before merging.
  public var canHold: Bool {
    isOpen && rule != nil && held != true && stoppedAt == nil
      && steps.contains { $0.state == .todo || $0.state == .running }
  }

  public init(
    summary: String, checks: [BotDeliveryCheck] = [], checksMs: Double? = nil, rule: String? = nil,
    steps: [BotDeliveryStep] = [], base: String? = nil, added: Int? = nil, removed: Int? = nil,
    files: Int? = nil, held: Bool? = nil, choice: BotDeliveryChoice? = nil, cleanedAt: Double? = nil,
    empty: Bool? = nil, stoppedAt: Double? = nil, triaging: Bool? = nil, passedAt: Double? = nil,
    reportedAt: Double = 0
  ) {
    self.summary = summary
    self.checks = checks
    self.checksMs = checksMs
    self.rule = rule
    self.steps = steps
    self.base = base
    self.added = added
    self.removed = removed
    self.files = files
    self.held = held
    self.choice = choice
    self.cleanedAt = cleanedAt
    self.empty = empty
    self.stoppedAt = stoppedAt
    self.triaging = triaging
    self.passedAt = passedAt
    self.reportedAt = reportedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
    checks = try c.decodeIfPresent([BotDeliveryCheck].self, forKey: .checks) ?? []
    checksMs = try c.decodeIfPresent(Double.self, forKey: .checksMs)
    rule = try c.decodeIfPresent(String.self, forKey: .rule)
    steps = try c.decodeIfPresent([BotDeliveryStep].self, forKey: .steps) ?? []
    base = try c.decodeIfPresent(String.self, forKey: .base)
    added = try c.decodeIfPresent(Int.self, forKey: .added)
    removed = try c.decodeIfPresent(Int.self, forKey: .removed)
    files = try c.decodeIfPresent(Int.self, forKey: .files)
    held = try c.decodeIfPresent(Bool.self, forKey: .held)
    choice = try c.decodeIfPresent(BotDeliveryChoice.self, forKey: .choice)
    cleanedAt = try c.decodeIfPresent(Double.self, forKey: .cleanedAt)
    empty = try c.decodeIfPresent(Bool.self, forKey: .empty)
    stoppedAt = try c.decodeIfPresent(Double.self, forKey: .stoppedAt)
    triaging = try c.decodeIfPresent(Bool.self, forKey: .triaging)
    passedAt = try c.decodeIfPresent(Double.self, forKey: .passedAt)
    reportedAt = try c.decodeIfPresent(Double.self, forKey: .reportedAt) ?? 0
  }
}

// MARK: - 一对一外部渠道与群准入

/// 渠道运行模式：每只 Bot 独立连接、共享应用路由（如 GitHub）或旧版未迁移插件。
public enum BotChannelMode: String, Codable, Hashable, Sendable {
  case connections
  case shared
  case legacy

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotChannelMode(rawValue: raw) ?? .shared
  }
}

/// 渠道主人身份作用域：同平台所有 Bot 共享配对（如 Telegram）或按连接独立配对（如飞书）。
public enum BotChannelOwnerIdentity: String, Codable, Hashable, Sendable {
  case platform
  case connection

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotChannelOwnerIdentity(rawValue: raw) ?? .connection
  }
}

/// 外部渠道（或 Webhook）绑定的目标代码项目。
public struct BotChannelProject: Codable, Hashable, Sendable {
  public var hostId: String?
  public var path: String
  public var name: String

  public init(hostId: String? = nil, path: String, name: String) {
    self.hostId = hostId
    self.path = path
    self.name = name
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    if let hostId { try c.encode(hostId, forKey: .hostId) } else { try c.encodeNil(forKey: .hostId) }
    try c.encode(path, forKey: .path)
    try c.encode(name, forKey: .name)
  }
}

/// 一对一外部渠道连接的平台身份（如 `@dev_kettu_bot` 或飞书应用名）。
public struct BotChannelIdentity: Codable, Hashable, Sendable {
  public var id: String
  public var label: String

  public init(id: String, label: String) {
    self.id = id
    self.label = label
  }
}

/// 已配对的主人账号记录。
public struct BotChannelOwner: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var label: String
  public var pairedAt: Double

  public init(id: String, label: String, pairedAt: Double = 0) {
    self.id = id
    self.label = label
    self.pairedAt = pairedAt
  }
}

/// 外部群聊的准入状态。
public enum BotChannelGroupState: String, Codable, Hashable, Sendable {
  case joined
  case declined
  case asking

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotChannelGroupState(rawValue: raw) ?? .asking
  }
}

/// 曾 @ 过该 Bot 的单个群聊视图。
public struct BotChannelGroupView: Codable, Hashable, Sendable, Identifiable {
  public struct Ask: Codable, Hashable, Sendable {
    public var senderLabel: String
    public var text: String
    public var at: Double

    public init(senderLabel: String, text: String, at: Double) {
      self.senderLabel = senderLabel
      self.text = text
      self.at = at
    }
  }

  public var chatId: String
  public var title: String
  public var state: BotChannelGroupState
  public var at: Double
  public var lastAt: Double?
  public var ask: Ask?

  public var id: String { chatId }

  public init(
    chatId: String, title: String, state: BotChannelGroupState,
    at: Double = 0, lastAt: Double? = nil, ask: Ask? = nil
  ) {
    self.chatId = chatId
    self.title = title
    self.state = state
    self.at = at
    self.lastAt = lastAt
    self.ask = ask
  }
}

/// 渠道声明的一对一连接凭据规范（由插件 manifest 定义）。
public struct BotChannelConnectionSpec: Codable, Hashable, Sendable {
  public var noun: [String: String]?
  public var help: [String: String]?
  public var fields: [PluginSetting]
  public var ownerIdentity: BotChannelOwnerIdentity

  public init(
    noun: [String: String]? = nil, help: [String: String]? = nil,
    fields: [PluginSetting] = [], ownerIdentity: BotChannelOwnerIdentity = .connection
  ) {
    self.noun = noun
    self.help = help
    self.fields = fields
    self.ownerIdentity = ownerIdentity
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    noun = try c.decodeIfPresent([String: String].self, forKey: .noun)
    help = try c.decodeIfPresent([String: String].self, forKey: .help)
    fields = try c.decodeIfPresent([PluginSetting].self, forKey: .fields) ?? []
    ownerIdentity = try c.decodeIfPresent(BotChannelOwnerIdentity.self, forKey: .ownerIdentity) ?? .connection
  }

  public func shownNoun(locale: String) -> String? {
    guard let noun, !noun.isEmpty else { return nil }
    let picked = PluginText.pick(noun, own: "", locale: locale)
    return picked.isEmpty ? nil : picked
  }

  public func shownHelp(locale: String) -> String? {
    guard let help, !help.isEmpty else { return nil }
    let picked = PluginText.pick(help, own: "", locale: locale)
    return picked.isEmpty ? nil : picked
  }
}

/// 单个 Bot 在一对一外部渠道上的独立连接实时快照（绝不含明文密钥）。
public struct BotChannelConnectionView: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var botId: String
  public var identity: BotChannelIdentity?
  /// 非密钥展示字段（如 App ID、Endpoint）。
  public var fields: [String: String]
  /// 已配置的字段键名列表（含已保存的密钥字段名，不含值）。
  public var set: [String]
  public var active: Bool
  public var state: BotChannelConnectionState
  public var detail: String?
  public var conflict: Bool
  public var connectedAt: Double?
  public var owners: [BotChannelOwner]
  public var pairingCode: BotPairingCode?
  public var groups: [BotChannelGroupView]?

  public init(
    id: String, botId: String, identity: BotChannelIdentity? = nil,
    fields: [String: String] = [:], set: [String] = [], active: Bool = false,
    state: BotChannelConnectionState = .off, detail: String? = nil, conflict: Bool = false,
    connectedAt: Double? = nil, owners: [BotChannelOwner] = [],
    pairingCode: BotPairingCode? = nil, groups: [BotChannelGroupView]? = nil
  ) {
    self.id = id
    self.botId = botId
    self.identity = identity
    self.fields = fields
    self.set = set
    self.active = active
    self.state = state
    self.detail = detail
    self.conflict = conflict
    self.connectedAt = connectedAt
    self.owners = owners
    self.pairingCode = pairingCode
    self.groups = groups
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decode(String.self, forKey: .botId)
    identity = try c.decodeIfPresent(BotChannelIdentity.self, forKey: .identity)
    fields = try c.decodeIfPresent([String: String].self, forKey: .fields) ?? [:]
    set = try c.decodeIfPresent([String].self, forKey: .set) ?? []
    active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
    state = try c.decodeIfPresent(BotChannelConnectionState.self, forKey: .state) ?? .off
    detail = try c.decodeIfPresent(String.self, forKey: .detail)
    conflict = try c.decodeIfPresent(Bool.self, forKey: .conflict) ?? false
    connectedAt = try c.decodeIfPresent(Double.self, forKey: .connectedAt)
    owners = try c.decodeIfPresent([BotChannelOwner].self, forKey: .owners) ?? []
    pairingCode = try c.decodeIfPresent(BotPairingCode.self, forKey: .pairingCode)
    groups = try c.decodeIfPresent([BotChannelGroupView].self, forKey: .groups)
  }
}

// MARK: - Webhook Entries

/// How a webhook entry verifies incoming HTTP calls.
public enum BotWebhookAuthMode: String, Codable, Hashable, Sendable, CaseIterable {
  case signature
  case token
  case none

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotWebhookAuthMode(rawValue: raw) ?? .signature
  }
}

/// Maximum character length for a custom webhook static-token HTTP header name.
public let botWebhookAuthHeaderMaxChars = 64

/// Returns the trimmed, lower-cased custom webhook auth header name, or nil when empty or invalid.
/// Matches the host contract (`^[A-Za-z0-9-]+$`, max 64 chars).
public func cleanBotWebhookAuthHeader(_ value: String?) -> String? {
  guard let value else { return nil }
  let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  guard !trimmed.isEmpty, trimmed.count <= botWebhookAuthHeaderMaxChars else { return nil }
  let valid = trimmed.unicodeScalars.allSatisfy { scalar in
    (scalar.value >= 0x30 && scalar.value <= 0x39)
      || (scalar.value >= 0x61 && scalar.value <= 0x7A)
      || scalar.value == 0x2D
  }
  return valid ? trimmed : nil
}

/// Validates an optional user-typed custom webhook auth header: blank is valid (clears to auto-detect),
/// otherwise must match `^[A-Za-z0-9-]+$` and fit within `botWebhookAuthHeaderMaxChars`.
public func isValidBotWebhookAuthHeaderInput(_ value: String) -> Bool {
  let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
  return trimmed.isEmpty || cleanBotWebhookAuthHeader(trimmed) != nil
}

/// Single webhook entry definition for a Bot (secrets stay in the Home Host key store and are never returned).
public struct BotWebhook: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var instruction: String
  public var maxLevel: BotGrantLevel
  public var callbackUrl: String?
  public var enabled: Bool
  /// How incoming calls are verified; defaults to `.signature` when omitted by older hosts.
  public var authMode: BotWebhookAuthMode
  /// Optional custom HTTP header name checked in `.token` mode (lower-cased).
  public var authHeader: String?
  public var project: BotChannelProject?
  public var createdAt: Double
  public var secretAt: Double

  public init(
    id: String, name: String, instruction: String, maxLevel: BotGrantLevel = .read,
    callbackUrl: String? = nil, enabled: Bool = true, authMode: BotWebhookAuthMode = .signature,
    authHeader: String? = nil, project: BotChannelProject? = nil,
    createdAt: Double = 0, secretAt: Double = 0
  ) {
    self.id = id
    self.name = name
    self.instruction = instruction
    self.maxLevel = maxLevel
    self.callbackUrl = callbackUrl
    self.enabled = enabled
    self.authMode = authMode
    self.authHeader = cleanBotWebhookAuthHeader(authHeader)
    self.project = project
    self.createdAt = createdAt
    self.secretAt = secretAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    instruction = try c.decodeIfPresent(String.self, forKey: .instruction) ?? ""
    maxLevel = try c.decodeIfPresent(BotGrantLevel.self, forKey: .maxLevel) ?? .read
    callbackUrl = try c.decodeIfPresent(String.self, forKey: .callbackUrl)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    authMode = try c.decodeIfPresent(BotWebhookAuthMode.self, forKey: .authMode) ?? .signature
    authHeader = cleanBotWebhookAuthHeader(try c.decodeIfPresent(String.self, forKey: .authHeader))
    project = try c.decodeIfPresent(BotChannelProject.self, forKey: .project)
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    secretAt = try c.decodeIfPresent(Double.self, forKey: .secretAt) ?? createdAt
  }
}

/// Payload for creating or updating a Bot webhook entry.
public struct BotWebhookInput: Hashable, Sendable {
  public var name: String?
  public var instruction: String?
  public var maxLevel: BotGrantLevel?
  /// Outer nil omits the field; `.some(nil)` explicitly clears the callback URL on the host.
  public var callbackUrl: String??
  public var enabled: Bool?
  public var authMode: BotWebhookAuthMode?
  /// Outer nil omits the field; `.some(nil)` or `.some("")` explicitly encodes JSON `null` to clear it.
  public var authHeader: String??
  /// Outer nil omits the field; `.some(nil)` explicitly clears the project to run in the Bot's workspace.
  public var project: BotChannelProject??

  public init(
    name: String? = nil, instruction: String? = nil, maxLevel: BotGrantLevel? = nil,
    callbackUrl: String?? = nil, enabled: Bool? = nil, authMode: BotWebhookAuthMode? = nil,
    authHeader: String?? = nil, project: BotChannelProject?? = nil
  ) {
    self.name = name
    self.instruction = instruction
    self.maxLevel = maxLevel
    self.callbackUrl = callbackUrl
    self.enabled = enabled
    self.authMode = authMode
    self.authHeader = authHeader
    self.project = project
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let name { obj["name"] = .string(name) }
    if let instruction { obj["instruction"] = .string(instruction) }
    if let maxLevel {
      obj["maxLevel"] = .string(maxLevel.rawValue)
    }
    if let callbackUrl {
      obj["callbackUrl"] = callbackUrl.map(JSONValue.string) ?? .null
    }
    if let enabled { obj["enabled"] = .bool(enabled) }
    if let authMode { obj["authMode"] = .string(authMode.rawValue) }
    if let authHeader {
      obj["authHeader"] = cleanBotWebhookAuthHeader(authHeader).map(JSONValue.string) ?? .null
    }
    if let project {
      if let proj = project {
        obj["project"] = .object([
          "hostId": proj.hostId.map(JSONValue.string) ?? .null,
          "path": .string(proj.path),
          "name": .string(proj.name),
        ])
      } else {
        obj["project"] = .null
      }
    }
    return .object(obj)
  }
}

/// Webhook 单次调用的应答状态。
public enum BotWebhookAnswerStatus: String, Codable, Hashable, Sendable {
  case accepted
  case invalidSignature = "invalid_signature"
  case rateLimited = "rate_limited"
  case rejected

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotWebhookAnswerStatus(rawValue: raw) ?? .rejected
  }
}

/// Webhook 被拒时的结构化原因码。
public enum BotWebhookCause: String, Codable, Hashable, Sendable {
  case noSecret = "no_secret"
  case off
  case paused
  case isPrivate = "private"
  case grantGone = "grant_gone"
  case startFailed = "start_failed"
  case queueFull = "queue_full"
  case other

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = BotWebhookCause(rawValue: raw) ?? .other
  }
}

/// Webhook 最近收到的一次调用日志。
public struct BotWebhookDelivery: Codable, Hashable, Sendable, Identifiable {
  public enum Outcome: String, Codable, Hashable, Sendable {
    case opened, joined, `repeat`
  }

  public enum CallbackState: String, Codable, Hashable, Sendable {
    case sent, failed
  }

  public var id: String
  public var webhookId: String
  public var at: Double
  public var status: BotWebhookAnswerStatus
  public var cause: BotWebhookCause?
  public var reason: String?
  public var outcome: Outcome?
  public var requestId: String?
  public var callback: CallbackState?

  public init(
    id: String, webhookId: String, at: Double, status: BotWebhookAnswerStatus,
    cause: BotWebhookCause? = nil, reason: String? = nil, outcome: Outcome? = nil,
    requestId: String? = nil, callback: CallbackState? = nil
  ) {
    self.id = id
    self.webhookId = webhookId
    self.at = at
    self.status = status
    self.cause = cause
    self.reason = reason
    self.outcome = outcome
    self.requestId = requestId
    self.callback = callback
  }
}

/// 创建或轮换 Webhook 密钥后返回的一次性密钥结果（仅展示这一次）。
public struct BotWebhookSecretResult: Codable, Hashable, Sendable, Identifiable {
  public var bot: BotView
  public var webhookId: String?
  public var url: String
  public var secret: String

  public var id: String { "\(url)#\(secret.prefix(8))" }

  public init(bot: BotView, webhookId: String? = nil, url: String, secret: String) {
    self.bot = bot
    self.webhookId = webhookId
    self.url = url
    self.secret = secret
  }
}

// MARK: - Bot 空间、外部记忆提议与导出

/// Bot 空间三分区列表（`bots.spaceList`）。
public struct BotSpaceList: Codable, Hashable, Sendable {
  public var botId: String
  public var displayPath: String
  public var totalBytes: Int64
  public var notes: [BotWorkspaceEntry]
  public var inbox: [BotWorkspaceEntry]
  public var temp: [BotWorkspaceEntry]

  public static func empty(botId: String) -> BotSpaceList {
    BotSpaceList(botId: botId, displayPath: "", totalBytes: 0, notes: [], inbox: [], temp: [])
  }

  public var totalFileCount: Int { notes.count + inbox.count + temp.count }

  public init(
    botId: String, displayPath: String = "", totalBytes: Int64 = 0,
    notes: [BotWorkspaceEntry] = [], inbox: [BotWorkspaceEntry] = [], temp: [BotWorkspaceEntry] = []
  ) {
    self.botId = botId
    self.displayPath = displayPath
    self.totalBytes = totalBytes
    self.notes = notes
    self.inbox = inbox
    self.temp = temp
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    displayPath = try c.decodeIfPresent(String.self, forKey: .displayPath) ?? ""
    totalBytes = try c.decodeIfPresent(Int64.self, forKey: .totalBytes) ?? 0
    notes = try c.decodeIfPresent([BotWorkspaceEntry].self, forKey: .notes) ?? []
    inbox = try c.decodeIfPresent([BotWorkspaceEntry].self, forKey: .inbox) ?? []
    temp = try c.decodeIfPresent([BotWorkspaceEntry].self, forKey: .temp) ?? []
  }
}

/// 外部渠道或群聊工作会话提出的 Bot 记忆写入提议（等待主人确认）。
public struct BotMemoryProposal: Codable, Hashable, Sendable, Identifiable {
  public var sessionId: String
  public var entryId: String
  public var title: String
  public var description: String
  public var createdAt: Double

  public var id: String { "\(sessionId):\(entryId)" }

  public init(sessionId: String, entryId: String, title: String, description: String = "", createdAt: Double = 0) {
    self.sessionId = sessionId
    self.entryId = entryId
    self.title = title
    self.description = description
    self.createdAt = createdAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    sessionId = try c.decode(String.self, forKey: .sessionId)
    entryId = try c.decode(String.self, forKey: .entryId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
  }
}

/// `bots.export` 导出的 Bot 压缩包结果（包含定义、ROLE.md、对话、记忆与空间）。
public struct BotExportResult: Hashable, Sendable {
  public var fileName: String
  public var data: Data

  public init(fileName: String, data: Data) {
    self.fileName = fileName
    self.data = data
  }
}

/// `bots.copyAsMySession` 返回的新用户会话摘要及目标宿主机 ID。
public struct BotCopiedSessionResult: Codable, Hashable, Sendable {
  public var session: SessionSummary
  public var hostId: String?

  public init(session: SessionSummary, hostId: String?) {
    self.session = session
    self.hostId = hostId
  }
}

// MARK: - Built-in Bot templates

/// The order and stable IDs match the Bot gallery in the workspace.
public struct BotExampleSpec: Hashable, Sendable, Identifiable {
  public enum Group: String, CaseIterable, Sendable {
    case build, quality, team, writing
  }

  public var id: String
  public var group: Group
  public var defaultHandle: String
  public var avatar: BotAvatar
  public var defaultChatLevel: BotGrantLevel
  public var limits: BotLimits

  private static func starter(
    _ id: String, _ group: Group, _ handle: String, _ preset: BotAvatarPreset,
    _ palette: BotAvatarPalette, _ level: BotGrantLevel
  ) -> BotExampleSpec {
    BotExampleSpec(
      id: id, group: group, defaultHandle: handle, avatar: .preset(preset: preset, palette: palette),
      defaultChatLevel: level, limits: .standard)
  }

  public static let all: [BotExampleSpec] = [
    starter("dev-manager", .build, "dev", .fox, .fox, .commands),
    starter("pr-reviewer", .quality, "reviewer", .owl, .indigo, .read),
    starter("ci-oncall", .quality, "oncall", .penguin, .amber, .commands),
    starter("architect", .build, "architect", .elephant, .cyan, .read),
    starter("code-reviewer", .quality, "code-review", .bear, .sage, .read),
    starter("test-engineer", .build, "tester", .rabbit, .rose, .commands),
    starter("product-planner", .team, "planner", .lion, .amber, .read),
    starter("design-reviewer", .team, "ux", .bat, .plum, .read),
    starter("meeting-notes", .team, "scribe", .snail, .rose, .read),
    starter("docs-writer", .writing, "docs", .turtle, .sage, .write),
    starter("translator", .writing, "translator", .lamb, .cyan, .read),
    starter("release-notes", .writing, "release", .whale, .indigo, .read),
  ]
}

// MARK: - Bot v2 新增对话内条目（ThreadEntry）

/// Bot 工单交活里关联的子派发摘要。
public struct BotHandoffDispatchRef: Codable, Hashable, Sendable {
  public var requestId: String
  public var title: String
  public var status: BotRequestStatus
  public var sessionId: String?
  public var targetHostId: String?
  public var projectPath: String
  public var projectName: String

  public init(
    requestId: String, title: String, status: BotRequestStatus,
    sessionId: String? = nil, targetHostId: String? = nil,
    projectPath: String = "", projectName: String = ""
  ) {
    self.requestId = requestId
    self.title = title
    self.status = status
    self.sessionId = sessionId
    self.targetHostId = targetHostId
    self.projectPath = projectPath
    self.projectName = projectName
  }
}

/// 就地放行项目/文件夹/整台电脑的决策枚举。
public enum BotTargetAccessDecision: String, Codable, Hashable, Sendable {
  case decline
  case allowOnce = "allow_once"
  case allowPermanent = "allow_permanent"
}

/// Settled outcome recorded on a `bot_target_access` thread entry.
public enum BotTargetAccessOutcome: Hashable, Sendable {
  case allowed(
    permanent: Bool, projectMode: BotHostProjectMode, projectPaths: [String], level: BotGrantLevel?,
    promotedProject: Bool = false)
  case declined
  case expired
  case ended

  init?(json: JSONValue) {
    guard let decision = json["decision"]?.stringValue else { return nil }
    switch decision {
    case "allow_once", "allow_permanent":
      let mode = (json["projectMode"]?.stringValue).flatMap(BotHostProjectMode.init(rawValue:)) ?? .selectedProjects
      let paths: [String] = (try? (json["projectPaths"] ?? .array([])).decode()) ?? []
      let level = (json["level"]?.stringValue).flatMap(BotGrantLevel.init(rawValue:))
      let promotedProject = json["promotedProject"]?.boolValue == true
      self = .allowed(
        permanent: decision == "allow_permanent", projectMode: mode, projectPaths: paths, level: level,
        promotedProject: promotedProject)
    case "decline": self = .declined
    case "expired": self = .expired
    case "ended": self = .ended
    default: return nil
    }
  }
}

/// Just-in-time target authorization card (`kind: "bot_target_access"`).
public struct BotTargetAccessEntry: Decodable, Hashable, Sendable {
  public struct ProjectItem: Codable, Hashable, Sendable, Identifiable {
    public var path: String
    public var name: String
    public var id: String { path }

    public init(path: String, name: String) {
      self.path = path
      self.name = name
    }
  }

  public var id: String
  public var botId: String
  public var botName: String
  public var botHandle: String
  public var hostId: String?
  public var hostName: String
  public var platform: String
  public var online: Bool
  public var alreadyAuthorizedHost: Bool
  public var requestedProjectPath: String?
  public var requestedProjectName: String?
  public var requestedFolder: Bool?
  /// True when this card asks only to register an unregistered local folder as a sidebar project.
  public var registerProjectOnly: Bool
  public var availableProjects: [ProjectItem]
  public var existingProjects: [String]
  public var reason: String
  public var level: BotGrantLevel?
  /// Set when the card asks instead whether another Bot may be handed this job.
  public var handoff: BotHandoffAsk?
  public var expiresAt: Double
  public var outcome: BotTargetAccessOutcome?
  public var device: FromDevice?
  public var after: String?

  public var requestedLevel: BotGrantLevel { level ?? .read }

  /// True when this card represents an unregistered local folder eligible for "Add as project & allow".
  public var canPromoteLocalFolderToProject: Bool {
    requestedFolder == true && hostId == nil && !registerProjectOnly
  }

  private enum CodingKeys: String, CodingKey {
    case id, botId, botName, botHandle, hostId, hostName, platform, online
    case alreadyAuthorizedHost, requestedProjectPath, requestedProjectName, requestedFolder, registerProjectOnly
    case availableProjects, existingProjects, reason, level, handoff, expiresAt, outcome, device, after
  }

  public init(
    id: String, botId: String, botName: String, botHandle: String, hostId: String? = nil,
    hostName: String = "", platform: String = "darwin", online: Bool = true,
    alreadyAuthorizedHost: Bool = false, requestedProjectPath: String? = nil,
    requestedProjectName: String? = nil, requestedFolder: Bool? = nil,
    registerProjectOnly: Bool = false, availableProjects: [ProjectItem] = [],
    existingProjects: [String] = [], reason: String = "", level: BotGrantLevel? = nil,
    handoff: BotHandoffAsk? = nil,
    expiresAt: Double = 0, outcome: BotTargetAccessOutcome? = nil, device: FromDevice? = nil,
    after: String? = nil
  ) {
    self.id = id
    self.botId = botId
    self.botName = botName
    self.botHandle = botHandle
    self.hostId = hostId
    self.hostName = hostName
    self.platform = platform
    self.online = online
    self.alreadyAuthorizedHost = alreadyAuthorizedHost
    self.requestedProjectPath = requestedProjectPath
    self.requestedProjectName = requestedProjectName
    self.requestedFolder = requestedFolder
    self.registerProjectOnly = registerProjectOnly
    self.availableProjects = availableProjects
    self.existingProjects = existingProjects
    self.reason = reason
    self.level = level
    self.handoff = handoff
    self.expiresAt = expiresAt
    self.outcome = outcome
    self.device = device
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    botName = try c.decodeIfPresent(String.self, forKey: .botName) ?? ""
    botHandle = try c.decodeIfPresent(String.self, forKey: .botHandle) ?? ""
    hostId = try c.decodeIfPresent(String.self, forKey: .hostId)
    hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? ""
    platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? "darwin"
    online = try c.decodeIfPresent(Bool.self, forKey: .online) ?? true
    alreadyAuthorizedHost = try c.decodeIfPresent(Bool.self, forKey: .alreadyAuthorizedHost) ?? false
    requestedProjectPath = try c.decodeIfPresent(String.self, forKey: .requestedProjectPath)
    requestedProjectName = try c.decodeIfPresent(String.self, forKey: .requestedProjectName)
    requestedFolder = try c.decodeIfPresent(Bool.self, forKey: .requestedFolder)
    registerProjectOnly = try c.decodeIfPresent(Bool.self, forKey: .registerProjectOnly) ?? false
    availableProjects = try c.decodeIfPresent([ProjectItem].self, forKey: .availableProjects) ?? []
    existingProjects = try c.decodeIfPresent([String].self, forKey: .existingProjects) ?? []
    reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
    level = try c.decodeIfPresent(BotGrantLevel.self, forKey: .level)
    handoff = try? c.decodeIfPresent(BotHandoffAsk.self, forKey: .handoff)
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
    if let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null {
      outcome = BotTargetAccessOutcome(json: raw)
    }
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// 就地放行 SSH 服务器的决策枚举。
public enum BotSshAccessDecision: String, Codable, Hashable, Sendable {
  case decline
  case allowOnce = "allow_once"
  case allowPermanent = "allow_permanent"
}

/// 就地放行 SSH 服务器卡片的已决结果。
public enum BotSshAccessOutcome: Hashable, Sendable {
  case allowed(permanent: Bool, level: BotSshGrantLevel)
  case declined
  case expired
  case ended

  init?(json: JSONValue) {
    guard let decision = json["decision"]?.stringValue else { return nil }
    switch decision {
    case "allow_once", "allow_permanent":
      let level = (json["level"]?.stringValue).flatMap(BotSshGrantLevel.init(rawValue:)) ?? .read
      self = .allowed(permanent: decision == "allow_permanent", level: level)
    case "decline": self = .declined
    case "expired": self = .expired
    case "ended": self = .ended
    default: return nil
    }
  }
}

/// 会话内的就地放行 SSH 卡片（`kind: "bot_ssh_access"`）。
public struct BotSshAccessEntry: Decodable, Hashable, Sendable {
  public enum CurrentAccess: String, Codable, Hashable, Sendable {
    case none
    case read

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = CurrentAccess(rawValue: raw) ?? .none
    }
  }

  public var id: String
  public var botId: String
  public var botName: String
  public var serverId: String
  public var alias: String
  public var endpoint: String
  public var production: Bool
  public var current: CurrentAccess
  public var level: BotSshGrantLevel
  public var reason: String
  public var expiresAt: Double
  public var outcome: BotSshAccessOutcome?
  public var device: FromDevice?
  public var after: String?

  private enum CodingKeys: String, CodingKey {
    case id, botId, botName, serverId, alias, endpoint, production, current, level, reason, expiresAt
    case outcome, device, after
  }

  public init(
    id: String, botId: String, botName: String, serverId: String, alias: String, endpoint: String,
    production: Bool = false, current: CurrentAccess = .none, level: BotSshGrantLevel = .read,
    reason: String = "", expiresAt: Double = 0, outcome: BotSshAccessOutcome? = nil,
    device: FromDevice? = nil, after: String? = nil
  ) {
    self.id = id
    self.botId = botId
    self.botName = botName
    self.serverId = serverId
    self.alias = alias
    self.endpoint = endpoint
    self.production = production
    self.current = current
    self.level = level
    self.reason = reason
    self.expiresAt = expiresAt
    self.outcome = outcome
    self.device = device
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    botName = try c.decodeIfPresent(String.self, forKey: .botName) ?? ""
    serverId = try c.decodeIfPresent(String.self, forKey: .serverId) ?? ""
    alias = try c.decodeIfPresent(String.self, forKey: .alias) ?? ""
    endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
    production = try c.decodeIfPresent(Bool.self, forKey: .production) ?? false
    current = try c.decodeIfPresent(CurrentAccess.self, forKey: .current) ?? .none
    level = try c.decodeIfPresent(BotSshGrantLevel.self, forKey: .level) ?? .read
    reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
    expiresAt = try c.decodeIfPresent(Double.self, forKey: .expiresAt) ?? 0
    if let raw = try c.decodeIfPresent(JSONValue.self, forKey: .outcome), raw != .null {
      outcome = BotSshAccessOutcome(json: raw)
    }
    device = try c.decodeIfPresent(FromDevice.self, forKey: .device)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// 工作会话向 Bot 对话上报的待审批权限卡片（`kind: "bot_work_request"`）。
public struct BotWorkRequestEntry: Codable, Hashable, Sendable {
  public var id: String
  public var workSessionId: String
  public var workSessionTitle: String
  public var workAgentId: String
  public var workHostId: String?
  public var workHostName: String?
  public var toolTitle: String
  public var toolKind: ToolEntry.Kind
  public var locations: [ToolEntry.Location]
  public var rawInput: String?
  public var permission: PendingPermission?
  public var permissionResult: PermissionResult?
  public var reason: String?
  public var after: String?

  public var waits: Bool { permission != nil && permissionResult == nil }

  /// 将工作会话上报请求映射为标准 `ToolEntry`，以便直接复用原生权限、提问、计划与 MCP 表单组件。
  public var syntheticToolEntry: ToolEntry {
    let askedElicitation: AskedElicitation? =
      switch permission?.elicitation {
      case .form(let server, _, _): AskedElicitation(server: server, kind: "form", url: nil)
      case .url(let server, _, let url): AskedElicitation(server: server, kind: "url", url: url)
      default: nil
      }
    // Why the request came to this chat is not the work session's agent speaking.
    var asked = permission
    if let reason, !reason.isEmpty, reason != permission?.reason {
      asked?.reason = [permission?.reason, reason].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
    return ToolEntry(
      id: id,
      title: toolTitle,
      toolKind: toolKind,
      status: permission != nil ? .pending : .completed,
      content: [],
      locations: locations,
      permission: asked,
      permissionResult: permissionResult,
      rawInput: rawInput,
      rawInputDigest: nil,
      description: nil,
      label: nil,
      question: nil,
      planVersion: permission?.plan != nil ? 1 : nil,
      structured: nil,
      elicitation: askedElicitation
    )
  }

  public init(
    id: String, workSessionId: String, workSessionTitle: String = "", workAgentId: String = "claude-code",
    workHostId: String? = nil, workHostName: String? = nil, toolTitle: String = "",
    toolKind: ToolEntry.Kind = .other, locations: [ToolEntry.Location] = [], rawInput: String? = nil,
    permission: PendingPermission? = nil, permissionResult: PermissionResult? = nil,
    reason: String? = nil, after: String? = nil
  ) {
    self.id = id
    self.workSessionId = workSessionId
    self.workSessionTitle = workSessionTitle
    self.workAgentId = workAgentId
    self.workHostId = workHostId
    self.workHostName = workHostName
    self.toolTitle = toolTitle
    self.toolKind = toolKind
    self.locations = locations
    self.rawInput = rawInput
    self.permission = permission
    self.permissionResult = permissionResult
    self.reason = reason
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    workSessionId = try c.decodeIfPresent(String.self, forKey: .workSessionId) ?? ""
    workSessionTitle = try c.decodeIfPresent(String.self, forKey: .workSessionTitle) ?? ""
    workAgentId = try c.decodeIfPresent(String.self, forKey: .workAgentId) ?? "claude-code"
    workHostId = try c.decodeIfPresent(String.self, forKey: .workHostId)
    workHostName = try c.decodeIfPresent(String.self, forKey: .workHostName)
    toolTitle = try c.decodeIfPresent(String.self, forKey: .toolTitle) ?? ""
    toolKind = try c.decodeIfPresent(ToolEntry.Kind.self, forKey: .toolKind) ?? .other
    locations = try c.decodeIfPresent([ToolEntry.Location].self, forKey: .locations) ?? []
    rawInput = try c.decodeIfPresent(String.self, forKey: .rawInput)
    permission = try c.decodeIfPresent(PendingPermission.self, forKey: .permission)
    permissionResult = try c.decodeIfPresent(PermissionResult.self, forKey: .permissionResult)
    reason = try c.decodeIfPresent(String.self, forKey: .reason)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// 群聊回帖审核卡片或已发/已留事件行（`kind: "bot_channel_reply"`）。
public struct BotChannelReplyEntry: Codable, Hashable, Sendable {
  public struct Ask: Codable, Hashable, Sendable {
    public var senderLabel: String?
    public var text: String

    public init(senderLabel: String? = nil, text: String) {
      self.senderLabel = senderLabel
      self.text = text
    }
  }

  public enum State: String, Codable, Hashable, Sendable {
    case waiting
    case sent
    case kept
    case failed

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = State(rawValue: raw) ?? .waiting
    }
  }

  public enum SentBy: String, Codable, Hashable, Sendable {
    case auto
    case owner
  }

  public var id: String
  public var botId: String
  public var replyId: String
  public var channelKey: String
  public var channelTitle: String
  public var chatTitle: String?
  public var sendAs: String?
  public var ask: Ask?
  public var body: String
  public var state: State
  public var report: Bool?
  public var by: SentBy?
  public var tookMs: Double?
  public var at: Double?
  public var edited: Bool?
  public var error: String?
  public var after: String?

  public init(
    id: String, botId: String, replyId: String, channelKey: String, channelTitle: String = "",
    chatTitle: String? = nil, sendAs: String? = nil, ask: Ask? = nil, body: String = "",
    state: State = .waiting, report: Bool? = nil, by: SentBy? = nil, tookMs: Double? = nil,
    at: Double? = nil, edited: Bool? = nil, error: String? = nil, after: String? = nil
  ) {
    self.id = id
    self.botId = botId
    self.replyId = replyId
    self.channelKey = channelKey
    self.channelTitle = channelTitle
    self.chatTitle = chatTitle
    self.sendAs = sendAs
    self.ask = ask
    self.body = body
    self.state = state
    self.report = report
    self.by = by
    self.tookMs = tookMs
    self.at = at
    self.edited = edited
    self.error = error
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    replyId = try c.decodeIfPresent(String.self, forKey: .replyId) ?? ""
    channelKey = try c.decodeIfPresent(String.self, forKey: .channelKey) ?? ""
    channelTitle = try c.decodeIfPresent(String.self, forKey: .channelTitle) ?? ""
    chatTitle = try c.decodeIfPresent(String.self, forKey: .chatTitle)
    sendAs = try c.decodeIfPresent(String.self, forKey: .sendAs)
    ask = try c.decodeIfPresent(Ask.self, forKey: .ask)
    body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
    state = try c.decodeIfPresent(State.self, forKey: .state) ?? .waiting
    report = try c.decodeIfPresent(Bool.self, forKey: .report)
    by = try c.decodeIfPresent(SentBy.self, forKey: .by)
    tookMs = try c.decodeIfPresent(Double.self, forKey: .tookMs)
    at = try c.decodeIfPresent(Double.self, forKey: .at)
    edited = try c.decodeIfPresent(Bool.self, forKey: .edited)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// 派发回执条目中的单个任务快照。
public struct BotReceiptJob: Codable, Hashable, Sendable, Identifiable {
  public var requestId: String
  public var title: String
  public var agentId: String
  public var targetHostId: String?
  public var targetHostName: String
  public var projectPath: String
  public var projectName: String
  public var workspace: Bool?
  public var branch: String?
  public var level: BotGrantLevel?
  public var sessionId: String?
  public var status: BotRequestStatus
  public var waitsFor: String?

  public var id: String { requestId }

  public init(
    requestId: String, title: String, agentId: String = "claude-code",
    targetHostId: String? = nil, targetHostName: String = "",
    projectPath: String = "", projectName: String = "", workspace: Bool? = nil,
    branch: String? = nil, level: BotGrantLevel? = nil, sessionId: String? = nil,
    status: BotRequestStatus = .running, waitsFor: String? = nil
  ) {
    self.requestId = requestId
    self.title = title
    self.agentId = agentId
    self.targetHostId = targetHostId
    self.targetHostName = targetHostName
    self.projectPath = projectPath
    self.projectName = projectName
    self.workspace = workspace
    self.branch = branch
    self.level = level
    self.sessionId = sessionId
    self.status = status
    self.waitsFor = waitsFor
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    requestId = try c.decode(String.self, forKey: .requestId)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    agentId = try c.decodeIfPresent(String.self, forKey: .agentId) ?? "claude-code"
    targetHostId = try c.decodeIfPresent(String.self, forKey: .targetHostId)
    targetHostName = try c.decodeIfPresent(String.self, forKey: .targetHostName) ?? ""
    projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath) ?? ""
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? ""
    workspace = try c.decodeIfPresent(Bool.self, forKey: .workspace)
    branch = try c.decodeIfPresent(String.self, forKey: .branch)
    level = try c.decodeIfPresent(BotGrantLevel.self, forKey: .level)
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    status = try c.decodeIfPresent(BotRequestStatus.self, forKey: .status) ?? .queued
    waitsFor = try c.decodeIfPresent(String.self, forKey: .waitsFor)
  }
}

/// 轻回执卡片：Bot 派出一项或多项后台任务时显示在对话流中（`kind: "bot_receipt"`）。
public struct BotReceiptEntry: Codable, Hashable, Sendable {
  public var id: String
  public var botId: String
  public var jobs: [BotReceiptJob]
  public var after: String?

  public init(id: String, botId: String, jobs: [BotReceiptJob], after: String? = nil) {
    self.id = id
    self.botId = botId
    self.jobs = jobs
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    jobs = try c.decodeIfPresent([BotReceiptJob].self, forKey: .jobs) ?? []
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// 主对话仅主人可见的外部触发通知条目（`kind: "bot_notice"`）。
public struct BotNoticeEntry: Codable, Hashable, Sendable {
  public var id: String
  public var botId: String
  public var requestId: String
  public var sourceKind: BotRequestSourceKind
  public var sourceLabel: String
  public var channelKey: String?
  public var senderLabel: String?
  public var asked: String
  public var externalUrl: String?
  public var job: BotReceiptJob
  public var after: String?

  public init(
    id: String, botId: String, requestId: String, sourceKind: BotRequestSourceKind,
    sourceLabel: String, channelKey: String? = nil, senderLabel: String? = nil,
    asked: String = "", externalUrl: String? = nil, job: BotReceiptJob, after: String? = nil
  ) {
    self.id = id
    self.botId = botId
    self.requestId = requestId
    self.sourceKind = sourceKind
    self.sourceLabel = sourceLabel
    self.channelKey = channelKey
    self.senderLabel = senderLabel
    self.asked = asked
    self.externalUrl = externalUrl
    self.job = job
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
    sourceKind = try c.decodeIfPresent(BotRequestSourceKind.self, forKey: .sourceKind) ?? .channel
    sourceLabel = try c.decodeIfPresent(String.self, forKey: .sourceLabel) ?? ""
    channelKey = try c.decodeIfPresent(String.self, forKey: .channelKey)
    senderLabel = try c.decodeIfPresent(String.self, forKey: .senderLabel)
    asked = try c.decodeIfPresent(String.self, forKey: .asked) ?? ""
    externalUrl = try c.decodeIfPresent(String.self, forKey: .externalUrl)
    job = try c.decode(BotReceiptJob.self, forKey: .job)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// 暂停/恢复状态事件行（`kind: "bot_event"`）。
public struct BotEventEntry: Codable, Hashable, Sendable {
  public enum EventKind: String, Codable, Hashable, Sendable {
    case paused
    case resumed

    public init(from decoder: any Decoder) throws {
      let raw = try decoder.singleValueContainer().decode(String.self)
      self = EventKind(rawValue: raw) ?? .paused
    }
  }

  public var id: String
  public var botId: String
  public var botName: String
  public var event: EventKind
  public var at: Double
  public var after: String?

  public init(id: String, botId: String, botName: String, event: EventKind, at: Double = 0, after: String? = nil) {
    self.id = id
    self.botId = botId
    self.botName = botName
    self.event = event
    self.at = at
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    botName = try c.decodeIfPresent(String.self, forKey: .botName) ?? ""
    event = try c.decodeIfPresent(EventKind.self, forKey: .event) ?? .paused
    at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}

/// 代码交付卡片条目（`kind: "bot_delivery"`）。
public struct BotDeliveryEntry: Codable, Hashable, Sendable {
  public var id: String
  public var botId: String
  public var requestId: String
  public var title: String
  public var projectName: String
  public var projectPath: String
  public var targetHostId: String?
  public var branch: String?
  public var sessionId: String?
  public var delivery: BotDelivery
  public var after: String?

  public init(
    id: String, botId: String, requestId: String, title: String, projectName: String,
    projectPath: String = "", targetHostId: String? = nil, branch: String? = nil,
    sessionId: String? = nil, delivery: BotDelivery, after: String? = nil
  ) {
    self.id = id
    self.botId = botId
    self.requestId = requestId
    self.title = title
    self.projectName = projectName
    self.projectPath = projectPath
    self.targetHostId = targetHostId
    self.branch = branch
    self.sessionId = sessionId
    self.delivery = delivery
    self.after = after
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    botId = try c.decodeIfPresent(String.self, forKey: .botId) ?? ""
    requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? ""
    projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath) ?? ""
    targetHostId = try c.decodeIfPresent(String.self, forKey: .targetHostId)
    branch = try c.decodeIfPresent(String.self, forKey: .branch)
    sessionId = try c.decodeIfPresent(String.self, forKey: .sessionId)
    delivery = try c.decode(BotDelivery.self, forKey: .delivery)
    after = try c.decodeIfPresent(String.self, forKey: .after)
  }
}
