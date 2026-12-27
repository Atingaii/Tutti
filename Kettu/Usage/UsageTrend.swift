import KettuKit
import SwiftUI

/// The metric over the range as stacked bars, an agent a color. A finger that slides over it
/// writes the bar's values into the title and the legend; a legend row hides its agent.
struct UsageTrendCard: View {
  let board: UsageBoard
  let rangeText: String
  @State private var hidden: Set<String> = []
  @State private var picked: Int?
  @Environment(\.dynamicTypeSize) private var typeSize

  private var trend: UsageBoard.Trend { board.trend }

  var body: some View {
    let plot = UsagePlot(trend, hidden: hidden)
    let bar = picked.flatMap { trend.bars.indices.contains($0) ? trend.bars[$0] : nil }
    UsageCard(title: Text(verbatim: title)) {
      if let picked, let bar {
        UsageRead(name: name(bar), value: UsageWords.value(plot.totals[picked], trend.kind))
      } else {
        UsageMeta(text: Text(verbatim: rangeText))
      }
    } content: {
      UsagePlotView(plot: plot, picked: picked, labels: labels) { index, tapped in
        guard trend.bars.indices.contains(index), !trend.bars[index].later else { return }
        picked = tapped && picked == index ? nil : index
      }
      .padding(.top, 10)
      .accessibilityElement()
      .accessibilityLabel(Text(verbatim: title))
      .accessibilityValue(Text(verbatim: spoken(plot, bar)))
      .accessibilityAdjustableAction { step($0) }
      legend(plot, bar)
      foot(plot)
    }
    .sensoryFeedback(.selection, trigger: picked)
    .onChange(of: trend.bars) { picked = nil }
    .onChange(of: trend.series.map(\.id)) { hidden = [] }
  }

  // MARK: Legend

