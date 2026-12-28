import KettuKit
import Observation
import UIKit
import WidgetKit
import os

/// What the widgets, the Live Activities and Siri know of the Bots, the projects and what ended,
/// beside the requests and the running sessions `keepSessions` collects.
extension AppModel {
  static let sessionWidgets = ["sessions", "overview", "bot", "bots", "project", "projects"]
  private static let mostRecent = 8
  private static let mostProjects = 24

  func addCards(to snapshot: inout SessionsSnapshot, waiting: [SessionsSnapshot.Row], hosts: [HostModel]) {
    snapshot.hostSystems = Dictionary(
      hosts.compactMap { host in host.info.system.map { (host.id, $0) } }, uniquingKeysWith: { a, _ in a })
    let offline = hosts.compactMap { host -> (String, Double)? in
      switch host.state {
      case .hostOffline(let since): (host.id, (since?.timeIntervalSince1970 ?? 0) * 1000)
      default: nil
      }
    }
    snapshot.offline = offline.isEmpty ? nil : Dictionary(offline, uniquingKeysWith: { a, _ in a })
    snapshot.hidesDetails = NotificationsModel.shared.showDetails ? nil : true

    var recent: [SessionsSnapshot.Row] = []
    var bots: [BotCard] = []
    var projects: [ProjectCard] = []
    for host in hosts where host.loaded {
      let ended = host.visibleSessions.filter {
        !$0.status.isRunning && !$0.waits && $0.lastTurn != nil && $0.prepared == nil
      }
      .sorted { ($0.lastTurn?.endedAt ?? 0) > ($1.lastTurn?.endedAt ?? 0) }
      recent += ended.prefix(Self.mostRecent).compactMap { SessionsSnapshot.Row(ended: $0, on: host) }
      bots += host.bots.map { card($0, on: host, waiting: waiting) }
      projects += projectCards(on: host, waiting: waiting)
    }
    recent.sort { a, b in
      if (a.unread == true) != (b.unread == true) { return a.unread == true }
      return (a.endedAt ?? 0) > (b.endedAt ?? 0)
    }
    snapshot.recent = Array(recent.prefix(Self.mostRecent))
    snapshot.bots = bots
    snapshot.projects = Array(ProjectCard.ordered(projects).prefix(Self.mostProjects))
  }

  // MARK: Bots

  /// A Bot with its own requests, its jobs on every computer and what it said last.
  func card(_ bot: BotView, on home: HostModel, waiting: [SessionsSnapshot.Row]) -> BotCard {
    let key = BotCard.key(hostId: home.id, botId: bot.id)
    let asks = waiting.filter { $0.faceKey == key }
    var jobs: [SessionsSnapshot.Row] = []
    for host in hosts where host.loaded {
      for summary in host.summaries.values
      where summary.origin == .botWork && summary.archivedAt == nil && summary.bot?.botId == bot.id
        && (summary.status.isRunning || summary.waits)
      {
        jobs.append(SessionsSnapshot.Row(running: summary, on: host))
      }
    }
    jobs.sort { $0.since > $1.since }
    let main = bot.mainSessionId.flatMap { home.summaries[$0] }
    let last = main?.lastTurn
    let talking = main?.status.isRunning == true

    let state: BotCard.State
    if case .hostOffline = home.state {
      state = .offline
    } else if !asks.isEmpty || bot.needsYouCount > 0 {
      state = .needsYou
    } else if main?.attention == .error {
      state = .stopped
    } else if talking || !jobs.isEmpty || bot.status == .running {
      state = .working
    } else if bot.unread {
      state = .done
    } else if bot.paused {
      state = .paused
    } else {
      state = .free
    }

    let said = last?.summary.flatMap { $0.isEmpty ? nil : $0 }
    let line: String?
    let since: Double?
    switch state {
    case .needsYou:
      line = asks.first?.heading
      since = asks.first?.since
    case .stopped:
      line = last?.error
      since = (last?.endedAt).map(home.clock.local)
    case .working:
      line = jobs.first?.title ?? main?.activity?.displayText
      since = jobs.last?.since ?? main?.turnStartedAt.map(home.clock.local)
    case .done, .free, .paused:
      line = state == .paused ? nil : said
      since = (last?.endedAt ?? bot.lastActivityAt).map(home.clock.local)
    case .offline:
      line = nil
      since = if case .hostOffline(let since?) = home.state { since.timeIntervalSince1970 * 1000 } else { nil }
    }
    return BotCard(
      hostId: home.id, botId: bot.id, name: bot.name, state: state, line: line, said: said, since: since,
      working: max(jobs.count, state == .working ? 1 : 0), jobs: asks + jobs, mainSessionId: bot.mainSessionId,
      hostName: home.displayName, platform: home.info.system)
  }

