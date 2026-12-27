import KettuKit
import SwiftUI

/// Every day of the last 12 months, shaded by its tokens, and what they add up to.
struct UsageActivityCard: View {
  let board: UsageBoard
  @State private var picked: Int?
  @Environment(\.dynamicTypeSize) private var typeSize

  private var activity: UsageBoard.Activity { board.activity }

  var body: some View {
    UsageCard(title: Text("Activity")) {
      if let picked, activity.days.indices.contains(picked) {
        UsageRead(
          name: UsageFormat.weekdayDay(activity.days[picked]),
          value: activity.tokens[picked] > 0
            ? UsageFormat.tokenFigure(Double(activity.tokens[picked])) : String(localized: "None"))
      } else {
        HStack(spacing: 3) {
          Text("Less").padding(.trailing, 3)
          ForEach(0..<5, id: \.self) { level in
            RoundedRectangle(cornerRadius: 3).fill(Palette.usageHeat(level, inside: true)).frame(width: 11, height: 11)
          }
          Text(LocalizedStringResource("Activity scale: More", defaultValue: "More")).padding(.leading, 3)
        }
        .font(Typography.scaled(12, relativeTo: .caption)).foregroundStyle(Palette.ink3).lineLimit(1)
        .accessibilityHidden(true)
      }
    } content: {
      Text(verbatim: note).font(Typography.facts).foregroundStyle(Palette.ink3).padding(.top, 4)
        .fixedSize(horizontal: false, vertical: true)
      grid.padding(.top, 12)
      facts.padding(.top, 14).padding(.bottom, 2)
    }
    .sensoryFeedback(.selection, trigger: picked)
    .onChange(of: activity.days) { picked = nil }
  }

  private var note: String {
    let year = String(localized: "Last 12 months")
    guard activity.inside != nil else { return year }
    let outside =
      switch board.ask.range {
      case _ where board.ask.span != nil, .custom:
        String(localized: "days outside \(UsageWords.span(board.range, board.calendar)) are gray")
      case .days(1): String(localized: "days outside today are gray")
      case .days(let n): String(localized: "days outside the last \(n) days are gray")
      case .all: ""
      }
    return "\(year) · \(outside)"
  }

  // MARK: The days

  private let pitch: CGFloat = 15.5
  private let cell: CGFloat = 12.5
  private let head: CGFloat = 18

  /// The place of the first day in its week, from the calendar's first weekday.
  private var lead: Int {
    guard let first = activity.days.first else { return 0 }
    let weekday = board.calendar.calendar.component(.weekday, from: UsageFormat.date(first)) - 1
    return (weekday - board.calendar.firstWeekday + 7) % 7
  }