  private func legend(_ plot: UsagePlot, _ bar: UsageBoard.Trend.Bar?) -> some View {
    let columns = Array(
      repeating: GridItem(.flexible(), spacing: 22), count: typeSize >= .xxxLarge ? 1 : 2)
    return LazyVGrid(columns: columns, spacing: 0) {
      ForEach(Array(trend.series.enumerated()), id: \.element.id) { index, series in
        let off = hidden.contains(series.id)
        let value = bar?.values[index] ?? trend.bars.reduce(0) { $0 + $1.values[index] }
        Button {
          toggle(series.id)
        } label: {
          HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3).fill(Palette.usageAgent(series.color)).frame(width: 9, height: 9)
              .padding(.trailing, 7)
            Text(verbatim: series.name).lineLimit(1)
            Spacer(minLength: 6)
            Text(verbatim: UsageWords.value(value, trend.kind)).fontWeight(.medium).strikethrough(off)
              .foregroundStyle(Palette.ink).lineLimit(1).layoutPriority(1)
          }
          .frame(minHeight: 32)
          .opacity(off ? 0.4 : 1)
          .contentShape(Rectangle().inset(by: -3))
        }
        .buttonStyle(.plain)
        .accessibilityValue(Text(verbatim: UsageWords.value(value, trend.kind)))
        .accessibilityAddTraits(off ? [] : .isSelected)
        .accessibilityHint(off ? Text("Shows it in the chart") : Text("Hides it in the chart"))
      }
      if let average = plot.average {
        HStack(spacing: 7) {
          DashMark().stroke(Palette.ink.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [2.6, 2]))
            .frame(width: 11, height: 2).padding(.trailing, -2)
          Text(verbatim: averageName).lineLimit(1).minimumScaleFactor(0.8)
          Spacer(minLength: 4)
          if case .line(let value) = average {
            Text(verbatim: UsageWords.value(value, trend.kind)).fontWeight(.medium).foregroundStyle(Palette.ink)
          }
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
      }
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote)).tracking(-0.14).monospacedDigit()
    .foregroundStyle(Palette.ink2)
    .padding(.top, 6)
  }

  private func toggle(_ id: String) {
    picked = nil
    if hidden.contains(id) {
      hidden.remove(id)
    } else if hidden.count < trend.series.count - 1 {
      hidden.insert(id)
    }
  }

  // MARK: Words

  private var title: String {
    let metric = UsageWords.metric(trend.kind)
    return switch trend.unit {
    case .hour: String(localized: "\(metric) per hour")
    case .day: String(localized: "\(metric) per day")
    case .week: String(localized: "\(metric) per week")
    case .month: String(localized: "\(metric) per month")
    }
  }

  private var averageName: String {
    switch trend.unit {
    case .hour: String(localized: "30-day average")
    case .day: String(localized: "Daily average")
    case .week: String(localized: "Weekly average")
    case .month: String(localized: "Monthly average")
    }
  }

  /// "Thu, Dec 17", "Dec 7 – Dec 13", "14:00 – 15:00".
  private func name(_ bar: UsageBoard.Trend.Bar) -> String {
    switch trend.unit {
    case .hour: "\(UsageFormat.clock(bar.from)) – \(UsageFormat.clock(bar.to))"
    case .day: UsageFormat.weekdayDay(bar.from)
    case .week: UsageWords.span(DayRange(from: bar.from, to: bar.to), board.calendar)
    case .month: UsageFormat.date(bar.from).formatted(.dateTime.month(.wide).year())
    }
  }

  /// "9:00", or "9 AM" where the clock counts to 12; a plan window's hours keep their minutes.
  private func hour(_ at: Double) -> String {
    let parts = board.calendar.calendar.dateComponents([.hour, .minute], from: UsageFormat.date(at))
    guard parts.minute == 0, let hour = parts.hour else { return UsageFormat.clock(at) }
    return UsageFormat.axisHour(hour)
  }

  private func foot(_ plot: UsagePlot) -> some View {
    UsageFoot {
      if let best = plot.best {
        let bar = trend.bars[best]
        let when =
          switch trend.unit {
          case .hour: hour(bar.from)
          case .month: UsageFormat.date(bar.from).formatted(.dateTime.month(.abbreviated).year())
          default: UsageFormat.day(bar.from)
          }
        Text("Busiest \(Text.figure(when)) · \(UsageWords.value(plot.totals[best], trend.kind))")
      }
      let begun = trend.bars.count { !$0.later }
      let days = Text.figure(String(localized: "\("\(plot.used)") of \("\(begun)")"))
      switch trend.unit {
      case .hour: Text("Used in \(days) hours")
      case .day: Text("Used on \(days) days")
      case .week: Text("Used in \(days) weeks")
      case .month: Text("Used in \(days) months")
      }
    }
  }

  private func spoken(_ plot: UsagePlot, _ bar: UsageBoard.Trend.Bar?) -> String {
    if let picked, let bar { return "\(name(bar)), \(UsageWords.value(plot.totals[picked], trend.kind))" }
    guard let best = plot.best else { return "" }
    return String(
      localized: "Busiest \(name(trend.bars[best])), \(UsageWords.value(plot.totals[best], trend.kind))")
  }

  private func step(_ direction: AccessibilityAdjustmentDirection) {
    let last = trend.bars.lastIndex { !$0.later } ?? 0
    switch direction {
    case .increment: picked = min(last, (picked ?? last - 1) + 1)
    case .decrement: picked = max(0, (picked ?? last + 1) - 1)
    @unknown default: break
    }
  }

  // MARK: Labels

  /// The words under the bars: the weekdays of a week, every seventh day of a month, and so on,
  /// counted back from the last bar.
  private var labels: [UsagePlotView.Label] {
    let bars = trend.bars
    guard let last = bars.last else { return [] }
    let calendar = board.calendar.calendar
    switch trend.unit {
    case .hour:
      if bars.count <= 8 { return bars.indices.map { .init(index: $0, text: UsageFormat.clock(bars[$0].from)) } }
      return bars.indices.compactMap { index in
        let parts = calendar.dateComponents([.hour, .minute], from: UsageFormat.date(bars[index].from))
        guard parts.minute == 0, let hour = parts.hour, hour % 6 == 0 else { return nil }
        return .init(index: index, text: UsageFormat.axisHour(hour), leading: index == 0)
      }
    case .day where bars.count <= 8:
      return bars.indices.map { index in
        bars[index].now
          ? .init(index: index, text: String(localized: "Today"), strong: true)
          : .init(
            index: index, text: UsageFormat.date(bars[index].from).formatted(.dateTime.weekday(.abbreviated)))
      }
    default:
      let step = trend.unit == .week ? 13 : trend.unit == .month ? max(1, bars.count / 4) : bars.count > 40 ? 28 : 7
      return stride(from: bars.count - 1, to: 0, by: -step).map { index in
        if index == bars.count - 1, last.now {
          let text =
            switch trend.unit {
            case .week: String(localized: "This week")
            case .month: String(localized: "This month")
            default: String(localized: "Today")
            }
          return .init(index: index, text: text, strong: true, trailing: true)
        }
        let date = UsageFormat.date(bars[index].from)
        let text =
          trend.unit == .month
          ? date.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
          : date.formatted(.dateTime.month(.abbreviated).day())
        return .init(index: index, text: text, trailing: index == bars.count - 1)
      }
    }
  }
}

