import CryptoKit
import Foundation

// The arithmetic of plan quota, the same as the desktop's: a window's pace, its tone and what its
// row says, the groups of a card, the order of the cards and the span a window covers.

private let minute = 60_000.0
private let day = 86_400_000.0

extension PlanLimit {
  /// The window's id without the provider in front of it.
  private var ownId: String {
    window.firstIndex(of: ":").map { String(window[window.index(after: $0)...]) } ?? window
  }

  /// Paid use beyond the plan, with a cap of its own.
  public var isExtraUsage: Bool { ownId == "overage" }

  /// How far the window's cycle has come, 0 to 1; nil when it is untimed or its reset has passed.
  public func elapsed(now: Double) -> Double? {
    guard let resetsAt, resetsAt > now else { return nil }
    guard let length = length ?? (isExtraUsage ? 30 * day : nil), length > 0 else { return nil }
    return (length - min(resetsAt - now, length)) / length
  }

  /// The window under way; nil for one not started, one whose reset has passed or one of unknown
  /// length. A month and a year are counted back by the calendar.
  public func span(now: Double) -> DayRange? {
    guard let resetsAt, resetsAt > now, let length else { return nil }
    let months = length == 30 * day ? 1 : length == 365 * day ? 12 : nil
    var start = resetsAt - length
    if let months {
      var utc = Calendar(identifier: .gregorian)
      utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
      let end = Date(timeIntervalSince1970: resetsAt / 1000)
      start = (utc.date(byAdding: .month, value: -months, to: end) ?? end).timeIntervalSince1970 * 1000
    }
    guard start <= now else { return nil }
    // Some vendors report an untouched window as one that would start with the reading.
    if (usedPercent ?? 0) == 0, state != .reached, start >= observedAt - 5 * minute { return nil }
    return DayRange(from: start, to: resetsAt)
  }
}

extension DayRange {
  /// The whole quarter hours around the range, by which a host counts usage.
  public var quarters: DayRange {
    let quarter = 15 * minute
    return DayRange(from: (from / quarter).rounded(.down) * quarter, to: (to / quarter).rounded(.up) * quarter)
  }
}

/// A plan window as its row shows it.
public struct QuotaWindow: Hashable, Sendable, Identifiable {
  public enum Tone: Sendable { case idle, ok, warn, bad }

  public enum Status: Hashable, Sendable {
    /// Nothing used and no reset ahead.
    case idle
    /// Used up, and credits or extra usage carry on.
    case covered(credits: Bool)
    case amount(PlanLimit.Amount)
    /// Used up until its reset, nil when that is unknown.
    case back(Double?)
    /// At its pace so far it runs out before it resets.
    case runsOut(Double)
    case resets(Double)
    case none
  }

  public var limit: PlanLimit
  /// The whole percentage used, 0 once its reset has passed.
  public var percent: Int
  public var tone: Tone
  public var status: Status
  public var reached: Bool
  public var covered: Bool
  /// How much of the window has passed, 0 to 1.
  public var passed: Double?
  /// The percentage it heads for by its reset; nil too early to tell.
  public var projected: Double?

  public var id: String { limit.window }
  /// The bar shows where the window's time stands.
  public var showsTime: Bool { tone != .idle && (passed ?? 0) >= 0.03 }
  public var runsOutAt: Double? { if case .runsOut(let at) = status { at } else { nil } }
  public var resetsAt: Double? { limit.resetsAt }

  public init(_ limit: PlanLimit, credits: Bool = false, now: Double) {
    let stale = limit.isStale(now: now)
    let ahead = limit.resetsAt.map { $0 > now } ?? false
    let percent = stale ? 0 : min(100, max(0, Int((limit.usedPercent ?? 0).rounded())))
    let reached = !stale && (limit.state == .reached || percent >= 100)
    let idle = !reached && limit.amount == nil && percent == 0 && !ahead
    let covered = reached && limit.extraUsage == true
    let passed = idle ? nil : limit.elapsed(now: now)
    var projected: Double?
    var outAt: Double?
    if !idle, !reached, limit.amount == nil, let passed, passed >= 0.05, let length = limit.length,
      let resetsAt = limit.resetsAt
    {
      let used = min(100, limit.usedPercent ?? 0)
      let heading = used / passed
      projected = heading
      if used > 0, used < 100, heading > 100 {
        let at = now + (100 - used) / used * passed * length
        if at < resetsAt { outAt = at }
      }
    }
    self.limit = limit
    self.percent = percent
    self.reached = reached
    self.covered = covered
    self.passed = passed
    self.projected = projected
    let level = stale ? .ok : limit.level
    tone =
      idle
      ? .idle
      : covered ? .warn : reached || level == .bad ? .bad : outAt != nil || level == .warn ? .warn : .ok
    status =
      if idle {
        .idle
      } else if covered {
        .covered(credits: credits)
      } else if let amount = limit.amount {
        .amount(amount)
      } else if reached {
        .back(ahead ? limit.resetsAt : nil)
      } else if let outAt {
        .runsOut(outAt)
      } else if ahead, let resetsAt = limit.resetsAt {
        .resets(resetsAt)
      } else {
        .none
      }
  }
}

