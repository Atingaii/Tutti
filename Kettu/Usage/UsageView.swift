import KettuKit
import SwiftUI

/// Usage of the computers the tabs' filter shows, added up from what each one returns: today's
/// tokens and the fullest week, the plan limits, then the range and the filters over the figures,
/// the trend, the breakdown, the hours of the day and every day of the year.
struct UsageView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked
  @State private var model = UsagePageModel()
  @State private var position = ScrollPosition(edge: .top)
  @State private var spending: ResetRequest?
  /// What the last spent reset did, shown a few seconds over the tab bar.
  @State private var notice: String?
  /// The one computer a pushed page shows; nil follows the tabs' filter.
  private let hostId: String?
  private let pushed: Bool

  init(hostId: String? = nil, pushed: Bool = false) {
    self.hostId = hostId
    self.pushed = pushed
  }

  private var hosts: [HostModel] {
    if pushed { return hostId.flatMap(app.host).map { [$0] } ?? app.hosts }
    return app.hostFilter.flatMap(app.host).map { [$0] } ?? app.hosts
  }

  private var live: [HostModel] { hosts.filter { $0.state.isConnected } }

  /// True when shown as the Usage tab root (with floating tab bar chrome) rather than pushed or split.
  private var ownBar: Bool { !pushed && !inSplitLayout }

  var body: some View {
    let hosts = hosts
    let names = UsageNames(hosts: hosts)
    ScrollView {
      // 改为懒加载容器，避免首次切入 Usage Tab 同步构造全部图表与热力图造成首帧冻结。
      LazyVStack(alignment: .leading, spacing: 0) {
        if !pushed, inSplitLayout, !splitSidebarDocked {
          HostFilterChips().padding(.horizontal, 20).padding(.top, 8)
        }
        if hosts.isEmpty {
          ContentUnavailableView(
            "No computer yet", image: .computer,
            description: Text("Usage shows here once a computer is added.")
          )
          .padding(.top, 60)
        } else {
          content(hosts, names: names)
        }
      }
      .frame(maxWidth: inSplitLayout ? 820 : .infinity, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .contentMargins(.bottom, ownBar ? 32 : 24, for: .scrollContent)
    .scrollPosition($position)
    .listGround()
    .modifier(
      UsageBars(
        pushed: pushed, host: pushed && hosts.count == 1 ? hosts.first : nil,
        busy: model.readingLimits || model.syncing,
        canRefresh: !live.isEmpty
      ) {
        Task { await model.refresh(live) }
      }
    )
    .overlay(alignment: .bottom) {
      if let notice {
        ToastPill(icon: .check, text: Text(verbatim: notice))
          .padding(.bottom, 90)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .task(id: notice) {
            AccessibilityNotification.Announcement(notice).post()
            try? await Task.sleep(for: .seconds(4))
            withAnimation { self.notice = nil }
          }
      }
    }
    .task(id: hosts.map { "\($0.id)/\($0.state.isConnected)" }) { await model.open(hosts) }
    #if DEBUG
      .task { await stage() }
    #endif
    .onChange(of: model.range) { reload() }
    .onChange(of: model.scope) { reload() }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      // Today, and the heatmap that ends on it, move on.
      reload()
    }
    .sheet(isPresented: $model.choosingRange) {
      UsageRangeSheet(model: model)
    }
    .sheet(isPresented: $model.filtering) {
      UsageFilterSheet(model: model, hosts: hosts, names: names)
    }
    .sheet(item: $spending) { request in
      UsageResetSheet(card: request.card, title: request.title) { message in
        withAnimation { notice = message }
      }
    }
  }

  private func reload() {
    model.load(hosts)
  }

  #if DEBUG
    /// Sets the gallery's page up as a frame shows it, once its computers have answered.
    private func stage() async {
      guard UsageGallery.isOn, let stage = UsageGallery.stage else { return }
      try? await Task.sleep(for: .seconds(2.5))
      let cards = PlanCard.cards(app.hosts, readings: app.planReadings).cards
      switch stage {
      case "scrolled": withAnimation { position.scrollTo(y: 560) }
      case "charts": withAnimation { position.scrollTo(y: 1095) }
      case "range": model.choosingRange = true
      case "filters": model.filtering = true
      case "spend":
        if let card = cards.first(where: { $0.resets?.spendable == true }) {
          spending = ResetRequest(card: card, title: PlanCard.title(card, among: cards))
        }
      case "account", "reset", "reset-failed", "reset-done":
        let harness = stage == "account" ? "claude-code" : "codex"
        if let card = cards.first(where: { $0.agentId == harness }) {
          app.open(.planLimits(hostId: card.hostId, card: card.id))
        }
      default: break
      }
    }
  #endif

  @ViewBuilder private func content(_ hosts: [HostModel], names: UsageNames) -> some View {
    let shownPage = model.displayPage(for: hosts)
    let shownStatus = model.displayStatus(for: hosts)
    let shownError = model.displayError(for: hosts)
    let shownLoading = model.displayLoading(for: hosts)
    let shownUsed = model.displayUsed(for: hosts)
    let scopeId = hosts.map(\.id).joined(separator: "|")
    let cards = PlanCard.cards(hosts, readings: app.planReadings, used: shownUsed, reads: model.limitReads)
    UsageHello(model: model, hosts: hosts, cards: cards.cards)
    ForEach(hosts.filter { !$0.state.isConnected }) { host in
      UsageHostLine(
        host: host,
        text: UsagePageModel.saved[host.id].map {
          Text("is offline · as read \(UsageFormat.readAt($0.readAt.timeIntervalSince1970 * 1000))")
        } ?? Text("is offline · its usage shows once it is back"))
    }
    ForEach(hosts.filter { $0.state.isConnected && model.late.contains($0.id) }) { host in
      UsageHostLine(host: host, text: Text("has not answered yet"))
    }
    notices(hosts, names: names, page: shownPage, status: shownStatus, error: shownError)
    PlanLimitsSection(cards: cards.cards, unreported: cards.unreported) { card in
      spending = ResetRequest(card: card, title: PlanCard.title(card, among: cards.cards))
    }
    if shownPage != nil || !live.isEmpty {
      UsageRangeRow(model: model, page: shownPage)
        .padding(.horizontal, 16)
        .padding(.top, 22)
      UsageFilterLine(model: model, names: names, status: shownStatus)
        .padding(.horizontal, 20)
        .padding(.top, 10)
      if let page = shownPage {
        dashboard(page, names: names, status: shownStatus, scopeId: scopeId)
      } else if shownLoading {
        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
      }
      UsageFooter(model: model, page: shownPage)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }
  }

  @ViewBuilder private func notices(
    _ hosts: [HostModel], names: UsageNames, page: UsagePage?, status: UsageStatus?, error: String?
  ) -> some View {
    if let status, status.unavailable {
      UsageNotice(
        text: Text(
          "The usage database on \(names.place) can't be read. Restart Kettu there; if it still can't, report the problem."
        ))
    } else if let error {
      UsageNotice(
        text: page == nil
          ? Text("The usage could not be read: \(error)")
          : Text("The usage could not be read. The figures below are the last ones read."),
        action: ("Try again", { reload() }))
    }
    if let scanning = status?.scanning, scanning.bytes > 0 {
      UsageImporting(progress: scanning, logs: status?.logs ?? [], names: names)
    }
  }

  @ViewBuilder private func dashboard(
    _ page: UsagePage, names: UsageNames, status: UsageStatus?, scopeId: String
  ) -> some View {
    let days = page.days(agent: model.agent)
    if page.summary.days.isEmpty && page.summary.first == nil {
      UsageEmpty(names: names, fromComputer: status?.fromComputer == true)
    } else {
      Group {
        OverviewCard(model: model, page: page, days: days)
        TrendCard(model: model, page: page, days: days, names: names, scopeId: scopeId)
        BreakdownCard(model: model, page: page, names: names, scopeId: scopeId)
        TimeOfDayCard(model: model, page: page, scopeId: scopeId)
        HeatmapCard(model: model, page: page, days: days)
      }
      .padding(.horizontal, 16)
      .padding(.top, 12)
    }
  }
}

