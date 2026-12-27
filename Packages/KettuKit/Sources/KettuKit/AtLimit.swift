import Foundation

// Per-agent "when the quota runs out" rules, session home, takeover details, and pure helpers
// matching the host protocol in Kettu.

/// How an agent's sessions respond when its quota runs out.
/// Unknown modes from a newer host decode into `.other` so they are kept without crashing or
/// being overwritten.
public enum AtLimitMode: Hashable, Sendable {
  case wait
  case swap
  case stop
  case other(String)

  public static let known: [AtLimitMode] = [.wait, .swap, .stop]

  public init(rawValue: String) {
    switch rawValue {
    case "wait": self = .wait
    case "swap": self = .swap
    case "stop": self = .stop
    default: self = .other(rawValue)
    }
  }

  public var rawValue: String {
    switch self {
    case .wait: "wait"
    case .swap: "swap"
    case .stop: "stop"
    case .other(let raw): raw
    }
  }

  public var isKnown: Bool {
    switch self {
    case .wait, .swap, .stop: true
    case .other: false
    }
  }
}

extension AtLimitMode: Codable {
  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    self.init(rawValue: raw)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// One ordered fallback step in an agent's `atLimit` rule.
/// Unknown fields from a newer host are preserved in `extras`.
public struct AtLimitStep: Hashable, Sendable {
  public var agent: String
  /// Optional explicit model value/id; same-harness steps may omit it to keep home's model.
  public var model: String?
  /// Optional explicit reasoning effort value; omitted carries home's effort down if needed.
  public var effort: String?
  /// Unknown fields sent by a newer host, preserved on re-encoding.
  public var extras: JSONObject

  public init(agent: String, model: String? = nil, effort: String? = nil, extras: JSONObject = [:]) {
    self.agent = agent
    self.model = model
    self.effort = effort
    self.extras = extras
  }
}

extension AtLimitStep: Codable {
  public init(from decoder: any Decoder) throws {
    let raw = try JSONValue(from: decoder)
    guard case .object(var object) = raw, let agent = object.removeValue(forKey: "agent")?.stringValue, !agent.isEmpty
    else {
      throw DecodingError.dataCorrupted(
        DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "AtLimitStep requires an agent id"))
    }
    let model = object.removeValue(forKey: "model")?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    let effort = object.removeValue(forKey: "effort")?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.agent = agent
    self.model = model?.isEmpty == false ? model : nil
    self.effort = effort?.isEmpty == false ? effort : nil
    self.extras = object
  }

  public func encode(to encoder: any Encoder) throws {
    var object = extras
    object["agent"] = .string(agent)
    if let model = model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
      object["model"] = .string(model)
    } else {
      object.removeValue(forKey: "model")
    }
    if let effort = effort?.trimmingCharacters(in: .whitespacesAndNewlines), !effort.isEmpty {
      object["effort"] = .string(effort)
    } else {
      object.removeValue(forKey: "effort")
    }
    try JSONValue.object(object).encode(to: encoder)
  }
}

/// Stored per-agent rule for what a session does when its quota runs out.
/// Unknown modes and extra fields from a newer host are preserved.
public struct AtLimitRule: Hashable, Sendable {
  public var mode: AtLimitMode
  /// Kept even when `mode` is not `.swap` so switching modes does not discard arranged steps.
  public var to: [AtLimitStep]
  /// Unknown fields sent by a newer host, preserved on re-encoding.
  public var extras: JSONObject

  public init(mode: AtLimitMode, to: [AtLimitStep] = [], extras: JSONObject = [:]) {
    self.mode = mode
    self.to = to
    self.extras = extras
  }
}

extension AtLimitRule: Codable {
  public init(from decoder: any Decoder) throws {
    let raw = try JSONValue(from: decoder)
    guard case .object(var object) = raw, let modeRaw = object.removeValue(forKey: "mode")?.stringValue else {
      throw DecodingError.dataCorrupted(
        DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "AtLimitRule requires a mode"))
    }
    let rawTo = object.removeValue(forKey: "to")
    var steps: [AtLimitStep] = []
    if case .array(let items) = rawTo {
      steps = items.compactMap { try? $0.decode(as: AtLimitStep.self) }
    }
    self.mode = AtLimitMode(rawValue: modeRaw)
    self.to = steps
    self.extras = object
  }

  public func encode(to encoder: any Encoder) throws {
    var object = extras
    object["mode"] = .string(mode.rawValue)
    object["to"] = .array(try to.map { try JSONValue(encoding: $0) })
    try JSONValue.object(object).encode(to: encoder)
  }
}

