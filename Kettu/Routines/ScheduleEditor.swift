import KettuKit
import SwiftUI

/// A schedule as one card's content (`.sched`): its kind as a segmented control, the fields that
/// kind needs, and the runs it would make. A change that is not valid is said under the card by
/// `ScheduleNote`, not saved.
struct ScheduleEditor: View {
  enum Kind: CaseIterable, Hashable {
    case once, daily, weekly, every, cron

    var name: LocalizedStringKey {
      switch self {
      case .once: "Once"
      case .daily: "Daily"
      case .weekly: "Weekly"
      case .every: "Every…"
      case .cron: "Cron"
      }
    }
  }

  @Binding var schedule: Schedule
  @State private var cronText = ""
  @FocusState private var cronFocused: Bool

  static let everyChoices = [5, 10, 15, 30, 60, 120, 180, 240, 360, 480, 720]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Segmented(selection: kindBinding, options: Kind.allCases) { Text($0.name) }
        .accessibilityLabel("Kind")
      fields
      TimelineView(.periodic(from: .now, by: 60)) { context in
        let now = context.date.timeIntervalSince1970 * 1000
        let runs = schedule.problem(now: now) == nil ? schedule.nextRuns(after: now, count: 3) : []
        if runs.isEmpty {
          Color.clear.frame(height: 12)
        } else {
          NextRunsRow(
            title: isOnce ? Text("Runs once") : Text("Next three runs"), icon: .calendar,
            runs: runs.map(\.at), now: context.date
          )
          .padding(.horizontal, 2)
          .overlay(alignment: .top) { SchedHairline() }
        }
      }
    }
  }

  private var isOnce: Bool {
    if case .once = schedule { true } else { false }
  }

  @ViewBuilder private var fields: some View {
    switch schedule {
    case .once(let at):
      SchedRow(icon: .calendar, title: Text("Date and time")) {
        DatePicker(
          "Date and time",
          selection: Binding(get: { Self.date(fromOnce: at) }, set: { schedule = .once(at: Self.once($0)) }),
          in: Date.now...
        )
        .labelsHidden()
      }
      .padding(.top, 4)
    case .every(let minutes, let from):
      SchedRow(icon: .repeat, title: Text("Every")) {
        Menu {
          Picker("Every", selection: Binding(get: { minutes }, set: { schedule = .every(minutes: $0, from: from) })) {
            ForEach(Self.choices(minutes), id: \.self) { Text(RoutineFormat.minutes($0)).tag($0) }
          }
          .pickerStyle(.inline)
        } label: {
          MenuValue(text: Text(RoutineFormat.minutes(minutes)))
            .font(Typography.scaled(15, relativeTo: .subheadline))
        }
      }
      .padding(.top, 4)
      SchedRow(icon: .clock, title: Text("Counted from")) {
        DatePicker(
          "Counted from",
          selection: Binding(
            get: { RoutineFormat.date(from) },
            set: { schedule = .every(minutes: minutes, from: ($0.timeIntervalSince1970 * 1000).rounded()) }),
          displayedComponents: .hourAndMinute
        )
        .labelsHidden()
      }
      .overlay(alignment: .top) { SchedHairline() }
    case .weekly(let days, let time):
      if !isDaily {
        weekdays(days, time).padding(.top, 12)
      }
      SchedRow(icon: .clock, title: Text("Time")) {
        DatePicker(
          "Time",
          selection: Binding(
            get: { Self.date(fromClock: time) }, set: { schedule = .weekly(days: days, time: Self.clock($0)) }),
          displayedComponents: .hourAndMinute
        )
        .labelsHidden()
      }
      .padding(.top, 4)
    case .cron:
      VStack(alignment: .leading, spacing: 6) {
        TextField("0 9 * * 1-5", text: $cronText)
          .font(Typography.mono(15, relativeTo: .body))
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .focused($cronFocused)
          .submitLabel(.done)
          .onSubmit { schedule = .cron(expression: cronText) }
          .padding(.horizontal, 11)
          .frame(minHeight: 40)
          .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .accessibilityLabel("Cron expression")
        Text("minute hour day month weekday · * any · a-b range · a,b list · */n every n")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 2)
      }
      .padding(.top, 12)
      .padding(.bottom, 2)
      .onAppear { if case .cron(let expression) = schedule { cronText = expression } }
      .onChange(of: cronText) { _, next in schedule = .cron(expression: next) }
      .onChange(of: cronFocused) { if !cronFocused { schedule = .cron(expression: cronText) } }
    case .unknown:
      Text("This schedule's kind is newer than the app.")
        .font(Typography.scaled(14, relativeTo: .subheadline))
        .foregroundStyle(Palette.ink3)
        .padding(.vertical, 12)
    }
  }

  private var isDaily: Bool {
    if case .weekly(let days, _) = schedule { Set(days).count == 7 } else { false }
  }

  private var kindBinding: Binding<Kind> {
    Binding(
      get: {
        switch schedule {
        case .once: .once
        case .every: .every
        case .weekly: isDaily ? .daily : .weekly
        case .cron, .unknown: .cron
        }
      },
      set: { schedule = Self.convert(schedule, to: $0) })
  }

  /// The schedule as another kind, keeping what carries over: the time, the days.
  static func convert(_ schedule: Schedule, to kind: Kind) -> Schedule {
    var time = "09:00"
    var days = [1, 2, 3, 4, 5]
    if case .weekly(let oldDays, let oldTime) = schedule {
      time = oldTime
      if Set(oldDays).count < 7 { days = oldDays }
    }
    let nextHour =
      Calendar.current.nextDate(
        after: .now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? .now
    switch kind {
    case .once: return .once(at: once(nextHour))
    case .every: return .every(minutes: 60, from: (nextHour.timeIntervalSince1970 * 1000).rounded())
    case .daily: return .weekly(days: Array(0...6), time: time)
    case .weekly: return .weekly(days: days, time: time)
    case .cron:
      let parts = time.split(separator: ":").compactMap { Int($0) }
      let list = days.sorted().map(String.init).joined(separator: ",")
      return .cron(expression: "\(parts.last ?? 0) \(parts.first ?? 9) * * \(list)")
    }
  }

  /// The routine's own length too, when it is not one of the usual ones.
  private static func choices(_ current: Int) -> [Int] {
    everyChoices.contains(current) ? everyChoices : (everyChoices + [current]).sorted()
  }

  /// A key per weekday (`.wday`), in the locale's order: tinted with a blue ring when chosen.
  private func weekdays(_ days: [Int], _ time: String) -> some View {
    let calendar = Calendar.current
    let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 }
    return HStack(spacing: 0) {
      ForEach(Array(order.enumerated()), id: \.element) { index, day in
        if index > 0 { Spacer(minLength: 4) }
        let on = days.contains(day)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button {
          var next = Set(days)
          if on { next.remove(day) } else { next.insert(day) }
          schedule = .weekly(days: next.sorted(), time: time)
          UISelectionFeedbackGenerator().selectionChanged()
        } label: {
          Text(calendar.shortStandaloneWeekdaySymbols[day])
            .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(on ? Palette.primaryInk : Palette.ink3)
            .frame(width: 42, height: 38)
            .background(on ? Palette.controlTint : Palette.subtle, in: shape)
            .overlay { if on { shape.strokeBorder(Palette.control, lineWidth: 1.5) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(calendar.standaloneWeekdaySymbols[day]))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
  }

  // MARK: Local times as the schedule writes them

  static func date(fromClock time: String) -> Date {
    let parts = time.split(separator: ":").compactMap { Int($0) }
    guard parts.count == 2 else { return .now }
    return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now) ?? .now
  }

  static func clock(_ date: Date) -> String {
    let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
    return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
  }

  static func date(fromOnce at: String) -> Date {
    let parts = at.split(whereSeparator: { $0 == "-" || $0 == "T" || $0 == ":" }).compactMap { Int($0) }
    guard parts.count == 5 else { return .now }
    return Calendar.current.date(
      from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4])) ?? .now
  }

  static func once(_ date: Date) -> String {
    let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    return String(
      format: "%04d-%02d-%02dT%02d:%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0,
      parts.minute ?? 0)
  }
}

