import Foundation

/// Display mode for a plan-limit widget window selection.
public enum WidgetWindowKind: String, Hashable, Sendable {
  /// Concentric dual rings: outer weekly (7d), inner 5-hour (5h) with 5h headline figure.
  case dual = "dual"
  /// 5-hour rolling window only.
  case fiveHour = "5h"
  /// 7-day weekly window only.
  case weekly = "7d"
  /// Another single window identified by its raw `PlanLimit.window` id (e.g. `monthly`, `annual`).
  case other = "other"
}

/// Self-describing window selection persisted by the Plan Limits widget configuration intent.
/// Encodes optional model-pool scope (for multi-pool accounts like Antigravity) together with the
/// window kind so `EntityQuery.entities(for:)` can reconstruct choices without live intent context.
public struct WidgetWindowSelection: Hashable, Sendable, Identifiable {
  public var scope: String?
  public var kind: WidgetWindowKind
  public var windowId: String?

  public init(scope: String? = nil, kind: WidgetWindowKind, windowId: String? = nil) {
    self.scope = scope
    self.kind = kind
    self.windowId = kind == .other ? windowId : nil
  }

  public static let dual = Self(kind: .dual)
  public static let fiveHour = Self(kind: .fiveHour)
  public static let weekly = Self(kind: .weekly)

  public static func other(_ windowId: String) -> Self {
    Self(kind: .other, windowId: windowId)
  }

  public static func scoped(_ scope: String, _ kind: WidgetWindowKind, windowId: String? = nil) -> Self {
    Self(scope: scope, kind: kind, windowId: windowId)
  }

  /// Canonical stable identifier used by AppIntents persistence.
  public var id: String {
    let suffix =
      switch kind {
      case .dual: "dual"
      case .fiveHour: "5h"
      case .weekly: "7d"
      case .other: "w:\(windowId ?? "")"
      }
    if let scope, !scope.isEmpty {
      return "scope:\(scope)|\(suffix)"
    }
    return suffix
  }

  /// Reconstructs a selection from its canonical identifier.
  public init?(id: String) {
    let scopePart: String?
    let rest: String
    if id.hasPrefix("scope:"), let bar = id.lastIndex(of: "|") {
      let start = id.index(id.startIndex, offsetBy: 6)
      let rawScope = String(id[start..<bar])
      guard !rawScope.isEmpty else { return nil }
      scopePart = rawScope
      rest = String(id[id.index(after: bar)...])
    } else {
      scopePart = nil
      rest = id
    }

    switch rest {
    case "dual":
      self.init(scope: scopePart, kind: .dual)
    case "5h":
      self.init(scope: scopePart, kind: .fiveHour)
    case "7d":
      self.init(scope: scopePart, kind: .weekly)
    default:
      guard rest.hasPrefix("w:") else { return nil }
      let rawWindow = String(rest.dropFirst(2))
      guard !rawWindow.isEmpty else { return nil }
      self.init(scope: scopePart, kind: .other, windowId: rawWindow)
    }
  }

  /// Concise pool name for picker rows and widget headers (e.g. "Claude and GPT" -> "Claude & GPT").
  public static func shortScope(_ scope: String) -> String {
    scope.replacingOccurrences(of: " and ", with: " & ")
  }

  /// Compact pool name for narrow multi-pool card columns (e.g. "Claude and GPT" -> "Claude/GPT").
  public static func compactScope(_ scope: String) -> String {
    scope.replacingOccurrences(of: " and ", with: "/")
  }
}

/// One independent model pool inside a multi-pool account (such as Antigravity's Gemini or
/// Claude/GPT pool), used by home widgets that can render both pools side by side in one card.
public struct WidgetPoolSection: Hashable, Sendable, Identifiable {
  public var scope: String
  public var displayScope: String
  public var windows: [CardWindow]
  public var weekly: CardWindow?
  public var fiveHour: CardWindow?

  public var id: String { scope }
}