/// A reset credit to spend, from a card.
struct ResetRequest: Identifiable {
  let id = UUID()
  let card: PlanCard
  let title: String
}

/// The page's bars: the tabs' own top bar on the tab's root, with Refresh before search; a
/// navigation bar with the computer under the title when pushed, and on iPad.
private struct UsageBars: ViewModifier {
  let pushed: Bool
  let host: HostModel?
  /// Reading the limits or syncing the logs.
  let busy: Bool
  let canRefresh: Bool
  let refresh: () -> Void
  @Environment(AppModel.self) private var app
  @Environment(\.inSplitLayout) private var inSplitLayout
  @Environment(\.splitSidebarDocked) private var splitSidebarDocked

  func body(content: Content) -> some View {
    if pushed {
      content
        .kettuNavigationTitle(Text("Usage"), subtitle: host?.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { barButton } }
    } else if inSplitLayout {
      content
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          AccountToolbarItem()
          ToolbarItem(placement: .topBarTrailing) { barButton }
          if !splitSidebarDocked {
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                app.open(.search)
              } label: {
                Image(icon: .search)
              }
              .accessibilityLabel("Search")
            }
          }
        }
    } else {
      content.tabTopBar {
        GlassButton(action: refresh) { face }
          .disabled(busy || !canRefresh)
          .accessibilityLabel("Refresh")
          .accessibilityHint("Reads the plan limits again and syncs the agents' logs")
      }
    }
  }

  private var barButton: some View {
    Button(action: refresh) { face }
      .disabled(busy || !canRefresh)
      .accessibilityLabel("Refresh")
      .accessibilityHint("Reads the plan limits again and syncs the agents' logs")
  }

  @ViewBuilder private var face: some View {
    if busy {
      ProgressView().controlSize(.small)
    } else {
      Image(icon: .refresh).font(Typography.icon(20))
    }
  }
}

