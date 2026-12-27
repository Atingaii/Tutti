import KettuKit
import SwiftUI

extension PlanLimit {
  /// The window in plain words: "7 days", "5 hours".
  var spanName: String {
    if isFiveHourWindow { return String(localized: "5 hours") }
    if isWeeklyWindow { return String(localized: "7 days") }
    switch widgetBriefLabel {
    case "30d": return String(localized: "This month")
    case "1y": return String(localized: "This year")
    case "1d": return String(localized: "Today")
    default: return widgetBriefLabel
    }
  }

  /// When it starts again: the time today, else the day and the time.
  func resetText(now: Date) -> String? {
    guard let resetsAt else { return nil }
    return Self.moment(resetsAt, now: now)
  }

  static func moment(_ ms: Double, now: Date) -> String {
    let date = Date(timeIntervalSince1970: ms / 1000)
    let time = date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
    if Calendar.current.isDate(date, inSameDayAs: now) { return time }
    if date.timeIntervalSince(now) < 6.5 * 86400 {
      return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
    }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// An account as the limit cards draw it: the windows of one of its pools.
struct LimitFigure: Identifiable {
  let account: UsageSnapshot.Account
  let limits: ResolvedWidgetLimits
  var id: String { account.key }

  init(_ account: UsageSnapshot.Account, window: WidgetWindowSelection? = nil, now: Date) {
    self.account = account
    limits = account.resolveWidgetLimits(selection: window, now: now.timeIntervalSince1970 * 1000)
  }

  /// The window that decides: one that is used up, else the fullest.
  var tightest: CardWindow? {
    limits.ringWindows.max { ($0.reached ? 101 : $0.percent) < ($1.reached ? 101 : $1.percent) } ?? limits.primaryWindow
  }

  var signedOut: Bool { account.signedOut == true }

  /// The account's own name when several share an agent.
  func name(among all: [UsageSnapshot.Account]) -> String {
    let same = all.count { $0.markAgentId == account.markAgentId } > 1
    return same ? account.account ?? account.agentName : account.agentName
  }
}

/// A plan's windows as rings, the longest outside, with the agent's mark in the middle.
struct LimitRings: View {
  let figure: LimitFigure
  let size: CGFloat
  let width: CGFloat
  var left = false
  @Environment(\.inks) private var inks

  var body: some View {
    let windows = figure.limits.ringWindows
    ZStack {
      ForEach(Array(windows.prefix(2).enumerated()), id: \.offset) { index, window in
        let used = window.reached ? 100 : window.percent
        ShareRing(
          share: Double(left ? 100 - used : used) / 100, color: inks.ring(used),
          size: size - CGFloat(index) * (width + size * 0.045) * 2, width: width)
      }
      AgentIcon(agentId: figure.account.markAgentId, size: (size * 0.34).rounded())
    }
    .frame(width: size, height: size)
    .opacity(figure.signedOut ? 0.42 : 1)
    .accessibilityHidden(true)
  }
}

struct PercentText: View {
  let percent: Int
  var level: Int?
  var size: CGFloat = 34
  @Environment(\.inks) private var inks

  var body: some View {
    (Text(percent, format: .number) + Text(verbatim: "%").font(.system(size: size * 0.53, weight: .semibold)))
      .monospacedDigit()
      .cardText(.big, size: size, ink: inks.level(level ?? percent))
  }
}

/// One account, small: its rings, the number that decides and when it starts again.
struct LimitSmallCard: View {
  let figure: LimitFigure?
  var left = false
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    if let figure, let window = figure.tightest {
      CardCanvas(size: .small) {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .top) {
            LimitRings(figure: figure, size: 58, width: 5, left: left)
            Spacer(minLength: 0)
            if let tier = figure.account.badge { Text(verbatim: tier).cardText(.faint).lineLimit(1).padding(.top, 2) }
          }
          Spacer(minLength: 0)
          if figure.signedOut {
            Text("Sign in again").cardText(.name)
            Text(
              "\(figure.account.account ?? figure.account.agentName), read \(CardTime.since(window.limit.observedAt, now: now))"
            )
            .cardText(.small).lineLimit(1)
          } else if window.reached {
            Text("Used up").cardText(.name, ink: inks.level(100))
            back(window.limit).cardText(.small).lineLimit(1)
          } else {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
              PercentText(percent: left ? 100 - window.percent : window.percent, level: window.percent)
              (left ? Text("left, \(window.limit.spanName)") : Text(verbatim: window.limit.spanName))
                .cardText(.small).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(height: 36)
            if let at = window.limit.resetText(now: now) {
              Text("Resets \(at)").cardText(.small).lineLimit(1).padding(.top, 3)
            }
          }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .accessibilityElement(children: .combine)
    } else {
      NoLimitsCard(size: .small)
    }
  }

  private func back(_ limit: PlanLimit) -> Text {
    limit.resetText(now: now).map { Text("\(limit.spanName), back at \($0)") } ?? Text(verbatim: limit.spanName)
  }
}

struct NoLimitsCard: View {
  let size: CardSize

