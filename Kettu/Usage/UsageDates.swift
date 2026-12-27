import KettuKit
import SwiftUI

/// The statistics' own dates: a period by name, or a first and a last day from the calendar.
struct UsageDatesDrawer: View {
  let calendar: UsageCalendar
  let today: Double
  /// The first day with usage; the days before it cannot be picked.
  let first: Double?
  let apply: (DayRange) -> Void
  @Environment(\.putAway) private var putAway
  @State private var from: Double?
  @State private var to: Double?
  /// The month shown, by its first day.
  @State private var month: Double

  init(calendar: UsageCalendar, today: Double, first: Double?, range: DayRange?, apply: @escaping (DayRange) -> Void) {
    self.calendar = calendar
    self.today = today
    self.first = first.map { calendar.day(of: $0) }
    self.apply = apply
    let start = range.map { calendar.day(of: $0.from) }
    let end = range.map { min(today, calendar.day(of: $0.to - 1)) }
    _from = State(initialValue: start)
    _to = State(initialValue: end)
    _month = State(initialValue: calendar.monthStart(of: end ?? today))
  }

  var body: some View {
    VStack(spacing: 0) {
      UsageDrawerHead(title: Text("Dates")) {
        Button("Apply") {
          guard let from, let to else { return }
          apply(DayRange(from: from, to: to))
          putAway()
        }
        .fontWeight(.semibold)
        .frame(minHeight: 44).contentShape(Rectangle())
        .disabled(to == nil)
        .opacity(to == nil ? 0.35 : 1)
      }
      VStack(spacing: 0) {
        presets
        monthBar.padding(.top, 14)
        weekdays
        days
        Text(verbatim: summary).font(Typography.scaled(14, relativeTo: .subheadline)).monospacedDigit()
          .foregroundStyle(Palette.ink3)
          .padding(.top, 12).padding(.bottom, 16)
      }
      .padding(.horizontal, 16)
    }
    .drawerHeight(.fit)
    .sensoryFeedback(.selection, trigger: from)
    .sensoryFeedback(.selection, trigger: to)
  }

  // MARK: Periods

  private var presets: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
      ForEach(calendar.presets(today: today), id: \.self) { preset in
        let on = from == preset.from && to == preset.to
        Button {
          from = preset.from
          to = preset.to
          show(calendar.monthStart(of: preset.to))
        } label: {
          Text(name(preset.period)).font(Typography.scaled(14.5, on ? .medium : .regular, relativeTo: .subheadline))
            .tracking(-0.14).lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(on ? Palette.primaryInk : Palette.ink)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(
              on ? Palette.primaryBg : Palette.hover, in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }

  private func name(_ period: UsagePreset.Period) -> LocalizedStringKey {
    switch period {
    case .yesterday: "Yesterday"
    case .thisWeek: "This week"
    case .lastWeek: "Last week"
    case .thisMonth: "This month"
    case .lastMonth: "Last month"
    case .thisYear: "This year"
    }
  }

  // MARK: The month

  private var monthBar: some View {
    let next = move(1)
    let before = move(-1)
    return HStack(spacing: 0) {
      Text(verbatim: UsageFormat.date(month).formatted(.dateTime.month(.abbreviated).year()))
        .font(Typography.scaled(17, .semibold, relativeTo: .headline)).tracking(-0.34).foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
      arrow(.chevronLeft, "Previous month", on: first.map { before >= calendar.monthStart(of: $0) } ?? true) {
        show(before)
      }
      arrow(.chevronRight, "Next month", on: next <= today) { show(next) }
    }
    .frame(minHeight: 44)
    .padding(.leading, 4)
  }

  private func arrow(_ icon: ImageResource, _ label: LocalizedStringKey, on: Bool, _ action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.primaryInk)
        .frame(width: 44, height: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!on)
    .opacity(on ? 1 : 0.35)
    .accessibilityLabel(Text(label))
  }

  private func move(_ months: Int) -> Double {
    let date = calendar.calendar.date(byAdding: .month, value: months, to: UsageFormat.date(month))
    return date.map { $0.timeIntervalSince1970 * 1000 } ?? month
  }

  private func show(_ next: Double) {
    withAnimation(.snappy(duration: 0.2)) { month = next }
  }

  private var weekdays: some View {
    let symbols = calendar.calendar.shortStandaloneWeekdaySymbols
    return HStack(spacing: 0) {
      ForEach(0..<7, id: \.self) { index in
        Text(verbatim: symbols[(calendar.firstWeekday + index) % 7]).frame(maxWidth: .infinity, minHeight: 24)
      }
    }
    .font(Typography.scaled(12.5, relativeTo: .caption)).foregroundStyle(Palette.ink3)
    .lineLimit(1).minimumScaleFactor(0.6)
    .accessibilityHidden(true)
  }

  private var days: some View {
    let next = move(1)
    let list = calendar.dayStarts(DayRange(from: month, to: next)).dropLast()
    let lead = calendar.days(from: calendar.weekStart(of: month), to: month)
    return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
      ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 44) }
      ForEach(Array(list.enumerated()), id: \.element) { index, day in
        cell(day, number: index + 1, column: (lead + index) % 7, last: index == list.count - 1)
      }
    }
    .animation(nil, value: month)
  }

  private func cell(_ day: Double, number: Int, column: Int, last: Bool) -> some View {
    let end = to ?? from
    let inside = from.map { day >= $0 && day <= (end ?? $0) } ?? false
    let edge = day == from || day == end
    let off = day > today || first.map { day < $0 } ?? false
    let starts = day == from || column == 0 || number == 1
    let ends = day == end || column == 6 || last
    return Button {
      pick(day)
    } label: {
      Text(verbatim: "\(number)")
        .font(Typography.scaled(16.5, edge || day == today ? .semibold : .regular, relativeTo: .body)).monospacedDigit()
        .minimumScaleFactor(0.6).lineLimit(1)
        .foregroundStyle(
          edge ? Color.white : off ? Palette.disabled : day == today ? Palette.primaryInk : Palette.ink
        )
        .frame(width: 38, height: 38)
        .background { if edge { Circle().fill(Palette.control) } }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background {
          if inside {
            UnevenRoundedRectangle(
              topLeadingRadius: starts ? 19 : 0, bottomLeadingRadius: starts ? 19 : 0,
              bottomTrailingRadius: ends ? 19 : 0, topTrailingRadius: ends ? 19 : 0
            )
            .fill(Palette.primaryBg)
            .padding(.vertical, 3)
            .padding(.leading, starts ? 6 : 0)
            .padding(.trailing, ends ? 6 : 0)
          }
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(off)
    .accessibilityLabel(Text(UsageFormat.date(day), format: .dateTime.weekday(.wide).month(.wide).day()))
    .accessibilityAddTraits(inside ? .isSelected : [])
  }

  private func pick(_ day: Double) {
    if let start = from, to == nil {
      from = min(start, day)
      to = max(start, day)
    } else {
      from = day
      to = nil
    }
  }

  private var summary: String {
    guard let from else { return String(localized: "Pick a start") }
    guard let to else { return String(localized: "\(UsageFormat.day(from)) – pick an end") }
    let count = calendar.days(from: from, to: to) + 1
    return "\(UsageFormat.day(from)) – \(UsageFormat.day(to)) · \(String(localized: "\(count) days"))"
  }
}
