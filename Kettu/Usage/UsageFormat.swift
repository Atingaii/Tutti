import KettuKit
import SwiftUI

/// How usage numbers and times read, the same across the page and the sheet: compact counts in
/// the locale's own units (万 and 亿 in Chinese), dollars, shares and times.
nonisolated enum UsageFormat {
  /// "980", "48.2K", "1.4M"; "4.8万", "1.4亿" in Chinese.
  static func count(_ value: Double) -> String {
    GeometrySafety.finite(value).formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
  }

  static func count(_ value: Int) -> String { count(Double(value)) }

  /// `count` for tokens: in the unit this device shows them in.
  static func tokens(_ value: Double) -> String {
    TokenUnitStore.shared.unit.text(GeometrySafety.finite(value)) { count($0) }
  }

  static func tokens(_ value: Int) -> String { tokens(Double(value)) }

  /// A count in full with the locale's grouping: "1,284".
  static func whole(_ value: Double) -> String {
    let safe = GeometrySafety.finite(value)
    return safe < 100_000 ? safe.formatted(.number.precision(.fractionLength(0))) : count(safe)
  }

  /// US dollars, with cents under $100.
  static func usd(_ amount: Double) -> String {
    let safe = GeometrySafety.finite(amount)
    return safe.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(safe < 100 ? 2 : 0)))
  }

  /// US dollars where there is little room: "$18.8K" from ten thousand on.
  static func usdShort(_ amount: Double) -> String {
    let safe = GeometrySafety.finite(amount)
    guard abs(safe) >= 10_000 else {
      return safe == safe.rounded() && safe < 100
        ? safe.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(0))) : usd(safe)
    }
    let sign = 0.formatted(.currency(code: "USD").presentation(.narrow).precision(.fractionLength(0))).replacing(
      "0", with: "")
    return sign.trimmingCharacters(in: .whitespaces) + figure(safe)
  }

  /// A balance in its own currency, with cents.
  static func money(_ amount: Double, _ currency: String) -> String {
    GeometrySafety.finite(amount).formatted(
      .currency(code: currency.isEmpty ? "USD" : currency).presentation(.narrow).precision(.fractionLength(2)))
  }

  /// A share with at most one decimal: "84.4%".
  static func percent(_ share: Double) -> String {
    GeometrySafety.finite(share).formatted(.percent.precision(.fractionLength(0...1)))
  }

  /// A share as a whole percentage, or "<1%" for a sliver that would read as none.
  static func share(_ share: Double) -> String {
    let safe = GeometrySafety.nonNegativeFinite(share)
    if safe > 0 && safe < 0.005 { return "<" + 0.01.formatted(.percent.precision(.fractionLength(0))) }
    return safe.formatted(.percent.precision(.fractionLength(0)))
  }

  /// A whole percentage: "72%".
  static func wholePercent(_ percent: Double) -> String {
    (GeometrySafety.finite(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
  }

  /// An amount in the metric: a compact count, or dollars.
  static func value(_ value: Double, _ kind: UsageMetric.Kind) -> String {
    kind == .cost ? usd(value) : count(value)
  }

  static func date(_ at: Double) -> Date { Date(timeIntervalSince1970: GeometrySafety.finite(at) / 1000) }

  /// "just now", then the system's "3 minutes ago".
  static func ago(_ at: Double, now: Date) -> String {
    let date = date(at)
    if now.timeIntervalSince(date) < 60 { return String(localized: "just now") }
    return date.formatted(.relative(presentation: .named, unitsStyle: .wide))
  }

  /// "just now", "3 min ago", "5 h ago", "2 d ago": when something was read, beside other words.
  static func agoShort(_ at: Double, now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(date(at)) / 60)
    if minutes < 1 { return String(localized: "just now") }
    if minutes < 60 { return String(localized: "\(minutes) min ago") }
    if minutes < 1440 { return String(localized: "\(minutes / 60) h ago") }
    return String(localized: "\(minutes / 1440) d ago")
  }

  /// Time left in its two largest units: "42 min", "2 hr, 40 min", "1 day, 5 hr".
  static func timeLeft(_ ms: Double) -> String {
    let seconds = max(60, GeometrySafety.nonNegativeFinite(ms) / 1000)
    return Duration.seconds(seconds).formatted(
      .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
  }

  /// "Oct 21", with the year when it is not this one.
  static func day(_ at: Double) -> String {
    let date = date(at)
    let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
    return thisYear
      ? date.formatted(.dateTime.month(.abbreviated).day())
      : date.formatted(.dateTime.year().month(.abbreviated).day())
  }

  /// The weekday over the day: "Wed", "Oct 21".
  static func dayInTwo(_ at: Double) -> String {
    "\(date(at).formatted(.dateTime.weekday(.abbreviated)))\n\(day(at))"
  }

  /// "Wed, Oct 21", with the year when it is not this one.
  static func weekdayDay(_ at: Double) -> String {
    let date = date(at)
    let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
    return thisYear
      ? date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
      : date.formatted(.dateTime.year().weekday(.abbreviated).month(.abbreviated).day())
  }

  static func clock(_ at: Double) -> String {
    date(at).formatted(.dateTime.hour().minute())
  }

  /// When a window resets: the time today, the weekday and time within the week, else the date.
  static func reset(_ at: Double) -> String {
    let date = date(at)
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return clock(at) }
    let days =
      calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: date)).day ?? 0
    return days >= 0 && days <= 6
      ? date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
      : date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// When a window resets, as short as a card needs: the time today, the weekday within the week,
  /// else the date.
  static func resetShort(_ at: Double) -> String {
    let date = date(at)
    let calendar = Calendar.current
    // The time without AM or PM, which a card has no room for; the account's page says it in full.
    if calendar.isDateInToday(date) { return date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) }
    let days =
      calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: date)).day ?? 0
    return days >= 0 && days <= 6
      ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// An hour as a span, "10–11 AM", in the locale's own form.
  static func hours(_ from: Double, _ to: Double) -> String {
    let safeFrom = GeometrySafety.finite(from)
    let safeTo = GeometrySafety.finite(to, fallback: safeFrom)
    let start = date(min(safeFrom, safeTo))
    let end = date(max(safeFrom, safeTo))
    return (start..<end).formatted(.interval.hour())
  }

  /// "Oct 1 – 30", or one day alone, for [from, to).
  static func range(_ range: DayRange, calendar: UsageCalendar) -> String {
    let safeFrom = GeometrySafety.finite(range.from)
    let safeTo = GeometrySafety.finite(range.to, fallback: safeFrom)
    let last = calendar.add(days: -1, to: safeTo)
    if last <= safeFrom { return day(safeFrom) }
    return (date(safeFrom)..<date(last).addingTimeInterval(1)).formatted(
      .interval.month(.abbreviated).day())
  }

  /// Time left in its two largest units, as short as a card's line: "4d 23h", "2h 14m", "24m".
  static func left(_ ms: Double) -> String {
    Duration.seconds(max(60, GeometrySafety.nonNegativeFinite(ms) / 1000)).formatted(
      .units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
  }

  /// Time until a reset credit runs out: whole days from a day on, "21 days", else `left`.
  static func daysLeft(_ ms: Double) -> String {
    let safe = GeometrySafety.nonNegativeFinite(ms)
    guard safe >= 86_400_000 else { return left(safe) }
    return Duration.seconds(safe / 1000).formatted(.units(allowed: [.days], width: .wide, fractionalPart: .hide))
  }

  /// "Dec 12, 14:05".
  static func monthDayTime(_ at: Double) -> String {
    date(at).formatted(.dateTime.month(.abbreviated).day().hour().minute())
  }

  /// When something was read, in a sentence: the time today, "yesterday 18:20", the weekday and
  /// time within the week, else the date.
  static func readAt(_ at: Double) -> String {
    let date = date(at)
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return clock(at) }
    if calendar.isDateInYesterday(date) { return String(localized: "yesterday \(clock(at))") }
    let days =
      calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day ?? 0
    return days <= 6 ? date.formatted(.dateTime.weekday(.abbreviated).hour().minute()) : day(at)
  }

  /// An hour of the day: "14:00", or "2 PM" where the clock counts to 12.
  static func axisHour(_ hour: Int) -> String {
    let day = Calendar.current.startOfDay(for: .now)
    let normalized = ((hour % 24) + 24) % 24
    let date = Calendar.current.date(bySettingHour: normalized, minute: 0, second: 0, of: day) ?? day
    return halfDays
      ? date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
      : date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits))
  }

  /// Whether the clock counts to 12 twice a day.
  static var halfDays: Bool {
    DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == true
  }

  /// A figure to three digits at most, as the overview's large numbers read: "1.95M", "840K".
  static func figure(_ value: Double) -> String {
    GeometrySafety.finite(value).formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
  }

  /// `figure` for tokens: in the unit this device shows them in.
  static func tokenFigure(_ value: Double) -> String {
    TokenUnitStore.shared.unit.text(GeometrySafety.finite(value)) { figure($0) }
  }
}

