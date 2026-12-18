import Charts
import KettuKit
import SwiftUI

/// The trend, stacked by agent in the host's agent order, over a scale of three lines. Tapping or
/// dragging picks a bar; the header then shows that period's numbers and each agent's share, which
/// on a phone stand in for the desktop's tooltip. Each agent in the legend shows or hides it.
struct TrendCard: View {
  @Bindable var model: UsagePageModel
  let page: UsagePage
  let days: [DayTotal]
  let names: UsageNames
  var scopeId = ""
  private var order: [String] { names.order }
  @State private var hidden: Set<String> = []

  private var kind: UsageMetric.Kind { model.metric.kind(model.scope) }

  /// The bars, by hour for a one-day range, with each bar's own days or hours.
  private var trend: (unit: TrendUnit, bars: [TrendBar], totals: [DayTotal]) {
    if let hours = page.hours, let totals = page.hourTotals(agent: model.agent) {
      return (
        .hour, page.calendar.hourBars(totals, starts: hours.starts, metric: model.metric, scope: model.scope), totals
      )
    }
    let trend = page.calendar.trend(days, range: page.range, metric: model.metric, scope: model.scope)
    return (trend.unit, trend.bars, days)
  }

  var body: some View {
    let (unit, bars, totals) = trend
    let all = UsageCalendar.series(bars, order: order)
    let shown = all.filter { !hidden.contains($0) }.isEmpty ? all : all.filter { !hidden.contains($0) }
    let now = Date.now.timeIntervalSince1970 * 1000
    let picked = bars.firstIndex { $0.from == model.selected }
    VStack(alignment: .leading, spacing: 0) {
      UsageCardHeader(
        title: Text("Trend"), note: Text("\(unitName(unit)) · \(UsageNaming.long(model.range, page: page))"))
      if let picked, bars.indices.contains(picked) {
        pickedLine(bars[picked], unit: unit, series: shown, totals: totals)
          .padding(.top, 8)
      }
      chart(bars: bars, unit: unit, series: shown, picked: picked, now: now)
        .padding(.top, 10)
      legend(all, bars: bars)
        .padding(.top, 10)
    }
    .kitCard()
  }

  private func unitName(_ unit: TrendUnit) -> String {
    switch unit {
    case .hour: String(localized: "By hour")
    case .day: String(localized: "By day")
    case .week: String(localized: "By week")
    case .month: String(localized: "By month")
    }
  }