/// Deterministic, pool-consistent set of windows resolved for rendering a widget card.
/// Outer and inner rings always originate from the exact same model pool.
public struct ResolvedWidgetLimits: Hashable, Sendable {
  /// Resolved model-pool scope; nil for whole-plan accounts.
  public var scope: String?
  /// Effective window mode after graceful fallback for single-window accounts.
  public var mode: WidgetWindowKind
  /// True only when rendering concentric dual rings with both an outer and inner window.
  public var isDual: Bool
  /// Headline window shown as the primary figure (always 5h in dual mode so it never jumps to 7d).
  public var primaryWindow: CardWindow?
  /// Outer ring window (7d / longest) in dual mode; nil in single-window modes.
  public var outerWindow: CardWindow?
  /// Inner ring window (5h / shorter) in dual mode; nil in single-window modes.
  public var innerWindow: CardWindow?
  /// Windows drawn by concentric `PlanRings` (outermost = longest).
  public var ringWindows: [CardWindow]
  /// Up to two detail rows beneath rings or in the Lock Screen rectangular widget.
  public var detailWindows: [CardWindow]
  /// Side-by-side pool sections for multi-pool accounts when no specific pool is pinned.
  public var multiPoolSections: [WidgetPoolSection]
  /// All windows belonging to the resolved pool (or account).
  public var poolWindows: [CardWindow]
}

extension PlanLimit {
  private static let fiveHoursMs = 5 * 3_600_000.0
  private static let sevenDaysMs = 7 * 86_400_000.0

  /// True when this window represents a 5-hour rolling quota (plan-wide or scoped).
  public var isFiveHourWindow: Bool {
    length == Self.fiveHoursMs
  }

  /// True when this window represents a 7-day weekly quota (plan-wide or scoped).
  public var isWeeklyWindow: Bool {
    length == Self.sevenDaysMs
  }

  /// Short cycle label safe for tight widget columns ("5h", "7d", "30d", "1y"), handling
  /// scoped window ids such as `five_hour_gemini_models` and `seven_day_claude_and_gpt_models`.
  public var widgetBriefLabel: String {
    if isFiveHourWindow { return "5h" }
    if isWeeklyWindow { return "7d" }
    switch window {
    case "monthly": return "30d"
    case "annual": return "1y"
    default: return label
    }
  }
}

extension UsageSnapshot {
  /// Returns the cascading window options available for `accountKey` (or generic defaults when
  /// no specific account is picked).
  public func widgetWindowOptions(accountKey: String?, now: Double) -> [WidgetWindowSelection] {
    if let accountKey, let account = accounts.first(where: { $0.key == accountKey }) {
      let options = account.widgetWindowOptions(now: now)
      if !options.isEmpty { return options }
    }
    return [.dual, .fiveHour, .weekly]
  }

  /// Returns the default window selection for `accountKey`.
  public func defaultWidgetWindow(accountKey: String?, now: Double) -> WidgetWindowSelection {
    widgetWindowOptions(accountKey: accountKey, now: now).first ?? .dual
  }
}

extension UsageSnapshot.Account {
  /// Dynamic window choices tailored to this account's actual quota structure:
  /// - Plan-wide accounts (Claude, Codex, etc.) expose Dual rings / 5-hour / Weekly (or whichever
  ///   cycles exist on the whole-plan pool).
  /// - Scoped multi-pool accounts without a plan-wide quota (e.g. Antigravity) expose each pool's
  ///   own Dual rings / 5-hour / Weekly so rings never mix pools.
  public func widgetWindowOptions(now: Double) -> [WidgetWindowSelection] {
    let groups = allLimits.cardGroups(now: now)
    guard !groups.isEmpty else { return [.dual, .fiveHour, .weekly] }

    if let planGroup = groups.first(where: { $0.scope == nil }) {
      return Self.options(for: planGroup.windows, scope: nil)
    }

    var choices: [WidgetWindowSelection] = []
    for group in groups {
      guard let scope = group.scope else { continue }
      choices += Self.options(for: group.windows, scope: scope)
    }
    return choices.isEmpty ? [.dual, .fiveHour, .weekly] : choices
  }