// The usage charts' colors, from the desktop's tokens.
extension Palette {
  /// An agent's series color, by its place in the host's agents, so it stays with the agent
  /// whatever a filter leaves; one the host no longer lists takes the place after them.
  static func series(_ agentId: String, order: [String]) -> Color {
    chartSeries[(order.firstIndex(of: agentId) ?? order.count) % chartSeries.count]
  }

  /// A plan window's bar at its level.
  static func limit(_ level: PlanLimit.Level) -> Color {
    switch level {
    case .ok: limitOk
    case .warn: limitWarn
    case .bad: limitBad
    }
  }

  /// A plan window's figure at its level: the bars' colors are too light for text.
  static func limitText(_ level: PlanLimit.Level) -> Color {
    switch level {
    case .ok: ink
    case .warn: planWarnText
    case .bad: planBadText
    }
  }

  /// A token part's color: cache read, cache write, input, output and reasoning.
  static func mix(_ index: Int) -> Color {
    tokenParts[min(index, tokenParts.count - 1)]
  }
}

extension PlanLimit {
  /// Kettu's name for the windows it knows, else the agent's own.
  var windowName: String {
    switch window {
    case "five_hour": String(localized: "5 hours")
    case "seven_day": String(localized: "Weekly")
    case "seven_day_opus": String(localized: "Weekly · Opus")
    case "seven_day_sonnet": String(localized: "Weekly · Sonnet")
    case "monthly": String(localized: "Monthly")
    case "annual": String(localized: "Annual")
    default:
      if let scope, let length {
        length == 5 * 3_600_000 ? String(localized: "5-hour · \(scope)") : String(localized: "Weekly · \(scope)")
      } else {
        label
      }
    }
  }

