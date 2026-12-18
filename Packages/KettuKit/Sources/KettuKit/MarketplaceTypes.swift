import Foundation

// The Marketplace of a host, as its agent host and settings speak it (`src/shared/marketplace.ts`):
// the MCP servers its catalog lists and the ones Kettu keeps on the host, and the skills. Keys
// never travel in these shapes.

/// The agents a server or skill goes to: every one, agents added later too, or the ones named.
public enum MarketAgents: Hashable, Sendable, Codable {
  case all
  case some([String])

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let ids = try? container.decode([String].self) {
      self = .some(ids)
    } else {
      self = .all
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .all: try container.encode("all")
    case .some(let ids): try container.encode(ids)
    }
  }

  public func includes(_ agentId: String) -> Bool {
    switch self {
    case .all: true
    case .some(let ids): ids.contains(agentId)
    }
  }
}

/// A header or environment variable a server asks the user for when it is installed.
public struct McpInput: Hashable, Sendable {
  public var name: String
  /// Shown as a password and never sent back.
  public var secret: Bool
  public var required: Bool
  public var description: String?
  /// Sent before the value, such as `Bearer `.
  public var prefix: String?
}

/// How an agent reaches a server: a URL, or a program it starts. Kept as the host sent it, so a
/// server written back keeps every field this version does not read.
public struct McpSpec: Hashable, Sendable, Codable {
  public let json: JSONValue

  public init(json: JSONValue) { self.json = json }

  public init(from decoder: any Decoder) throws {
    json = try JSONValue(from: decoder)
  }

  public func encode(to encoder: any Encoder) throws { try json.encode(to: encoder) }

  public var isRemote: Bool { json["type"]?.stringValue == "http" }
  public var url: String? { isRemote ? json["url"]?.stringValue : nil }
  /// `streamable-http` or `sse`.
  public var transport: String? { json["transport"]?.stringValue }
  /// `browser` or `device`, for a server that signs in with OAuth.
  public var oauthFlow: String? { isRemote ? json["oauth"]?["flow"]?.stringValue : nil }

  /// The command line or URL it runs, without any value the user fills in.
  public var runs: String {
    if let url { return url }
    let args = json["args"].flatMap { value -> [String]? in
      if case .array(let items) = value { return items.compactMap(\.stringValue) }
      return nil
    }
    return ([json["command"]?.stringValue ?? ""] + (args ?? [])).joined(separator: " ")
  }

  /// The inputs it asks for, in order.
  public var inputs: [McpInput] {
    guard case .array(let values)? = isRemote ? json["headers"] : json["env"] else { return [] }
    return values.compactMap { value in
      guard value["input"] == .bool(true), let name = value["name"]?.stringValue else { return nil }
      return McpInput(
        name: name, secret: value["secret"] == .bool(true), required: value["required"] == .bool(true),
        description: value["description"]?.stringValue, prefix: value["prefix"]?.stringValue)
    }
  }

  /// 同源 MCP 服务指纹，用于在 Discover 与已安装库之间按目标地址或启动命令去重识别。
  public var fingerprint: String? {
    McpFingerprint.of(self)
  }
}

/// MCP 同源端点指纹计算工具，与宿主侧 `src/shared/mcp-fingerprint.ts` 规则保持一致。
public enum McpFingerprint {
  /// 根据远程 URL 计算标准化指纹。
  public static func remote(url raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalized = normalizeRemoteURL(trimmed) ?? trimmed
    return encode(["remote", normalized])
  }

  /// 根据本地 stdio 命令与参数计算标准化指纹。
  public static func stdio(command: String, args: [String]) -> String {
    let npxPackage = #/^((?:@[a-z0-9][a-z0-9._-]*\/)?[a-z0-9][a-z0-9._-]*)(?:@[^/\\\s]+)?$/#.ignoresCase()
    if command == "npx", args.count >= 2, args[0] == "-y" || args[0] == "--yes",
      let match = args[1].wholeMatch(of: npxPackage)
    {
      let pkg = String(match.output.1)
      return encode(["npx", pkg] + Array(args.dropFirst(2)))
    }
    return encode(["stdio", command] + args)
  }