/// Effective rule for an agent: its own stored rule, or the legacy global switches fallback.
public struct ResolvedAtLimitRule: Hashable, Sendable {
  public var mode: AtLimitMode
  public var to: [AtLimitStep]
  /// True when a session waits for the earliest reset if no takeover step can run now.
  public var waitWhenAllExhausted: Bool
  /// True when derived from `continueAfterLimit` / `autoSwitchAccountOnLimit` with no own rule.
  public var legacy: Bool

  public init(mode: AtLimitMode, to: [AtLimitStep], waitWhenAllExhausted: Bool, legacy: Bool) {
    self.mode = mode
    self.to = to
    self.waitWhenAllExhausted = waitWhenAllExhausted
    self.legacy = legacy
  }
}

/// The agent and options the user chose for a session, stored once an automatic relay happens so
/// later exhaustions follow the home agent's rule and returning home restores its options.
public struct SessionHome: Codable, Hashable, Sendable {
  public var agentId: String
  public var model: String?
  public var effort: String?
  public var mode: String?

  public init(agentId: String, model: String? = nil, effort: String? = nil, mode: String? = nil) {
    self.agentId = agentId
    self.model = model
    self.effort = effort
    self.mode = mode
  }
}

/// A step that was skipped during an automatic quota-limit takeover.
public struct AtLimitSkippedStep: Codable, Hashable, Sendable {
  public var agentId: String
  public var agentName: String?
  /// `exhausted`, `signed_out`, `disabled`, `missing`, `unavailable`, `model_unavailable`, `tried`,
  /// or a newer host's reason.
  public var reason: String
  /// Epoch ms when the skipped agent's exhausted limit resets, when known.
  public var resetsAt: Double?

  public init(agentId: String, agentName: String? = nil, reason: String, resetsAt: Double? = nil) {
    self.agentId = agentId
    self.agentName = agentName
    self.reason = reason
    self.resetsAt = resetsAt
  }
}

/// Structured takeover details persisted on a thread's `TakeoverEntry` for automatic relays.
public struct AtLimitTakeoverDetails: Codable, Hashable, Sendable {
  /// `limit`, `disabled`, `revoked`, or a newer host's reason.
  public var reason: String
  /// True when triggered before sending a prompt rather than after a turn hit the limit.
  public var preSend: Bool?
  /// Epoch ms when the switch happened.
  public var at: Double
  public var fromAgentId: String
  public var fromAgentName: String
  public var fromModel: String?
  public var fromModelName: String?
  public var fromEffort: String?
  public var toModel: String?
  public var toModelName: String?
  public var toEffort: String?
  public var fromMode: String?
  public var toMode: String?
  public var skipped: [AtLimitSkippedStep]
  /// Number of running subagents dropped because a cross-harness takeover cannot carry them.
  public var droppedSubagents: Int?
  public var crossHarness: Bool

  private enum CodingKeys: String, CodingKey {
    case reason, preSend, at, fromAgentId, fromAgentName
    case fromModel, fromModelName, fromEffort
    case toModel, toModelName, toEffort
    case fromMode, toMode, skipped, droppedSubagents, crossHarness
  }

  public init(
    reason: String,
    preSend: Bool? = nil,
    at: Double,
    fromAgentId: String,
    fromAgentName: String,
    fromModel: String? = nil,
    fromModelName: String? = nil,
    fromEffort: String? = nil,
    toModel: String? = nil,
    toModelName: String? = nil,
    toEffort: String? = nil,
    fromMode: String? = nil,
    toMode: String? = nil,
    skipped: [AtLimitSkippedStep] = [],
    droppedSubagents: Int? = nil,
    crossHarness: Bool = false
  ) {
    self.reason = reason
    self.preSend = preSend
    self.at = at
    self.fromAgentId = fromAgentId
    self.fromAgentName = fromAgentName
    self.fromModel = fromModel
    self.fromModelName = fromModelName
    self.fromEffort = fromEffort
    self.toModel = toModel
    self.toModelName = toModelName
    self.toEffort = toEffort
    self.fromMode = fromMode
    self.toMode = toMode
    self.skipped = skipped
    self.droppedSubagents = droppedSubagents
    self.crossHarness = crossHarness
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    reason = try c.decode(String.self, forKey: .reason)
    preSend = try c.decodeIfPresent(Bool.self, forKey: .preSend)
    at = try c.decode(Double.self, forKey: .at)
    fromAgentId = try c.decode(String.self, forKey: .fromAgentId)
    fromAgentName = try c.decode(String.self, forKey: .fromAgentName)
    fromModel = try c.decodeIfPresent(String.self, forKey: .fromModel)
    fromModelName = try c.decodeIfPresent(String.self, forKey: .fromModelName)
    fromEffort = try c.decodeIfPresent(String.self, forKey: .fromEffort)
    toModel = try c.decodeIfPresent(String.self, forKey: .toModel)
    toModelName = try c.decodeIfPresent(String.self, forKey: .toModelName)
    toEffort = try c.decodeIfPresent(String.self, forKey: .toEffort)
    fromMode = try c.decodeIfPresent(String.self, forKey: .fromMode)
    toMode = try c.decodeIfPresent(String.self, forKey: .toMode)
    skipped = try c.decodeIfPresent([AtLimitSkippedStep].self, forKey: .skipped) ?? []
    droppedSubagents = try c.decodeIfPresent(Int.self, forKey: .droppedSubagents)
    crossHarness = try c.decodeIfPresent(Bool.self, forKey: .crossHarness) ?? false
  }
}