/// The names of what the computers shown report: an agent's is the first computer's that has it.
struct UsageNames {
  let hosts: [HostModel]

  /// Every agent, in the computers' own order.
  var order: [String] {
    var seen: Set<String> = []
    return hosts.flatMap { $0.agents.map(\.id) }.filter { seen.insert($0).inserted }
  }

  func agentName(_ id: String) -> String {
    (hosts.first { host in host.agents.contains { $0.id == id } } ?? hosts.first)?.agentName(id) ?? id
  }

  func projectName(_ path: String) -> String {
    (hosts.first { host in host.projects.contains { $0.path == path } } ?? hosts.first)?.projectName(path) ?? path
  }

  /// The computer by its name, or how many they are.
  var place: String {
    hosts.count == 1 ? hosts[0].displayName : String(localized: "\(hosts.count) computers")
  }
}

/// The tab's opening sentence: today's tokens, and the fullest week of the accounts shown.
private struct UsageHello: View {
  let model: UsagePageModel
  let hosts: [HostModel]
  let cards: [PlanCard]
  @AppStorage(PlanLimitDisplayMode.storageKey) private var displayMode = PlanLimitDisplayMode.used

  var body: some View {
    let anyOnline = hosts.contains { $0.state.isConnected }
    let totals = hosts.filter { $0.state.isConnected }.compactMap { model.todayTotal($0.id) }
    let tokens = totals.reduce(0) { $0 + $1.total }
    TabHello(title: title(anyOnline: anyOnline, totals: totals, tokens: tokens)) {
      TimelineView(.periodic(from: .now, by: 60)) { context in
        if let fullest = fullest(now: context.date.timeIntervalSince1970 * 1000) {
          fullestSummary(fullest)
        }
      }
    }
    .padding(.top, 6)
  }