  /// A window's short name, as durations so cards compare: "5h", "7d", "30d"; a window for one
  /// model or group goes by it and its length, "Fable 7d", and one of unknown length by the last
  /// part of its label, since the account is named beside it.
  var barName: String {
    if let scope { return String(localized: "\(scope) \(lengthName)") }
    switch window {
    case "five_hour", "rolling": return String(localized: "5h")
    case "seven_day", "weekly": return String(localized: "7d")
    case "monthly": return String(localized: "30d")
    case "annual": return String(localized: "1y")
    default:
      guard let length, length >= 60_000 else { return label.components(separatedBy: " · ").last ?? label }
      let minutes = Int(length / 60_000)
      if minutes % 1440 == 0 { return String(localized: "\(minutes / 1440)d") }
      if minutes % 60 == 0 { return String(localized: "\(minutes / 60)h") }
      return String(localized: "\(minutes)m")
    }
  }

  /// A window's title on an account's page, and the model it counts.
  var title: (name: String, model: String?) {
    switch window {
    case "five_hour": (String(localized: "5-hour"), nil)
    case "seven_day": (String(localized: "7-day"), nil)
    case "monthly": (String(localized: "Monthly"), nil)
    case "annual": (String(localized: "Annual"), nil)
    default:
      if let scope {
        if length == 5 * 3_600_000 {
          (String(localized: "5-hour"), scope)
        } else if length == 7 * 86_400_000 {
          (String(localized: "7-day"), scope)
        } else {
          (label.components(separatedBy: " · ").first ?? label, scope)
        }
      } else {
        (label, nil)
      }
    }
  }

