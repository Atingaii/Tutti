import Foundation

// Kettu's memory as a host keeps it (`src/shared/memory.ts`): what agents learned about the user
// and each project, in two layers, kept per host. Field names match the host's JSON.

/// Memory storage layer: global (shared across sessions), per-project, or per-Bot.
public enum MemoryLayer: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
  case global
  case project
  case bot

  public var id: String { rawValue }
}

/// 记忆条目所在的层级：全局（所有会话共享）、单个项目路径或单个 Bot 专属记忆。
public enum MemoryScope: Hashable, Sendable {
  case global
  case project(String)
  case bot(String)

  /// Which memory layer this scope belongs to.
  public var layer: MemoryLayer {
    switch self {
    case .global: .global
    case .project: .project
    case .bot: .bot
    }
  }

  /// 项目路径；全局或 Bot 记忆时为 nil。
  public var project: String? {
    if case .project(let path) = self { path } else { nil }
  }

  /// Bot ID；仅 Bot 专属记忆层有效。
  public var botId: String? {
    if case .bot(let id) = self { id } else { nil }
  }

  var json: JSONValue {
    switch self {
    case .global: ["layer": "global"]
    case .project(let path): ["layer": "project", "project": .string(path)]
    case .bot(let botId): ["layer": "bot", "botId": .string(botId)]
    }
  }
}

/// Declared feature flags of a memory backend.
public struct PluginMemoryCapabilities: Codable, Hashable, Sendable {
  public var semanticSearch: Bool
  public var write: Bool
  public var update: Bool
  public var delete: Bool
  public var sessionContext: Bool

  /// Capabilities of Kettu's built-in local Markdown memory backend.
  public static let builtin = PluginMemoryCapabilities(
    semanticSearch: false, write: true, update: true, delete: true, sessionContext: true)

  /// Conservative fallback capabilities when an external backend omits capability metadata.
  public static let readOnlyDefault = PluginMemoryCapabilities(
    semanticSearch: false, write: false, update: false, delete: false, sessionContext: false)

  public init(
    semanticSearch: Bool = false, write: Bool = true, update: Bool = true, delete: Bool = true,
    sessionContext: Bool = true
  ) {
    self.semanticSearch = semanticSearch
    self.write = write
    self.update = update
    self.delete = delete
    self.sessionContext = sessionContext
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    semanticSearch = try c.decodeIfPresent(Bool.self, forKey: .semanticSearch) ?? false
    write = try c.decodeIfPresent(Bool.self, forKey: .write) ?? false
    update = try c.decodeIfPresent(Bool.self, forKey: .update) ?? false
    delete = try c.decodeIfPresent(Bool.self, forKey: .delete) ?? false
    sessionContext = try c.decodeIfPresent(Bool.self, forKey: .sessionContext) ?? false
  }
}

/// Manifest declaration of a plugin's pluggable memory storage backend.
public struct PluginMemoryBackendDecl: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var title: [String: String]
  public var description: [String: String]?
  public var layers: [MemoryLayer]
  public var capabilities: PluginMemoryCapabilities

  public init(
    id: String, title: [String: String], description: [String: String]? = nil, layers: [MemoryLayer],
    capabilities: PluginMemoryCapabilities
  ) {
    self.id = id
    self.title = title
    self.description = description
    self.layers = layers
    self.capabilities = capabilities
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decodeIfPresent([String: String].self, forKey: .title) ?? [:]
    description = try c.decodeIfPresent([String: String].self, forKey: .description)
    let rawLayers = try c.decodeIfPresent([String].self, forKey: .layers) ?? []
    layers = rawLayers.compactMap(MemoryLayer.init(rawValue:))
    capabilities = try c.decodeIfPresent(PluginMemoryCapabilities.self, forKey: .capabilities) ?? .readOnlyDefault
  }

  public func shownTitle(locale: String) -> String { PluginText.pick(title, own: id, locale: locale) }

  public func shownDescription(locale: String) -> String? {
    guard let description else { return nil }
    let text = PluginText.pick(description, own: "", locale: locale)
    return text.isEmpty ? nil : text
  }
}