  /// The agents with what each used in the range, each a switch for the trend alone; at least one
  /// stays on.
  private func legend(_ series: [String], bars: [TrendBar]) -> some View {
    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
      ForEach(Array(stride(from: 0, to: series.count, by: 2)), id: \.self) { start in
        GridRow {
          ForEach(series[start..<min(start + 2, series.count)], id: \.self) { id in
            let off = hidden.contains(id)
            Button {
              if off {
                hidden.remove(id)
              } else if hidden.count + 1 < series.count {
                hidden.insert(id)
              }
            } label: {
              UsageLegendRow(
                color: Palette.series(id, order: order), name: names.agentName(id),
                value: UsageFormat.value(bars.reduce(0) { $0 + ($1.byAgent[id] ?? 0) }, kind)
              )
              .opacity(off ? 0.4 : 1)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(off ? Text("Hidden") : Text("Shown"))
            .accessibilityHint(Text("Shows or hides it in the chart"))
          }
          if start + 1 == series.count { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
        }
      }
    }
  }

  /// The picked bar's period, its tokens, cost and requests, and each agent's share, in place of
  /// the desktop's tooltip; a tap clears it.
  private func pickedLine(_ bar: TrendBar, unit: TrendUnit, series: [String], totals: [DayTotal]) -> some View {
    var parts = TokenParts()
    for total in totals where total.day >= bar.from && total.day < bar.to { parts.add(total.parts) }
    let sum = series.reduce(0) { $0 + GeometrySafety.nonNegativeFinite(bar.byAgent[$1] ?? 0) }
    let used = series.filter { GeometrySafety.nonNegativeFinite(bar.byAgent[$0] ?? 0) > 0 }.sorted {
      GeometrySafety.nonNegativeFinite(bar.byAgent[$0] ?? 0) > GeometrySafety.nonNegativeFinite(bar.byAgent[$1] ?? 0)
    }
    let turns = model.scope == .kettu
    let count = Double(turns ? parts.turns : parts.requests)
    let tokens = Text(UsageFormat.figure(Double(parts.total))).fontWeight(.semibold).foregroundStyle(Palette.ink)
    let requests = Text(UsageFormat.whole(count))
    return Button {
      model.selected = nil
    } label: {
      HStack(alignment: .top, spacing: 8) {
        UsageFlow(spacing: 10, lineSpacing: 4) {
          Text(label(bar, unit)).fontWeight(.semibold).foregroundStyle(Palette.ink)
          Text("\(tokens) tokens")
          if let cost = parts.cost { Text(UsageFormat.usd(cost)) }
          Text(turns ? "\(requests) turns" : "\(requests) requests")
          ForEach(used, id: \.self) { id in
            HStack(spacing: 4) {
              RoundedRectangle(cornerRadius: 2).fill(Palette.series(id, order: order)).frame(width: 7, height: 7)
              Text(sum > 0 ? UsageFormat.share((bar.byAgent[id] ?? 0) / sum) : "—")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
              Text(verbatim: "\(names.agentName(id)) \(sum > 0 ? UsageFormat.share((bar.byAgent[id] ?? 0) / sum) : "")")
            )
          }
        }
        Spacer(minLength: 4)
        Image(icon: .close)
          .font(Typography.icon(11.5, .semibold))
          .foregroundStyle(Palette.ink3)
          .padding(.top, 2)
      }
      .font(Typography.scaled(12.5, relativeTo: .footnote).monospacedDigit())
      .foregroundStyle(Palette.ink2)
      .lineLimit(1)
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint(Text("Clears the chosen bar"))
  }

  private func label(_ bar: TrendBar, _ unit: TrendUnit) -> String {
    switch unit {
    case .hour:
      UsageFormat.hourSpan(Calendar.current.component(.hour, from: UsageFormat.date(bar.from)))
    case .day: UsageFormat.weekdayDay(bar.from)
    case .week, .month: UsageFormat.range(DayRange(from: bar.from, to: bar.to), calendar: page.calendar)
    }
  }

  // MARK: Chart

  private func chart(bars: [TrendBar], unit: TrendUnit, series: [String], picked: Int?, now: Double) -> some View {
    let dim = 0.35
    let layout = UsageChartSafety.trendLayout(bars: bars, series: series, now: now)
    let points = layout.segments.map { segment in
      let color = Palette.series(segment.agent, order: order)
      return TrendPoint(
        index: segment.index, agent: segment.agent, from: segment.from, to: segment.to,
        color: picked == nil || picked == segment.index ? color : color.opacity(dim))
    }
    let top = layout.top
    let labels = axisLabels(bars, unit)
    let stubColor = Palette.subtle
    let lineColor = Palette.line
    let inkColor = Palette.ink3
    let chartIdentity = "\(scopeId)-\(unit)-\(bars.count)-\(layout.hasSelectableBars)-\(layout.stubs.isEmpty)"
    return Chart {
      TrendMarks(points: points, stubs: layout.stubs, stub: top * 0.015, gap: top * 0.008, stubColor: stubColor)
    }
    .chartXScale(domain: layout.xDomain)
    .chartYScale(domain: layout.yDomain)
    .chartYAxis { UsageScale.axis(top: top, kind: kind, line: lineColor, ink: inkColor) }
    .modifier(TrendXAxisModifier(labels: labels, ink: inkColor))
    .chartLegend(.hidden)
    .modifier(
      TrendChartInteraction(
        enabled: layout.hasSelectableBars, bars: bars, picked: picked, skip: layout.stubs + layout.empty,
        onPick: { index, bars, skip, toggles in
          pick(index, bars: bars, skip: skip, toggles: toggles)
        })
    )
    .id(chartIdentity)
    .transaction { $0.animation = nil }
    .frame(height: 146)
    .accessibilityLabel(Text("Trend"))
    .accessibilityHint(Text("Tap or drag to pick a bar"))
  }

  private static let selectionFeedback = UISelectionFeedbackGenerator()

  private func pick(_ index: Int, bars: [TrendBar], skip: [Int], toggles: Bool) {
    guard bars.indices.contains(index), !skip.contains(index) else {
      if toggles { model.selected = nil }
      return
    }
    let from = bars[index].from
    if from == model.selected {
      if toggles { model.selected = nil }
      return
    }
    model.selected = from
    Self.selectionFeedback.selectionChanged()
  }

  /// Every few bars, named by date: the hours 0:00, 6:00, 12:00 and 18:00 for a day, the month
  /// where it changes or the day otherwise.
  private func axisLabels(_ bars: [TrendBar], _ unit: TrendUnit) -> [Int: String] {
    guard !bars.isEmpty else { return [:] }
    let calendar = Calendar.current
    if unit == .hour {
      return Dictionary(
        uniqueKeysWithValues: bars.enumerated().compactMap { index, bar in
          let date = UsageFormat.date(bar.from)
          let hour = calendar.component(.hour, from: date)
          return calendar.component(.minute, from: date) == 0 && hour % 6 == 0
            ? (index, UsageFormat.axisHour(hour)) : nil
        })
    }
    let step = [1, 2, 3, 7, 14, 28, 56, 91].first { bars.count <= $0 * 5 } ?? max(1, bars.count / 5)
    var labels: [Int: String] = [:]
    for index in stride(from: 0, to: bars.count, by: step) where index == 0 || index < bars.count - 1 {
      let date = UsageFormat.date(bars[index].from)
      labels[index] =
        unit == .month
        ? date.formatted(.dateTime.month(.abbreviated)) : date.formatted(.dateTime.month(.abbreviated).day())
    }
    return labels
  }
}

/// The range by the hour of the day it was used in, the busiest hour in the fox orange and a
/// faint band under the busiest nine. A one-day range's trend is by hour already, so then it
/// covers the last 30 days.
struct TimeOfDayCard: View {
  let model: UsagePageModel
  let page: UsagePage
  var scopeId = ""

  var body: some View {
    let kind = model.metric.kind(model.scope)
    let values = UsageCalendar.hourValues(
      page.summary.clock, agent: model.agent, metric: model.metric, scope: model.scope)
    let most = values.max() ?? 0
    let peak = most.isFinite && most > 0 ? values.firstIndex(of: most) : nil
    let span =
      page.hours != nil ? String(localized: "Last 30 days") : UsageFormat.range(page.clock, calendar: page.calendar)
    VStack(alignment: .leading, spacing: 0) {
      UsageCardHeader(
        title: Text("Time of day"),
        note: peak.map { Text("\(span) · busiest \(UsageFormat.hourSpan($0))") } ?? Text(verbatim: span))
      if let peak {
        chart(values, peak: peak, kind: kind)
          .padding(.top, 10)
        if let busiest = UsageCalendar.busiestHours(values) {
          caption(busiest, total: values.reduce(0, +), kind: kind)
            .padding(.top, 8)
        }
      } else {
        UsageNothing(cost: kind == .cost)
      }
    }
    .kitCard()
  }

  private func chart(_ values: [Double], peak: Int, kind: UsageMetric.Kind) -> some View {
    let top = UsageScale.top(values.max() ?? 0)
    let busiest = UsageCalendar.busiestHours(values)
    let lineColor = Palette.line
    let inkColor = Palette.ink3
    let peakColor = Palette.todPeak
    let barColor = Palette.todBar
    let hourLabels = Dictionary(uniqueKeysWithValues: [0, 6, 12, 18].map { ($0, UsageFormat.axisHour($0)) })
    return Chart {
      TimeOfDayMarks(
        values: values, peak: peak, floorHeight: top * 0.018, peakColor: peakColor, barColor: barColor)
    }
    .chartXScale(domain: -0.5...23.5)
    .chartYScale(domain: 0...top)
    .chartYAxis { UsageScale.axis(top: top, kind: kind, line: lineColor, ink: inkColor) }
    .chartXAxis { TrendAxes.x(hourLabels, ink: inkColor) }
    .chartOverlay { proxy in
      // The busiest nine hours, as a faint band under the baseline.
      GeometryReader { geometry in
        if let busiest, let plot = proxy.plotFrame.map({ geometry[$0] }) {
          ForEach(UsageChartSafety.hourBands(from: busiest.from), id: \.from) { band in
            if let frame = UsageChartSafety.overlayBandFrame(
              startX: proxy.position(forX: Double(band.from) - 0.5),
              endX: proxy.position(forX: Double(band.to) - 0.5),
              plotFrame: plot
            ) {
              Capsule().fill(Palette.faint)
                .frame(width: frame.width, height: 2)
                .position(x: frame.centerX, y: frame.y)
            }
          }
        }
      }
      .allowsHitTesting(false)
    }
    .id(scopeId)
    .transaction { $0.animation = nil }
    .frame(height: 124)
    .accessibilityElement()
    .accessibilityLabel(Text("By hour of the day; the busiest is \(UsageFormat.hourSpan(peak))"))
  }

  private func caption(_ busiest: (from: Int, share: Double), total: Double, kind: UsageMetric.Kind) -> some View {
    let hours = Text("\(UsageFormat.axisHour(busiest.from)) to \(UsageFormat.axisHour(busiest.from + 9))")
      .fontWeight(.medium).foregroundStyle(Palette.ink)
    let share = Text(UsageFormat.share(busiest.share)).fontWeight(.medium).foregroundStyle(Palette.ink)
    let whole = UsageFormat.value(total, kind)
    let text: Text =
      switch kind {
      case .tokens: Text("The busiest 9 hours run from \(hours), \(share) of \(whole) tokens.")
      case .requests: Text("The busiest 9 hours run from \(hours), \(share) of \(whole) requests.")
      case .turns: Text("The busiest 9 hours run from \(hours), \(share) of \(whole) turns.")
      case .cost: Text("The busiest 9 hours run from \(hours), \(share) of \(whole).")
      }
    return
      text
      .font(Typography.scaled(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .monospacedDigit()
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// The scale of a usage chart: a round top over the largest bar, and lines at nothing, half and
/// the top, each named at the left.
nonisolated enum UsageScale {
  /// The largest bar rounded up to a figure that halves cleanly: 1.95M to 2M, 6.2M to 7M.
  static func top(_ most: Double) -> Double {
    UsageChartSafety.scaleTop(most)
  }

  static func axis(top: Double, kind: UsageMetric.Kind, line: Color, ink: Color) -> some AxisContent {
    AxisMarks(position: .leading, values: UsageChartSafety.yTicks(top: top)) { value in
      AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(line)
      AxisValueLabel(horizontalSpacing: 6) {
        if let amount = value.as(Double.self) {
          Text(tickLabel(amount, kind: kind))
            .font(.system(size: 11))
            .foregroundStyle(ink)
        }
      }
    }
  }

  private static func tickLabel(_ amount: Double, kind: UsageMetric.Kind) -> String {
    if amount == 0 { return "0" }
    if kind == .cost {
      let safe = GeometrySafety.finite(amount)
      if safe >= 1, safe.rounded(.towardZero) == safe {
        return safe.formatted(.currency(code: "USD").precision(.fractionLength(0)))
      }
      return UsageFormat.usd(safe)
    }
    return UsageFormat.value(amount, kind)
  }
}

/// Attaches chart X-axis labels only when at least one tick label exists, avoiding empty axis
/// value arrays in Swift Charts.
private struct TrendXAxisModifier: ViewModifier {
  let labels: [Int: String]
  let ink: Color

  func body(content: Content) -> some View {
    if labels.isEmpty {
      content.chartXAxis(.hidden)
    } else {
      content.chartXAxis { TrendAxes.x(labels, ink: ink) }
    }
  }
}

/// Attaches interactive selection and tap/drag gestures only when selectable bars are present,
/// preventing selection graph updates on empty or cached-offline charts.
private struct TrendChartInteraction: ViewModifier {
  let enabled: Bool
  let bars: [TrendBar]
  let picked: Int?
  let skip: [Int]
  let onPick: (Int, [TrendBar], [Int], Bool) -> Void

  func body(content: Content) -> some View {
    if enabled, !bars.isEmpty {
      content
        .chartXSelection(
          value: Binding<Double?>(
            get: { picked.map(Double.init) },
            set: { value in
              guard let value, value.isFinite, !bars.isEmpty else { return }
              let index = GeometrySafety.safeInt(value, in: 0...(bars.count - 1))
              onPick(index, bars, skip, false)
            })
        )
        // A tap picks a bar, or clears the pick on it or off the bars; a press and drag moves along
        // them without taking the page's scroll.
        .chartGesture { proxy in
          SpatialTapGesture()
            .onEnded { tap in
              guard tap.location.x.isFinite, !bars.isEmpty else { return }
              guard let value: Double = proxy.value(atX: tap.location.x), value.isFinite else { return }
              let index = GeometrySafety.safeInt(value, in: 0...(bars.count - 1))
              onPick(index, bars, skip, true)
            }
            .exclusively(
              before: LongPressGesture(minimumDuration: 0.25)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                  if case .second(true, let drag?) = value, drag.location.x.isFinite {
                    proxy.selectXValue(at: drag.location.x)
                  }
                })
        }
    } else {
      content
    }
  }
}

// Charts lays out its marks and axes off the main thread, so none of this is main-actor isolated.

nonisolated struct TrendPoint: Identifiable, Sendable {
  let index: Int
  let agent: String
  /// Where its part of the stack starts and ends.
  let from: Double
  let to: Double
  let color: Color

  var id: String { "\(index)-\(agent)" }
  var start: Double { Double(index) - 0.33 }
  var end: Double { Double(index) + 0.33 }
}

nonisolated struct TrendMarks: ChartContent {
  let points: [TrendPoint]
  let stubs: [Int]
  /// A stub's height in the chart's amounts, about two points.
  let stub: Double
  /// The gap between an agent's part and the next, in the chart's amounts.
  let gap: Double
  let stubColor: Color

  var body: some ChartContent {
    let safeGap = GeometrySafety.nonNegativeFinite(gap)
    let safeStub = GeometrySafety.nonNegativeFinite(stub)
    ForEach(points) { point in
      let from = GeometrySafety.nonNegativeFinite(point.from)
      let to = max(from, GeometrySafety.nonNegativeFinite(point.to, fallback: from) - safeGap)
      RectangleMark(
        xStart: .value("Bar", point.start), xEnd: .value("Bar", point.end),
        yStart: .value("Amount", from), yEnd: .value("Amount", to)
      )
      .foregroundStyle(point.color)
      .cornerRadius(1.5)
    }
    ForEach(stubs, id: \.self) { index in
      RectangleMark(
        xStart: .value("Bar", Double(index) - 0.33), xEnd: .value("Bar", Double(index) + 0.33),
        yStart: .value("Amount", 0), yEnd: .value("Amount", safeStub)
      )
      .foregroundStyle(stubColor)
      .cornerRadius(1)
    }
  }
}

nonisolated struct TimeOfDayMarks: ChartContent {
  let values: [Double]
  let peak: Int
  let floorHeight: Double
  let peakColor: Color
  let barColor: Color

  var body: some ChartContent {
    let safeFloor = GeometrySafety.nonNegativeFinite(floorHeight)
    ForEach(Array(values.enumerated()), id: \.offset) { hour, value in
      let height = max(GeometrySafety.nonNegativeFinite(value), safeFloor)
      RectangleMark(
        xStart: .value("Hour", Double(hour) - 0.33), xEnd: .value("Hour", Double(hour) + 0.33),
        yStart: .value("Amount", 0), yEnd: .value("Amount", height)
      )
      .foregroundStyle(hour == peak ? peakColor : barColor)
      .cornerRadius(1.5)
    }
  }
}

nonisolated enum TrendAxes {
  /// Labels centered under their bars, as the drafts set them.
  static func x(_ labels: [Int: String], ink: Color) -> some AxisContent {
    AxisMarks(values: labels.keys.sorted().map(Double.init)) { value in
      let raw = value.as(Double.self) ?? 0
      let index = GeometrySafety.quantizedBucket(raw, step: 1)
      AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
        if let index, let label = labels[index] { Text(label).font(.system(size: 11)).foregroundStyle(ink).fixedSize() }
      }
    }
  }
}

/// Lays its children out in rows, wrapping to the next row when one is full, as no system
/// layout does.
struct UsageFlow: Layout {
  var spacing: CGFloat = 8
  var lineSpacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let proposedWidth = GeometrySafety.proposalWidth(proposal.width)
    let limit = proposedWidth ?? .infinity
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    let rowGap = GeometrySafety.nonNegativeFinite(lineSpacing)
    var x: CGFloat = 0
    var y: CGFloat = 0
    var line: CGFloat = 0
    var widest: CGFloat = 0
    for subview in subviews {
      let raw = subview.sizeThatFits(.unspecified)
      let width = GeometrySafety.nonNegativeFinite(raw.width)
      let height = GeometrySafety.nonNegativeFinite(raw.height)
      if x > 0, x + width > limit {
        y += line + rowGap
        x = 0
        line = 0
      }
      x += width + gap
      widest = max(widest, x - gap)
      line = max(line, height)
    }
    let resolvedWidth = proposedWidth.map { min(widest, $0) } ?? widest
    return CGSize(width: resolvedWidth, height: y + line)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let gap = GeometrySafety.nonNegativeFinite(spacing)
    let rowGap = GeometrySafety.nonNegativeFinite(lineSpacing)
    var x = bounds.minX
    var y = bounds.minY
    var line: CGFloat = 0
    for subview in subviews {
      let raw = subview.sizeThatFits(.unspecified)
      let size = CGSize(
        width: GeometrySafety.nonNegativeFinite(raw.width),
        height: GeometrySafety.nonNegativeFinite(raw.height)
      )
      if x > bounds.minX, x + size.width > bounds.maxX {
        y += line + rowGap
        x = bounds.minX
        line = 0
      }
      subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + gap
      line = max(line, size.height)
    }
  }
}
