import KettuKit
import SwiftUI
import WidgetKit

/// 套餐限额全尺寸小组件（对齐 Usage V2 同心多窗口环语言）：
/// - Small：单账号黄金平衡构图（同心双环 + 紧迫大百分比 + 7d/5h 双行重置明细）
/// - Medium（方案 A）：双卡同心环，同时看清最紧两个账号的 7d 与 5h 窗口
/// - Large：今日用量头 + 2×2 四账号同心环看板 + 可用重置提示
/// - Lock Screen：圆形仪表 / 横向进度条矩形 / 单行文本
struct PlanLimitsView: View {
  nonisolated static let mostShown = 4

  let entry: UsageEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode

  private var accounts: [LimitCardModel] {
    let ordered = entry.snapshot.leading(entry.account, now: entry.date)
    let cap: Int =
      switch family {
      case .systemLarge: 4
      case .systemMedium: useMediumBars(count: ordered.count) ? 3 : 2
      default: 1
      }
    return ordered.prefix(cap).enumerated().map { index, account in
      // Apply the exact scoped selection to the focused leading account; secondary cards in
      // Medium/Large inherit only the cycle kind so another account's pool scope is never forced.
      let selection: WidgetWindowSelection? =
        if index == 0 {
          entry.windowSelection
        } else if let picked = entry.windowSelection {
          WidgetWindowSelection(scope: nil, kind: picked.kind, windowId: picked.windowId)
        } else {
          nil
        }
      return LimitCardModel(account: account, now: entry.date, windowSelection: selection)
    }
  }

  /// 判断 Medium 尺寸是否采用 3 账号紧凑进度条布局（自动模式下 ≥3 账号启用）。
  private func useMediumBars(count: Int) -> Bool {
    switch entry.mediumStyle {
    case .bars: return true
    case .rings: return false
    case .auto: return count >= 3
    }
  }

  private var accented: Bool { renderingMode == .accented }

  var body: some View {
    content
      .widgetURL(accounts.first.flatMap { LimitCardModel.usageURL($0.account.hostId) })
      .containerBackground(for: .widget) { background }
  }

  @ViewBuilder private var content: some View {
    switch family {
    case .systemLarge:
      LargeLimits(
        cards: accounts,
        todayTokens: entry.snapshot.todayTokens,
        readAt: accounts.first?.readAt,
        metric: entry.metric,
        accented: accented)
    case .systemMedium:
      let totalCount = entry.snapshot.accounts.count
      if useMediumBars(count: totalCount) {
        MediumBarLimits(
          cards: accounts,
          totalAccounts: totalCount,
          readAt: accounts.first?.readAt,
          metric: entry.metric,
          accented: accented)
      } else {
        MediumLimits(
          cards: accounts,
          readAt: accounts.first?.readAt,
          metric: entry.metric,
          accented: accented)
      }
    case .accessoryRectangular:
      RectangularLimit(card: accounts.first, metric: entry.metric)
    case .accessoryCircular:
      CircularLimit(card: accounts.first, metric: entry.metric)
    case .accessoryInline:
      InlineLimit(card: accounts.first, metric: entry.metric)
    default:
      SmallLimit(card: accounts.first, metric: entry.metric, accented: accented)
    }
  }

  @ViewBuilder private var background: some View {
    switch family {
    case .systemSmall, .systemMedium, .systemLarge: Palette.card
    case .accessoryInline: Color.clear
    default: AccessoryWidgetBackground()
    }
  }
}

/// Presentation model for one subscription account inside widgets, resolving deterministic
/// same-pool windows from `WidgetWindowSelection`.
struct LimitCardModel: Identifiable {
  let account: UsageSnapshot.Account
  let now: Date
  let windows: [CardWindow]
  let resolved: ResolvedWidgetLimits
  let tightest: CardWindow?

  var id: String { account.key }

  init(account: UsageSnapshot.Account, now: Date, windowSelection: WidgetWindowSelection? = nil) {
    self.account = account
    self.now = now
    let nowMs = now.timeIntervalSince1970 * 1000
    let sorted = account.allLimits.cardWindows(now: nowMs)
    let resolved = account.resolveWidgetLimits(selection: windowSelection, now: nowMs)
    self.windows = sorted
    self.resolved = resolved
    let pool = resolved.poolWindows.isEmpty ? sorted : resolved.poolWindows
    self.tightest = pool.max { a, b in
      a.reached != b.reached ? !a.reached : a.percent < b.percent
    }
  }

  /// True when rendering concentric dual rings (outer 7d, inner 5h) from the same pool.
  var isDual: Bool { resolved.isDual }

  /// Headline window driven by the chosen configuration (always 5h in dual mode, never jumping to 7d).
  var primaryWindow: CardWindow? { resolved.primaryWindow ?? tightest }

  /// Outer ring window (7d / longest) in dual mode.
  var outerWindow: CardWindow? { resolved.outerWindow }

  /// Inner ring window (5h / shorter) in dual mode.
  var innerWindow: CardWindow? { resolved.innerWindow }