/// Summary of an installed plugin declaring a `memoryBackend`, returned in `MemoryOverview.availableBackends`.
public struct PluginMemoryBackendInfo: Codable, Hashable, Sendable, Identifiable {
  /// Full normalized backend ID (`"plugin:<pluginId>:<backendId>"`).
  public var id: String
  public var pluginId: String
  /// Short manifest backend ID (e.g. `"mem0"`).
  public var backendId: String
  /// Localized display name resolved by the host.
  public var name: String
  public var description: String?
  public var layers: [MemoryLayer]
  public var capabilities: PluginMemoryCapabilities
  /// `"ready" | "needs_setup" | "disabled" | "error"`.
  public var state: String
  public var statusText: String?

  public var isReady: Bool { state == "ready" }

  public init(
    id: String, pluginId: String, backendId: String, name: String, description: String? = nil,
    layers: [MemoryLayer], capabilities: PluginMemoryCapabilities, state: String, statusText: String? = nil
  ) {
    self.id = id
    self.pluginId = pluginId
    self.backendId = backendId
    self.name = name
    self.description = description
    self.layers = layers
    self.capabilities = capabilities
    self.state = state
    self.statusText = statusText
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    pluginId = try c.decode(String.self, forKey: .pluginId)
    backendId = try c.decode(String.self, forKey: .backendId)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? backendId
    description = try c.decodeIfPresent(String.self, forKey: .description)
    let rawLayers = try c.decodeIfPresent([String].self, forKey: .layers) ?? []
    layers = rawLayers.compactMap(MemoryLayer.init(rawValue:))
    capabilities = try c.decodeIfPresent(PluginMemoryCapabilities.self, forKey: .capabilities) ?? .readOnlyDefault
    state = try c.decodeIfPresent(String.self, forKey: .state) ?? "error"
    statusText = try c.decodeIfPresent(String.self, forKey: .statusText)
  }
}

/// Optional per-layer memory backend overrides; `nil` inherits `defaultBackend`.
public struct MemoryLayerOverrides: Codable, Hashable, Sendable {
  public var global: String?
  public var project: String?
  public var bot: String?

  public init(global: String? = nil, project: String? = nil, bot: String? = nil) {
    self.global = global
    self.project = project
    self.bot = bot
  }

  public subscript(layer: MemoryLayer) -> String? {
    get {
      switch layer {
      case .global: global
      case .project: project
      case .bot: bot
      }
    }
    set {
      switch layer {
      case .global: global = newValue
      case .project: project = newValue
      case .bot: bot = newValue
      }
    }
  }

  public var isEmpty: Bool { global == nil && project == nil && bot == nil }

  public var activeCount: Int {
    [global, project, bot].compactMap(\.self).count
  }

  var json: JSONValue {
    var object: JSONObject = [:]
    if let global { object["global"] = .string(global) }
    if let project { object["project"] = .string(project) }
    if let bot { object["bot"] = .string(bot) }
    return .object(object)
  }
}

/// Routing configuration selecting which backend handles each memory layer.
public struct MemoryProvidersConfig: Codable, Hashable, Sendable {
  public static let builtinBackendId = "builtin"

  /// `"builtin"` or `"plugin:<pluginId>:<backendId>"`.
  public var defaultBackend: String
  public var layerOverrides: MemoryLayerOverrides?

  public init(defaultBackend: String = Self.builtinBackendId, layerOverrides: MemoryLayerOverrides? = nil) {
    self.defaultBackend = defaultBackend
    if let layerOverrides, !layerOverrides.isEmpty {
      self.layerOverrides = layerOverrides
    } else {
      self.layerOverrides = nil
    }
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    defaultBackend = try c.decodeIfPresent(String.self, forKey: .defaultBackend) ?? Self.builtinBackendId
    let decoded = try c.decodeIfPresent(MemoryLayerOverrides.self, forKey: .layerOverrides)
    layerOverrides = decoded?.isEmpty == false ? decoded : nil
  }

  public var activeOverrideCount: Int { layerOverrides?.activeCount ?? 0 }

  var json: JSONValue {
    var object: JSONObject = ["defaultBackend": .string(defaultBackend)]
    if let layerOverrides, !layerOverrides.isEmpty {
      object["layerOverrides"] = layerOverrides.json
    }
    return .object(object)
  }

