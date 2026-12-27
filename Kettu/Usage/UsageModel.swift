import KettuKit
import SwiftUI

/// The page's two parts, which its two tiles switch.
enum UsagePart: Hashable { case stats, quota }

/// The agents the statistics keep to: one agent on every computer that has it, or the agents
/// signed in to one account.
struct UsageFocus: Hashable {
  var agentId: String
  var name: String
  var tier: String?
  /// The plan account's card, when the agents share one.
  var card: String?
  /// The agents' ids by computer.
  var places: [String: Set<String>]
}

/// What the breakdown lists.
enum UsageGroup: String, CaseIterable { case model, project, agent, type }

/// A plan window the statistics count, from its start to its reset.
struct UsageWindow: Hashable {
  /// The window's id in the account's limits.
  var id: String
  var name: String
  var span: DayRange
}

/// What the page reads from a computer. Answers to another question are not added to these.
struct UsageAsk: Hashable {
  var range: UsageRange
  /// A plan window's span in whole quarter hours, in place of the range.
  var span: DayRange?
  var scope = UsageScope.computer
  var model: String?
  var project: String?

  /// Everything the computer counts in the range.
  var plain: Bool { scope == .computer && model == nil && project == nil }
}

/// One computer's answer: the figures asked for, and what the page shows beside them.
struct UsageReading {
  var ask: UsageAsk
  var page: UsagePage
  /// Every agent's last 53 weeks, whatever the filters, for the tile.
  var base: UsagePage
  /// The same as `page` without the model, for the list of models, and without the project.
  var models: UsagePage?
  var projects: UsagePage?
  /// Yesterday up to the same time of day, for a day that is under way.
  var earlier: UsageSummary?
}

/// The page's filters and figures. Each computer keeps its own usage, so the page reads every one
/// shown and adds the answers up; what the views draw is worked out here, once per change.
@Observable
final class UsagePageModel {
  /// What this device last read of a host, shown while the host is offline.
  struct Saved {
    var reading: UsageReading
    var status: UsageStatus?
    var readAt: Date
  }

  /// How the page's own read of an agent's plan limits goes.
  typealias LimitRead = PlanLimitReadTracker.State

  @ObservationIgnored static var saved: [String: Saved] = [:]
  @ObservationIgnored private static var keptRange = UsageRange.days(30)
  @ObservationIgnored private static var keptMetric = UsageMetric.tokens
  @ObservationIgnored private static var keptGroup = UsageGroup.model
  /// Shared across page visits and sheets so automatic limit refreshes coalesce and stay
  /// rate-limited per account/agent key, while manual refreshes always run immediately.
  @ObservationIgnored private static var sharedReads = PlanLimitReadTracker()
  /// How long a host's read may take before the page goes on without it.
  private static let patience = Duration.seconds(5)

  private(set) var range: UsageRange
  private(set) var window: UsageWindow?
  private(set) var scope = UsageScope.computer
  private(set) var metric: UsageMetric
  private(set) var focus: UsageFocus?
  private(set) var modelFilter: String?
  private(set) var projectFilter: String?
  var group: UsageGroup { didSet { Self.keptGroup = group } }

  /// The figures as the views draw them; nil until the first computer answered.
  private(set) var board: UsageBoard?
  private(set) var tile: UsageTile?
  /// The answers `board` was made of, added up, for the export.
  @ObservationIgnored private(set) var page: UsagePage?
  private(set) var status: UsageStatus?
  /// The first read of the agents' logs is under way; kept beside `importing`, whose progress moves
  /// many times a second, for a view that only asks whether there is any.
  private(set) var isImporting = false
  private(set) var loading = false
  private(set) var syncing = false
  private(set) var error: String?
  /// Why a filter was taken off again, for a toast.
  var refusal: String?
  /// By `PlanCard.readKey`.
  private(set) var limitReads: [String: LimitRead] = [:]
  /// Each host's agents with usage, by the host's id.
  private(set) var used: [String: [String]] = [:]
  /// When the newest answer came.
  private(set) var readAt: Date?
  /// The hosts whose figures are not in the sums.
  private(set) var missing: [String] = []

