import Foundation

// Model provider wire types matching desktop `src/shared/providers.ts` and `src/shared/agent-providers.ts`.
// Secrets never cross the wire in read models; clients only receive masked key state.

public enum ProviderProtocol: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
  case anthropic
  case chat
  case responses
  case gemini

  public var id: String { rawValue }
}

public enum ProviderAuthKind: String, Codable, Hashable, Sendable, CaseIterable {
  case bearer
  case xApiKey = "x-api-key"
  case none

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = ProviderAuthKind(rawValue: raw) ?? .bearer
  }
}

public enum ProviderPresetCategory: String, Codable, Hashable, Sendable, CaseIterable {
  case partner
  case official
  case codingPlan = "coding_plan"
  case aggregator
  case local

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = ProviderPresetCategory(rawValue: raw) ?? .official
  }
}

public enum ProviderKind: String, Codable, Hashable, Sendable {
  case preset
  case custom
  case local
  case plugin

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = ProviderKind(rawValue: raw) ?? .custom
  }
}

public enum ProviderModelSource: String, Codable, Hashable, Sendable {
  case preset
  case synced
  case custom

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = ProviderModelSource(rawValue: raw) ?? .custom
  }
}

public enum ProviderConnectionState: String, Codable, Hashable, Sendable {
  case unknown
  case connected
  case unreachable
  case authError = "auth_error"
  case error

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = ProviderConnectionState(rawValue: raw) ?? .unknown
  }
}

public enum ProviderTestOutcome: String, Codable, Hashable, Sendable {
  case ok
  case noModelsEndpoint = "no_models_endpoint"
  case authError = "auth_error"
  case unreachable
  case error

  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self = ProviderTestOutcome(rawValue: raw) ?? .error
  }
}

public enum ProviderProbeMode: String, Codable, Hashable, Sendable {
  case models
  case minimalRequest = "minimal_request"
}

/// Base URL per wire protocol (up to the API version segment, e.g. `/v1` or `/anthropic`).
public struct ProviderEndpoints: Codable, Hashable, Sendable {
  public var anthropic: String?
  public var chat: String?
  public var responses: String?
  public var gemini: String?

  public init(anthropic: String? = nil, chat: String? = nil, responses: String? = nil, gemini: String? = nil) {
    self.anthropic = anthropic
    self.chat = chat
    self.responses = responses
    self.gemini = gemini
  }

  public var availableProtocols: [ProviderProtocol] {
    var out: [ProviderProtocol] = []
    if let url = anthropic, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.anthropic) }
    if let url = chat, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.chat) }
    if let url = responses, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.responses) }
    if let url = gemini, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.gemini) }
    return out
  }

  public func url(for proto: ProviderProtocol) -> String? {
    let raw: String? =
      switch proto {
      case .anthropic: anthropic
      case .chat: chat
      case .responses: responses
      case .gemini: gemini
      }
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
    return trimmed
  }

  public var primaryHost: String? {
    for proto in ProviderProtocol.allCases {
      if let raw = url(for: proto), let host = URL(string: raw)?.host {
        return host
      }
    }
    return nil
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let url = url(for: .anthropic) { obj["anthropic"] = .string(url) }
    if let url = url(for: .chat) { obj["chat"] = .string(url) }
    if let url = url(for: .responses) { obj["responses"] = .string(url) }
    if let url = url(for: .gemini) { obj["gemini"] = .string(url) }
    return .object(obj)
  }
}

public struct ModelPrice: Codable, Hashable, Sendable {
  public var currency: String
  public var input: Double
  public var output: Double
  public var cacheRead: Double?
  public var cacheWrite: Double?

  public init(
    currency: String, input: Double, output: Double, cacheRead: Double? = nil, cacheWrite: Double? = nil
  ) {
    self.currency = currency
    self.input = input
    self.output = output
    self.cacheRead = cacheRead
    self.cacheWrite = cacheWrite
  }
}