private nonisolated struct DashMark: Shape {
  func path(in rect: CGRect) -> Path {
    Path {
      $0.move(to: CGPoint(x: rect.minX, y: rect.midY))
      $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
    }
  }
}

/// The trend's bars with the hidden agents left out, and the scale they stand on.
struct UsagePlot {
  enum Average {
    case line(Double)
    /// One for each bar, an hour's own.
    case steps([Double])
  }

  let trend: UsageBoard.Trend
  /// The places in the series that show.
  let shown: [Int]
  let totals: [Double]
  let used: Int
  let best: Int?
  let average: Average?
  let top: Double
  let parts: Int

  init(_ trend: UsageBoard.Trend, hidden: Set<String>) {
    self.trend = trend
    shown = trend.series.indices.filter { !hidden.contains(trend.series[$0].id) }
    let shown = shown
    let totals = trend.bars.map { bar in shown.reduce(0) { $0 + bar.values[$1] } }
    self.totals = totals
    used = totals.count { $0 > 0 }
    best = totals.indices.max { totals[$0] < totals[$1] }.flatMap { totals[$0] > 0 ? $0 : nil }
    var most = totals.max() ?? 0
    if let usual = trend.usual {
      let steps = trend.bars.indices.map { index in shown.reduce(0) { $0 + usual[$1][index] } }
      average = steps.contains { $0 > 0 } ? .steps(steps) : nil
      most = max(most, steps.max() ?? 0)
    } else if used > 1 {
      average = .line(totals.reduce(0, +) / Double(used))
    } else {
      average = nil
    }
    (top, parts) = Self.scale(most)
  }

  /// A round top for the axis and the parts it is cut into.
  static func scale(_ most: Double) -> (top: Double, parts: Int) {
    guard most.isFinite, most > 0 else { return (1, 2) }
    let unit = pow(10, floor(log10(most)))
    let steps: [(Double, Int)] = [(1, 2), (1.5, 3), (2, 2), (3, 3), (4, 2), (5, 2), (6, 3), (8, 2), (10, 2)]
    let step = steps.first { $0.0 * unit >= most * 0.999 } ?? (10, 2)
    return (step.0 * unit, step.1)
  }
}

/// The bars, drawn in one canvas.
struct UsagePlotView: View {
  struct Label: Hashable {
    var index: Int
    var text: String
    var strong = false
    var leading = false
    var trailing = false
  }

  let plot: UsagePlot
  let picked: Int?
  let labels: [Label]
  let at: (Int, Bool) -> Void
  @ScaledMetric(relativeTo: .caption2) private var scaledText: CGFloat = 11
  @State private var width: CGFloat = 0

  private let tall: CGFloat = 150
  private let head: CGFloat = 8
  private var text: CGFloat { min(scaledText, 17) }
  private var gutter: CGFloat { 36 * max(1, text / 11) }

  var body: some View {
    // Read here rather than while drawing, so a change of unit redraws the axis.
    let unit = TokenUnitStore.shared.unit
    Canvas { context, size in draw(context, size, unit) }
      .frame(height: tall + text + 13)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: {
        width = $0
      }
      .usageScrub { point, tapped in
        let count = plot.trend.bars.count
        guard count > 0, width > gutter else { return }
        let index = Int((point.x - gutter) / ((width - gutter) / CGFloat(count)))
        at(min(count - 1, max(0, index)), tapped)
      }
  }

