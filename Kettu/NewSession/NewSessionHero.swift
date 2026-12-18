import KettuKit
import SwiftUI

/// New session's compact inline opening: the shaded fox beside the serif greeting for the moment.
struct NewSessionHero: View {
  @Environment(AppModel.self) private var app
  /// Which of the moment's lines shows, drawn once per page.
  @State private var seed = Int.random(in: 0..<1000)
  @ScaledMetric(relativeTo: .title2) private var fox: CGFloat = 30

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      Image(.onboardingSiteFox).resizable().interpolation(.high).frame(width: fox, height: fox)
        .accessibilityHidden(true)
      TimelineView(.everyMinute) { context in
        Text(verbatim: NewSessionGreeting.line(at: context.date, app: app, seed: seed))
          .font(Typography.prose(22, relativeTo: .title2))
          .tracking(-0.35)
          .foregroundStyle(Palette.ink)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 18)
    .padding(.top, 14)
    .padding(.bottom, 4)
  }
}

/// The desktop's greeting: the part of the day, or a moment that replaces it (no session started
/// yet, back after a week, Monday morning, Friday afternoon, the weekend), each with its lines.
enum NewSessionGreeting {
  enum Moment { case first, back, morning, afternoon, evening, late, monday, friday, weekend }

  static func moment(at date: Date, lastStarted: Double?) -> (period: Moment, moment: Moment) {
    let hour = Calendar.current.component(.hour, from: date)
    let period: Moment =
      switch hour {
      case 5..<12: .morning
      case 12..<18: .afternoon
      case 18..<23: .evening
      default: .late
      }
    guard let lastStarted else { return (period, .first) }
    if date.timeIntervalSince1970 * 1000 - lastStarted >= 7 * 86_400_000 { return (period, .back) }
    if period == .late { return (period, period) }
    let day = Calendar.current.component(.weekday, from: date)
    if day == 2 && period == .morning { return (period, .monday) }
    if day == 6 && period == .afternoon { return (period, .friday) }
    if day == 1 || day == 7 { return (period, .weekend) }
    return (period, period)
  }

  @MainActor static func line(at date: Date, app: AppModel, seed: Int) -> String {
    let started = app.hosts.flatMap(\.visibleSessions).filter { $0.origin == .user }.map(\.createdAt).max()
    // Until a computer answers, the sessions are not known: no "Hi, I'm Tutti" before that.
    let known = app.hosts.contains { $0.loaded }
    let (period, moment) = moment(at: date, lastStarted: started ?? (known ? nil : 0))
    if moment == .first { return String(localized: "Hi, I’m Tutti") }
    let hello = hello(moment == .back ? .back : period)
    let name = app.account.account?.profile.name?.trimmingCharacters(in: .whitespaces)
    let greeting = name.map { $0.isEmpty ? hello : String(localized: "\(hello), \($0)") } ?? hello
    let own = lines(moment)
    // A period offers its greeting beside its own lines; the other moments replace both.
    let all = moment == period || moment == .back ? [greeting] + own : own
    return all[seed % all.count]
  }

  private static func hello(_ moment: Moment) -> String {
    switch moment {
    case .morning: String(localized: "Good morning")
    case .afternoon: String(localized: "Good afternoon")
    case .evening: String(localized: "Good evening")
    case .back: String(localized: "Welcome back")
    default: String(localized: "Up late")
    }
  }

  private static func lines(_ moment: Moment) -> [String] {
    switch moment {
    case .morning: [String(localized: "Where shall we start?"), String(localized: "What’s first?")]
    case .afternoon: [String(localized: "What’s next?"), String(localized: "Time for the hard part")]
    case .evening: [String(localized: "Anything to wrap up?"), String(localized: "Long day?")]
    case .late: [String(localized: "Take it slow"), String(localized: "One more, then rest")]
    case .monday: [String(localized: "New week. What’s first?"), String(localized: "Easing into Monday")]
    case .friday: [String(localized: "Friday. Wrap it up"), String(localized: "Good week?")]
    case .weekend: [String(localized: "Busy weekend?"), String(localized: "Something light today?")]
    case .first, .back: []
    }
  }
}

