import KettuKit
import SwiftUI

/// How routines, their schedules and their runs read.
enum RoutineFormat {
  static func date(_ at: Double) -> Date { Date(timeIntervalSince1970: at / 1000) }

  static func clock(_ at: Double) -> String { date(at).formatted(.dateTime.hour().minute()) }

  /// Local days from today to `at`'s: 0 today, 1 tomorrow, -1 yesterday.
  static func dayDelta(_ at: Double, now: Date = .now) -> Int {
    let calendar = Calendar.current
    return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date(at)))
      .day ?? 0
  }

  /// "Today 8:30", "Yesterday 2:00", "Mon, Nov 2, 10:00"; `midSentence` lowercases the day
  /// where the language does.
  static func when(_ at: Double, now: Date = .now, midSentence: Bool = false) -> String {
    let time = clock(at)
    switch (dayDelta(at, now: now), midSentence) {
    case (0, false): return String(localized: "Today \(time)")
    case (1, false): return String(localized: "Tomorrow \(time)")
    case (-1, false): return String(localized: "Yesterday \(time)")
    case (0, true): return String(localized: "today \(time)")
    case (1, true): return String(localized: "tomorrow \(time)")
    case (-1, true): return String(localized: "yesterday \(time)")
    default: return "\(day(at)) \(time)"
    }
  }

  /// "Mon, Nov 2", with the year when it is not this one.
  static func day(_ at: Double) -> String {
    let date = date(at)
    return Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
      ? date.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated))
      : date.formatted(.dateTime.year().month(.abbreviated).day().weekday(.abbreviated))
  }

  /// When a pause ends: the time today, else the weekday and time within a week, else the date.
  static func resume(_ at: Double, now: Date = .now) -> String {
    let days = dayDelta(at, now: now)
    if days == 0 { return clock(at) }
    if days > 0 && days <= 6 { return date(at).formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
    return date(at).formatted(.dateTime.month(.abbreviated).day().hour().minute())
  }

  /// What a one-time routine waits for, in the desktop's words.
  static func waitingTitle(_ wait: Routine.Wait) -> String {
    switch wait {
    case .planLimit: String(localized: "Waiting for limit")
    case .overlap: String(localized: "Waiting for last run")
    case .botSlots, .botDaily: String(localized: "Waiting for its Bot")
    case .other: ""
    }
  }

  /// When it then runs once, and for plan limits the window that holds it.
  @MainActor static func waitingNotice(
    _ wait: Routine.Wait, pause: Routine.Pause?, on host: HostModel, now: Date = .now
  ) -> String {
    switch wait {
    case .overlap: return String(localized: "Runs once when the run before it ends.")
    case .botSlots: return String(localized: "Runs once when its Bot has a free slot.")
    case .botDaily: return String(localized: "Runs once when its Bot's daily limit starts over.")
    case .other: return ""
    case .planLimit: break
    }
    let room = String(localized: "Runs once when the plan has room again.")
    guard let pause else { return room }
    let window: String =
      switch pause.window {
      case "five_hour": String(localized: "5-hour")
      case "seven_day", "weekly": String(localized: "weekly")
      case "monthly": String(localized: "monthly")
      default:
        host.agents.first { $0.id == pause.agentId }?.limits.first { $0.window == pause.window }?.label
          ?? pause.window
      }
    let use =
      if let used = pause.usedPercent {
        String(localized: "The \(window) limit is \(Int(used.rounded()))% used.")
      } else {
        String(localized: "The \(window) limit is reached.")
      }
    let then = pause.resetsAt.map { String(localized: "Runs once after \(resume($0, now: now)).") } ?? room
    // Chinese sentences join without a space.
    return then.hasSuffix("。") ? then + use : "\(then) \(use)"
  }

  /// A run's time as a row's right edge says it: the time today, the weekday and time within a
  /// week, else the date.
  static func short(_ at: Double, now: Date = .now) -> String {
    let days = dayDelta(at, now: now)
    if days == 0 { return clock(at) }
    if abs(days) <= 6 { return date(at).formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
    return date(at).formatted(.dateTime.month(.abbreviated).day())
  }

  /// How long a run has waited: "3 min", "2 h".
  static func waited(_ since: Double, now: Date = .now) -> String {
    let minutes = max(1, Int((now.timeIntervalSince1970 * 1000 - since) / 60_000))
    return minutes < 60 ? String(localized: "\(minutes) min") : String(localized: "\(minutes / 60) h")
  }

  /// A run's working time in words: "2 min", "1 h 5 min", "40 s".
  static func spent(_ ms: Double) -> String {
    let seconds = max(0, ms / 1000)
    if seconds < 60 { return String(localized: "\(Int(seconds)) s") }
    return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
  }

  // MARK: Schedules

  /// A schedule in words. `short` leaves out what a row has no room for: when an Every
  /// schedule is counted from, and a Once schedule's date.
  static func words(_ schedule: Schedule, short: Bool = false) -> String {
    switch schedule {
    case .once(let at):
      guard !short, at.count == 16, let instant = schedule.nextRuns(after: 0).first?.at else {
        return String(localized: "Once")
      }
      return String(localized: "\(day(instant)) at \(clock(instant)), once")
    case .every(let minutes, let from):
      let every =
        minutes % 60 == 0
        ? String(localized: "Every \(minutes / 60) hours") : String(localized: "Every \(minutes) minutes")
      return short ? every : String(localized: "\(every), counted from \(clock(from))")
    case .weekly(let days, let time):
      let clock = clockText(time)
      let sorted = days.sorted()
      if sorted.count == 7 { return String(localized: "Every day at \(clock)") }
      if sorted == [1, 2, 3, 4, 5] { return String(localized: "Weekdays at \(clock)") }
      if sorted.count == 1, let day = sorted.first { return weekly(day, clock) }
      let names = sorted.map { Calendar.current.shortStandaloneWeekdaySymbols[$0] }
      return String(localized: "\(names.formatted(.list(type: .and, width: .short))) at \(clock)")
    case .cron(let expression):
      return String(localized: "Cron \(expression.trimmingCharacters(in: .whitespaces))")
    case .unknown:
      return String(localized: "A schedule this app does not know")
    }
  }

  /// A schedule on one weekday, 0 being Sunday.
  private static func weekly(_ day: Int, _ clock: String) -> String {
    switch day {
    case 0: String(localized: "Sundays at \(clock)")
    case 1: String(localized: "Mondays at \(clock)")
    case 2: String(localized: "Tuesdays at \(clock)")
    case 3: String(localized: "Wednesdays at \(clock)")
    case 4: String(localized: "Thursdays at \(clock)")
    case 5: String(localized: "Fridays at \(clock)")
    default: String(localized: "Saturdays at \(clock)")
    }
  }

  /// "08:30" as the locale writes a time.
  static func clockText(_ time: String) -> String {
    let parts = time.split(separator: ":").compactMap { Int($0) }
    guard parts.count == 2,
      let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now)
    else { return time }
    return date.formatted(.dateTime.hour().minute())
  }

  static func problem(_ problem: ScheduleProblem) -> String {
    let field = fieldName(problem.field)
    switch problem.reason {
    case .format(let detail): return String(localized: "\(field): \(detail)")
    case .range(let detail, let min, let max):
      return String(localized: "\(field): \(detail) is outside \(min) to \(max).")
    case .past: return String(localized: "\(field): choose a time in the future.")
    case .never: return String(localized: "\(field): nothing matches in the next five years.")
    case .frequent: return String(localized: "\(field): runs must be at least 5 minutes apart.")
    case .empty: return String(localized: "\(field): choose at least one day.")
    }
  }

  private static func fieldName(_ field: ScheduleField) -> String {
    switch field {
    case .date: String(localized: "Date")
    case .time: String(localized: "Time")
    case .every: String(localized: "Every")
    case .days: String(localized: "Days")
    case .expression: String(localized: "Cron expression")
    case .minute: String(localized: "Minute")
    case .hour: String(localized: "Hour")
    case .dayOfMonth: String(localized: "Day of month")
    case .month: String(localized: "Month")
    case .dayOfWeek: String(localized: "Day of week")
    }
  }

  // MARK: Scope and limits

  static func levelName(_ level: PermissionScope.Level) -> String {
    switch level {
    case .read: String(localized: "Read only")
    case .edit: String(localized: "Edit the project")
    case .commands: String(localized: "Edit and run commands")
    }
  }

  static func levelDetail(_ level: PermissionScope.Level) -> String {
    switch level {
    case .read: String(localized: "Read and search the project.")
    case .edit: String(localized: "Also create, change, move and delete files inside the project folder.")
    case .commands: String(localized: "Also run commands, which can do anything you can.")
    }
  }

  static func minutes(_ minutes: Int) -> String {
    if minutes == 60 { return String(localized: "1 hour") }
    return minutes % 60 == 0
      ? String(localized: "\(minutes / 60) hours") : String(localized: "\(minutes) minutes")
  }
}