  /// Concentric ring windows (outermost = longest).
  var ringWindows: [CardWindow] { resolved.ringWindows }

  /// Up to two detail rows (preserving main 7d + 5h in dual mode, or the single selected window).
  var detailWindows: [CardWindow] { resolved.detailWindows }

  /// Side-by-side model-pool sections for multi-pool accounts when no single pool is pinned.
  var multiPoolSections: [WidgetPoolSection] { resolved.multiPoolSections }

  /// Human-readable scoped pool name when the card targets a specific model pool (e.g. "Gemini").
  var scopedLabel: String? { resolved.scope.map(WidgetWindowSelection.shortScope) }

  /// Compact account title: custom non-email label first, then shortened agent name.
  var title: String {
    if let label = account.account, !label.isEmpty, !label.contains("@") {
      return label
    }
    if account.agentName == "Google Antigravity" { return "Antigravity" }
    if account.agentName == "Claude Code" { return "Claude" }
    return account.agentName
  }

  /// Header title for rectangular Lock Screen widgets, surfacing the pinned pool when present.
  var displayHeaderTitle: String {
    if let scoped = scopedLabel {
      return "\(title) · \(scoped)"
    }
    return tier.map { "\(title) \($0)" } ?? title
  }

  /// Concise prefix for Lock Screen inline widgets (prefers the short pool name when scoped).
  var inlineTitle: String {
    scopedLabel ?? title
  }

  /// Plan tier pill (e.g. "Plus", "Max", "Pro").
  var tier: String? {
    if let tier = account.tier, !tier.isEmpty { return tier }
    if let plan = account.plan {
      let words = plan.split(separator: " ")
      if words.count >= 2 { return String(words.last!) }
    }
    return nil
  }

  /// Tightest window share (0.0...1.0).
  var tightestShare: Double {
    guard let tightest else { return 0 }
    return tightest.reached ? 1 : min(1, max(0, Double(tightest.percent) / 100))
  }

  /// Whole percentage (0...100) for `window` under the active used/remaining display mode.
  static func displayPercent(for window: CardWindow, metric: LimitMetricMode) -> Int {
    let used = window.reached ? 100 : min(100, max(0, window.percent))
    return metric == .used ? used : max(0, 100 - used)
  }

  /// Normalized progress share (0.0...1.0) for `window` under the active used/remaining mode.
  static func barShare(for window: CardWindow, metric: LimitMetricMode) -> Double {
    Double(displayPercent(for: window, metric: metric)) / 100
  }

  /// Primary window percentage label: "84%", "16%", or "—".
  func primaryPercentText(metric: LimitMetricMode = .used) -> String {
    guard let primary = primaryWindow else { return "—" }
    return "\(Self.displayPercent(for: primary, metric: metric))%"
  }

  /// Plain integer for the Lock Screen circular opening: "22" or "—".
  func primaryNumber(metric: LimitMetricMode = .used) -> String {
    guard let primary = primaryWindow else { return "—" }
    return String(Self.displayPercent(for: primary, metric: metric))
  }

  /// Primary window semantic text color (amber >= 70% used, red >= 90% used).
  var primaryTextColor: Color {
    guard let primary = primaryWindow else { return Palette.ink }
    return Self.textColor(for: primary)
  }

  /// Tightest window percentage text (used by OverviewWidget compact columns).
  func tightestPercentText(metric: LimitMetricMode = .used) -> String {
    guard let tightest else { return "—" }
    return "\(Self.displayPercent(for: tightest, metric: metric))%"
  }

  /// Tightest window percentage text (default used mode).
  var tightestPercentText: String {
    tightestPercentText(metric: .used)
  }

  /// Tightest window semantic text color.
  var tightestTextColor: Color {
    guard let tightest else { return Palette.ink }
    return Self.textColor(for: tightest)
  }

  /// Card severity across visible windows: bad (reached or >= 90%), warn (70–89%), or normal.
  enum Severity { case normal, warn, bad }

  var severity: Severity {
    let visible =
      if !multiPoolSections.isEmpty {
        multiPoolSections.flatMap(\.windows)
      } else if !detailWindows.isEmpty {
        detailWindows
      } else {
        tightest.map { [$0] } ?? []
      }
    if visible.contains(where: { $0.reached || $0.level == .bad }) { return .bad }
    if visible.contains(where: { $0.level == .warn }) { return .warn }
    return .normal
  }

  /// True when any visible window on this card is exhausted.
  var isReached: Bool {
    let visible = !multiPoolSections.isEmpty ? multiPoolSections.flatMap(\.windows) : detailWindows
    return visible.contains(where: \.reached)
  }

  /// True when this card should surface the High / Full alert badge (exhausted or >= 85% used).
  var showsHighBadge: Bool {
    severity == .bad || (severity == .warn && (tightest?.percent ?? 0) >= 85)
  }

