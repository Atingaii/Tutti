import CoreGraphics
import Foundation

/// Aggregated usage figures for one range and scope, along with the day boundaries they cover.
public struct UsagePage: Sendable {
  /// Hourly breakdown backing a one-day trend chart.
  public struct HourlySummary: Sendable {
    public var starts: [Double]
    public var summary: UsageSummary

    public init(starts: [Double], summary: UsageSummary) {
      self.starts = starts
      self.summary = summary
    }
  }

  public var calendar: UsageCalendar
  public var today: Double
  /// Day starts indexed by `summary.days`, plus the exclusive end of the last day.
  public var starts: [Double]
  public var range: DayRange
  public var summary: UsageSummary
  /// Hourly sums for a one-day range, or `nil` for multi-day ranges.
  public var hours: HourlySummary?
  /// Range covered by `summary.clock` (the selected range, or the last 30 days for one day).
  public var clock: DayRange

  public init(
    calendar: UsageCalendar,
    today: Double,
    starts: [Double],
    range: DayRange,
    summary: UsageSummary,
    hours: HourlySummary?,
    clock: DayRange
  ) {
    self.calendar = calendar
    self.today = today
    self.starts = starts
    self.range = range
    self.summary = summary
    self.hours = hours
    self.clock = clock
  }

  public func days(agent: String?) -> [DayTotal] {
    calendar.dayTotals(summary, starts: starts, agent: agent)
  }

  /// Hourly totals for a one-day range, or `nil` when hourly data is absent.
  public func hourTotals(agent: String?) -> [DayTotal]? {
    hours.map { calendar.dayTotals($0.summary, starts: $0.starts, agent: agent) }
  }
}

/// Host metadata used to resolve merged usage state across online and offline computers.
public struct UsageHostSlot: Hashable, Sendable {
  public var id: String
  public var isConnected: Bool

  public init(id: String, isConnected: Bool) {
    self.id = id
    self.isConnected = isConnected
  }

  /// Stable key identifying both host selection and connectivity state.
  public var stateKey: String { "\(id)/\(isConnected)" }
}

/// Pure merge and offline-switching resolution for `UsagePageModel`.
public enum UsagePageMerge {
  public struct Result: Sendable {
    public var page: UsagePage?
    public var status: UsageStatus?
    public var used: [String: [String]]

    public init(page: UsagePage?, status: UsageStatus?, used: [String: [String]]) {
      self.page = page
      self.status = status
      self.used = used
    }
  }

  /// Stable key list for the active host filter and connection states.
  public static func hostKey(_ hosts: [UsageHostSlot]) -> [String] {
    hosts.map(\.stateKey)
  }

  /// Merges per-host pages covering the same day/hour boundaries, prioritizing online hosts and
  /// falling back to cached offline pages without leaking data from hosts outside `hosts`.
  public static func merge(
    hosts: [UsageHostSlot],
    pages: [String: UsagePage],
    statuses: [String: UsageStatus],
    latest: String?
  ) -> Result {
    let hostIds = Set(hosts.map(\.id))
    let scopedPages = pages.filter { hostIds.contains($0.key) }
    let used = scopedPages.mapValues(\.summary.agents)
    let found = hosts.compactMap { scopedPages[$0.id] }
    let online = hosts.filter { $0.isConnected && scopedPages[$0.id] != nil }
    let fresh = (online.first { $0.id == latest } ?? online.first).flatMap { scopedPages[$0.id] }

    let mergedPage: UsagePage?
    if var merged = fresh ?? found.first {
      let same = found.filter {
        $0.starts == merged.starts && $0.range == merged.range && $0.hours?.starts == merged.hours?.starts
      }
      merged.summary = sum(same.map(\.summary))
      if let hours = merged.hours {
        merged.hours = UsagePage.HourlySummary(
          starts: hours.starts,
          summary: sum(same.compactMap { $0.hours?.summary })
        )
      }
      mergedPage = merged
    } else {
      mergedPage = nil
    }

    let statusList = hosts.compactMap { statuses[$0.id] }
    let mergedStatus: UsageStatus? =
      statusList.count < 2
      ? statusList.first
      : UsageStatus(
        fromComputer: statusList.contains(where: \.fromComputer),
        scanning: statusList.compactMap(\.scanning).first,
        recordSince: statusList.compactMap(\.recordSince).min(),
        logs: statusList.flatMap(\.logs),
        unavailable: statusList.allSatisfy(\.unavailable)
      )

    return Result(page: mergedPage, status: mergedStatus, used: used)
  }