/// A card's windows that count the same models.
public struct QuotaGroup: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case plan
    case models(String)
    case extraUsage
  }

  public var kind: Kind
  public var windows: [QuotaWindow]
}

extension [PlanLimit] {
  /// The windows as a card lists them: the plan's, then each model group's, then extra usage.
  public func quotaGroups(credits: Bool = false, now: Double) -> [QuotaGroup] {
    let own = filter { !$0.isExtraUsage }
    let extra = filter { $0.isExtraUsage && ($0.usedPercent != nil || $0.amount != nil) }
    var groups = own.cardGroups(now: now).map { group in
      QuotaGroup(
        kind: group.scope.map(QuotaGroup.Kind.models) ?? .plan,
        windows: group.windows.map { QuotaWindow($0.limit, credits: credits, now: now) })
    }
    if !extra.isEmpty {
      groups.append(
        QuotaGroup(
          kind: .extraUsage,
          windows: extra.map { limit in
            var limit = limit
            if limit.usedPercent == nil, let amount = limit.amount, amount.total > 0 {
              limit.usedPercent = amount.used / amount.total * 100
            }
            return QuotaWindow(limit, credits: credits, now: now)
          }))
    }
    return groups
  }

  /// The rings of an account, the longest window outermost: the fullest window of each length.
  /// Extra usage and other amounts are money, not a share of the plan.
  public func quotaRings(now: Double) -> [QuotaWindow] {
    var rings: [Double: QuotaWindow] = [:]
    for limit in self where limit.usedPercent != nil && limit.amount == nil && !limit.isExtraUsage {
      let window = QuotaWindow(limit, now: now)
      let length = limit.length ?? 0
      if let known = rings[length], known.percent >= window.percent { continue }
      rings[length] = window
    }
    return rings.sorted { $0.key > $1.key }.map(\.value)
  }
}

/// How plan accounts are ordered.
public enum QuotaSort: String, CaseIterable, Sendable {
  case risk, reset, name, custom

  /// What the order looks at of a card.
  public struct Card: Sendable {
    public var key: String
    public var name: String
    public var tier: String
    public var windows: [QuotaWindow]
    /// Where a card with no windows goes: a failed one first, then one that never reported.
    public var emptyRank: Int

    public init(key: String, name: String, tier: String, windows: [QuotaWindow], emptyRank: Int) {
      self.key = key
      self.name = name
      self.tier = tier
      self.windows = windows
      self.emptyRank = emptyRank
    }
  }

  private struct Risk {
    var tier = 4
    var used = 0
    var covered = 0
    var outAt = Double.infinity
    var percent = -1
    var resetsAt = Double.infinity

    init(_ card: Card, now: Double) {
      let own = card.windows.filter { !$0.limit.isExtraUsage }
      let pool = own.isEmpty ? card.windows : own
      for window in pool {
        if window.reached { if window.covered { covered += 1 } else { used += 1 } }
        outAt = min(outAt, window.runsOutAt ?? .infinity)
        percent = max(percent, window.percent)
        if let at = window.resetsAt, at > now { resetsAt = min(resetsAt, at) }
      }
      tier = used > 0 ? 0 : covered > 0 ? 1 : outAt < .infinity ? 2 : pool.isEmpty ? 4 : 3
    }
  }