  /// 从 `McpSpec` 抽取端点信息并计算指纹；缺少必要字段时返回 `nil`。
  public static func of(_ spec: McpSpec) -> String? {
    let kind = spec.json["type"]?.stringValue
    if kind == "http" || kind == "sse" {
      guard let url = spec.json["url"]?.stringValue,
        !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { return nil }
      return remote(url: url)
    }
    guard let command = spec.json["command"]?.stringValue, !command.isEmpty else { return nil }
    let args: [String]
    if case .array(let items)? = spec.json["args"] {
      args = items.compactMap(\.stringValue)
    } else {
      args = []
    }
    return stdio(command: command, args: args)
  }

  private static func normalizeRemoteURL(_ raw: String) -> String? {
    guard var components = URLComponents(string: raw),
      let scheme = components.scheme?.lowercased(), !scheme.isEmpty,
      let host = components.host?.lowercased(), !host.isEmpty
    else { return nil }
    components.scheme = scheme
    components.host = host
    components.fragment = nil
    if (scheme == "https" && components.port == 443) || (scheme == "http" && components.port == 80) {
      components.port = nil
    }
    var path = components.percentEncodedPath
    if path.hasSuffix("/") {
      path.removeLast()
    }
    components.percentEncodedPath = path
    return components.string
  }

  private static func encode(_ parts: [String]) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    guard let data = try? encoder.encode(parts), let text = String(data: data, encoding: .utf8) else {
      return parts.joined(separator: "\u{0}")
    }
    return text
  }
}

/// Where a server Kettu keeps stands with its sign-in.
public enum MarketConnection: Hashable, Sendable, Codable {
  case connected(account: String?)
  /// Never connected, or disconnected by the user.
  case disconnected
  /// The token expired and could not be renewed.
  case needsReconnect(reason: String)
  case error(message: String)

  private enum Keys: String, CodingKey { case state, account, reason, message }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .state) {
    case "connected": self = .connected(account: try c.decodeIfPresent(String.self, forKey: .account))
    case "needs-reconnect": self = .needsReconnect(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
    case "error": self = .error(message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
    default: self = .disconnected
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .connected(let account):
      try c.encode("connected", forKey: .state)
      try c.encode(account, forKey: .account)
    case .disconnected: try c.encode("disconnected", forKey: .state)
    case .needsReconnect(let reason):
      try c.encode("needs-reconnect", forKey: .state)
      try c.encode(reason, forKey: .reason)
    case .error(let message):
      try c.encode("error", forKey: .state)
      try c.encode(message, forKey: .message)
    }
  }
}

/// 发起 OAuth 连接后的启动结果：宿主机浏览器授权页、设备验证码或免登录直连。
public enum ConnectStart: Hashable, Sendable, Decodable {
  case browser(loginId: String, url: String, openedOnHost: Bool? = nil)
  /// `expiresAt` 为 Unix 毫秒时间戳。
  case device(loginId: String, userCode: String, verificationUri: String, expiresAt: Double)
  /// 服务器无需登录，已直接连通。
  case open(loginId: String)

  private enum Keys: String, CodingKey {
    case loginId, kind, url, openedOnHost, userCode, verificationUri, expiresAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let loginId = try c.decode(String.self, forKey: .loginId)
    switch try c.decode(String.self, forKey: .kind) {
    case "browser":
      self = .browser(
        loginId: loginId,
        url: try c.decode(String.self, forKey: .url),
        openedOnHost: try c.decodeIfPresent(Bool.self, forKey: .openedOnHost))
    case "device":
      self = .device(
        loginId: loginId, userCode: try c.decode(String.self, forKey: .userCode),
        verificationUri: try c.decode(String.self, forKey: .verificationUri),
        expiresAt: try c.decode(Double.self, forKey: .expiresAt))
    default: self = .open(loginId: loginId)
    }
  }

  public var loginId: String {
    switch self {
    case .browser(let id, _, _), .device(let id, _, _, _), .open(let id): id
    }
  }
}

/// 调用 `market.openConnect` 在宿主机重新打开浏览器授权页的返回结果。
public struct MarketOpenConnectResult: Hashable, Sendable, Codable {
  public var opened: Bool

  public init(opened: Bool) {
    self.opened = opened
  }
}

/// 远程浏览器 OAuth 等待页的域名提取与降级判断辅助逻辑。
public enum MarketOAuthBrowserState {
  /// 从 OAuth 授权地址中提取用于展示的简洁域名（去掉常见 `www.` 前缀），无法解析时返回 `nil`。
  public static func displayDomain(for urlString: String) -> String? {
    guard let url = URL(string: urlString), let rawHost = url.host(), !rawHost.isEmpty else { return nil }
    let lowered = rawHost.lowercased()
    if lowered.hasPrefix("www."), lowered.count > 4 {
      return String(lowered.dropFirst(4))
    }
    return lowered
  }

