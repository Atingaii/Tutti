import KettuKit
import SwiftUI

/// The ranges the segmented control has no room for, each shown at once, then a start and an end
/// picked in a month, from the first month with usage up to today.
struct UsageRangeSheet: View {
  let model: UsagePageModel
  @Environment(\.dismiss) private var dismiss
  @State private var start: Double?
  @State private var end: Double?
  /// Which end the next day tapped sets.
  @State private var setting = End.start
  @State private var month = 0.0

  enum End { case start, end }

  private let calendar = UsageCalendar()

  private var today: Double { calendar.day(of: Date.now.timeIntervalSince1970 * 1000) }
  /// The first month the chevrons go back to: the one with the first usage.
  private var firstMonth: Double {
    calendar.monthStart(of: model.page?.summary.first.map(calendar.day(of:)) ?? today)
  }
  /// The days with usage the page has read, which carry a dot.
  private var used: Set<Double> {
    Set(model.page?.days(agent: nil).filter { $0.total > 0 }.map(\.day) ?? [])
  }

  var body: some View {
    VStack(spacing: 0) {
      SheetHeader(title: Text("Time range"))
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          presets
          HStack {
            Text("Custom")
            Spacer()
            if let bounds {
              Text("\(calendar.days(from: bounds.from, to: bounds.to) + 1) days").fontWeight(.regular)
            }
          }
          .font(Typography.scaled(13, .medium, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 6)
          .padding(.top, 18)
          .padding(.bottom, 6)
          HStack(spacing: 8) {
            field("Start", start, end: .start)
            field("End", end ?? start, end: .end)
          }
          MonthCalendar(
            month: $month, first: firstMonth, today: today, used: used, start: start, end: end, calendar: calendar,
            pick: pick
          )
          .padding(.top, 12)
          Text("Days with a dot have usage. The first tap picks the start, the second the end.")
            .font(Typography.scaled(12.5, relativeTo: .footnote))
            .foregroundStyle(Palette.ink3)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
      }
      SheetFooter {
        Button(action: apply) {
          if let bounds {
            Text(
              "Show \(UsageFormat.range(DayRange(from: bounds.from, to: calendar.add(days: 1, to: bounds.to)), calendar: calendar))"
            )
          } else {
            Text("Pick a start")
          }
        }
        .buttonStyle(.primary(.large, fill: true))
        .disabled(start == nil)
      }
    }
    .presentationDetents([.large])
    .kettuSheet()
    .onAppear {
      if case .custom(let from, let to) = model.range {
        start = from
        end = to == from ? nil : to
      } else if let range = model.page?.range {
        start = max(range.from, firstMonth)
        let last = calendar.add(days: -1, to: range.to)
        end = last == start ? nil : last
      }
      setting = .start
      month = calendar.monthStart(of: end ?? start ?? today)
    }
    #if DEBUG
      .task {
        // The gallery's frame: a start and an end picked.
        guard UsageGallery.isOn, UsageGallery.stage == "range" else { return }
        pick(calendar.add(days: -18, to: today))
        pick(calendar.add(days: -9, to: today))
      }
    #endif
  }

  /// The other ranges as chips, each shown as soon as it is tapped.
  private var presets: some View {
    let found = calendar.presets(today: today)
    func period(_ period: UsagePreset.Period) -> UsageRange {
      let item = found.first { $0.period == period }
      return .custom(from: item?.from ?? today, to: item?.to ?? today)
    }
    let items: [(LocalizedStringKey, UsageRange)] = [
      ("Yesterday", period(.yesterday)),
      ("This week", period(.thisWeek)), ("Last week", period(.lastWeek)), ("This month", period(.thisMonth)),
      ("Last month", period(.lastMonth)), ("This year", period(.thisYear)),
    ]
    return UsageFlow(spacing: 8, lineSpacing: 8) {
      ForEach(Array(items.enumerated()), id: \.offset) { _, item in
        FilterChip(title: Text(item.0), on: item.1 == model.range, large: true) {
          model.range = item.1
          dismiss()
        }
      }
    }
    .padding(.top, 2)
  }