  /// Caption beneath the Small widget headline figure: "5h reached", "5-hour used", or "5-hour left".
  func primaryCaption(metric: LimitMetricMode = .used) -> String {
    guard let primary = primaryWindow else { return String(localized: "Plan limits") }
    let short = Self.briefWindow(primary.limit)
    if primary.reached { return String(localized: "\(short) reached") }
    if metric == .remaining {
      return String(localized: "\(Self.shortWindow(primary.limit)) left")
    }
    return String(localized: "\(Self.shortWindow(primary.limit)) used")
  }

  /// "Read 9:38" (or abbreviated month/day when from an earlier day).
  var readAt: String {
    let observed = account.allLimits.map(\.observedAt).max() ?? account.limit.observedAt
    let date = Date(timeIntervalSince1970: observed / 1000)
    let when =
      Calendar.current.isDate(date, inSameDayAs: now)
      ? date.formatted(date: .omitted, time: .shortened)
      : date.formatted(.dateTime.month(.abbreviated).day())
    return String(localized: "Read \(when)")
  }

  static func textColor(for window: CardWindow) -> Color {
    if window.reached || window.level == .bad { return Palette.limitBad }
    if window.level == .warn { return Palette.planWarnText }
    return Palette.ink
  }

  /// Semantic progress fill color (matches desktop Usage V2 thresholds).
  static func barColor(for window: CardWindow) -> Color {
    if window.reached || window.level == .bad { return Palette.limitBad }
    if window.level == .warn { return Palette.limitWarn }
    return Palette.limitOk
  }

  /// Short cycle label safe for tight widget columns ("7d", "5h", "30d", "1y"), handling
  /// scoped ids such as `five_hour_gemini_models` and `seven_day_claude_and_gpt_models`.
  static func briefWindow(_ limit: PlanLimit) -> String {
    limit.widgetBriefLabel
  }

  static func shortWindow(_ limit: PlanLimit) -> String {
    if limit.isFiveHourWindow { return String(localized: "5-hour") }
    if limit.isWeeklyWindow { return String(localized: "7-day") }
    switch limit.window {
    case "monthly": return String(localized: "Monthly")
    case "annual": return String(localized: "Annual")
    default: return limit.label
    }
  }

