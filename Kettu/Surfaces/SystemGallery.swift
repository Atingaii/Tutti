#if DEBUG
  import ActivityKit
  import Foundation
  import KettuKit
  import WidgetKit

  /// Fixtures for the surfaces outside the app, which a test host cannot make: launched with
  /// `-KettuGallery system`, the app writes the widgets' snapshots and, with `-KettuLive` naming
  /// states (`count`, `request`, `answer`, `running`, `ended`, `limit`, `follow-bot`, comma separated),
  /// starts those Live Activities itself, each state unsealed. `-KettuIslandMotion` sets how the
  /// closed island moves (`still`, `gentle`, `balanced`, `smooth`, `smoothest`). Debug builds only.
  enum SystemGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "system" }

    /// The host the fixtures name, as notifications name a host.
    private static let host = Relay.hostId(publicKey: Data("kettu-gallery".utf8))

    static func start() {
      guard isOn, let folder = AppGroup.container else { return }
      let now = Date.now.timeIntervalSince1970 * 1000
      var hosts = AppGroupFile.pushHosts(in: folder).read() ?? PushHosts()
      if hosts.host(host) == nil {
        hosts.hosts.append(
          PushHosts.Host(id: host, key: Data(), appId: "gallery", name: "MacBook Pro", platform: "darwin"))
        try? AppGroupFile.pushHosts(in: folder).write(hosts)
      }
      try? AppGroupFile.usage(in: folder).write(.sample(now: .now))
      try? AppGroupFile.sessions(in: folder).write(.sample(now: .now))
      if var choices = try? shareChoices(now: now) {
        choices.bots = SessionsSnapshot.sample(now: .now).bots?.map {
          ShareChoices.Bot(hostId: $0.hostId, botId: $0.botId, name: $0.name)
        }
        try? AppGroupFile.shareChoices(in: folder).write(choices)
      }
      if let motion = UserDefaults.standard.string(forKey: "KettuIslandMotion").flatMap(IslandMotion.init) {
        try? AppGroupFile.islandMotion(in: folder).write(motion)
      }
      let states = (UserDefaults.standard.string(forKey: "KettuLive") ?? "").split(separator: ",").map(String.init)
      Task {
        _ = await CardFixtures.shelf()
        WidgetCenter.shared.reloadAllTimelines()
        await startActivities(states, now: now)
      }
    }

    private static func startActivities(_ states: [String], now: Double) async {
      for activity in Activity<WaitingRequestsAttributes>.activities {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      for activity in Activity<FollowAttributes>.activities {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      for state in states {
        if let (what, now) = followed(state) {
          _ = try? Activity.request(attributes: what, content: ActivityContent(state: now, staleDate: nil))
          continue
        }
        let isStale = state == "paused"
        guard let content = content(state, now: now) else { continue }
        let attributes = WaitingRequestsAttributes(sealed: sealed(["kind": "activity"], now: now))
        do {
          _ = try Activity.request(
            attributes: attributes,
            content: ActivityContent(
              state: .init(sealed: sealed(content, now: now)),
              staleDate: isStale ? Date.now.addingTimeInterval(-60) : nil))
        } catch {
          print("Could not start the gallery's \(state) activity: \(error)")
        }
      }
    }

    private static func followed(_ state: String) -> (FollowAttributes, FollowState)? {
      let since = Date.now.addingTimeInterval(-729)
      let line = { (id: String, title: String, project: String) in
        FollowState.Line(id: id, title: title, detail: project, agentId: "claude-code")
      }
      switch state {
      case "follow-bot":
        return (
          FollowAttributes(subject: .bot(hostId: "sample-mac", botId: "dev"), name: "Dev", hostName: "MacBook Pro"),
          FollowState(
            phase: .working, count: 2, since: since,
            lines: [
              line("a", "Fix the flaky streak test", "habits-web"),
              line("b", "CSV output for the report", "habit-tracker"),
            ])
        )
      case "follow-project":
        return (
          FollowAttributes(
            subject: .project(hostId: "sample-mac", path: "~/habit-tracker"), name: "habit-tracker", isRepo: true),
          FollowState(
            phase: .working, count: 2,
            lines: [
              line("a", "JSON flag for habits report", ""), line("b", "CSV output for the report", ""),
            ])
        )
      case "follow-session":
        return (
          FollowAttributes(
            subject: .session(hostId: "sample-mac", sessionId: "s"), name: "JSON flag for habits report",
            agentId: "claude-code", projectName: "habit-tracker", isRepo: true, hostName: "MacBook Pro",
            platform: "macOS"),
          FollowState(phase: .working, line: "Run the test suite", count: 1, since: since, done: 2, total: 5)
        )
      default: return nil
      }
    }

    private static func content(_ state: String, now: Double) -> [String: JSONValue]? {
      let session: [String: JSONValue] = [
        "sessionId": "gallery-session", "title": "JSON flag for habits report", "agentId": "claude-code",
      ]
      switch state {
      case "count", "privacy":
        return ["kind": "waiting", "count": 2, "redacted": true]
      case "request":
        return session.merging(["kind": "waiting", "count": 2, "since": .double(now - 64_000)]) { _, b in b }
      case "answer":
        return session.merging([
          "kind": "waiting", "count": 2, "since": .double(now - 64_000),
          "body": "Run pnpm test streak --watch=false", "actionKind": "execute",
          "requestId": "gallery-request",
          "actions": [
            "allow": ["optionId": "allow", "label": "Allow"], "deny": ["optionId": "deny", "label": "Deny"],
          ],
        ]) { _, b in b }
      case "caution":
        return session.merging([
          "kind": "waiting", "count": 1, "since": .double(now - 45_000),
          "ask": "The agent says: Push a branch to GitHub",
          "body": "Run git push -u origin fix/streak-reset", "actionKind": "execute", "project": "habits-web",
          "caution": "Everyone in the repository will see it", "requestId": "gallery-caution",
          "actions": [
            "allow": ["optionId": "allow", "label": "Allow"], "deny": ["optionId": "deny", "label": "Deny"],
          ],
        ]) { _, b in b }
      case "q4":
        return session.merging([
          "kind": "waiting", "count": 1, "since": .double(now - 35_000),
          "body": "What should happen to the old reports?", "actionKind": "question", "requestId": "gallery-q4",
          "quickOptions": [
            "target": "question", "total": 5, "questionCount": 1, "multiSelect": false,
            "items": [
              ["id": "0", "label": "Keep them all", "style": "recommended"],
              ["id": "1", "label": "Delete after a month", "style": "normal"],
              ["id": "2", "label": "Move to the archive", "style": "normal"],
            ],
          ],
        ]) { _, b in b }
      case "faceid":
        return session.merging([
          "kind": "waiting", "count": 1, "since": .double(now - 45_000),
          "body": "Run pnpm deploy --prod", "actionKind": "execute",
          "requestId": "gallery-faceid", "requireFaceIDToAllow": true,
          "denyOnly": ["optionId": "deny", "label": "Deny"],
        ]) { _, b in b }
      case "edit", "triple":
        return session.merging([
          "kind": "waiting", "count": 1, "agentId": "codex", "title": "Fix midnight streak reset",
          "since": .double(now - 120_000), "body": "Edit src/streak/reset.ts", "actionKind": "edit",
          "diffAdded": 14, "diffRemoved": 3, "requestId": "gallery-edit",
          "quickOptions": [
            "target": "permission", "total": 3, "questionCount": 1, "multiSelect": false,
            "items": [
              ["id": "allow", "label": "Allow once", "style": "allow"],
              ["id": "deny", "label": "Deny", "style": "deny"],
              ["id": "always", "label": "Always allow in project", "style": "recommended"],
            ],
          ],
        ]) { _, b in b }
      case "q3":
        return session.merging([
          "kind": "waiting", "count": 1, "since": .double(now - 35_000),
          "body": "Which storage engine should cache sessions?", "actionKind": "question",
          "requestId": "gallery-q3",
          "quickOptions": [
            "target": "question", "total": 3, "questionCount": 1, "multiSelect": false,
            "items": [
              ["id": "0", "label": "SQLite WAL", "style": "recommended"],
              ["id": "1", "label": "JSON Snapshot", "style": "normal"],
              ["id": "2", "label": "In-memory only", "style": "normal"],
            ],
          ],
        ]) { _, b in b }
      case "feedback":
        return [
          "kind": "feedback", "tone": "allow", "agentId": "claude-code",
          "title": "Allowed once", "body": "pnpm test streak --watch=false",
          "feedbackPill": "Sent", "feedbackSubnote": "1 more waiting…",
        ]
      case "paused":
        return session.merging([
          "kind": "running", "turnStartedAt": .double(now - 2_000_000), "project": "habit-tracker",
        ]) { _, b in b }
      case "running":
        return session.merging([
          "kind": "running", "turnStartedAt": .double(now - 72_000), "project": "habit-tracker",
          "plan": [
            "done": 2, "total": 5, "current": "Run the test suite",
            "lastCompleted": "Update LiveActivityKeyStore",
          ],
          "runningCount": 2,
        ]) { _, b in b }
      case "running-bot":
        return [
          "kind": "running", "sessionId": "bot", "turnStartedAt": .double(now - 72_000), "project": .null,
          "title": "Dev", "agentId": "claude-code", "body": "pnpm test streak",
        ]
      case "running-tool":
        return session.merging([
          "kind": "running", "agentId": "codex", "title": "Speed up the sync job",
          "body": "cargo bench --workspace", "activityKind": "execute",
          "turnStartedAt": .double(now - 46_000), "project": "notes-api",
        ]) { _, b in b }
      case "running-plan":
        return session.merging([
          "kind": "running", "turnStartedAt": .double(now - 72_000), "project": "habit-tracker",
          "plan": ["done": 2, "total": 5, "current": "Run the test suite"],
        ]) { _, b in b }
      case "running-long":
        return session.merging([
          "kind": "running", "turnStartedAt": .double(now - 4_329_000), "project": "habit-tracker",
          "body": "pnpm test streak",
        ]) { _, b in b }
      case "running-privacy":
        return [
          "kind": "running", "sessionId": "gallery-session", "turnStartedAt": .double(now - 72_000),
          "redacted": true, "runningCount": 2,
        ]
      case "ended":
        return session.merging([
          "kind": "turn-ended", "body": "3 files changed", "workedMs": 64_000, "project": "habit-tracker",
          "dismissKey": "gallery-ended",
        ]) { _, b in b }
      case "error":
        return session.merging([
          "kind": "error", "agentId": "codex", "title": "Speed up the sync job",
          "body": "Command exited with code 1", "exitCode": 1, "project": "notes-api",
          "dismissKey": "gallery-error",
        ]) { _, b in b }
      case "limit":
        return [
          "kind": "limit", "agentId": "claude-code", "planLabel": "Claude Max", "label": "5-hour",
          "pausedSessions": 2, "resetsAt": .double(now + 98 * 60_000), "dismissKey": "gallery-limit",
        ]
      case "limit-soon":
        return [
          "kind": "limit", "agentId": "claude-code", "planLabel": "Claude Max", "label": "5-hour",
          "pausedSessions": 2, "resetsAt": .double(now + 24 * 60_000), "dismissKey": "gallery-limit",
        ]
      default: return nil
      }
    }

    private static func sealed(_ fields: [String: JSONValue], now: Double) -> String {
      var json: [String: JSONValue] = [
        "v": 1, "host": .string(host), "hostName": "MacBook Pro", "at": .double(now), "tag": "gallery",
      ]
      json.merge(fields) { _, new in new }
      let data = (try? JSONEncoder().encode(JSONValue.object(json))) ?? Data()
      return "gallery:" + data.base64EncodedString()
    }

    /// MacBook Pro with its projects and recent sessions, and Studio PC offline.
    private static func shareChoices(now: Double) throws -> ShareChoices {
      let mac = HostInfo(id: "sample-mac", name: "MacBook Pro", kind: .laptop, system: "macOS")
      let studio = HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows")
      let build = HostInfo(id: "sample-box", name: "build-box", kind: .server, system: "Linux")
      let projects = try ["habit-tracker", "habits-web", "notes-api"].enumerated().map { index, name in
        let json: JSONValue = [
          "path": .string("/Users/sam/Dev/\(name)"), "name": .string(name), "missing": false,
          "lastOpenedAt": .double(now - Double(index) * 60_000),
        ]
        return try json.decode(as: Project.self)
      }
      func session(_ host: String, _ id: String, _ title: String, _ project: String, ago minutes: Double) throws
        -> ShareChoices.Session
      {
        let json: JSONValue = [
          "id": .string(id), "agentId": "claude-code", "projectPath": .string("/Users/sam/Dev/\(project)"),
          "scratch": false, "title": .string(title), "status": "ready", "attention": "none", "permissionCount": 0,
          "createdAt": .double(now - minutes * 60_000), "updatedAt": .double(now - minutes * 60_000),
          "origin": "user", "missing": false,
        ]
        return ShareChoices.Session(
          hostId: host, summary: try json.decode(as: SessionSummary.self), projectName: project)
      }
      let agents = [
        ShareChoices.Agent(id: "claude-code", name: "Claude Code"), ShareChoices.Agent(id: "codex", name: "Codex"),
      ]
      return ShareChoices(
        hosts: [
          (
            mac,
            (
              projects,
              [
                try session("sample-mac", "s1", "Fix midnight streak reset", "habit-tracker", ago: 2),
                try session("sample-mac", "s2", "JSON flag for habits report", "habit-tracker", ago: 30),
              ], agents, ["/Users/sam/Dev/habit-tracker": "claude-code"]
            ), false
          ),
          (
            build,
            (
              [projects[2]], [try session("sample-box", "s3", "Speed up the sync job", "notes-api", ago: 50)],
              agents, ["/Users/sam/Dev/notes-api": "claude-code"]
            ), false
          ),
          (studio, (projects, [], agents, [:]), true),
        ], previous: nil)
    }
  }
#endif