  /// Parses `"plugin:<pluginId>:<backendId>"` into its constituent IDs; returns nil for `"builtin"` or malformed IDs.
  public static func parsePluginBackendId(_ backendId: String) -> (pluginId: String, backendId: String)? {
    guard backendId.hasPrefix("plugin:") else { return nil }
    let parts = backendId.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 3, !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
    return (String(parts[1]), String(parts[2]))
  }

  /// Computes the next config when choosing a default provider. If the selected plugin only supports
  /// a strict subset of layers, routes it via `layerOverrides` for its supported layers instead of
  /// overriding unsupported layers.
  public func selectingDefault(
    _ selected: String, backends: [PluginMemoryBackendInfo]
  ) -> (next: MemoryProvidersConfig, routedPartial: (backend: PluginMemoryBackendInfo, layers: [MemoryLayer])?) {
    var overrides = layerOverrides ?? MemoryLayerOverrides()
    if selected == Self.builtinBackendId {
      return (MemoryProvidersConfig(defaultBackend: Self.builtinBackendId, layerOverrides: overrides), nil)
    }
    if let backend = backends.first(where: { $0.id == selected }) {
      let coversAll = MemoryLayer.allCases.allSatisfy { backend.layers.contains($0) }
      if !coversAll {
        for layer in backend.layers {
          overrides[layer] = backend.id
        }
        let nextDefault = defaultBackend == backend.id ? Self.builtinBackendId : defaultBackend
        return (
          MemoryProvidersConfig(defaultBackend: nextDefault, layerOverrides: overrides),
          (backend, backend.layers)
        )
      }
    }
    return (MemoryProvidersConfig(defaultBackend: selected, layerOverrides: overrides), nil)
  }

  /// Computes the next config when changing one layer's override (`nil` = follow default).
  public func settingOverride(layer: MemoryLayer, backendId: String?) -> MemoryProvidersConfig {
    var overrides = layerOverrides ?? MemoryLayerOverrides()
    overrides[layer] = backendId
    return MemoryProvidersConfig(defaultBackend: defaultBackend, layerOverrides: overrides)
  }

  /// Switches a single layer back to Kettu built-in without disturbing other external layers.
  /// Collapses redundant overrides if every layer now resolves to built-in.
  public func resettingLayerToBuiltin(
    _ layer: MemoryLayer, backends: [PluginMemoryBackendInfo]?
  ) -> MemoryProvidersConfig {
    var overrides = layerOverrides ?? MemoryLayerOverrides()
    if defaultBackend == Self.builtinBackendId {
      overrides[layer] = nil
    } else {
      overrides[layer] = Self.builtinBackendId
    }
    let defaultInfo = backends?.first { $0.id == defaultBackend }
    let allBuiltin = MemoryLayer.allCases.allSatisfy { candidate in
      let chosen = overrides[candidate] ?? defaultBackend
      if chosen == Self.builtinBackendId { return true }
      if overrides[candidate] == nil, let defaultInfo, !defaultInfo.layers.contains(candidate) {
        return true
      }
      return false
    }
    if allBuiltin { return MemoryProvidersConfig(defaultBackend: Self.builtinBackendId) }
    return MemoryProvidersConfig(defaultBackend: defaultBackend, layerOverrides: overrides)
  }
}

/// Effective backend resolution and health metadata for one memory layer.
public struct MemoryLayerBackendStatus: Codable, Hashable, Sendable {
  public var backendId: String
  public var overridden: Bool
  /// `"ready" | "needs_setup" | "disabled" | "error" | "missing"`.
  public var state: String
  public var capabilities: PluginMemoryCapabilities?
  public var error: String?
  public var statusText: String?

  public static let builtinReady = MemoryLayerBackendStatus(
    backendId: MemoryProvidersConfig.builtinBackendId,
    overridden: false,
    state: "ready",
    capabilities: .builtin
  )

  public var isBuiltin: Bool { backendId == MemoryProvidersConfig.builtinBackendId }
  public var isExternal: Bool { !isBuiltin }
  public var isReady: Bool { state == "ready" }
  public var isDegraded: Bool { !isReady }

  public var resolvedCapabilities: PluginMemoryCapabilities {
    capabilities ?? (isBuiltin ? .builtin : .readOnlyDefault)
  }