  /// 极短重置时间："1h 59m"、"11:20"、"Thu"、"Nov 8"（用于空间充裕的 Small 与锁屏）。
  func shortReset(_ limit: PlanLimit) -> String? {
    guard let ms = limit.resetsAt else { return nil }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let apart = date.timeIntervalSince(now)
    if apart <= 0 { return String(localized: "Reset") }
    if apart < 3 * 3600 {
      let hours = Int(apart / 3600)
      let mins = Int((apart.truncatingRemainder(dividingBy: 3600)) / 60)
      if hours > 0 { return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h" }
      return "\(max(1, mins))m"
    }
    if apart < 86_400 {
      return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute())
    }
    if apart < 7 * 86_400 {
      return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// 双列子卡专用超紧凑重置时间（≤ 3 字符，如 "45m"、"2h"、"Sun"，杜绝挤压 100% 百分比）。
  func compactReset(_ limit: PlanLimit) -> String? {
    guard let ms = limit.resetsAt else { return nil }
    let date = Date(timeIntervalSince1970: ms / 1000)
    let apart = date.timeIntervalSince(now)
    if apart <= 0 { return String(localized: "Reset") }
    if apart < 3600 {
      return "\(max(1, Int(apart / 60)))m"
    }
    if apart < 86_400 {
      return "\(max(1, Int((apart / 3600).rounded())))h"
    }
    if apart < 7 * 86_400 {
      return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// "resets 11:20" / "resets Thu"，用于锁屏矩形和单行微件。
  func resetsPhrase(_ limit: PlanLimit) -> String? {
    guard let short = shortReset(limit) else { return nil }
    if let ms = limit.resetsAt, Date(timeIntervalSince1970: ms / 1000) <= now {
      return String(localized: "reset \(short)")
    }
    return String(localized: "resets \(short)")
  }

  /// 今日 Token 紧凑格式："398.2M"、"4.2M"、"840K"。
  static func formatTokens(_ count: Int) -> String {
    let value = Double(count)
    if value >= 1_000_000_000 { return String(format: "%.1fB", value / 1_000_000_000) }
    if value >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
    if value >= 1_000 { return String(format: "%.0fK", value / 1_000) }
    return "\(count)"
  }

  static func usageURL(_ hostId: String) -> URL? {
    var parts = URLComponents()
    parts.scheme = "kettu"
    parts.host = "usage"
    parts.queryItems = [URLQueryItem(name: "host", value: hostId)]
    return parts.url
  }
}

// MARK: 桌面小组件：Small / Medium / Large

/// Small (2x2): header with agent mark and tier/alert pill; either side-by-side dual-pool
/// concentric rings for multi-pool accounts (e.g. Antigravity) or concentric rings beside the
/// pinned headline percentage and window breakdown rows.
private struct SmallLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    if let card {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 5) {
          AgentMark(card.account.markAgentId, size: 15, mono: accented)
          Text(
            verbatim: card.multiPoolSections.isEmpty
              ? (card.scopedLabel.map { "\(card.title) · \($0)" } ?? card.title) : card.title
          )
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
          Spacer(minLength: 4)
          if card.showsHighBadge && !accented {
            LimitAlertPill(reached: card.isReached)
          } else if let tier = card.tier {
            TierPill(text: tier, accented: accented)
          }
        }

        if !card.multiPoolSections.isEmpty {
          SmallMultiPoolContent(sections: card.multiPoolSections, metric: metric, accented: accented)
            .padding(.top, 9)
        } else {
          HStack(spacing: 10) {
            PlanRings(
              windows: card.ringWindows, size: 50, stroke: 4.8, gap: 2.4, showRemaining: metric == .remaining
            )
            .widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
              Text(card.primaryPercentText(metric: metric))
                .font(.system(size: 24, weight: .semibold).monospacedDigit())
                .tracking(-0.6)
                .foregroundStyle(accented ? Palette.ink : card.primaryTextColor)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
              Text(verbatim: card.primaryCaption(metric: metric))
                .font(.system(size: 10.5))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          }
          .padding(.top, 9)

          Spacer(minLength: 6)

          VStack(spacing: 3) {
            ForEach(card.detailWindows, id: \.limit.window) { window in
              WindowMetricRow(
                name: LimitCardModel.briefWindow(window.limit),
                percent: "\(LimitCardModel.displayPercent(for: window, metric: metric))%",
                color: accented ? Palette.ink : LimitCardModel.textColor(for: window),
                reset: card.shortReset(window.limit),
                fontSize: 11.5)
            }
          }
          .padding(.top, 7)
          .overlay(alignment: .top) {
            Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    } else {
      NoLimits()
    }
  }
}

/// Side-by-side dual-pool layout inside one Small card for multi-pool accounts (such as
/// Antigravity's Gemini and Claude/GPT pools), matching the in-app Usage card halves.
private struct SmallMultiPoolContent: View {
  let sections: [WidgetPoolSection]
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    HStack(spacing: 0) {
      ForEach(Array(sections.prefix(2).enumerated()), id: \.element.id) { index, section in
        VStack(spacing: 5) {
          Text(verbatim: section.displayScope)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .minimumScaleFactor(0.82)

          PlanRings(
            windows: section.windows, size: 42, stroke: 4.2, gap: 2.0, showRemaining: metric == .remaining
          )
          .widgetAccentable()

          Spacer(minLength: 2)

          VStack(spacing: 2) {
            ForEach(section.windows.prefix(2), id: \.limit.window) { window in
              HStack(spacing: 2) {
                Text(verbatim: LimitCardModel.briefWindow(window.limit))
                  .foregroundStyle(Palette.ink3)
                Spacer(minLength: 2)
                Text(verbatim: "\(LimitCardModel.displayPercent(for: window, metric: metric))%")
                  .fontWeight(.semibold)
                  .foregroundStyle(accented ? Palette.ink : LimitCardModel.textColor(for: window))
              }
              .font(.system(size: 10.5).monospacedDigit())
              .lineLimit(1)
            }
          }
          .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(index == 0 ? .trailing : .leading, 5)
        .overlay(alignment: .leading) {
          if index > 0 {
            Rectangle().fill(Palette.lineSubtle).frame(width: 0.5)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// Medium（4×2，经典双环）：双卡同心多窗口环，带临界红/琥珀语义描边与已用/剩余口径胶囊。
private struct MediumLimits: View {
  let cards: [LimitCardModel]
  let readAt: String?
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    if cards.isEmpty {
      NoLimits()
    } else {
      VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 6) {
          Text("Plan limits")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ink)
          MetricModePill(metric: metric, accented: accented)
          Spacer(minLength: 6)
          if let readAt {
            Text(verbatim: readAt)
              .font(.system(size: 11).monospacedDigit())
              .foregroundStyle(Palette.faint)
          }
        }
        .lineLimit(1)

        HStack(spacing: 8) {
          ForEach(cards) { card in
            if let url = LimitCardModel.usageURL(card.account.hostId) {
              Link(destination: url) {
                AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
              }
              .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
              AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// Medium（4×2，3 账号紧凑进度条模式）：多订阅用户一屏看全 3 个最紧账号的进度条与重置倒计时。
private struct MediumBarLimits: View {
  let cards: [LimitCardModel]
  let totalAccounts: Int
  let readAt: String?
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    if cards.isEmpty {
      NoLimits()
    } else {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 6) {
          Text("Plan limits")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ink)
          MetricModePill(metric: metric, accented: accented)
          Spacer(minLength: 6)
          if let readAt {
            Text(verbatim: readAt)
              .font(.system(size: 11).monospacedDigit())
              .foregroundStyle(Palette.faint)
          }
        }
        .lineLimit(1)

        Spacer(minLength: 8)

        VStack(spacing: 9) {
          ForEach(cards) { card in
            if let url = LimitCardModel.usageURL(card.account.hostId) {
              Link(destination: url) {
                CompactAccountBarRow(card: card, metric: metric, accented: accented)
              }
            } else {
              CompactAccountBarRow(card: card, metric: metric, accented: accented)
            }
          }
        }

        Spacer(minLength: 6)

        if totalAccounts > cards.count {
          HStack {
            Text("+\(totalAccounts - cards.count) more accounts")
              .foregroundStyle(Palette.ink3)
            Spacer(minLength: 6)
            Text("Usage")
              .fontWeight(.semibold)
              .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
          }
          .font(.system(size: 10.5))
          .padding(.top, 5)
          .overlay(alignment: .top) {
            Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// Compact single-row account bar shared by Medium (3-account bar layout) and Overview Large.
struct CompactAccountBarRow: View {
  let card: LimitCardModel
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    let focus = card.primaryWindow
    let barColor: Color =
      if accented {
        .primary
      } else if let focus {
        LimitCardModel.barColor(for: focus)
      } else {
        Palette.limitOk
      }
    let fillShare: Double = focus.map { LimitCardModel.barShare(for: $0, metric: metric) } ?? 0
    let resetText: String = {
      guard let focus else { return "" }
      let win = LimitCardModel.briefWindow(focus.limit)
      if let reset = card.compactReset(focus.limit) {
        return "\(win) · \(reset)"
      }
      return win
    }()

    HStack(spacing: 7) {
      AgentMark(card.account.markAgentId, size: 14, mono: accented)
      Text(verbatim: card.tier.map { "\(card.title) \($0)" } ?? card.title)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Palette.ink)
        .lineLimit(1)
        .frame(width: 82, alignment: .leading)

      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(accented ? Color.primary.opacity(0.18) : Palette.ringTrack)
          if fillShare > 0 {
            Capsule()
              .fill(barColor)
              .frame(width: max(4, geo.size.width * fillShare))
          }
        }
      }
      .frame(height: 5)
      .widgetAccentable()

      Text(verbatim: card.primaryPercentText(metric: metric))
        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(accented ? Palette.ink : card.primaryTextColor)
        .frame(width: 34, alignment: .trailing)

      Text(verbatim: resetText)
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
        .frame(width: 48, alignment: .trailing)
    }
    .accessibilityElement(children: .combine)
  }
}

/// Large（4×4）：今日 Token 概览（若有）+ 2×2 四账号 Usage V2 同心环网格 + 底部可用重置提示。
private struct LargeLimits: View {
  let cards: [LimitCardModel]
  let todayTokens: Int?
  let readAt: String?
  let metric: LimitMetricMode
  let accented: Bool

  private var resetHint: String? {
    guard let card = cards.first(where: { ($0.account.resetsCount ?? 0) > 0 }),
      let count = card.account.resetsCount
    else { return nil }
    return String(localized: "\(count) reset available on \(card.title)")
  }

  var body: some View {
    if cards.isEmpty {
      NoLimits()
    } else {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if let tokens = todayTokens, tokens > 0 {
            Text(verbatim: LimitCardModel.formatTokens(tokens))
              .font(.system(size: 21, weight: .bold).monospacedDigit())
              .tracking(-0.5)
              .foregroundStyle(Palette.ink)
            Text("tokens today")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(Palette.ink3)
          } else {
            Text("Plan limits")
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(Palette.ink)
          }
          MetricModePill(metric: metric, accented: accented)
          Spacer(minLength: 6)
          if let readAt {
            Text(verbatim: readAt)
              .font(.system(size: 11).monospacedDigit())
              .foregroundStyle(Palette.faint)
          }
        }
        .lineLimit(1)

        let topRow = Array(cards.prefix(2))
        let bottomRow = Array(cards.dropFirst(2).prefix(2))
        VStack(spacing: 9) {
          HStack(spacing: 9) {
            ForEach(topRow) { card in
              linkedCard(card)
            }
          }
          if !bottomRow.isEmpty {
            HStack(spacing: 9) {
              ForEach(bottomRow) { card in
                linkedCard(card)
              }
              if bottomRow.count == 1 {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
              }
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        HStack(spacing: 5) {
          if let hint = resetHint {
            Image(icon: .repeat).font(.system(size: 12)).foregroundStyle(Palette.ink3)
            Text(verbatim: hint)
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          } else {
            Text("\(cards.count) accounts tracked")
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          Spacer(minLength: 6)
          Text("Usage")
            .fontWeight(.semibold)
            .foregroundStyle(accented ? Palette.ink : Palette.primaryInk)
        }
        .font(.system(size: 11))
        .padding(.top, 7)
        .overlay(alignment: .top) {
          Rectangle().fill(Palette.lineSubtle).frame(height: 0.5)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  @ViewBuilder private func linkedCard(_ card: LimitCardModel) -> some View {
    if let url = LimitCardModel.usageURL(card.account.hostId) {
      Link(destination: url) {
        AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      AccountLimitCard(card: card, ringSize: 38, metric: metric, accented: accented)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// 单个订阅账号的同心环内卡（Medium 双卡与 Large 2×2 复用），高危/预警状态自动高亮底色与描边。
private struct AccountLimitCard: View {
  let card: LimitCardModel
  let ringSize: CGFloat
  let metric: LimitMetricMode
  let accented: Bool

  private var cardFill: Color {
    if accented { return Color.primary.opacity(card.severity == .bad ? 0.14 : 0.08) }
    switch card.severity {
    case .bad: return Palette.dangerTint
    case .warn: return Palette.warningTint
    case .normal: return Palette.subtle
    }
  }

  private var cardStroke: Color {
    if accented { return .clear }
    switch card.severity {
    case .bad: return Palette.dangerBorder
    case .warn: return Palette.limitWarn.opacity(0.32)
    case .normal: return .clear
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 5) {
        AgentMark(card.account.markAgentId, size: 15, mono: accented)
        Text(verbatim: card.title)
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
        Spacer(minLength: 3)
        if card.showsHighBadge && !accented {
          LimitAlertPill(reached: card.isReached)
        } else if let tier = card.tier {
          TierPill(text: tier, accented: accented, onSubtle: true)
        }
      }

      Spacer(minLength: 0)

      HStack(spacing: 6) {
        PlanRings(
          windows: card.ringWindows, size: ringSize, stroke: 4.0, gap: 1.9, showRemaining: metric == .remaining
        )
        .widgetAccentable()
        VStack(alignment: .leading, spacing: 4) {
          ForEach(card.detailWindows, id: \.limit.window) { window in
            WindowMetricRow(
              name: LimitCardModel.briefWindow(window.limit),
              percent: "\(LimitCardModel.displayPercent(for: window, metric: metric))%",
              color: accented ? Palette.ink : LimitCardModel.textColor(for: window),
              reset: card.compactReset(window.limit),
              fontSize: 11,
              compact: true)
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(
      cardFill,
      in: RoundedRectangle(cornerRadius: 15, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .strokeBorder(cardStroke, lineWidth: 0.6)
    )
    .accessibilityElement(children: .combine)
  }
}

/// 顶栏口径指示胶囊（Used / Left），帮助一眼区分当前百分比口径。
struct MetricModePill: View {
  let metric: LimitMetricMode
  let accented: Bool

  var body: some View {
    Text(metric == .used ? "Used" : "Left")
      .font(.system(size: 9.5, weight: .semibold))
      .foregroundStyle(Palette.ink3)
      .padding(.horizontal, 5.5)
      .padding(.vertical, 1.5)
      .background(
        accented ? Color.primary.opacity(0.10) : Palette.subtle,
        in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      )
  }
}

/// 临界/触顶告警胶囊（替代常规档位胶囊，立刻聚焦将满账号）。
private struct LimitAlertPill: View {
  let reached: Bool

  var body: some View {
    Text(reached ? "Full" : "High")
      .font(.system(size: 10, weight: .bold))
      .foregroundStyle(Palette.limitBad)
      .lineLimit(1)
      .padding(.horizontal, 5.5)
      .padding(.vertical, 1.5)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .strokeBorder(Palette.dangerBorder, lineWidth: 0.6)
      )
  }
}

/// 对齐的三列窗口明细行：窗口短名 + 右对齐百分比 + 右对齐重置时刻。
private struct WindowMetricRow: View {
  let name: String
  let percent: String
  let color: Color
  let reset: String?
  let fontSize: CGFloat
  var compact = false

  var body: some View {
    HStack(spacing: compact ? 3 : 4) {
      Text(verbatim: name)
        .font(.system(size: compact ? fontSize - 0.5 : fontSize).monospacedDigit())
        .foregroundStyle(Palette.ink3)
        .frame(minWidth: compact ? 15 : 18, alignment: .leading)
      Text(verbatim: percent)
        .fontWeight(.semibold)
        .foregroundStyle(color)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: compact ? 31 : 34, alignment: .trailing)
      Spacer(minLength: 2)
      if let reset {
        Text(verbatim: reset)
          .font(.system(size: fontSize - 0.5).monospacedDigit())
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
    }
    .font(.system(size: fontSize).monospacedDigit())
    .lineLimit(1)
  }
}

/// 精简套餐档位胶囊（如 Plus / Max / Pro）。
private struct TierPill: View {
  let text: String
  let accented: Bool
  var onSubtle = false

  var body: some View {
    Text(verbatim: text)
      .font(.system(size: 10.5, weight: .semibold))
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      .padding(.horizontal, 6)
      .padding(.vertical, 1.5)
      .background(
        accented ? Color.primary.opacity(0.10) : (onSubtle ? Palette.card : Palette.subtle),
        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 5, style: .continuous)
          .strokeBorder(Palette.line, lineWidth: 0.5)
      )
  }
}

private struct NoLimits: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        Image(.kettuIcon)
          .resizable()
          .frame(width: 15, height: 15)
          .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        Text("Plan limits").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
        Spacer(minLength: 4)
      }
      Spacer(minLength: 0)
      Text("No plan limits yet").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
      Text("Open Tutti once an agent on your computer reports its limits.")
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.ink3)
        .lineLimit(3)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

// MARK: Lock Screen widgets (Accessory Rectangular / Circular / Inline)

/// Lock Screen rectangular widget: renders dual 7d + 5h bars with per-row reset labels in dual
/// mode, or one focused bar for single-window selections (5-hour / weekly) and single-window plans.
private struct RectangularLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode

  var body: some View {
    VStack(alignment: .leading, spacing: 3.5) {
      if let card, let primary = card.primaryWindow {
        if card.detailWindows.count >= 2 {
          let first = card.detailWindows[0]
          let second = card.detailWindows[1]
          HStack(spacing: 4) {
            AgentMark(card.account.markAgentId, size: 12, mono: true)
            Text(verbatim: card.displayHeaderTitle)
              .font(.system(size: 11.5, weight: .semibold))
              .lineLimit(1)
            Spacer(minLength: 4)
          }
          .widgetAccentable()

          LockWindowBarRow(
            label: LimitCardModel.briefWindow(first.limit),
            share: LimitCardModel.barShare(for: first, metric: metric),
            percentText: "\(LimitCardModel.displayPercent(for: first, metric: metric))%",
            reset: card.compactReset(first.limit),
            height: 4.0,
            opacity: 0.78)
          LockWindowBarRow(
            label: LimitCardModel.briefWindow(second.limit),
            share: LimitCardModel.barShare(for: second, metric: metric),
            percentText: "\(LimitCardModel.displayPercent(for: second, metric: metric))%",
            reset: card.compactReset(second.limit),
            height: 4.0,
            opacity: 1.0)
        } else {
          HStack(spacing: 5) {
            AgentMark(card.account.markAgentId, size: 13, mono: true)
            Text(verbatim: card.displayHeaderTitle)
              .font(.system(size: 12.5, weight: .semibold))
              .lineLimit(1)
            Spacer(minLength: 4)
            Text(card.primaryPercentText(metric: metric))
              .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
          }
          .widgetAccentable()

          GeometryReader { geo in
            let share = LimitCardModel.barShare(for: primary, metric: metric)
            ZStack(alignment: .leading) {
              Capsule().fill(.primary.opacity(0.24))
              if share > 0 {
                Capsule()
                  .fill(.primary)
                  .frame(width: max(4, geo.size.width * share))
              }
            }
          }
          .frame(height: 4.5)
          .widgetAccentable()

          let reset = card.resetsPhrase(primary.limit)
          let sub = [LimitCardModel.briefWindow(primary.limit), reset].compactMap(\.self).joined(separator: " · ")
          Text(verbatim: sub)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      } else {
        Text("Plan limits").font(.headline).widgetAccentable()
        Text("None yet").foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Compact single-window progress row for Lock Screen rectangular widgets with inline reset time.
private struct LockWindowBarRow: View {
  let label: String
  let share: Double
  let percentText: String
  let reset: String?
  let height: CGFloat
  let opacity: Double

  var body: some View {
    HStack(spacing: 4.5) {
      Text(verbatim: label)
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 18, alignment: .leading)
        .lineLimit(1)
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule().fill(.primary.opacity(0.22))
          if share > 0 {
            Capsule()
              .fill(.primary.opacity(opacity))
              .frame(width: max(3.5, geo.size.width * min(1, max(0, share))))
          }
        }
      }
      .frame(height: height)
      .widgetAccentable()
      Text(verbatim: percentText)
        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(.primary.opacity(opacity))
        .frame(width: 28, alignment: .trailing)
        .lineLimit(1)
      if let reset {
        Text(verbatim: reset)
          .font(.system(size: 9.5).monospacedDigit())
          .foregroundStyle(.secondary)
          .frame(minWidth: 22, alignment: .trailing)
          .lineLimit(1)
      }
    }
  }
}

/// Lock Screen circular gauge with pure full-size agent mark (no cramped interior letters):
/// - Dual mode (default): concentric 270-degree arcs (outer 7d, inner 5h), 15.5pt mark, 5h figure.
/// - Single-window mode (5h / weekly / single-window fallback): 4.8pt bold arc, 19pt mark, figure.
private struct CircularLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode

  private static let arcSpan: CGFloat = 0.75
  private static let singleStroke: CGFloat = 4.8
  private static let dualStroke: CGFloat = 3.0
  private static let dualGap: CGFloat = 2.0

  private func share(for window: CardWindow?) -> CGFloat {
    guard let window else { return 0 }
    return CGFloat(min(1, max(0, LimitCardModel.barShare(for: window, metric: metric))))
  }

  private var accessibilitySummary: String {
    guard let card else { return "—" }
    if card.isDual, let outer = card.outerWindow, let inner = card.innerWindow {
      let innerPct = LimitCardModel.displayPercent(for: inner, metric: metric)
      let outerPct = LimitCardModel.displayPercent(for: outer, metric: metric)
      return
        "\(LimitCardModel.briefWindow(inner.limit)) \(innerPct)%, \(LimitCardModel.briefWindow(outer.limit)) \(outerPct)%"
    }
    guard let primary = card.primaryWindow else { return "—" }
    let pct = LimitCardModel.displayPercent(for: primary, metric: metric)
    return "\(LimitCardModel.briefWindow(primary.limit)) \(pct)%"
  }

  var body: some View {
    let isDual = card?.isDual == true && card?.outerWindow != nil && card?.innerWindow != nil
    ZStack {
      if isDual, let card {
        let outerInset = Self.dualStroke / 2 + 1.0
        let innerInset = outerInset + Self.dualStroke + Self.dualGap
        let outerShare = share(for: card.outerWindow)
        let innerShare = share(for: card.innerWindow)

        // Outer 270-degree arc: weekly (7d) quota at softer contrast.
        Circle()
          .trim(from: 0, to: Self.arcSpan)
          .stroke(.primary.opacity(0.22), style: StrokeStyle(lineWidth: Self.dualStroke, lineCap: .round))
          .rotationEffect(.degrees(135))
          .padding(outerInset)

        if outerShare > 0 {
          Circle()
            .trim(from: 0, to: Self.arcSpan * max(0.025, outerShare))
            .stroke(.primary.opacity(0.56), style: StrokeStyle(lineWidth: Self.dualStroke, lineCap: .round))
            .rotationEffect(.degrees(135))
            .padding(outerInset)
        }

        // Inner 270-degree arc: 5-hour quota at full brightness.
        Circle()
          .trim(from: 0, to: Self.arcSpan)
          .stroke(.primary.opacity(0.22), style: StrokeStyle(lineWidth: Self.dualStroke, lineCap: .round))
          .rotationEffect(.degrees(135))
          .padding(innerInset)

        if innerShare > 0 {
          Circle()
            .trim(from: 0, to: Self.arcSpan * max(0.025, innerShare))
            .stroke(.primary, style: StrokeStyle(lineWidth: Self.dualStroke, lineCap: .round))
            .rotationEffect(.degrees(135))
            .padding(innerInset)
        }

        AgentMark(card.account.markAgentId, size: 15.5, mono: true)
          .offset(y: -1)
      } else {
        let inset = Self.singleStroke / 2 + 1.0
        let primaryShare = share(for: card?.primaryWindow)

        Circle()
          .trim(from: 0, to: Self.arcSpan)
          .stroke(.primary.opacity(0.24), style: StrokeStyle(lineWidth: Self.singleStroke, lineCap: .round))
          .rotationEffect(.degrees(135))
          .padding(inset)

        if primaryShare > 0 {
          Circle()
            .trim(from: 0, to: Self.arcSpan * max(0.02, primaryShare))
            .stroke(.primary, style: StrokeStyle(lineWidth: Self.singleStroke, lineCap: .round))
            .rotationEffect(.degrees(135))
            .padding(inset)
        }

        if let card {
          AgentMark(card.account.markAgentId, size: 19, mono: true)
            .offset(y: -1)
        } else {
          Text(verbatim: "—")
            .font(.system(size: 16, weight: .bold))
            .offset(y: -1)
        }
      }
    }
    .overlay(alignment: .bottom) {
      Text(card?.primaryNumber(metric: metric) ?? "—")
        .font(.system(size: isDual ? 10.0 : 10.5, weight: .bold).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.bottom, 0.5)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .widgetAccentable()
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(card?.displayHeaderTitle ?? String(localized: "Plan limits")))
    .accessibilityValue(Text(accessibilitySummary))
  }
}

/// Lock Screen inline widget above the clock: explicitly names the cycle ("Claude 5h 22% · 7d 57%"
/// in dual mode, or "Claude 5h 22% · resets 1h 40m" in single-window mode).
private struct InlineLimit: View {
  let card: LimitCardModel?
  let metric: LimitMetricMode

  var body: some View {
    if let card {
      if card.isDual, let outer = card.outerWindow, let inner = card.innerWindow {
        let innerPct = LimitCardModel.displayPercent(for: inner, metric: metric)
        let outerPct = LimitCardModel.displayPercent(for: outer, metric: metric)
        let innerLabel = LimitCardModel.briefWindow(inner.limit)
        let outerLabel = LimitCardModel.briefWindow(outer.limit)
        Text(verbatim: "\(card.inlineTitle) \(innerLabel) \(innerPct)% · \(outerLabel) \(outerPct)%")
      } else if let primary = card.primaryWindow {
        let label = LimitCardModel.briefWindow(primary.limit)
        let pct = LimitCardModel.displayPercent(for: primary, metric: metric)
        if let reset = card.shortReset(primary.limit) {
          Text(verbatim: "\(card.inlineTitle) \(label) \(pct)% · \(reset)")
        } else {
          Text(verbatim: "\(card.inlineTitle) \(label) \(pct)%")
        }
      } else {
        Text("No plan limits yet")
      }
    } else {
      Text("No plan limits yet")
    }
  }
}

#Preview(as: .systemMedium) {
  PlanLimitsWidget()
} timeline: {
  UsageEntry(date: .now, snapshot: .sample(now: .now))
  UsageEntry(date: .now, snapshot: UsageSnapshot())
}