  private func field(_ title: LocalizedStringKey, _ day: Double?, end which: End) -> some View {
    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    let on = setting == which
    return Button {
      setting = which
      if let day { month = calendar.monthStart(of: day) }
    } label: {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(Typography.scaled(11.5, relativeTo: .caption2)).foregroundStyle(Palette.ink3)
        Text(day.map { UsageFormat.date($0).formatted(.dateTime.month(.abbreviated).day().year()) } ?? "—")
          .font(Typography.scaled(16, .medium, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .monospacedDigit()
          .lineLimit(1)
      }
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
      .raised(.card, in: shape)
      .overlay { if on { shape.strokeBorder(Palette.control, lineWidth: 1.5) } }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private var bounds: (from: Double, to: Double)? {
    start.map { s in (min(s, end ?? s), max(s, end ?? s)) }
  }

  private func apply() {
    if let bounds { model.range = .custom(from: bounds.from, to: bounds.to) }
    dismiss()
  }

  /// The first tap picks the start and the second the end, in either order; a third starts over.
  /// A field tapped first says which end the next day sets.
  private func pick(_ day: Double) {
    if setting == .end, let current = start {
      start = min(current, day)
      end = max(current, day) == start ? nil : max(current, day)
    } else {
      start = day
      end = nil
      setting = .end
    }
  }
}

/// A month of days to pick a range in: days with usage carry a dot, days after today and before
/// the first usage can't be picked, and the range shows as a band between its ends.
private struct MonthCalendar: View {
  @Binding var month: Double
  let first: Double
  let today: Double
  let used: Set<Double>
  let start: Double?
  let end: Double?
  let calendar: UsageCalendar
  let pick: (Double) -> Void

  var body: some View {
    let date = UsageFormat.date(month)
    let next = calendar.monthStart(of: calendar.add(days: 32, to: month))
    let previous = calendar.monthStart(of: calendar.add(days: -1, to: month))
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Text(date.formatted(.dateTime.month(.wide).year()))
          .font(Typography.scaled(16, .semibold, relativeTo: .callout))
          .foregroundStyle(Palette.ink)
          .padding(.leading, 8)
        Spacer()
        chevron(.chevronLeft, to: previous, enabled: previous >= first).accessibilityLabel("Previous month")
        chevron(.chevronRight, to: next, enabled: next <= today).accessibilityLabel("Next month")
      }
      .frame(height: 44)
      .padding(.trailing, 2)
      HStack(spacing: 0) {
        ForEach(0..<7, id: \.self) { column in
          Text(calendar.calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday + column) % 7])
            .font(Typography.scaled(11.5, .medium, relativeTo: .caption2))
            .foregroundStyle(Palette.ink3)
            .frame(maxWidth: .infinity, minHeight: 20)
        }
      }
      .accessibilityHidden(true)
      let lead = max(0, calendar.days(from: calendar.weekStart(of: month), to: month))
      let count = max(0, calendar.days(from: month, to: next))
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
        ForEach(0..<(lead + count), id: \.self) { index in
          if index < lead {
            Color.clear.frame(height: 44)
          } else {
            dayCell(calendar.add(days: index - lead, to: month))
          }
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.top, 6)
    .padding(.bottom, 10)
    .raised(.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }

  private func chevron(_ icon: ImageResource, to target: Double, enabled: Bool) -> some View {
    Button {
      month = target
    } label: {
      Image(icon: icon).font(Typography.icon(18))
        .foregroundStyle(enabled ? Palette.primaryInk : Palette.disabled)
        .frame(width: 40, height: 40)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
  }

  private func dayCell(_ day: Double) -> some View {
    let from = start.map { s in min(s, end ?? s) }
    let to = start.map { s in max(s, end ?? s) }
    let isEnd = day == from || day == to
    let inside = from.map { day > $0 } == true && to.map { day < $0 } == true
    let open = day <= today && day >= first
    let hasUsage = used.contains(day)
    let band = Palette.primaryBg
    return Button {
      pick(day)
    } label: {
      ZStack {
        if let from, let to, from != to, isEnd || inside {
          HStack(spacing: 0) {
            Rectangle().fill(day == from ? .clear : band)
            Rectangle().fill(day == to ? .clear : band)
          }
        }
        if isEnd {
          Circle().fill(Palette.control).frame(width: 38, height: 38)
        }
        Text(UsageFormat.date(day).formatted(.dateTime.day()))
          .font(
            Typography.scaled(16, isEnd || day == today ? .semibold : .regular, relativeTo: .callout).monospacedDigit()
          )
          .foregroundStyle(isEnd ? .white : !open ? Palette.disabled : day == today ? Palette.control : Palette.ink)
        if hasUsage {
          Circle()
            .fill(isEnd ? Color.white.opacity(0.7) : inside ? Palette.primaryInk : Palette.faint)
            .frame(width: 4, height: 4)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 5)
        }
      }
      .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!open)
    .accessibilityLabel(Text(UsageFormat.weekdayDay(day)))
    .accessibilityAddTraits(isEnd ? .isSelected : [])
  }
}
