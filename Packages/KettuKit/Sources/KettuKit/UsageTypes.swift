import Foundation

// The usage page's data as the host serves it, and the arithmetic the page does on it: local
// days, the chosen range, and the figures, trend, heatmap and breakdowns summed from the host's
// per-day rows. Times are milliseconds since 1970.

/// Which numbers the page counts: the logs where they are on, or Kettu's record alone.
public enum UsageScope: String, Codable, Sendable {
  case computer, kettu
}

/// Where an agent's numbers come from.
public enum UsageSource: Hashable, Sendable, Codable {
  case kettu, log
  case other(String)

  public init(from decoder: any Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    switch value {
    case "kettu": self = .kettu
    case "log": self = .log
    default: self = .other(value)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .kettu: try container.encode("kettu")
    case .log: try container.encode("log")
    case .other(let value): try container.encode(value)
    }
  }
}

/// Token counts and what a sum carries beside them; `reasoning` is 0 for agents whose output
/// already includes it.
public struct TokenParts: Codable, Hashable, Sendable {
  public var input = 0
  public var output = 0
  public var reasoning = 0
  public var cacheRead = 0
  public var cacheWrite = 0
  /// The rows summed: one per request in an agent's log, or Kettu's rows.
  public var requests = 0
  /// Kettu's turns; 0 for imported logs.
  public var turns = 0
  /// Dollars over the models with a price; nil when none of them is priced.
  public var cost: Double?
  /// Tokens of the models without a price, which no cost counts.
  public var unpricedTokens = 0
  /// Dollars the cache reads saved.
  public var cacheSaved = 0.0

  public init() {}

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    input = try c.decodeIfPresent(Int.self, forKey: .input) ?? 0
    output = try c.decodeIfPresent(Int.self, forKey: .output) ?? 0
    reasoning = try c.decodeIfPresent(Int.self, forKey: .reasoning) ?? 0
    cacheRead = try c.decodeIfPresent(Int.self, forKey: .cacheRead) ?? 0
    cacheWrite = try c.decodeIfPresent(Int.self, forKey: .cacheWrite) ?? 0
    requests = try c.decodeIfPresent(Int.self, forKey: .requests) ?? 0
    turns = try c.decodeIfPresent(Int.self, forKey: .turns) ?? 0
    let rawCost = try c.decodeIfPresent(Double.self, forKey: .cost)
    cost = rawCost.flatMap { $0.isFinite ? max(0, $0) : nil }
    unpricedTokens = try c.decodeIfPresent(Int.self, forKey: .unpricedTokens) ?? 0
    cacheSaved = GeometrySafety.nonNegativeFinite(try c.decodeIfPresent(Double.self, forKey: .cacheSaved) ?? 0)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(input, forKey: .input)
    try c.encode(output, forKey: .output)
    try c.encode(reasoning, forKey: .reasoning)
    try c.encode(cacheRead, forKey: .cacheRead)
    try c.encode(cacheWrite, forKey: .cacheWrite)
    try c.encode(requests, forKey: .requests)
    try c.encode(turns, forKey: .turns)
    try c.encode(cost, forKey: .cost)
    try c.encode(unpricedTokens, forKey: .unpricedTokens)
    try c.encode(cacheSaved, forKey: .cacheSaved)
  }

  enum CodingKeys: String, CodingKey {
    case input, output, reasoning, cacheRead, cacheWrite, requests, turns, cost, unpricedTokens, cacheSaved
  }

  /// The row's total, counting reasoning only where it is reported apart from output.
  public var total: Int { input + output + reasoning + cacheRead + cacheWrite }

  public mutating func add(_ other: TokenParts) {
    input += other.input
    output += other.output
    reasoning += other.reasoning
    cacheRead += other.cacheRead
    cacheWrite += other.cacheWrite
    requests += other.requests
    turns += other.turns
    unpricedTokens += other.unpricedTokens
    cacheSaved = GeometrySafety.nonNegativeFinite(cacheSaved + GeometrySafety.nonNegativeFinite(other.cacheSaved))
    if let otherCost = other.cost, otherCost.isFinite {
      let base = self.cost.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 0
      let sum = base + max(0, otherCost)
      if sum.isFinite { self.cost = sum }
    }
  }
}

public struct DayUsage: Codable, Hashable, Sendable {
  /// Index into the request's day starts.
  public var day: Int
  public var agentId: String
  public var parts: TokenParts

  enum CodingKeys: String, CodingKey { case day, agentId }

  public init(day: Int, agentId: String, parts: TokenParts) {
    self.day = day
    self.agentId = agentId
    self.parts = parts
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    day = try c.decode(Int.self, forKey: .day)
    agentId = try c.decode(String.self, forKey: .agentId)
    parts = try TokenParts(from: decoder)
  }

  public func encode(to encoder: any Encoder) throws {
    try parts.encode(to: encoder)
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(day, forKey: .day)
    try c.encode(agentId, forKey: .agentId)
  }
}

public struct ModelUsage: Codable, Hashable, Sendable {
  public var agentId: String
  public var model: String
  public var parts: TokenParts

  enum CodingKeys: String, CodingKey { case agentId, model }

  public init(agentId: String, model: String, parts: TokenParts) {
    self.agentId = agentId
    self.model = model
    self.parts = parts
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    agentId = try c.decode(String.self, forKey: .agentId)
    model = try c.decode(String.self, forKey: .model)
    parts = try TokenParts(from: decoder)
  }

  public func encode(to encoder: any Encoder) throws {
    try parts.encode(to: encoder)
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(agentId, forKey: .agentId)
    try c.encode(model, forKey: .model)
  }
}

public struct ProjectUsage: Codable, Hashable, Sendable {
  public var agentId: String
  /// The working folder, or nil when the agent recorded none.
  public var project: String?
  /// The folder is one of Kettu's No project folders.
  public var scratch: Bool
  public var parts: TokenParts

  enum CodingKeys: String, CodingKey { case agentId, project, scratch }

  public init(agentId: String, project: String?, scratch: Bool, parts: TokenParts) {
    self.agentId = agentId
    self.project = project
    self.scratch = scratch
    self.parts = parts
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    agentId = try c.decode(String.self, forKey: .agentId)
    project = try c.decodeIfPresent(String.self, forKey: .project)
    scratch = try c.decodeIfPresent(Bool.self, forKey: .scratch) ?? false
    parts = try TokenParts(from: decoder)
  }

  public func encode(to encoder: any Encoder) throws {
    try parts.encode(to: encoder)
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(agentId, forKey: .agentId)
    try c.encode(project, forKey: .project)
    try c.encode(scratch, forKey: .scratch)
  }
}

/// A stretch of the asking device's clocks on one UTC offset, until the next zone starts.
public struct ClockZone: Codable, Hashable, Sendable {
  public var from: Double
  /// Minutes east of UTC, a multiple of 15.
  public var offset: Int

  public init(from: Double, offset: Int) {
    self.from = from
    self.offset = offset
  }
}

/// The range to sum by hour of the day, and the device's zones over it, the first from at or
/// before `from`, so each quarter hour counts into the local hour it began in.
public struct ClockRequest: Codable, Hashable, Sendable {
  public var from: Double
  public var to: Double
  public var zones: [ClockZone]

  public init(from: Double, to: Double, zones: [ClockZone]) {
    self.from = from
    self.to = to
    self.zones = zones
  }
}

/// One agent's use in one local hour of the day, 0 to 23, over the clock request's range.
public struct HourUsage: Codable, Hashable, Sendable {
  public var hour: Int
  public var agentId: String
  public var parts: TokenParts

  enum CodingKeys: String, CodingKey { case hour, agentId }

  public init(hour: Int, agentId: String, parts: TokenParts) {
    self.hour = hour
    self.agentId = agentId
    self.parts = parts
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    hour = try c.decode(Int.self, forKey: .hour)
    agentId = try c.decode(String.self, forKey: .agentId)
    parts = try TokenParts(from: decoder)
  }

  public func encode(to encoder: any Encoder) throws {
    try parts.encode(to: encoder)
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(hour, forKey: .hour)
    try c.encode(agentId, forKey: .agentId)
  }
}