public struct ProviderModel: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String?
  public var contextWindow: Int?
  public var maxOutputTokens: Int?
  public var reasoning: Bool?
  public var reasoningLevels: [String]?
  public var protocols: [ProviderProtocol]?
  public var price: ModelPrice?
  public var enabled: Bool
  public var recommended: Bool?
  public var source: ProviderModelSource
  public var missingUpstream: Bool?
  public var userModified: Bool?
  /// Whether the user set the effort levels, by the marks the computer keeps. It is only read.
  public private(set) var levelsEdited = false
  /// Whether Codex runs the model with a context length of its own instead. It is only read.
  public private(set) var codexKeepsWindow = false

  public init(
    id: String, name: String? = nil, contextWindow: Int? = nil, maxOutputTokens: Int? = nil,
    reasoning: Bool? = nil, reasoningLevels: [String]? = nil, protocols: [ProviderProtocol]? = nil,
    price: ModelPrice? = nil, enabled: Bool = true, recommended: Bool? = nil,
    source: ProviderModelSource = .custom, missingUpstream: Bool? = nil, userModified: Bool? = nil
  ) {
    self.id = id
    self.name = name
    self.contextWindow = contextWindow
    self.maxOutputTokens = maxOutputTokens
    self.reasoning = reasoning
    self.reasoningLevels = reasoningLevels
    self.protocols = protocols
    self.price = price
    self.enabled = enabled
    self.recommended = recommended
    self.source = source
    self.missingUpstream = missingUpstream
    self.userModified = userModified
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, contextWindow, maxOutputTokens, reasoning, reasoningLevels, protocols
    case price, enabled, recommended, source, missingUpstream, userModified, onlyTicked, edits
    case codexKeepsWindow
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decodeIfPresent(String.self, forKey: .name)
    contextWindow = try c.decodeIfPresent(Int.self, forKey: .contextWindow)
    maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
    reasoning = try c.decodeIfPresent(Bool.self, forKey: .reasoning)
    reasoningLevels = try c.decodeIfPresent([String].self, forKey: .reasoningLevels)
    protocols = try c.decodeIfPresent([ProviderProtocol].self, forKey: .protocols)
    price = try c.decodeIfPresent(ModelPrice.self, forKey: .price)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    recommended = try c.decodeIfPresent(Bool.self, forKey: .recommended)
    source = try c.decodeIfPresent(ProviderModelSource.self, forKey: .source) ?? .custom
    missingUpstream = try c.decodeIfPresent(Bool.self, forKey: .missingUpstream)
    userModified = try c.decodeIfPresent(Bool.self, forKey: .userModified)
    if let edits = try? c.decode([String: JSONValue].self, forKey: .edits) {
      // A field is marked `true`, or "maybe" when an earlier version marked the model as a whole.
      let mark = edits["reasoning"]
      levelsEdited = mark?.boolValue == true || mark?.stringValue == "maybe"
    } else {
      let onlyTicked = try? c.decode(Bool.self, forKey: .onlyTicked)
      levelsEdited = userModified == true && onlyTicked != true
    }
    codexKeepsWindow = (try? c.decode(Bool.self, forKey: .codexKeepsWindow)) == true
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(name, forKey: .name)
    if let contextWindow {
      try c.encode(contextWindow, forKey: .contextWindow)
    } else {
      try c.encodeNil(forKey: .contextWindow)
    }
    try c.encodeIfPresent(maxOutputTokens, forKey: .maxOutputTokens)
    try c.encodeIfPresent(reasoning, forKey: .reasoning)
    try c.encodeIfPresent(reasoningLevels, forKey: .reasoningLevels)
    try c.encodeIfPresent(protocols, forKey: .protocols)
    if let price {
      try c.encode(price, forKey: .price)
    } else {
      try c.encodeNil(forKey: .price)
    }
    try c.encode(enabled, forKey: .enabled)
    try c.encodeIfPresent(recommended, forKey: .recommended)
    try c.encode(source, forKey: .source)
    try c.encodeIfPresent(missingUpstream, forKey: .missingUpstream)
    try c.encodeIfPresent(userModified, forKey: .userModified)
  }

  public var displayName: String {
    guard let name, !name.isEmpty else { return id }
    return name
  }

  /// The context length an agent goes by; nil when it is not known.
  public func contextWindow(for agentId: String) -> Int? {
    codexKeepsWindow && AgentProviderRouting.harnessId(of: agentId) == "codex" ? nil : contextWindow
  }
}

public struct ProviderKeySummary: Codable, Hashable, Sendable {
  public var set: Bool
  public var last4: String?
  public var plainText: Bool?

  public init(set: Bool = false, last4: String? = nil, plainText: Bool? = nil) {
    self.set = set
    self.last4 = last4
    self.plainText = plainText
  }
}

public struct ProviderBalancePart: Codable, Hashable, Sendable {
  public var kind: String
  public var label: String?
  public var amount: Double
  public var currency: String

  public init(kind: String, label: String? = nil, amount: Double, currency: String) {
    self.kind = kind
    self.label = label
    self.amount = amount
    self.currency = currency
  }
}

public struct HostProviderBalance: Codable, Hashable, Sendable {
  public var total: Double?
  public var currency: String
  public var parts: [ProviderBalancePart]?
  public var fetchedAt: Double
  public var error: String?

  public init(
    total: Double?, currency: String, parts: [ProviderBalancePart]? = nil, fetchedAt: Double = 0, error: String? = nil
  ) {
    self.total = total
    self.currency = currency
    self.parts = parts
    self.fetchedAt = fetchedAt
    self.error = error
  }
}

public struct ProviderBalanceSpec: Codable, Hashable, Sendable {
  public var reader: String
  public var url: String?

  public init(reader: String, url: String? = nil) {
    self.reader = reader
    self.url = url
  }
}

public struct ProviderStatus: Codable, Hashable, Sendable {
  public var state: ProviderConnectionState
  public var checkedAt: Double?
  public var latencyMs: Int?
  public var error: String?

  public init(
    state: ProviderConnectionState = .unknown, checkedAt: Double? = nil, latencyMs: Int? = nil, error: String? = nil
  ) {
    self.state = state
    self.checkedAt = checkedAt
    self.latencyMs = latencyMs
    self.error = error
  }