  /// Keeps the agent name and quota on one row when both fit untruncated; otherwise wraps the
  /// quota ring and text onto a second line so long agent names like "Google Antigravity" stay legible.
  private func fullestSummary(_ fullest: (card: PlanCard, title: String, window: CardWindow)) -> some View {
    let sentence = fullest.window.limit.sentence(fullest.window.shownPercent(in: displayMode), mode: displayMode)
    return ViewThatFits(in: .horizontal) {
      HStack(spacing: 5) {
        lead(fullest)
          .fixedSize(horizontal: true, vertical: false)
        quota(fullest.window, sentence: sentence)
          .fixedSize(horizontal: true, vertical: false)
      }
      VStack(alignment: .leading, spacing: 3) {
        lead(fullest)
          .lineLimit(1)
          .truncationMode(.tail)
          .minimumScaleFactor(0.9)
        quota(fullest.window, sentence: sentence)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  private func lead(_ fullest: (card: PlanCard, title: String, window: CardWindow)) -> some View {
    HStack(spacing: 5) {
      AgentMark(fullest.card.agentId, size: 16)
      if displayMode == .left {
        Text(LocalizedStringResource("Plan limit hello left", defaultValue: "\(fullest.title) has"))
      } else {
        Text("\(fullest.title) is at")
      }
    }
  }

  private func quota(_ window: CardWindow, sentence: String) -> some View {
    HStack(spacing: 5) {
      LimitRing(window: window, size: 15, showRemaining: displayMode.showsRemaining)
      Text(sentence)
        .fontWeight(.medium)
        .foregroundStyle(Palette.ink)
    }
  }

  private func title(anyOnline: Bool, totals: [UsageTotal], tokens: Int) -> Text {
    guard anyOnline else {
      return Text("No computer is online").foregroundStyle(Palette.ink3)
    }
    if totals.isEmpty {
      return Text("Reading today's usage…").foregroundStyle(Palette.ink3)
    }
    return tokens == 0 ? Text("Nothing used today") : Text("\(UsageFormat.count(tokens)) tokens today")
  }

  /// The fullest week of any account shown, a used-up one first; else the fullest window of any
  /// length when none reports a week.
  private func fullest(now: Double) -> (card: PlanCard, title: String, window: CardWindow)? {
    let week = 7 * 86_400_000.0
    func pick(_ window: (PlanCard) -> CardWindow?) -> (card: PlanCard, title: String, window: CardWindow)? {
      cards.compactMap { card in window(card).map { (card, PlanCard.title(card, among: cards), $0) } }
        .max { a, b in a.window.reached != b.window.reached ? !a.window.reached : a.window.percent < b.window.percent }
    }
    return pick { $0.limits.tightest(now: now, length: week) } ?? pick { $0.limits.tightest(now: now) }
  }
}

/// A line under the greeting about one computer: its system's logo, its name and what is wrong.
private struct UsageHostLine: View {
  let host: HostModel
  let text: Text

  var body: some View {
    HStack(spacing: 7) {
      HostIcon(host.info, size: 13, relativeTo: .footnote)
      Text(verbatim: host.displayName).fontWeight(.medium).foregroundStyle(Palette.ink2).fixedSize()
      text.lineLimit(1)
    }
    .font(Typography.scaled(13.5, relativeTo: .footnote))
    .foregroundStyle(Palette.ink3)
    .padding(.horizontal, 20)
    .padding(.top, 10)
    .accessibilityElement(children: .combine)
  }
}

/// The page's filters and figures; the filters last while the app runs, as on the desktop. Each
/// computer keeps its own usage, so the page reads every one shown and adds the answers up.
@Observable
final class UsagePageModel {
  struct Filters {
    var range = UsageRange.days(1)
    var agent: String?
    var scope = UsageScope.computer
    var metric = UsageMetric.tokens
  }

  /// What this device last read of a host, shown while the host is offline.
  struct Saved {
    var page: UsagePage
    var status: UsageStatus?
    var readAt: Date
  }

  /// A host's tokens on the day they were read for.
  struct Today {
    var day: Double
    var total: UsageTotal
  }

  /// How the page's own read of an agent's plan limits goes.
  enum LimitRead { case reading, failed }

  @ObservationIgnored private static var kept = Filters()
  @ObservationIgnored static var saved: [String: Saved] = [:]
  /// Each host's tokens today, kept while the app runs.
  @ObservationIgnored static var todayKept: [String: Today] = [:]
  /// When opening the page last asked each host's agents for their plan limits.
  @ObservationIgnored private static var limitsAsked: [String: Date] = [:]
  /// How long a host's read may take before the page says the host has not answered.
  private static let patience = Duration.seconds(5)

  /// Opens Usage next with only this agent's figures, as an account's page does.
  static func show(agent: String?) { kept.agent = agent }

  var range: UsageRange {
    didSet {
      Self.kept.range = range
      selected = nil
    }
  }
  var agent: String? {
    didSet {
      Self.kept.agent = agent
      selected = nil
    }
  }
  var scope: UsageScope { didSet { Self.kept.scope = scope } }
  var metric: UsageMetric { didSet { Self.kept.metric = metric } }
  /// The trend's picked bar, by its first moment.
  var selected: Double?
  var choosingRange = false
  var filtering = false
  /// The figures of the hosts shown, added up.
  private(set) var page: UsagePage?
  private(set) var status: UsageStatus?
  private(set) var loading = false
  private(set) var syncing = false
  private(set) var error: String?
  private(set) var syncError: String?
  /// By `PlanCard.readKey`.
  private(set) var limitReads: [String: LimitRead] = [:]
  /// Each host's agents with usage, by the host's id.
  private(set) var used: [String: [String]] = [:]
  private(set) var today = UsagePageModel.todayKept
  /// The hosts whose read has gone unanswered for a while.
  private(set) var late: Set<String> = []
  /// Host selection and connectivity key that `page`/`status` currently belong to.
  private(set) var activeHostKey: [String] = []

  @ObservationIgnored private var pages: [String: UsagePage] = [:]
  @ObservationIgnored private var statuses: [String: UsageStatus] = [:]
  /// The hosts the page shows, as it last opened or read them.
  @ObservationIgnored private var hosts: [HostModel] = []
  /// Per host: the read under way, and whether it is to read again once it ends because the filters
  /// or the host's usage changed meanwhile. A host has one read at a time, so no burst of changes
  /// can make the page ask a host more than once more.
  @ObservationIgnored private var readers: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var stale: Set<String> = []
  /// Per host: what its last read failed with.
  @ObservationIgnored private var failures: [String: String] = [:]
  /// Per host: the range catching up last read it for, so it does so once per range.
  @ObservationIgnored private var caughtUp: [String: DayRange] = [:]
  /// The host read last, whose range the page shows.
  @ObservationIgnored private var latest: String?
  @ObservationIgnored private var syncs: Set<String> = []

  init() {
    range = Self.kept.range
    agent = Self.kept.agent
    scope = Self.kept.scope
    metric = Self.kept.metric
  }

  var readingLimits: Bool { limitReads.values.contains(.reading) }

  /// The filters set apart from the page's defaults: an agent, Only Kettu and a metric other than
  /// tokens.
  var filterCount: Int {
    (agent == nil ? 0 : 1) + (scope == .computer || status?.fromComputer != true ? 0 : 1) + (metric == .tokens ? 0 : 1)
  }

  /// A host's tokens today, when they were read today.
  func todayTotal(_ hostId: String) -> UsageTotal? {
    let calendar = UsageCalendar()
    guard let kept = today[hostId], kept.day == calendar.day(of: Date.now.timeIntervalSince1970 * 1000) else {
      return nil
    }
    return kept.total
  }

  /// Resolves the page for `hosts` synchronously before `.task(id:)` executes `open(_:)`, so
  /// switching to an offline host never renders the previous online host's charts for a frame.
  func displayPage(for hosts: [HostModel]) -> UsagePage? {
    activeHostKey == Self.hostKey(hosts) ? page : Self.savedMerge(for: hosts, range: range).page
  }

  /// Resolves the usage status for `hosts` synchronously across host switches.
  func displayStatus(for hosts: [HostModel]) -> UsageStatus? {
    activeHostKey == Self.hostKey(hosts) ? status : Self.savedMerge(for: hosts, range: range).status
  }

  /// Resolves the error banner for `hosts` synchronously across host switches.
  func displayError(for hosts: [HostModel]) -> String? {
    activeHostKey == Self.hostKey(hosts) ? error : nil
  }

  /// Resolves the loading indicator state for `hosts` synchronously across host switches.
  func displayLoading(for hosts: [HostModel]) -> Bool {
    activeHostKey == Self.hostKey(hosts) ? loading : hosts.contains { $0.state.isConnected }
  }

  /// Resolves per-host used agent lists synchronously across host switches.
  func displayUsed(for hosts: [HostModel]) -> [String: [String]] {
    activeHostKey == Self.hostKey(hosts) ? used : Self.savedMerge(for: hosts, range: range).used
  }

  private static func hostSlots(_ hosts: [HostModel]) -> [UsageHostSlot] {
    hosts.map { UsageHostSlot(id: $0.id, isConnected: $0.state.isConnected) }
  }

  private static func hostKey(_ hosts: [HostModel]) -> [String] {
    UsagePageMerge.hostKey(hostSlots(hosts))
  }

  private static func savedMerge(for hosts: [HostModel], range: UsageRange) -> UsagePageMerge.Result {
    let allOffline = !hosts.contains { $0.state.isConnected }
    var savedPages: [String: UsagePage] = [:]
    var savedStatuses: [String: UsageStatus] = [:]
    for host in hosts {
      if let cached = saved[host.id]?.page {
        savedPages[host.id] = allOffline ? offlineCachedPage(from: cached, range: range) : cached
      }
      savedStatuses[host.id] = saved[host.id]?.status
    }
    return UsagePageMerge.merge(hosts: hostSlots(hosts), pages: savedPages, statuses: savedStatuses, latest: nil)
  }

  /// Re-slices a cached page's 53-week daily array when every selected computer is offline,
  /// defaulting `.days(1)` to a 7-day cached view so yesterday's figures are never shown as "Today".
  private static func offlineCachedPage(from saved: UsagePage, range: UsageRange) -> UsagePage {
    let effective = range == .days(1) ? .days(7) : range
    let sliced = saved.calendar.range(effective, today: saved.today, first: saved.summary.first)
    return UsagePage(
      calendar: saved.calendar,
      today: saved.today,
      starts: saved.starts,
      range: sliced,
      summary: saved.summary,
      hours: nil,
      clock: saved.clock
    )
  }

  /// Shows what was last read of the hosts, then reads those online again and follows their
  /// changes while the page shows. Each host is read on its own, so one that is slow or silent
  /// holds back only its own figures.
  func open(_ hosts: [HostModel]) async {
    // Cancel in-flight reads from the previous host selection so late completions cannot overwrite
    // an offline computer's cached or empty state.
    for reader in readers.values { reader.cancel() }
    readers = [:]
    stale = []
    late = []
    loading = false

    self.hosts = hosts
    activeHostKey = Self.hostKey(hosts)
    pages = [:]
    statuses = [:]
    failures = [:]
    caughtUp = [:]
    latest = nil
    selected = nil
    let live = hosts.filter { $0.state.isConnected }
    let allOffline = live.isEmpty
    if allOffline && range == .days(1) {
      range = .days(7)
    }
    for host in hosts {
      if let cached = Self.saved[host.id]?.page {
        pages[host.id] = allOffline ? Self.offlineCachedPage(from: cached, range: range) : cached
      }
      statuses[host.id] = Self.saved[host.id]?.status
    }
    show()
    guard !live.isEmpty else { return }
    // The page opens again each time a connection comes or goes; the limits are not asked each time.
    let due = live.filter { host in Self.limitsAsked[host.id].map { Date.now.timeIntervalSince($0) > 60 } ?? true }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.readLimits(opening: due) }
      for host in live {
        group.addTask { await self.start(host) }
        group.addTask { await self.follow(host) }
      }
    }
  }

  /// A host's first reads, then its agents' logs synced.
  private func start(_ host: HostModel) async {
    read(host)
    async let state: Void = readStatus(host)
    async let today: Void = readToday(host)
    _ = await (state, today)
    await sync(host)
  }

  private func follow(_ host: HostModel) async {
    for await event in host.events() {
      // A closed page's stream still hands over what it holds; none of it is read.
      guard !Task.isCancelled, self.hosts.contains(where: { $0.id == host.id }) else { return }
      switch event["type"]?.stringValue {
      case "usage.changed":
        read(host)
        await readToday(host)
      case "usage.status":
        statuses[host.id] = try? (event["status"] ?? .null).decode()
        keep(host)
        merge()
      default: break
      }
    }
  }

  /// Refresh: the plan limits read again and the agents' logs synced now.
  func refresh(_ hosts: [HostModel]) async {
    let live = hosts.filter { $0.state.isConnected }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.readLimits(live) }
      for host in live {
        group.addTask {
          await self.sync(host)
          await MainActor.run { self.read(host) }
          await self.readToday(host)
        }
      }
    }
  }

  private func readStatus(_ host: HostModel) async {
    guard let status = try? await host.client.usageStatus(), !Task.isCancelled,
      self.hosts.contains(where: { $0.id == host.id })
    else { return }
    statuses[host.id] = status
    keep(host)
    merge()
  }

  private func readLimits(opening hosts: [HostModel]) async {
    await readLimits(hosts)
    guard !Task.isCancelled else { return }
    for host in hosts { Self.limitsAsked[host.id] = .now }
  }

  /// Asks for the plan limits' current use; they arrive in the agents' status. An account is read
  /// once, through the first of its computers that manages to, an agent that runs before one only
  /// installed; what cannot be told to be one account is read on each computer.
  private func readLimits(_ hosts: [HostModel]) async {
    var own: [(key: String, client: HostClient, agentId: String)] = []
    var accounts: [(key: String, through: [(running: Bool, client: HostClient, agentId: String)])] = []
    for host in hosts {
      for agent in host.agents.listedAgents {
        if agent.providers != nil {
          own.append((PlanCard.readKey(host.id, agent.id), host.client, agent.id))
        } else if let account = agent.accountKey, agent.state == "ready" || agent.state == "available",
          !agent.limits.isEmpty || agent.capabilities?.reports == true
        {
          let key = PlanCard.accountPrefix + account
          let way = (running: agent.state == "ready", client: host.client, agentId: agent.id)
          if let index = accounts.firstIndex(where: { $0.key == key }) {
            accounts[index].through.append(way)
          } else {
            accounts.append((key, [way]))
          }
        } else if agent.state == "ready" && !agent.limits.isEmpty {
          own.append((PlanCard.readKey(host.id, agent.id), host.client, agent.id))
        }
      }
    }
    await withTaskGroup(of: (String, Bool).self) { group in
      for read in own {
        limitReads[read.key] = .reading
        group.addTask { (read.key, (try? await read.client.refreshLimits(read.agentId)) != nil) }
      }
      for account in accounts {
        limitReads[account.key] = .reading
        let ways = account.through.filter(\.running) + account.through.filter { !$0.running }
        group.addTask {
          for way in ways where !Task.isCancelled {
            if (try? await way.client.refreshLimits(way.agentId)) != nil { return (account.key, true) }
          }
          return (account.key, false)
        }
      }
      for await (key, ok) in group { limitReads[key] = ok || Task.isCancelled ? nil : .failed }
    }
  }

  /// Reads today's tokens of the hosts not read yet today, as the filters list them.
  func readToday(of hosts: [HostModel]) async {
    await withTaskGroup(of: Void.self) { group in
      for host in hosts where todayTotal(host.id) == nil {
        group.addTask { await self.readToday(host) }
      }
    }
  }

  private func readToday(_ host: HostModel) async {
    let calendar = UsageCalendar()
    let today = calendar.day(of: Date.now.timeIntervalSince1970 * 1000)
    guard let total = try? await host.client.usageTotal(from: today, to: calendar.add(days: 1, to: today)) else {
      return
    }
    Self.todayKept[host.id] = Today(day: today, total: total)
    self.today[host.id] = Today(day: today, total: total)
  }

  /// Reads the figures for the filters from the hosts online, or re-slices cached figures when all
  /// selected hosts are offline.
  func load(_ hosts: [HostModel]) {
    self.hosts = hosts
    caughtUp = [:]
    let live = hosts.filter { $0.state.isConnected }
    if live.isEmpty {
      for host in hosts {
        if let cached = Self.saved[host.id]?.page {
          pages[host.id] = Self.offlineCachedPage(from: cached, range: range)
        }
      }
      show()
      return
    }
    for host in live { read(host) }
  }

  /// Reads a host's figures for the filters: at once when none is under way, otherwise once more
  /// after the one under way, with the filters of then.
  private func read(_ host: HostModel) {
    guard host.state.isConnected, hosts.contains(where: { $0.id == host.id }) else { return }
    guard readers[host.id] == nil else {
      stale.insert(host.id)
      return
    }
    loading = true
    readers[host.id] = Task {
      repeat {
        stale.remove(host.id)
        await readOnce(host)
      } while !Task.isCancelled && stale.contains(host.id) && host.state.isConnected
        && self.hosts.contains(where: { $0.id == host.id })
      guard !Task.isCancelled else { return }
      readers[host.id] = nil
      loading = !readers.isEmpty
      catchUp()
    }
  }

  /// All time starts at the first day with usage on any host, so a host read before another moved
  /// it reads again, once for each range it is behind. A host still being read is left to its read.
  private func catchUp() {
    let calendar = UsageCalendar()
    let wanted = calendar.range(
      range, today: calendar.day(of: Date.now.timeIntervalSince1970 * 1000), first: earliest)
    for host in hosts
    where host.state.isConnected && readers[host.id] == nil && failures[host.id] == nil
      && caughtUp[host.id] != wanted && pages[host.id].map({ $0.range != wanted }) == true
    {
      caughtUp[host.id] = wanted
      read(host)
    }
  }

  /// Reads one host's figures for the filters and shows them as soon as they are here. An answer
  /// to filters changed meanwhile is dropped and the host read again.
  private func readOnce(_ host: HostModel) async {
    let waiting = Task {
      try? await Task.sleep(for: Self.patience)
      if !Task.isCancelled { late.insert(host.id) }
    }
    defer {
      waiting.cancel()
      late.remove(host.id)
    }
    let calendar = UsageCalendar()
    let today = calendar.day(of: Date.now.timeIntervalSince1970 * 1000)
    let choice = range
    let scope = scope
    let client = host.client
    var first = earliest
    let current = { choice == self.range && scope == self.scope }
    do {
      for pass in 0..<2 {
        let range = calendar.range(choice, today: today, first: first)
        let heat = calendar.heatmapRange(today: today)
        // The heatmap always shows the last 53 weeks, whatever the range.
        let starts = calendar.dayStarts(DayRange(from: min(range.from, heat.from), to: max(range.to, heat.to)))
        let clock = calendar.clockRange(range)
        let summary = try await client.usageSummary(
          dayStarts: starts, from: range.from, to: range.to, scope: scope,
          clock: ClockRequest(
            from: clock.from, to: clock.to, zones: calendar.clockZones(from: clock.from, to: clock.to)))
        guard !Task.isCancelled, self.hosts.contains(where: { $0.id == host.id }) else { return }
        guard current() else {
          stale.insert(host.id)
          return
        }
        // This host's first day with usage is known only from its answer.
        let known = [first, summary.first].compactMap(\.self).filter(\.isFinite).min()
        if pass == 0, calendar.range(choice, today: today, first: known).from != range.from {
          first = known
          continue
        }
        var hours: UsagePage.HourlySummary?
        if calendar.isOneDay(range) {
          let hourStarts = calendar.hourStarts(range)
          let byHour = try? await client.usageSummary(
            dayStarts: hourStarts, from: range.from, to: range.to, scope: scope)
          guard !Task.isCancelled, self.hosts.contains(where: { $0.id == host.id }) else { return }
          guard current() else {
            stale.insert(host.id)
            return
          }
          hours = byHour.map { UsagePage.HourlySummary(starts: hourStarts, summary: $0) }
        }
        pages[host.id] = UsagePage(
          calendar: calendar, today: today, starts: starts, range: range, summary: summary, hours: hours,
          clock: clock)
        failures[host.id] = nil
        latest = host.id
        keep(host)
        show()
        return
      }
    } catch {
      guard !Task.isCancelled, self.hosts.contains(where: { $0.id == host.id }) else { return }
      guard current() else {
        stale.insert(host.id)
        return
      }
      failures[host.id] = error.localizedDescription
      show()
    }
  }

  private func sync(_ host: HostModel) async {
    guard host.state.isConnected, statuses[host.id]?.fromComputer == true, !syncs.contains(host.id) else { return }
    if syncs.isEmpty { syncError = nil }
    syncs.insert(host.id)
    syncing = true
    defer {
      syncs.remove(host.id)
      syncing = !syncs.isEmpty
    }
    do { try await host.client.syncUsage() } catch {
      if !Task.isCancelled { syncError = error.localizedDescription }
    }
    await readStatus(host)
  }

  private func keep(_ host: HostModel) {
    guard let page = pages[host.id] else { return }
    Self.saved[host.id] = Saved(page: page, status: statuses[host.id], readAt: .now)
  }

  private var earliest: Double? { pages.values.compactMap(\.summary.first).min() }

  /// The figures added up, and the failure when no host online could be read.
  private func show() {
    merge()
    let live = hosts.filter { $0.state.isConnected }
    error = live.allSatisfy { failures[$0.id] != nil } ? live.compactMap { failures[$0.id] }.first : nil
  }

  /// Adds up the hosts' pages that cover the same days: those just read, and an offline host's
  /// when it was last read for the same range.
  private func merge() {
    let result = UsagePageMerge.merge(
      hosts: Self.hostSlots(hosts), pages: pages, statuses: statuses, latest: latest)
    if result.used != used { used = result.used }
    page = result.page
    status = result.status
  }
}