  /// 判断调用 `market.openConnect` 后是否应降级为复制登录链接。
  public static func shouldFallbackToCopyLink(opened: Bool?, error: (any Error)?) -> Bool {
    if opened == false { return true }
    if let requestError = error as? HostRequestError {
      return requestError.unknownMethod
    }
    return error != nil
  }
}

/// A server Kettu keeps, in the host settings' `marketplace.mcp`.
public struct MarketServer: Hashable, Sendable, Codable, Identifiable {
  /// The registry's name, or `manual:<uuid>`.
  public var id: String
  /// What agents call it.
  public var name: String
  public var title: String
  /// `registry` or `manual`.
  public var source: String
  public var version: String?
  public var spec: McpSpec
  public var agents: MarketAgents
  public var on: Bool
  /// 单个服务器是否同步到已接管的终端/外部应用配置；缺省或 `true` 跟随全局接管状态，`false` 仅排除此服务器。
  public var terminal: Bool?
  /// 当前版本未显式建模的字段（运行设置、关闭的工具、项目范围、导入来源及未来扩展键），原样保留确保往返无损。
  public var rest: JSONObject

  public init(
    id: String, name: String, title: String, source: String, version: String?, spec: McpSpec, agents: MarketAgents,
    on: Bool, terminal: Bool? = nil, rest: JSONObject = [:]
  ) {
    self.id = id
    self.name = name
    self.title = title
    self.source = source
    self.version = version
    self.spec = spec
    self.agents = agents
    self.on = on
    self.terminal = terminal
    self.rest = rest
  }

  private static let modeled: Set<String> = [
    "id", "name", "title", "source", "version", "spec", "agents", "on", "terminal",
  ]

  public init(from decoder: any Decoder) throws {
    let all = try JSONValue(from: decoder)
    guard let object = all.objectValue else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a server"))
    }
    func field<T: Decodable>(_ key: String) throws -> T { try (object[key] ?? .null).decode() }
    id = try field("id")
    name = try field("name")
    title = try field("title")
    source = try field("source")
    version = try field("version")
    spec = try field("spec")
    agents = try field("agents")
    on = try field("on")
    terminal = try field("terminal")
    rest = object.filter { !Self.modeled.contains($0.key) }
  }

  // 宿主协议要求保留 `version: null`，而 `terminal` 为 `nil` 时必须省略该键以免触发严格布尔校验失败。
  public func encode(to encoder: any Encoder) throws {
    var object = rest
    object["id"] = .string(id)
    object["name"] = .string(name)
    object["title"] = .string(title)
    object["source"] = .string(source)
    object["version"] = version.map(JSONValue.string) ?? .null
    object["spec"] = spec.json
    object["agents"] = try JSONValue(encoding: agents)
    object["on"] = .bool(on)
    if let terminal {
      object["terminal"] = .bool(terminal)
    }
    try JSONValue.object(object).encode(to: encoder)
  }

  /// The name agents call a registry server by, as the desktop gives it: the last part of its
  /// registry name without the words every server has, unique among `kept` and never `kettu`.
  public static func name(for id: String, kept: [MarketServer]) -> String {
    let last = id.split(separator: "/").last.map(String.init) ?? id
    func plain(_ text: String) -> String {
      var out = text.lowercased().replacing(/[^a-z0-9_-]+/, with: "-")
      out = out.replacing(/-{2,}/, with: "-")
      return out.replacing(/^[^a-z0-9]+|[-_]+$/, with: "")
    }
    let trimmed = last.replacing(/(?i)^mcp[-_]?(server)?[-_]?|[-_]?mcp([-_]?server)?$/, with: "")
    let short = plain(trimmed)
    let base = String((short.isEmpty ? plain(last) : short).prefix(40))
    let valid = base.wholeMatch(of: /[a-z0-9][a-z0-9_-]{0,47}/) != nil
    let taken = Set(kept.map(\.name) + ["kettu"])
    let start = valid ? base : "server"
    guard taken.contains(start) else { return start }
    var n = 2
    while taken.contains("\(start)-\(n)") { n += 1 }
    return "\(start)-\(n)"
  }
}