  private enum CodingKeys: String, CodingKey { case state, checkedAt, latencyMs, error }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    state = try c.decodeIfPresent(ProviderConnectionState.self, forKey: .state) ?? .unknown
    checkedAt = try c.decodeIfPresent(Double.self, forKey: .checkedAt)
    if let ms = try? c.decodeIfPresent(Double.self, forKey: .latencyMs) {
      latencyMs = Int(ms.rounded())
    } else {
      latencyMs = try c.decodeIfPresent(Int.self, forKey: .latencyMs)
    }
    error = try c.decodeIfPresent(String.self, forKey: .error)
  }
}

public struct ProviderBudget: Codable, Hashable, Sendable {
  public var monthlyAmount: Double
  public var currency: String

  public init(monthlyAmount: Double, currency: String) {
    self.monthlyAmount = monthlyAmount
    self.currency = currency
  }
}

public struct ProviderPresetModel: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String?
  public var contextWindow: Int?
  public var maxOutputTokens: Int?
  public var reasoning: Bool?
  public var reasoningLevels: [String]?
  public var protocols: [ProviderProtocol]?
  public var price: ModelPrice?
  public var recommended: Bool?

  public init(
    id: String, name: String? = nil, contextWindow: Int? = nil, maxOutputTokens: Int? = nil,
    reasoning: Bool? = nil, reasoningLevels: [String]? = nil, protocols: [ProviderProtocol]? = nil,
    price: ModelPrice? = nil, recommended: Bool? = nil
  ) {
    self.id = id
    self.name = name
    self.contextWindow = contextWindow
    self.maxOutputTokens = maxOutputTokens
    self.reasoning = reasoning
    self.reasoningLevels = reasoningLevels
    self.protocols = protocols
    self.price = price
    self.recommended = recommended
  }

  public func toProviderModel(enabled: Bool = true) -> ProviderModel {
    ProviderModel(
      id: id, name: name, contextWindow: contextWindow, maxOutputTokens: maxOutputTokens,
      reasoning: reasoning, reasoningLevels: reasoningLevels, protocols: protocols,
      price: price, enabled: enabled, recommended: recommended, source: .preset)
  }
}

public struct ProviderPreset: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var icon: String
  public var category: ProviderPresetCategory
  public var currency: String?
  public var keyUrl: String?
  public var isCodingPlan: Bool?
  public var endpoints: ProviderEndpoints
  public var authKind: ProviderAuthKind
  public var headers: [String: String]?
  public var balance: ProviderBalanceSpec?
  public var models: [ProviderPresetModel]

  public init(
    id: String, name: String, icon: String = "", category: ProviderPresetCategory = .official,
    currency: String? = nil, keyUrl: String? = nil, isCodingPlan: Bool? = nil,
    endpoints: ProviderEndpoints = ProviderEndpoints(), authKind: ProviderAuthKind = .bearer,
    headers: [String: String]? = nil, balance: ProviderBalanceSpec? = nil, models: [ProviderPresetModel] = []
  ) {
    self.id = id
    self.name = name
    self.icon = icon
    self.category = category
    self.currency = currency
    self.keyUrl = keyUrl
    self.isCodingPlan = isCodingPlan
    self.endpoints = endpoints
    self.authKind = authKind
    self.headers = headers
    self.balance = balance
    self.models = models
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, icon, category, currency, keyUrl, isCodingPlan, endpoints, authKind, headers, balance, models
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? ""
    category = try c.decodeIfPresent(ProviderPresetCategory.self, forKey: .category) ?? .official
    currency = try c.decodeIfPresent(String.self, forKey: .currency)
    keyUrl = try c.decodeIfPresent(String.self, forKey: .keyUrl)
    isCodingPlan = try c.decodeIfPresent(Bool.self, forKey: .isCodingPlan)
    endpoints = try c.decodeIfPresent(ProviderEndpoints.self, forKey: .endpoints) ?? ProviderEndpoints()
    authKind = try c.decodeIfPresent(ProviderAuthKind.self, forKey: .authKind) ?? .bearer
    headers = try c.decodeIfPresent([String: String].self, forKey: .headers)
    balance = try c.decodeIfPresent(ProviderBalanceSpec.self, forKey: .balance)
    models = try c.decodeIfPresent([ProviderPresetModel].self, forKey: .models) ?? []
  }
}

public struct ProviderPresetsState: Codable, Hashable, Sendable {
  public var sequence: Int
  public var updatedAt: String
  public var pricesAsOf: String
  public var source: String
  public var presets: [ProviderPreset]

  public init(
    sequence: Int = 0, updatedAt: String = "", pricesAsOf: String = "", source: String = "bundled",
    presets: [ProviderPreset] = []
  ) {
    self.sequence = sequence
    self.updatedAt = updatedAt
    self.pricesAsOf = pricesAsOf
    self.source = source
    self.presets = presets
  }
}

