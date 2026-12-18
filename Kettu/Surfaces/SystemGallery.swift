#if DEBUG
  import ActivityKit
  import Foundation
  import KettuKit
  import WidgetKit

  /// Fixtures for the surfaces outside the app, which a test host cannot make: launched with
  /// `-KettuGallery system`, the app writes the widgets' snapshots and, with `-KettuLive` naming
  /// states (`count`, `request`, `answer`, `running`, `ended`, `limit`, comma separated), starts
  /// those Live Activities itself, each state unsealed. Debug builds only.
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
      try? AppGroupFile.usage(in: folder).write(usage(now: now))
      try? AppGroupFile.sessions(in: folder).write(sessions(now: now))
      try? AppGroupFile.shareChoices(in: folder).write(shareChoices(now: now))
      WidgetCenter.shared.reloadAllTimelines()
      let states = (UserDefaults.standard.string(forKey: "KettuLive") ?? "").split(separator: ",").map(String.init)
      Task { await startActivities(states, now: now) }
    }

    private static func startActivities(_ states: [String], now: Double) async {
      for activity in Activity<WaitingRequestsAttributes>.activities {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      for state in states {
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
      case "running-tool":
        return session.merging([
          "kind": "running", "agentId": "codex", "title": "Speed up the sync job",
          "body": "cargo bench --workspace", "activityKind": "execute",
          "turnStartedAt": .double(now - 46_000), "project": "notes-api",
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

    private static func usage(now: Double) -> UsageSnapshot {
      let hour = 3_600_000.0
      func limit(_ window: String, _ label: String, _ used: Double, resets: Double, reached: Bool = false) -> JSONValue
      {
        [
          "window": .string(window), "label": .string(label), "usedPercent": .double(used),
          "resetsAt": .double(now + resets), "state": .string(reached ? "reached" : "ok"),
          "observedAt": .double(now - 3 * 60_000),
        ]
      }
      func agent(
        _ id: String, _ name: String, _ plan: String, tier: String?, _ limits: [JSONValue], resets: Int? = nil
      ) -> AgentStatus? {
        var json: [String: JSONValue] = [
          "id": .string(id), "name": .string(name),
          "harnessId": .string(id.split(separator: "~").first.map(String.init) ?? id),
          "harnessName": .string(name), "state": "ready", "signIn": "signed-in",
          "capabilities": ["reports": true, "account": true],
          "account": ["kind": "account", "label": .string(plan), "tier": tier.map(JSONValue.string) ?? .null],
          "limits": .array(limits),
        ]
        if let resets {
          json["resets"] = ["count": .int(resets), "observedAt": .double(now - 3 * 60_000)]
        }
        return try? JSONValue.object(json).decode(as: AgentStatus.self)
      }
      let agents = [
        agent(
          "codex", "Codex", "ChatGPT Plus", tier: "Plus",
          [
            limit("seven_day", "weekly", 96, resets: 60 * hour),
            limit("five_hour", "5-hour", 100, resets: 2 * hour, reached: true),
          ],
          resets: 1),
        agent(
          "claude-code~personal", "Personal", "Claude Max", tier: "Max",
          [limit("seven_day", "weekly", 84, resets: 74 * hour), limit("five_hour", "5-hour", 39, resets: 1.6 * hour)]),
        agent(
          "claude-code~company", "Company", "Claude Ultra", tier: "Ultra",
          [limit("seven_day", "weekly", 90, resets: 52 * hour), limit("five_hour", "5-hour", 5, resets: 4 * hour)]),
        agent(
          "antigravity", "Antigravity", "Google AI Pro", tier: "Pro",
          [limit("seven_day", "weekly", 18, resets: 120 * hour), limit("five_hour", "5-hour", 42, resets: 2.5 * hour)]),
      ]
      var snapshot = UsageSnapshot(hosts: [("gallery", agents.compactMap(\.self))], previous: nil)
      snapshot.hostNames = ["gallery": "MacBook Pro"]
      snapshot.hostSystems = ["gallery": "macOS"]
      snapshot.todayTokens = 398_200_000
      return snapshot
    }

    /// MacBook Pro with its projects and recent sessions, and Studio PC offline.
    private static func shareChoices(now: Double) throws -> ShareChoices {
      let mac = HostInfo(id: "gallery", name: "MacBook Pro", kind: .laptop, system: "macOS")
      let studio = HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows")
      let build = HostInfo(id: "gallery-build", name: "build-box", kind: .server, system: "Linux")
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
                try session("gallery", "s1", "Fix midnight streak reset", "habit-tracker", ago: 2),
                try session("gallery", "s2", "JSON flag for habits report", "habit-tracker", ago: 30),
              ], agents
            ), false
          ),
          (
            build,
            (
              [projects[2]], [try session("gallery-build", "s3", "Speed up the sync job", "notes-api", ago: 50)],
              agents
            ), false
          ),
          (studio, (projects, [], agents), true),
        ], previous: nil)
    }

    private static func sessions(now: Double) -> SessionsSnapshot {
      SessionsSnapshot(
        needs: 2, running: 2,
        rows: [
          .init(
            hostId: "gallery", itemId: "a", title: "Fix midnight streak reset", agentId: "claude-code", waits: true,
            line: "Run pnpm test streak --watch=false", since: now - 2 * 60_000,
            hostName: "MacBook Pro", platform: "macOS", isCommand: true),
          .init(
            hostId: "gallery", itemId: "b", isTask: true, title: "Export shortcut",
            steps: [.done, .needsYou, .notReached, .notReached, .notReached, .notReached], waits: true,
            line: "Design is waiting for you", since: now - 8 * 60_000,
            hostName: "MacBook Pro", platform: "macOS"),
          .init(
            hostId: "gallery", itemId: "c", title: "JSON flag for habits report", agentId: "claude-code", waits: false,
            line: "Run the test suite", since: now - 4 * 60_000,
            hostName: "MacBook Pro", platform: "macOS", planDone: 2, planTotal: 5),
          .init(
            hostId: "gallery-build", itemId: "d", title: "Speed up the sync job", agentId: "codex", waits: false,
            line: "cargo bench --workspace", since: now - 12 * 60_000,
            hostName: "build-box", platform: "Linux", isCommand: true),
        ],
        onlineHosts: 2, finishedToday: 6, syncedAt: now - 60_000)
    }
  }
#endif