/// Pure helpers for resolving per-agent quota rules, default steps, and quota availability.
public enum AtLimit {
  /// Maximum fallback steps allowed in a single agent's `atLimit` rule.
  public static let maxSteps = 32

  /// The harness prefix of an agent id (`"claude-code~work"` → `"claude-code"`).
  public static func harness(of agentId: String) -> String {
    agentId.split(separator: "~", maxSplits: 1).first.map(String.init) ?? agentId
  }

  /// Resolves the effective at-limit rule for `agentId`: its own stored rule when configured with
  /// a known mode, otherwise falling back to the legacy `autoSwitchAccountOnLimit` and
  /// `continueAfterLimit` toggles.
  public static func resolve(
    agentId: String,
    atLimit: [String: AtLimitRule]?,
    continueAfterLimit: Bool?,
    autoSwitchAccountOnLimit: Bool?,
    agentOrder: [String]
  ) -> ResolvedAtLimitRule {
    if let own = atLimit?[agentId], own.mode.isKnown {
      var seen: Set<String> = [agentId]
      var to: [AtLimitStep] = []
      for step in own.to {
        guard !step.agent.isEmpty, seen.insert(step.agent).inserted else { continue }
        let model = step.model?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effort = step.effort?.trimmingCharacters(in: .whitespacesAndNewlines)
        to.append(
          AtLimitStep(
            agent: step.agent,
            model: model?.isEmpty == false ? model : nil,
            effort: effort?.isEmpty == false ? effort : nil,
            extras: step.extras))
      }
      return ResolvedAtLimitRule(
        mode: own.mode,
        to: to,
        waitWhenAllExhausted: own.mode != .stop,
        legacy: false)
    }

    if autoSwitchAccountOnLimit == true {
      let ownHarness = harness(of: agentId)
      var seen: Set<String> = [agentId]
      var peers: [String] = []
      for id in agentOrder where harness(of: id) == ownHarness && seen.insert(id).inserted {
        peers.append(id)
      }
      if !peers.isEmpty {
        return ResolvedAtLimitRule(
          mode: .swap,
          to: peers.map { AtLimitStep(agent: $0) },
          waitWhenAllExhausted: continueAfterLimit != false,
          legacy: true)
      }
    }

    if continueAfterLimit == false {
      return ResolvedAtLimitRule(mode: .stop, to: [], waitWhenAllExhausted: false, legacy: true)
    }

    return ResolvedAtLimitRule(mode: .wait, to: [], waitWhenAllExhausted: true, legacy: true)
  }

  /// Initial steps when switching an agent to `.swap` with no steps arranged: other accounts of
  /// the same harness in order, else the first other agent with its default model.
  public static func defaultSteps(
    agentId: String,
    candidates: [(id: String, defaultModel: String?)]
  ) -> [AtLimitStep] {
    let ownHarness = harness(of: agentId)
    let others = candidates.filter { $0.id != agentId }
    let kin = others.filter { harness(of: $0.id) == ownHarness }
    if !kin.isEmpty {
      return kin.map { AtLimitStep(agent: $0.id) }
    }
    guard let first = others.first else { return [] }
    let model = first.defaultModel?.trimmingCharacters(in: .whitespacesAndNewlines)
    return [AtLimitStep(agent: first.id, model: model?.isEmpty == false ? model : nil)]
  }

  /// Whether a single plan limit window is actively exhausted at `now` (ms).
  public static func isLimitExhausted(_ limit: PlanLimit, now: Double) -> Bool {
    if limit.extraUsage == true { return false }
    if let resetsAt = limit.resetsAt {
      if !resetsAt.isFinite || resetsAt <= now { return false }
    }
    if limit.state == .reached { return true }
    if let used = limit.usedPercent, used.isFinite, used.rounded() >= 100 { return true }
    return false
  }