  /// First (recommended) window option for this account.
  public func defaultWidgetWindow(now: Double) -> WidgetWindowSelection {
    widgetWindowOptions(now: now).first ?? .dual
  }

  /// Resolves deterministic, same-pool windows for rendering any widget family.
  public func resolveWidgetLimits(selection: WidgetWindowSelection?, now: Double) -> ResolvedWidgetLimits {
    let groups = allLimits.cardGroups(now: now)
    let planGroup = groups.first(where: { $0.scope == nil })
    let scopedGroups = groups.filter { $0.scope != nil }
    let isMultiPoolAccount = planGroup == nil && scopedGroups.count >= 2

    let requestedKind = selection?.kind ?? .dual
    let requestedScope = selection?.scope

    // Choose a single pool so outer and inner rings always come from the same pool.
    let targetGroup: CardGroup?
    let pinnedScope: Bool
    if let requestedScope, let matched = groups.first(where: { $0.scope == requestedScope }) {
      targetGroup = matched
      pinnedScope = true
    } else if let planGroup {
      targetGroup = planGroup
      pinnedScope = false
    } else if !scopedGroups.isEmpty {
      // Multi-pool account with no explicit scope (e.g. automatic mode or legacy config):
      // pick the single pool that is tightest for the requested cycle so rings stay pool-consistent.
      targetGroup = Self.pickTightestPool(from: scopedGroups, for: requestedKind) ?? scopedGroups.first
      pinnedScope = false
    } else {
      targetGroup = groups.first
      pinnedScope = false
    }

    let poolWindows = targetGroup?.windows ?? []
    let weekly = poolWindows.first(where: { $0.limit.isWeeklyWindow })
    let fiveHour = poolWindows.first(where: { $0.limit.isFiveHourWindow })

    let multiPools: [WidgetPoolSection] =
      if isMultiPoolAccount && !pinnedScope {
        scopedGroups.prefix(2).compactMap { group in
          guard let scope = group.scope else { return nil }
          let w7 = group.windows.first(where: { $0.limit.isWeeklyWindow })
          let w5 = group.windows.first(where: { $0.limit.isFiveHourWindow })
          let ordered = [w7, w5].compactMap(\.self)
          let rings = ordered.isEmpty ? Array(group.windows.prefix(2)) : ordered
          return WidgetPoolSection(
            scope: scope,
            displayScope: WidgetWindowSelection.compactScope(scope),
            windows: rings,
            weekly: w7,
            fiveHour: w5)
        }
      } else {
        []
      }

    switch requestedKind {
    case .dual:
      if let w7 = weekly, let w5 = fiveHour {
        return ResolvedWidgetLimits(
          scope: targetGroup?.scope,
          mode: .dual,
          isDual: true,
          primaryWindow: w5,
          outerWindow: w7,
          innerWindow: w5,
          ringWindows: [w7, w5],
          detailWindows: [w7, w5],
          multiPoolSections: multiPools,
          poolWindows: poolWindows)
      }
      if poolWindows.count >= 2 {
        let outer = poolWindows[0]
        let inner = poolWindows[1]
        return ResolvedWidgetLimits(
          scope: targetGroup?.scope,
          mode: .dual,
          isDual: true,
          primaryWindow: inner,
          outerWindow: outer,
          innerWindow: inner,
          ringWindows: [outer, inner],
          detailWindows: [outer, inner],
          multiPoolSections: multiPools,
          poolWindows: poolWindows)
      }
      // Graceful single-window fallback when the pool only reports one cycle.
      let sole = poolWindows.first
      let fallbackMode: WidgetWindowKind =
        sole.map {
          $0.limit.isFiveHourWindow ? .fiveHour : $0.limit.isWeeklyWindow ? .weekly : .other
        } ?? .dual
      return ResolvedWidgetLimits(
        scope: targetGroup?.scope,
        mode: fallbackMode,
        isDual: false,
        primaryWindow: sole,
        outerWindow: nil,
        innerWindow: nil,
        ringWindows: sole.map { [$0] } ?? [],
        detailWindows: sole.map { [$0] } ?? [],
        multiPoolSections: multiPools,
        poolWindows: poolWindows)

    case .fiveHour:
      let picked = fiveHour ?? poolWindows.first
      let effective: WidgetWindowKind =
        picked?.limit.isFiveHourWindow == true ? .fiveHour : picked?.limit.isWeeklyWindow == true ? .weekly : .other
      return ResolvedWidgetLimits(
        scope: targetGroup?.scope,
        mode: effective,
        isDual: false,
        primaryWindow: picked,
        outerWindow: nil,
        innerWindow: nil,
        ringWindows: picked.map { [$0] } ?? [],
        detailWindows: picked.map { [$0] } ?? [],
        multiPoolSections: multiPools,
        poolWindows: poolWindows)

    case .weekly:
      let picked = weekly ?? poolWindows.first
      let effective: WidgetWindowKind =
        picked?.limit.isWeeklyWindow == true ? .weekly : picked?.limit.isFiveHourWindow == true ? .fiveHour : .other
      return ResolvedWidgetLimits(
        scope: targetGroup?.scope,
        mode: effective,
        isDual: false,
        primaryWindow: picked,
        outerWindow: nil,
        innerWindow: nil,
        ringWindows: picked.map { [$0] } ?? [],
        detailWindows: picked.map { [$0] } ?? [],
        multiPoolSections: multiPools,
        poolWindows: poolWindows)

    case .other:
      let targetId = selection?.windowId
      let picked = poolWindows.first(where: { $0.limit.window == targetId }) ?? poolWindows.first
      return ResolvedWidgetLimits(
        scope: targetGroup?.scope,
        mode: .other,
        isDual: false,
        primaryWindow: picked,
        outerWindow: nil,
        innerWindow: nil,
        ringWindows: picked.map { [$0] } ?? [],
        detailWindows: picked.map { [$0] } ?? [],
        multiPoolSections: multiPools,
        poolWindows: poolWindows)
    }
  }