  public init(
    backendId: String, overridden: Bool = false, state: String = "ready",
    capabilities: PluginMemoryCapabilities? = nil, error: String? = nil, statusText: String? = nil
  ) {
    self.backendId = backendId
    self.overridden = overridden
    self.state = state
    self.capabilities = capabilities
    self.error = error
    self.statusText = statusText
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    backendId = try c.decodeIfPresent(String.self, forKey: .backendId) ?? MemoryProvidersConfig.builtinBackendId
    overridden = try c.decodeIfPresent(Bool.self, forKey: .overridden) ?? false
    state = try c.decodeIfPresent(String.self, forKey: .state) ?? "ready"
    capabilities = try c.decodeIfPresent(PluginMemoryCapabilities.self, forKey: .capabilities)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    statusText = try c.decodeIfPresent(String.self, forKey: .statusText)
  }
}

/// Paged memory query result returned by `memory.query`.
public struct MemoryListResult: Codable, Hashable, Sendable {
  public var items: [MemoryEntry]
  public var hasMore: Bool
  public var total: Int?
  /// `"keyword" | "semantic"`.
  public var mode: String?

  public var isSemantic: Bool { mode == "semantic" }

  public init(items: [MemoryEntry], hasMore: Bool = false, total: Int? = nil, mode: String? = nil) {
    self.items = items
    self.hasMore = hasMore
    self.total = total
    self.mode = mode
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    items = try c.decodeIfPresent([MemoryEntry].self, forKey: .items) ?? []
    hasMore = try c.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
    total = try c.decodeIfPresent(Int.self, forKey: .total)
    mode = try c.decodeIfPresent(String.self, forKey: .mode)
  }
}

/// Live backend health probe returned by `memory.backendStatus`.
public struct MemoryBackendStatusResponse: Codable, Hashable, Sendable {
  public struct Counts: Codable, Hashable, Sendable {
    public var global: Int?
    public var project: Int?
    public var bot: Int?

    public init(global: Int? = nil, project: Int? = nil, bot: Int? = nil) {
      self.global = global
      self.project = project
      self.bot = bot
    }
  }

  public struct Quota: Codable, Hashable, Sendable {
    public var used: Int?
    public var limit: Int?

    public init(used: Int? = nil, limit: Int? = nil) {
      self.used = used
      self.limit = limit
    }
  }

  public var backendId: String
  public var state: String
  public var healthy: Bool
  public var summary: String?
  public var counts: Counts?
  public var quota: Quota?
  public var error: String?

  public init(
    backendId: String, state: String, healthy: Bool, summary: String? = nil, counts: Counts? = nil,
    quota: Quota? = nil, error: String? = nil
  ) {
    self.backendId = backendId
    self.state = state
    self.healthy = healthy
    self.summary = summary
    self.counts = counts
    self.quota = quota
    self.error = error
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    backendId = try c.decode(String.self, forKey: .backendId)
    state = try c.decodeIfPresent(String.self, forKey: .state) ?? "error"
    healthy = try c.decodeIfPresent(Bool.self, forKey: .healthy) ?? false
    summary = try c.decodeIfPresent(String.self, forKey: .summary)
    counts = try c.decodeIfPresent(Counts.self, forKey: .counts)
    quota = try c.decodeIfPresent(Quota.self, forKey: .quota)
    error = try c.decodeIfPresent(String.self, forKey: .error)
  }
}

/// Who last wrote an entry: an agent in a session, or the user when both are nil.
public struct MemorySource: Codable, Hashable, Sendable {
  public var agentId: String?
  public var sessionId: String?

  public init(agentId: String? = nil, sessionId: String? = nil) {
    self.agentId = agentId
    self.sessionId = sessionId
  }
}

public struct MemoryEntry: Codable, Hashable, Sendable, Identifiable {
  /// Unique in its layer.
  public var id: String
  public var title: String
  /// One line, the entry's line in the index every session is handed.
  public var description: String
  /// Markdown.
  public var body: String
  public var createdAt: Double
  public var updatedAt: Double
  public var source: MemorySource
  /// True when the backing memory provider marks this entry read-only.
  public var readOnly: Bool?
  /// Optional `https://` link to view this entry in an external memory provider.
  public var externalUrl: String?