  /// Latest future reset timestamp among exhausted limits holding `modelOption`, or nil if ok/unknown.
  public static func exhaustedResetAt(
    limits: [PlanLimit],
    modelOption: ConfigOption?,
    now: Double
  ) -> (exhausted: Bool, resetsAt: Double?) {
    let reached = limits.holding(modelOption).filter { isLimitExhausted($0, now: now) }
    guard !reached.isEmpty else { return (false, nil) }
    var latest: Double?
    for limit in reached {
      if let resetsAt = limit.resetsAt, resetsAt.isFinite, resetsAt > now {
        if let current = latest {
          if resetsAt > current { latest = resetsAt }
        } else {
          latest = resetsAt
        }
      }
    }
    return (true, latest)
  }

  /// Tightest remaining quota percentage (0...100) across active non-extra-usage limits holding
  /// `modelOption`, or nil when no percentage is known.
  public static func remainingPercent(
    limits: [PlanLimit],
    modelOption: ConfigOption?,
    now: Double
  ) -> Int? {
    let relevant = limits.holding(modelOption).filter { limit in
      guard limit.extraUsage != true else { return false }
      if let resetsAt = limit.resetsAt { return resetsAt.isFinite && resetsAt > now }
      return true
    }
    var maxUsed: Double?
    for limit in relevant {
      if let used = limit.usedPercent, used.isFinite {
        if let current = maxUsed {
          if used > current { maxUsed = used }
        } else {
          maxUsed = used
        }
      }
    }
    guard let maxUsed else { return nil }
    return max(0, min(100, Int((100 - maxUsed).rounded())))
  }

  /// Effort rank for carrying effort down when a target model lacks the exact level.
  private static func effortRank(_ value: String) -> Int? {
    switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "minimal", "none", "off": 0
    case "low": 1
    case "medium", "med", "normal", "balanced": 2
    case "high": 3
    case "xhigh", "very_high", "very-high": 4
    case "max", "maximum": 5
    default: nil
    }
  }

  /// Agent ids to omit from the "Switch agent" / "Pick another" mark stack based on an active
  /// wait or recent takeover: a skipped exhausted step only while its `resetsAt` is still in the
  /// future, plus `waitingFor` while a hold card is waiting for that agent to reset.
  public static func excludedSwitchAgents(
    skipped: [AtLimitSkippedStep] = [],
    waitingFor: String? = nil,
    now: Double
  ) -> Set<String> {
    var ids: Set<String> = []
    if let waitingFor, !waitingFor.isEmpty {
      ids.insert(waitingFor)
    }
    for item in skipped where item.reason == "exhausted" {
      if let resetsAt = item.resetsAt, resetsAt.isFinite, resetsAt > now {
        ids.insert(item.agentId)
      }
    }
    return ids
  }

  /// Picks up to `limit` agent ids for the "Switch agent" / "Pick another" mark stack from
  /// ready candidates in display order: one per harness, never the current or excluded agent,
  /// with accounts of the current agent's own harness last.
  public static func pickSwitchMarks(
    readyAgentIds: [String],
    currentAgentId: String,
    excludedAgentIds: Set<String> = [],
    limit: Int = 3
  ) -> [String] {
    guard limit > 0 else { return [] }
    let currentHarness = harness(of: currentAgentId)
    let eligible = readyAgentIds.filter { $0 != currentAgentId && !excludedAgentIds.contains($0) }
    let otherHarnesses = eligible.filter { harness(of: $0) != currentHarness }
    let ownHarness = eligible.filter { harness(of: $0) == currentHarness }
    var seenHarnesses: Set<String> = []
    var result: [String] = []
    for id in otherHarnesses + ownHarness {
      guard seenHarnesses.insert(harness(of: id)).inserted else { continue }
      result.append(id)
      if result.count == limit { break }
    }
    return result
  }

  /// Carries `wanted` effort to `target`: exact match first, otherwise the highest available
  /// level at or below `wanted`'s rank.
  public static func carriedEffort(target: ConfigOption, wanted: String) -> String? {
    let choices = target.choices ?? []
    if choices.contains(where: { $0.value == wanted }) { return wanted }
    guard let wantedRank = effortRank(wanted) else { return nil }
    var best: (value: String, rank: Int)?
    for choice in choices where !ConfigOption.isDefaultChoice(choice) {
      guard let rank = effortRank(choice.value), rank <= wantedRank else { continue }
      if best == nil || rank > best!.rank { best = (choice.value, rank) }
    }
    return best?.value
  }
}