/// One server of the catalog, with the spec Kettu would install.
public struct CatalogServer: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var title: String
  public var publisher: String
  /// Published by the maker of the service.
  public var official: Bool
  public var description: String
  public var version: String
  public var updated: String?
  public var repository: String?
  public var website: String?
  /// A mark the app ships for this server.
  public var brand: String?
  public var spec: McpSpec
  /// 目录扩展元数据（兼容旧宿主缺失返回）。
  public var category: String?
  public var tags: [String]?
  public var locales: MarketLocales?
  public var runtimeTier: String?

  private enum Keys: String, CodingKey {
    case id, title, publisher, official, description, version, updated, repository, website, brand, spec
    case category, tags, locales, runtimeTier
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decode(String.self, forKey: .title)
    publisher = try c.decode(String.self, forKey: .publisher)
    official = try c.decode(Bool.self, forKey: .official)
    description = try c.decode(String.self, forKey: .description)
    version = try c.decode(String.self, forKey: .version)
    updated = try c.decodeIfPresent(String.self, forKey: .updated)
    repository = try c.decodeIfPresent(String.self, forKey: .repository)
    website = try c.decodeIfPresent(String.self, forKey: .website)
    brand = try c.decodeIfPresent(String.self, forKey: .brand)
    spec = try c.decode(McpSpec.self, forKey: .spec)
    category = try c.decodeIfPresent(String.self, forKey: .category)
    tags = try c.decodeIfPresent([String].self, forKey: .tags)
    locales = try? c.decodeIfPresent(MarketLocales.self, forKey: .locales)
    runtimeTier = MarketIconDecoder.decodeRuntimeTier(from: c, forKey: .runtimeTier)
  }

  /// 按当前语言偏好返回展示标题。
  public func shownTitle(locale: String = Locale.preferredLanguages.first ?? "en") -> String {
    locales?.localizedName(locale: locale) ?? title
  }

  /// 按当前语言偏好返回展示简介。
  public func shownDescription(locale: String = Locale.preferredLanguages.first ?? "en") -> String {
    locales?.localizedDescription(locale: locale) ?? description
  }
}

public struct CatalogSection: Hashable, Sendable, Codable, Identifiable {
  /// featured, development, data, productivity or design.
  public var id: String
  public var items: [CatalogServer]
}

public struct MarketCatalog: Hashable, Sendable, Codable {
  public var sections: [CatalogSection]
  /// When the registry last answered, in Unix milliseconds.
  public var fetchedAt: Double?
  /// Why the last read failed; the sections then come from the cache.
  public var error: String?
}

public struct MarketSearch: Hashable, Sendable, Codable {
  public var query: String
  public var items: [CatalogServer]
  public var error: String?
}

/// A skill Kettu keeps, in the host settings' `marketplace.skills`; its files live on the host.
public struct MarketSkill: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var name: String
  public var description: String
  /// `catalog`, `github`, `local` or `kettu`.
  public var source: String
  public var origin: String
  public var version: String?
  public var agents: MarketAgents
  public var on: Bool

  private enum Keys: String, CodingKey { case id, name, description, source, origin, version, agents, on }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(id, forKey: .id)
    try c.encode(name, forKey: .name)
    try c.encode(description, forKey: .description)
    try c.encode(source, forKey: .source)
    try c.encode(origin, forKey: .origin)
    try c.encode(version, forKey: .version)
    try c.encode(agents, forKey: .agents)
    try c.encode(on, forKey: .on)
  }
}

/// A skill the catalog lists.
public struct CatalogSkill: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var name: String
  public var description: String
  public var publisher: String
  public var official: Bool
  public var repository: String
  public var path: String
  public var version: String?
  /// 信任级别与扩展元数据（兼容旧宿主缺失返回）。
  public var trust: String?
  public var license: String?
  public var allowedTools: [String]?
  public var category: String?
  public var tags: [String]?
  public var locales: MarketLocales?
  public var runtimeTier: String?

  private enum Keys: String, CodingKey {
    case id, name, description, publisher, official, repository, path, version
    case trust, license, allowedTools, category, tags, locales, runtimeTier
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    description = try c.decode(String.self, forKey: .description)
    publisher = try c.decode(String.self, forKey: .publisher)
    official = try c.decode(Bool.self, forKey: .official)
    repository = try c.decode(String.self, forKey: .repository)
    path = try c.decode(String.self, forKey: .path)
    version = try c.decodeIfPresent(String.self, forKey: .version)
    trust = try c.decodeIfPresent(String.self, forKey: .trust)
    license = try c.decodeIfPresent(String.self, forKey: .license)
    allowedTools = try c.decodeIfPresent([String].self, forKey: .allowedTools)
    category = try c.decodeIfPresent(String.self, forKey: .category)
    tags = try c.decodeIfPresent([String].self, forKey: .tags)
    locales = try? c.decodeIfPresent(MarketLocales.self, forKey: .locales)
    runtimeTier = MarketIconDecoder.decodeRuntimeTier(from: c, forKey: .runtimeTier)
  }

  /// 是否为官方信任来源。
  public var isOfficial: Bool { official || trust == "official" }
  /// 是否为已验证来源。
  public var isVerified: Bool { trust == "verified" }

  /// 按当前语言偏好返回展示名称。
  public func shownName(locale: String = Locale.preferredLanguages.first ?? "en") -> String {
    locales?.localizedName(locale: locale) ?? name
  }

  /// 按当前语言偏好返回展示简介。
  public func shownDescription(locale: String = Locale.preferredLanguages.first ?? "en") -> String {
    locales?.localizedDescription(locale: locale) ?? description
  }
}

