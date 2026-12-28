#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// Two computers whose sessions each wait on a request of another kind, a workflow task waiting
  /// for a review, a Bot's work session and a routine's run waiting too, sessions at work, a failed
  /// one and a finished one, for the request bar's kinds and the Overview's states a test host
  /// cannot reach; with projects in each computer's order, for every state of a project's row, and
  /// Bots with each mark of their avatars. Every answer goes through. A Debug build launched with
  /// `-KettuGallery home` opens the app on them; with `-KettuGallery home-one`, on the same
  /// computers with only one request; with `-KettuGallery home-bots`, with work two Bots put in the
  /// MacBook's projects; with `-KettuGallery home-gaps`, with the MacBook's sessions, and the other
  /// computer's agents and one of its projects, unreadable, until Retry for all but the project;
  /// with `-KettuGallery home-offline`, on two computers that cannot be reached and never sent their
  /// lists; with `-KettuGallery overview`, on one computer with the Overview frames' six rows. None is in a
  /// Release build.
  enum HomeGallery {
    private static let modes: Set<String> = [
      "home", "home-one", "home-ready", "home-bots", "home-gaps", "home-offline", "home-pins", "home-tree",
      "overview", "inbox", "inbox-empty", "inbox-read", "inbox-sent", "inbox-todo", "inbox-fail", "inbox-bot",
      "inbox-sheet", "inbox-pick", "inbox-handoff", "inbox-library", "inbox-routines",
    ]
    static var isOn: Bool { page.map { modes.contains($0) } ?? false || NewSessionGallery.isOn }
    private static var page: String? { UserDefaults.standard.string(forKey: "KettuGallery") }
    private static var overviewOnly: Bool { page == "overview" }
    /// Only the command waits, for the bar with one request.
    private static var oneOnly: Bool { page == "home-one" }
    /// Zero waiting requests with ready sessions remaining.
    private static var readyOnly: Bool { page == "home-ready" }
    /// The user's own sessions beside the many two Bots work in.
    private static var botsOnly: Bool { page == "home-bots" }
    /// Global, per-computer, and in-project pins across three computers (one offline).
    private static var pinsOnly: Bool { page == "home-pins" }
    /// Sessions with folded, auto-expanded running/waiting, and 2-level nested child sub-sessions.
    private static var treeOnly: Bool { page == "home-tree" }
    /// Lists that cannot be read, on computers that are connected.
    private static var gaps: Bool { page == "home-gaps" }
    /// Optional primary host display name override for screenshot verification (e.g. `m5-max.local`).
    private static var hostNameOverride: String? { UserDefaults.standard.string(forKey: "KettuHomeHostName") }
    /// Optional host filter id to apply on launch (e.g. `gallery-macbook`).
    private static var hostFilterOverride: String? { UserDefaults.standard.string(forKey: "KettuHomeHostFilter") }
    /// Optional layout override on launch (`computer` or `flat`).
    private static var layoutOverride: String? { UserDefaults.standard.string(forKey: "KettuHomeLayout") }
    /// Optional detail page to open on launch (e.g. `host` opens the filtered/primary host dashboard).
    private static var detailOverride: String? { UserDefaults.standard.string(forKey: "KettuHomeDetail") }
    /// When true in `home-pins`, omits `sidebarPins` on Workstation to verify the legacy host menu state.
    private static var pinLegacy: Bool { UserDefaults.standard.bool(forKey: "KettuHomePinLegacy") }
    /// Optional session id whose swipe pin picker opens automatically on launch (for screenshot verification).
    private static var openPinSession: String? { UserDefaults.standard.string(forKey: "KettuHomeOpenPin") }
    /// Optional session id to open on launch (for verifying the session page's Pin menu).
    private static var openSessionId: String? { UserDefaults.standard.string(forKey: "KettuHomeOpenSession") }

    @MainActor static func stage(_ app: AppModel) {
      if NewSessionGallery.isOn { return NewSessionGallery.stage(app) }
      if let raw = layoutOverride, let layout = HomeProjectLayout(rawValue: raw) {
        app.homeProjectLayout = layout
      }
      if let filter = hostFilterOverride, app.hosts.contains(where: { $0.id == filter }) {
        app.hostFilter = filter
      } else if pinsOnly && hostFilterOverride == nil {
        app.hostFilter = nil
      }
      if detailOverride == "host", let hostId = app.hostFilter ?? app.hosts.first?.id {
        app.open(.host(hostId))
      } else if detailOverride == "project", let hostId = app.hostFilter ?? app.hosts.first?.id {
        Task { @MainActor in
          for _ in 0..<120 {
            if app.host(hostId)?.loaded == true { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.project(hostId: hostId, path: tracker))
        }
      } else if detailOverride == "sessions", let hostId = app.hostFilter ?? app.hosts.first?.id {
        Task { @MainActor in
          for _ in 0..<120 {
            if app.host(hostId)?.loaded == true { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.hostSessions(hostId, filter: .all))
        }
      }
      if let targetId = openPinSession {
        Task { @MainActor in
          for _ in 0..<120 {
            if let host = app.hosts.first(where: { $0.summary(targetId) != nil }),
              let summary = host.summary(targetId)
            {
              app.pinning = PinPickerTarget(subject: .session(host, summary))
              break
            }
            try? await Task.sleep(for: .milliseconds(100))
          }
        }
      }
      if let sessionId = openSessionId {
        Task { @MainActor in
          for _ in 0..<120 {
            if let host = app.hosts.first(where: { $0.summary(sessionId) != nil }) {
              app.open(SessionRef(hostId: host.id, sessionId: sessionId))
              break
            }
            try? await Task.sleep(for: .milliseconds(100))
          }
        }
      }
      switch page {
      case "inbox", "inbox-empty":
        app.section = .inbox
      case "inbox-library":
        app.section = .library
      case "inbox-routines":
        app.section = .library
        app.paths[.home] = [.routines(hostId: nil)]
      case "inbox-sheet":
        app.section = .inbox
        Task { @MainActor in
          for _ in 0..<120 {
            if !app.requests.items(in: app).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.openNeeds()
        }
      case "inbox-read":
        app.section = .inbox
        Task { @MainActor in
          let sender = AgentInboxSender(kind: .session, id: "g-ready")
          for _ in 0..<120 {
            if app.agentInbox.senderThread(hostId: "gallery-macbook", sender: sender) != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.inboxDetail(.sender(hostId: "gallery-macbook", sender: sender)))
        }
      case "inbox-sent":
        app.section = .inbox
        Task { @MainActor in
          let sender = AgentInboxSender(kind: .session, id: "g-ready")
          for _ in 0..<120 {
            if app.agentInbox.senderThread(hostId: "gallery-macbook", sender: sender) != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.agentInbox.seedSentReplyForGallery(
            hostId: "gallery-macbook", sender: sender, text: "Merge it",
            at: Date.now.timeIntervalSince1970 * 1000)
          app.open(.inboxDetail(.sender(hostId: "gallery-macbook", sender: sender)))
        }
      case "inbox-todo":
        app.section = .inbox
        Task { @MainActor in
          let sender = AgentInboxSender(kind: .routine, id: "r-deps")
          for _ in 0..<120 {
            if app.agentInbox.senderThread(hostId: "gallery-box", sender: sender) != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.inboxDetail(.sender(hostId: "gallery-box", sender: sender)))
        }
      case "inbox-fail":
        app.section = .inbox
        Task { @MainActor in
          let sender = AgentInboxSender(kind: .routine, id: "r-sweep")
          for _ in 0..<120 {
            if app.agentInbox.senderThread(hostId: "gallery-macbook", sender: sender) != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.inboxDetail(.sender(hostId: "gallery-macbook", sender: sender)))
        }
      case "inbox-bot":
        app.section = .inbox
        Task { @MainActor in
          for _ in 0..<120 {
            if app.host("gallery-macbook")?.bot("b-scout") != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.bot(BotRef(hostId: "gallery-macbook", botId: "b-scout")))
        }
      case "inbox-pick":
        app.section = .inbox
        Task { @MainActor in
          for _ in 0..<120 {
            if app.agentInbox.item(hostId: "gallery-macbook", itemId: "msg-pick") != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.inboxDetail(.message(hostId: "gallery-macbook", itemId: "msg-pick")))
        }
      case "inbox-handoff":
        app.section = .inbox
        Task { @MainActor in
          for _ in 0..<120 {
            if app.agentInbox.item(hostId: "gallery-macbook", itemId: "msg-handoff") != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.inboxDetail(.message(hostId: "gallery-macbook", itemId: "msg-handoff")))
        }
      default:
        break
      }
    }

    static func hosts() -> [HostModel] {
      if NewSessionGallery.isOn { return NewSessionGallery.hosts() }
      if page == "home-offline" { return awayHosts() }
      if pinsOnly { return pinHosts() }
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      var mac = base
      var box = base
      let macAll =
        overviewOnly
        ? overviewSessions
        : botsOnly
          ? botSessions
          : treeOnly
            ? treeSessions
            : macSessions + [botWork] + working(grid: "Paginate GET /notes", sync: "Benchmark the batch writer")
      let emptyInbox = page == "inbox-empty"
      let macList =
        (readyOnly || emptyInbox)
        ? macAll.filter { $0.entry == nil }
        : oneOnly ? macAll.filter { $0.entry == nil || $0.id == "g-command" } : macAll
      let boxList =
        overviewOnly
        ? [] : (oneOnly || readyOnly || emptyInbox) ? boxSessions.filter { $0.entry == nil } : boxSessions
      mac["sessions.list"] = .array(macList.map { $0.summary(now) })
      box["sessions.list"] = .array(boxList.map { $0.summary(now) })
      mac["tasks.list"] = (oneOnly || readyOnly || emptyInbox) ? [] : .array([.object(taskSummary(now))])
      let runWaits = !overviewOnly && !oneOnly && !readyOnly && !emptyInbox && !treeOnly
      if page == "inbox-library" {
        let demoRoutines = RoutinesGallery.demo()
        mac["routines.list"] = ["routines": librarySampleRoutines(now), "problem": nil]
        box["routines.list"] = ["routines": [], "problem": nil]
        _ = demoRoutines
      } else {
        mac["routines.list"] = ["routines": runWaits ? [sweepRoutine(now)] : [], "problem": nil]
        box["routines.list"] = ["routines": [], "problem": nil]
      }
      if runWaits { mac["sessions.requests#\(sweep.id)"] = sweep.requests(now) }
      for method in answerMethods {
        mac[method] = .null
        box[method] = .null
      }
      if !overviewOnly {
        mac["projects.list"] = projects(macProjects)
        box["projects.list"] = projects(boxProjects)
        mac["projects.noProject"] = ["pinnedAt": nil, "sessionSort": "activity", "sessionOrder": []]
        box["projects.noProject"] = ["pinnedAt": nil, "sessionSort": "activity", "sessionOrder": []]
        mac["projects.move"] = .null
        box["projects.move"] = .null
        if treeOnly, case .object(let botPayload) = bots(now), case .array(let allBots)? = botPayload["bots"],
          let firstBot = allBots.first
        {
          mac["bots.list"] = ["bots": .array([firstBot]), "requests": [], "channels": []]
        } else {
          mac["bots.list"] = bots(now)
        }
      }
      box["tasks.list"] = []
      mac["tasks.get#\(taskId)"] = taskView(now)
      mac["git.pullRequest"] = readyPullRequest(now)
      mac["artifacts.list"] = [readyArtifact(now)]
      mac["agentInbox.list"] = emptyInbox ? ["items": [], "muted": []] : galleryAgentInbox(now, host: "mac")
      box["agentInbox.list"] = emptyInbox ? ["items": [], "muted": []] : galleryAgentInbox(now, host: "box")
      mac["agentInbox.markAllRead"] = ["count": 3]
      box["agentInbox.markAllRead"] = ["count": 1]
      mac["agentInbox.mute"] = ["muted": []]
      box["agentInbox.mute"] = ["muted": []]
      mac["agentInbox.removeSender"] = ["removedIds": [], "undoUntil": .double(now + 10_000)]
      box["agentInbox.removeSender"] = ["removedIds": [], "undoUntil": .double(now + 10_000)]
      mac["agentInbox.restoreSender"] = ["items": []]
      box["agentInbox.restoreSender"] = ["items": []]
      for session in macList {
        mac["sessions.requests#\(session.id)"] = session.requests(now)
        mac["sessions.outputs#\(session.id)"] = session.outputs(now)
      }
      for session in boxList {
        box["sessions.requests#\(session.id)"] = session.requests(now)
        box["sessions.outputs#\(session.id)"] = session.outputs(now)
      }
      if gaps, case .array(let projects)? = box["projects.list"] {
        box["projects.list"] = .array(projects + [["path": "/srv/unnamed"]])
      }
      let macChannel = FixtureChannel(answers: mac, offline: false)
      let macbook = HostModel(
        info: HostInfo(
          id: "gallery-macbook", name: hostNameOverride ?? "MacBook Pro", kind: .laptop, system: "macOS",
          version: "0.2.4"),
        channel: gaps ? BrokenListChannel(macChannel, breaks: "sessions.list") : macChannel)
      if overviewOnly { return [macbook] }
      let boxChannel = FixtureChannel(answers: box, offline: false)
      return [
        macbook,
        HostModel(
          info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: gaps ? BrokenListChannel(boxChannel, breaks: "agents.list") : boxChannel),
      ]
    }

    /// Three made-up computers exercising global, per-computer, and in-project pins for Bots,
    /// projects, No project, sessions, and tasks, plus an offline computer whose pinned row stays
    /// faded in Pinned.
    private static func pinHosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()

      func projectJSON(
        _ path: String,
        name: String,
        order: Int,
        pinnedAt: Double? = nil,
        pinScope: String? = nil,
        icon: JSONValue = .null
      ) -> JSONValue {
        [
          "path": .string(path), "name": .string(name), "icon": icon, "folders": [.string(path)], "missing": false,
          "lastOpenedAt": .double(now - Double(order) * 60_000),
          "pinnedAt": pinnedAt.map(JSONValue.double) ?? .null,
          "pinScope": pinScope.map(JSONValue.string) ?? .null,
          "archivedAt": nil, "order": .int(order), "sessionSort": "activity", "sessionOrder": [],
          "repositories": [["path": .string(path), "name": "root", "source": "root", "git": true]],
        ]
      }

      func botJSON(
        _ id: String,
        _ name: String,
        _ preset: String,
        _ palette: String,
        status: String,
        active: Int = 0,
        needs: Int = 0,
        unread: Bool = false,
        summary: String,
        ageHours: Double
      ) -> JSONValue {
        [
          "id": .string(id), "name": .string(name), "handle": .string(id), "description": .string(summary),
          "avatar": ["kind": "preset", "preset": .string(preset), "palette": .string(palette)],
          "agentId": "claude-code", "model": "claude-opus-4-7", "effort": nil, "targets": [],
          "scope": ["level": "edit", "web": true],
          "limits": [
            "maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null, "maxUnattendedRounds": .null,
          ],
          "paused": false, "mainSessionId": nil, "createdAt": .double(now - ageHours * 3_600_000),
          "updatedAt": .double(now - 60_000), "roleMarkdown": "", "status": .string(status), "unread": .bool(unread),
          "activeCount": .int(active), "needsYouCount": .int(needs), "pendingHostCount": 0,
          "todayCount": 0, "memoryCount": 0, "lastActivityAt": .double(now - 60_000),
        ]
      }

      func stubSession(
        _ id: String,
        title: String,
        agent: String = "claude-code",
        project: String?,
        branch: String? = nil,
        pinnedAt: Double? = nil,
        pinScope: String? = nil,
        minutes: Double,
        running: Bool = false,
        seen: Bool = false
      ) -> JSONValue {
        let at = running ? now - 10_000 : now - minutes * 60_000
        return [
          "id": .string(id), "agentId": .string(agent),
          "projectPath": .string(project ?? "/Users/me/.kettu/scratch/\(id)"),
          "scratch": .bool(project == nil), "title": .string(title),
          "status": .string(running ? "running" : "closed"),
          "attention": .string(running || seen ? "none" : "unread"),
          "permissionCount": 0,
          "createdAt": .double(at - 600_000), "updatedAt": .double(at),
          "parentId": nil, "origin": "user", "bot": nil, "routine": nil, "task": nil,
          "description": nil, "missing": false, "branch": branch.map(JSONValue.string) ?? .null,
          "pr": nil, "prs": [], "cache": nil, "model": nil,
          "pinnedAt": pinnedAt.map(JSONValue.double) ?? .null,
          "pinScope": pinScope.map(JSONValue.string) ?? .null,
          "archivedAt": nil, "acpSessionId": nil, "plan": nil,
          "turnStartedAt": running ? .double(now - minutes * 60_000) : .null,
          "activity": nil, "phase": nil,
          "lastTurn": running ? .null : ["reason": "end_turn", "endedAt": .double(at)],
        ]
      }

      func sessionSnapshot(_ id: String, title: String, project: String) -> JSONValue {
        [
          "session": [
            "id": .string(id), "agentId": "claude-code", "projectPath": .string(project),
            "acpSessionId": .string("acp-\(id)"), "status": "ready", "title": .string(title),
            "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil,
            "turnStartUsed": nil, "createdAt": .double(now - 3_600_000), "updatedAt": .double(now - 60_000),
            "parentId": nil, "origin": "user", "subagent": nil, "routine": nil, "queue": [], "queuePaused": false,
          ],
          "entries": [
            [
              "kind": "user", "id": "u-1", "at": .double(now - 300_000),
              "content": [["type": "text", "text": "Summarize the release changes for v2.3."]],
            ],
            [
              "kind": "agent", "id": "a-1", "at": .double(now - 120_000),
              "markdown": "Three highlights are ready for v2.3: three-tier pricing, faster search, and upload fixes.",
            ],
          ],
          "seq": 2,
          "hostNow": .double(now),
        ]
      }

      func commonAnswers() -> [String: JSONValue] {
        var ans = base
        for method in answerMethods { ans[method] = .null }
        ans["sessions.watch"] = .null
        ans["sessions.unwatch"] = .null
        ans["sessions.show"] = .null
        ans["routines.list"] = ["routines": [], "problem": nil]
        ans["tasks.list"] = []
        ans["agentInbox.list"] = ["items": []]
        ans["artifacts.list"] = []
        return ans
      }

      // 1. MacBook Pro (macOS, connected, sidebarPins: true)
      var mac = commonAnswers()
      let macDocs = "/Users/me/Dev/docs-site"
      let macDesign = "/Users/me/Dev/design-notes"
      let macLanding = "/Users/me/Dev/landing-page"
      let macMobile = "/Users/me/Dev/mobile-kit"
      mac["projects.list"] = .array([
        projectJSON(macDocs, name: "docs-site", order: 0, pinnedAt: now - 3_000_000, pinScope: "sidebar"),
        projectJSON(macDesign, name: "design-notes", order: 1, pinnedAt: now - 4_000_000),
        projectJSON(macLanding, name: "landing-page", order: 2),
        projectJSON(macMobile, name: "mobile-kit", order: 3),
      ])
      mac["projects.noProject"] = [
        "pinnedAt": nil, "sidebarPins": true, "sessionSort": "activity", "sessionOrder": [],
      ]
      mac["bots.list"] = [
        "bots": [
          botJSON(
            "b-release", "Release helper", "fox", "fox", status: "idle",
            summary: "Shipped v2.3.1", ageHours: 240),
          botJSON(
            "b-weekly", "Weekly report", "owl", "indigo", status: "idle", unread: true,
            summary: "Week 51 draft is ready", ageHours: 160),
        ],
        "requests": [],
        "channels": [],
      ]
      mac["bots.groups"] = [
        "groups": [],
        "members": [:],
        "pins": [
          "b-release": ["pinnedAt": .double(now - 5_000_000), "pinScope": "sidebar"],
          "b-weekly": ["pinnedAt": .double(now - 3_000_000)],
        ],
      ]
      mac["sessions.list"] = .array([
        stubSession(
          "s-notes", title: "Write v2.3 release notes", project: macDesign, branch: "docs/v2.3",
          pinnedAt: now - 4_500_000, pinScope: "sidebar", minutes: 15),
        stubSession(
          "s-pricing", title: "Three-tier pricing page", agent: "codex", project: macLanding, branch: "feat/pricing",
          pinnedAt: now - 3_600_000, pinScope: "project", minutes: 120, seen: true),
        stubSession(
          "s-paint", title: "Check homepage first paint", project: macLanding, branch: "perf/first-paint",
          minutes: 4, running: true),
        stubSession(
          "s-passkey", title: "Passkey sign-in support", agent: "codex", project: macLanding, branch: "feat/passkey",
          minutes: 20, seen: true),
        stubSession(
          "s-todos", title: "Sort this week's to-dos", agent: "codex", project: nil, minutes: 180, seen: true),
      ])
      mac["sessions.open#s-notes"] = sessionSnapshot("s-notes", title: "Write v2.3 release notes", project: macDesign)
      mac["sessions.open#s-pricing"] = sessionSnapshot(
        "s-pricing", title: "Three-tier pricing page", project: macLanding)

      // 2. Workstation (Linux, connected, sidebarPins: true unless `-KettuHomePinLegacy YES`)
      var work = commonAnswers()
      let workApi = "/home/me/api-server"
      let workInfra = "/home/me/infra"
      work["projects.list"] = .array([
        projectJSON(
          workApi, name: "api-server", order: 0, pinnedAt: now - 3_500_000,
          pinScope: pinLegacy ? nil : "sidebar"),
        projectJSON(workInfra, name: "infra", order: 1),
      ])
      work["projects.noProject"] =
        pinLegacy
        ? ["pinnedAt": nil, "sessionSort": "activity", "sessionOrder": []]
        : ["pinnedAt": nil, "sidebarPins": true, "sessionSort": "activity", "sessionOrder": []]
      work["bots.list"] = [
        "bots": [
          botJSON(
            "b-review", "Store review", "compass", "violet", status: "needs_you", needs: 1,
            summary: "Confirm 3 screenshots", ageHours: 200),
          botJSON(
            "b-watch", "Night watch", "spark", "amber", status: "running", active: 2,
            summary: "Checking CI and deps", ageHours: 120),
        ],
        "requests": [],
        "channels": [],
      ]
      work["bots.groups"] = [
        "groups": [],
        "members": [:],
        "pins": pinLegacy ? [:] : ["b-review": ["pinnedAt": .double(now - 4_000_000), "pinScope": "sidebar"]],
      ]
      work["sessions.list"] = .array([
        stubSession(
          "s-search", title: "Speed up search API", project: workApi, branch: "perf/search", minutes: 1_440,
          seen: true),
        stubSession(
          "s-timeout", title: "Investigate occasional timeouts", agent: "codex", project: workApi,
          minutes: 6, running: true),
        stubSession(
          "s-db", title: "Upgrade database driver", agent: "codex", project: workInfra, branch: "chore/db-driver",
          pinnedAt: now - 2_500_000, pinScope: pinLegacy ? nil : "sidebar", minutes: 120, seen: true),
        stubSession(
          "s-metrics", title: "Audit relay metrics", project: workInfra, branch: "chore/metrics",
          pinnedAt: now - 2_000_000, pinScope: nil, minutes: 90, seen: true),
        stubSession(
          "s-tls", title: "Auto-renew TLS certificates", agent: "codex", project: workInfra, branch: "ops/tls",
          minutes: 240, seen: true),
      ])
      work["sessions.open#s-db"] = sessionSnapshot("s-db", title: "Upgrade database driver", project: workInfra)
      work["sessions.open#s-tls"] = sessionSnapshot("s-tls", title: "Auto-renew TLS certificates", project: workInfra)

      // 3. build-01 (Linux, offline after initial cache load, with a globally pinned session)
      var build = commonAnswers()
      let buildCi = "/srv/ci-images"
      build["projects.list"] = .array([
        projectJSON(buildCi, name: "ci-images", order: 0)
      ])
      build["projects.noProject"] = [
        "pinnedAt": nil, "sidebarPins": true, "sessionSort": "activity", "sessionOrder": [],
      ]
      build["bots.list"] = [
        "bots": [
          botJSON(
            "b-digest", "Log digest", "anvil", "slate", status: "idle",
            summary: "No new errors last night", ageHours: 90)
        ],
        "requests": [],
        "channels": [],
      ]
      build["bots.groups"] = ["groups": [], "members": [:], "pins": [:]]
      build["sessions.list"] = .array([
        stubSession(
          "s-layers", title: "Trim container image layers", project: buildCi,
          pinnedAt: now - 1_500_000, pinScope: "sidebar", minutes: 2_880, seen: true),
        stubSession(
          "s-cache", title: "Prune stale build cache", project: buildCi, minutes: 3_600, seen: true),
      ])

      return [
        HostModel(
          info: HostInfo(
            id: "gallery-macbook", name: hostNameOverride ?? "MacBook Pro", kind: .laptop, system: "macOS",
            version: "0.2.4"),
          channel: FixtureChannel(answers: mac, offline: false)),
        HostModel(
          info: HostInfo(
            id: "gallery-workstation", name: "Workstation", kind: .desktop, system: "Linux",
            version: pinLegacy ? "0.2.0" : "0.2.4"),
          channel: FixtureChannel(answers: work, offline: false)),
        HostModel(
          info: HostInfo(id: "gallery-build", name: "build-01", kind: .server, system: "Linux", version: "0.2.4"),
          channel: FixtureChannel(answers: build, offline: true)),
      ]
    }

    /// Real channels to addresses where nothing answers, so each try and Retry takes its rounds.
    private static func awayHosts() -> [HostModel] {
      let key = NoiseKeyPair()
      return [("MacBook Pro", "darwin"), ("build-box", "linux")].map { name, platform in
        let host = KnownHost(
          name: name, publicKey: NoiseKeyPair().publicKey, addresses: [DirectAddress(host: "192.0.2.1", port: 9)],
          platform: platform)
        return HostModel(
          info: host.info,
          channel: RemoteChannel(
            host: host, client: ClientInfo(version: "0.0.0", platform: "ios"), deviceKey: { key },
            connect: { _ in
              try await Task.sleep(for: .seconds(2))
              throw URLError(.cannotConnectToHost)
            }))
      }
    }

    /// One of its lists is no JSON until it is asked for again, which takes a moment.
    private final class BrokenListChannel: HostChannel {
      private let whole: FixtureChannel
      private let method: String
      private let asked = Mutex(false)

      init(_ whole: FixtureChannel, breaks method: String) {
        self.whole = whole
        self.method = method
      }

      func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        guard method == self.method else { return try await whole.request(method, params) }
        let again = asked.withLock { asked in
          defer { asked = true }
          return asked
        }
        guard again else {
          throw HostRequestError(code: "internal", message: "", reply: ReplyFailure(stage: .parse, code: "3840"))
        }
        try await Task.sleep(for: .seconds(1.5))
        return try await whole.request(method, params)
      }

      func messages() -> AsyncStream<ChannelMessage> { whole.messages() }
    }

    /// A session waiting on one request, asked `minutes` ago after its turn worked `turn` minutes;
    /// without one, a session whose `turn`-minute turn ended or failed `minutes` ago, unread unless
    /// it hangs under another, or one whose turn started `minutes` ago and runs. One without a
    /// project is scratch.
    private struct Session {
      enum Run { case asks, ended, failed, running }

      let id: String
      let title: String
      var agent = "claude-code"
      let project: String?
      var branch: String?
      var pr: Int?
      var parent: String?
      var pinned = false
      var pinScope: String?
      let minutes: Double
      var turn: Double = 1
      var running = false
      var failed = false
      /// Its failed turn was refused by a used-up 5-hour window.
      var limited = false
      /// Ended and already looked at.
      var seen = false
      /// The running turn's plan, as the summary carries it.
      var plan: JSONValue = .null
      /// The Bot it works for, as a Bot's work session.
      var bot: JSONValue?
      var entry: JSONValue?
      var outputs: JSONValue?

      var run: Run { entry != nil ? .asks : running ? .running : failed ? .failed : .ended }

      func summary(_ now: Double) -> JSONValue {
        let at = run == .running ? now - 10_000 : now - minutes * 60_000
        let waits = run == .asks
        let status: JSONValue =
          switch run {
          case .asks: "awaiting_permission"
          case .running: "running"
          case .ended, .failed: "closed"
          }
        let attention: JSONValue =
          switch run {
          case .asks: "permission"
          case .failed: "error"
          case .running: "none"
          case .ended: parent == nil && !seen ? "unread" : "none"
          }
        let lastTurn: JSONValue =
          switch run {
          case .asks, .running: .null
          case .ended: ["reason": "end_turn", "endedAt": .double(at)]
          case .failed where limited:
            [
              "reason": "limit", "endedAt": .double(at),
              "limit": [
                "window": "5h", "label": "5-hour", "account": "Personal", "resetsAt": .double(now + 95 * 60_000),
              ],
            ]
          case .failed: ["reason": "failed", "endedAt": .double(at)]
          }
        let pullRequest: JSONValue =
          pr.map { ["number": .int($0), "state": "open", "url": .string("https://github.com/acme/app/pull/\($0)")] }
          ?? .null
        let pulls: JSONValue = .array(
          pr.map {
            [
              [
                "url": .string("https://github.com/acme/app/pull/\($0)"), "owner": "acme", "repo": "app",
                "number": .int($0), "state": "open", "failing": false,
              ]
            ]
          } ?? [])
        return [
          "id": .string(id), "agentId": .string(agent),
          "projectPath": .string(project ?? "/Users/me/.kettu/scratch/\(id)"),
          "scratch": .bool(project == nil), "title": .string(title),
          "status": status, "attention": attention, "permissionCount": waits ? 1 : 0,
          "createdAt": .double(at - 600_000), "updatedAt": .double(at),
          "parentId": parent.map(JSONValue.string) ?? .null, "origin": .string(bot == nil ? "user" : "bot_work"),
          "bot": bot ?? .null, "routine": nil, "task": nil,
          "description": nil, "missing": false, "branch": branch.map(JSONValue.string) ?? .null, "pr": pullRequest,
          "prs": pulls, "cache": nil, "model": nil, "pinnedAt": pinned ? .double(at - 86_400_000) : .null,
          "pinScope": pinned ? (pinScope.map(JSONValue.string) ?? .null) : .null,
          "archivedAt": nil, "acpSessionId": nil, "plan": plan,
          "turnStartedAt": run == .asks || run == .running ? .double(turnStarted(now)) : .null, "activity": nil,
          "phase": nil, "lastTurn": lastTurn,
        ]
      }

      private func turnStarted(_ now: Double) -> Double {
        run == .running ? now - minutes * 60_000 : now - (minutes + turn) * 60_000
      }

      /// What its turn took or when it started, over what `outputs` gives.
      func outputs(_ now: Double) -> JSONValue {
        guard case .object(var read) = outputs ?? [:] else { return outputs ?? [:] }
        switch run {
        case .asks, .running: read["turnStartedAt"] = .double(turnStarted(now))
        case .ended, .failed: read["turnMs"] = .double(turn * 60_000)
        }
        return .object(read)
      }

      func requests(_ now: Double) -> JSONValue {
        guard let entry else { return ["entries": [], "askedAt": [:], "suggestions": []] }
        let entryId = entry["id"]?.stringValue ?? id
        return ["entries": [entry], "askedAt": [entryId: .double(now - minutes * 60_000)], "suggestions": []]
      }
    }

    private static let tracker = "/Users/me/Dev/habit-tracker"

    private static let permissionOptions: JSONValue = [
      ["id": "allow-once", "name": "Allow once", "kind": "allow_once"],
      ["id": "allow-always", "name": "Always allow", "kind": "allow_always"],
      ["id": "reject-once", "name": "Deny", "kind": "reject_once"],
    ]

    private static var macSessions: [Session] {
      [
        Session(
          id: "g-command", title: "Fix midnight streak reset", project: tracker, branch: "fix/streak-reset", minutes: 2,
          turn: 9,
          entry: [
            "kind": "tool", "id": "t-command", "title": "Run pnpm test streak --watch=false", "toolKind": "execute",
            "status": "pending", "content": [], "locations": [],
            "permission": ["requestId": "r-command", "options": permissionOptions, "risk": "safe"],
            "permissionResult": nil,
            "rawInput": "pnpm test streak --watch=false",
            "description": "Reruns the streak tests with the midnight case.",
          ],
          outputs: [
            "artifacts": [], "references": [],
            "reply":
              "I traced the midnight reset bug to a timezone offset check in `streak.ts` when crossing UTC midnight. I updated the day-boundary helper to compare calendar dates in the user's local zone and added a regression test covering the 23:59 to 00:01 rollover. Next I will run the streak test suite to verify the fix.",
          ]),
        Session(
          id: "g-destructive", title: "Clean up merged worktrees", project: tracker, branch: "chore/worktree-cleanup",
          minutes: 1, turn: 4,
          entry: [
            "kind": "tool", "id": "t-destructive", "title": "Run git worktree remove --force ../worktrees/fix-4303",
            "toolKind": "execute", "status": "pending", "content": [], "locations": [],
            "permission": ["requestId": "r-destructive", "options": permissionOptions, "risk": "destructive"],
            "permissionResult": nil,
            "rawInput": "git worktree remove --force ../worktrees/fix-4303",
            "description": "Removes the merged worktree folder and frees 2.1 GB on disk.",
          ],
          outputs: [
            "artifacts": [], "references": [],
            "reply":
              "The branch for `../worktrees/fix-4303` is already merged, and the directory still holds 2.1 GB of build caches.",
          ]),
        Session(
          id: "g-edit", title: "JSON flag for habits report", project: tracker, branch: "feat/report-json",
          minutes: 3,
          entry: [
            "kind": "tool", "id": "t-edit", "title": "Edit src/report/format.ts", "toolKind": "edit",
            "status": "pending",
            "content": [
              [
                "type": "diff", "path": .string("\(tracker)/src/report/format.ts"),
                "oldText": "export function format(report: Report, opts: Options) {\n  return renderText(report)\n}\n",
                "newText":
                  "export function format(report: Report, opts: Options) {\n  if (opts.json) return toJson(report)\n  return renderText(report)\n}\n",
              ]
            ],
            "locations": [["path": .string("\(tracker)/src/report/format.ts"), "line": 41]],
            "permission": ["requestId": "r-edit", "options": permissionOptions, "risk": "safe"],
            "permissionResult": nil,
          ],
          outputs: [
            "artifacts": [], "references": [],
            "reply": "I will add the `--json` branch to `format()` while keeping the existing table output intact.",
          ]),
        Session(
          id: "g-question", title: "Weekly habit grid view", agent: "codex", project: "/Users/me/Dev/habits-web",
          branch: "feat/grid", minutes: 6,
          entry: [
            "kind": "tool", "id": "t-question", "title": "Ask", "toolKind": "other", "status": "pending",
            "content": [], "locations": [],
            "permission": [
              "requestId": "r-question", "options": [],
              "questions": [
                [
                  "header": "Week start", "question": "Which day should the week start on?", "multiSelect": false,
                  "allowsText": true, "secret": false,
                  "options": [
                    ["label": "Monday", "description": "What the settings screen already uses."],
                    ["label": "Sunday"], ["label": "Follow the phone’s region"],
                  ],
                ]
              ],
            ],
          ]),
        Session(
          id: "g-settings", title: "Quiet hours for notifications", project: nil, minutes: 1,
          entry: [
            "kind": "settings_change", "id": "t-settings", "asked": true,
            "items": [
              [
                "id": "notifications.quiet", "place": "Notifications", "name": "Quiet hours",
                "section": "notifications", "row": "quiet", "from": ["value": false, "text": "Off"],
                "to": ["value": "22:00-08:00", "text": "22:00 – 08:00"],
              ],
              [
                "id": "notifications.sound", "place": "Notifications", "name": "Notification sound",
                "section": "notifications", "row": "sound", "from": ["value": true, "text": "On"],
                "to": ["value": false, "text": "Off"],
              ],
            ],
          ]),
        Session(
          id: "g-device", title: "Check onboarding on a phone", project: tracker, minutes: 14,
          entry: [
            "kind": "device_access", "id": "t-device", "deviceId": "sim", "deviceName": "iPhone 17 Pro simulator",
          ]),
        Session(
          id: "g-memory", title: "Package manager notes", project: tracker, minutes: 15,
          entry: [
            "kind": "memory", "id": "t-memory", "layer": "global", "action": "remember",
            "title": "Prefers pnpm over npm", "status": "proposed",
            "draft": [
              "title": "Prefers pnpm over npm", "description": "",
              "body": "Use pnpm for installs and scripts; the lockfile is pnpm-lock.yaml.",
            ],
          ]),
        Session(
          id: "g-mcp", title: "Wire up issue tracking", project: tracker, minutes: 16,
          entry: [
            "kind": "project_mcp", "id": "t-mcp",
            "servers": [
              ["name": "linear", "target": "https://mcp.linear.app/mcp"],
              ["name": "postgres", "target": "npx -y @modelcontextprotocol/server-postgres"],
            ],
          ]),
        Session(
          id: "g-site", title: "Deploy preview", project: tracker, minutes: 18,
          entry: ["kind": "browser_origin", "id": "t-site", "origin": "https://vercel.com"]),
        Session(
          id: "g-control", title: "Open the release PR", project: tracker, minutes: 19,
          entry: [
            "kind": "control_ask", "id": "t-control", "surface": "browser", "step": "sign_in", "target": "github.com",
            "reason": "Sign in so the pull request can be opened.",
          ]),
        ready,
        Session(
          id: "g-review", title: "Review the --json flag", agent: "codex", project: tracker, parent: "g-ready",
          minutes: 5),
        Session(
          id: "g-changelog", title: "Draft the changelog entry", project: tracker, parent: "g-ready", minutes: 4),
      ]
    }

    private static var treeSessions: [Session] {
      [
        // Pinned session with a running child sub-session (auto-expanded under top-level Pinned).
        Session(
          id: "t-pin-parent", title: "Release checklist v0.2", agent: "claude-code", project: tracker,
          branch: "release/0.2", pinned: true, pinScope: "global", minutes: 8, seen: true),
        Session(
          id: "t-pin-child", title: "Verify TestFlight archive notes", agent: "codex", project: tracker,
          parent: "t-pin-parent", minutes: 2, running: true),
        // Project session with 2-level nested child sessions (auto-expanded because one runs & one waits).
        Session(
          id: "t-active-parent", title: "Refactor sync & offline cache", agent: "claude-code", project: tracker,
          branch: "feat/sync-v2", minutes: 14, seen: true),
        Session(
          id: "t-active-c1", title: "Audit relay reconnect backoff", agent: "codex", project: tracker,
          parent: "t-active-parent", minutes: 3, running: true),
        Session(
          id: "t-active-gc1", title: "Check jitter bounds on standby", agent: "gemini", project: tracker,
          parent: "t-active-c1", minutes: 1, seen: true),
        Session(
          id: "t-active-c2", title: "Run migration smoke tests", agent: "claude-code", project: tracker,
          parent: "t-active-parent", minutes: 2,
          entry: [
            "kind": "tool", "id": "t-tree-cmd", "title": "Run swift test --filter SyncCache", "toolKind": "execute",
            "status": "pending", "content": [], "locations": [],
            "permission": ["requestId": "r-tree-cmd", "options": permissionOptions, "risk": "safe"],
            "permissionResult": nil, "rawInput": "swift test --filter SyncCache",
          ]),
        // Project session with 2 finished child sessions (folded by default, showing inline count toggle).
        Session(
          id: "t-folded-parent", title: "JSON flag for habits report", agent: "claude-code", project: tracker,
          branch: "feat/report-json", pr: 214, minutes: 35, seen: true),
        Session(
          id: "t-folded-c1", title: "Review CLI flag edge cases", agent: "codex", project: tracker,
          parent: "t-folded-parent", minutes: 28, seen: true),
        Session(
          id: "t-folded-c2", title: "Draft changelog entry", agent: "claude-code", project: tracker,
          parent: "t-folded-parent", minutes: 22, seen: true),
        // Plain session without children (should show no toggle).
        Session(
          id: "t-plain", title: "Fix dark mode hairline contrast", agent: "gemini", project: tracker,
          minutes: 51, seen: true),
      ]
    }

    /// Dev's work session for its running request, waiting to upload the build.
    private static var botWork: Session {
      Session(
        id: "g-bot-ship", title: "Ship the iOS 0.0.11 build", project: tracker, branch: "release/0.0.11",
        minutes: 4, turn: 6,
        bot: [
          "botId": "b-dev", "role": "work", "requestId": "q-ship", "homeHostId": "gallery-macbook",
          "botName": "Dev", "botHandle": "dev", "visibility": "project",
        ],
        entry: [
          "kind": "tool", "id": "t-bot-ship", "title": "Run fastlane beta", "toolKind": "execute",
          "status": "pending", "content": [], "locations": [],
          "permission": ["requestId": "r-bot-ship", "options": permissionOptions], "permissionResult": nil,
          "rawInput": "# Upload the build\nfastlane beta\nnode scripts/announce.mjs --channel beta",
          "description": "Uploads build 0.0.11 to TestFlight.",
        ])
    }

    /// Dev's many sessions in one project and Argus's only one in another, beside the user's own. One
    /// more of Dev's is private to it, so no project lists it.
    private static var botSessions: [Session] {
      func work(
        _ id: String, _ title: String, by bot: (id: String, name: String) = ("b-dev", "Dev"),
        in project: String = tracker, minutes: Double, running: Bool = false, seen: Bool = false,
        visibility: String = "project"
      ) -> Session {
        Session(
          id: id, title: title, project: project, minutes: minutes, running: running, seen: seen,
          bot: [
            "botId": .string(bot.id), "role": "work", "homeHostId": "gallery-macbook", "botName": .string(bot.name),
            "botHandle": .string(bot.name.lowercased()), "visibility": .string(visibility),
          ])
      }
      return [
        work("g-w-1", "Fix the crash when a widget has no habits", minutes: 6, running: true),
        work("g-w-2", "Keep the streak over a time zone change", minutes: 21),
        work("g-w-3", "Remove the old onboarding strings", minutes: 34),
        work("g-w-4", "Speed up the first launch", minutes: 58),
        work("g-w-5", "Update the TestFlight notes", minutes: 95, seen: true),
        work("g-w-6", "Triage widget crash reports", minutes: 180, seen: true),
        work("g-w-7", "Notes to self", minutes: 3, visibility: "bot_private"),
        work(
          "g-w-8", "Check the grid in dark mode", by: ("b-argus", "Argus"), in: "/Users/me/Dev/habits-web", minutes: 12),
        Session(
          id: "g-own-1", title: "JSON flag for habits report", project: tracker, branch: "feat/report-json", pr: 208,
          minutes: 14, turn: 14),
        Session(
          id: "g-own-2", title: "Quiet hours for notifications", agent: "codex", project: tracker, minutes: 130,
          seen: true),
        Session(
          id: "g-own-3", title: "Weekly habit grid view", agent: "codex", project: "/Users/me/Dev/habits-web",
          minutes: 40, seen: true),
      ]
    }

    /// The nightly sweep's run session, which waits on a command and is listed under its routine
    /// only.
    private static var sweep: Session {
      Session(
        id: "s-sweep", title: "Nightly test sweep", project: tracker, minutes: 6,
        entry: [
          "kind": "tool", "id": "t-sweep", "title": "Run pnpm test --all", "toolKind": "execute",
          "status": "pending", "content": [], "locations": [],
          "permission": ["requestId": "r-sweep", "options": permissionOptions], "permissionResult": nil,
          "rawInput": "pnpm test --all", "description": "Runs every test, the slow integration ones included.",
        ])
    }

    /// The routine whose run waits: started 9 minutes ago and waiting since its third minute.
    private static func sweepRoutine(_ now: Double) -> JSONValue {
      let started = now - 9 * 60_000
      let run: JSONValue = [
        "id": "run-sweep", "routineId": "r-sweep", "trigger": "schedule", "scheduledFor": .double(started),
        "count": 1, "status": "waiting", "reason": nil, "sessionId": .string(sweep.id),
        "startedAt": .double(started), "endedAt": nil, "workingMs": 180_000, "stopReason": nil, "error": nil,
        "output": nil, "usage": nil, "changedFiles": [], "seen": true,
      ]
      return [
        "id": "r-sweep", "name": "Nightly test sweep",
        "prompt": "Run the full test suite and explain each failure with its likely cause.",
        "agentId": "claude-code", "projectPath": .string(tracker), "options": [],
        "trigger": ["kind": "schedule", "schedule": ["kind": "every", "minutes": 1_440, "from": .double(started)]],
        "scope": ["level": "read", "web": false], "timeLimitMinutes": 60, "enabled": true, "createdAt": 0,
        "updatedAt": 0, "checkedThrough": 0, "state": "on", "nextRunAt": .double(started + 86_400_000),
        "pause": nil, "activeRun": run, "lastRun": nil, "unseen": ["failed": 0, "ended": 0], "sessions": 12,
      ]
    }

    /// What answering a request sends, each taken as done.
    private static let answerMethods = [
      "permissions.respond", "settings.answerChange", "surfaces.answerAccess", "devices.answerAccess",
      "sessions.answerProjectMcp", "market.answerMcpChange", "market.answerExtensionChange", "bots.answerChange",
      "routines.answerChange",
      "sessions.answerProjectHooks", "sessions.answerMemory", "control.answerAsk", "computer.answerApp",
      "browser.answerOrigin", "computer.declineSetup", "sessions.setBotWorkVisibility", "sessions.archive",
      "sessions.unarchive", "sessions.markUnread", "sessions.pin", "projects.pin", "projects.move",
      "projects.setPinnedOrder", "bots.pin",
    ]

    /// The finished session with a pull request, a document and two sub-sessions.
    private static var ready: Session {
      Session(
        id: "g-ready", title: "JSON flag for habits report", project: tracker, branch: "feat/report-json", pr: 208,
        minutes: 3, turn: 14, outputs: readyOutputs)
    }

    /// Two sessions at work, one for 4 minutes and one for 12, and a check that failed 41 minutes ago.
    private static func working(grid: String, sync: String) -> [Session] {
      [
        Session(
          id: "g-run-grid", title: grid, agent: "codex", project: "/Users/me/Dev/habits-web", branch: "feat/grid",
          minutes: 4, running: true),
        Session(
          id: "g-run-sync", title: sync, project: "/Users/me/Dev/notes-api", minutes: 12, running: true,
          plan: ["done": 2, "total": 5, "current": ["index": 2, "text": "Batch the writes"]]),
        Session(
          id: "g-failed", title: "Nightly dependency check", project: tracker, minutes: 41, turn: 8, failed: true),
      ]
    }

    /// The Overview frames' rows beside the task: ready, one request, two at work and one failed.
    private static var overviewSessions: [Session] {
      [ready] + macSessions.filter { ["g-command", "g-review", "g-changelog"].contains($0.id) }
        + working(grid: "Weekly habit grid view", sync: "Speed up the sync job")
    }

    private static var boxSessions: [Session] {
      [
        Session(
          id: "g-plan", title: "POST /notes endpoint", project: "/home/me/notes-api", branch: "feat/notes-post",
          pinned: true, minutes: 9,
          entry: [
            "kind": "tool", "id": "t-plan", "title": "Plan", "toolKind": "switch_mode", "status": "pending",
            "content": [], "locations": [], "planVersion": 1,
            "permission": [
              "requestId": "r-plan",
              "plan": [
                "markdown":
                  "# POST /notes\n\n1. Add the notes table migration\n2. Validate the request body\n3. Write the POST /notes handler\n4. Return 201 with the new note\n5. Cover it with tests\n"
              ],
              "options": [
                [
                  "id": "exit-plan-default", "name": "Ask", "kind": "allow_once",
                  "description": "Asks before every edit and command.",
                ],
                [
                  "id": "exit-plan-accept-edits", "name": "Accept edits", "kind": "allow_once", "preferred": true,
                  "description": "Edits files freely; still asks before commands.",
                ],
                ["id": "keep", "name": "Keep planning", "kind": "reject_once", "note": true],
              ],
            ],
          ]),
        Session(
          id: "g-terminal", title: "Speed up the sync job", project: "/home/me/notes-api", pr: 206, minutes: 12,
          entry: [
            "kind": "surface_access", "id": "t-terminal", "surface": "terminal", "targetId": "term-1",
            "targetName": "pnpm dev",
          ]),
        Session(
          id: "g-limit", title: "Region heartbeat retries", project: "/home/me/relay-node", minutes: 35, turn: 20,
          failed: true, limited: true),
        Session(id: "g-unread", title: "Pricing page copy", agent: "codex", project: "/home/me/website", minutes: 50),
        Session(
          id: "g-cloud-a", title: "Speed up the sync job", project: "/home/me/kettu-cloud", minutes: 7, running: true),
        Session(
          id: "g-cloud-b", title: "Trim the cold start", agent: "codex", project: "/home/me/kettu-cloud", minutes: 3,
          running: true),
        Session(
          id: "g-tls", title: "Rotate the TLS certificates", project: "/home/me/infra", minutes: 90, failed: true),
        Session(
          id: "g-scripts", title: "Clean up the backup script", project: "/home/me/scripts", minutes: 2_000, seen: true),
        Session(id: "g-csv", title: "Compare two CSV exports", project: nil, minutes: 2, running: true),
      ]
    }

    /// The MacBook's projects in its order: the one without sessions has an icon of its own.
    private static let macProjects: [(path: String, icon: JSONValue)] =
      [
        (tracker, .null), ("/Users/me/Dev/habits-web", .null), ("/Users/me/Dev/notes-api", .null),
        ("/Users/me/Dev/habits-docs", ["kind": "icon", "value": "rocket", "color": "orange"]),
      ] + many("/Users/me/Dev")

    /// build-box's projects in its order, one for each state of a project's row.
    private static let boxProjects: [(path: String, icon: JSONValue)] =
      [
        ("/home/me/notes-api", .null), ("/home/me/kettu-cloud", .null), ("/home/me/relay-node", .null),
        ("/home/me/website", .null), ("/home/me/infra", .null), ("/home/me/scripts", .null),
      ] + many("/home/me")

    /// Eighteen more projects on each computer with `-KettuGalleryMany YES`.
    private static func many(_ folder: String) -> [(path: String, icon: JSONValue)] {
      guard UserDefaults.standard.bool(forKey: "KettuGalleryMany") else { return [] }
      return [
        "recipes", "photo-sorter", "weather-widget", "budget", "reading-list", "garden-log", "trail-maps",
        "chess-clock",
        "language-cards", "home-sensors", "podcast-notes", "invoice-maker", "travel-journal", "sleep-stats",
        "a-much-longer-project-name-that-does-not-fit-on-one-line", "music-practice", "bike-computer", "打卡小程序",
      ].map { ("\(folder)/\($0)", .null) }
    }

    private static func projects(_ list: [(path: String, icon: JSONValue)]) -> JSONValue {
      .array(
        list.enumerated().map { index, project in
          [
            "path": .string(project.path), "name": .string(URL(fileURLWithPath: project.path).lastPathComponent),
            "icon": project.icon, "folders": [.string(project.path)], "missing": false,
            "lastOpenedAt": .double(1_795_351_000_000 - Double(index) * 60_000), "pinnedAt": nil, "archivedAt": nil,
            "order": .int(index), "sessionSort": "activity", "sessionOrder": [],
            "repositories": [
              ["path": .string(project.path), "name": "root", "source": "root", "git": .bool(index != 1)]
            ],
          ]
        })
    }

    /// One Bot for each mark of a Home avatar: running, waiting for the user, done and unseen,
    /// idle, waiting for build-box and paused; six, so the row slides.
    private static func bots(_ now: Double) -> JSONValue {
      func bot(
        _ id: String, _ name: String, _ preset: String, _ palette: String, status: String, active: Int = 0,
        needs: Int = 0, pending: Int = 0, unread: Bool = false, paused: Bool = false, age: Double
      ) -> JSONValue {
        [
          "id": .string(id), "name": .string(name), "handle": .string(name.lowercased()), "description": "",
          "avatar": ["kind": "preset", "preset": .string(preset), "palette": .string(palette)],
          "agentId": "claude-code", "model": "claude-opus-4-7", "effort": nil, "targets": [],
          "scope": ["level": "edit", "web": true],
          "limits": [
            "maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null, "maxUnattendedRounds": .null,
          ],
          "paused": .bool(paused), "mainSessionId": nil, "createdAt": .double(now - age * 3_600_000),
          "updatedAt": .double(now - 60_000), "roleMarkdown": "", "status": .string(status), "unread": .bool(unread),
          "activeCount": .int(active), "needsYouCount": .int(needs), "pendingHostCount": .int(pending),
          "todayCount": 0, "memoryCount": 0, "lastActivityAt": .double(now - 60_000),
        ]
      }
      func request(_ id: String, _ bot: String, _ title: String, status: String, ended: Double? = nil) -> JSONValue {
        [
          "id": .string(id), "botId": .string(bot), "title": .string(title), "prompt": .string(title),
          "source": ["kind": "main"], "targetHostId": status == "waiting_host" ? "gallery-box" : nil,
          "targetHostName": status == "waiting_host" ? "build-box" : "MacBook Pro",
          "targetPlatform": status == "waiting_host" ? "linux" : "darwin",
          "projectPath": .string(tracker), "projectName": "habit-tracker", "agentId": "claude-code", "model": nil,
          "scope": ["level": "edit", "web": true], "worktree": false, "branch": nil, "sessionId": nil,
          "status": .string(status), "summary": nil, "error": nil, "dedupKey": nil,
          "createdAt": .double(now - 3_600_000), "updatedAt": .double(now - 60_000), "startedAt": nil,
          "endedAt": ended.map(JSONValue.double) ?? .null, "archivedAt": nil,
        ]
      }
      return [
        "bots": [
          bot("b-dev", "Dev", "architect", "fox", status: "running", active: 2, age: 300),
          bot("b-argus", "Argus", "owl", "indigo", status: "idle", unread: true, age: 200),
          bot("b-atlas", "Atlas", "sentinel", "cyan", status: "idle", age: 150),
          bot("b-nova", "Nova", "spark", "amber", status: "needs_you", needs: 1, age: 120),
          bot("b-scout", "Scout", "compass", "rose", status: "idle", pending: 1, age: 100),
          bot("b-ops", "Ops", "anvil", "slate", status: "paused", paused: true, age: 50),
        ],
        "requests": [
          request("q-ship", "b-dev", "Ship the iOS 0.0.11 build", status: "running"),
          request("q-notes", "b-dev", "Update the TestFlight notes", status: "queued"),
          request("q-timer", "b-dev", "Bump the Live Activity timer", status: "delivered", ended: now - 2 * 3_600_000),
          request("q-crash", "b-dev", "Triage widget crash reports", status: "delivered", ended: now - 3 * 3_600_000),
          request("q-bench", "b-scout", "Run the relay benchmark", status: "waiting_host"),
        ],
        "channels": [],
      ]
    }

    /// What the finished session made: a document, its reply and its plan, all done.
    private static let readyOutputs: JSONValue = [
      "artifacts": [["id": "art_report", "title": "Report JSON format"]], "references": [],
      "reply":
        "The report command now takes `--json`. It prints the same rows the table shows, so scripts get one object per habit.",
      "plan": .array(
        [
          "Read the report command", "Add the --json flag", "Run the test suite", "Update the docs",
          "Open the pull request",
        ].map { ["content": .string($0), "priority": "medium", "status": "completed"] }),
    ]

    /// The pull request the finished session opened, as gh reads it.
    private static func readyPullRequest(_ now: Double) -> JSONValue {
      [
        "url": "https://github.com/acme/app/pull/208", "owner": "acme", "repo": "app", "number": 208,
        "title": "Add --json to the report command", "state": "open", "head": "feat/report-json", "base": "main",
        "checks": ["state": "passing", "passed": 4, "failed": 0, "pending": 0, "runs": []],
        "mergeable": "clean", "updatedAt": .double(now - 3 * 60_000), "createdAt": .double(now - 5 * 60_000),
        "author": ["login": "mira", "bot": false],
      ]
    }

    /// The document it wrote, at its second version.
    private static func readyArtifact(_ now: Double) -> JSONValue {
      [
        "id": "art_report", "title": "Report JSON format", "project": .string(tracker), "scratch": false,
        "sessionId": "g-ready", "version": 2, "pages": 1, "size": 4_200, "updatedAt": .double(now - 4 * 60_000),
        "editing": [], "type": "document",
      ]
    }

    private static let taskId = "t-export-shortcut"

    private static let stepNames = [
      ("spec", "Spec"), ("design", "Design"), ("build", "Build"), ("review", "Code review"), ("test", "Test"),
      ("ship", "Ship"),
    ]

    /// Spec ran from 22 to 16 minutes ago, Design from 16 until it handed in 8 minutes ago.
    private static func taskSummary(_ now: Double) -> JSONObject {
      let at = now - 8 * 60_000
      let times: [(Double, Double)] = [(now - 22 * 60_000, now - 16 * 60_000), (now - 16 * 60_000, at)]
      let steps: [JSONValue] = stepNames.enumerated().map { index, step in
        [
          "id": .string(step.0), "name": .string(step.1),
          "state": .string(index == 0 ? "done" : index == 1 ? "needs_you" : "not_reached"),
          "rounds": .int(index < 2 ? 1 : 0), "agentId": index < 2 ? "claude-code" : nil,
          "sessionId": index < 2 ? .string("g-step-\(step.0)") : nil,
          "startedAt": index < 2 ? .double(times[index].0) : nil, "endedAt": index < 2 ? .double(times[index].1) : nil,
        ]
      }
      return [
        "id": .string(taskId), "projectPath": .string(tracker), "title": "Export shortcut",
        "workflowId": "feature-development", "workflowName": "Feature development", "status": "running",
        "end": nil, "steps": .array(steps), "at": 2, "needsYou": true, "error": false, "running": true,
        "branch": "kettu/export-shortcut", "worktreePath": nil, "agents": ["claude-code"], "pinnedAt": nil,
        "archivedAt": nil, "unread": false, "createdAt": .double(at - 3_600_000), "updatedAt": .double(at),
      ]
    }

    private static func taskView(_ now: Double) -> JSONValue {
      let at = now - 8 * 60_000
      var view = taskSummary(now)
      view["text"] = "Add an export shortcut to the habit list."
      view["pace"] = "balanced"
      view["paceReason"] = nil
      view["workflow"] = [
        "format": 1, "name": "Feature development", "description": "Spec, design, build, review, test and ship.",
        "locales": [:], "sendBackLimit": 3,
        "steps": .array(
          stepNames.map { step in
            [
              "id": .string(step.0), "name": .string(step.1), "prompt": "Do the step.", "by": "agent",
              "handIn": step.0 == "design" ? "document" : "note",
              "outcomes": [["name": "Done", "to": [], "end": nil, "limit": nil]],
              "youReview": .bool(step.0 == "design"),
              "hint": nil, "reviewOf": [], "tools": ["mcp": [], "skills": []],
            ]
          }),
      ]
      view["workflowHash"] = "gallery"
      view["pins"] = [:]
      view["notes"] = []
      view["rounds"] = [
        [
          "id": "r-design", "stepId": "design", "n": 1, "state": "reviewing",
          "by": ["agentId": "claude-code", "model": "opus", "effort": nil], "pickedBy": ["kind": "first"],
          "reason": nil, "sessionId": "g-step-design", "branch": "kettu/export-shortcut",
          "queuedAt": .double(now - 16 * 60_000), "startedAt": .double(now - 16 * 60_000), "endedAt": .double(at),
          "outcome": "Done", "note": nil,
          "document": ["artifactId": "art_gallery", "version": 1, "title": "Export shortcut design"], "sentBack": nil,
          "stuck": nil, "asking": false, "merge": nil,
        ]
      ]
      view["waiting"] = []
      view["arrows"] = []
      view["needs"] = [["kind": "review", "stepId": "design", "roundId": "r-design"]]
      return .object(view)
    }

    private static func librarySampleRoutines(_ now: Double) -> JSONValue {
      let hour = 3_600_000.0
      let day = 86_400_000.0
      return [
        [
          "id": "r-lib-fail",
          "name": "Sync job benchmark",
          "prompt": "Run the nightly sync benchmark.",
          "agentId": "claude-code",
          "projectPath": "/Users/dev/habit-tracker",
          "options": [],
          "trigger": [
            "kind": "schedule", "schedule": ["kind": "weekly", "days": [0, 1, 2, 3, 4, 5, 6], "time": "16:00"],
          ],
          "scope": ["level": "read", "web": false],
          "timeLimitMinutes": 30,
          "enabled": true,
          "createdAt": 0,
          "updatedAt": 0,
          "checkedThrough": 0,
          "state": "on",
          "nextRunAt": .double(now + 4 * hour),
          "pause": nil,
          "activeRun": nil,
          "lastRun": [
            "id": "run-fail-1", "routineId": "r-lib-fail", "trigger": "schedule", "scheduledFor": .double(now - hour),
            "count": 1, "status": "failed", "reason": nil, "sessionId": "s-lib-fail",
            "startedAt": .double(now - hour), "endedAt": .double(now - hour + 4_000), "workingMs": 4_000,
            "stopReason": nil, "error": ["message": "pnpm bench exited with code 1"], "output": nil,
            "usage": nil, "changedFiles": [], "seen": false,
          ],
          "unseen": ["failed": 3, "ended": 0],
          "sessions": 12,
        ],
        [
          "id": "r-lib-daily",
          "name": "Dependency audit",
          "prompt": "Check outdated packages.",
          "agentId": "codex",
          "projectPath": "/Users/dev/habit-tracker",
          "options": [],
          "trigger": [
            "kind": "schedule", "schedule": ["kind": "weekly", "days": [0, 1, 2, 3, 4, 5, 6], "time": "08:00"],
          ],
          "scope": ["level": "read", "web": false],
          "timeLimitMinutes": 30,
          "enabled": true,
          "createdAt": 0,
          "updatedAt": 0,
          "checkedThrough": 0,
          "state": "on",
          "nextRunAt": .double(now + day),
          "pause": nil,
          "activeRun": nil,
          "lastRun": nil,
          "unseen": ["failed": 0, "ended": 0],
          "sessions": 8,
        ],
        [
          "id": "r-lib-weekly",
          "name": "Weekly digest",
          "prompt": "Summarize merged PRs.",
          "agentId": "claude-code",
          "projectPath": "/Users/dev/habit-tracker",
          "options": [],
          "trigger": ["kind": "schedule", "schedule": ["kind": "weekly", "days": [1], "time": "09:00"]],
          "scope": ["level": "read", "web": false],
          "timeLimitMinutes": 30,
          "enabled": true,
          "createdAt": 0,
          "updatedAt": 0,
          "checkedThrough": 0,
          "state": "on",
          "nextRunAt": .double(now + 3 * day),
          "pause": nil,
          "activeRun": nil,
          "lastRun": nil,
          "unseen": ["failed": 0, "ended": 0],
          "sessions": 5,
        ],
        [
          "id": "r-lib-off",
          "name": "Docs link check",
          "prompt": "Scan docs links.",
          "agentId": "claude-code",
          "projectPath": "/Users/dev/habit-tracker",
          "options": [],
          "trigger": [
            "kind": "schedule", "schedule": ["kind": "weekly", "days": [0, 1, 2, 3, 4, 5, 6], "time": "10:00"],
          ],
          "scope": ["level": "read", "web": false],
          "timeLimitMinutes": 30,
          "enabled": false,
          "createdAt": 0,
          "updatedAt": 0,
          "checkedThrough": 0,
          "state": "off",
          "nextRunAt": nil,
          "pause": nil,
          "activeRun": nil,
          "lastRun": nil,
          "unseen": ["failed": 0, "ended": 0],
          "sessions": 3,
        ],
      ]
    }

    private static func galleryAgentInbox(_ now: Double, host: String) -> JSONValue {
      if host == "box" {
        return [
          "muted": [],
          "items": [
            [
              "id": "msg-routine-todo",
              "sessionId": "g-box-deps",
              "routineId": "r-deps",
              "sender": ["kind": "routine", "id": "r-deps"],
              "agentId": "codex",
              "agentName": "Codex",
              "kind": "hand_off",
              "renderKind": "question",
              "title": "Rotate the staging API token",
              "context":
                "The token expires in two days and needs a fresh login. Save the updated secret in the keychain under the same key.",
              "taskTitle": "Dependency audit",
              "createdAt": .double(now - 35 * 60_000),
              "updatedAt": .double(now - 35 * 60_000),
              "unread": true,
              "status": "open",
              "link": [
                "label": "Registry tokens",
                "url": "https://npmjs.com",
                "subtitle": "Access tokens",
              ],
              "facts": [
                ["label": "Asked 2 times", "value": "First on Thursday"]
              ],
              "finished": [
                "steps": 6,
                "durationMs": 120_000,
              ],
            ],
            [
              "id": "msg-routine-todo-old",
              "sessionId": "g-box-deps-prev",
              "routineId": "r-deps",
              "sender": ["kind": "routine", "id": "r-deps"],
              "agentId": "codex",
              "agentName": "Codex",
              "kind": "report",
              "renderKind": "question",
              "title": "All packages are up to date",
              "taskTitle": "Dependency audit",
              "createdAt": .double(now - 72 * 3_600_000),
              "updatedAt": .double(now - 72 * 3_600_000),
              "unread": false,
              "status": "done",
            ],
            [
              "id": "msg-failed",
              "sessionId": "g-box-failed",
              "projectPath": "/srv/notes-api",
              "sender": ["kind": "session", "id": "g-box-failed"],
              "agentId": "codex",
              "agentName": "Codex",
              "kind": "failed",
              "renderKind": "decision",
              "title": "Port 8787 is already in use",
              "context": "Could not start the preview server because another worker is bound to 8787.",
              "taskTitle": "Preview the notes API",
              "createdAt": .double(now - 18 * 60_000),
              "updatedAt": .double(now - 18 * 60_000),
              "unread": true,
              "status": "open",
              "finished": [
                "steps": 4,
                "durationMs": 4_000,
              ],
            ],
          ],
        ]
      }
      return [
        "muted": [],
        "items": [
          [
            "id": "msg-report",
            "sessionId": "g-ready",
            "projectPath": "/Users/dev/habit-tracker",
            "sender": ["kind": "session", "id": "g-ready"],
            "agentId": "codex",
            "agentName": "Codex",
            "kind": "report",
            "renderKind": "question",
            "title": "Added JSON output for the weekly report",
            "context": "All tests pass and the output matches the schema without breaking existing callers.",
            "taskTitle": "JSON flag for habits report",
            "createdAt": .double(now - 5 * 60_000),
            "updatedAt": .double(now - 5 * 60_000),
            "unread": true,
            "status": "open",
            "suggestions": ["Merge it", "Show me the summary"],
            "finished": [
              "steps": 28,
              "durationMs": 1_440_000,
              "pullRequests": [
                ["url": "https://github.com/example/habit-tracker/pull/208", "repo": "habit-tracker", "number": 208]
              ],
            ],
          ],
          [
            "id": "msg-report-old",
            "sessionId": "g-ready",
            "projectPath": "/Users/dev/habit-tracker",
            "sender": ["kind": "session", "id": "g-ready"],
            "agentId": "codex",
            "agentName": "Codex",
            "kind": "report",
            "renderKind": "question",
            "title": "Drafted the schema changes. Should dates use UTC?",
            "taskTitle": "JSON flag for habits report",
            "createdAt": .double(now - 26 * 3_600_000),
            "updatedAt": .double(now - 25 * 3_600_000),
            "unread": false,
            "status": "done",
            "done": [
              "answer": ["text": "Use local timezone."],
              "at": .double(now - 25 * 3_600_000),
            ],
          ],
          [
            "id": "msg-bot-scout",
            "sessionId": "g-bot-scout",
            "botId": "b-scout",
            "sender": ["kind": "bot", "id": "b-scout"],
            "agentId": "codex",
            "agentName": "Scout",
            "kind": "report",
            "renderKind": "question",
            "title": "Nightly sweep finished green across 412 tests",
            "taskTitle": "Scout",
            "createdAt": .double(now - 22 * 60_000),
            "updatedAt": .double(now - 22 * 60_000),
            "unread": true,
            "status": "open",
          ],
          [
            "id": "msg-routine-fail",
            "sessionId": "g-sweep-run",
            "routineId": "r-sweep",
            "sender": ["kind": "routine", "id": "r-sweep"],
            "agentId": "claude-code",
            "agentName": "Claude Code",
            "kind": "failed",
            "renderKind": "question",
            "title": "Build signing session expired",
            "context": "The last 3 scheduled checks did not run. Sign in again and the next check runs at 16:00.",
            "taskTitle": "Release build check",
            "createdAt": .double(now - 45 * 60_000),
            "updatedAt": .double(now - 45 * 60_000),
            "unread": true,
            "status": "open",
            "link": [
              "label": "Developer portal",
              "url": "https://developer.apple.com",
              "subtitle": "Sign in",
            ],
            "suggestions": ["I signed in, run it now", "Pause it for a week"],
            "finished": [
              "steps": 2,
              "durationMs": 4_000,
            ],
          ],
          [
            "id": "msg-routine-fail-old",
            "sessionId": "g-sweep-run-prev",
            "routineId": "r-sweep",
            "sender": ["kind": "routine", "id": "r-sweep"],
            "agentId": "claude-code",
            "agentName": "Claude Code",
            "kind": "report",
            "renderKind": "question",
            "title": "Two builds verified with no warnings",
            "taskTitle": "Release build check",
            "createdAt": .double(now - 50 * 3_600_000),
            "updatedAt": .double(now - 50 * 3_600_000),
            "unread": false,
            "status": "done",
          ],
          [
            "id": "msg-handoff",
            "sessionId": "g-handoff-s",
            "projectPath": "/Users/dev/kettu-ios",
            "sender": ["kind": "session", "id": "g-handoff-s"],
            "agentId": "claude-code",
            "agentName": "Claude Code",
            "kind": "report",
            "renderKind": "question",
            "title": "Renamed 14 settings keys with backwards compatibility",
            "context": "The previous keys stay readable until the next minor release.",
            "taskTitle": "Clean up settings keys",
            "createdAt": .double(now - 95 * 60_000),
            "updatedAt": .double(now - 95 * 60_000),
            "unread": true,
            "status": "open",
            "suggestions": ["Merge it", "Which keys changed?"],
            "finished": [
              "steps": 19,
              "durationMs": 960_000,
            ],
          ],
          [
            "id": "msg-pick",
            "sessionId": "g-pick-s",
            "projectPath": "/Users/dev/kettu-ios",
            "sender": ["kind": "session", "id": "g-pick-s"],
            "agentId": "claude-code",
            "agentName": "Claude Code",
            "kind": "report",
            "renderKind": "question",
            "title": "Rate limits stayed well below 60 requests a minute",
            "context": "No account came close last week. Peak traffic was 22 requests per minute.",
            "taskTitle": "Rate limits per account",
            "createdAt": .double(now - 30 * 3_600_000),
            "updatedAt": .double(now - 30 * 3_600_000),
            "unread": false,
            "status": "done",
            "finished": [
              "steps": 33,
              "durationMs": 1_620_000,
            ],
          ],
        ],
      ]
    }

    @MainActor private static func seedDoneRecords(in app: AppModel) {
      let now = Date.now.timeIntervalSince1970 * 1000
      app.agentInbox.seedDoneBlockingForGallery([
        DoneBlockingRecord(
          id: "done-1",
          hostId: "gallery-macbook",
          sessionId: "g-ready",
          taskId: nil,
          botId: nil,
          agentId: "claude-code",
          agentName: "Claude Code",
          title: "Push the grid fixes",
          taskTitle: "Weekly habit grid view",
          projectName: "habit-tracker",
          branch: "feat/grid-view",
          context: nil,
          tagLabel: "Permission",
          tagTone: .wait,
          outcomeLabel: "Allowed once",
          outcomeTone: .ok,
          answeredAt: now - 45 * 60_000
        ),
        DoneBlockingRecord(
          id: "done-2",
          hostId: "gallery-macbook",
          sessionId: "g-ready",
          taskId: nil,
          botId: nil,
          agentId: "codex",
          agentName: "Codex",
          title: "Delete the old exports folder",
          taskTitle: "Clean up the CSV exports",
          projectName: "habit-tracker",
          branch: nil,
          context: nil,
          tagLabel: "Permission · Destructive",
          tagTone: .danger,
          outcomeLabel: "Denied",
          outcomeTone: .danger,
          answeredAt: now - 75 * 60_000
        ),
      ])
    }
  }
#endif
