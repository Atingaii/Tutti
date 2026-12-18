import Foundation

/// When a routine runs, in local time. Times are milliseconds since 1970, as the host sends them.
public enum Schedule: Hashable, Sendable {
  /// A local date and time, "YYYY-MM-DDTHH:mm".
  case once(at: String)
  /// Elapsed time, counted from an instant.
  case every(minutes: Int, from: Double)
  /// 0 is Sunday; the time is "HH:mm", local.
  case weekly(days: [Int], time: String)
  /// Five fields, local time.
  case cron(expression: String)
  /// A kind this version does not know; shown, never sent back.
  case unknown(kind: String)

  public static let minute = 60_000.0
  public static let day = 24 * 60 * minute
  /// The closest two runs of one schedule may be.
  public static let minGap = 5 * minute
  /// How far ahead a recurring schedule is looked at, at most.
  public static let horizon = 5 * 366 * day
  public static let everyRange = 5...720
  /// The default for a new routine: weekdays at 9:00.
  public static let standard = Schedule.weekly(days: [1, 2, 3, 4, 5], time: "09:00")
}

extension Schedule: Codable {
  enum CodingKeys: String, CodingKey { case kind, at, minutes, from, days, time, expression }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decode(String.self, forKey: .kind)
    switch kind {
    case "once": self = .once(at: try c.decode(String.self, forKey: .at))
    case "every":
      self = .every(minutes: try c.decode(Int.self, forKey: .minutes), from: try c.decode(Double.self, forKey: .from))
    case "weekly":
      self = .weekly(days: try c.decode([Int].self, forKey: .days), time: try c.decode(String.self, forKey: .time))
    case "cron": self = .cron(expression: try c.decode(String.self, forKey: .expression))
    default: self = .unknown(kind: kind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .once(let at):
      try c.encode("once", forKey: .kind)
      try c.encode(at, forKey: .at)
    case .every(let minutes, let from):
      try c.encode("every", forKey: .kind)
      try c.encode(minutes, forKey: .minutes)
      try c.encode(from, forKey: .from)
    case .weekly(let days, let time):
      try c.encode("weekly", forKey: .kind)
      try c.encode(days, forKey: .days)
      try c.encode(time, forKey: .time)
    case .cron(let expression):
      try c.encode("cron", forKey: .kind)
      try c.encode(expression, forKey: .expression)
    case .unknown(let kind):
      try c.encode(kind, forKey: .kind)
    }
  }
}

/// The part of a schedule a problem belongs to, for the field name beside it.
public enum ScheduleField: String, Sendable {
  case date, time, every, days, expression, minute, hour, dayOfMonth, month, dayOfWeek
}

/// Why a schedule cannot be saved, and in which field.
public struct ScheduleProblem: Hashable, Sendable, Error {
  public enum Reason: Hashable, Sendable {
    case format(String)
    case range(String, min: Int, max: Int)
    case past, never, frequent, empty
  }

  public var reason: Reason
  public var field: ScheduleField
}

/// A time a schedule runs, and the clock change that moved or repeated it, if any.
public struct ScheduledRun: Hashable, Sendable {
  public enum Shift: Hashable, Sendable { case gap, overlap }

  public var at: Double
  public var shift: Shift?
}

// MARK: Civil dates

private struct Civil: Hashable {
  var year: Int
  var month: Int
  var day: Int
}

private struct CivilTime {
  var civil: Civil
  var hour: Int
  var minute: Int
}

/// Days since 1970-01-01 of a proleptic Gregorian date.
private func dayNumber(_ civil: Civil) -> Int {
  let y = civil.month <= 2 ? civil.year - 1 : civil.year
  let era = (y >= 0 ? y : y - 399) / 400
  let yoe = y - era * 400
  let mp = (civil.month + 9) % 12
  let doy = (153 * mp + 2) / 5 + civil.day - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  return era * 146_097 + doe - 719_468
}

private func civil(ofDay number: Int) -> Civil {
  let z = number + 719_468
  let era = (z >= 0 ? z : z - 146_096) / 146_097
  let doe = z - era * 146_097
  let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let day = doy - (153 * mp + 2) / 5 + 1
  let month = mp < 10 ? mp + 3 : mp - 9
  return Civil(year: yoe + era * 400 + (month <= 2 ? 1 : 0), month: month, day: day)
}

/// 0 is Sunday, as a weekly schedule counts.
private func weekday(ofDay number: Int) -> Int {
  (((number + 4) % 7) + 7) % 7
}