  // MARK: Projects

  func projectCards(on host: HostModel, waiting: [SessionsSnapshot.Row]) -> [ProjectCard] {
    let shown = Set(host.bots.filter(\.showsWorkInProjects).map(\.id))
    var byPath: [String: [SessionSummary]] = [:]
    for summary in host.summaries.values
    where summary.archivedAt == nil && summary.parentId == nil && summary.prepared == nil && !summary.scratch
      && summary.isProjectListed(shownBotIds: shown)
    {
      byPath[summary.projectPath, default: []].append(summary)
    }
    let tasks = Dictionary(grouping: host.homeTree.filter { if case .task = $0.kind { true } else { false } }) { node in
      if case .task(let task) = node.kind { task.projectPath } else { "" }
    }
    return host.projects.filter { !$0.missing }.map { project in
      let sessions = byPath[project.path] ?? []
      let asks = waiting.filter { $0.hostId == host.id && $0.projectPath == project.path }
      let asking = Set(asks.map(\.itemId))
      let running = sessions.filter { $0.status.isRunning && !asking.contains($0.id) }
        .sorted { ($0.turnStartedAt ?? $0.updatedAt) > ($1.turnStartedAt ?? $1.updatedAt) }
      let workflows = (tasks[project.path] ?? []).filter { $0.running && !$0.needsYou }
      let ended = sessions.filter { !$0.status.isRunning && !$0.waits && $0.lastTurn != nil && !asking.contains($0.id) }
        .sorted { a, b in
          if (a.attention == .unread) != (b.attention == .unread) { return a.attention == .unread }
          return (a.lastTurn?.endedAt ?? 0) > (b.lastTurn?.endedAt ?? 0)
        }
      let unread = ended.filter { $0.attention == .unread || $0.attention == .error }
      let files = (running + unread).reduce(0) { $0 + ($1.lastTurn?.changedFiles ?? 0) }
      let updated = sessions.map(\.updatedAt).max() ?? project.lastOpenedAt
      return ProjectCard(
        hostId: host.id, path: project.path, name: host.projectName(project.path),
        isRepo: project.isRepository ? true : nil, needs: asks.count,
        working: running.count + workflows.count, unread: unread.count,
        rows: asks + running.map { SessionsSnapshot.Row(running: $0, on: host) }
          + workflows.map(SessionsSnapshot.Row.init)
          + ended.prefix(ProjectCard.mostRows).compactMap { SessionsSnapshot.Row(ended: $0, on: host) },
        files: files > 0 ? files : nil,
        pullRequest: sessions.sorted { $0.updatedAt > $1.updatedAt }.lazy.compactMap(\.openPullRequest).first,
        updatedAt: updated > 0 ? host.clock.local(updated) : 0,
        hostName: host.displayName,
        platform: host.info.system)
    }
  }

  // MARK: Faces