  public init(
    id: String, title: String, description: String = "", body: String = "", createdAt: Double = 0,
    updatedAt: Double = 0, source: MemorySource = MemorySource(), readOnly: Bool? = nil, externalUrl: String? = nil
  ) {
    self.id = id
    self.title = title
    self.description = description
    self.body = body
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.source = source
    self.readOnly = readOnly
    self.externalUrl = externalUrl
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decode(String.self, forKey: .title)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? updatedAt
    source = try c.decodeIfPresent(MemorySource.self, forKey: .source) ?? MemorySource()
    readOnly = try c.decodeIfPresent(Bool.self, forKey: .readOnly)
    externalUrl = try c.decodeIfPresent(String.self, forKey: .externalUrl)
  }

  /// Changed after it was first saved: an entry saved once has both times a moment apart.
  public var changedSinceWritten: Bool { updatedAt - createdAt > 60_000 }

  /// True when the backing provider marks this entry read-only.
  public var isReadOnly: Bool { readOnly == true }

  /// Validated `https://` URL for opening this entry in an external provider.
  public var validExternalURL: URL? {
    guard let raw = externalUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.isEmpty,
      let url = URL(string: raw),
      url.scheme?.lowercased() == "https",
      let host = url.host(), !host.isEmpty
    else { return nil }
    return url
  }
}

/// What a write gives the host: the user's form.
public struct MemoryDraft: Hashable, Sendable {
  public var title: String
  public var description: String
  public var body: String

  public init(title: String, description: String, body: String) {
    self.title = title
    self.description = description
    self.body = body
  }

  /// The host's limits, which it refuses a write beyond.
  public static let titleChars = 80
  public static let descriptionChars = 200
  public static let bodyChars = 8_000

  var json: JSONValue {
    ["title": .string(title), "description": .string(description), "body": .string(body)]
  }
}

/// A project Settings › Memory lists, with how many entries its memory holds.
public struct MemoryProject: Codable, Hashable, Sendable, Identifiable {
  public var path: String
  public var name: String
  public var count: Int
  /// True when the project layer is routed to an external backend whose count is not eagerly fetched.
  public var countUnknown: Bool?

  public var id: String { path }

  public init(path: String, name: String, count: Int, countUnknown: Bool? = nil) {
    self.path = path
    self.name = name
    self.count = count
    self.countUnknown = countUnknown
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    path = try c.decode(String.self, forKey: .path)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? (path as NSString).lastPathComponent
    count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
    countUnknown = try c.decodeIfPresent(Bool.self, forKey: .countUnknown)
  }
}

/// What Settings › Memory shows first.
public struct MemoryOverview: Decodable, Hashable, Sendable {
  /// Off: no index and no memory tools, and each harness keeps its own memory as it had it.
  public var enabled: Bool
  /// Whether each Bot keeps its own memory; nil on hosts that only switch both.
  public var botEnabled: Bool?
  /// Global memory's entries, newest updated first.
  public var global: [MemoryEntry]
  public var projects: [MemoryProject]
  /// Entries in the agents' own memories, for projects Kettu knows, not imported yet.
  public var importable: Int
  /// Active backend routing configuration; nil on older hosts.
  public var providers: MemoryProvidersConfig?
  /// Installed memory backend plugins with their live state, layers, and capabilities; nil on older hosts.
  public var availableBackends: [PluginMemoryBackendInfo]?
  /// Effective backend resolution and health state keyed by `"global" | "project" | "bot"`; nil on older hosts.
  public var layers: [String: MemoryLayerBackendStatus]?

  public init(
    enabled: Bool, global: [MemoryEntry] = [], projects: [MemoryProject] = [], importable: Int = 0,
    providers: MemoryProvidersConfig? = nil, availableBackends: [PluginMemoryBackendInfo]? = nil,
    layers: [String: MemoryLayerBackendStatus]? = nil
  ) {
    self.enabled = enabled
    self.global = global
    self.projects = projects
    self.importable = importable
    self.providers = providers
    self.availableBackends = availableBackends
    self.layers = layers
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decode(Bool.self, forKey: .enabled)
    global = try c.decodeIfPresent([MemoryEntry].self, forKey: .global) ?? []
    projects = try c.decodeIfPresent([MemoryProject].self, forKey: .projects) ?? []
    importable = try c.decodeIfPresent(Int.self, forKey: .importable) ?? 0
    providers = try c.decodeIfPresent(MemoryProvidersConfig.self, forKey: .providers)
    availableBackends = try c.decodeIfPresent([PluginMemoryBackendInfo].self, forKey: .availableBackends)
    layers = try c.decodeIfPresent([String: MemoryLayerBackendStatus].self, forKey: .layers)
    botEnabled = try c.decodeIfPresent(Bool.self, forKey: .botEnabled)
  }