private func daysInMonth(_ year: Int, _ month: Int) -> Int {
  let next = month == 12 ? Civil(year: year + 1, month: 1, day: 1) : Civil(year: year, month: month + 1, day: 1)
  return dayNumber(next) - dayNumber(Civil(year: year, month: month, day: 1))
}

/// A civil time as a UTC timestamp of the same fields.
private func utcMillis(_ time: CivilTime) -> Double {
  Double(dayNumber(time.civil)) * Schedule.day + Double(time.hour) * 3_600_000 + Double(time.minute) * Schedule.minute
}

private func onceCivil(_ at: String) -> CivilTime? {
  let parts = at.split(whereSeparator: { $0 == "-" || $0 == "T" || $0 == ":" })
  guard at.count == 16, parts.count == 5, parts.allSatisfy({ $0.allSatisfy(\.isASCII) }),
    let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]), let hour = Int(parts[3]),
    let minute = Int(parts[4]), parts[0].count == 4, parts[1...].allSatisfy({ $0.count == 2 })
  else { return nil }
  guard (1...12).contains(month), day >= 1, day <= daysInMonth(year, month), hour <= 23, minute <= 59 else {
    return nil
  }
  return CivilTime(civil: Civil(year: year, month: month, day: day), hour: hour, minute: minute)
}

private func clockCivil(_ time: String) -> (hour: Int, minute: Int)? {
  let parts = time.split(separator: ":", omittingEmptySubsequences: false)
  guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) && $0.allSatisfy(\.isASCII) }),
    let hour = Int(parts[0]), let minute = Int(parts[1]), hour <= 23, minute <= 59
  else { return nil }
  return (hour, minute)
}

// MARK: Time zones

private func offset(_ zone: TimeZone, _ at: Double) -> Double {
  Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: at / 1000))) * 1000
}

/// The wall clock at an instant, as a UTC timestamp of the same fields, to the second.
private func wall(_ zone: TimeZone, _ at: Double) -> Double {
  (at / 1000).rounded(.down) * 1000 + offset(zone, at)
}

private func localDay(_ zone: TimeZone, _ at: Double) -> Int {
  Int((wall(zone, at) / Schedule.day).rounded(.down))
}

/// A local time as an instant. A time in a gap runs once at the gap's end; a repeated time runs
/// once, at its first occurrence.
private func resolve(_ zone: TimeZone, _ time: CivilTime) -> ScheduledRun {
  let nominal = utcMillis(time)
  var offsets = Set<Double>()
  for hours in [-48.0, -24, -12, 0, 12, 24, 48] { offsets.insert(offset(zone, nominal + hours * 3_600_000)) }
  let instants = offsets.map { nominal - $0 }.filter { wall(zone, $0) == nominal }
  if let first = instants.min() {
    return ScheduledRun(at: first, shift: Set(instants).count > 1 ? .overlap : nil)
  }
  let candidates = offsets.map { nominal - $0 }.sorted()
  var low = candidates[0]
  var high = candidates[candidates.count - 1]
  if wall(zone, low) >= nominal { low = nominal - 48 * 3_600_000 }
  var steps = 0
  while steps < 40, high - low > 1 {
    let mid = ((low + high) / 2).rounded(.down)
    if wall(zone, mid) >= nominal { high = mid } else { low = mid }
    steps += 1
  }
  return ScheduledRun(at: high, shift: .gap)
}

// MARK: Cron

/// A parsed five-field cron expression.
public struct Cron: Hashable, Sendable {
  public var minutes: [Int]
  public var hours: [Int]
  public var daysOfMonth: [Int]
  public var months: [Int]
  public var daysOfWeek: [Int]
  /// Whether the day field was written with a star, which decides the either-day rule.
  public var domStar: Bool
  public var dowStar: Bool