/// A row inside the schedule's card (`.sched .frow`): an icon, a title and its control at the end.
private struct SchedRow<Control: View>: View {
  let icon: ImageResource
  let title: Text
  @ViewBuilder var control: Control

  var body: some View {
    HStack(spacing: 12) {
      Image(icon: icon)
        .font(Typography.icon(19))
        .foregroundStyle(Palette.iconInk)
        .frame(width: Typography.iconSpace(20), height: Typography.iconSpace(20))
        .padding(.horizontal, 1)
      title.font(Typography.scaled(16, relativeTo: .callout)).foregroundStyle(Palette.ink).lineLimit(1)
      Spacer(minLength: 8)
      control
    }
    .frame(minHeight: 50)
    .padding(.horizontal, 2)
  }
}

/// The hairline between the rows of the schedule's card, across its width.
private struct SchedHairline: View {
  var body: some View {
    Rectangle().fill(Palette.line).frame(height: 0.5).padding(.horizontal, 2)
  }
}

/// The runs a schedule makes next (`.nruns`): its icon and title, and the runs at the right, one
/// a line.
struct NextRunsRow: View {
  let title: Text
  let icon: ImageResource
  let runs: [Double]
  let now: Date

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(icon: icon)
        .font(Typography.icon(19))
        .foregroundStyle(Palette.iconInk)
        .frame(width: Typography.iconSpace(20), height: Typography.iconSpace(20))
        .padding(.horizontal, 1)
        .padding(.top, 1)
      title
        .font(Typography.scaled(16, relativeTo: .callout))
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
      VStack(alignment: .trailing, spacing: 4) {
        ForEach(runs, id: \.self) { at in
          Text(verbatim: RoutineFormat.preview(at, now: now))
        }
      }
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .monospacedDigit()
      .lineLimit(1)
      .fixedSize()
    }
    .padding(.top, 11)
    .padding(.bottom, 12)
    .accessibilityElement(children: .combine)
  }
}

/// Under a schedule's card: whose clock it runs by, or what is wrong with it.
struct ScheduleNote: View {
  let schedule: Schedule
  /// The host the routine runs on, whose time zone the sentence names.
  var hostName: String?
  /// What follows the time zone, such as what happens to a run missed while the computer sleeps.
  var more: String?

  var body: some View {
    TimelineView(.periodic(from: .now, by: 60)) { context in
      if let problem = schedule.problem(now: context.date.timeIntervalSince1970 * 1000) {
        Text(RoutineFormat.problem(problem)).foregroundStyle(Palette.danger)
      } else {
        let zone = hostName.map { String(localized: "In \($0)’s time zone.") } ?? String(localized: "In local time.")
        Text(verbatim: [zone, more].compactMap(\.self).joined(separator: " "))
      }
    }
  }
}