  private var grid: some View {
    HStack(alignment: .top, spacing: 8) {
      weekdays
      ScrollView(.horizontal) {
        Canvas { context, _ in draw(context) }
          .frame(width: CGFloat((lead + activity.days.count + 6) / 7) * pitch, height: head + 7 * pitch)
          .contentShape(Rectangle())
          .onTapGesture(coordinateSpace: .local) { point in
            let row = Int((point.y - head) / pitch)
            let index = Int(point.x / pitch) * 7 + row - lead
            guard point.y >= head, (0..<7).contains(row), activity.days.indices.contains(index) else { return }
            picked = picked == index ? nil : index
          }
          .padding(.trailing, 14).padding(.vertical, 1)
      }
      .scrollIndicators(.hidden)
      .defaultScrollAnchor(.trailing)
      .mask {
        HStack(spacing: 0) {
          LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 22)
          Color.black
        }
      }
    }
    .padding(.trailing, -14)
    .accessibilityElement()
    .accessibilityLabel(Text("Activity"))
    .accessibilityValue(Text(verbatim: spoken))
    .accessibilityAdjustableAction { direction in
      let last = activity.days.count - 1
      switch direction {
      case .increment: picked = min(last, (picked ?? last - 1) + 1)
      case .decrement: picked = max(0, (picked ?? last + 1) - 1)
      @unknown default: break
      }
    }
  }

  private var spoken: String {
    guard let picked, activity.days.indices.contains(picked) else {
      return String(localized: "\(activity.active) active days")
    }
    return
      "\(UsageFormat.weekdayDay(activity.days[picked])), \(UsageFormat.tokenFigure(Double(activity.tokens[picked])))"
  }

  private var weekdays: some View {
    let symbols = board.calendar.calendar.shortStandaloneWeekdaySymbols
    let first = board.calendar.firstWeekday
    return VStack(alignment: .leading, spacing: 0) {
      ForEach([0, 2, 4], id: \.self) { row in
        Text(verbatim: symbols[(first + row) % 7]).lineLimit(1).minimumScaleFactor(0.6)
          .frame(width: 26, height: pitch, alignment: .leading)
          .padding(.bottom, pitch)
      }
    }
    .font(.system(size: 11)).foregroundStyle(Palette.ink3)
    .padding(.top, head)
  }

  private func draw(_ context: GraphicsContext) {
    var month = -1
    let calendar = board.calendar.calendar
    for (index, day) in activity.days.enumerated() {
      let place = lead + index
      let (column, row) = (place / 7, place % 7)
      if row == 0 {
        let parts = calendar.dateComponents([.month, .day], from: UsageFormat.date(day))
        if let its = parts.month, its != month, (parts.day ?? 32) <= 7 {
          month = its
          context.draw(
            Text(verbatim: UsageFormat.date(day).formatted(.dateTime.month(.abbreviated))).font(.system(size: 11))
              .foregroundStyle(Palette.ink3),
            at: CGPoint(x: CGFloat(column) * pitch, y: 0), anchor: .topLeading)
        }
      }
      let rect = CGRect(x: CGFloat(column) * pitch + 1, y: head + CGFloat(row) * pitch, width: cell, height: cell)
      let shape = Path(roundedRect: rect, cornerRadius: 3)
      let inside = activity.inside?.contains(day) ?? true
      context.fill(shape, with: .color(Palette.usageHeat(activity.levels[index], inside: inside)))
      if index == picked {
        context.stroke(shape, with: .color(Palette.control), lineWidth: 2.2)
      } else if day == board.today {
        context.stroke(shape, with: .color(Palette.ink), lineWidth: 1.5)
      }
    }
  }

  // MARK: The sums

  private var facts: some View {
    let columns = Array(
      repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 3)
    let streaks = activity.streaks
    return LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
      fact(
        Text("Active days"), "\(activity.active)",
        Text("of \(UsageBoard.activityDays)"))
      fact(Text("Daily average"), UsageFormat.tokenFigure(activity.average), nil)
      if let weekday = activity.weekday {
        fact(
          Text("Busiest weekday"), board.calendar.calendar.shortStandaloneWeekdaySymbols[weekday.index],
          Text(verbatim: UsageFormat.share(weekday.share)))
      }
      fact(Text("Current streak"), String(localized: "\(streaks.current) days"), nil)
      if let longest = streaks.longest {
        fact(
          Text("Longest streak"), String(localized: "\(longest.days) days"),
          Text("since \(UsageFormat.day(longest.from))")
        )
        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
      }
    }
  }

  private func fact(_ name: Text, _ value: String, _ more: Text?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      name.font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text(verbatim: value).font(Typography.scaled(16, .semibold, relativeTo: .callout)).tracking(-0.32)
          .foregroundStyle(Palette.ink)
        if let more { more.font(Typography.facts).tracking(-0.13).foregroundStyle(Palette.ink3) }
      }
      .monospacedDigit()
    }
    .lineLimit(1).minimumScaleFactor(0.8)
    .accessibilityElement(children: .combine)
  }
}

/// The metric by hour of the day, with the nine hours that hold the most.
struct UsageHoursCard: View {
  let hours: UsageBoard.Hours
  let board: UsageBoard
  let rangeText: String
  @State private var picked: Int?
  @State private var width: CGFloat = 0