  private static let macros = [
    "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *", "@monthly": "0 0 1 * *", "@weekly": "0 0 * * 0",
    "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@hourly": "0 * * * *",
  ]
  private static let monthNames = [
    "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11,
    "dec": 12,
  ]
  private static let dayNames = ["sun": 0, "mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6]

  private struct Spec {
    var field: ScheduleField
    var min: Int
    var max: Int
    var names: [String: Int]?
  }

  private static let specs = [
    Spec(field: .minute, min: 0, max: 59), Spec(field: .hour, min: 0, max: 23),
    Spec(field: .dayOfMonth, min: 1, max: 31), Spec(field: .month, min: 1, max: 12, names: monthNames),
    Spec(field: .dayOfWeek, min: 0, max: 7, names: dayNames),
  ]

  public static func parse(_ expression: String) throws(ScheduleProblem) -> Cron {
    let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
    let expanded = macros[trimmed.lowercased()] ?? trimmed
    if expanded.hasPrefix("@") {
      throw ScheduleProblem(reason: .format("\"\(trimmed)\" is not a cron macro"), field: .expression)
    }
    let fields = expanded.split(whereSeparator: \.isWhitespace).map(String.init)
    guard fields.count == 5 else { throw ScheduleProblem(reason: .format("use five fields"), field: .expression) }
    var parsed: [[Int]] = []
    for (index, spec) in specs.enumerated() { parsed.append(try field(fields[index], spec)) }
    return Cron(
      minutes: parsed[0], hours: parsed[1], daysOfMonth: parsed[2], months: parsed[3], daysOfWeek: parsed[4],
      domStar: fields[2].contains("*"), dowStar: fields[4].contains("*"))
  }

  private static func badTerm(_ term: String, _ spec: Spec) -> ScheduleProblem {
    ScheduleProblem(reason: .format("\"\(term)\" is not a number, name, range or step"), field: spec.field)
  }

  private static func value(_ raw: String, _ spec: Spec) throws(ScheduleProblem) -> Int {
    if let named = spec.names?[raw.lowercased()] { return named }
    guard !raw.isEmpty, raw.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(raw) else {
      throw badTerm(raw, spec)
    }
    guard value >= spec.min, value <= spec.max else {
      throw ScheduleProblem(reason: .range("\"\(raw)\"", min: spec.min, max: spec.max), field: spec.field)
    }
    return value
  }

  private static func values(_ from: Int, _ to: Int, _ step: Int) -> [Int] {
    from > to ? [] : Array(stride(from: from, through: to, by: step))
  }

  private static func term(_ term: String, _ spec: Spec) throws(ScheduleProblem) -> [Int] {
    let parts = term.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count <= 2 else { throw badTerm(term, spec) }
    let body = parts[0]
    var step = 1
    if parts.count == 2 {
      guard !parts[1].isEmpty, parts[1].allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(parts[1]), n >= 1
      else { throw badTerm(term, spec) }
      step = n
    }
    if body == "*" { return values(spec.min, spec.max, step) }
    let range = body.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
    guard range.count <= 2 else { throw badTerm(term, spec) }
    if range.count == 2 {
      let from = try value(range[0], spec)
      let to = try value(range[1], spec)
      guard from <= to else {
        throw ScheduleProblem(reason: .format("\"\(term)\" ends before it starts"), field: spec.field)
      }
      return values(from, to, step)
    }
    let single = try value(body, spec)
    return parts.count == 2 ? values(single, spec.max, step) : [single]
  }

  private static func field(_ text: String, _ spec: Spec) throws(ScheduleProblem) -> [Int] {
    var found = Set<Int>()
    for item in text.split(separator: ",", omittingEmptySubsequences: false).map(String.init) {
      guard !item.isEmpty else {
        throw ScheduleProblem(reason: .format("\"\(text)\" has an empty item"), field: spec.field)
      }
      for value in try term(item, spec) { found.insert(spec.field == .dayOfWeek && value == 7 ? 0 : value) }
    }
    return found.sorted()
  }

  fileprivate func matches(_ civil: Civil, day: Int) -> Bool {
    guard months.contains(civil.month) else { return false }
    let dom = daysOfMonth.contains(civil.day)
    let dow = daysOfWeek.contains(weekday(ofDay: day))
    // With both day fields restricted, either one matches.
    return domStar || dowStar ? dom && dow : dom || dow
  }

  fileprivate var frequentField: ScheduleField {
    let close = minutes.indices.dropFirst().contains { minutes[$0] - minutes[$0 - 1] < 5 }
    let consecutive =
      hours.indices.dropFirst().contains { hours[$0] - hours[$0 - 1] == 1 }
      || (hours.count > 1 && hours.first == 0 && hours.last == 23)
    let across = 60 - (minutes.last ?? 0) + (minutes.first ?? 0)
    return close || (consecutive && across < 5) ? .minute : .expression
  }
}

// MARK: Next runs and validity

extension Schedule {
  /// The runs after `after`, in order, at most `count` and no later than `until`.
  public func nextRuns(
    after: Double, count: Int = 1, until: Double = .infinity, timeZone: TimeZone = .current
  ) -> [ScheduledRun] {
    guard count > 0, after.isFinite, until > after else { return [] }
    switch self {
    case .once(let at):
      guard let time = onceCivil(at) else { return [] }
      let run = resolve(timeZone, time)
      return run.at > after && run.at <= until ? [run] : []
    case .every(let minutes, let from):
      let step = Double(minutes) * Self.minute
      guard step > 0, from.isFinite else { return [] }
      var index = max(0, ((after - from) / step).rounded(.down) + 1)
      var runs: [ScheduledRun] = []
      while runs.count < count {
        let at = from + index * step
        index += 1
        if at <= after { continue }
        if at > until { break }
        runs.append(ScheduledRun(at: at, shift: nil))
      }
      return runs
    case .weekly(let days, let time):
      guard let clock = clockCivil(time), !days.isEmpty else { return [] }
      let wanted = Set(days)
      let start = localDay(timeZone, after)
      let end = localDay(timeZone, min(until, after + Self.horizon))
      var runs: [ScheduledRun] = []
      var day = start
      while day <= end, runs.count < count {
        defer { day += 1 }
        guard wanted.contains(weekday(ofDay: day)) else { continue }
        let run = resolve(timeZone, CivilTime(civil: civil(ofDay: day), hour: clock.hour, minute: clock.minute))
        if run.at <= after || run.at > until { continue }
        runs.append(run)
      }
      return runs
    case .cron(let expression):
      guard let cron = try? Cron.parse(expression) else { return [] }
      let start = localDay(timeZone, after)
      let end = localDay(timeZone, min(until, after + Self.horizon))
      let afterWall = wall(timeZone, after)
      var runs: [ScheduledRun] = []
      for day in start...max(start, end) where day <= end {
        let date = civil(ofDay: day)
        guard cron.matches(date, day: day) else { continue }
        for hour in cron.hours {
          for minute in cron.minutes {
            let time = CivilTime(civil: date, hour: hour, minute: minute)
            // A clock change moves a time by at most a couple of hours; anything earlier is past.
            if utcMillis(time) < afterWall - 3 * 3_600_000 { continue }
            let run = resolve(timeZone, time)
            if run.at <= after { continue }
            if run.at > until { return runs }
            runs.append(run)
            if runs.count >= count { return runs }
          }
        }
      }
      return runs
    case .unknown:
      return []
    }
  }