  @ObservationIgnored private var hosts: [HostModel] = []
  @ObservationIgnored private var readings: [String: UsageReading] = [:]
  @ObservationIgnored private var statuses: [String: UsageStatus] = [:]
  /// Per host: the read under way, and whether it is to read again once it ends because the
  /// filters or the host's usage changed meanwhile. A host has one read at a time.
  @ObservationIgnored private var readers: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var stale: Set<String> = []
  @ObservationIgnored private var late: Set<String> = []
  @ObservationIgnored private var failures: [String: String] = [:]
  /// Per host: the range catching up last read it for, so it does so once per range.
  @ObservationIgnored private var caughtUp: [String: DayRange] = [:]
  @ObservationIgnored private var latest: String?
  @ObservationIgnored private var syncs: Set<String> = []
  /// The connected hosts whose plan limits were asked while the page shows.
  @ObservationIgnored private var limitsAsked: Set<String> = []
  @ObservationIgnored private var expired = ExpiredPlanReads()

  init() {
    range = Self.keptRange
    metric = Self.keptMetric
    group = Self.keptGroup
  }

  private var ask: UsageAsk {
    UsageAsk(range: range, span: window?.span.quarters, scope: scope, model: modelFilter, project: projectFilter)
  }

  var readingLimits: Bool { limitReads.values.contains(.reading) }
  var busy: Bool { readingLimits || syncing }
  /// The figures still answer the filters of a moment ago.
  var behind: Bool { board.map { $0.ask != ask } ?? false }
  /// The first read of the agents' logs is under way.
  var importing: ScanProgress? {
    guard let status, let progress = status.scanning, status.logs.allSatisfy({ $0.syncedAt == nil }) else { return nil }
    return progress
  }

  // MARK: Filters

  func choose(range next: UsageRange) {
    guard next != range || window != nil else { return }
    window = nil
    range = next
    Self.keptRange = next
    load()
  }

  func choose(window next: UsageWindow?) {
    guard next != window else { return }
    window = next
    if next == nil { range = .days(30) }
    load()
  }

  func choose(scope next: UsageScope) {
    guard next != scope else { return }
    scope = next
    load()
  }

  func choose(metric next: UsageMetric) {
    guard next != metric else { return }
    metric = next
    Self.keptMetric = next
    draw()
  }

  /// Keeps the figures to `next`, everything with nil.
  func choose(focus next: UsageFocus?) {
    guard next != focus else { return }
    focus = next
    let reread = window != nil || modelFilter != nil
    if window != nil {
      window = nil
      range = .days(30)
    }
    modelFilter = nil
    if reread { load() } else { draw() }
  }

  /// Keeps every chart to one model, or takes the filter off when it is that one already.
  func choose(model next: String?) {
    modelFilter = next == modelFilter ? nil : next
    load()
  }

  func choose(project next: String?) {
    projectFilter = next == projectFilter ? nil : next
    load()
  }

  // MARK: Reading