  /// The keys of `cards` in this order. A saved order comes first in it, and the cards it does
  /// not know follow by risk.
  public func order(_ cards: [Card], saved: [String], now: Double) -> [String] {
    let entries = cards.enumerated().map { (index: $0.offset, card: $0.element, risk: Risk($0.element, now: now)) }
    typealias Entry = (index: Int, card: Card, risk: Risk)
    func byName(_ a: Entry, _ b: Entry) -> Bool? {
      switch a.card.name.localizedCaseInsensitiveCompare(b.card.name) {
      case .orderedAscending: true
      case .orderedDescending: false
      case .orderedSame: nil
      }
    }
    func byRisk(_ a: Entry, _ b: Entry) -> Bool {
      let (x, y) = (a.risk, b.risk)
      if x.tier != y.tier { return x.tier < y.tier }
      switch x.tier {
      case 0:
        if x.used != y.used { return x.used > y.used }
        if x.covered != y.covered { return x.covered > y.covered }
        if x.percent != y.percent { return x.percent > y.percent }
      case 1:
        if x.covered != y.covered { return x.covered > y.covered }
        if x.outAt != y.outAt { return x.outAt < y.outAt }
        if x.percent != y.percent { return x.percent > y.percent }
      case 2:
        if x.outAt != y.outAt { return x.outAt < y.outAt }
        if x.percent != y.percent { return x.percent > y.percent }
      case 3:
        if x.percent != y.percent { return x.percent > y.percent }
        if x.resetsAt != y.resetsAt { return x.resetsAt < y.resetsAt }
      default:
        if a.card.emptyRank != b.card.emptyRank { return a.card.emptyRank < b.card.emptyRank }
      }
      return byName(a, b) ?? (a.index < b.index)
    }
    let sorted: [Entry]
    switch self {
    case .risk: sorted = entries.sorted(by: byRisk)
    case .reset:
      let soonest = Dictionary(
        uniqueKeysWithValues: entries.map { entry in
          (entry.index, entry.card.windows.compactMap(\.resetsAt).filter { $0 > now }.min() ?? .infinity)
        })
      sorted = entries.sorted { a, b in
        let (x, y) = (soonest[a.index] ?? .infinity, soonest[b.index] ?? .infinity)
        return x == y ? byRisk(a, b) : x < y
      }
    case .name:
      sorted = entries.sorted { a, b in
        byName(a, b) ?? (a.card.tier == b.card.tier ? a.index < b.index : a.card.tier < b.card.tier)
      }
    case .custom:
      let places = Dictionary(saved.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
      sorted = entries.sorted { a, b in
        switch (places[a.card.key], places[b.card.key]) {
        case (let x?, let y?): x < y
        case (.some, nil): true
        case (nil, .some): false
        case (nil, nil): byRisk(a, b)
        }
      }
    }
    return sorted.map(\.card.key)
  }
}

/// Plan windows and balances a computer reads from outside its agents: a plugin, or an API
/// provider that reports what is left of a key.
public struct ExternalQuotas: Codable, Hashable, Sendable {
  public struct Source: Codable, Hashable, Sendable {
    public var sourceKey: String
    /// `plugin` or `provider`.
    public var kind: String
    public var pluginId: String?
    public var providerId: String?
    public var title: String
    /// `ready`, `reading`, `needs_setup`, `disabled` or `error`.
    public var state: String
    public var error: String?
  }

  public struct Card: Codable, Hashable, Sendable, Identifiable {
    public var key: String
    public var sourceKey: String
    public var sourceKind: String
    public var sourceTitle: String
    public var title: String
    public var brand: String?
    public var tier: String?
    public var accountIdentityHash: String?
    public var limits: [PlanLimit]
    public var balances: [ProviderBalance]
    /// `ready`, `stale` or `error`.
    public var state: String
    public var error: String?
    public var observedAt: Double?

    public var id: String { key }
  }

  public var sources: [Source]
  public var cards: [Card]

  public init(sources: [Source], cards: [Card]) {
    self.sources = sources
    self.cards = cards
  }

  /// How a source names an account without saying it, to tell one an agent already shows.
  public static func identity(brand: String, email: String) -> String {
    let text = "kettu:quota-account:v1\u{0}\(brand)\u{0}\(email.trimmingCharacters(in: .whitespaces).lowercased())"
    return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

extension UsageSummary {
  /// Only the usage of the agents in `ids`.
  public func only(_ ids: Set<String>) -> UsageSummary {
    var kept = self
    kept.days = days.filter { ids.contains($0.agentId) }
    kept.clock = clock.filter { ids.contains($0.agentId) }
    kept.models = models.filter { ids.contains($0.agentId) }
    kept.projects = projects.filter { ids.contains($0.agentId) }
    kept.agents = agents.filter(ids.contains)
    return kept
  }

  /// Whether the answer kept to the model and the project asked for, which older hosts ignore.
  public func keeps(model: String?, project: String?) -> Bool {
    if let model, models.contains(where: { $0.model != model }) { return false }
    if let project, projects.contains(where: { !project.isEmpty && $0.project != project }) { return false }
    return true
  }
}
