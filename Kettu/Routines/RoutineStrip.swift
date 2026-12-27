import KettuKit
import SwiftUI

/// How a run went, as its bar on the strip is coloured.
enum RunTone {
  case finished, failed, skipped, waiting, running

  init(_ run: RoutineRun) {
    switch run.status {
    case .succeeded: self = .finished
    case .failed, .timedOut: self = .failed
    case .waiting: self = .waiting
    case .queued, .starting, .running: self = .running
    default: self = .skipped
    }
  }

  var fill: Color {
    switch self {
    case .finished: Palette.ok.opacity(0.62)
    case .failed: Palette.limitBad
    case .skipped: Palette.ringTrack
    case .waiting: Palette.attDot
    case .running: Palette.fox.opacity(0.55)
    }
  }
}

/// A routine's past runs as bars, the oldest at the left, and an empty one for the run that comes
/// next. On the routine's page the bars are taller and a tap picks one.
struct RoutineStrip: View {
  /// Newest first, as the host lists them.
  let runs: [RoutineRun]
  /// A run is coming.
  let next: Bool
  var big = false
  var picked: String?
  var pick: ((RoutineRun) -> Void)?
  @State private var width: CGFloat = 0

  /// How many runs fit with bars wide enough to tell apart.
  static let most = 22
  /// A young routine's bars stay as narrow as an old one's.
  private static let least = 16

  private var shown: [RoutineRun] { Array(runs.prefix(Self.most).reversed()) }
  private var slots: Int { max(shown.count + (next ? 1 : 0), Self.least) }

  var body: some View {
    let shown = shown
    let shape = RoundedRectangle(cornerRadius: big ? 3.5 : 2.5, style: .continuous)
    HStack(spacing: big ? 3.5 : 3) {
      ForEach(shown) { run in
        shape.fill(RunTone(run).fill)
          .overlay {
            if big, run.id == picked {
              RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Palette.ink, lineWidth: 1.5)
                .background(
                  RoundedRectangle(cornerRadius: 5.5, style: .continuous).stroke(Palette.card, lineWidth: 2.5).padding(
                    1.5)
                )
                .padding(-3.5)
            }
          }
          .zIndex(run.id == picked ? 1 : 0)
      }
      if next { shape.strokeBorder(Palette.lineStrong, lineWidth: 1) }
      ForEach(shown.count + (next ? 1 : 0)..<slots, id: \.self) { _ in Color.clear }
    }
    .frame(height: big ? 40 : 22)
    .contentShape(Rectangle())
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      width = $0
    }
    .modifier(StripPicking(runs: shown, slots: slots, width: width, picked: picked, pick: pick))
  }
}

/// Lets a tap pick the bar under it, and VoiceOver step through the runs.
private struct StripPicking: ViewModifier {
  let runs: [RoutineRun]
  let slots: Int
  let width: CGFloat
  let picked: String?
  let pick: ((RoutineRun) -> Void)?

  func body(content: Content) -> some View {
    if let pick {
      content
        .onTapGesture { point in
          guard width > 0, !runs.isEmpty else { return }
          pick(runs[min(runs.count - 1, max(0, Int(point.x / width * CGFloat(slots))))])
        }
        .sensoryFeedback(.selection, trigger: picked)
        .accessibilityElement()
        .accessibilityLabel(Text("Past runs"))
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
          guard let at = runs.firstIndex(where: { $0.id == picked }) else { return }
          let to = direction == .increment ? at + 1 : at - 1
          if runs.indices.contains(to) { pick(runs[to]) }
        }
    } else {
      content.accessibilityHidden(true)
    }
  }

  private var value: Text {
    guard let run = runs.first(where: { $0.id == picked }), let at = run.time else { return Text(verbatim: "") }
    return Text(verbatim: "\(RoutineFormat.runWhen(at)), \(RoutineFormat.outcome(run))")
  }
}

/// A routine on the list: who runs it, its name and when it runs next, its past runs, and the one
/// thing to know about it.
struct RoutineCard: View {
  let host: HostModel
  let routine: Routine
  let runs: [RoutineRun]
  /// What its waiting run asks for.
  let ask: OpenRequest?
  @Environment(\.dynamicTypeSize) private var type

  private var off: Bool { !routine.enabled || routine.state == .off || routine.state == .done }