/// A skill an agent keeps itself, read only.
public struct AgentOwnSkill: Hashable, Sendable, Codable {
  public var agentId: String
  public var name: String
  public var description: String
  public var path: String
  public var enabled: Bool
  /// The plugin it came with.
  public var plugin: String?
}

/// A repository of the skills catalog, as the host last read it.
public struct SkillRepository: Hashable, Sendable, Codable, Identifiable {
  /// `<owner>/<repo>`.
  public var id: String
  public var publisher: String
  /// `official`, `verified` or `community`.
  public var trust: String
  public var url: String
  /// Whether the host has a copy.
  public var read: Bool
  /// Why the last read failed; the skills then come from the copy before.
  public var error: String?
  public var stale: Bool?
}

/// One repository of the catalog, read on its own.
public struct MarketSkillRepository: Hashable, Sendable, Codable {
  public var repository: SkillRepository
  public var skills: [CatalogSkill]
}

public struct MarketSkills: Hashable, Sendable, Codable {
  public var catalog: [CatalogSkill]
  public var own: [AgentOwnSkill]
  public var error: String?
  /// Kettu's own skills, handed with its server; nil from a host older than them.
  public var builtIn: [BuiltInSkill]?
  /// 目录是否来自过期缓存。
  public var stale: Bool?
  /// Skills 目录关联的仓库状态。
  public var repositories: [SkillRepository]?
}

/// One of Kettu's own skills, `kettu-*`.
public struct BuiltInSkill: Hashable, Sendable, Codable, Identifiable {
  public var id: String { name }
  public var name: String
  public var description: String
  public var enabled: Bool?
  public var on: Bool?
  /// Built-in MCP capability group that owns this skill, if any.
  public var group: String?
  /// True when the owning built-in MCP capability group is turned off.
  public var disabledByGroup: Bool?

  public var isEnabled: Bool { (disabledByGroup != true) && (enabled ?? on ?? true) }
}

/// A single file entry inside a skill folder.
public struct SkillFileEntry: Hashable, Sendable, Codable, Identifiable {
  public var id: String { path }
  public var path: String
  public var size: Int
}

/// A skill's `SKILL.md` contents and file list returned by `market.skillFiles`.
public struct SkillFilesResult: Hashable, Sendable, Codable {
  public var name: String
  public var description: String
  public var skillMd: String
  public var files: [SkillFileEntry]
  public var truncated: Bool?
}

/// Upstream update status for one installed skill.
public struct SkillUpdateInfo: Hashable, Sendable, Codable, Identifiable {
  public var id: String
  public var current: String?
  public var latest: String?
  public var hasUpdate: Bool
  public var error: String?
}

/// Batch update check response for installed skills.
public struct SkillUpdatesResult: Hashable, Sendable, Codable {
  public var updates: [String: SkillUpdateInfo]
}

/// Conflict resolution strategy when importing an external agent skill into Kettu.
public enum ExternalSkillConflictStrategy: String, Hashable, Sendable, Codable {
  case check, replace, rename
}

/// Existing managed skill summary returned when an external import collides by name.
public struct ExternalSkillExisting: Hashable, Sendable, Codable {
  public var id: String
  public var name: String
  public var description: String
  public var origin: String
  public var skillMd: String
}

/// Incoming external skill summary returned when an import collides by name.
public struct ExternalSkillIncoming: Hashable, Sendable, Codable {
  public var name: String
  public var description: String
  public var path: String
  public var skillMd: String
}