public struct HostModelProvider: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String
  public var icon: String
  public var kind: ProviderKind
  public var presetId: String?
  public var followPresetUpdates: Bool
  public var isLocal: Bool
  public var endpoints: ProviderEndpoints
  public var authKind: ProviderAuthKind
  public var headers: [String: String]
  public var key: ProviderKeySummary
  public var currency: String?
  public var balanceSpec: ProviderBalanceSpec?
  public var balance: HostProviderBalance?
  public var budget: ProviderBudget?
  public var status: ProviderStatus
  public var models: [ProviderModel]
  public var createdAt: Double
  public var updatedAt: Double

  public init(
    id: String, name: String, icon: String = "", kind: ProviderKind = .custom, presetId: String? = nil,
    followPresetUpdates: Bool = true, isLocal: Bool = false, endpoints: ProviderEndpoints = ProviderEndpoints(),
    authKind: ProviderAuthKind = .bearer, headers: [String: String] = [:],
    key: ProviderKeySummary = ProviderKeySummary(), currency: String? = nil,
    balanceSpec: ProviderBalanceSpec? = nil, balance: HostProviderBalance? = nil, budget: ProviderBudget? = nil,
    status: ProviderStatus = ProviderStatus(), models: [ProviderModel] = [],
    createdAt: Double = 0, updatedAt: Double = 0
  ) {
    self.id = id
    self.name = name
    self.icon = icon
    self.kind = kind
    self.presetId = presetId
    self.followPresetUpdates = followPresetUpdates
    self.isLocal = isLocal
    self.endpoints = endpoints
    self.authKind = authKind
    self.headers = headers
    self.key = key
    self.currency = currency
    self.balanceSpec = balanceSpec
    self.balance = balance
    self.budget = budget
    self.status = status
    self.models = models
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }

  private enum CodingKeys: String, CodingKey {
    case id, name, icon, kind, presetId, followPresetUpdates, isLocal, endpoints, authKind
    case headers, key, currency, balanceSpec, balance, budget, status, models, createdAt, updatedAt
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? ""
    kind = try c.decodeIfPresent(ProviderKind.self, forKey: .kind) ?? .custom
    presetId = try c.decodeIfPresent(String.self, forKey: .presetId)
    followPresetUpdates = try c.decodeIfPresent(Bool.self, forKey: .followPresetUpdates) ?? false
    isLocal = try c.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
    endpoints = try c.decodeIfPresent(ProviderEndpoints.self, forKey: .endpoints) ?? ProviderEndpoints()
    authKind = try c.decodeIfPresent(ProviderAuthKind.self, forKey: .authKind) ?? .bearer
    headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
    key = try c.decodeIfPresent(ProviderKeySummary.self, forKey: .key) ?? ProviderKeySummary()
    currency = try c.decodeIfPresent(String.self, forKey: .currency)
    balanceSpec = try c.decodeIfPresent(ProviderBalanceSpec.self, forKey: .balanceSpec)
    balance = try c.decodeIfPresent(HostProviderBalance.self, forKey: .balance)
    budget = try c.decodeIfPresent(ProviderBudget.self, forKey: .budget)
    status = try c.decodeIfPresent(ProviderStatus.self, forKey: .status) ?? ProviderStatus()
    models = try c.decodeIfPresent([ProviderModel].self, forKey: .models) ?? []
    createdAt = try c.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
    updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
  }
}

public struct ProviderCreateInput: Hashable, Sendable {
  public var id: String?
  public var name: String
  public var icon: String?
  public var presetId: String?
  public var followPresetUpdates: Bool?
  public var endpoints: ProviderEndpoints
  public var authKind: ProviderAuthKind?
  public var headers: [String: String]?
  public var apiKey: String?
  public var currency: String?
  public var balanceSpec: ProviderBalanceSpec?
  public var budget: ProviderBudget?
  public var models: [ProviderModel]?

  public init(
    id: String? = nil, name: String, icon: String? = nil, presetId: String? = nil,
    followPresetUpdates: Bool? = nil, endpoints: ProviderEndpoints, authKind: ProviderAuthKind? = nil,
    headers: [String: String]? = nil, apiKey: String? = nil, currency: String? = nil,
    balanceSpec: ProviderBalanceSpec? = nil, budget: ProviderBudget? = nil, models: [ProviderModel]? = nil
  ) {
    self.id = id
    self.name = name
    self.icon = icon
    self.presetId = presetId
    self.followPresetUpdates = followPresetUpdates
    self.endpoints = endpoints
    self.authKind = authKind
    self.headers = headers
    self.apiKey = apiKey
    self.currency = currency
    self.balanceSpec = balanceSpec
    self.budget = budget
    self.models = models
  }