  /// Shows what was last read of the hosts, then reads those online again and follows their
  /// changes while the page shows. Each host is read on its own, so one that is slow or silent
  /// holds back only its own figures.
  func open(_ hosts: [HostModel]) async {
    for reader in readers.values { reader.cancel() }
    readers = [:]
    stale = []
    late = []
    loading = false
    if self.hosts.map(\.id) != hosts.map(\.id) {
      board = nil
      tile = nil
    }
    self.hosts = hosts
    readings = [:]
    statuses = [:]
    failures = [:]
    caughtUp = [:]
    latest = nil
    let live = hosts.filter { $0.state.isConnected }
    for host in hosts {
      guard let saved = Self.saved[host.id] else { continue }
      readings[host.id] = live.isEmpty ? Self.sliced(saved.reading, to: range) : saved.reading
      statuses[host.id] = saved.status
    }
    show()
    guard !live.isEmpty else { return }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await QuotaSources.shared.read(live) }
      for host in live {
        group.addTask { await self.start(host) }
        group.addTask { await self.follow(host) }
      }
    }
  }

  private func start(_ host: HostModel) async {
    read(host)
    await readStatus(host)
    await sync(host)
  }

  private func follow(_ host: HostModel) async {
    for await update in host.updates() {
      // A closed page's stream still hands over what it holds; none of it is read.
      guard !Task.isCancelled, shows(host) else { return }
      // Each host's follower hears the app come back; one of them reads for them all.
      if case .foreground = update, host.id == hosts.first(where: \.state.isConnected)?.id {
        Task { await readAgain() }
      }
      guard case .event(let event) = update else { continue }
      switch event["type"]?.stringValue {
      case "usage.changed": read(host)
      case "usage.status":
        statuses[host.id] = try? (event["status"] ?? .null).decode()
        keep(host)
        showStatus()
      case "usage.externalQuotasChanged": await QuotaSources.shared.read([host], bypassCooldown: true)
      default: break
      }
    }
  }

  private func shows(_ host: HostModel) -> Bool { hosts.contains { $0.id == host.id } }

  /// Read again: the plan limits, the other sources and the agents' logs.
  func refresh() async {
    let live = hosts.filter { $0.state.isConnected }
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.readLimits(live, force: true) }
      group.addTask { await QuotaSources.shared.read(live, again: true) }
      for host in live {
        group.addTask {
          await self.sync(host)
          await MainActor.run { self.read(host) }
        }
      }
    }
  }

  private func readStatus(_ host: HostModel) async {
    guard let status = try? await host.client.usageStatus(), !Task.isCancelled, shows(host) else { return }
    statuses[host.id] = status
    keep(host)
    showStatus()
  }

  /// Asks for the plan limits once the computers said which agents they have. The page opens again
  /// each time a connection comes or goes; only a computer new to it is asked then.
  func openLimits(_ hosts: [HostModel]) async {
    let live = Self.readable(hosts)
    limitsAsked.formIntersection(live.map(\.id))
    await readLimits(live.filter { limitsAsked.insert($0.id).inserted })
  }

  /// The next time the page shows, it asks every computer again (subject to the automatic
  /// cooldown) and drops stale failure indicators from the prior visit.
  func leftPage() {
    limitsAsked = []
    Self.sharedReads.clearFailures()
  }

  /// Reads again what may have changed while it was not looked at: after the app or the quota came
  /// back to the front. Automatic refreshes coalesce and stay throttled per account/host.
  func readAgain() async {
    let live = Self.readable(hosts)
    let connected = hosts.filter { $0.state.isConnected }
    async let sources: Void = QuotaSources.shared.read(connected)
    await readLimits(live, quiet: true)
    await sources
  }

  /// Reads the accounts with a window that reset since it was read. Bypasses the automatic
  /// cooldown so a window resetting right after an earlier refresh still triggers once.
  func readExpired(_ cards: [ExpiredPlanReads.Card], of board: [QuotaCard]) async {
    let due = expired.due(cards)
    guard !due.isEmpty else { return }
    let places = board.filter { due.contains($0.id) }.flatMap(\.card.places)
    await readLimits(Self.readable(hosts), quiet: true, bypassCooldown: true) { host, agent in
      places.contains { $0.hostId == host && $0.agentId == agent }
    }
  }

  /// Quietly refreshes one agent's plan limits for surfaces outside Usage (such as Session info),
  /// sharing the same in-flight coalescing and cooldown gate.
  static func refreshLimitsIfDue(for agent: AgentStatus, on host: HostModel) async {
    guard host.state.isConnected else { return }
    let key: String =
      if agent.providers == nil, let account = host.app?.planReadings.accountKey(of: agent) {
        PlanCard.accountPrefix + account
      } else {
        PlanCard.readKey(host.id, agent.id)
      }
    guard !sharedReads.start([key], force: false, quiet: true).isEmpty else { return }
    let ok = (try? await host.client.refreshLimits(agent.id)) != nil
    sharedReads.finish(key, ok: ok, quiet: true, cancelled: Task.isCancelled)
  }

  private static func readable(_ hosts: [HostModel]) -> [HostModel] {
    hosts.filter { $0.state.isConnected && $0.known.contains(.agents) }
  }

  /// Asks one account's agents for its limits again.
  func retry(_ card: PlanCard) async {
    let places = card.places.map { ($0.hostId, $0.agentId) }
    await readLimits(hosts.filter { $0.state.isConnected }, force: true) { host, agent in
      places.contains { $0.0 == host && $0.1 == agent }
    }
  }

  /// Asks for the plan limits' current use; they arrive in the agents' status. An account is read
  /// once, through the first of its computers that manages to, an agent that runs before one only
  /// installed; what cannot be told to be one account is read on each computer. `force` skips both
  /// local and host cooldowns. A `quiet` read shows no progress and no failure, and like every read
  /// not forced leaves out what is being read already or was just refreshed.
  private func readLimits(
    _ hosts: [HostModel], force: Bool = false, quiet: Bool = false, bypassCooldown: Bool = false,
    only: (String, String) -> Bool = { _, _ in true }
  ) async {
    var own: [(key: String, client: HostClient, agentId: String)] = []
    var accounts: [(key: String, through: [(running: Bool, client: HostClient, agentId: String)])] = []
    let identities =
      hosts.first?.app?.planReadings.accounts ?? AccountKeys(hosts.flatMap(\.agents).map(\.accountIdentity))
    for host in hosts {
      for agent in host.agents.listedAgents where only(host.id, agent.id) {
        if agent.providers != nil {
          own.append((PlanCard.readKey(host.id, agent.id), host.client, agent.id))
        } else if let account = identities.key(of: agent.accountIdentity),
          agent.state == "ready" || agent.state == "available",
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
    let started = Set(
      Self.sharedReads.start(
        own.map(\.key) + accounts.map(\.key), force: force, quiet: quiet, bypassCooldown: bypassCooldown))
    own.removeAll { !started.contains($0.key) }
    accounts.removeAll { !started.contains($0.key) }
    // Marked in one go: each change draws the accounts again.
    if Self.sharedReads.states != limitReads { limitReads = Self.sharedReads.states }
    guard !own.isEmpty || !accounts.isEmpty else { return }
    await withTaskGroup(of: (String, Bool).self) { group in
      for read in own {
        group.addTask { (read.key, (try? await read.client.refreshLimits(read.agentId, force: force)) != nil) }
      }
      for account in accounts {
        let ways = account.through.filter(\.running) + account.through.filter { !$0.running }
        group.addTask {
          for way in ways where !Task.isCancelled {
            if (try? await way.client.refreshLimits(way.agentId, force: force)) != nil { return (account.key, true) }
          }
          return (account.key, false)
        }
      }
      for await (key, ok) in group {
        Self.sharedReads.finish(key, ok: ok, quiet: quiet, cancelled: Task.isCancelled)
        if Self.sharedReads.states != limitReads { limitReads = Self.sharedReads.states }
      }
    }
  }

  /// Turns on counting from the agents' own logs on a computer, then reads them.
  func countLogs(on host: HostModel) async {
    do {
      _ = try await host.client.updateHostSettings(HostSettingsPatch().usageFromComputer(true))
      await readStatus(host)
      await sync(host)
      read(host)
    } catch {
      refusal = error.localizedDescription
    }
  }

  /// Reads the figures for the filters: from the hosts online, else from what was last read.
  func load() {
    caughtUp = [:]
    let live = hosts.filter { $0.state.isConnected }
    if live.isEmpty {
      for host in hosts {
        if let saved = Self.saved[host.id] { readings[host.id] = Self.sliced(saved.reading, to: range) }
      }
      show()
      return
    }
    for host in live { read(host) }
  }

  /// Reads a host's figures for the filters: at once when none is under way, otherwise once more
  /// after the one under way, with the filters of then.
  private func read(_ host: HostModel) {
    guard host.state.isConnected, shows(host) else { return }
    guard readers[host.id] == nil else {
      stale.insert(host.id)
      return
    }
    loading = true
    readers[host.id] = Task {
      repeat {
        stale.remove(host.id)
        await readOnce(host)
      } while !Task.isCancelled && stale.contains(host.id) && host.state.isConnected && shows(host)
      guard !Task.isCancelled else { return }
      readers[host.id] = nil
      loading = !readers.isEmpty
      show()
      catchUp()
    }
  }

  /// All time starts at the first day with usage on any host, so a host read before another moved
  /// it reads again, once for each range it is behind.
  private func catchUp() {
    guard window == nil else { return }
    let calendar = UsageCalendar()
    let wanted = calendar.range(range, today: calendar.day(of: Self.now), first: earliest)
    for host in hosts
    where host.state.isConnected && readers[host.id] == nil && failures[host.id] == nil
      && caughtUp[host.id] != wanted && readings[host.id].map({ $0.page.range != wanted }) == true
    {
      caughtUp[host.id] = wanted
      read(host)
    }
  }

  private static var now: Double { Date.now.timeIntervalSince1970 * 1000 }

  /// Reads one host's figures and shows them as soon as they are here. An answer to filters
  /// changed meanwhile is dropped and the host read again.
  private func readOnce(_ host: HostModel) async {
    late.remove(host.id)
    let waiting = Task {
      try? await Task.sleep(for: Self.patience)
      guard !Task.isCancelled else { return }
      late.insert(host.id)
      show()
    }
    defer { waiting.cancel() }
    let ask = ask
    do {
      let reading = try await Self.read(host.client, ask, first: earliest)
      guard !Task.isCancelled, shows(host) else { return }
      guard ask == self.ask else {
        stale.insert(host.id)
        return
      }
      guard reading.page.summary.keeps(model: ask.model, project: ask.project) else {
        // Its Kettu does not know the filter and answered with everything.
        modelFilter = nil
        projectFilter = nil
        refusal = String(localized: "Update Tutti on \(host.displayName) to look at one model or project.")
        load()
        return
      }
      readings[host.id] = reading
      failures[host.id] = nil
      latest = host.id
      readAt = .now
      keep(host)
      show()
    } catch {
      guard !Task.isCancelled, shows(host) else { return }
      guard ask == self.ask else {
        stale.insert(host.id)
        return
      }
      failures[host.id] = error.localizedDescription
      show()
    }
  }

  private static func read(_ client: HostClient, _ ask: UsageAsk, first known: Double?) async throws -> UsageReading {
    let calendar = UsageCalendar()
    let now = Self.now
    let today = calendar.day(of: now)
    let heat = calendar.heatmapRange(today: today)
    var first = known
    while true {
      let range = ask.span ?? calendar.range(ask.range, today: today, first: first)
      let compared = ask.span == nil ? UsageBoard.before(ask.range, range, calendar) : nil
      // The activity always shows the last 53 weeks, whatever the range.
      let from = min(calendar.day(of: range.from), heat.from, compared?.from ?? .infinity)
      let starts = calendar.dayStarts(DayRange(from: from, to: max(heat.to, ask.span == nil ? range.to : 0)))
      let clock = ask.span == nil ? calendar.clockRange(range) : range
      let request = ClockRequest(
        from: clock.from, to: clock.to, zones: calendar.clockZones(from: clock.from, to: clock.to))
      let summary = try await client.usageSummary(
        dayStarts: starts, from: range.from, to: range.to, scope: ask.scope, clock: request, model: ask.model,
        project: ask.project)
      // This host's first day with usage is known only from its answer.
      let seen = [first, summary.first].compactMap(\.self).filter(\.isFinite).min()
      if ask.span == nil, seen != first, calendar.range(ask.range, today: today, first: seen).from != range.from {
        first = seen
        continue
      }
      func page(_ summary: UsageSummary, hours: UsagePage.HourlySummary? = nil) -> UsagePage {
        UsagePage(
          calendar: calendar, today: today, starts: starts, range: range, summary: summary, hours: hours, clock: clock)
      }
      /// The same range with other filters, or by other periods; nil when nothing asks for it.
      @Sendable func more(_ starts: [Double]?, _ model: String?, _ project: String?, _ scope: UsageScope) async throws
        -> UsageSummary?
      {
        guard let starts else { return nil }
        return try await client.usageSummary(
          dayStarts: starts, from: range.from, to: range.to, scope: scope, model: model, project: project)
      }
      let fine = UsageBoard.fineStarts(ask, range, today: today, calendar)
      async let hours = more(fine, ask.model, ask.project, ask.scope)
      async let base = more(ask.plain ? nil : starts, nil, nil, .computer)
      async let models = more(ask.model == nil ? nil : starts, nil, ask.project, ask.scope)
      async let projects = more(ask.project == nil ? nil : starts, ask.model, nil, ask.scope)
      async let earlier = Self.yesterday(client, ask, today: today, now: now, calendar)
      let fineSummary = try await hours
      let main = page(
        summary, hours: fine.flatMap { starts in fineSummary.map { .init(starts: starts, summary: $0) } })
      return try await UsageReading(
        ask: ask, page: main, base: base.map { page($0) } ?? main, models: models.map { page($0) },
        projects: projects.map { page($0) }, earlier: earlier)
    }
  }

  /// Yesterday until this time of day, which today is compared with.
  private static func yesterday(
    _ client: HostClient, _ ask: UsageAsk, today: Double, now: Double, _ calendar: UsageCalendar
  ) async -> UsageSummary? {
    guard ask.span == nil, ask.range == .days(1) else { return nil }
    let from = calendar.add(days: -1, to: today)
    let to = from + ((now - today) / 900_000).rounded() * 900_000
    guard to > from else { return nil }
    return try? await client.usageSummary(
      dayStarts: [from, to], from: from, to: to, scope: ask.scope, model: ask.model, project: ask.project)
  }

  private func sync(_ host: HostModel) async {
    guard host.state.isConnected, statuses[host.id]?.fromComputer == true, !syncs.contains(host.id) else { return }
    syncs.insert(host.id)
    syncing = true
    defer {
      syncs.remove(host.id)
      syncing = !syncs.isEmpty
    }
    try? await host.client.syncUsage()
    await readStatus(host)
  }

  private func keep(_ host: HostModel) {
    guard let reading = readings[host.id], reading.ask.plain, reading.ask.span == nil else { return }
    Self.saved[host.id] = Saved(reading: reading, status: statuses[host.id], readAt: .now)
  }

  private var earliest: Double? { readings.values.compactMap(\.base.summary.first).min() }

  /// What was read of an offline computer, cut to another range. The models and projects are of
  /// the range they were read for, so another one goes without.
  private static func sliced(_ reading: UsageReading, to range: UsageRange) -> UsageReading {
    var page = reading.base
    // A day read before today is not today's.
    let stale = page.today != page.calendar.day(of: Self.now)
    let shown = range == .days(1) && stale ? .days(7) : range
    let next = page.calendar.range(shown, today: page.today, first: page.summary.first)
    if next != page.range {
      page.range = next
      page.summary.models = []
      page.summary.projects = []
      page.summary.clock = []
      page.hours = nil
      page.clock = page.calendar.clockRange(next)
    }
    return UsageReading(ask: UsageAsk(range: range), page: page, base: page)
  }

  // MARK: Drawing

  /// Works the figures out again and says what failed when no host online could be read.
  private func show() {
    let live = hosts.filter { $0.state.isConnected }
    error =
      !live.isEmpty && live.allSatisfy { failures[$0.id] != nil }
      ? live.compactMap { failures[$0.id] }.first : nil
    draw()
  }

  /// What the computers say of their logs, which comes many times a second while they are read. None
  /// of the figures come from it, so they are left as they are.
  private func showStatus() {
    let slots = hosts.map { UsageHostSlot(id: $0.id, isConnected: $0.state.isConnected) }
    let next = UsagePageMerge.merge(hosts: slots, pages: [:], statuses: statuses, latest: nil).status
    guard next != status else { return }
    status = next
    if isImporting != (importing != nil) { isImporting.toggle() }
  }

  private func draw() {
    let slots = hosts.map { UsageHostSlot(id: $0.id, isConnected: $0.state.isConnected) }
    let ask = ask
    let current = readings.filter { $0.value.ask == ask }
    // A change waits for every computer that answers in time, so the sums do not climb in steps.
    let waiting = hosts.contains { host in
      host.state.isConnected && current[host.id] == nil && failures[host.id] == nil && !late.contains(host.id)
    }
    func merge(_ keep: (String, UsageReading) -> UsagePage?) -> UsagePageMerge.Result {
      var pages: [String: UsagePage] = [:]
      for (id, reading) in current { pages[id] = keep(id, reading) }
      return UsagePageMerge.merge(hosts: slots, pages: pages, statuses: statuses, latest: latest)
    }
    let all = merge { $1.base }
    showStatus()
    if used != all.used, !current.isEmpty { used = all.used }
    guard board == nil || board?.ask == ask || !waiting else { return }
    let names = UsageNames(hosts: hosts)
    let focus = focus
    func own(_ id: String, _ page: UsagePage?) -> UsagePage? {
      guard var page, let focus else { return page }
      let ids = focus.places[id] ?? []
      page.summary = page.summary.only(ids)
      if let hours = page.hours { page.hours = .init(starts: hours.starts, summary: hours.summary.only(ids)) }
      return page
    }
    tile = all.page.map { UsageTile($0, now: Self.now) }
    guard let page = merge({ own($0, $1.page) }).page, let wide = merge({ $1.page }).page else {
      board = nil
      self.page = nil
      missing = []
      return
    }
    self.page = page
    let counted = current.filter { $0.value.page.range == page.range && $0.value.page.starts == page.starts }
    missing = hosts.filter { counted[$0.id] == nil && (!$0.state.isConnected || late.contains($0.id)) }
      .map(\.displayName)
    let earlier = counted.compactMap { id, reading in
      reading.earlier.map { summary in focus.map { summary.only($0.places[id] ?? []) } ?? summary }
    }
    board = UsageBoard(
      ask: ask, page: page, wide: wide, models: ask.model == nil ? nil : merge { own($0, $1.models) }.page,
      projects: ask.project == nil ? nil : merge { own($0, $1.projects) }.page,
      earlier: earlier.isEmpty ? nil : UsagePageMerge.sum(earlier), focus: focus, metric: metric, names: names,
      now: Self.now)
  }
}

/// The agents and projects of the computers shown, by name.
struct UsageNames {
  let hosts: [HostModel]
  /// Every agent, in the computers' own order.
  let order: [String]

  init(hosts: [HostModel]) {
    self.hosts = hosts
    var seen: Set<String> = []
    order = hosts.flatMap { $0.agents.map(\.id) }.filter { seen.insert($0).inserted }
  }

  func agentName(_ id: String) -> String {
    (hosts.first { host in host.agents.contains { $0.id == id } } ?? hosts.first)?.agentName(id) ?? id
  }

  func projectName(_ path: String) -> String {
    (hosts.first { host in host.projects.contains { $0.path == path } } ?? hosts.first)?.projectName(path) ?? path
  }
}