extension RoutineFormat {
  /// A run's day as a row's state says it: the time today, the weekday within a week, else the date.
  static func weekday(_ at: Double, now: Date = .now) -> String {
    let days = dayDelta(at, now: now)
    if days == 0 { return clock(at) }
    if abs(days) <= 6 { return date(at).formatted(.dateTime.weekday(.abbreviated)) }
    return date(at).formatted(.dateTime.month(.abbreviated).day())
  }
}

extension RoutineFormat {
  /// A coming run at a row's end: "tomorrow 8:00" for today and tomorrow, else as `short`.
  static func coming(_ at: Double, now: Date = .now) -> String {
    (0...1).contains(dayDelta(at, now: now)) ? when(at, now: now, midSentence: true) : short(at, now: now)
  }
}

extension RoutineFormat {
  /// When a run is or was, as a row says it: "Today, 17:00", "Mon, 08:30" within a week, else
  /// "Nov 30, 08:30".
  static func rowWhen(_ at: Double, now: Date = .now) -> String {
    let time = clock(at)
    switch dayDelta(at, now: now) {
    case 0: return String(localized: "Today, \(time)")
    case 1: return String(localized: "Tomorrow, \(time)")
    case -1: return String(localized: "Yesterday, \(time)")
    case let days where abs(days) <= 6:
      return String(localized: "\(date(at).formatted(.dateTime.weekday(.abbreviated))), \(time)")
    default:
      return String(localized: "\(date(at).formatted(.dateTime.month(.abbreviated).day())), \(time)")
    }
  }