  private func draw(_ context: GraphicsContext, _ size: CGSize, _ unit: TokenUnit) {
    let trend = plot.trend
    let bars = trend.bars
    guard !bars.isEmpty, size.width > gutter else { return }
    let step = (size.width - gutter) / CGFloat(bars.count)
    let wide = max(1.6, step * (bars.count > 60 ? 0.78 : 0.7))
    func y(_ value: Double) -> CGFloat { tall - CGFloat(value / plot.top) * (tall - head) }
    func label(_ text: String, _ color: Color = Palette.ink3) -> GraphicsContext.ResolvedText {
      context.resolve(Text(verbatim: text).font(.system(size: self.text)).foregroundStyle(color))
    }

    if trend.unit == .day, bars.count <= 31 {
      for (index, bar) in bars.enumerated() where bar.weekend {
        context.fill(
          Path(CGRect(x: gutter + CGFloat(index) * step, y: head, width: step, height: tall - head)),
          with: .color(Palette.ink.opacity(0.035)))
      }
    }
    for part in 0...plot.parts {
      let value = plot.top * Double(part) / Double(plot.parts)
      var line = Path()
      line.move(to: CGPoint(x: gutter, y: y(value)))
      line.addLine(to: CGPoint(x: size.width, y: y(value)))
      context.stroke(line, with: .color(part == 0 ? Palette.line : Palette.lineSubtle), lineWidth: 1)
      let name =
        part == 0
        ? "0"
        : trend.kind == .cost
          ? UsageFormat.usdShort(value)
          : trend.kind == .tokens
            ? unit.text(value, followingLanguage: UsageFormat.figure) : UsageFormat.figure(value)
      context.draw(label(name), at: CGPoint(x: gutter - 7, y: y(value)), anchor: .trailing)
    }

    for (index, bar) in bars.enumerated() where plot.totals[index] > 0 {
      let x = gutter + CGFloat(index) * step + (step - wide) / 2
      let on = picked == index
      var its = context
      if picked == nil, bar.now { its.opacity = 0.55 }
      let segments = plot.shown.filter { bar.values[$0] > 0 }
      var sum = 0.0
      for (order, place) in segments.enumerated() {
        let low = y(sum)
        sum += bar.values[place]
        let last = order == segments.count - 1
        let height = max(0.6, low - y(sum) - (last ? 0 : 0.8))
        let rect = CGRect(x: x, y: last ? y(sum) : low - height, width: wide, height: height)
        let round = last ? min(2.2, height, wide / 2) : 0
        its.fill(
          Path(
            roundedRect: rect,
            cornerRadii: RectangleCornerRadii(topLeading: round, topTrailing: round)),
          with: .color(
            picked == nil || on ? Palette.usageAgent(trend.series[place].color) : Palette.ink.opacity(0.17)))
      }
    }

    switch plot.average {
    case .line(let value)?:
      var line = Path()
      line.move(to: CGPoint(x: gutter, y: y(value)))
      line.addLine(to: CGPoint(x: size.width, y: y(value)))
      context.stroke(
        line, with: .color(Palette.ink.opacity(0.45)), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
    case .steps(let values)?:
      var line = Path()
      for (index, value) in values.enumerated() {
        let x = gutter + CGFloat(index) * step
        line.move(to: CGPoint(x: x + 1.5, y: y(value)))
        line.addLine(to: CGPoint(x: x + step - 1.5, y: y(value)))
      }
      context.stroke(
        line, with: .color(Palette.ink.opacity(0.45)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
    case nil: break
    }

    // The words under the bars, from the last one back while they do not touch.
    var room = CGFloat.infinity
    for each in labels.sorted(by: { $0.index > $1.index }) {
      let words = label(each.text, each.strong ? Palette.ink : Palette.ink3)
      let wide = words.measure(in: size).width
      let middle = gutter + (CGFloat(each.index) + 0.5) * step
      let x =
        each.trailing
        ? size.width - wide : each.leading ? gutter : min(size.width - wide, max(gutter - 7, middle - wide / 2))
      guard x + wide + 6 <= room else { continue }
      context.draw(words, at: CGPoint(x: x, y: tall + 7), anchor: .topLeading)
      room = x
    }
  }
}
