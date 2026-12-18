#if DEBUG
  import Foundation
  import KettuKit

  /// Two computers whose sessions each wait on a request of another kind, a workflow task waiting
  /// for a review, a Bot's work session and a routine's run waiting too, sessions at work, a failed
  /// one and a finished one, for the request bar's kinds and the Overview's states a test host
  /// cannot reach; with projects in each computer's order, for every state of a project's row, and
  /// Bots with each mark of their avatars. Every answer goes through. A Debug build launched with
  /// `-KettuGallery home` opens the app on them; with `-KettuGallery home-one`, on the same
  /// computers with only one request; with `-KettuGallery overview`, on one computer with the
  /// Overview frames' six rows. None is in a Release build.
  enum HomeGallery {
    private static let modes: Set<String> = [
      "home", "home-one", "home-ready", "overview", "inbox", "inbox-batch", "inbox-sheet", "inbox-destructive",
      "inbox-done", "inbox-running", "inbox-pick", "inbox-handoff",
    ]
    static var isOn: Bool { page.map { modes.contains($0) } ?? false }
    private static var page: String? { UserDefaults.standard.string(forKey: "KettuGallery") }
    private static var overviewOnly: Bool { page == "overview" }
    /// Only the command waits, for the bar with one request.
    private static var oneOnly: Bool { page == "home-one" }
    /// Zero waiting requests with ready sessions remaining.
    private static var readyOnly: Bool { page == "home-ready" }
    /// Pre-enter Inbox selection with safe permissions checked.
    static var startInBatch: Bool { page == "inbox-batch" }
    /// Pre-select the Done tab on Inbox.
    static var startInDone: Bool { page == "inbox-done" }
    /// Pre-open the Running now sheet on Inbox.
    static var startInRunningSheet: Bool { page == "inbox-running" }
    /// Optional primary host display name override for screenshot verification (e.g. `m5-max.local`).
    private static var hostNameOverride: String? { UserDefaults.standard.string(forKey: "KettuHomeHostName") }
    /// Optional host filter id to apply on launch (e.g. `gallery-macbook`).
    private static var hostFilterOverride: String? { UserDefaults.standard.string(forKey: "KettuHomeHostFilter") }
    /// Optional detail page to open on launch (e.g. `host` opens the filtered/primary host dashboard).
    private static var detailOverride: String? { UserDefaults.standard.string(forKey: "KettuHomeDetail") }

    @MainActor static func stage(_ app: AppModel) {
      if let filter = hostFilterOverride, app.hosts.contains(where: { $0.id == filter }) {
        app.hostFilter = filter
      }
      if detailOverride == "host", let hostId = app.hostFilter ?? app.hosts.first?.id {
        app.open(.host(hostId))
      }
      let target: String? =
        switch page {
        case "inbox-sheet": "gallery-macbook/g-command/t-command"
        case "inbox-destructive": "gallery-macbook/g-destructive/t-destructive"
        default: nil
        }
      switch page {
      case "inbox", "inbox-batch", "inbox-done", "inbox-running":
        app.open(.overview)
        seedDoneRecords(in: app)
      case "inbox-sheet", "inbox-destructive":
        app.open(.overview)
        seedDoneRecords(in: app)
        if let target {
          Task { @MainActor in
            for _ in 0..<120 {
              if app.requests.items(in: app).contains(where: { $0.id == target }) { break }
              try? await Task.sleep(for: .milliseconds(100))
            }
            app.open(.inboxDetail(.blocking(id: target)))
          }
        }
      case "inbox-pick":
        app.open(.overview)
        Task { @MainActor in
          for _ in 0..<120 {
            if app.agentInbox.item(hostId: "gallery-macbook", itemId: "msg-pick") != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
          }
          app.open(.inboxDetail(.message(hostId: "gallery-macbook", itemId: "msg-pick")))
        }
      case "inbox-handoff":
        app.open(.overview)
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
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      var mac = base
      var box = base
      let macAll =
        overviewOnly
        ? overviewSessions
        : macSessions + [botWork] + working(grid: "Paginate GET /notes", sync: "Benchmark the batch writer")
      let macList =
        readyOnly
        ? macAll.filter { $0.entry == nil }
        : oneOnly ? macAll.filter { $0.entry == nil || $0.id == "g-command" } : macAll
      let boxList =
        overviewOnly ? [] : (oneOnly || readyOnly) ? boxSessions.filter { $0.entry == nil } : boxSessions
      mac["sessions.list"] = .array(macList.map { $0.summary(now) })
      box["sessions.list"] = .array(boxList.map { $0.summary(now) })
      mac["tasks.list"] = (oneOnly || readyOnly) ? [] : .array([.object(taskSummary(now))])
      let runWaits = !overviewOnly && !oneOnly && !readyOnly
      mac["routines.list"] = ["routines": runWaits ? [sweepRoutine(now)] : [], "problem": nil]
      box["routines.list"] = ["routines": [], "problem": nil]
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
        mac["bots.list"] = bots(now)
      }
      box["tasks.list"] = []
      mac["tasks.get#\(taskId)"] = taskView(now)
      mac["git.pullRequest"] = readyPullRequest(now)
      mac["artifacts.list"] = [readyArtifact(now)]
      mac["agentInbox.list"] = galleryAgentInbox(now, host: "mac")
      box["agentInbox.list"] = galleryAgentInbox(now, host: "box")
      mac["agentInbox.markAllRead"] = ["count": 3]
      box["agentInbox.markAllRead"] = ["count": 1]
      for session in macList {
        mac["sessions.requests#\(session.id)"] = session.requests(now)
        mac["sessions.outputs#\(session.id)"] = session.outputs(now)
      }
      for session in boxList {
        box["sessions.requests#\(session.id)"] = session.requests(now)
        box["sessions.outputs#\(session.id)"] = session.outputs(now)
      }
      let macbook = HostModel(
        info: HostInfo(
          id: "gallery-macbook", name: hostNameOverride ?? "MacBook Pro", kind: .laptop, system: "macOS",
          version: "0.2.4"),
        channel: FixtureChannel(answers: mac, offline: false))
      if overviewOnly { return [macbook] }
      return [
        macbook,
        HostModel(
          info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
          channel: FixtureChannel(answers: box, offline: false)),
      ]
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

    /// Dev's work session for its running request, waiting to upload the build.
    private static var botWork: Session {
      Session(
        id: "g-bot-ship", title: "Ship the iOS 0.0.11 build", project: tracker, branch: "release/0.0.11",
        minutes: 4, turn: 6,
        bot: [
          "botId": "b-dev", "role": "work", "requestId": "q-ship", "homeHostId": "gallery-macbook",
          "botName": "Dev", "botHandle": "dev",
        ],
        entry: [
          "kind": "tool", "id": "t-bot-ship", "title": "Run fastlane beta", "toolKind": "execute",
          "status": "pending", "content": [], "locations": [],
          "permission": ["requestId": "r-bot-ship", "options": permissionOptions], "permissionResult": nil,
          "rawInput": "fastlane beta", "description": "Uploads build 0.0.11 to TestFlight.",
        ])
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
      "sessions.answerProjectMcp", "market.answerMcpChange", "bots.answerChange", "routines.answerChange",
      "sessions.answerProjectHooks", "sessions.answerMemory", "control.answerAsk", "computer.answerApp",
      "browser.answerOrigin", "computer.declineSetup",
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
    private static let macProjects: [(path: String, icon: JSONValue)] = [
      (tracker, .null), ("/Users/me/Dev/habits-web", .null), ("/Users/me/Dev/notes-api", .null),
      ("/Users/me/Dev/habits-docs", ["kind": "icon", "value": "rocket", "color": "orange"]),
    ]

    /// build-box's projects in its order, one for each state of a project's row.
    private static let boxProjects: [(path: String, icon: JSONValue)] = [
      ("/home/me/notes-api", .null), ("/home/me/kettu-cloud", .null), ("/home/me/relay-node", .null),
      ("/home/me/website", .null), ("/home/me/infra", .null), ("/home/me/scripts", .null),
    ]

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

    private static func galleryAgentInbox(_ now: Double, host: String) -> JSONValue {
      if host == "box" {
        return [
          "items": [
            [
              "id": "msg-failed",
              "sessionId": "g-box-failed",
              "projectPath": "/srv/notes-api",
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
              "options": [
                ["id": "retry-alt", "title": "Start on port 8788", "summary": "Keeps the existing worker intact.", "recommended": true, "pros": ["No downtime for current preview"], "cons": ["Updates local preview URL"]],
                ["id": "restart", "title": "Restart listener on 8787", "summary": "Stops the stale process first."],
              ],
            ],
            [
              "id": "msg-done-api",
              "sessionId": "g-box-done",
              "projectPath": "/srv/notes-api",
              "agentId": "claude-code",
              "agentName": "Claude Code",
              "kind": "hand_off",
              "renderKind": "question",
              "title": "Rotate the staging API key",
              "taskTitle": "notes-api deploy",
              "createdAt": .double(now - 26 * 3_600_000),
              "updatedAt": .double(now - 25 * 3_600_000),
              "unread": false,
              "status": "done",
              "done": [
                "answer": ["text": "Did it myself"],
                "at": .double(now - 25 * 3_600_000),
                "label": "Did it myself",
              ],
            ],
          ]
        ]
      }
      return [
        "items": [
          [
            "id": "msg-report",
            "sessionId": "g-ready",
            "projectPath": "/Users/dev/habit-tracker",
            "agentId": "claude-code",
            "agentName": "Claude Code",
            "kind": "report",
            "renderKind": "approval",
            "title": "Merge pull request #208?",
            "context": "All checks passed on the JSON flag branch. Ready to merge when you give the word.",
            "taskTitle": "JSON flag for habits report",
            "createdAt": .double(now - 3 * 60_000),
            "updatedAt": .double(now - 3 * 60_000),
            "unread": false,
            "status": "open",
          ],
          [
            "id": "msg-handoff",
            "sessionId": "g-ready",
            "projectPath": "/Users/dev/kettu-ios",
            "agentId": "claude-code",
            "agentName": "Claude Code",
            "kind": "hand_off",
            "renderKind": "question",
            "title": "Submit build 30 for review",
            "context": "Build 30 with the scroll fix is on TestFlight and passed the smoke test. Submitting it for review needs you in App Store Connect; I can’t sign in there.",
            "taskTitle": "Fix the composer scroll jump",
            "createdAt": .double(now - 9 * 60_000),
            "updatedAt": .double(now - 9 * 60_000),
            "unread": true,
            "status": "open",
            "link": [
              "label": "Open App Store Connect",
              "url": "https://appstoreconnect.apple.com",
              "subtitle": "kettu-ios · Version 0.0.10 (30)",
            ],
            "suggestions": ["Done, it’s submitted", "Remind me tonight", "Hold this release"],
          ],
          [
            "id": "msg-pick",
            "sessionId": "g-ready",
            "projectPath": "/Users/dev/kettu-ios",
            "agentId": "codex",
            "agentName": "Codex",
            "kind": "default_chosen",
            "renderKind": "pick",
            "title": "Folder icons for the project list",
            "context": "I went with B so the list could keep moving. Pick another one and I will switch it in the next commit.",
            "taskTitle": "Refresh the project icons",
            "createdAt": .double(now - 12 * 60_000),
            "updatedAt": .double(now - 12 * 60_000),
            "unread": true,
            "status": "open",
            "options": [
              ["id": "a", "title": "A", "summary": "Outline"],
              ["id": "b", "title": "B", "summary": "Filled tab", "recommended": true],
              ["id": "c", "title": "C", "summary": "Two-tone"],
            ],
          ],
          [
            "id": "msg-done-merge",
            "sessionId": "g-ready",
            "projectPath": "/Users/dev/habit-tracker",
            "agentId": "claude-code",
            "agentName": "Claude Code",
            "kind": "report",
            "renderKind": "approval",
            "title": "Merge pull request #205?",
            "taskTitle": "Streak badge colors",
            "createdAt": .double(now - 2 * 3_600_000),
            "updatedAt": .double(now - 90 * 60_000),
            "unread": false,
            "status": "done",
            "done": [
              "answer": "approve",
              "at": .double(now - 90 * 60_000),
              "label": "Merged",
            ],
          ],
          [
            "id": "msg-done-default",
            "sessionId": "g-ready",
            "projectPath": "/Users/dev/habit-tracker",
            "agentId": "codex",
            "agentName": "Codex",
            "kind": "default_chosen",
            "renderKind": "pick",
            "title": "Chart colors for the weekly view",
            "taskTitle": "Weekly habit grid view",
            "createdAt": .double(now - 22 * 3_600_000),
            "updatedAt": .double(now - 20 * 3_600_000),
            "unread": false,
            "status": "done",
            "done": [
              "answer": ["option": "b"],
              "at": .double(now - 20 * 3_600_000),
              "label": "Kept the default",
            ],
          ],
        ]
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