  var body: some View {
    TimelineView(.everyMinute) { context in
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          RoutineMark(host: host, routine: routine, size: 20)
          // Large text has no room for both on a line.
          let head =
            type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
          head {
            Text(verbatim: routine.name).font(Typography.scaled(16, .medium, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(type.isAccessibilitySize ? 2 : 1)
              .frame(maxWidth: .infinity, alignment: .leading)
            when(context.date)
              .font(Typography.scaled(13, relativeTo: .footnote)).foregroundStyle(Palette.ink2)
              .monospacedDigit().lineLimit(1).fixedSize()
          }
          .opacity(off ? 0.45 : 1)
        }
        RoutineStrip(runs: runs, next: !off && routine.nextRunAt != nil)
          .padding(.top, 10)
          .opacity(off ? 0.45 : 1)
        caption(context.date).padding(.top, 9)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .hairlineCard(radius: 20)
    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .accessibilityElement(children: .combine)
  }

  private func when(_ now: Date) -> Text {
    if routine.state == .done { return Text("Done") }
    if off { return Text("Off") }
    if case .owed(let wait, _) = routine.activity { return Text(verbatim: RoutineFormat.waitingTitle(wait)) }
    guard let at = routine.nextRunAt else { return Text(verbatim: "") }
    let away = RoutineFormat.away(at, now: host.clock.hostTime(now))
    return Text(verbatim: "\(RoutineFormat.soon(at, now: now)) · \(away)")
  }

  private func caption(_ now: Date) -> some View {
    let line = line(now)
    return HStack(alignment: .firstTextBaseline, spacing: 7) {
      Group {
        if let icon = line.icon {
          Image(icon: icon).font(Typography.icon(15))
        } else {
          DotMatrix(phase: .chase, size: 13, tint: Palette.fox)
        }
      }
      .foregroundStyle(line.tint == Palette.ink2 && line.icon == .checkCircle ? Palette.success : line.tint)
      .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
      line.text.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(line.tint)
        .lineSpacing(2).lineLimit(type.isAccessibilitySize ? nil : 2)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// The one thing to know: a run that waits, one at work, a pause, failures, else how the last
  /// run went.
  private func line(_ now: Date) -> (icon: ImageResource?, tint: Color, text: Text) {
    switch routine.activity {
    case .waiting:
      guard let ask else { return (.chatQuestion, Palette.att, Text("Waiting for you")) }
      if case .permission(let tool) = ask, tool.toolKind == .fetch,
        let site = AskedSubject(tool).text.flatMap(URL.init(string:))?.host()
      {
        return (.chatQuestion, Palette.att, Text("Waiting for you: may it open \(site)?"))
      }
      return (
        .chatQuestion, Palette.att,
        Text("Waiting for you: \(ask.headline(computer: host.displayName, folder: routine.projectPath, mono: 13))")
      )
    case .starting: return (nil, Palette.ink2, Text("Starting"))
    case .queued: return (nil, Palette.ink2, Text("Queued"))
    case .running(let since):
      return (
        nil, Palette.ink2, since.map { Text("Running for \(RoutineFormat.waited($0, now: now))") } ?? Text("Running")
      )
    case .paused(let pause):
      return (
        .pause, Palette.warning,
        pause?.resetsAt.map { Text("Paused near the plan limit until \(RoutineFormat.resume($0, now: now))") }
          ?? Text("Paused near the plan limit")
      )
    case .owed(let wait, let pause):
      return (
        .clock, Palette.warning,
        Text(verbatim: RoutineFormat.waitingNotice(wait, pause: pause, on: host, now: now))
      )
    default: break
    }
    guard let last = runs.first(where: { !$0.status.isActive }) ?? routine.lastRun else {
      return (.clock, Palette.ink3, Text("It hasn’t run yet"))
    }
    let failures = runs.prefix { $0.status.isFailed }.count
    if last.status.isFailed, !off {
      let why = RoutineFormat.sentence(RoutineFormat.outcome(last))
      return (
        .xCircle, Palette.danger, failures > 1 ? Text("\(failures) failures in a row: \(why)") : Text("Failed: \(why)")
      )
    }
    let outcome = RoutineFormat.outcome(last)
    if off {
      guard let at = last.time else { return (.pause, Palette.ink2, Text(verbatim: outcome)) }
      return (
        .pause, Palette.ink2,
        Text("Last ran \(RoutineFormat.date(at).formatted(.dateTime.month(.abbreviated).day())): \(outcome)")
      )
    }
    return (last.status == .succeeded ? .checkCircle : .minusCircle, Palette.ink2, Text(verbatim: outcome))
  }
}

/// Who runs a routine: the Bot it belongs to, or its agent.
struct RoutineMark: View {
  let host: HostModel
  let routine: Routine
  var size: CGFloat = 20

  var body: some View {
    if let bot = routine.botId.flatMap(host.bot) {
      BotAvatarView(
        avatar: bot.avatar, size: size + 2, host: host, botId: bot.id, fallbackName: bot.name, ground: Palette.card,
        showStatusDot: false, quiet: true)
    } else {
      AgentMark(routine.agentId, size: size)
    }
  }
}

extension RoutineFormat {
  /// When the next run is, at a card's end: "Tonight 2:00", "Tomorrow 9:00", "Fri 17:00".
  static func soon(_ at: Double, now: Date = .now) -> String {
    let time = clock(at)
    if isTonight(at, now: now) { return String(localized: "Tonight \(time)") }
    switch dayDelta(at, now: now) {
    case 0: return String(localized: "Today \(time)")
    case 1: return String(localized: "Tomorrow \(time)")
    case let days where days > 0 && days <= 6:
      return "\(date(at).formatted(.dateTime.weekday(.abbreviated))) \(time)"
    default: return "\(date(at).formatted(.dateTime.month(.abbreviated).day())) \(time)"
    }
  }

  /// The same in full, inside a sentence: "tonight, 2:00", "Friday, 17:00".
  static func soonLong(_ at: Double, now: Date = .now) -> String {
    let time = clock(at)
    if isTonight(at, now: now) { return String(localized: "tonight, \(time)") }
    switch dayDelta(at, now: now) {
    case 0: return String(localized: "today, \(time)")
    case 1: return String(localized: "tomorrow, \(time)")
    default: return dayLong(at, now: now)
    }
  }

  /// When a run was, inside a sentence: "today, 2:00", "yesterday, 9:00", "Friday, 17:04".
  static func pastLong(_ at: Double, now: Date = .now) -> String {
    switch dayDelta(at, now: now) {
    case 0: String(localized: "today, \(clock(at))")
    case -1: String(localized: "yesterday, \(clock(at))")
    default: dayLong(at, now: now)
    }
  }

  private static func dayLong(_ at: Double, now: Date) -> String {
    let day =
      abs(dayDelta(at, now: now)) <= 6
      ? date(at).formatted(.dateTime.weekday(.wide)) : date(at).formatted(.dateTime.month(.abbreviated).day())
    return "\(day), \(clock(at))"
  }

  /// This evening, or in the hours after midnight.
  private static func isTonight(_ at: Double, now: Date) -> Bool {
    let hour = Calendar.current.component(.hour, from: date(at))
    return dayDelta(at, now: now) == 0 ? hour >= 19 : dayDelta(at, now: now) == 1 && hour < 5
  }

  /// How often it runs, beside when: "weekdays", "every week", "every 2 hours".
  static func cadence(_ schedule: Schedule) -> String {
    switch schedule {
    case .once: return String(localized: "once")
    case .every(let every, _):
      return every % 60 == 0
        ? every == 60 ? String(localized: "every hour") : String(localized: "every \(every / 60) hours")
        : String(localized: "every \(every) minutes")
    case .weekly(let days, _):
      let days = Set(days).sorted()
      if days.count == 7 { return String(localized: "every day") }
      if days == [1, 2, 3, 4, 5] { return String(localized: "weekdays") }
      if days.count == 1 { return String(localized: "every week") }
      return days.map { Calendar.current.shortStandaloneWeekdaySymbols[$0] }.formatted(.list(type: .and, width: .short))
    case .cron(let expression): return String(localized: "cron \(expression)")
    case .unknown: return ""
    }
  }

  /// What became of a run, in a line: its result's first words, why it failed or was skipped.
  static func outcome(_ run: RoutineRun) -> String {
    switch run.status {
    case .waiting: return String(localized: "Waiting for you")
    case .queued: return String(localized: "Queued")
    case .starting: return String(localized: "Starting")
    case .running: return String(localized: "Running")
    case .failed: return run.error?.message ?? String(localized: "It stopped with no reason given.")
    case .timedOut: return run.error?.message ?? String(localized: "It reached its time limit.")
    case .cancelled: return String(localized: "Stopped by you.")
    case .interrupted: return String(localized: "Interrupted: Tutti closed on the computer.")
    case .skipped: return skipped(run)
    default:
      let first = run.output?.split(whereSeparator: \.isNewline).lazy
        .map { plain(String($0)) }.first { !$0.isEmpty }
      return first ?? String(localized: "Finished with nothing to say.")
    }
  }

  /// Why a run was skipped, in the desktop's words. For a Bot's reasons, and ones the app does
  /// not know, what the computer says.
  private static func skipped(_ run: RoutineRun) -> String {
    let said = run.error?.message ?? ""
    switch run.reason {
    case "plan_limit": return String(localized: "Skipped: near the plan limit.")
    case "overlap": return String(localized: "Skipped: the last run was still working.")
    case _ where !said.isEmpty: return String(localized: "Skipped: \(said)")
    case "bot_limit": return String(localized: "Skipped: its Bot reached a limit.")
    case "bot_unavailable": return String(localized: "Skipped: its Bot can’t work right now.")
    default: return String(localized: "Skipped.")
    }
  }

  /// The first sentence of a reason, where a line has room for no more.
  static func sentence(_ text: String) -> String {
    let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    var first = line
    line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { words, _, _, stop in
      if let words { first = words.trimmingCharacters(in: .whitespaces) }
      stop = true
    }
    return first
  }

  /// A line of Markdown without its marks.
  static func plain(_ line: String) -> String {
    let bare = line.trimmingCharacters(in: CharacterSet(charactersIn: "#>-* ").union(.whitespaces))
    return String(TaskText.inline(bare).characters)
  }

  /// "2 min 14 s", "48 s", "1 h 5 min".
  static func took(_ ms: Double) -> String {
    let seconds = max(0, Int(ms / 1000))
    if seconds < 60 { return String(localized: "\(seconds) s") }
    if seconds < 3600 {
      let rest = String(format: "%02d", seconds % 60)
      return String(localized: "\(seconds / 60) min \(rest) s")
    }
    return String(localized: "\(seconds / 3600) h \(seconds / 60 % 60) min")
  }
}