  var body: some View {
    UsageCard(title: Text("Time of day")) {
      if let picked {
        UsageRead(name: span(picked, 1), value: UsageWords.value(hours.values[picked], board.kind))
      } else {
        UsageMeta(text: Text(verbatim: rangeText))
      }
    } content: {
      Canvas { context, size in draw(context, size) }
        .frame(height: 118)
        .onGeometryChange(for: CGFloat.self) {
          $0.size.width
        } action: {
          width = $0
        }
        .usageScrub { point, tapped in
          guard width > 0 else { return }
          let hour = min(23, max(0, Int(point.x / width * 24)))
          picked = tapped && picked == hour ? nil : hour
        }
        .padding(.top, 12)
        .accessibilityElement()
        .accessibilityLabel(Text("Time of day"))
        .accessibilityValue(
          Text(
            verbatim: picked.map { "\(span($0, 1)), \(UsageWords.value(hours.values[$0], board.kind))" }
              ?? String(localized: "Busiest \(UsageFormat.axisHour(hours.peak))"))
        )
        .accessibilityAdjustableAction { direction in
          switch direction {
          case .increment: picked = min(23, (picked ?? hours.peak - 1) + 1)
          case .decrement: picked = max(0, (picked ?? hours.peak + 1) - 1)
          @unknown default: break
          }
        }
      HStack(spacing: 0) {
        ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
          if hour > 0 { Spacer(minLength: 0) }
          Text(verbatim: hour == 24 ? Self.endOfDay : UsageFormat.axisHour(hour))
        }
      }
      .font(Typography.scaled(11, relativeTo: .caption2)).foregroundStyle(Palette.ink3).monospacedDigit()
      .lineLimit(1).minimumScaleFactor(0.6)
      .padding(.top, 5)
      .accessibilityHidden(true)
      UsageFoot {
        Text("Busiest \(Text.figure(UsageFormat.axisHour(hours.peak)))")
        if let busiest = hours.busiest {
          Text("\(Text.figure(span(busiest.from, 9))) holds \(UsageFormat.share(busiest.share))")
        }
        Text("Quietest \(Text.figure(UsageFormat.axisHour(hours.quietest)))")
      }
    }
    .sensoryFeedback(.selection, trigger: picked)
    .onChange(of: hours.values) { picked = nil }
  }

  /// Midnight at the end of the day: 24:00 where the clock counts to 24.
  private static var endOfDay: String {
    UsageFormat.halfDays ? UsageFormat.axisHour(0) : "24:00"
  }

  private func span(_ hour: Int, _ length: Int) -> String {
    "\(UsageFormat.axisHour(hour)) – \(UsageFormat.axisHour(hour + length))"
  }

  private func draw(_ context: GraphicsContext, _ size: CGSize) {
    let most = max(hours.values.max() ?? 0, .leastNonzeroMagnitude)
    let step = size.width / 24
    if let busiest = hours.busiest {
      for band in UsageChartSafety.hourBands(from: busiest.from) {
        let rect = CGRect(
          x: CGFloat(band.from) * step, y: 0, width: CGFloat(band.to - band.from) * step, height: size.height)
        context.fill(
          Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: 6, topTrailing: 6)),
          with: .color(Palette.attDot.opacity(0.08)))
      }
    }
    for (hour, value) in hours.values.enumerated() where value > 0 {
      let height = size.height * max(0.03, value / most)
      let rect = CGRect(
        x: CGFloat(hour) * step + 1.5, y: size.height - height, width: max(1, step - 3), height: height)
      let strong = picked.map { $0 == hour } ?? (hour == hours.peak)
      var its = context
      if picked != nil, !strong { its.opacity = 0.5 }
      its.fill(
        Path(
          roundedRect: rect,
          cornerRadii: RectangleCornerRadii(topLeading: 2.5, bottomLeading: 1, bottomTrailing: 1, topTrailing: 2.5)),
        with: .color(strong ? Palette.attDot : Palette.usageHeat(2, inside: true)))
    }
  }
}