/// `usage.summary`: the per-day rows for the asked days, and the range's models and projects.
public struct UsageSummary: Codable, Hashable, Sendable {
  public var days: [DayUsage]
  /// The clock request's range by hour of the day; empty when none was asked, or from a host
  /// that predates it.
  public var clock: [HourUsage]
  public var models: [ModelUsage]
  public var projects: [ProjectUsage]
  /// The source each agent counted from; an agent left out has nothing to count.
  public var sources: [String: UsageSource]
  /// The first quarter hour with usage under those sources, or nil with none.
  public var first: Double?
  /// The agents with usage under either scope, at any time.
  public var agents: [String]
  /// The date of the price list the cost was computed with.
  public var pricesAsOf: String

  enum CodingKeys: String, CodingKey { case days, clock, models, projects, sources, first, agents, pricesAsOf }

  public init(
    days: [DayUsage], clock: [HourUsage] = [], models: [ModelUsage], projects: [ProjectUsage],
    sources: [String: UsageSource], first: Double?, agents: [String], pricesAsOf: String
  ) {
    self.days = days
    self.clock = clock
    self.models = models
    self.projects = projects
    self.sources = sources
    self.first = first
    self.agents = agents
    self.pricesAsOf = pricesAsOf
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    days = try c.decode([DayUsage].self, forKey: .days)
    clock = try c.decodeIfPresent([HourUsage].self, forKey: .clock) ?? []
    models = try c.decode([ModelUsage].self, forKey: .models)
    projects = try c.decode([ProjectUsage].self, forKey: .projects)
    sources = try c.decode([String: UsageSource].self, forKey: .sources)
    first = try c.decodeIfPresent(Double.self, forKey: .first)
    agents = try c.decode([String].self, forKey: .agents)
    pricesAsOf = try c.decode(String.self, forKey: .pricesAsOf)
  }
}

/// `usage.total`: a span's tokens, in all and by agent, with what they carry beside them.
public struct UsageTotal: Codable, Hashable, Sendable {
  public var total: Int
  public var byAgent: [String: Int]
  public var requests: Int
  public var turns: Int
  public var cost: Double?
  public var unpricedTokens: Int
  public var cacheSaved: Double

  public init(
    total: Int, byAgent: [String: Int], requests: Int, turns: Int, cost: Double?, unpricedTokens: Int,
    cacheSaved: Double
  ) {
    self.total = total
    self.byAgent = byAgent
    self.requests = requests
    self.turns = turns
    self.cost = cost
    self.unpricedTokens = unpricedTokens
    self.cacheSaved = cacheSaved
  }
}

public struct ScanProgress: Codable, Hashable, Sendable {
  public var files: Int
  public var bytes: Int
  public var doneFiles: Int
  public var doneBytes: Int
}

/// One agent's logs.
public struct UsageLogStatus: Codable, Hashable, Sendable {
  public var agentId: String
  public var locations: [String]
  /// nil until a scan this run has looked.
  public var found: Bool?
  public var rows: Int
  public var first: Double?
  public var last: Double?
  public var syncedAt: Double?
  public var error: String?

  public init(
    agentId: String, locations: [String], found: Bool?, rows: Int, first: Double?, last: Double?, syncedAt: Double?,
    error: String?
  ) {
    self.agentId = agentId
    self.locations = locations
    self.found = found
    self.rows = rows
    self.first = first
    self.last = last
    self.syncedAt = syncedAt
    self.error = error
  }
}

public struct UsageStatus: Codable, Hashable, Sendable {
  public var fromComputer: Bool
  /// The scan running now, or nil.
  public var scanning: ScanProgress?
  /// When Kettu's own record starts, or nil while it is empty.
  public var recordSince: Double?
  public var logs: [UsageLogStatus]
  /// The database could not be opened, or a newer app wrote it.
  public var unavailable: Bool

  public init(
    fromComputer: Bool, scanning: ScanProgress?, recordSince: Double?, logs: [UsageLogStatus], unavailable: Bool
  ) {
    self.fromComputer = fromComputer
    self.scanning = scanning
    self.recordSince = recordSince
    self.logs = logs
    self.unavailable = unavailable
  }

  /// When the logs were last read, the latest of any agent's.
  public var syncedAt: Double? { logs.compactMap(\.syncedAt).max() }
}

/// What fills a session's context, as the agent's own report breaks it down.
public struct ContextBreakdown: Codable, Hashable, Sendable {
  public struct Category: Codable, Hashable, Sendable {
    public var name: String
    public var tokens: Int
    public var share: Double?

    public init(name: String, tokens: Int, share: Double?) {
      self.name = name
      self.tokens = tokens
      self.share = share
    }
  }

  public var model: String?
  public var used: Int
  public var size: Int
  /// In the report's order, free space and the autocompact buffer included.
  public var categories: [Category]
  /// The itemised lists that follow, such as MCP tools, memory files and skills.
  public var lists: [ContextList]
  public var observedAt: Double

  public init(model: String?, used: Int, size: Int, categories: [Category], lists: [ContextList], observedAt: Double) {
    self.model = model
    self.used = used
    self.size = size
    self.categories = categories
    self.lists = lists
    self.observedAt = observedAt
  }

  /// The sources that fill the context, in the report's order: free space and the autocompact
  /// buffer left out.
  public var sources: [Category] {
    categories.filter {
      let name = $0.name.lowercased()
      return name != "free space" && name != "autocompact buffer"
    }
  }

  /// The autocompact buffer's tokens, which the context keeps free.
  public var buffer: Int {
    categories.first { $0.name.lowercased() == "autocompact buffer" }?.tokens ?? 0
  }

  /// The itemised list a category opens into, matched by name as the report writes both.
  public func list(for category: Category) -> ContextList? {
    lists.first { $0.name.caseInsensitiveCompare(category.name) == .orderedSame && !$0.items.isEmpty }
  }
}

public struct ContextList: Codable, Hashable, Sendable {
  public struct Item: Codable, Hashable, Sendable {
    public var name: String
    public var detail: String?
    /// As reported: "~310".
    public var tokens: String

    public init(name: String, detail: String?, tokens: String) {
      self.name = name
      self.detail = detail
      self.tokens = tokens
    }
  }

  public var name: String
  public var items: [Item]

  public init(name: String, items: [Item]) {
    self.name = name
    self.items = items
  }
}

// MARK: Plan limits

extension PlanLimit {
  /// How full a window is, as the desktop colors it everywhere: under 70% used, 70 to 89%, or 90%
  /// and over or reached. It goes by the whole percentage shown beside it.
  public enum Level: Sendable { case ok, warn, bad }

  public var level: Level {
    if state == .reached { return .bad }
    let used = (usedPercent ?? 0).rounded()
    return used >= 90 ? .bad : used >= 70 ? .warn : .ok
  }

  /// Whether its reset reads as the time left, within a day, rather than when it is.
  public func resetsSoon(now: Double) -> Bool {
    guard let resetsAt else { return false }
    let left = resetsAt - now
    return left > 0 && left < 86_400_000
  }

  /// Its reset has passed, so the window has started again.
  public func isStale(now: Double) -> Bool { resetsAt.map { $0 <= now } ?? false }

  /// Used up and not yet reset.
  public func isReached(now: Double) -> Bool {
    guard resetsAt != nil, !isStale(now: now) else { return false }
    return state == .reached || (usedPercent ?? 0).rounded() >= 100
  }

  /// How long the window runs in milliseconds, which orders a card's windows; nil when its id
  /// does not say.
  public var length: Double? {
    let id = window.firstIndex(of: ":").map { String(window[window.index(after: $0)...]) } ?? window
    if let own = Self.wholePlanLengthMs(id) { return own }
    if id.hasPrefix("seven_day_") { return 7 * 86_400_000.0 }
    if id.hasPrefix("five_hour_") { return 5 * 3_600_000.0 }
    if let ending = id.firstMatch(of: #/_(five_hour|seven_day|monthly|annual|\d+_(?:minute|hour|day))$/#) {
      return Self.wholePlanLengthMs(String(ending.1))
    }
    return nil
  }

  private static func wholePlanLengthMs(_ id: String) -> Double? {
    let minute = 60_000.0
    let hour = 60 * minute
    let day = 24 * hour
    switch id {
    case "five_hour", "rolling": return 5 * hour
    case "seven_day", "weekly": return 7 * day
    case "daily": return day
    case "monthly": return 30 * day
    case "annual": return 365 * day
    default:
      let parts = id.split(separator: "_")
      guard parts.count == 2, let n = Double(parts[0]) else { return nil }
      switch parts[1] {
      case "minute": return n * minute
      case "hour": return n * hour
      case "day": return n * day
      default: return nil
      }
    }
  }