  public var json: JSONValue {
    var obj: JSONObject = [
      "name": .string(name),
      "endpoints": endpoints.json,
    ]
    if let id { obj["id"] = .string(id) }
    if let icon, !icon.isEmpty { obj["icon"] = .string(icon) }
    if let presetId { obj["presetId"] = .string(presetId) }
    if let followPresetUpdates { obj["followPresetUpdates"] = .bool(followPresetUpdates) }
    if let authKind { obj["authKind"] = .string(authKind.rawValue) }
    if let headers, !headers.isEmpty { obj["headers"] = .object(headers.mapValues(JSONValue.string)) }
    if let apiKey, !apiKey.isEmpty { obj["apiKey"] = .string(apiKey) }
    if let currency { obj["currency"] = .string(currency) }
    if let balanceSpec, let encoded = try? JSONValue(encoding: balanceSpec) { obj["balanceSpec"] = encoded }
    if let budget, let encoded = try? JSONValue(encoding: budget) { obj["budget"] = encoded }
    if let models, let encoded = try? JSONValue(encoding: models) { obj["models"] = encoded }
    return .object(obj)
  }
}

public struct ProviderUpdatePatch: Hashable, Sendable {
  public var name: String?
  public var icon: String?
  public var followPresetUpdates: Bool?
  public var endpoints: ProviderEndpoints?
  public var authKind: ProviderAuthKind?
  public var headers: [String: String]?
  public var currency: String?
  public var models: [ProviderModel]?

  public init(
    name: String? = nil, icon: String? = nil, followPresetUpdates: Bool? = nil,
    endpoints: ProviderEndpoints? = nil, authKind: ProviderAuthKind? = nil,
    headers: [String: String]? = nil, currency: String? = nil, models: [ProviderModel]? = nil
  ) {
    self.name = name
    self.icon = icon
    self.followPresetUpdates = followPresetUpdates
    self.endpoints = endpoints
    self.authKind = authKind
    self.headers = headers
    self.currency = currency
    self.models = models
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let name { obj["name"] = .string(name) }
    if let icon { obj["icon"] = .string(icon) }
    if let followPresetUpdates { obj["followPresetUpdates"] = .bool(followPresetUpdates) }
    if let endpoints { obj["endpoints"] = endpoints.json }
    if let authKind { obj["authKind"] = .string(authKind.rawValue) }
    if let headers { obj["headers"] = .object(headers.mapValues(JSONValue.string)) }
    if let currency { obj["currency"] = .string(currency) }
    if let models, let encoded = try? JSONValue(encoding: models) { obj["models"] = encoded }
    return .object(obj)
  }
}

public struct ProviderTestInput: Hashable, Sendable {
  public var providerId: String?
  public var endpoints: ProviderEndpoints?
  public var authKind: ProviderAuthKind?
  public var headers: [String: String]?
  public var apiKey: String?
  public var modelId: String?
  public var probeMode: ProviderProbeMode?

  public init(
    providerId: String? = nil, endpoints: ProviderEndpoints? = nil, authKind: ProviderAuthKind? = nil,
    headers: [String: String]? = nil, apiKey: String? = nil, modelId: String? = nil,
    probeMode: ProviderProbeMode? = nil
  ) {
    self.providerId = providerId
    self.endpoints = endpoints
    self.authKind = authKind
    self.headers = headers
    self.apiKey = apiKey
    self.modelId = modelId
    self.probeMode = probeMode
  }

  public var json: JSONValue {
    var obj: JSONObject = [:]
    if let providerId { obj["providerId"] = .string(providerId) }
    if let endpoints { obj["endpoints"] = endpoints.json }
    if let authKind { obj["authKind"] = .string(authKind.rawValue) }
    if let headers, !headers.isEmpty { obj["headers"] = .object(headers.mapValues(JSONValue.string)) }
    if let apiKey, !apiKey.isEmpty { obj["apiKey"] = .string(apiKey) }
    if let modelId { obj["modelId"] = .string(modelId) }
    if let probeMode { obj["probeMode"] = .string(probeMode.rawValue) }
    return .object(obj)
  }
}

public struct ProviderDiscoveredModel: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var name: String?
  public var contextWindow: Int?
  public var maxOutputTokens: Int?
  public var reasoning: Bool?
  public var reasoningLevels: [String]?
  public var protocols: [ProviderProtocol]?

  public init(
    id: String, name: String? = nil, contextWindow: Int? = nil, maxOutputTokens: Int? = nil,
    reasoning: Bool? = nil, reasoningLevels: [String]? = nil, protocols: [ProviderProtocol]? = nil
  ) {
    self.id = id
    self.name = name
    self.contextWindow = contextWindow
    self.maxOutputTokens = maxOutputTokens
    self.reasoning = reasoning
    self.reasoningLevels = reasoningLevels
    self.protocols = protocols
  }

  public func toSyncedModel(enabled: Bool = true) -> ProviderModel {
    ProviderModel(
      id: id, name: name, contextWindow: contextWindow, maxOutputTokens: maxOutputTokens,
      reasoning: reasoning, reasoningLevels: reasoningLevels, protocols: protocols,
      price: nil, enabled: enabled, source: .synced)
  }
}

public struct ProviderTestResult: Codable, Hashable, Sendable {
  public var outcome: ProviderTestOutcome
  public var isLocal: Bool
  public var latencyMs: Int?
  public var models: [ProviderDiscoveredModel]
  public var message: String?
  public var httpStatus: Int?