  /// How far off a coming run is: "in 25 min", "in 7 h", "in 3 days".
  static func away(_ at: Double, now: Date = .now) -> String {
    let minutes = max(1, Int(((at - now.timeIntervalSince1970 * 1000) / 60_000).rounded(.up)))
    if minutes < 60 { return String(localized: "in \(minutes) min") }
    if minutes < 24 * 60 { return String(localized: "in \(minutes / 60) h") }
    let days = minutes / (24 * 60)
    return String(localized: "in \(days) days")
  }

  /// When the next run is, inside a sentence: "today at 17:00", "Mon at 08:30", "Nov 30 at 08:30".
  static func at(_ at: Double, now: Date = .now) -> String {
    let time = clock(at)
    switch dayDelta(at, now: now) {
    case 0: return String(localized: "today at \(time)")
    case 1: return String(localized: "tomorrow at \(time)")
    case let days where days > 1 && days <= 6:
      return String(localized: "\(date(at).formatted(.dateTime.weekday(.abbreviated))) at \(time)")
    default:
      return String(localized: "\(date(at).formatted(.dateTime.month(.abbreviated).day())) at \(time)")
    }
  }

  /// A run in the history: "Today, 17:00", "Yesterday, 17:00", else "Thu, Nov 19, 17:12".
  static func runWhen(_ at: Double, now: Date = .now) -> String {
    switch dayDelta(at, now: now) {
    case -1, 0, 1: return rowWhen(at, now: now)
    default: return String(localized: "\(day(at)), \(clock(at))")
    }
  }

  /// One of the next runs: "Today · 17:00", else "Sun, Nov 22 · 17:00".
  static func preview(_ at: Double, now: Date = .now) -> String {
    dayDelta(at, now: now) == 0
      ? String(localized: "Today · \(clock(at))") : String(localized: "\(day(at)) · \(clock(at))")
  }
}