  /// What is wrong with the schedule, or nil when it can be saved and run.
  public func problem(now: Double, timeZone: TimeZone = .current) -> ScheduleProblem? {
    switch self {
    case .once(let at):
      guard let time = onceCivil(at) else {
        return at.count > 11 && onceCivil(String(at.prefix(11)) + "00:00") != nil
          ? ScheduleProblem(reason: .format("use HH:mm"), field: .time)
          : ScheduleProblem(reason: .format("choose a date"), field: .date)
      }
      if resolve(timeZone, time).at > now { return nil }
      let today = civil(ofDay: localDay(timeZone, now))
      return ScheduleProblem(reason: .past, field: today == time.civil ? .time : .date)
    case .every(let minutes, let from):
      guard Self.everyRange.contains(minutes) else {
        return ScheduleProblem(
          reason: .range("\(minutes)", min: Self.everyRange.lowerBound, max: Self.everyRange.upperBound), field: .every)
      }
      guard from.isFinite, from >= 0 else { return ScheduleProblem(reason: .format("a start time"), field: .every) }
      return nextRuns(after: now, until: now + Self.horizon, timeZone: timeZone).isEmpty
        ? ScheduleProblem(reason: .never, field: .every) : nil
    case .weekly(let days, let time):
      if days.isEmpty { return ScheduleProblem(reason: .empty, field: .days) }
      if Set(days).count != days.count { return ScheduleProblem(reason: .format("each day once"), field: .days) }
      if let bad = days.first(where: { !(0...6).contains($0) }) {
        return ScheduleProblem(reason: .range("\(bad)", min: 0, max: 6), field: .days)
      }
      return clockCivil(time) == nil ? ScheduleProblem(reason: .format("use HH:mm"), field: .time) : nil
    case .cron(let expression):
      let cron: Cron
      do { cron = try Cron.parse(expression) } catch { return error }
      let runs = nextRuns(after: now, count: 200, until: now + Self.horizon, timeZone: timeZone)
      if runs.isEmpty { return ScheduleProblem(reason: .never, field: .expression) }
      for index in runs.indices.dropFirst() where runs[index].at - runs[index - 1].at < Self.minGap {
        return ScheduleProblem(reason: .frequent, field: cron.frequentField)
      }
      return nil
    case .unknown:
      return ScheduleProblem(reason: .format("an unknown kind of schedule"), field: .expression)
    }
  }
}
