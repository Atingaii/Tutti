import AppIntents
import KettuKit
import SwiftUI
import WidgetKit

/// One moment of a widget: what the app last wrote, and what the widget was told to show.
nonisolated struct GlanceEntry: TimelineEntry {
  let date: Date
  var sessions: SessionsSnapshot?
  var usage: UsageSnapshot?
  /// The Bot, project, source or account picked, by its id; nil shows what matters most.
  var choice: String?
  var window: WidgetWindowSelection?
  var left = false
  /// Written, but the phone is locked and it cannot be read.
  var locked = false

  var relevance: TimelineEntryRelevance? {
    guard let sessions else { return nil }
    return TimelineEntryRelevance(score: sessions.needs > 0 ? 100 : sessions.running > 0 ? 20 : 1)
  }

  static func preview(_ date: Date = .now) -> GlanceEntry {
    GlanceEntry(date: date, sessions: .sample(now: date), usage: .sample(now: date))
  }

  /// The times on a card move on for an hour, closely at first; the app's next write starts over.
  func timeline() -> Timeline<GlanceEntry> {
    let entries = [0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60].map { minutes in
      GlanceEntry(
        date: date.addingTimeInterval(minutes * 60), sessions: sessions, usage: usage, choice: choice, window: window,
        left: left, locked: locked)
    }
    return Timeline(entries: entries, policy: .atEnd)
  }
}

/// The provider of every widget over what the app wrote: they differ in what their intent picks.
nonisolated struct GlanceProvider<Intent: WidgetConfigurationIntent & GlanceIntent>: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> GlanceEntry { .preview() }

  func snapshot(for configuration: Intent, in context: Context) async -> GlanceEntry {
    let entry = await read(configuration)
    // The gallery shows a full card to someone who has not used the app yet.
    return context.isPreview && !entry.locked && entry.sessions?.rows.isEmpty != false ? .preview() : entry
  }

  func timeline(for configuration: Intent, in context: Context) async -> Timeline<GlanceEntry> {
    let entry = await read(configuration)
    guard Intent.followsLimits else { return entry.timeline() }
    // A limit's number goes back to zero the moment it resets.
    let resets = (entry.usage?.accounts ?? []).flatMap(\.allLimits).compactMap(\.resetsAt)
      .map { Date(timeIntervalSince1970: $0 / 1000) }.filter { $0 > entry.date }
    let moments = [entry.date] + Set(resets).sorted().prefix(8)
    return Timeline(
      entries: moments.map {
        GlanceEntry(
          date: $0, sessions: entry.sessions, usage: entry.usage, choice: entry.choice, window: entry.window,
          left: entry.left, locked: entry.locked)
      }, policy: .after(moments.last!.addingTimeInterval(3600)))
  }

  private func read(_ configuration: Intent) async -> GlanceEntry {
    let sessions = Glance.sessions()
    var entry = GlanceEntry(
      date: .now, sessions: sessions, usage: Glance.usage(), locked: sessions == nil && Glance.isLocked)
    await configuration.apply(to: &entry)
    return entry
  }
}

nonisolated protocol GlanceIntent {
  static var followsLimits: Bool { get }
  func apply(to entry: inout GlanceEntry) async
}

nonisolated extension GlanceIntent {
  static var followsLimits: Bool { false }
}

/// Gives a card its colors, its faces and its moment, and the ground behind it.
struct CardRoot<Content: View, Ground: View>: View {
  let date: Date
  @ViewBuilder var content: Content
  @ViewBuilder var ground: Ground
  @Environment(\.widgetRenderingMode) private var mode
  @Environment(\.showsWidgetContainerBackground) private var showsGround
  @Environment(\.widgetFamily) private var family

  var body: some View {
    content
      .background {
        // StandBy takes the ground away; a card that is its color keeps it.
        if !showsGround, mode == .fullColor, isHome {
          ground.clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
        }
      }
      .environment(\.faces, .open())
      .containerBackground(for: .widget) { ground.environment(\.faces, .open()) }
      .environment(\.inks, CardInks(kind: mode == .fullColor ? .plain : .white))
      .environment(\.cardDate, date)
  }

  private var isHome: Bool {
    switch family {
    case .accessoryCircular, .accessoryRectangular, .accessoryInline: false
    default: true
    }
  }
}

struct CardPaper: View {
  var body: some View { Color(light: 0xFFFFFF, dark: 0x1C1C1E) }
}