  public init(
    outcome: ProviderTestOutcome, isLocal: Bool = false, latencyMs: Int? = nil,
    models: [ProviderDiscoveredModel] = [], message: String? = nil, httpStatus: Int? = nil
  ) {
    self.outcome = outcome
    self.isLocal = isLocal
    self.latencyMs = latencyMs
    self.models = models
    self.message = message
    self.httpStatus = httpStatus
  }

  private enum CodingKeys: String, CodingKey { case outcome, isLocal, latencyMs, models, message, httpStatus }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    outcome = try c.decodeIfPresent(ProviderTestOutcome.self, forKey: .outcome) ?? .error
    isLocal = try c.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
    if let ms = try? c.decodeIfPresent(Double.self, forKey: .latencyMs) {
      latencyMs = Int(ms.rounded())
    } else {
      latencyMs = try c.decodeIfPresent(Int.self, forKey: .latencyMs)
    }
    models = try c.decodeIfPresent([ProviderDiscoveredModel].self, forKey: .models) ?? []
    message = try c.decodeIfPresent(String.self, forKey: .message)
    httpStatus = try c.decodeIfPresent(Int.self, forKey: .httpStatus)
  }
}

public struct ProviderSyncModelsResult: Codable, Hashable, Sendable {
  public var providerId: String
  public var upstreamCount: Int
  public var added: [ProviderDiscoveredModel]
  public var missing: [String]
  public var unchanged: [String]

  public init(
    providerId: String, upstreamCount: Int = 0, added: [ProviderDiscoveredModel] = [],
    missing: [String] = [], unchanged: [String] = []
  ) {
    self.providerId = providerId
    self.upstreamCount = upstreamCount
    self.added = added
    self.missing = missing
    self.unchanged = unchanged
  }
}

public struct ProviderSyncApplyInput: Hashable, Sendable {
  public var providerId: String
  public var add: [ProviderModel]?
  public var remove: [String]?

  public init(providerId: String, add: [ProviderModel]? = nil, remove: [String]? = nil) {
    self.providerId = providerId
    self.add = add
    self.remove = remove
  }

  public var json: JSONValue {
    var obj: JSONObject = ["providerId": .string(providerId)]
    if let add, let encoded = try? JSONValue(encoding: add) { obj["add"] = encoded }
    if let remove { obj["remove"] = .array(remove.map(JSONValue.string)) }
    return .object(obj)
  }
}

public struct DiscoveredConfigProvider: Codable, Hashable, Sendable, Identifiable {
  public var id: String
  public var agentId: String
  public var harnessId: String
  public var sourceFile: String
  public var sourceFileName: String
  public var protocolKind: ProviderProtocol
  public var baseUrl: String
  public var hostLabel: String
  public var endpointField: String
  public var keyField: String?
  public var authKind: ProviderAuthKind
  public var keyFound: Bool
  public var keyLast4: String?
  public var headers: [String: String]?
  public var isLocal: Bool
  public var model: String?
  public var modelField: String?
  public var fastModel: String?
  public var subagentModel: String?
  public var contextWindow: Int?
  public var configKey: String?
  public var matchedPresetId: String?
  public var matchedPresetName: String?
  public var matchedProviderId: String?
  public var matchedProviderName: String?

  private enum CodingKeys: String, CodingKey {
    case id, agentId, harnessId, sourceFile, sourceFileName
    case protocolKind = "protocol"
    case baseUrl, hostLabel, endpointField, keyField, authKind, keyFound, keyLast4
    case headers, isLocal, model, modelField, fastModel, subagentModel, contextWindow
    case configKey, matchedPresetId, matchedPresetName, matchedProviderId, matchedProviderName
  }