  /// The window in a sentence: "72% of its week", "41% of its Fable week", or in left mode,
  /// "28% left of its week".
  func sentence(_ percent: Int, mode: PlanLimitDisplayMode = .used) -> String {
    let share = UsageFormat.wholePercent(Double(percent))
    if mode == .left {
      if let scope, length == 7 * 86_400_000 { return String(localized: "\(share) left of its \(scope) week") }
      if let scope, length == 5 * 3_600_000 { return String(localized: "\(share) left of its \(scope) 5 hours") }
      return switch window {
      case "five_hour", "rolling": String(localized: "\(share) left of its 5 hours")
      case "seven_day", "weekly": String(localized: "\(share) left of its week")
      case "monthly": String(localized: "\(share) left of its month")
      case "annual": String(localized: "\(share) left of its year")
      default: String(localized: "\(share) left of its \(windowName) window")
      }
    }
    if let scope, length == 7 * 86_400_000 { return String(localized: "\(share) of its \(scope) week") }
    if let scope, length == 5 * 3_600_000 { return String(localized: "\(share) of its \(scope) 5 hours") }
    return switch window {
    case "five_hour", "rolling": String(localized: "\(share) of its 5 hours")
    case "seven_day", "weekly": String(localized: "\(share) of its week")
    case "monthly": String(localized: "\(share) of its month")
    case "annual": String(localized: "\(share) of its year")
    default: String(localized: "\(share) of its \(windowName) window")
    }
  }

  /// How long the window runs, as a card's last line names it: "5h", "7d"; a window for one model
  /// goes by its length too, or its label prefix when untimed (avoiding recursion into `barName`).
  var lengthName: String {
    if model != nil {
      guard let length, length >= 3_600_000 else {
        return label.components(separatedBy: " · ").first ?? label
      }
      if length == 5 * 3_600_000 { return String(localized: "5h") }
      if length == 7 * 86_400_000 { return String(localized: "7d") }
      let hours = Int((length / 3_600_000).rounded())
      return hours % 24 == 0 ? String(localized: "\(hours / 24)d") : String(localized: "\(hours)h")
    }
    return barName
  }
}

extension UsageFormat {
  /// A balance: money in its currency, or an amount of something else, such as credits.
  static func balance(_ amount: Double, _ currency: String) -> String {
    let code = currency.trimmingCharacters(in: .whitespaces)
    if code.count == 3, code.allSatisfy({ $0.isLetter && $0.isUppercase }) { return money(amount, code) }
    let number = amount.formatted(.number.precision(.fractionLength(0...2)))
    return code.isEmpty ? number : "\(number) \(code)"
  }
}

extension PlanLimitDisplayMode {
  /// Short segmented-control label matching desktop's `planView.used` and `planView.left`.
  var shortLabel: LocalizedStringResource {
    switch self {
    case .used: LocalizedStringResource("Plan limit display: Used", defaultValue: "Used")
    case .left: LocalizedStringResource("Plan limit display: Left", defaultValue: "Left")
    }
  }

  /// Spoken percentage alone for VoiceOver inside rows that already include the window's name.
  func spokenPercent(_ percent: Int) -> String {
    switch self {
    case .used: String(localized: "\(percent)% used")
    case .left: String(localized: "\(percent)% left")
    }
  }

  /// Spoken label for a plan window under this display mode, optionally including its reset time.
  func accessibilityLabel(windowName: String, percent: Int, resetsAt: Double? = nil) -> String {
    if let resetsAt {
      let reset = UsageFormat.reset(resetsAt)
      return switch self {
      case .used: String(localized: "\(windowName) \(percent)% used, resets \(reset)")
      case .left: String(localized: "\(windowName) \(percent)% left, resets \(reset)")
      }
    }
    return switch self {
    case .used: String(localized: "\(windowName) \(percent)% used")
    case .left: String(localized: "\(windowName) \(percent)% left")
    }
  }
}