/// What a widget shows before there is anything to show.
struct NothingYet: View {
  let entry: GlanceEntry

  var body: some View {
    if entry.locked {
      EmptyCard(title: "Locked", line: "Unlock to see your sessions.")
    } else {
      EmptyCard(title: "Open Tutti", line: "Connect a computer to begin.")
    }
  }
}

// MARK: Bot

struct BotWidgetIntent: WidgetConfigurationIntent, GlanceIntent {
  static let title: LocalizedStringResource = "Bot"
  static let description = IntentDescription("One Bot, and what it is doing")

  @Parameter(title: "Bot", description: "Whoever needs me first when none is picked.") var bot: BotChoice?

  init() {}

  func apply(to entry: inout GlanceEntry) async { entry.choice = bot?.id }
}

struct BotWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "bot", intent: BotWidgetIntent.self, provider: GlanceProvider<BotWidgetIntent>()) {
      BotWidgetView(entry: $0)
    }
    .configurationDisplayName("Bot")
    .description("A Bot and what it is doing. Tap it to talk to it.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline,
    ])
    .contentMarginsDisabled()
  }
}

struct BotWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.redactionReasons) private var redaction

  private var bot: BotCard? {
    let bots = entry.sessions?.bots ?? []
    if let choice = entry.choice { return bots.first { $0.id == choice } }
    return BotCard.ordered(bots).first
  }

  var body: some View {
    CardRoot(date: entry.date) {
      if let bot {
        card(bot).widgetURL(bot.url)
      } else {
        switch family {
        case .accessoryCircular: Image(icon: .bot).font(.system(size: 28))
        case .accessoryRectangular, .accessoryInline: Text("No Bots yet")
        default:
          if entry.sessions == nil {
            NothingYet(entry: entry)
          } else {
            EmptyCard(title: "No Bots yet", line: "Make one in Tutti to see it here.")
          }
        }
      }
    } ground: {
      switch family {
      case .accessoryCircular: AccessoryWidgetBackground()
      case .accessoryRectangular, .accessoryInline: Color.clear
      default: if let bot { BotGround(bot: bot) } else { CardPaper() }
      }
    }
  }

  @ViewBuilder private func card(_ bot: BotCard) -> some View {
    let hidden = redaction.contains(.privacy) || (entry.sessions?.hidesDetails == true && isAccessory)
    switch family {
    case .systemMedium: BotMediumCard(bot: hidden ? bot.withoutDetails : bot)
    case .systemLarge: BotLargeCard(bot: hidden ? bot.withoutDetails : bot)
    case .accessoryCircular: BotRound(bot: bot)
    case .accessoryRectangular: BotLines(bot: hidden ? bot.withoutDetails : bot)
    case .accessoryInline: BotInline(bot: bot)
    default: BotSmallCard(bot: hidden ? bot.withoutDetails : bot)
    }
  }

  private var isAccessory: Bool {
    switch family {
    case .accessoryCircular, .accessoryRectangular, .accessoryInline: true
    default: false
    }
  }
}

extension BotCard {
  /// Who and how, without what about.
  var withoutDetails: BotCard {
    var bot = self
    bot.line = nil
    bot.said = nil
    bot.jobs = []
    return bot
  }
}

private struct BotInline: View {
  let bot: BotCard
  @Environment(\.faces) private var faces

  var body: some View {
    Label {
      switch bot.state {
      case .needsYou: Text("\(bot.name) needs you")
      case .done: Text("\(bot.name) is done")
      case .stopped: Text("\(bot.name) stopped")
      case .working: Text("\(bot.name) is working")
      default: Text(verbatim: bot.name)
      }
    } icon: {
      if let face = faces.image(bot.id, bot.mood, white: true, points: 22) {
        Image(uiImage: face)
      } else {
        Image(icon: .bot)
      }
    }
  }
}

struct BotsWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "bots", intent: PlainIntent.self, provider: GlanceProvider<PlainIntent>()) {
      BotsWidgetView(entry: $0)
    }
    .configurationDisplayName("Bots")
    .description("Your Bots side by side, whoever needs you first.")
    .supportedFamilies([.systemMedium, .systemLarge])
    .contentMarginsDisabled()
  }
}

/// A widget with nothing to choose.
struct PlainIntent: WidgetConfigurationIntent, GlanceIntent {
  static let title: LocalizedStringResource = "Tutti"
  static let isDiscoverable = false