  /// Active routing config, defaulting to built-in Markdown with no overrides on older hosts.
  public var resolvedProviders: MemoryProvidersConfig { providers ?? MemoryProvidersConfig() }

  /// Installed memory backend plugins, empty on older hosts.
  public var backends: [PluginMemoryBackendInfo] { availableBackends ?? [] }

  /// Effective status for `layer`, defaulting to ready built-in Markdown on older hosts.
  public func layerStatus(_ layer: MemoryLayer) -> MemoryLayerBackendStatus {
    layers?[layer.rawValue] ?? .builtinReady
  }

  private enum CodingKeys: String, CodingKey {
    case enabled, botEnabled, global, projects, importable, providers, availableBackends, layers
  }
}

/// An entry an agent's own memory holds, as the import sheet lists it.
public struct MemoryImportEntry: Decodable, Hashable, Sendable, Identifiable {
  /// Names the entry in `memory.import`; opaque to clients.
  public var key: String
  public var title: String
  public var description: String
  /// The harness filed it as being about the user, a candidate for global memory.
  public var aboutUser: Bool

  public var id: String { key }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    key = try c.decode(String.self, forKey: .key)
    title = try c.decode(String.self, forKey: .title)
    description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    aboutUser = try c.decodeIfPresent(Bool.self, forKey: .aboutUser) ?? false
  }

  private enum CodingKeys: String, CodingKey { case key, title, description, aboutUser }
}

/// One agent's own memory of one project.
public struct MemoryImportSource: Decodable, Hashable, Sendable, Identifiable {
  public var agentId: String
  public var agentName: String
  public var project: String
  public var projectName: String
  public var entries: [MemoryImportEntry]

  public var id: String { "\(agentId)\n\(project)" }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    agentId = try c.decode(String.self, forKey: .agentId)
    agentName = try c.decodeIfPresent(String.self, forKey: .agentName) ?? agentId
    project = try c.decode(String.self, forKey: .project)
    projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? (project as NSString).lastPathComponent
    entries = try c.decodeIfPresent([MemoryImportEntry].self, forKey: .entries) ?? []
  }

  private enum CodingKeys: String, CodingKey { case agentId, agentName, project, projectName, entries }
}

public struct MemoryImportScan: Decodable, Hashable, Sendable {
  public var sources: [MemoryImportSource]

  /// How many entries the sources hold in all.
  public var count: Int { sources.reduce(0) { $0 + $1.entries.count } }
}

public struct MemoryImportResult: Decodable, Hashable, Sendable {
  public var imported: Int
  /// Entries already in Kettu's memory with the same title and body.
  public var skipped: Int
  /// Of `imported`, those put in global memory.
  public var global: Int

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    imported = try c.decodeIfPresent(Int.self, forKey: .imported) ?? 0
    skipped = try c.decodeIfPresent(Int.self, forKey: .skipped) ?? 0
    global = try c.decodeIfPresent(Int.self, forKey: .global) ?? 0
  }

  private enum CodingKeys: String, CodingKey { case imported, skipped, global }
}

/// Why the host refused a memory request, as its `data.reason` says.
public enum MemoryRefusal: String, Sendable {
  /// The write looks like it holds a key, a token or a password.
  case secret = "memory_secret"
  /// The layer holds as many entries as it may.
  case full = "memory_full"
  /// The entry changed again after the write being undone.
  case changed = "memory_changed"
  /// The write can no longer be undone.
  case gone = "memory_gone"
  case off = "memory_off"
  case notFound = "memory_not_found"
  /// Another entry in the layer has the same title.
  case conflict = "memory_conflict"
  case invalid = "memory_invalid"
  /// The backing provider or entry is read-only.
  case readOnly = "memory_read_only"
  /// The backing memory provider is temporarily unavailable.
  case unavailable = "memory_unavailable"

  public init?(_ error: any Error) {
    guard let reason = (error as? HostRequestError)?.reason else { return nil }
    self.init(rawValue: reason)
  }
}