/// A line above the figures: what went wrong, and how to try again.
struct UsageNotice: View {
  let text: Text
  var action: (LocalizedStringKey, () -> Void)?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Image(icon: .alertCircle).foregroundStyle(Palette.dangerStrong)
      text.font(.footnote).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 8)
      if let action {
        Button(action.0, action: action.1).buttonStyle(.secondary(.small, pill: true))
      }
    }
    .padding(14)
    .kitCard(padding: nil)
    .padding(.horizontal, 16)
    .padding(.top, 12)
  }
}

/// The first read of the agents' logs: how far it has come, and from when each agent's go back.
private struct UsageImporting: View {
  let progress: ScanProgress
  let logs: [UsageLogStatus]
  let names: UsageNames

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Reading the agents' logs: \(progress.doneFiles) of \(progress.files) files")
        .font(.footnote.weight(.semibold))
      let totalBytes = Double(max(progress.bytes, 1))
      let doneBytes = min(max(0, Double(progress.doneBytes)), totalBytes)
      ProgressView(value: doneBytes, total: totalBytes)
      Text(since).font(.caption).foregroundStyle(Palette.ink2)
    }
    .kitCard()
    .padding(.horizontal, 16)
    .padding(.top, 12)
  }

  private var since: String {
    let found = logs.compactMap { log in log.first.map { (names.agentName(log.agentId), $0) } }
    guard let earliest = found.map(\.1).min() else {
      return String(localized: "The page fills in as the logs are read.")
    }
    let agentNames = found.map(\.0).formatted(.list(type: .and))
    return String(
      localized: "\(agentNames), since \(UsageFormat.day(earliest)). The page fills in as the logs are read.")
  }
}

/// Nothing recorded yet on the host.
private struct UsageEmpty: View {
  let names: UsageNames
  let fromComputer: Bool

  var body: some View {
    ContentUnavailableView {
      Label("No usage yet", image: .chart)
    } description: {
      if fromComputer {
        Text("Kettu counts the tokens of every turn it runs on \(names.place) from now on.")
      } else {
        Text(
          "Kettu counts the tokens of every turn it runs on \(names.place) from now on. To include what the agents used before, and in a terminal, turn on Usage on this computer in Kettu's settings on \(names.place)."
        )
      }
    }
    .padding(.vertical, 24)
  }
}