  init() {}

  func apply(to entry: inout GlanceEntry) async {}
}

private struct BotsWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    let bots = BotCard.ordered(entry.sessions?.bots ?? [])
    CardRoot(date: entry.date) {
      if entry.sessions == nil {
        NothingYet(entry: entry)
      } else if bots.isEmpty {
        EmptyCard(title: "No Bots yet", line: "Make one in Tutti to see it here.")
      } else if family == .systemLarge {
        BotsLargeCard(bots: bots)
      } else {
        BotsMediumCard(bots: bots)
      }
    } ground: {
      CardPaper()
    }
  }
}

// MARK: Project

struct ProjectWidgetIntent: WidgetConfigurationIntent, GlanceIntent {
  static let title: LocalizedStringResource = "Project"
  static let description = IntentDescription("One project's sessions")

  @Parameter(title: "Project", description: "The busiest one when none is picked.") var project: ProjectChoice?

  init() {}

  func apply(to entry: inout GlanceEntry) async { entry.choice = project?.id }
}

struct ProjectWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: "project", intent: ProjectWidgetIntent.self, provider: GlanceProvider<ProjectWidgetIntent>()
    ) {
      ProjectWidgetView(entry: $0)
    }
    .configurationDisplayName("Project")
    .description("One project's sessions: what waits, what runs and what is ready to read.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    .contentMarginsDisabled()
  }
}

private struct ProjectWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    let projects = entry.sessions?.projects ?? []
    let project =
      entry.choice.map { choice in projects.first { $0.id == choice } } ?? ProjectCard.ordered(projects).first
    CardRoot(date: entry.date) {
      if let project {
        Group {
          switch family {
          case .systemMedium: ProjectMediumCard(project: project)
          case .systemLarge: ProjectLargeCard(project: project)
          case .accessoryCircular: ProjectRound(project: project)
          case .accessoryRectangular: ProjectLines(project: project)
          default: ProjectSmallCard(project: project)
          }
        }
        .widgetURL(project.url)
      } else {
        switch family {
        case .accessoryCircular: Image(icon: .folder).font(.system(size: 28))
        case .accessoryRectangular: Text("No projects yet")
        default:
          if entry.sessions == nil {
            NothingYet(entry: entry)
          } else {
            EmptyCard(title: "No projects yet", line: "Add a folder in Tutti to see it here.")
          }
        }
      }
    } ground: {
      switch family {
      case .accessoryCircular: AccessoryWidgetBackground()
      case .accessoryRectangular: Color.clear
      default: CardPaper()
      }
    }
  }
}

struct ProjectsWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "projects", intent: PlainIntent.self, provider: GlanceProvider<PlainIntent>()) {
      ProjectsWidgetView(entry: $0)
    }
    .configurationDisplayName("Projects")
    .description("Your busiest projects and how each is going.")
    .supportedFamilies([.systemMedium, .systemLarge])
    .contentMarginsDisabled()
  }
}

private struct ProjectsWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    let projects = ProjectCard.ordered(entry.sessions?.projects ?? [])
    CardRoot(date: entry.date) {
      if entry.sessions == nil {
        NothingYet(entry: entry)
      } else if projects.isEmpty {
        EmptyCard(title: "No projects yet", line: "Add a folder in Tutti to see it here.")
      } else {
        ProjectsCard(projects: projects, size: family == .systemLarge ? .large : .medium)
      }
    } ground: {
      CardPaper()
    }
  }
}

// MARK: Sessions

struct SessionsWidgetIntent: WidgetConfigurationIntent, GlanceIntent {
  static let title: LocalizedStringResource = "Sessions"
  static let description = IntentDescription("What needs you, then what is working")

  @Parameter(title: "From", description: "Everything when none is picked.") var host: SessionHostFilter?

  init() {}

  func apply(to entry: inout GlanceEntry) async {
    entry.choice = host?.hostId
    if let host { entry.sessions = entry.sessions.map(host.narrow) }
  }
}

struct SessionsWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: "sessions", intent: SessionsWidgetIntent.self, provider: GlanceProvider<SessionsWidgetIntent>()
    ) {
      SessionsWidgetView(entry: $0)
    }
    .configurationDisplayName("Sessions")
    .description("What needs you, then what is working.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline,
    ])
    .contentMarginsDisabled()
  }
}