/// Result of importing an external agent skill via `market.importExternalSkill`.
public enum ExternalSkillImportResult: Hashable, Sendable, Decodable {
  case imported(skill: MarketSkill, replacedId: String?)
  case conflict(existing: ExternalSkillExisting, incoming: ExternalSkillIncoming)

  private enum Keys: String, CodingKey { case status, skill, replacedId, existing, incoming }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .status) {
    case "conflict":
      self = .conflict(
        existing: try c.decode(ExternalSkillExisting.self, forKey: .existing),
        incoming: try c.decode(ExternalSkillIncoming.self, forKey: .incoming))
    default:
      self = .imported(
        skill: try c.decode(MarketSkill.self, forKey: .skill),
        replacedId: try c.decodeIfPresent(String.self, forKey: .replacedId))
    }
  }
}

/// Full built-in skill record including `SKILL.md` contents and file list.
public struct BuiltinSkillInfo: Hashable, Sendable, Codable, Identifiable {
  public var id: String { name }
  public var name: String
  public var description: String
  public var enabled: Bool
  public var group: String?
  public var disabledByGroup: Bool?
  public var skillMd: String
  public var files: [SkillFileEntry]
}

/// Response from `market.builtinSkills`.
public struct BuiltinSkillsResult: Hashable, Sendable, Codable {
  public var skills: [BuiltinSkillInfo]
}

/// Where a skill to add comes from.
public enum SkillSource: Hashable, Sendable {
  case catalog(id: String)
  /// A repository or one folder in it, on github.com.
  case github(url: String)
  /// A folder on the host with a SKILL.md.
  case local(path: String)
  /// A listing of the Kettu Marketplace, at its current version.
  case kettu(id: String)

  var json: JSONValue {
    switch self {
    case .catalog(let id): ["kind": "catalog", "id": .string(id)]
    case .github(let url): ["kind": "github", "url": .string(url)]
    case .local(let path): ["kind": "local", "path": .string(path)]
    case .kettu(let id): ["kind": "kettu", "id": .string(id)]
    }
  }
}

/// Kettu's own server, and where each agent keeps servers of its own.
public struct McpStatus: Hashable, Sendable, Codable {
  public struct Server: Hashable, Sendable, Codable {
    public struct Tool: Hashable, Sendable, Codable {
      public var name: String
      public var description: String
    }

    public var name: String
    public var title: String
    public var builtIn: Bool
    public var running: Bool
    public var error: String?
    public var tools: [Tool]
  }

  public struct Place: Hashable, Sendable, Codable {
    public var agentId: String
    public var path: String
    public var exists: Bool
    public var project: String
    public var listCommand: String?
  }

  public var servers: [Server]
  public var places: [Place]
}

/// 宿主机设置中保存的 `marketplace` 配置段。
public struct MarketSettings: Hashable, Sendable, Codable {
  public var mcp: [MarketServer]
  public var skills: [MarketSkill]
  /// 被用户关闭的 Kettu 内置 Skill 名称列表（与桌面端 `settings-schema.ts` 的 `disabledBuiltinSkills` 保持一致）。
  public var disabledBuiltinSkills: [String]?

  public init(mcp: [MarketServer] = [], skills: [MarketSkill] = [], disabledBuiltinSkills: [String]? = nil) {
    self.mcp = mcp
    self.skills = skills
    self.disabledBuiltinSkills = disabledBuiltinSkills
  }

  private enum CodingKeys: String, CodingKey {
    case mcp, skills, disabledBuiltinSkills, builtInSkillsOff
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    mcp = try container.decode([MarketServer].self, forKey: .mcp)
    skills = try container.decode([MarketSkill].self, forKey: .skills)
    disabledBuiltinSkills =
      try container.decodeIfPresent([String].self, forKey: .disabledBuiltinSkills)
      ?? container.decodeIfPresent([String].self, forKey: .builtInSkillsOff)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(mcp, forKey: .mcp)
    try container.encode(skills, forKey: .skills)
    try container.encodeIfPresent(disabledBuiltinSkills, forKey: .disabledBuiltinSkills)
  }
}

/// A server's sign-in changed; `loginId` and `error` close a Connect that started it.
public struct MarketConnectionChange: Hashable, Sendable, Decodable {
  public var serverId: String
  public var connection: MarketConnection
  public var loginId: String?
  public var error: String?

  /// The change in a host's event, or nil for another kind.
  public init?(event: JSONValue) {
    guard event["type"]?.stringValue == "market.connectionChanged",
      let change = try? event.decode(as: MarketConnectionChange.self)
    else { return nil }
    self = change
  }
}