  /// Combines several hosts' summaries into one summary; per-day, clock, model, and project sums
  /// aggregate matching rows downstream.
  public static func sum(_ list: [UsageSummary]) -> UsageSummary {
    var seen: Set<String> = []
    return UsageSummary(
      days: list.flatMap(\.days),
      clock: list.flatMap(\.clock),
      models: list.flatMap(\.models),
      projects: list.flatMap(\.projects),
      sources: list.reduce(into: [:]) { $0.merge($1.sources) { first, _ in first } },
      first: list.compactMap(\.first).filter(\.isFinite).min(),
      agents: list.flatMap(\.agents).filter { seen.insert($0).inserted },
      pricesAsOf: list.map(\.pricesAsOf).max() ?? ""
    )
  }
}

/// Finite, non-degenerate chart geometry and domain helpers for Swift Charts in Usage screens.
///
/// Every helper rejects `NaN`, infinities, negative spans, and empty domains so Swift Charts never
/// encounters invalid `ClosedRange` bounds, degenerate scales, or invalid overlay geometry during
/// offline host switches or cached-data transitions.
public enum UsageChartSafety {
  /// A sanitized stacked segment for one bar and one agent.
  public struct TrendSegment: Equatable, Sendable {
    public var index: Int
    public var agent: String
    public var from: Double
    public var to: Double

    public init(index: Int, agent: String, from: Double, to: Double) {
      self.index = index
      self.agent = agent
      self.from = from
      self.to = to
    }
  }

  /// Sanitized data ready to feed into `TrendCard`'s Swift Chart without ever trapping.
  public struct TrendLayout: Equatable, Sendable {
    public var segments: [TrendSegment]
    public var stubs: [Int]
    public var empty: [Int]
    public var top: Double
    public var xDomain: ClosedRange<Double>
    public var yDomain: ClosedRange<Double>

    public var hasSelectableBars: Bool { !segments.isEmpty }
  }

  /// A contiguous hour band under the time-of-day baseline, with strictly ascending bounds.
  public struct HourBand: Hashable, Sendable {
    public var from: Int
    public var to: Int

    public init(from: Int, to: Int) {
      self.from = from
      self.to = to
    }
  }

  /// Finite, valid overlay coordinates for one time-of-day band capsule.
  public struct OverlayBandFrame: Equatable, Sendable {
    public var width: CGFloat
    public var centerX: CGFloat
    public var y: CGFloat

    public init(width: CGFloat, centerX: CGFloat, y: CGFloat) {
      self.width = width
      self.centerX = centerX
      self.y = y
    }
  }

  /// Rounds the largest bar up to a clean finite positive top that halves cleanly (e.g. 1.95M -> 2M,
  /// 6.2M -> 7M). Never returns `0`, negative, `NaN`, or `.infinity`.
  public static func scaleTop(_ most: Double) -> Double {
    guard most.isFinite, most > 0 else { return 1 }
    let exponent = floor(log10(most))
    guard exponent.isFinite else { return 1 }
    let magnitude = pow(10, exponent)
    guard magnitude.isFinite, magnitude > 0 else { return 1 }
    let ratio = most / magnitude
    guard ratio.isFinite else { return 1 }
    let step = ratio < 2 ? magnitude / 2 : magnitude
    guard step.isFinite, step > 0 else { return 1 }
    let scaled = ceil(most / step) * step
    if scaled.isFinite, scaled > 0 {
      return max(scaled, step)
    }
    return most.isFinite && most > 0 ? most : 1
  }

  /// Always-valid X domain for `barCount` discrete bars, strictly increasing even when `barCount <= 0`.
  public static func xDomain(barCount: Int) -> ClosedRange<Double> {
    let safeCount = max(barCount, 1)
    let upper = Double(safeCount) - 0.5
    return upper.isFinite && upper > -0.5 ? (-0.5)...upper : (-0.5)...0.5
  }

  /// Always-valid strictly positive Y domain `[0, top]`.
  public static func yDomain(maxValue: Double) -> ClosedRange<Double> {
    0...scaleTop(maxValue)
  }