  /// A window for one model or model group, such as Claude Code's weekly Opus window,
  /// Antigravity's 5-hour or untimed window for its Gemini models, or a Codex per-model pool.
  public var model: String? {
    let id = window.firstIndex(of: ":").map { String(window[window.index(after: $0)...]) } ?? window
    for prefix in ["seven_day_", "five_hour_"] where id.hasPrefix(prefix) {
      let suffix = String(id.dropFirst(prefix.count))
      return suffix.isEmpty ? nil : suffix
    }
    if label.contains(" · "),
      let ending = id.firstMatch(
        of: #/^(.+)_(five_hour|seven_day|monthly|annual|usage|budget|unlimited|\d+_(?:minute|hour|day))$/#)
    {
      let prefix = String(ending.1)
      return prefix.isEmpty ? nil : prefix
    }
    return nil
  }

  /// The model or model group a window counts only, as its agent names it after the length in
  /// its label, "Weekly · Fable", without a closing "model"/"models": "Fable", "Gemini"; nil for
  /// a window over the whole plan.
  public var scope: String? {
    guard let model else { return nil }
    let raw = matchingScope ?? model.replacingOccurrences(of: "_", with: " ")
    let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !collapsed.isEmpty else { return nil }
    var name = collapsed.replacing(#/(?i)\s+models?$/#, with: "")
    // A model's limit counts every version of it, as its vendor names it: "Fable", not "Fable 5.2".
    name.replace(#/\s+\d+(?:\.\d+)*$/#, with: "")
    name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if name.isEmpty { name = collapsed }
    return name.prefix(1).uppercased() + name.dropFirst()
  }

  private static let wholePlanLengths: Set<String> = [
    "five_hour", "rolling", "seven_day", "weekly", "daily", "1_day", "monthly", "annual",
  ]

  private static func isWholePlanLength(_ id: String) -> Bool {
    wholePlanLengths.contains(id) || id.wholeMatch(of: #/^\d+_(?:minute|hour|day)$/#) != nil
  }

  /// The model, model group, or pool scope parsed from `window` and `label` in parity with
  /// desktop's `windowParts(limit).scope`; nil for whole-plan or non-model windows.
  var matchingScope: String? {
    let separator = " · "
    var id = window
    var currentLabel = label
    if let colon = id.firstIndex(of: ":") {
      id = String(id[id.index(after: colon)...])
      if let split = currentLabel.range(of: separator) {
        currentLabel = String(currentLabel[split.upperBound...])
      }
    }

    let named: String? =
      if let dot = currentLabel.range(of: separator) {
        String(currentLabel[dot.upperBound...])
      } else {
        nil
      }

    if Self.isWholePlanLength(id) { return nil }

    if let led = id.prefixMatch(of: #/^(?:five_hour|seven_day)_/#) {
      if let named { return named }
      if let match = currentLabel.wholeMatch(of: #/^(?:Weekly|5-hour) (.+)$/#) {
        return String(match.1)
      }
      let suffix = id[led.range.upperBound...]
      return
        suffix
        .split(separator: "_")
        .map { word in
          guard let first = word.first else { return "" }
          return first.uppercased() + word.dropFirst()
        }
        .joined(separator: " ")
    }

    if let named,
      let ending = id.firstMatch(
        of: #/_(five_hour|seven_day|monthly|annual|budget|usage|unlimited|\d+_(?:minute|hour|day))$/#),
      Self.isWholePlanLength(String(ending.1)) || ["budget", "usage", "unlimited"].contains(String(ending.1))
    {
      return named
    }

    return nil
  }
}

/// A card's windows that count the same models: the whole plan's, or one model's or group's.
public struct CardGroup: Hashable, Sendable {
  /// The model or group, nil for the whole plan's windows.
  public var scope: String?
  public var windows: [CardWindow]
}

/// Whether plan limits display the share used or the share left, matching desktop's `usage.limits`.
public enum PlanLimitDisplayMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
  /// Shows the percentage used in each plan window (0% empty to 100% full).
  case used
  /// Shows the percentage left in each plan window (100% full to 0% empty).
  case left

  public var id: String { rawValue }

  /// UserDefaults key for this device's plan-limit display mode.
  public static let storageKey = "planLimitDisplayMode"

  /// Resolves a stored raw value, falling back to `.used` when absent or unrecognized.
  public static func resolve(_ rawValue: String?) -> PlanLimitDisplayMode {
    rawValue.flatMap(Self.init(rawValue:)) ?? .used
  }

  /// Reads the stored mode from `defaults`, falling back to `.used` when absent or invalid.
  public static func current(in defaults: UserDefaults = .standard) -> PlanLimitDisplayMode {
    resolve(defaults.string(forKey: storageKey))
  }

  /// Whether rings and bars fill with the remaining share rather than the used share.
  public var showsRemaining: Bool { self == .left }

  /// Whole percentage (0...100) shown for a window's used percentage; used and left sum to 100.
  public func shownPercent(usedPercent: Int, reached: Bool = false) -> Int {
    let used = reached ? 100 : min(100, max(0, usedPercent))
    return self == .left ? max(0, 100 - used) : used
  }

  /// Normalized fill fraction (0.0...1.0) drawn by rings and progress bars under this mode.
  public func shownShare(usedPercent: Int, reached: Bool = false) -> Double {
    Double(shownPercent(usedPercent: usedPercent, reached: reached)) / 100
  }

  /// Formatted whole percentage text (for example, `"72%"` or `"28%"`).
  public func formattedPercent(usedPercent: Int, reached: Bool = false) -> String {
    "\(shownPercent(usedPercent: usedPercent, reached: reached))%"
  }
}

/// A window as a card shows it: its whole percentage, 0 once its reset has passed.
public struct CardWindow: Hashable, Sendable {
  public var limit: PlanLimit
  public var percent: Int
  public var level: PlanLimit.Level
  /// Used up: it shows when it comes back instead of its percentage.
  public var reached: Bool

  /// Whole percentage (0...100) displayed for this window under `mode`.
  public func shownPercent(in mode: PlanLimitDisplayMode) -> Int {
    mode.shownPercent(usedPercent: percent, reached: reached)
  }

  /// Normalized fill fraction (0.0...1.0) drawn by rings and progress bars under `mode`.
  public func shownShare(in mode: PlanLimitDisplayMode) -> Double {
    mode.shownShare(usedPercent: percent, reached: reached)
  }

  /// Formatted whole percentage text (for example, `"72%"` or `"28%"`) under `mode`.
  public func formattedPercent(in mode: PlanLimitDisplayMode) -> String {
    mode.formattedPercent(usedPercent: percent, reached: reached)
  }
}

enum PlanModelFamily: Hashable {
  case gemini, claude, gpt
}

extension CardGroup {
  /// Model families referenced by this group's scope, window ids, labels, or explicit model lists.
  var modelFamilies: Set<PlanModelFamily> {
    var families: Set<PlanModelFamily> = []
    for window in windows {
      let listed = (window.limit.models ?? [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let tokens = [PlanLimit].words(listed.map(Optional.some) + [scope, window.limit.window, window.limit.label])
      families.formUnion([PlanLimit].modelFamilies(tokens))
    }
    return families
  }
}

private struct AnalyzedPlanLimit {
  let limit: PlanLimit
  let isGrouped: Bool
  let isScoped: Bool
  let exactModel: Bool
  let exactScope: Bool
  let familyPool: Bool
  let sameFamily: Bool
  let disjointFamily: Bool
}

extension [PlanLimit] {
  /// The windows with a percentage, the longest first; a window for one model after the window
  /// it narrows, and one of unknown length last.
  public func cardWindows(now: Double) -> [CardWindow] {
    let ordered = enumerated().filter { $0.element.usedPercent != nil }.sorted { a, b in
      let (la, lb) = (a.element.length ?? -1, b.element.length ?? -1)
      if la != lb { return la > lb }
      let (ma, mb) = (a.element.model != nil, b.element.model != nil)
      if ma != mb { return !ma }
      return a.offset < b.offset
    }
    return ordered.map { _, limit in
      let stale = limit.isStale(now: now)
      return CardWindow(
        limit: limit, percent: stale ? 0 : Int((limit.usedPercent ?? 0).rounded()), level: stale ? .ok : limit.level,
        reached: limit.isReached(now: now))
    }
  }

  /// The windows as a card lists them: the whole plan's first, then each model's or group's in the
  /// order the agent first names them, each the longest first. Matching scopes are grouped
  /// case-insensitively (normalizing whitespace and `and`/`&`) so 7-day and 5-hour windows from the
  /// same model pool never split or reorder across pools.
  public func cardGroups(now: Double) -> [CardGroup] {
    var indexedGroups: [(key: String?, scope: String?, entries: [(offset: Int, window: CardWindow)])] = []
    for (offset, limit) in enumerated() where limit.usedPercent != nil {
      let stale = limit.isStale(now: now)
      let cardWindow = CardWindow(
        limit: limit,
        percent: stale ? 0 : Int((limit.usedPercent ?? 0).rounded()),
        level: stale ? .ok : limit.level,
        reached: limit.isReached(now: now))
      let scope = limit.scope
      let key = scope.map(Self.normalizedScopeKey)
      if let index = indexedGroups.firstIndex(where: { $0.key == key }) {
        indexedGroups[index].entries.append((offset, cardWindow))
      } else {
        indexedGroups.append((key: key, scope: scope, entries: [(offset, cardWindow)]))
      }
    }

    let orderedGroups = indexedGroups.filter { $0.key == nil } + indexedGroups.filter { $0.key != nil }
    return orderedGroups.map { group in
      let sorted = group.entries.sorted { a, b in
        let (la, lb) = (a.window.limit.length ?? -1, b.window.limit.length ?? -1)
        if la != lb { return la > lb }
        let (ma, mb) = (a.window.limit.model != nil, b.window.limit.model != nil)
        if ma != mb { return !ma }
        return a.offset < b.offset
      }
      return CardGroup(scope: group.scope, windows: sorted.map(\.window))
    }
  }

  /// Canonical comparison key for grouping and matching pool scopes across casing, spacing, and
  /// `and`/`&` formatting variations.
  static func normalizedScopeKey(_ scope: String) -> String {
    let collapsed =
      scope
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
      .lowercased()
    return
      collapsed
      .replacing(#/\s+models?$/#, with: "")
      .replacing(#/\s*(?:&|\band\b)\s*/#, with: " and ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The fullest window, a used-up one first; the card's headline.
  public func tightest(now: Double) -> CardWindow? {
    cardWindows(now: now).max { a, b in
      a.reached != b.reached ? !a.reached : a.percent < b.percent
    }
  }

  /// The fullest window that runs `length` milliseconds, such as a week, a used-up one first.
  public func tightest(now: Double, length: Double) -> CardWindow? {
    cardWindows(now: now).filter { $0.limit.length == length }.max { a, b in
      a.reached != b.reached ? !a.reached : a.percent < b.percent
    }
  }

  private static let effortWords: Set<String> = [
    "low", "medium", "high", "xhigh", "minimal", "max", "thinking",
  ]
  private static let orchestratorCodenames = ["neon", "carbon", "argon", "hydrogen"]
  private static let pureFamilyBranch: [String: PlanModelFamily] = [
    "gemini": .gemini,
    "claude": .claude,
    "gpt": .gpt,
    "chatgpt": .gpt,
    "openai": .gpt,
  ]

  /// The windows that hold back a session on the model `option` has chosen. A per-model window,
  /// such as `seven_day_fable` or a Codex pool, counts only on a model that names it, so a used-up
  /// Fable week does not stop Opus; a window naming none of the menu's models or families counts
  /// for all of them, and so does every window when the model is not known. Model-pool windows
  /// (such as Antigravity's Gemini Models vs Claude and GPT models) match by explicit model list,
  /// scope branch, or model family, and never fall back across disjoint model families.
  public func holding(_ option: ConfigOption?) -> [PlanLimit] {
    guard let option, case .string(let selected) = option.value else { return self }
    let rawValue = selected.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !rawValue.isEmpty else { return self }

    let choices = option.choices ?? []
    let baseValue = Self.stripEffortValue(rawValue).lowercased()
    let current =
      choices.first(where: { $0.value == rawValue })
      ?? choices.first(where: { $0.modelId == rawValue })
      ?? choices.first(where: {
        $0.value.lowercased() == baseValue || $0.modelId?.lowercased() == baseValue
      })

    let known = Self.words([rawValue] + choices.flatMap { [$0.value, $0.name, $0.modelId] })
    let ownIdentity =
      if let current {
        Self.words([rawValue, current.value, current.name, current.modelId])
      } else {
        Self.words([rawValue])
      }
    // Only inspect choice description when the model's own id and name do not establish its family
    // (e.g. a "Default" alias whose description names the resolved model).
    let own: Set<String> =
      if Self.modelFamilies(ownIdentity).isEmpty, let description = current?.description, !description.isEmpty {
        Self.words([rawValue, current?.value, current?.name, current?.modelId, description])
      } else {
        ownIdentity
      }
    let ownFamilies = Self.modelFamilies(own)

    let analyzed: [AnalyzedPlanLimit] = map { limit in
      let listed = (limit.models ?? [])
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      let scope = limit.matchingScope
      let branches = scope.map(Self.scopeBranches) ?? []
      let families = Self.modelFamilies(Self.words(listed.map(Optional.some) + [scope]))
      let poolFamilies = Self.familyPoolFamilies(branches)
      let scopeKnown = !branches.isEmpty && branches.contains { $0.allSatisfy(known.contains) }
      let isGrouped = !listed.isEmpty
      let isScoped = isGrouped || (scope != nil && (!families.isEmpty || scopeKnown))
      let exactModel = isGrouped && listed.contains { Self.matchesModelName(own, $0) }
      let exactScope = !branches.isEmpty && Self.matchesScopeBranches(own, branches)
      let familyPool = Self.hasFamilyOverlap(ownFamilies, poolFamilies)
      let sameFamily = Self.hasFamilyOverlap(ownFamilies, families)
      let disjointFamily = !ownFamilies.isEmpty && !families.isEmpty && !sameFamily
      return AnalyzedPlanLimit(
        limit: limit,
        isGrouped: isGrouped,
        isScoped: isScoped,
        exactModel: exactModel,
        exactScope: exactScope,
        familyPool: familyPool,
        sameFamily: sameFamily,
        disjointFamily: disjointFamily
      )
    }

    let hasExactGroupedModel = analyzed.contains { $0.isGrouped && $0.exactModel }
    let hasExactGroupedScope = !hasExactGroupedModel && analyzed.contains { $0.isGrouped && $0.exactScope }
    let hasFamilyGrouped =
      !hasExactGroupedModel
      && !hasExactGroupedScope
      && analyzed.contains { $0.isGrouped && ($0.familyPool || $0.sameFamily) }

    return analyzed.compactMap { entry in
      if !entry.isScoped { return entry.limit }
      if entry.isGrouped {
        if hasExactGroupedModel { return entry.exactModel ? entry.limit : nil }
        if hasExactGroupedScope { return entry.exactScope ? entry.limit : nil }
        if hasFamilyGrouped { return (entry.familyPool || entry.sameFamily) ? entry.limit : nil }
        if entry.disjointFamily { return nil }
        return ownFamilies.isEmpty ? entry.limit : nil
      }
      return (entry.exactScope || entry.familyPool) ? entry.limit : nil
    }
  }

  private static func normalizeVersion(_ text: String) -> String {
    // Most names have no such version, and the pattern costs far more than a look for one.
    guard text.contains(".0") else { return text }
    return text.replacing(#/(\d+)\.0(?=$|[^0-9])/#) { match in
      String(match.1)
    }
  }

  private static func wordList(_ texts: [String?]) -> [String] {
    texts
      .compactMap { $0.map(normalizeVersion) }
      .joined(separator: " ")
      .lowercased()
      .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
      .map(String.init)
  }

  static func words(_ texts: [String?]) -> Set<String> {
    Set(wordList(texts))
  }

  private static func stripEffortTokens(_ tokens: [String]) -> [String] {
    var end = tokens.count
    while end > 0 && effortWords.contains(tokens[end - 1]) {
      end -= 1
    }
    if end == 0 || end == tokens.count { return tokens }
    let core = [String](tokens[..<end])
    return core.contains(where: { word in !word.allSatisfy { $0.isASCII && $0.isNumber } }) ? core : tokens
  }

  /// Strips trailing effort suffixes such as `(high)` or `-xhigh` in strictly O(N) time without
  /// nested-quantifier regex backtracking.
  private static func stripEffortValue(_ value: String) -> String {
    var slice = value[...]
    while !slice.isEmpty {
      if slice.last == ")" {
        var idx = slice.index(before: slice.endIndex)
        while idx > slice.startIndex, slice[slice.index(before: idx)].isWhitespace {
          idx = slice.index(before: idx)
        }
        let wordEnd = idx
        while idx > slice.startIndex, slice[slice.index(before: idx)].isLetter {
          idx = slice.index(before: idx)
        }
        let word = slice[idx..<wordEnd].lowercased()
        guard effortWords.contains(word) else { break }
        while idx > slice.startIndex, slice[slice.index(before: idx)].isWhitespace {
          idx = slice.index(before: idx)
        }
        guard idx > slice.startIndex, slice[slice.index(before: idx)] == "(" else { break }
        idx = slice.index(before: idx)
        while idx > slice.startIndex, slice[slice.index(before: idx)].isWhitespace {
          idx = slice.index(before: idx)
        }
        slice = slice[..<idx]
        continue
      }

      var idx = slice.endIndex
      while idx > slice.startIndex, slice[slice.index(before: idx)].isLetter {
        idx = slice.index(before: idx)
      }
      let word = slice[idx..<slice.endIndex].lowercased()
      guard effortWords.contains(word), idx > slice.startIndex else { break }
      let sepEnd = idx
      while idx > slice.startIndex {
        let prev = slice[slice.index(before: idx)]
        if prev == "-" || prev == "_" || prev.isWhitespace {
          idx = slice.index(before: idx)
        } else {
          break
        }
      }
      guard idx < sepEnd else { break }
      slice = slice[..<idx]
    }
    return slice.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func matchesModelName(_ own: Set<String>, _ name: String) -> Bool {
    let tokens = wordList([name])
    guard !tokens.isEmpty else { return false }
    if tokens.allSatisfy(own.contains) { return true }
    let core = stripEffortTokens(tokens)
    return core.count < tokens.count && core.allSatisfy(own.contains)
  }

  static func modelFamilies(_ tokens: Set<String>) -> Set<PlanModelFamily> {
    var families: Set<PlanModelFamily> = []
    if tokens.contains("gemini")
      || (tokens.contains("orchestrator") && orchestratorCodenames.contains(where: tokens.contains))
    {
      families.insert(.gemini)
    }
    if tokens.contains("claude") || tokens.contains("opus") || tokens.contains("sonnet")
      || tokens.contains("haiku") || tokens.contains("fable")
    {
      families.insert(.claude)
    }
    if tokens.contains("gpt") || tokens.contains("chatgpt") || tokens.contains("openai")
      || tokens.contains("codex") || tokens.contains("o1") || tokens.contains("o3")
      || tokens.contains("o4")
      || tokens.contains(where: { word in
        word.hasPrefix("gpt") && word.dropFirst(3).first.map { $0.isASCII && $0.isNumber } == true
      })
    {
      families.insert(.gpt)
    }
    return families
  }

  private static func hasFamilyOverlap(_ a: Set<PlanModelFamily>, _ b: Set<PlanModelFamily>) -> Bool {
    !a.isEmpty && !b.isEmpty && !a.isDisjoint(with: b)
  }

  private static func scopeBranches(_ scope: String) -> [[String]] {
    let stripped = scope.replacing(#/(?i)\s+models?$/#, with: "")
    return
      stripped
      .split(separator: #/(?i)\s*(?:,|\/|&|\band\b|\bor\b)\s*/#)
      .map { part in
        let cleaned = String(part).replacing(#/(?i)\s+models?$/#, with: "")
        return wordList([cleaned])
      }
      .filter { !$0.isEmpty }
  }

  private static func familyPoolFamilies(_ branches: [[String]]) -> Set<PlanModelFamily> {
    var families: Set<PlanModelFamily> = []
    for branch in branches where branch.count == 1 {
      if let family = pureFamilyBranch[branch[0]] {
        families.insert(family)
      }
    }
    return families
  }

  private static func matchesScopeBranches(_ own: Set<String>, _ branches: [[String]]) -> Bool {
    branches.contains { branch in
      !branch.isEmpty && branch.allSatisfy(own.contains)
    }
  }
}

/// What a card writes for an account's money: the wallets in the first wallet's currency, summed,
/// so an account that holds a balance and a bonus in yuan shows one amount.
public struct BalanceTotal: Hashable, Sendable {
  public var amount: Double
  public var currency: String
  /// Every wallet, each in its own currency, for what is read out beside the amount.
  public var wallets: [ProviderBalance]
}

extension [ProviderBalance] {
  /// Nil without any wallet.
  public var total: BalanceTotal? {
    guard let first else { return nil }
    let amount = filter { $0.currency == first.currency }.reduce(0) { $0 + $1.amount }
    return BalanceTotal(amount: amount, currency: first.currency, wallets: self)
  }
}

/// An account's rate-limit reset credits as its card shows them, from whichever of its agents read
/// them last, since the credits are the account's wherever it is signed in.
public struct AccountResets: Hashable, Sendable {
  /// How many it holds; 0 when only why they could not be read is known.
  public var count: Int
  /// The soonest to run out first; nil while their expiries are unknown.
  public var each: [PlanResets.Credit]?
  /// `sign-in-expired`, `details` or `failed`, as the host words why the last read fell short.
  public var error: String?
  public var observedAt: Double
  /// The computer and agent that read them, which a credit is spent through.
  public var hostId: String
  public var agentId: String

  /// What `agent` read; nil when it holds none and reports nothing wrong.
  public init?(_ agent: AgentStatus, hostId: String) {
    let held = agent.resets.flatMap { $0.count > 0 ? $0 : nil }
    guard held != nil || agent.resetsError != nil else { return nil }
    count = held?.count ?? 0
    each = held?.each
    error = agent.resetsError
    observedAt = held?.observedAt ?? 0
    self.hostId = hostId
    self.agentId = agent.id
  }

  /// The later of two readings of one account's credits.
  public static func newer(_ a: AccountResets?, _ b: AccountResets?) -> AccountResets? {
    guard let a, let b else { return a ?? b }
    return b.observedAt > a.observedAt ? b : a
  }

  /// A credit can be named, so one can be spent: never while their expiries are unknown, since
  /// the confirmation could not say which one goes.
  public var spendable: Bool { count > 0 && each?.isEmpty == false }
}

extension AgentAccount {
  /// The plan for a badge, without the brand the agent's mark shows: "Max" of "Claude Max",
  /// "Plus" of "ChatGPT Plus"; nil when the account is not a subscription.
  public var planTier: String? {
    guard kind == "account" else { return nil }
    let plan = label.trimmingCharacters(in: .whitespaces).split(separator: " ").dropFirst().joined(separator: " ")
    guard !plan.isEmpty else { return nil }
    return Self.joining(plan, tier)
  }

  /// The whole plan, brand and tier, as a plan card is titled: "Claude Max", "ChatGPT Pro"; nil
  /// when the account is not a subscription or names no plan beyond its brand.
  public var planName: String? {
    guard let planTier, let brand = label.trimmingCharacters(in: .whitespaces).split(separator: " ").first else {
      return nil
    }
    return "\(brand) \(planTier)"
  }

  /// A plan with its tier once. Claude's Max is named by its tier: 5x is Max, and 10x and 20x
  /// are Ultra.
  static func joining(_ plan: String, _ tier: String?) -> String {
    let extra = tier?.trimmingCharacters(in: .whitespaces)
    let names = ["5x": "Max", "10x": "Ultra", "20x": "Ultra"]
    if let match = plan.wholeMatch(of: #/(?i)(.*\b)max(?:\s+(\d+x))?/#),
      let named = names[(match.2.map(String.init) ?? extra ?? "").lowercased()]
    {
      return "\(match.1)\(named)"
    }
    guard let extra, !extra.isEmpty, !plan.lowercased().contains(extra.lowercased()),
      plan.wholeMatch(of: #/(?i).*\bultra/#) == nil
    else { return plan }
    return "\(plan) \(extra)"
  }
}

extension [AgentStatus] {
  /// The agents whose plans the page lists: each with plan limits, and each other with usage.
  public func planAgents(used: [String]) -> [AgentStatus] {
    filter { !$0.limits.isEmpty || used.contains($0.id) }
  }
}

// MARK: Ranges and days

/// The range the page shows: the last n days counted back from today, all time, or two days.
public enum UsageRange: Hashable, Sendable {
  case days(Int)
  case all
  /// Local day starts, both ends included.
  case custom(from: Double, to: Double)

  public static let presets: [UsageRange] = [.days(1), .days(7), .days(30), .days(90), .days(365), .all]
  /// The six quick ranges filling the Usage range bar (`Today · 7d · 30d · 90d · 1y · All`).
  public static let segments: [UsageRange] = [.days(1), .days(7), .days(30), .days(90), .days(365), .all]
}

/// Local days as [from, to): day starts, `to` the day after the last.
public struct DayRange: Hashable, Sendable {
  public var from: Double
  public var to: Double

  public init(from: Double, to: Double) {
    self.from = from
    self.to = to
  }
}

/// What the figures, the trend and the breakdowns count.
public enum UsageMetric: String, CaseIterable, Sendable {
  case tokens, requests, cost

  /// What it counts under the scope: Kettu's turns stand in for requests there.
  public func kind(_ scope: UsageScope) -> Kind {
    switch self {
    case .tokens: .tokens
    case .requests: scope == .kettu ? .turns : .requests
    case .cost: .cost
    }
  }

  public enum Kind: Sendable { case tokens, requests, turns, cost }

  /// A sum in the metric; cost is nil when nothing in it had a price.
  public func value(_ parts: TokenParts, _ scope: UsageScope) -> Double? {
    switch kind(scope) {
    case .tokens: Double(max(0, parts.total))
    case .requests: Double(max(0, parts.requests))
    case .turns: Double(max(0, parts.turns))
    case .cost: parts.cost.flatMap { $0.isFinite ? max(0, $0) : nil }
    }
  }
}

/// A calendar range picker preset: a period that starts where the calendar's does.
public struct UsagePreset: Hashable, Sendable {
  public enum Period: Sendable, CaseIterable { case yesterday, thisWeek, lastWeek, thisMonth, lastMonth, thisYear }

  public var period: Period
  /// Local day starts, both ends included.
  public var from: Double
  public var to: Double
}

/// One local day's sums, or one hour's when summed over hour starts.
public struct DayTotal: Hashable, Sendable {
  public var day: Double
  public var total = 0
  public var parts = TokenParts()
  public var byAgent: [String: Int] = [:]
  public var agentParts: [String: TokenParts] = [:]
}

/// The range's figures in the chosen metric.
public struct UsageFigures: Hashable, Sendable {
  public var total = 0.0
  /// The range's tokens, whatever the metric.
  public var tokens = 0
  public var parts = TokenParts()
  public var days = 0
  public var activeDays = 0
  /// Over the active days; nil with none.
  public var average: Double?
  /// The day with the most of the metric, the first of equals.
  public var peak: Peak?
  /// Cache reads over the whole input side; nil with no input.
  public var cacheShare: Double?
  public var priced = false

  public struct Peak: Hashable, Sendable {
    public var day: Double
    public var total: Double
  }
}

/// A bar of the trend: its first day and the day after its last.
public struct TrendBar: Hashable, Sendable {
  public var from: Double
  public var to: Double
  public var total = 0.0
  public var byAgent: [String: Double] = [:]
}

public enum TrendUnit: Sendable { case hour, day, week, month }

/// A breakdown row: an agent by its id, a model, or a project folder.
public struct BreakdownRow: Hashable, Sendable, Identifiable {
  public var key: String
  /// The model, or the project's folder name; nil for an agent, an unknown model, or a scratch
  /// or unknown project.
  public var name: String?
  public var path: String?
  /// The row's tokens, which rank rows a metric cannot price.
  public var total = 0
  /// The row's value in the metric; nil for a row no price covers.
  public var value: Double?

  public var id: String { key }
}

/// What the breakdown's rows past the first few add up to, folded into one.
public struct RestRow: Hashable, Sendable {
  public var count: Int
  public var total: Int
  /// Nil when no price covers any of them.
  public var value: Double?
}

/// Runs of days with usage: the one up to today and the longest, both ends included.
public struct Streaks: Hashable, Sendable {
  public struct Run: Hashable, Sendable {
    public var days: Int
    public var from: Double
    public var to: Double
  }

  public var current = 0
  public var longest: Run?
}

/// The page's arithmetic on local days, in one calendar.
public struct UsageCalendar: Sendable {
  public var calendar: Calendar

  public static let heatmapWeeks = 53
  /// Up to this many days the trend has a bar per day, beyond it one per week.
  public static let dailyBars = 92
  /// Up to this many days, two years, a bar per week, beyond it one per month.
  public static let weeklyDays = 731
  public static let breakdownRows = 5
  /// Days the hours of the day cover when the range is one day, whose trend is by hour already.
  public static let clockDays = 30

  public init(_ calendar: Calendar = .current) {
    self.calendar = calendar
  }

  private func date(_ at: Double) -> Date { Date(timeIntervalSince1970: GeometrySafety.finite(at) / 1000) }
  private func millis(_ date: Date) -> Double {
    let ms = (date.timeIntervalSince1970 * 1000).rounded()
    return ms.isFinite ? ms : 0
  }

  /// The locale's first day of the week, 0 for Sunday.
  public var firstWeekday: Int { ((calendar.firstWeekday - 1) % 7 + 7) % 7 }

  /// The start of the local day `at` falls in.
  public func day(of at: Double) -> Double {
    guard at.isFinite else { return 0 }
    return millis(calendar.startOfDay(for: date(at)))
  }

  /// `n` local days after `day`, through daylight saving changes.
  public func add(days n: Int, to day: Double) -> Double {
    guard day.isFinite else { return 0 }
    return millis(calendar.date(byAdding: .day, value: n, to: date(day)) ?? date(day))
  }

  public func weekStart(of day: Double) -> Double {
    guard day.isFinite else { return 0 }
    let weekday = ((calendar.component(.weekday, from: date(day)) - 1) % 7 + 7) % 7
    return add(days: -((weekday - firstWeekday + 7) % 7), to: day)
  }

  public func monthStart(of day: Double) -> Double {
    guard day.isFinite else { return 0 }
    let parts = calendar.dateComponents([.year, .month], from: date(day))
    return millis(calendar.date(from: parts) ?? date(day))
  }

  public func yearStart(of day: Double) -> Double {
    guard day.isFinite else { return 0 }
    let parts = calendar.dateComponents([.year], from: date(day))
    return millis(calendar.date(from: parts) ?? date(day))
  }

  /// Whole local days from `from` to `to`.
  public func days(from: Double, to: Double) -> Int {
    guard from.isFinite, to.isFinite else { return 0 }
    return GeometrySafety.safeInt((to - from) / 86_400_000, in: Int.min...Int.max)
  }

  public func range(_ choice: UsageRange, today: Double, first: Double?) -> DayRange {
    let safeToday = today.isFinite ? today : 0
    let to = add(days: 1, to: safeToday)
    switch choice {
    case .custom(let from, let last):
      let safeFrom = from.isFinite ? from : safeToday
      let safeLast = last.isFinite ? last : safeFrom
      let start = min(safeFrom, safeLast)
      let end = max(safeFrom, safeLast)
      return DayRange(from: start, to: add(days: 1, to: end))
    case .all:
      let start = first.flatMap { $0.isFinite ? min(day(of: $0), safeToday) : nil } ?? safeToday
      return DayRange(from: start, to: to)
    case .days(let n):
      let count = max(1, n)
      return DayRange(from: add(days: 1 - count, to: safeToday), to: to)
    }
  }

  /// The heatmap's days: 53 week columns, the last one this week's.
  public func heatmapRange(today: Double) -> DayRange {
    let safeToday = today.isFinite ? today : 0
    return DayRange(
      from: add(days: -(Self.heatmapWeeks - 1) * 7, to: weekStart(of: safeToday)),
      to: add(days: 1, to: safeToday)
    )
  }

  /// The day starts of [from, to), and `to` itself: n days take n + 1 values.
  public func dayStarts(_ range: DayRange) -> [Double] {
    guard range.from.isFinite, range.to.isFinite else { return [] }
    guard range.from < range.to else { return [range.from] }
    var starts: [Double] = []
    var day = range.from
    while day < range.to {
      starts.append(day)
      let next = add(days: 1, to: day)
      guard next > day else { break }
      day = next
    }
    starts.append(range.to)
    return starts
  }

  /// Whether the range is one local day, which the trend shows by the hour.
  public func isOneDay(_ range: DayRange) -> Bool {
    guard range.from.isFinite, range.to.isFinite, range.from < range.to else { return false }
    return add(days: 1, to: range.from) == range.to
  }

  /// The local hour starts of [from, to), and `to` itself, ascending; a day the clocks change
  /// on has 23 or 25.
  public func hourStarts(_ range: DayRange) -> [Double] {
    guard range.from.isFinite, range.to.isFinite else { return [] }
    guard range.from < range.to else { return [range.from] }
    let hour = 3_600_000.0
    let day = calendar.dateComponents([.year, .month, .day], from: date(range.from))
    var starts = [range.from]
    var last = range.from
    var n = 1
    // Cap wall-clock probes so malformed multi-day ranges still terminate quickly.
    let maxHours = max(48, min(720, Int(((range.to - range.from) / hour).rounded(.up)) + 4))
    while last < range.to, n <= maxHours {
      var wall = day
      wall.hour = n
      // A skipped hour lands on the next one; a repeated one leaves a gap of two, filled below.
      let candidate = calendar.date(from: wall).map(millis) ?? range.to
      let next = min(candidate.isFinite ? candidate : range.to, range.to)
      while next - last > hour {
        last += hour
        starts.append(last)
      }
      if next > last {
        starts.append(next)
        last = next
      } else {
        let stepped = min(last + hour, range.to)
        guard stepped > last else { break }
        starts.append(stepped)
        last = stepped
      }
      n += 1
    }
    if let tail = starts.last, tail < range.to {
      starts.append(range.to)
    }
    return starts
  }

  /// Each requested day's totals for the agent the filter keeps (nil for all); days with
  /// nothing are zero.
  public func dayTotals(_ summary: UsageSummary, starts: [Double], agent: String?) -> [DayTotal] {
    guard starts.count >= 2 else { return [] }
    var days = starts.dropLast().map { DayTotal(day: $0) }
    for row in summary.days where agent == nil || row.agentId == agent {
      guard days.indices.contains(row.day) else { continue }
      let total = max(0, row.parts.total)
      days[row.day].total += total
      days[row.day].byAgent[row.agentId, default: 0] += total
      days[row.day].agentParts[row.agentId, default: TokenParts()].add(row.parts)
      days[row.day].parts.add(row.parts)
    }
    return days
  }

  public func figures(
    _ days: [DayTotal], range: DayRange, metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> UsageFigures {
    guard range.from.isFinite, range.to.isFinite, range.from < range.to else { return UsageFigures() }
    var facts = UsageFigures()
    for day in days where day.day.isFinite && day.day >= range.from && day.day < range.to {
      facts.days += 1
      guard day.total > 0 else { continue }
      facts.activeDays += 1
      facts.tokens += day.total
      facts.parts.add(day.parts)
      if let cost = day.parts.cost, cost.isFinite { facts.priced = true }
      let value = GeometrySafety.nonNegativeFinite(metric.value(day.parts, scope) ?? 0)
      facts.total += value
      if value > 0, value > (facts.peak?.total ?? 0) { facts.peak = UsageFigures.Peak(day: day.day, total: value) }
    }
    let inputSide = facts.parts.input + facts.parts.cacheRead + facts.parts.cacheWrite
    facts.average = facts.activeDays > 0 ? facts.total / Double(facts.activeDays) : nil
    facts.cacheShare = inputSide > 0 ? Double(facts.parts.cacheRead) / Double(inputSide) : nil
    return facts
  }

  /// A bar per day for a range up to `dailyBars` days, per week up to `weeklyDays`, else per
  /// month, clipped to the range, in the chosen metric.
  public func trend(
    _ days: [DayTotal], range: DayRange, metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> (unit: TrendUnit, bars: [TrendBar]) {
    guard range.from.isFinite, range.to.isFinite, range.from < range.to else { return (.day, []) }
    let inRange = days.filter { $0.day.isFinite && $0.day >= range.from && $0.day < range.to }
    let unit: TrendUnit =
      inRange.count > Self.weeklyDays ? .month : inRange.count > Self.dailyBars ? .week : .day
    var bars: [TrendBar] = []
    for day in inRange {
      let start: Double
      switch unit {
      case .week: start = max(weekStart(of: day.day), range.from)
      case .month: start = max(monthStart(of: day.day), range.from)
      default: start = day.day
      }
      if bars.last?.from != start { bars.append(TrendBar(from: start, to: start)) }
      bars[bars.count - 1].to = max(start, add(days: 1, to: day.day))
      bars[bars.count - 1].total += GeometrySafety.nonNegativeFinite(metric.value(day.parts, scope) ?? 0)
      for (agentId, parts) in day.agentParts {
        bars[bars.count - 1].byAgent[agentId, default: 0] += GeometrySafety.nonNegativeFinite(
          metric.value(parts, scope) ?? 0
        )
      }
    }
    return (unit, bars)
  }

  /// A bar per hour, from the totals `dayTotals` sums over `hourStarts`.
  public func hourBars(
    _ hours: [DayTotal], starts: [Double], metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> [TrendBar] {
    hours.enumerated().map { index, hour in
      let from = GeometrySafety.finite(hour.day)
      let next = index + 1 < starts.count && starts[index + 1].isFinite ? starts[index + 1] : from + 3_600_000
      return TrendBar(
        from: from,
        to: max(from, next),
        total: GeometrySafety.nonNegativeFinite(metric.value(hour.parts, scope) ?? 0),
        byAgent: hour.agentParts.mapValues { GeometrySafety.nonNegativeFinite(metric.value($0, scope) ?? 0) }
      )
    }
  }

  /// The days the time of day covers: the range, or the last 30 days for a one-day range.
  public func clockRange(_ range: DayRange) -> DayRange {
    guard range.from.isFinite, range.to.isFinite else { return DayRange(from: 0, to: 0) }
    let normalized = range.from <= range.to ? range : DayRange(from: range.to, to: range.from)
    return isOneDay(normalized)
      ? DayRange(from: add(days: -Self.clockDays, to: normalized.to), to: normalized.to) : normalized
  }

  /// The calendar's time zones over [from, to), each from the quarter hour its offset starts, for
  /// the host to sum the hours of the day by. A change is looked for a day at a time and found
  /// to the quarter hour.
  public func clockZones(from: Double, to: Double) -> [ClockZone] {
    let quarter = 900_000.0
    let zone = calendar.timeZone
    let safeFrom = GeometrySafety.finite(from)
    let safeTo = max(safeFrom, GeometrySafety.finite(to, fallback: safeFrom))
    func offset(_ at: Double) -> Int { zone.secondsFromGMT(for: date(at)) / 60 }
    let start = (safeFrom / quarter).rounded(.down) * quarter
    var zones = [ClockZone(from: start, offset: offset(start))]
    var at = safeFrom
    while at < safeTo {
      let next = min(at + 86_400_000, safeTo)
      let current = zones[zones.count - 1].offset
      if offset(next) != current {
        var low = (at / quarter).rounded(.down)
        var high = (next / quarter).rounded(.up)
        while high - low > 1 {
          let middle = ((low + high) / 2).rounded(.down)
          if offset(middle * quarter) == current { low = middle } else { high = middle }
        }
        zones.append(ClockZone(from: high * quarter, offset: offset(high * quarter)))
      }
      at = next
    }
    return zones
  }

  /// The hours of a one-day range begun by `now`, as the range its figures cover.
  public func hoursSoFar(_ starts: [Double], now: Double) -> DayRange {
    let safeNow = GeometrySafety.finite(now)
    let finiteStarts = starts.filter(\.isFinite)
    guard let first = finiteStarts.first, let last = finiteStarts.last else {
      return DayRange(from: safeNow, to: safeNow)
    }
    let end = finiteStarts.dropFirst().first { $0 > safeNow } ?? last
    return DayRange(from: first, to: max(first, end))
  }

  /// Runs of days with usage in the range. Today may still bring usage, so a run through
  /// yesterday holds until it ends.
  public func streaks(_ days: [DayTotal], range: DayRange, today: Double) -> Streaks {
    guard range.from.isFinite, range.to.isFinite, range.from < range.to else { return Streaks() }
    let inRange = days.filter { $0.day.isFinite && $0.day >= range.from && $0.day < range.to }
    var result = Streaks()
    var run = 0
    var start = 0.0
    for day in inRange {
      guard day.total > 0 else {
        run = 0
        continue
      }
      if run == 0 { start = day.day }
      run += 1
      if run > (result.longest?.days ?? 0) { result.longest = Streaks.Run(days: run, from: start, to: day.day) }
    }
    var last = inRange.count - 1
    if last >= 0, inRange[last].day == today, inRange[last].total <= 0 { last -= 1 }
    while last >= 0, inRange[last].total > 0 {
      result.current += 1
      last -= 1
    }
    return result
  }

  /// The weekday with the most of the metric in the range, 0 for Sunday, and its share; among
  /// equals the first from the week's first day. Nil when no day has any.
  public func busiestWeekday(
    _ days: [DayTotal], range: DayRange, metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> (weekday: Int, share: Double)? {
    guard range.from.isFinite, range.to.isFinite, range.from < range.to else { return nil }
    var sums = [Double](repeating: 0, count: 7)
    var total = 0.0
    for day in days where day.day.isFinite && day.day >= range.from && day.day < range.to {
      let value = GeometrySafety.nonNegativeFinite(metric.value(day.parts, scope) ?? 0)
      let weekdayIndex = calendar.component(.weekday, from: date(day.day)) - 1
      guard sums.indices.contains(weekdayIndex) else { continue }
      sums[weekdayIndex] += value
      total += value
    }
    guard total.isFinite, total > 0 else { return nil }
    var best = firstWeekday
    for i in 1..<7 {
      let weekday = (firstWeekday + i) % 7
      if sums[weekday] > sums[best] { best = weekday }
    }
    return (best, GeometrySafety.clamped(sums[best] / total, min: 0, max: 1))
  }

  /// The picker's presets for `today`.
  public func presets(today: Double) -> [UsagePreset] {
    let safeToday = today.isFinite ? today : 0
    let week = weekStart(of: safeToday)
    let month = monthStart(of: safeToday)
    let lastMonth = monthStart(of: add(days: -1, to: month))
    return [
      UsagePreset(period: .yesterday, from: add(days: -1, to: safeToday), to: add(days: -1, to: safeToday)),
      UsagePreset(period: .thisWeek, from: week, to: safeToday),
      UsagePreset(period: .lastWeek, from: add(days: -7, to: week), to: add(days: -1, to: week)),
      UsagePreset(period: .thisMonth, from: month, to: safeToday),
      UsagePreset(period: .lastMonth, from: lastMonth, to: add(days: -1, to: month)),
      UsagePreset(period: .thisYear, from: yearStart(of: safeToday), to: safeToday),
    ]
  }
}

extension UsageCalendar {
  /// A day's shade, 0 for none and 1 to 4 for its quartile among the days with usage, so a few
  /// peak days do not wash out the rest.
  public static func heatLevels(_ totals: [Double]) -> [Int] {
    let used = totals.filter { $0.isFinite && $0 > 0 }.sorted()
    guard !used.isEmpty else { return totals.map { _ in 0 } }
    func at(_ share: Double) -> Double {
      let index = GeometrySafety.safeInt(Double(used.count) * share, rounding: .down, in: 0...(used.count - 1))
      return used[index]
    }
    let (q1, q2, q3) = (at(0.25), at(0.5), at(0.75))
    return totals.map { value in
      guard value.isFinite, value > 0 else { return 0 }
      return value <= q1 ? 1 : value <= q2 ? 2 : value <= q3 ? 3 : 4
    }
  }

  /// The range's amounts in the metric for each local hour of the day, 0 to 23.
  public static func hourValues(
    _ clock: [HourUsage], agent: String?, metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> [Double] {
    var values = [Double](repeating: 0, count: 24)
    for row in clock where (agent == nil || row.agentId == agent) && values.indices.contains(row.hour) {
      let amount = GeometrySafety.nonNegativeFinite(metric.value(row.parts, scope) ?? 0)
      let next = values[row.hour] + amount
      if next.isFinite { values[row.hour] = next }
    }
    return values
  }

  /// The `length` hours in a row, across midnight too, that hold the most, and their share of
  /// the day; nil when nothing was used. Ties go to the earliest start.
  public static func busiestHours(_ values: [Double], length: Int = 9) -> (from: Int, share: Double)? {
    guard !values.isEmpty, length > 0 else { return nil }
    let sanitized = values.map { GeometrySafety.nonNegativeFinite($0) }
    let total = sanitized.reduce(0, +)
    guard total.isFinite, total > 0 else { return nil }
    let span = min(length, sanitized.count)
    var best = (from: 0, sum: -1.0)
    for from in sanitized.indices {
      let sum = (0..<span).reduce(0) { $0 + sanitized[(from + $1) % sanitized.count] }
      if sum > best.sum { best = (from, sum) }
    }
    return (best.from, GeometrySafety.clamped(best.sum / total, min: 0, max: 1))
  }

  /// The agents with usage in the bars, in the host's order, those it does not list after them:
  /// the trend's series, bottom first.
  public static func series(_ bars: [TrendBar], order: [String]) -> [String] {
    let used = Set(bars.flatMap { $0.byAgent.filter { $0.value.isFinite && $0.value > 0 }.keys })
    return order.filter(used.contains) + used.subtracting(order).sorted()
  }

  /// A row per agent, keyed by its id, largest first.
  public static func agentRows(
    _ summary: UsageSummary, agent: String?, metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> [BreakdownRow] {
    var rows: [String: BreakdownRow] = [:]
    for row in summary.models where agent == nil || row.agentId == agent {
      add(&rows, key: row.agentId, name: nil, path: nil, row.parts, metric, scope)
    }
    return ranked(rows)
  }

  /// The first `shown` rows, and the rest folded into one while it holds more than one row.
  public static func fold(_ rows: [BreakdownRow], shown: Int = breakdownRows) -> (rows: [BreakdownRow], rest: RestRow?)
  {
    let safeShown = max(0, shown)
    guard rows.count > safeShown + 1 else { return (rows, nil) }
    let others = rows[safeShown...]
    let priced = others.compactMap(\.value).filter { $0.isFinite && $0 >= 0 }
    return (
      Array(rows.prefix(safeShown)),
      RestRow(
        count: others.count, total: others.reduce(0) { $0 + $1.total },
        value: priced.isEmpty ? nil : priced.reduce(0, +))
    )
  }

  /// The models, largest first.
  public static func modelRows(
    _ summary: UsageSummary, agent: String?, metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> [BreakdownRow] {
    var rows: [String: BreakdownRow] = [:]
    for row in summary.models where agent == nil || row.agentId == agent {
      add(&rows, key: row.model, name: row.model.isEmpty ? nil : row.model, path: nil, row.parts, metric, scope)
    }
    return ranked(rows)
  }

  /// Projects by folder; No project folders and unknown ones are one row with no name.
  public static func projectRows(
    _ summary: UsageSummary, agent: String?, metric: UsageMetric = .tokens, scope: UsageScope = .computer
  ) -> [BreakdownRow] {
    var rows: [String: BreakdownRow] = [:]
    for row in summary.projects where agent == nil || row.agentId == agent {
      let named = row.project != nil && !row.scratch
      let path = named ? row.project : nil
      add(
        &rows, key: path ?? "", name: path.map { ($0 as NSString).lastPathComponent }, path: path, row.parts, metric,
        scope)
    }
    return ranked(rows)
  }

  private static func add(
    _ rows: inout [String: BreakdownRow], key: String, name: String?, path: String?, _ parts: TokenParts,
    _ metric: UsageMetric, _ scope: UsageScope
  ) {
    let isCost = metric.kind(scope) == .cost
    var sum = rows[key] ?? BreakdownRow(key: key, name: name, path: path, value: isCost ? nil : 0)
    sum.total += max(0, parts.total)
    if isCost {
      if let cost = parts.cost, cost.isFinite {
        let next = (sum.value ?? 0) + max(0, cost)
        if next.isFinite { sum.value = next }
      }
    } else {
      let amount = GeometrySafety.nonNegativeFinite(metric.value(parts, scope) ?? 0)
      let next = (sum.value ?? 0) + amount
      if next.isFinite { sum.value = next }
    }
    rows[key] = sum
  }

  private static func ranked(_ rows: [String: BreakdownRow]) -> [BreakdownRow] {
    rows.values.filter { $0.total > 0 }
      .sorted { lhs, rhs in
        let lv = lhs.value.flatMap { $0.isFinite ? $0 : nil } ?? -1
        let rv = rhs.value.flatMap { $0.isFinite ? $0 : nil } ?? -1
        return (lv, lhs.total, rhs.key) > (rv, rhs.total, lhs.key)
      }
  }
}