  public init(
    id: String, agentId: String, harnessId: String, sourceFile: String, sourceFileName: String,
    protocolKind: ProviderProtocol, baseUrl: String, hostLabel: String, endpointField: String,
    keyField: String? = nil, authKind: ProviderAuthKind = .bearer, keyFound: Bool = false,
    keyLast4: String? = nil, headers: [String: String]? = nil, isLocal: Bool = false,
    model: String? = nil, modelField: String? = nil, fastModel: String? = nil,
    subagentModel: String? = nil, contextWindow: Int? = nil, configKey: String? = nil,
    matchedPresetId: String? = nil, matchedPresetName: String? = nil,
    matchedProviderId: String? = nil, matchedProviderName: String? = nil
  ) {
    self.id = id
    self.agentId = agentId
    self.harnessId = harnessId
    self.sourceFile = sourceFile
    self.sourceFileName = sourceFileName
    self.protocolKind = protocolKind
    self.baseUrl = baseUrl
    self.hostLabel = hostLabel
    self.endpointField = endpointField
    self.keyField = keyField
    self.authKind = authKind
    self.keyFound = keyFound
    self.keyLast4 = keyLast4
    self.headers = headers
    self.isLocal = isLocal
    self.model = model
    self.modelField = modelField
    self.fastModel = fastModel
    self.subagentModel = subagentModel
    self.contextWindow = contextWindow
    self.configKey = configKey
    self.matchedPresetId = matchedPresetId
    self.matchedPresetName = matchedPresetName
    self.matchedProviderId = matchedProviderId
    self.matchedProviderName = matchedProviderName
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    agentId = try c.decode(String.self, forKey: .agentId)
    harnessId = try c.decodeIfPresent(String.self, forKey: .harnessId) ?? agentId
    sourceFile = try c.decodeIfPresent(String.self, forKey: .sourceFile) ?? ""
    sourceFileName = try c.decodeIfPresent(String.self, forKey: .sourceFileName) ?? ""
    protocolKind = try c.decodeIfPresent(ProviderProtocol.self, forKey: .protocolKind) ?? .chat
    baseUrl = try c.decodeIfPresent(String.self, forKey: .baseUrl) ?? ""
    hostLabel = try c.decodeIfPresent(String.self, forKey: .hostLabel) ?? baseUrl
    endpointField = try c.decodeIfPresent(String.self, forKey: .endpointField) ?? ""
    keyField = try c.decodeIfPresent(String.self, forKey: .keyField)
    authKind = try c.decodeIfPresent(ProviderAuthKind.self, forKey: .authKind) ?? .bearer
    keyFound = try c.decodeIfPresent(Bool.self, forKey: .keyFound) ?? false
    keyLast4 = try c.decodeIfPresent(String.self, forKey: .keyLast4)
    headers = try c.decodeIfPresent([String: String].self, forKey: .headers)
    isLocal = try c.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
    model = try c.decodeIfPresent(String.self, forKey: .model)
    modelField = try c.decodeIfPresent(String.self, forKey: .modelField)
    fastModel = try c.decodeIfPresent(String.self, forKey: .fastModel)
    subagentModel = try c.decodeIfPresent(String.self, forKey: .subagentModel)
    contextWindow = try c.decodeIfPresent(Int.self, forKey: .contextWindow)
    configKey = try c.decodeIfPresent(String.self, forKey: .configKey)
    matchedPresetId = try c.decodeIfPresent(String.self, forKey: .matchedPresetId)
    matchedPresetName = try c.decodeIfPresent(String.self, forKey: .matchedPresetName)
    matchedProviderId = try c.decodeIfPresent(String.self, forKey: .matchedProviderId)
    matchedProviderName = try c.decodeIfPresent(String.self, forKey: .matchedProviderName)
  }
}

public struct ProviderImportInput: Hashable, Sendable {
  public var agentId: String
  public var discoveredId: String
  public var name: String
  public var bindAgent: Bool?

  public init(agentId: String, discoveredId: String, name: String, bindAgent: Bool? = true) {
    self.agentId = agentId
    self.discoveredId = discoveredId
    self.name = name
    self.bindAgent = bindAgent
  }

  public var json: JSONValue {
    var obj: JSONObject = [
      "agentId": .string(agentId),
      "discoveredId": .string(discoveredId),
      "name": .string(name),
    ]
    if let bindAgent { obj["bindAgent"] = .bool(bindAgent) }
    return .object(obj)
  }
}

public struct ProviderImportResult: Codable, Hashable, Sendable {
  public var provider: HostModelProvider
  public var agentId: String
}

/// A model provider bound to one agent (`agentProviders.listAll`).
public struct AgentProviderBinding: Codable, Hashable, Sendable {
  public var providerId: String
  public var mainModel: String
  public var fastModel: String?
  public var subagentModel: String?
  public var contextWindow: Int?
  public var convert: Bool?

  public init(
    providerId: String, mainModel: String = "", fastModel: String? = nil, subagentModel: String? = nil,
    contextWindow: Int? = nil, convert: Bool? = nil
  ) {
    self.providerId = providerId
    self.mainModel = mainModel
    self.fastModel = fastModel
    self.subagentModel = subagentModel
    self.contextWindow = contextWindow
    self.convert = convert
  }

  private enum CodingKeys: String, CodingKey {
    case providerId, mainModel, fastModel, subagentModel, contextWindow, convert
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    providerId = try c.decode(String.self, forKey: .providerId)
    mainModel = try c.decodeIfPresent(String.self, forKey: .mainModel) ?? ""
    fastModel = try c.decodeIfPresent(String.self, forKey: .fastModel)
    subagentModel = try c.decodeIfPresent(String.self, forKey: .subagentModel)
    contextWindow = try c.decodeIfPresent(Int.self, forKey: .contextWindow)
    convert = try c.decodeIfPresent(Bool.self, forKey: .convert)
  }
}

/// Default source remembered for new sessions of a provider-capable agent.
public struct AgentDefaultProviderChoice: Codable, Hashable, Sendable {
  public enum Kind: String, Codable, Hashable, Sendable {
    case official
    case provider
  }

  public var kind: Kind
  public var providerId: String?
  public var model: String?

  public init(kind: Kind, providerId: String? = nil, model: String? = nil) {
    self.kind = kind
    self.providerId = providerId
    self.model = model
  }

  public static func official(model: String? = nil) -> AgentDefaultProviderChoice {
    AgentDefaultProviderChoice(kind: .official, providerId: nil, model: model)
  }