private struct SessionsWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.redactionReasons) private var redaction

  var body: some View {
    CardRoot(date: entry.date) {
      if let snapshot = entry.sessions {
        card(snapshot).widgetURL(snapshot.rows.first?.url ?? CardLink.home)
      } else {
        switch family {
        case .accessoryCircular: Image(icon: .sessions).font(.system(size: 26))
        case .accessoryRectangular, .accessoryInline: Text("Open Tutti")
        default: NothingYet(entry: entry)
        }
      }
    } ground: {
      switch family {
      case .accessoryCircular: AccessoryWidgetBackground()
      case .accessoryRectangular, .accessoryInline: Color.clear
      default: CardPaper()
      }
    }
  }

  @ViewBuilder private func card(_ snapshot: SessionsSnapshot) -> some View {
    let hidden = redaction.contains(.privacy)
    switch family {
    case .accessoryCircular: NeedRound(snapshot: snapshot)
    case .accessoryRectangular:
      if snapshot.needs > 0, hidden || snapshot.hidesDetails == true {
        HiddenLines(needs: snapshot.needs)
      } else {
        SessionLines(snapshot: snapshot)
      }
    case .accessoryInline:
      Label {
        if snapshot.needs > 0 {
          Text("\(snapshot.needs) need you")
        } else if snapshot.running > 0 {
          Text("\(snapshot.running) working")
        } else {
          Text("All clear")
        }
      } icon: {
        Image(icon: snapshot.needs > 0 ? .hand : .checkCircle)
      }
    case .systemMedium:
      if hidden, snapshot.needs > 0 {
        HiddenCard(needs: snapshot.needs)
      } else if let host = entry.choice, let since = snapshot.offline?[host] {
        OfflineCard(
          name: snapshot.hostNames?[host] ?? "", since: since, rows: snapshot.rows + (snapshot.recent ?? []))
      } else {
        SessionsMediumCard(snapshot: snapshot)
      }
    case .systemLarge:
      if hidden, snapshot.needs > 0 { HiddenCard(needs: snapshot.needs) } else { SessionsLargeCard(snapshot: snapshot) }
    default: SessionsSmallCard(snapshot: snapshot)
    }
  }
}

// MARK: Plan limits and use

struct PlanLimitsIntent: WidgetConfigurationIntent, GlanceIntent {
  static let title: LocalizedStringResource = "Plan limits"
  static let description = IntentDescription("How much of each plan is used")
  static let followsLimits = true

  @Parameter(title: "Account") var account: LimitAccount?
  @Parameter(title: "Window", optionsProvider: LimitWindowOptionsProvider()) var window: LimitWindowChoice?
  @Parameter(title: "Show", default: .used) var metric: LimitMetricMode

  init() {}

  func apply(to entry: inout GlanceEntry) async {
    entry.choice = account?.id
    entry.window = window.flatMap { WidgetWindowSelection(id: $0.id) }
    entry.left = metric == .remaining
  }
}

struct PlanLimitsWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: "plan-limits", intent: PlanLimitsIntent.self, provider: GlanceProvider<PlanLimitsIntent>()
    ) {
      PlanLimitsWidgetView(entry: $0)
    }
    .configurationDisplayName("Plan limits")
    .description("How much of each plan is used, and when it starts again.")
    .supportedFamilies([
      .systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline,
    ])
    .contentMarginsDisabled()
  }
}

private struct PlanLimitsWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    let accounts = (entry.usage ?? UsageSnapshot()).leading(entry.choice, now: entry.date)
    let figures = accounts.map {
      LimitFigure($0, window: $0.key == accounts.first?.key ? entry.window : nil, now: entry.date)
    }
    CardRoot(date: entry.date) {
      Group {
        if let first = figures.first {
          switch family {
          case .systemMedium:
            if entry.choice != nil || figures.count == 1 {
              LimitMediumCard(figure: first, left: entry.left)
            } else {
              LimitsMediumCard(figures: figures, left: entry.left)
            }
          case .systemLarge: LimitsLargeCard(figures: figures, left: entry.left)
          case .accessoryCircular: LimitDial(figure: first, left: entry.left)
          case .accessoryRectangular: LimitLines(figure: first, left: entry.left)
          case .accessoryInline: LimitInline(figure: first, left: entry.left)
          default: LimitSmallCard(figure: first, left: entry.left)
          }
        } else {
          switch family {
          case .accessoryCircular: Image(icon: .usage).font(.system(size: 26))
          case .accessoryRectangular, .accessoryInline: Text("No limits yet")
          default: EmptyCard(title: "No limits yet", line: "No agent on your computers has a plan.")
          }
        }
      }
      .widgetURL(CardLink.usage(hostId: figures.first?.account.hostId))
    } ground: {
      switch family {
      case .accessoryCircular, .accessoryRectangular, .accessoryInline: Color.clear
      default: CardPaper()
      }
    }
  }
}