  var body: some View {
    CardCanvas(size: size) {
      EmptyCard(title: "No limits yet", line: "No agent on your computers has a plan.")
    }
  }
}

/// Every account at a glance, medium: a ring each and the number that decides.
struct LimitsMediumCard: View {
  let figures: [LimitFigure]
  var left = false
  @Environment(\.inks) private var inks

  var body: some View {
    let accounts = figures.map(\.account)
    CardCanvas(size: .medium) {
      HStack(spacing: 0) {
        ForEach(figures.prefix(4)) { figure in
          let used = figure.tightest.map { $0.reached ? 100 : $0.percent } ?? 0
          Link(destination: CardLink.usage(hostId: figure.account.hostId)) {
            VStack(spacing: 0) {
              LimitRings(figure: figure, size: 66, width: 5.5, left: left)
              Group {
                if figure.signedOut {
                  Text("Sign in")
                } else {
                  Text(verbatim: "\(left ? 100 - used : used)%").monospacedDigit()
                }
              }
              .cardText(.name, ink: figure.signedOut ? inks.second : inks.level(used))
              .padding(.top, 7)
              Text(verbatim: figure.account.workspace ?? figure.name(among: accounts)).cardText(.small, size: 12)
                .lineLimit(1).frame(maxWidth: 80)
            }
            .frame(maxWidth: .infinity)
          }
          .accessibilityElement(children: .combine)
        }
      }
      .padding(.horizontal, 9)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

/// A window as a bar: its name and when it starts again, how much of it is used.
struct LimitWindowBar: View {
  let window: CardWindow
  var left = false
  var short = false
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    let used = window.reached ? 100 : window.percent
    let shown = left ? 100 - used : used
    VStack(spacing: short ? 4 : 5) {
      HStack(spacing: 4) {
        name.lineLimit(1).minimumScaleFactor(0.85)
        Spacer(minLength: 0)
        Text(verbatim: "\(shown)%").fontWeight(.semibold).monospacedDigit().foregroundStyle(inks.level(used))
      }
      .font(.system(size: short ? 12.5 : 13))
      .foregroundStyle(inks.second)
      Capsule().fill(inks.track)
        .overlay(alignment: .leading) {
          GeometryReader { room in
            Capsule().fill(inks.ring(used)).frame(width: max(shown > 0 ? 5 : 0, room.size.width * Double(shown) / 100))
          }
        }
        .frame(height: 5)
    }
    .accessibilityElement(children: .combine)
  }

  private var name: Text {
    guard let at = window.limit.resetText(now: now) else { return Text(verbatim: window.limit.spanName) }
    return short ? Text(verbatim: "\(window.limit.spanName) · \(at)") : Text("\(window.limit.spanName) · resets \(at)")
  }
}

/// One account, medium: each window as a bar, and whether it lasts.
struct LimitMediumCard: View {
  let figure: LimitFigure
  var left = false
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    CardCanvas(size: .medium) {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
          AgentIcon(agentId: figure.account.markAgentId, size: 21)
          Text(verbatim: figure.account.agentName).cardText(.title).lineLimit(1)
          if let tier = figure.account.badge { Text(verbatim: tier).cardText(.faint) }
        }
        Spacer(minLength: 0)
        ForEach(Array(figure.limits.detailWindows.prefix(2).enumerated()), id: \.offset) { index, window in
          LimitWindowBar(window: window, left: left).padding(.top, index == 0 ? 0 : 12)
        }
        if let line { line.cardText(.caution).lineLimit(1).padding(.top, 12) }
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private var line: Text? {
    if figure.signedOut { return Text("Sign in again on your computer") }
    let ms = now.timeIntervalSince1970 * 1000
    let ends = figure.limits.detailWindows.compactMap { $0.limit.runsOut(now: ms) }.min()
    return ends.map { Text("At this pace it runs out \(PlanLimit.moment($0, now: now))") }
  }
}

/// Every account with its windows as bars.
struct LimitsLargeCard: View {
  let figures: [LimitFigure]
  var left = false
  @Environment(\.inks) private var inks
  @Environment(\.cardDate) private var now

  var body: some View {
    let accounts = figures.map(\.account)
    let shown = figures.prefix(4)
    let ms = now.timeIntervalSince1970 * 1000
    let early = figures.flatMap(\.limits.detailWindows).count { $0.reached || $0.limit.runsOut(now: ms) != nil }
    CardCanvas(size: .large) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Plan limits").cardText(.name, size: 19)
        (early > 0 ? Text("\(early) windows will run out early") : Text("All of them last until they reset"))
          .cardText(early > 0 ? .caution : .small, size: 13.5)
          .padding(.top, 2)
          .padding(.bottom, 9)
        ForEach(shown) { figure in
          VStack(spacing: 7) {
            HStack(spacing: 7) {
              AgentIcon(agentId: figure.account.markAgentId, size: 17)
              Text(verbatim: figure.name(among: accounts)).font(.system(size: 14.5, weight: .semibold)).tracking(-0.2)
                .foregroundStyle(inks.ink)
              if let tier = figure.account.badge { Text(verbatim: tier).cardText(.faint) }
              Spacer(minLength: 0)
              if figure.signedOut { Text("Sign in again").cardText(.caution) }
            }
            .lineLimit(1)
            HStack(spacing: 18) {
              ForEach(Array(figure.limits.detailWindows.prefix(2).enumerated()), id: \.offset) { _, window in
                LimitWindowBar(window: window, left: left, short: true)
              }
              if figure.limits.detailWindows.count == 1 { Color.clear.frame(height: 1) }
            }
            .opacity(figure.signedOut ? 0.5 : 1)
          }
          .frame(maxHeight: 74)
          .frame(maxHeight: .infinity)
          .overlay(alignment: .top) { Hairline() }
        }
        if shown.count < 4 { Spacer(minLength: 0) }
      }
      .padding(16)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

// MARK: Usage

extension Int {
  /// Tokens in short: "105M", "4.9B".
  var tokenParts: (number: String, unit: String) {
    let value = Double(self)
    let (scaled, unit): (Double, String) =
      value >= 1e9
      ? (value / 1e9, "B") : value >= 1e6 ? (value / 1e6, "M") : value >= 1e3 ? (value / 1e3, "K") : (value, "")
    let chosen = TokenUnitStore.shared.unit
    // Three digits and a decimal do not fit the small card, so those stay whole.
    if chosen == .kmb, scaled < 100 || scaled >= 1000 {
      // The same text as everywhere else, its letter apart.
      let text = chosen.text(value) { _ in "" }
      let letter = text.last.flatMap { $0.isLetter ? String($0) : nil } ?? ""
      return (String(text.dropLast(letter.count)), letter)
    }
    let number = scaled.formatted(.number.precision(.fractionLength(scaled < 10 && !unit.isEmpty ? 1 : 0)))
    return (number, unit)
  }
}

private func dollars(_ value: Double) -> String {
  value.formatted(.currency(code: "USD").precision(.fractionLength(value < 10 ? 2 : 0)))
}

/// Two weeks of tokens, a bar a day, split by agent.
struct SpendBars: View {
  let spend: UsageSnapshot.Spend
  let height: CGFloat
  @Environment(\.inks) private var inks

  var body: some View {
    let most = Double(max(1, spend.days.map { $0.reduce(0, +) }.max() ?? 1))
    HStack(alignment: .bottom, spacing: 4) {
      ForEach(Array(spend.days.enumerated()), id: \.offset) { _, day in
        let total = Double(day.reduce(0, +))
        VStack(spacing: 0) {
          ForEach(Array(day.enumerated().reversed()), id: \.offset) { index, tokens in
            Self.color(index, inks).frame(height: height * max(0, Double(tokens)) / most)
          }
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(3, height * total / most), alignment: .bottom)
        .background(total == 0 ? inks.track : .clear)
        .clipShape(
          UnevenRoundedRectangle(
            cornerRadii: .init(topLeading: 3, bottomLeading: 1.5, bottomTrailing: 1.5, topTrailing: 3)))
      }
    }
    .frame(height: height, alignment: .bottom)
    .accessibilityHidden(true)
  }

  static func color(_ index: Int, _ inks: CardInks) -> Color {
    inks.isWhite
      ? .white.opacity([1, 0.62, 0.4, 0.28, 0.2][min(index, 4)])
      : Palette.chartSeries[index % Palette.chartSeries.count]
  }
}

struct SpendSmallCard: View {
  let spend: UsageSnapshot.Spend

  var body: some View {
    let today = spend.today.tokenParts
    CardCanvas(size: .small) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Today").cardText(.state, size: 13.5)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          (Text(verbatim: today.number) + Text(verbatim: today.unit).font(.system(size: 18, weight: .semibold)))
            .monospacedDigit().cardText(.big).lineLimit(1).minimumScaleFactor(0.7)
          Text("tokens").cardText(.small)
        }
        .frame(height: 36)
        .padding(.top, 1)
        if let cost = spend.todayCost { Text("Est. \(dollars(cost))").cardText(.small) }
        Spacer(minLength: 0)
        SpendBars(spend: spend, height: 50)
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .accessibilityElement(children: .combine)
  }
}

struct SpendMediumCard: View {
  let spend: UsageSnapshot.Spend
  @Environment(\.inks) private var inks

  var body: some View {
    let today = spend.today.tokenParts
    let month = spend.month.tokenParts
    CardCanvas(size: .medium) {
      HStack(spacing: 20) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Today").cardText(.state, size: 13.5)
          (Text(verbatim: today.number) + Text(verbatim: today.unit).font(.system(size: 18, weight: .semibold)))
            .monospacedDigit().cardText(.big).lineLimit(1).frame(height: 36).padding(.top, 1)
          if let cost = spend.todayCost { Text("Est. \(dollars(cost))").cardText(.small) }
          Spacer(minLength: 0)
          Text("30 days").cardText(.small)
          Text(verbatim: "\(month.number)\(month.unit)" + (spend.monthCost.map { " · \(dollars($0))" } ?? ""))
            .monospacedDigit().cardText(.title).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(width: 116, alignment: .leading)
        VStack(alignment: .leading, spacing: 10) {
          Spacer(minLength: 0)
          SpendBars(spend: spend, height: 96)
          HStack(spacing: 9) {
            ForEach(Array(spend.agents.prefix(3).enumerated()), id: \.offset) { index, name in
              HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(SpendBars.color(index, inks)).frame(width: 7, height: 7)
                Text(verbatim: name).lineLimit(1)
              }
            }
          }
          .font(.system(size: 12))
          .foregroundStyle(inks.second)
        }
        .frame(maxWidth: .infinity)
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .accessibilityElement(children: .combine)
  }
}

// MARK: Overview

/// All of Kettu on one card: what needs the user beside how much of each plan is left.
struct OverviewMediumCard: View {
  let snapshot: SessionsSnapshot
  let figures: [LimitFigure]
  @Environment(\.inks) private var inks

  var body: some View {
    CardCanvas(size: .medium) {
      HStack(spacing: 16) {
        Link(destination: snapshot.rows.first?.url ?? CardLink.home) {
          VStack(alignment: .leading, spacing: 0) {
            if snapshot.needs + snapshot.running == 0 {
              Image(icon: .checkCircle).font(.system(size: 36, weight: .medium)).foregroundStyle(inks.done)
              Spacer(minLength: 0)
              Text("All clear").cardText(.name)
              (snapshot.finishedToday.map { Text("\($0) finished today") } ?? Text("Nothing is running"))
                .cardText(.small)
            } else {
              MarkStack(
                rows: snapshot.rows.filter { $0.waits == (snapshot.needs > 0) },
                count: snapshot.needs > 0 ? snapshot.needs : snapshot.running)
              Spacer(minLength: 0)
              NeedNumber(snapshot: snapshot)
            }
          }
          .frame(width: 148, alignment: .leading)
          .frame(maxHeight: .infinity)
        }
        Grid(horizontalSpacing: 0, verticalSpacing: 9) {
          ForEach(0..<2, id: \.self) { line in
            GridRow {
              ForEach(0..<2, id: \.self) { column in
                let index = line * 2 + column
                if index < figures.count {
                  LimitMini(figure: figures[index], size: 48, below: true).frame(maxWidth: .infinity)
                } else if figures.count > line * 2 {
                  Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                }
              }
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .padding(.horizontal, 15)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

struct LimitMini: View {
  let figure: LimitFigure
  let size: CGFloat
  var below = false
  @Environment(\.inks) private var inks

  var body: some View {
    let used = figure.tightest.map { $0.reached ? 100 : $0.percent } ?? 0
    let layout = below ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 5))
    Link(destination: CardLink.usage(hostId: figure.account.hostId)) {
      layout {
        LimitRings(figure: figure, size: size, width: size * 0.092)
        Text(verbatim: "\(used)%").font(.system(size: below ? 13 : 14, weight: .semibold)).monospacedDigit()
          .foregroundStyle(figure.signedOut ? inks.third : inks.level(used))
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("\(figure.account.agentName), \(used)% used"))
  }
}

struct OverviewLargeCard: View {
  let snapshot: SessionsSnapshot
  let figures: [LimitFigure]
  @Environment(\.inks) private var inks

  var body: some View {
    CardCanvas(size: .large) {
      VStack(alignment: .leading, spacing: 0) {
        if let request = snapshot.rows.first(where: \.waits) {
          RequestBox(row: request, count: snapshot.needs, caution: false).padding(.horizontal, -3).padding(.top, -3)
        } else {
          HStack(spacing: 8) {
            (snapshot.running > 0 ? Text("\(snapshot.running) working") : Text("All clear")).cardText(.name, size: 19)
            Spacer(minLength: 0)
            PlusLink(url: CardLink.newSession)
          }
          .frame(height: 22)
          VStack(spacing: 0) {
            ForEach((snapshot.rows + (snapshot.recent ?? [])).prefix(3)) { CardSessionRow(row: $0, height: 36) }
          }
          .padding(.top, 5)
        }
        Spacer(minLength: 6)
        let bots = BotCard.ordered(snapshot.bots ?? [])
        if bots.isEmpty {
          ProjectsStrip(projects: ProjectCard.ordered(snapshot.projects ?? []))
        } else {
          BotTiles(bots: bots)
        }
        Spacer(minLength: 6)
        HStack(spacing: 0) {
          ForEach(figures.prefix(4)) { LimitMini(figure: $0, size: 32).frame(maxWidth: .infinity) }
        }
        .frame(height: 34)
      }
      .padding(16)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

/// Two projects a line, where the Bots would be for someone without one.
private struct ProjectsStrip: View {
  let projects: [ProjectCard]

  var body: some View {
    ProjectsCard(projects: projects, size: .medium).padding(-14).frame(height: 142)
  }
}
