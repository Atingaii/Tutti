import KettuKit
import SwiftUI

/// Every day of the last 53 weeks in four steps, by quartile among the days with usage, today
/// ringed, the range outlined in ink and the trend's picked day marked; then the streaks, the
/// range's active days and the busiest weekday. It opens on the latest months and scrolls back.
struct HeatmapCard: View {
  @Bindable var model: UsagePageModel
  let page: UsagePage
  let days: [DayTotal]

  private let cell: CGFloat = 11
  private let gap: CGFloat = 2
  private var step: CGFloat { cell + gap }

  var body: some View {
    let calendar = page.calendar
    let heat = calendar.heatmapRange(today: page.today)
    let heatDays = days.filter { $0.day >= heat.from && $0.day < heat.to }
    let levels = UsageCalendar.heatLevels(heatDays.map { model.metric.value($0.parts, model.scope) ?? 0 })
    let level = Dictionary(zip(heatDays.map(\.day), levels), uniquingKeysWith: { _, latest in latest })
    let weeks = (0..<UsageCalendar.heatmapWeeks).map { calendar.add(days: $0 * 7, to: heat.from) }
    let canPickDay =
      page.hours == nil && calendar.days(from: page.range.from, to: page.range.to) <= UsageCalendar.dailyBars
    let gridWidth = max(0, CGFloat(weeks.count) * step - gap)
    let gridHeight = max(0, 7 * step - gap)
    // 四周预留 4pt 绘图内边距，保证最右侧今日外环（外扩 3pt + 描边）与范围框完整闭合不被裁切。
    let pad: CGFloat = 4
    VStack(alignment: .leading, spacing: 0) {
      // 头部标题独立读取 model.selected，避免拖动趋势柱时触发下方 371 格热力图与统计区整卡重绘。
      HeatmapHeader(model: model, page: page, heat: heat)
      HStack(alignment: .top, spacing: 4) {
        weekdayLabels
        ScrollView(.horizontal, showsIndicators: false) {
          VStack(alignment: .leading, spacing: 4) {
            monthLabels(weeks).padding(.horizontal, pad)
            ZStack(alignment: .topLeading) {
              // 使用单个 Canvas 一次绘制 53×7 日格、今日外环与范围框，消除 371 个独立视图与 AX 树超时崩溃。
              Canvas { context, _ in
                context.translateBy(x: pad, y: pad)
                let radius: CGFloat = 3
                for (col, week) in weeks.enumerated() {
                  let x = CGFloat(col) * step
                  for row in 0..<7 {
                    let day = calendar.add(days: row, to: week)
                    guard day < heat.to else { continue }
                    let y = CGFloat(row) * step
                    let rect = CGRect(x: x, y: y, width: cell, height: cell)
                    let cellLevel = min(max(level[day] ?? 0, 0), max(0, Palette.activity.count - 1))
                    context.fill(
                      Path(roundedRect: rect, cornerRadius: radius, style: .continuous),
                      with: .color(Palette.activity[cellLevel])
                    )
                    if day == page.today {
                      let inner = rect.insetBy(dx: -1.5, dy: -1.5)
                      let outer = rect.insetBy(dx: -3, dy: -3)
                      context.stroke(
                        Path(roundedRect: inner, cornerRadius: 4, style: .continuous),
                        with: .color(Palette.card), lineWidth: 1.5
                      )
                      context.stroke(
                        Path(roundedRect: outer, cornerRadius: 4.5, style: .continuous),
                        with: .color(Palette.ink), lineWidth: 1.5
                      )
                    }
                  }
                }
                if !calendar.isOneDay(page.range), let path = outline(heat: heat, weeks: weeks) {
                  context.stroke(path, with: .color(Palette.ink), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
              }
              .frame(width: gridWidth + pad * 2, height: gridHeight + pad * 2)
              .contentShape(Rectangle())
              .onTapGesture { location in
                guard canPickDay, location.x.isFinite, location.y.isFinite, step > 0, !weeks.isEmpty else { return }
                let x = location.x - pad
                let y = location.y - pad
                guard x >= 0, y >= 0 else { return }
                let col = GeometrySafety.safeInt(x / step, rounding: .down, in: 0...weeks.count)
                let row = GeometrySafety.safeInt(y / step, rounding: .down, in: 0...7)
                guard weeks.indices.contains(col), (0..<7).contains(row) else { return }
                let day = calendar.add(days: row, to: weeks[col])
                guard day < heat.to, day >= page.range.from, day < page.range.to else { return }
                model.selected = model.selected == day ? nil : day
                HeatmapHaptics.selection.selectionChanged()
              }
              HeatmapPickedOverlay(model: model, page: page, heat: heat, weeks: weeks, cell: cell, step: step)
                .offset(x: pad, y: pad)
            }
          }
          .padding(.trailing, 4)
          .padding(.vertical, 1)
        }
        .defaultScrollAnchor(.trailing)
        // 用纯色渐变叠加替代离屏 .mask，视觉一致且消除滚动时 GPU 离屏遮罩合成。
        .overlay(alignment: .leading) {
          LinearGradient(colors: [Palette.card, Palette.card.opacity(0)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 26)
            .allowsHitTesting(false)
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Activity heatmap, past year"))
      }
      .padding(.top, 10)
      key.padding(.top, 10)
      stats(heat: heat).padding(.top, 12)
    }
    .kitCard()
  }

  /// The ink line around the range's days, as the drafts draw it: one box within a week, else
  /// the stepped shape from its first day to its last.
  private func outline(heat: DayRange, weeks: [Double]) -> Path? {
    let calendar = page.calendar
    let first = max(page.range.from, heat.from)
    let last = min(calendar.add(days: -1, to: page.range.to), calendar.add(days: -1, to: heat.to))
    guard first <= last else { return nil }
    func place(_ day: Double) -> (column: Int, row: Int) {
      let week = calendar.weekStart(of: day)
      let column = weeks.firstIndex(of: week) ?? max(0, calendar.days(from: heat.from, to: week) / 7)
      return (column, calendar.days(from: week, to: day))
    }
    let (c0, r0) = place(first)
    let (c1, r1) = place(last)
    let pad: CGFloat = 1.5
    func left(_ c: Int) -> CGFloat { CGFloat(c) * step - pad }
    func right(_ c: Int) -> CGFloat { CGFloat(c) * step + cell + pad }
    func upper(_ r: Int) -> CGFloat { CGFloat(r) * step - pad }
    func lower(_ r: Int) -> CGFloat { CGFloat(r) * step + cell + pad }
    let points: [CGPoint] =
      c0 == c1
      ? [
        CGPoint(x: left(c0), y: upper(r0)), CGPoint(x: right(c0), y: upper(r0)), CGPoint(x: right(c0), y: lower(r1)),
        CGPoint(x: left(c0), y: lower(r1)),
      ]
      : [
        CGPoint(x: left(c0), y: upper(r0)), CGPoint(x: left(c0 + 1), y: upper(r0)),
        CGPoint(x: left(c0 + 1), y: upper(0)),
        CGPoint(x: right(c1), y: upper(0)), CGPoint(x: right(c1), y: lower(r1)), CGPoint(x: left(c1), y: lower(r1)),
        CGPoint(x: left(c1), y: lower(6)), CGPoint(x: left(c0), y: lower(6)),
      ]
    var path = Path()
    path.addLines(points)
    path.closeSubpath()
    return path
  }

  /// Monday's, Wednesday's and Friday's initials beside their rows, wherever the week starts.
  private var weekdayLabels: some View {
    let calendar = page.calendar
    let symbols = calendar.calendar.veryShortStandaloneWeekdaySymbols
    return VStack(alignment: .leading, spacing: gap) {
      ForEach(0..<7, id: \.self) { row in
        let weekday = ((calendar.firstWeekday + row) % 7 + 7) % 7
        let label = [1, 3, 5].contains(weekday) && symbols.indices.contains(weekday) ? symbols[weekday] : ""
        Text(verbatim: label)
          .frame(width: 16, height: cell, alignment: .leading)
      }
    }
    .font(.system(size: 11))
    .foregroundStyle(Palette.ink3)
    .padding(.top, 22)
    .accessibilityHidden(true)
  }

  /// A month's name over the week it starts in.
  private func monthLabels(_ weeks: [Double]) -> some View {
    let calendar = Calendar.current
    return HStack(spacing: gap) {
      ForEach(Array(weeks.enumerated()), id: \.offset) { index, week in
        let date = UsageFormat.date(week)
        let starts =
          index > 0
          && calendar.component(.month, from: date)
            != calendar.component(.month, from: UsageFormat.date(weeks[index - 1]))
        Text(verbatim: starts ? date.formatted(.dateTime.month(.abbreviated)) : "")
          .font(.system(size: 11))
          .foregroundStyle(Palette.ink3)
          .fixedSize()
          .frame(width: cell, height: 14, alignment: .leading)
      }
    }
    .accessibilityHidden(true)
  }

  private var key: some View {
    HStack(spacing: 3) {
      Spacer(minLength: 0)
      Text("Less")
      ForEach(0..<5, id: \.self) {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Palette.activity[$0]).frame(width: 11, height: 11)
      }
      Text("More")
    }
    .font(Typography.scaled(11.5, relativeTo: .caption2))
    .foregroundStyle(Palette.ink3)
    .accessibilityElement(children: .combine)
  }

  /// The year's current run and longest, the range's active days and the year's busiest weekday.
  private func stats(heat: DayRange) -> some View {
    let calendar = page.calendar
    let facts = calendar.figures(days, range: page.range)
    let year = calendar.streaks(days, range: heat, today: page.today)
    let busiest = calendar.busiestWeekday(days, range: heat, metric: model.metric, scope: model.scope)
    return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
      GridRow {
        stat(Text("\(year.current) days"), Text("Current streak"))
        stat(
          year.longest.map { Text("\($0.days) days") } ?? Text(verbatim: "—"),
          year.longest.map {
            Text(
              "Longest, \(UsageFormat.range(DayRange(from: $0.from, to: calendar.add(days: 1, to: $0.to)), calendar: calendar))"
            )
          }
            ?? Text("Longest"))
      }
      GridRow {
        stat(
          Text(LocalizedStringResource("Active days of days", defaultValue: "\(facts.activeDays) of \(facts.days)")),
          Text("Active days in range"))
        stat(
          busiest.flatMap {
            let symbols = calendar.calendar.standaloneWeekdaySymbols
            return symbols.indices.contains($0.weekday) ? Text(verbatim: symbols[$0.weekday]) : nil
          } ?? Text(verbatim: "—"),
          busiest.map { Text("Busiest day, \(UsageFormat.share($0.share))") } ?? Text("Busiest day"))
      }
    }
  }

  private func stat(_ value: Text, _ label: Text) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      value.font(Typography.scaled(15, .semibold, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
      label.font(Typography.scaled(12.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
    }
    .lineLimit(1)
    .monospacedDigit()
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }
}

/// 独立订阅 `model.selected` 的热力图标题，防止选中日变化触发下方整张热力图重建。
private struct HeatmapHeader: View {
  let model: UsagePageModel
  let page: UsagePage
  let heat: DayRange

  var body: some View {
    let picked =
      page.hours == nil ? model.selected.flatMap { day in day >= heat.from && day < heat.to ? day : nil } : nil
    UsageCardHeader(title: Text("Activity")) {
      if let picked {
        HStack(spacing: 6) {
          PickedSwatch(size: 12)
          Text(UsageFormat.weekdayDay(picked))
        }
        .font(Typography.scaled(12.5, .medium, relativeTo: .footnote))
        .foregroundStyle(Palette.ink)
      } else {
        Text("Past year · today outlined")
          .font(Typography.scaled(12.5, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .lineLimit(1)
      }
    }
  }
}

/// 独立订阅 `model.selected` 的选中日高亮环，仅移动单个 11×11 标记而不重绘 371 格底图。
private struct HeatmapPickedOverlay: View {
  let model: UsagePageModel
  let page: UsagePage
  let heat: DayRange
  let weeks: [Double]
  let cell: CGFloat
  let step: CGFloat

  var body: some View {
    if page.hours == nil, let picked = model.selected, picked >= heat.from, picked < heat.to {
      let calendar = page.calendar
      let week = calendar.weekStart(of: picked)
      let col = weeks.firstIndex(of: week) ?? max(0, calendar.days(from: heat.from, to: week) / 7)
      let row = calendar.days(from: week, to: picked)
      if weeks.indices.contains(col), (0..<7).contains(row) {
        PickedSwatch(size: cell, fill: false)
          .frame(width: cell, height: cell)
          .offset(x: CGFloat(col) * step, y: CGFloat(row) * step)
          .allowsHitTesting(false)
      }
    }
  }
}

private enum HeatmapHaptics {
  static let selection = UISelectionFeedbackGenerator()
}

/// The picked day's mark: an ink ring with a thin gap inside it, on the day's own color.
private struct PickedSwatch: View {
  var size: CGFloat
  var fill = true

  var body: some View {
    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
      .fill(fill ? Palette.activity[4] : .clear)
      .overlay {
        RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(Palette.ink, lineWidth: 2)
          .overlay {
            RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(Palette.card, lineWidth: 1.5)
              .padding(2)
          }
      }
      .frame(width: size, height: size)
  }
}
