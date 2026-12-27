import Foundation
import KettuKit

/// What the widget gallery shows before the app has anything of its own, and what the debug
/// gallery draws: a computer, a few projects and four Bots at work.
extension SessionsSnapshot {
  nonisolated static func sample(now: Date) -> SessionsSnapshot {
    let ms = now.timeIntervalSince1970 * 1000
    let minute = 60_000.0
    let (mac, box) = ("sample-mac", "sample-box")
    func row(
      _ id: String, _ title: String, host: String = "sample-mac", agent: String? = "claude-code",
      project: String? = "habit-tracker", waits: Bool = false, ago: Double, _ change: (inout Row) -> Void = { _ in }
    ) -> Row {
      var row = Row(
        hostId: host, itemId: id, title: title, agentId: agent, waits: waits, since: ms - ago * minute,
        hostName: host == mac ? "MacBook Pro" : "build-box", platform: host == mac ? "macOS" : "Linux")
      row.projectName = project
      row.projectPath = project.map { "~/\($0)" }
      row.projectIsRepo = project == nil ? nil : true
      change(&row)
      return row
    }
    let push = row("push", String(localized: "Fix midnight streak reset"), waits: true, ago: 1) {
      $0.ask = String(localized: "The agent says: \(String(localized: "Push a branch to GitHub"))")
      $0.line = "git push -u origin fix/streak-reset"
      $0.isCommand = true
      $0.caution = String(localized: "Everyone in the repository will see it")
      ($0.signingHostId, $0.requestId, $0.allowOptionId, $0.denyOptionId) = (mac, "push", "allow", "deny")
    }
    let dev = BotCard.key(hostId: mac, botId: "dev")
    let habits = row("habits", "Dev", project: "habits-web", waits: true, ago: 1) {
      $0.ask = String(localized: "Let Dev change habits-web?")
      $0.line = String(localized: "To fix the flaky streak test")
      ($0.isBot, $0.botName, $0.faceKey) = (true, "Dev", dev)
      ($0.signingHostId, $0.requestId, $0.allowOptionId, $0.denyOptionId) = (mac, "habits", "allow", "deny")
    }
    let migration = row(
      "migration", String(localized: "Apply the database migration"), host: box, agent: "codex", project: "notes-api",
      waits: true, ago: 6
    ) {
      $0.ask = String(localized: "Which database first?")
      $0.isQuestion = true
      $0.options = [
        .init(id: "0", name: String(localized: "Staging")), .init(id: "1", name: String(localized: "Production")),
      ]
      $0.optionsCount = 2
      ($0.signingHostId, $0.requestId) = (box, "migration")
    }
    let reminder = row(
      "reminder", String(localized: "Fix the reminder drift"), agent: nil, project: "habit-ios", waits: true, ago: 12
    ) {
      $0.isTask = true
      $0.steps = [.done, .needsYou, .notReached, .notReached, .notReached, .notReached]
      $0.line = String(localized: "The design is ready for you")
    }
    let report = row("report", String(localized: "Weekly report"), waits: true, ago: 31) {
      $0.line = String(localized: "Send the report?")
    }
    let json = row("json", String(localized: "JSON flag for habits report"), ago: 12) {
      ($0.planDone, $0.planTotal) = (3, 5)
      $0.line = String(localized: "Run the test suite")
    }
    let export = row("export", String(localized: "Export shortcut"), agent: nil, ago: 40) {
      $0.isTask = true
      $0.steps = [.done, .done, .done, .running, .notReached, .notReached]
    }
    let csv = row("csv", String(localized: "CSV output for the report"), ago: 9) {
      ($0.isBot, $0.botName, $0.faceKey) = (true, "Dev", dev)
    }
    let heartbeat = row(
      "heartbeat", String(localized: "Region heartbeat retries"), host: box, agent: "codex", project: "relay-node",
      ago: 22)
    let grid = row("grid", String(localized: "Weekly habit grid view"), agent: "codex", ago: 48) {
      ($0.endedAt, $0.unread, $0.pullRequest) = (ms - 48 * minute, true, 208)
    }
    let tidy = row("tidy", String(localized: "Tidy the settings screen"), ago: 120) { $0.endedAt = ms - 120 * minute }

    var snapshot = SessionsSnapshot(
      needs: 5, running: 4, rows: [push, habits, migration, reminder, report, json, csv, export, heartbeat],
      onlineHosts: 2, finishedToday: 3, syncedAt: ms, hostNames: [mac: "MacBook Pro", box: "build-box"])
    snapshot.hostSystems = [mac: "macOS", box: "Linux"]
    snapshot.recent = [grid, tidy]
    let job = row("flaky", String(localized: "Fix the flaky streak test"), project: "habits-web", ago: 9)
    let report2 = row("csv", String(localized: "CSV output for the report"), ago: 9)
    snapshot.bots = [
      BotCard(
        hostId: mac, botId: "dev", name: "Dev", state: .needsYou, line: String(localized: "Change habits-web"),
        since: ms - minute, working: 2, jobs: [habits, report2], mainSessionId: "habits", hostName: "MacBook Pro",
        platform: "macOS"),
      BotCard(
        hostId: mac, botId: "argus", name: "Argus", state: .done, line: String(localized: "Nightly sweep is green"),
        said: String(
          localized: "All green. Two pull requests are waiting; read #208 first, it changes what a week starts on."),
        since: ms - 400 * minute, hostName: "MacBook Pro", platform: "macOS"),
      BotCard(
        hostId: box, botId: "ops", name: "Ops", state: .working, line: String(localized: "Renewing a certificate"),
        since: ms - 12 * minute, working: 1, jobs: [job, report2], hostName: "build-box", platform: "Linux"),
      BotCard(
        hostId: mac, botId: "atlas", name: "Atlas", state: .free, since: ms - 1500 * minute, hostName: "MacBook Pro",
        platform: "macOS"),
    ]
    snapshot.projects = [
      ProjectCard(
        hostId: mac, path: "~/habit-tracker", name: "habit-tracker", isRepo: true, needs: 1, working: 3, unread: 1,
        rows: [push, json, csv, export, grid], files: 4, added: 86, removed: 19, pullRequest: 208, updatedAt: ms,
        hostName: "MacBook Pro", platform: "macOS"),
      ProjectCard(
        hostId: mac, path: "~/habit-ios", name: "habit-ios", isRepo: true, needs: 1, unread: 1, rows: [reminder],
        updatedAt: ms - minute,
        hostName: "MacBook Pro", platform: "macOS"),
      ProjectCard(
        hostId: box, path: "~/notes-api", name: "notes-api", isRepo: true, needs: 1, rows: [migration],
        updatedAt: ms - 6 * minute,
        hostName: "build-box", platform: "Linux"),
      ProjectCard(
        hostId: box, path: "~/relay-node", name: "relay-node", isRepo: true, working: 1, rows: [heartbeat],
        updatedAt: ms - 22 * minute,
        hostName: "build-box", platform: "Linux"),
    ]
    return snapshot
  }
}