  /// Keeps every Bot's drawn faces in step with its avatar, and says whose each session is, for a
  /// notification or a Live Activity that names only the session.
  func keepFaces(in container: URL) async {
    let file = AppGroupFile.faces(in: container)
    var written = await Self.readFile(file)
    while !Task.isCancelled {
      if hosts.contains(where: \.loaded) {
        let shown = hosts.filter { !$0.wasRemoved }
        // A computer not read yet keeps the faces it had.
        let waiting = Set(shown.filter { !$0.loaded }.map(\.id))
        var faces = await BotFaceWriter.refresh(
          faceSubjects, projects: sessionProjects, previous: written, in: container)
        for (key, face) in written?.faces ?? [:] where waiting.contains(where: { key.hasPrefix("\($0)/") }) {
          faces.faces[key] = faces.faces[key] ?? face
        }
        if faces != written {
          let redrawn = faces.faces.mapValues(\.stamp) != written?.faces.mapValues(\.stamp)
          do {
            try await Self.writeFile(faces, to: file)
            written = faces
            if redrawn {
              let swept = faces
              await Task.detached(priority: .utility) { swept.sweep(in: container) }.value
              for kind in Self.sessionWidgets { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
            }
          } catch {
            Logger.appGroup.error("Could not write the Bots' faces: \(error.localizedDescription)")
          }
        }
      }
      await nextChange {
        for host in hosts {
          _ = host.bots
          _ = host.botAvatarVersions
          _ = host.state
          _ = host.loaded
          _ = host.summaries.count
        }
      }
      try? await Task.sleep(for: .seconds(3))
    }
  }

  private var faceSubjects: [BotFaceWriter.Subject] {
    hosts.filter { !$0.wasRemoved && $0.loaded }.flatMap { host in host.bots.map { (host, $0) } }
      .sorted { ($0.1.lastActivityAt ?? $0.1.createdAt) > ($1.1.lastActivityAt ?? $1.1.createdAt) }
      .prefix(BotFaces.most)
      .map { host, bot -> BotFaceWriter.Subject in
        let rawMain =
          bot.chats?.first(where: { $0.kind == .main && !$0.archived })?.sessionId
          ?? bot.defaultChat?.sessionId
          ?? bot.mainSessionId
        let mainSessionId = rawMain.flatMap { $0.isEmpty ? nil : $0 }
        let sessions = hosts.flatMap { otherHost in
          otherHost.summaries.values.filter { $0.bot?.botId == bot.id && $0.archivedAt == nil }
        }
        var sessionIds = Set(sessions.sorted { $0.updatedAt > $1.updatedAt }.prefix(40).map(\.id))
        if let mainSessionId { sessionIds.insert(mainSessionId) }
        return BotFaceWriter.Subject(
          key: BotCard.key(hostId: host.id, botId: bot.id), name: bot.name, avatar: bot.avatar,
          updatedAt: bot.updatedAt, external: bot.externalMark == nil ? nil : bot.external,
          sessions: sessionIds.sorted(), mainSessionId: mainSessionId,
          load: { [weak host] file in await host?.botAvatarImage(bot.id, file: file) })
      }
  }

  /// The project of each session that is recent enough to send a notification.
  private var sessionProjects: [String: String] {
    let since = Date.now.addingTimeInterval(-3 * 86400).timeIntervalSince1970 * 1000
    var names: [String: String] = [:]
    for host in hosts where host.loaded {
      let sessions = host.summaries.values.filter {
        $0.archivedAt == nil && !$0.scratch && $0.origin != .botMain && $0.updatedAt > since
      }
      for summary in sessions.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(120) {
        names[summary.id] = host.projectName(summary.projectPath)
      }
    }
    return names
  }

  // MARK: Usage

  /// Adds up what the computers' agents used, for the Usage widget: when one connects, and then
  /// every quarter hour while the app is in front.
  func keepSpend(_ file: AppGroupFile<UsageSnapshot>) async {
    var read: [String: (summary: UsageSummary, at: ContinuousClock.Instant)] = [:]
    while !Task.isCancelled {
      let calendar = UsageCalendar()
      let today = calendar.day(of: Date.now.timeIntervalSince1970 * 1000)
      let range = calendar.range(.days(30), today: today, first: nil)
      let starts = calendar.dayStarts(range)
      var changed = false
      if UIApplication.shared.applicationState == .active {
        for host in hosts where host.state == .connected && !host.wasRemoved {
          if let last = read[host.id], ContinuousClock.now - last.at < .seconds(900) { continue }
          guard
            let summary = try? await host.client.usageSummary(
              dayStarts: starts, from: range.from, to: range.to, scope: .computer)
          else {
            // A computer read before keeps its numbers and is asked again a quarter hour later.
            read[host.id]?.at = .now
            continue
          }
          read[host.id] = (summary, .now)
          changed = true
        }
      }
      if changed, var snapshot = await Self.readFile(file) {
        let spend = spend(of: read.values.map(\.summary), days: starts.count, today: starts.last ?? 0)
        if snapshot.spend != spend {
          snapshot.spend = spend
          snapshot.todayTokens = spend.today
          try? await Self.writeFile(snapshot, to: file)
          WidgetCenter.shared.reloadTimelines(ofKind: "usage")
        }
      }
      // A computer may connect at any time; one already read is not asked until its quarter hour is over.
      try? await Task.sleep(for: .seconds(20))
    }
  }

  private func spend(of summaries: [UsageSummary], days: Int, today: Double) -> UsageSnapshot.Spend {
    let rows = summaries.flatMap(\.days)
    func total(_ rows: [DayUsage]) -> (tokens: Int, cost: Double?) {
      let costs = rows.compactMap(\.parts.cost)
      return (rows.reduce(0) { $0 + $1.parts.total }, costs.isEmpty ? nil : costs.reduce(0, +))
    }
    let byAgent = Dictionary(grouping: rows) { AgentMark.harness($0.agentId) }
    let ranked = byAgent.map { ($0.key, total($0.value).tokens) }.sorted { $0.1 > $1.1 }.map(\.0)
    let shown = Array(ranked.prefix(ranked.count > 5 ? 4 : 5))
    let first = days - UsageSnapshot.Spend.shownDays
    let bars = (first..<days).map { day in
      let today = rows.filter { $0.day == day }
      var parts = shown.map { agent in
        today.filter { AgentMark.harness($0.agentId) == agent }.reduce(0) { $0 + $1.parts.total }
      }
      if ranked.count > 5 {
        parts.append(today.filter { !shown.contains(AgentMark.harness($0.agentId)) }.reduce(0) { $0 + $1.parts.total })
      }
      return parts
    }
    let now = total(rows.filter { $0.day == days - 1 })
    let month = total(rows)
    return UsageSnapshot.Spend(
      days: bars, agents: shown.map(LiveNames.agent) + (ranked.count > 5 ? [String(localized: "Other")] : []),
      today: now.tokens, todayCost: now.cost, month: month.tokens, monthCost: month.cost, day: today)
  }
}

extension HostModel {
  /// True for a Git repository, nil for any other folder, as the App Group's rows keep it.
  func isRepository(_ path: String) -> Bool? {
    projects.first { $0.path == path }?.isRepository == true ? true : nil
  }
}

extension SessionSummary {
  var openPullRequest: Int? {
    if let prs { return prs.first { $0.state == "open" || $0.state == "draft" }?.number }
    return pr.flatMap { $0.state.lowercased() == "open" ? $0.number : nil }
  }
}

extension SessionsSnapshot.Row {
  /// A session whose last turn ended.
  init?(ended summary: SessionSummary, on host: HostModel) {
    guard let turn = summary.lastTurn else { return nil }
    self.init(
      hostId: host.id, itemId: summary.id, title: summary.shownTitle, agentId: summary.agentId, waits: false,
      line: turn.summary, since: host.clock.local(turn.endedAt), hostName: host.displayName, platform: host.info.system,
      isBot: summary.isBotWork ? true : nil)
    self = placed(summary, on: host)
    endedAt = host.clock.local(turn.endedAt)
    unread = summary.attention == .unread ? true : nil
    failed = summary.attention == .error || turn.reason == .failed ? true : nil
    files = turn.changedFiles
    pullRequest = summary.openPullRequest
  }
}