  private static func options(for windows: [CardWindow], scope: String?) -> [WidgetWindowSelection] {
    let has5h = windows.contains { $0.limit.isFiveHourWindow }
    let has7d = windows.contains { $0.limit.isWeeklyWindow }
    if has5h && has7d {
      return [
        WidgetWindowSelection(scope: scope, kind: .dual),
        WidgetWindowSelection(scope: scope, kind: .fiveHour),
        WidgetWindowSelection(scope: scope, kind: .weekly),
      ]
    }
    if has5h { return [WidgetWindowSelection(scope: scope, kind: .fiveHour)] }
    if has7d { return [WidgetWindowSelection(scope: scope, kind: .weekly)] }
    if let first = windows.first {
      return [WidgetWindowSelection(scope: scope, kind: .other, windowId: first.limit.window)]
    }
    return []
  }

  private static func pickTightestPool(from groups: [CardGroup], for kind: WidgetWindowKind) -> CardGroup? {
    func score(_ group: CardGroup) -> (Int, Int) {
      let candidate: CardWindow? =
        switch kind {
        case .fiveHour, .dual:
          group.windows.first(where: { $0.limit.isFiveHourWindow }) ?? group.windows.first
        case .weekly:
          group.windows.first(where: { $0.limit.isWeeklyWindow }) ?? group.windows.first
        case .other:
          group.windows.max { a, b in a.reached != b.reached ? !a.reached : a.percent < b.percent }
        }
      guard let candidate else { return (0, -1) }
      return (candidate.reached ? 1 : 0, candidate.percent)
    }
    return groups.max { score($0) < score($1) }
  }
}