  public static func provider(_ providerId: String, model: String? = nil) -> AgentDefaultProviderChoice {
    AgentDefaultProviderChoice(kind: .provider, providerId: providerId, model: model)
  }

  public var json: JSONValue {
    var obj: JSONObject = ["kind": .string(kind.rawValue)]
    if let providerId { obj["providerId"] = .string(providerId) }
    if let model { obj["model"] = .string(model) }
    return .object(obj)
  }
}

public struct AgentProvidersConfig: Codable, Hashable, Sendable {
  public var bindings: [AgentProviderBinding]
  public var defaultSelection: AgentDefaultProviderChoice?
  /// When true, official/native login and models are hidden and sessions never fall back to them.
  public var officialDisabled: Bool?

  public var isOfficialDisabled: Bool { officialDisabled == true }

  public init(
    bindings: [AgentProviderBinding] = [],
    defaultSelection: AgentDefaultProviderChoice? = nil,
    officialDisabled: Bool? = nil
  ) {
    self.bindings = bindings
    self.defaultSelection = defaultSelection
    self.officialDisabled = officialDisabled
  }

  private enum CodingKeys: String, CodingKey {
    case bindings, defaultSelection, officialDisabled
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    bindings = try c.decodeIfPresent([AgentProviderBinding].self, forKey: .bindings) ?? []
    defaultSelection = try c.decodeIfPresent(AgentDefaultProviderChoice.self, forKey: .defaultSelection)
    officialDisabled = try c.decodeIfPresent(Bool.self, forKey: .officialDisabled)
  }
}

/// Active custom model provider bound to a session (`session.provider` / `summary.provider`).
public struct SessionProviderView: Codable, Hashable, Sendable {
  public var providerId: String
  public var model: String
  public var `protocol`: ProviderProtocol?

  public init(providerId: String, model: String, protocol: ProviderProtocol? = nil) {
    self.providerId = providerId
    self.model = model
    self.`protocol` = `protocol`
  }

  public var json: JSONValue {
    var obj: JSONObject = [
      "providerId": .string(providerId),
      "model": .string(model),
    ]
    if let proto = self.`protocol` {
      obj["protocol"] = .string(proto.rawValue)
    }
    return .object(obj)
  }
}

/// Queued provider switch while a turn is running (`session.pendingProvider`).
public struct PendingSessionProvider: Codable, Hashable, Sendable {
  public var provider: SessionProviderView?
  public var sameProtocol: Bool

  public init(provider: SessionProviderView?, sameProtocol: Bool) {
    self.provider = provider
    self.sameProtocol = sameProtocol
  }
}

/// Result returned by `sessions.setProvider`.
public struct SessionProviderSwitchResult: Codable, Hashable, Sendable {
  public var applied: String
  public var provider: SessionProviderView?
  public var pending: Bool?

  public init(applied: String, provider: SessionProviderView? = nil, pending: Bool? = nil) {
    self.applied = applied
    self.provider = provider
    self.pending = pending
  }
}

/// Explicit provider parameter for session create/prepare/switch RPCs (`null` for official vs provider object).
public enum SessionProviderArg: Codable, Hashable, Sendable {
  case official
  case provider(SessionProviderView)

  public var json: JSONValue {
    switch self {
    case .official: .null
    case .provider(let view): view.json
    }
  }

  public var view: SessionProviderView? {
    switch self {
    case .official: nil
    case .provider(let view): view
    }
  }
}

/// Formatting helpers aligned with desktop `src/shared/agent-providers.ts`.
public enum ProviderFormat {
  public static let contextWindowPresets: [Int] = [64_000, 128_000, 200_000, 256_000, 400_000, 1_000_000]

  public static func contextTokens(_ tokens: Int) -> String {
    guard tokens > 0 else { return "" }
    if tokens >= 1_000_000, tokens % 1_000_000 == 0 {
      return "\(tokens / 1_000_000)M"
    }
    if tokens >= 1_000 {
      return "\(Int((Double(tokens) / 1000.0).rounded()))K"
    }
    return "\(tokens)"
  }

  public static func currencySymbol(_ code: String) -> String? {
    switch code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
    case "CNY", "RMB", "JPY": "¥"
    case "USD": "$"
    case "EUR": "€"
    case "GBP": "£"
    default: nil
    }
  }

  public static func money(_ amount: Double, currency: String) -> String {
    let fixed = String(format: "%.2f", amount)
    if let sym = currencySymbol(currency) {
      return "\(sym)\(fixed)"
    }
    return "\(fixed) \(currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())"
  }

  public static func compactPriceAmount(_ amount: Double, currency: String) -> String {
    let number: String
    if amount.isFinite, amount.rounded() == amount, let whole = GeometrySafety.finiteInt(amount) {
      number = String(whole)
    } else {
      number = String(format: "%.2g", amount)
    }
    if let sym = currencySymbol(currency) {
      return "\(sym)\(number)"
    }
    return "\(number) \(currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())"
  }

  public static func balance(_ balance: HostProviderBalance?) -> String? {
    guard let balance, let total = balance.total, total.isFinite else { return nil }
    return money(total, currency: balance.currency)
  }
}