/// Pick up where you left off: horizontal cards for the user's latest three sessions across all
/// paired computers (independent of the computer selected below); a tap opens that session.
struct PickUpList: View {
  @Environment(AppModel.self) private var app
  /// Optional hook when opened inside an iPad sheet/modal so the sheet dismisses as the session opens.
  var onOpen: (() -> Void)? = nil

  private struct Item: Identifiable {
    let host: HostModel
    let summary: SessionSummary
    var id: String { "\(host.id)/\(summary.id)" }
  }

  private var items: [Item] {
    app.hosts.filter { !$0.wasRemoved }
      .flatMap { host in
        host.visibleSessions.filter { $0.origin == .user && $0.parentId == nil && !host.isArchived($0.id) }
          .map { Item(host: host, summary: $0) }
      }
      .sorted { $0.summary.updatedAt > $1.summary.updatedAt }
      .prefix(3)
      .map(\.self)
  }

  var body: some View {
    let items = items
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Text("Pick up where you left off")
          .font(Typography.scaled(13, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.ink3)
          .padding(.horizontal, 18)
          .accessibilityAddTraits(.isHeader)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(items) { item in
              Button {
                onOpen?()
                app.open(SessionRef(hostId: item.host.id, sessionId: item.summary.id), regular: app.regular)
              } label: {
                card(item)
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 2)
        }
      }
    }
  }

  private func card(_ item: Item) -> some View {
    let projectLabel =
      item.summary.scratch
      ? String(localized: "No project")
      : item.host.projectName(item.summary.projectPath)
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        AgentMark(item.summary.agentId, size: 16).frame(width: 17)
        Text(verbatim: item.summary.shownTitle)
          .font(Typography.scaled(14, .semibold, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink)
          .lineLimit(1)
      }
      TimelineView(.periodic(from: .now, by: 60)) { context in
        meta(item.summary, projectLabel: projectLabel, now: context.date)
      }
      .font(Typography.scaled(12, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .lineLimit(1)
    }
    .frame(width: 224, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .contentShape(shape)
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private func meta(_ summary: SessionSummary, projectLabel: String, now: Date) -> some View {
    if summary.status == .awaitingPermission || summary.permissionCount > 0 {
      HStack(spacing: 5) {
        WaitDot(size: 6)
        Text("Waiting · \(Text(verbatim: projectLabel))").foregroundStyle(Palette.att)
      }
    } else if summary.status == .running || summary.status == .starting {
      HStack(spacing: 5) {
        DotMatrix(size: 10)
        Text("Working · \(Text(verbatim: projectLabel))")
      }
    } else if summary.status == .failed || summary.attention == .error {
      Text("Error · \(Text(verbatim: projectLabel))").foregroundStyle(Palette.danger)
    } else if summary.status == .authRequired {
      Text("Sign in · \(Text(verbatim: projectLabel))").foregroundStyle(Palette.att)
    } else {
      Text("\(Text(verbatim: projectLabel)) · \(Text(verbatim: Self.ago(summary.updatedAt, now: now)))")
    }
  }

  /// "3 min ago", "1 h ago", as the desktop writes how long ago a session finished.
  static func ago(_ ms: Double, now: Date = .now) -> String {
    let seconds = max(0, now.timeIntervalSince1970 - ms / 1000)
    if seconds < 60 { return String(localized: "just now") }
    if seconds < 3600 { return String(localized: "\(Int(seconds / 60)) min ago") }
    if seconds < 86_400 { return String(localized: "\(Int(seconds / 3600)) h ago") }
    if seconds < 604_800 { return String(localized: "\(Int(seconds / 86_400)) d ago") }
    return String(localized: "\(Int(seconds / 604_800)) w ago")
  }
}