  /// Three finite Y-axis ticks `[0, top / 2, top]`.
  public static func yTicks(top: Double) -> [Double] {
    let safeTop = top.isFinite && top > 0 ? top : 1
    return [0, safeTop / 2, safeTop]
  }

  /// Builds sanitized stacked bar segments, future stubs, empty indices, and chart domains from
  /// `bars` and `series`. Duplicate series IDs, negative numbers, `NaN`, and infinities are filtered.
  public static func trendLayout(bars: [TrendBar], series: [String], now: Double) -> TrendLayout {
    var seenSeries: Set<String> = []
    let uniqueSeries = series.filter { seenSeries.insert($0).inserted }
    let safeNow = now.isFinite ? now : Double.greatestFiniteMagnitude

    var segments: [TrendSegment] = []
    var stubs: [Int] = []
    var most = 0.0

    for (index, bar) in bars.enumerated() {
      var barTotal = 0.0
      for id in uniqueSeries {
        let value = GeometrySafety.nonNegativeFinite(bar.byAgent[id] ?? 0)
        guard value > 0 else { continue }
        let next = barTotal + value
        guard next.isFinite else { break }
        barTotal = next
      }
      if barTotal > most { most = barTotal }

      if bar.from.isFinite, bar.from > safeNow {
        stubs.append(index)
        continue
      }
      guard barTotal > 0 else { continue }
      var base = 0.0
      for id in uniqueSeries {
        let value = GeometrySafety.nonNegativeFinite(bar.byAgent[id] ?? 0)
        guard value > 0 else { continue }
        let end = base + value
        guard end.isFinite, end > base else { continue }
        segments.append(TrendSegment(index: index, agent: id, from: base, to: end))
        base = end
      }
    }

    let top = scaleTop(most)
    let stubSet = Set(stubs)
    let pointIndices = Set(segments.map(\.index))
    let empty = bars.indices.filter { !stubSet.contains($0) && !pointIndices.contains($0) }

    return TrendLayout(
      segments: segments,
      stubs: stubs,
      empty: empty,
      top: top,
      xDomain: xDomain(barCount: bars.count),
      yDomain: 0...top
    )
  }

  /// Sanitizes a donut chart's slice values and reports whether a valid positive total exists.
  public static func positiveTotal(of values: [Double]) -> Double {
    var total = 0.0
    for value in values {
      let safe = GeometrySafety.nonNegativeFinite(value)
      guard safe > 0 else { continue }
      let next = total + safe
      if next.isFinite { total = next }
    }
    return total
  }

  /// Splits `length` contiguous hours starting at `from` into 1 or 2 ascending `[from, to)` bands
  /// within `0...24` so wrapped midnight intervals always have unique `from` identifiers.
  public static func hourBands(from: Int, length: Int = 9) -> [HourBand] {
    let clampedLength = min(max(length, 1), 24)
    let start = ((from % 24) + 24) % 24
    if start + clampedLength <= 24 {
      return [HourBand(from: start, to: start + clampedLength)]
    }
    return [
      HourBand(from: start, to: 24),
      HourBand(from: 0, to: start + clampedLength - 24),
    ]
  }

  /// Computes finite capsule overlay geometry for a time-of-day band, returning `nil` when the
  /// chart plot frame or projected coordinates are invalid, null, or degenerate during teardown.
  public static func overlayBandFrame(
    startX: CGFloat?,
    endX: CGFloat?,
    plotFrame: CGRect?,
    inset: CGFloat = 2,
    yOffset: CGFloat = 4
  ) -> OverlayBandFrame? {
    guard let plot = plotFrame, GeometrySafety.isValidRect(plot), plot.width > 0, plot.height > 0 else {
      return nil
    }
    guard let start = startX, let end = endX, start.isFinite, end.isFinite else {
      return nil
    }
    let lo = min(start, end)
    let hi = max(start, end)
    let safeInset = GeometrySafety.nonNegativeFinite(inset)
    let width = GeometrySafety.nonNegativeFinite(hi - lo - safeInset)
    let centerX = plot.minX + (lo + hi) / 2
    let y = plot.maxY + GeometrySafety.finite(yOffset)
    guard width > 0, centerX.isFinite, y.isFinite else { return nil }
    return OverlayBandFrame(width: width, centerX: centerX, y: y)
  }
}