private struct LimitInline: View {
  let figure: LimitFigure
  let left: Bool
  @Environment(\.cardDate) private var now

  var body: some View {
    let used = figure.tightest.map { $0.reached ? 100 : $0.percent } ?? 0
    if let window = figure.tightest, window.reached, let at = window.limit.resetText(now: now) {
      Text("\(figure.account.agentName) back at \(at)")
    } else if left {
      Text("\(figure.account.agentName) \(100 - used)% left")
    } else {
      Text("\(figure.account.agentName) \(used)% used")
    }
  }
}

struct UsageWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: "usage", intent: PlainIntent.self, provider: GlanceProvider<PlainIntent>()) {
      UsageWidgetView(entry: $0)
    }
    .configurationDisplayName("Usage")
    .description("The tokens you used today and over two weeks.")
    .supportedFamilies([.systemSmall, .systemMedium])
    .contentMarginsDisabled()
  }
}

private struct UsageWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family

  var body: some View {
    CardRoot(date: entry.date) {
      Group {
        if let spend = entry.usage?.spend {
          if family == .systemMedium { SpendMediumCard(spend: spend) } else { SpendSmallCard(spend: spend) }
        } else {
          EmptyCard(title: "No usage yet", line: "Open Tutti to read it from your computers.")
        }
      }
      .widgetURL(CardLink.usage(hostId: nil))
    } ground: {
      CardPaper()
    }
  }
}

// MARK: Overview

struct OverviewWidgetIntent: WidgetConfigurationIntent, GlanceIntent {
  static let title: LocalizedStringResource = "Overview"
  static let description = IntentDescription("What needs you beside how much of each plan is used")

  @Parameter(title: "From", description: "Everything when none is picked.") var host: SessionHostFilter?

  init() {}

  func apply(to entry: inout GlanceEntry) async {
    if let host {
      let all = entry.sessions
      entry.sessions = all.map(host.narrow)
      if host.hostId == nil {
        entry.sessions?.bots = all?.bots
        entry.sessions?.projects = all?.projects
      }
    }
  }
}

struct OverviewWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: "overview", intent: OverviewWidgetIntent.self, provider: GlanceProvider<OverviewWidgetIntent>()
    ) {
      OverviewWidgetView(entry: $0)
    }
    .configurationDisplayName("Overview")
    .description("What needs you, your Bots and your plan limits on one card.")
    .supportedFamilies([.systemMedium, .systemLarge])
    .contentMarginsDisabled()
  }
}

private struct OverviewWidgetView: View {
  let entry: GlanceEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.redactionReasons) private var redaction

  var body: some View {
    let figures = (entry.usage ?? UsageSnapshot()).leading(nil, now: entry.date).map {
      LimitFigure($0, now: entry.date)
    }
    CardRoot(date: entry.date) {
      if let snapshot = entry.sessions {
        if redaction.contains(.privacy), snapshot.needs > 0 {
          HiddenCard(needs: snapshot.needs)
        } else if family == .systemLarge {
          OverviewLargeCard(snapshot: snapshot, figures: figures)
        } else {
          OverviewMediumCard(snapshot: snapshot, figures: figures)
        }
      } else {
        NothingYet(entry: entry)
      }
    } ground: {
      CardPaper()
    }
  }
}

// MARK: New session

/// A round Lock Screen button that starts a session.
struct NewSessionWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: "new-session", intent: ProjectWidgetIntent.self, provider: GlanceProvider<ProjectWidgetIntent>()
    ) { entry in
      let project = entry.choice.flatMap { choice in entry.sessions?.projects?.first { $0.id == choice } }
      CardRoot(date: entry.date) {
        NewRound().widgetURL(project?.newSessionURL ?? CardLink.newSession)
      } ground: {
        AccessoryWidgetBackground()
      }
    }
    .configurationDisplayName("New session")
    .description("Start a session in a project.")
    .supportedFamilies([.accessoryCircular])
  }
}
