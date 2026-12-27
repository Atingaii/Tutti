#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// One computer on fixtures for the session panel's states a test host cannot make: Claude Code's
  /// requests with their token make-up, a pull request with a failing check, background commands
  /// and sub-agents on the board, and a terminal or a device the agent uses, asks a step in or the
  /// user took over. A Debug build launched with `-KettuGallery panel` opens the app on it;
  /// `-KettuPanelState you` or `asks` puts the agent's terminal in that state, `device` has the agent
  /// use the device instead, and `-KettuPanelSeed <picture file>` shows that picture on the device's
  /// screen. `-KettuPanelThread <count>` gives the main session that many turns, for the message
  /// outline, `-KettuPanelThread done`, `running`, `queue`, `stopped`, `failed`, `mentions`, `asks` or `steps` that
  /// thread of `SessionGallery`'s, and `-KettuPanelThread bench` the session benches' thread. None of it is in a Release
  /// build.
  enum PanelGallery {
    static var isOn: Bool {
      UserDefaults.standard.string(forKey: "KettuGallery") == "panel" || SessionBench.isOn && !SessionBench.isUsage
    }
    /// The channel the gallery's computer answers on, which the streaming bench sends batches down.
    private(set) static weak var channel: PanelChannel?
    private static var state: String { UserDefaults.standard.string(forKey: "KettuPanelState") ?? "agent" }

    /// The answer to the main session's opening, for galleries that open others like it.
    static func snapshot() -> JSONValue? { channel?.answers["sessions.open#g-panel-main"] }

    /// Sixty branches, the last used first, for a pull request's base.
    private static func branches(_ now: Double) -> JSONValue {
      let names =
        ["feat/report-json", "fix/streak-reset", "main", "release/0.4", "release/0.3"]
        + (1...55).map {
          "\(["feat", "fix", "chore"][$0 % 3])/issue-\(300 - $0)-\(["week-view", "csv-export-for-every-habit-with-notes", "reminders"][$0 % 3])"
        }
      return [
        "current": "feat/report-json",
        "branches": .array(
          names.enumerated().map { index, name in
            [
              "name": .string(name), "oid": "3f2a9c1a9b8f7e6d5c4b3a291807f6e5d4c3b2a1",
              "committedAt": .double(now - Double(index) * 7_200_000), "current": .bool(index == 0),
            ]
          }),
        "remoteBranches": [], "remotes": [],
      ]
    }

    static func hosts() -> [HostModel] {
      var answers = ComputersGallery.answers()
      let now = Date.now.timeIntervalSince1970 * 1000
      let text = fixture.replacing(/"@T(\d+)"/) { match in
        String(Int(now - (Double(match.1) ?? 0) * 1000))
      }
      .replacing(
        "\"@OPERATOR\"",
        with: state == "device" ? #"{"sessionId":"g-panel-main","agentName":"Claude Code","user":false}"# : "null")
      let parsed = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(text.utf8))) ?? [:]
      answers.merge(parsed) { _, new in new }
      let turns = UserDefaults.standard.integer(forKey: "KettuPanelThread")
      let bench =
        SessionBench.opensThread || UserDefaults.standard.string(forKey: "KettuPanelThread") == "bench"
      if let kind = UserDefaults.standard.string(forKey: "KettuPanelThread").flatMap(SessionGallery.Kind.init),
        let snapshot = answers["sessions.open#g-panel-main"]
      {
        answers["sessions.open#g-panel-main"] = SessionGallery.open(snapshot, kind: kind, now: now)
        if case .object(var status)? = answers["git.status"], case .object(var changes)? = status["changes"] {
          changes.merge(["unstaged": 2, "untracked": 1, "insertions": 41, "deletions": 9]) { _, new in new }
          status["changes"] = .object(changes)
          answers["git.status"] = .object(status)
        }
        answers["git.changes"] = SessionGallery.changes
        answers["git.fileDiff"] = SessionGallery.diff
      }
      if UserDefaults.standard.bool(forKey: "KettuGalleryMany") {
        answers["git.currentPullRequest"] = .null
        answers["git.branches"] = branches(now)
      }
      var paged: [JSONValue] = []
      if turns > 0 || bench, case .object(var open) = answers["sessions.open#g-panel-main"] {
        open["entries"] = bench ? BenchThread.entries(now) : longThread(turns, now)
        if SessionBench.isHand, case .array(let all)? = open["entries"] {
          // As a computer sends a long thread: its latest page, and the earlier ones when asked.
          paged = all
          let latest = BenchThread.page(of: all, before: all.count)
          open["entries"] = latest["entries"]
          open["older"] = latest["older"]
        }
        answers["sessions.open#g-panel-main"] = .object(open)
      }
      answers["terminals.list"] = terminals(now)
      answers["terminals.attach#g-term-agent"] = ["replay": .string(replay)]
      var made: (@MainActor @Sendable (String, String) -> JSONValue?)?
      var delay: (@Sendable (String, String) -> Duration?)?
      if SessionBench.isMemory || SessionBench.isIdle || SessionBench.isCode || SessionBench.isOpen {
        // The memory, idle, code and open benches' sessions, made as each is opened, and the
        // pictures one names.
        made = { method, id in
          switch method {
          case "sessions.open": BenchThread.snapshot(id, now: now)
          case "media.read" where id == BenchThread.picturesId: BenchThread.picture()
          default: nil
          }
        }
      }
      if SessionBench.isOpen {
        // The open bench's sessions answer as a computer away from the phone does, a round trip
        // for each call or batch of calls, so the push shows what the device saved of them.
        let slow = BenchThread.slowOpenId
        delay = { method, id in
          if id == slow && method == "sessions.open" { return .seconds(3) }
          return id.hasPrefix("bench-open-") ? .milliseconds(150) : nil
        }
      }
      if SessionBench.isHand { delay = { method, _ in method == "sessions.page" ? .milliseconds(250) : nil } }
      if SessionBench.isBusy, case .array(let sessions)? = answers["sessions.list"],
        case .array(let more) = BenchThread.homeSessions(now)
      {
        answers["sessions.list"] = .array(sessions + more)
      }
      if SessionBench.isHome {
        answers["sessions.list"] = BenchThread.homeSessions(now)
        answers["projects.list"] = BenchThread.homeProjects()
        answers["sessions.requests"] = ["entries": [], "askedAt": [:], "suggestions": []]
      }
      let channel = PanelChannel(answers: answers, seed: seed, paged: paged, made: made, delay: delay)
      self.channel = channel
      return [
        HostModel(
          info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: channel, deviceCache: SessionBench.cache)
      ]
    }

    /// `count` turns of the user's messages and the agent's replies, long enough to scroll.
    private static func longThread(_ count: Int, _ now: Double) -> JSONValue {
      let asks = [
        "Why does the streak reset at midnight?", "Plan the report command",
        "Add a --json flag to the report command. Same columns as the table.",
        "Does --json honor the date range too?", "Run the whole suite before you commit",
        "Now add the same flag to the export command", "Open a PR when it passes", "Add shell completions",
        "Why does zsh completion print twice?", "Speed up the sync job", "Retry sync on a 503",
        "Add a weekly habit grid view",
      ]
      let reply = """
        Done. The change is in `src/report.ts`, with a test beside it, and the suite still passes.

        - Dates are ISO 8601 in the user's time zone.
        - An empty report prints `[]` and exits with 0.
        - The table and the JSON share one row builder, so the columns stay the same.

        The flag only changes how rows are written; `--from` and `--to` filter them first, so a range \
        works the same either way. I left the old table output as the default.
        """
      var entries: [JSONValue] = []
      for turn in 0..<count {
        let at = now - Double(count - turn) * 240_000
        let text = turn < asks.count ? asks[turn] : "Follow-up \(turn + 1): tidy the report output"
        entries.append([
          "kind": "user", "id": .string("u-\(turn)"), "content": [["type": "text", "text": .string(text)]],
          "at": .double(at),
        ])
        entries.append([
          "kind": "agent", "id": .string("m-\(turn)"), "markdown": .string(reply), "attachments": [],
          "streaming": false, "at": .double(at + 60_000),
        ])
      }
      return .array(entries)
    }

    /// The picture for the device's screen, from the file the launch names.
    private static var seed: Data? {
      UserDefaults.standard.string(forKey: "KettuPanelSeed").flatMap { FileManager.default.contents(atPath: $0) }
    }

    /// The session's terminals: the dev server, and the one the agent runs in the state asked for.
    private static func terminals(_ now: Double) -> JSONValue {
      let control: JSONValue =
        switch state {
        case "you": ["kind": "you", "since": .double(now - 20_000)]
        case "asks": ["kind": "asks"]
        case "device": ["kind": "idle"]
        default: ["kind": "agent", "acting": true]
        }
      let agentTab: JSONValue = [
        "id": "g-term-agent", "projectPath": .string(project), "sessionId": .string(main), "shell": "zsh",
        "title": .string(state == "asks" ? "sudo npm link" : state == "device" ? "zsh" : "pnpm test"), "name": nil,
        "namedBy": nil, "busy": .bool(state != "device"),
        "exitCode": nil, "createdAt": .double(now - 300_000),
        "owner": ["agentId": "claude-code", "sessionId": .string(main)],
        "agentAllowed": false, "control": control, "waiting": state == "asks" ? "password" : nil,
      ]
      let devServer: JSONValue = [
        "id": "g-term-dev", "projectPath": .string(project), "sessionId": .string(main), "shell": "zsh",
        "title": "pnpm dev", "name": nil, "namedBy": nil, "busy": true, "exitCode": nil,
        "createdAt": .double(now - 720_000), "owner": nil, "agentAllowed": false, "control": ["kind": "idle"],
        "waiting": nil,
      ]
      return [devServer, agentTab]
    }

    private static let main = "g-panel-main"
    private static let project = "/Users/me/Dev/habit-tracker"

    /// What the agent's terminal shows in the state asked for.
    private static var replay: String {
      let prompt =
        "\u{1b}[32m➜\u{1b}[0m  \u{1b}[36mhabit-tracker\u{1b}[0m \u{1b}[34mgit:(\u{1b}[31mfeat/report-json\u{1b}[34m)\u{1b}[0m "
      switch state {
      case "asks":
        return prompt
          + "pnpm build\r\n\r\n\u{1b}[90m> habit-tracker@0.4.2 build\r\n> tsc -p tsconfig.build.json\u{1b}[0m\r\n\r\n"
          + prompt
          + "sudo npm link\r\nPassword:"
      case "you":
        return
          " \u{1b}[32m✓\u{1b}[0m test/dates.test.ts \u{1b}[90m(6 tests) 4ms\u{1b}[0m\r\n \u{1b}[32m✓\u{1b}[0m test/streak.test.ts \u{1b}[90m(9 tests) 11ms\u{1b}[0m\r\n"
          + " \u{1b}[33m❯\u{1b}[0m test/report.test.ts (14 tests | \u{1b}[31m1 failed\u{1b}[0m) 38ms\r\n"
          + "   \u{1b}[31m×\u{1b}[0m --json keeps ISO 8601 dates\r\n     → expected '2026-11-16' to be '2026-11-16T00:00:00+08:00'\r\n\r\n"
          + " Test Files  \u{1b}[31m1 failed\u{1b}[0m | \u{1b}[32m2 passed\u{1b}[0m (3)\r\n      Tests  \u{1b}[31m1 failed\u{1b}[0m | \u{1b}[32m28 passed\u{1b}[0m (29)\r\n\r\n"
          + prompt + "TZ=UTC pnpm test report"
      default:
        return prompt
          + "pnpm test\r\n\r\n\u{1b}[90m> habit-tracker@0.4.2 test\r\n> vitest run\u{1b}[0m\r\n\r\n \u{1b}[34mRUN\u{1b}[0m  \u{1b}[90mv3.2.4 ~/Dev/habit-tracker\u{1b}[0m\r\n\r\n"
          + " \u{1b}[32m✓\u{1b}[0m test/dates.test.ts \u{1b}[90m(6 tests) 4ms\u{1b}[0m\r\n \u{1b}[32m✓\u{1b}[0m test/streak.test.ts \u{1b}[90m(9 tests) 11ms\u{1b}[0m\r\n"
          + " \u{1b}[33m❯\u{1b}[0m test/report.test.ts \u{1b}[90m(14 tests)\u{1b}[0m\r\n   \u{1b}[32m✓\u{1b}[0m prints one row per habit\r\n"
          + "   \u{1b}[32m✓\u{1b}[0m pads names to the widest habit\r\n   \u{1b}[32m✓\u{1b}[0m --week takes any day of the week\r\n"
          + "   \u{1b}[32m✓\u{1b}[0m --json prints the same rows as JSON\r\n   \u{1b}[32m✓\u{1b}[0m --json prints [] for an empty week\r\n"
          + "   \u{1b}[90m·\u{1b}[0m --json keeps ISO 8601 dates"
      }
    }

    // Times are "@T<seconds ago>".
    private static let fixture = #"""
      {
      "sessions.list": [
        {"id":"g-panel-main","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","scratch":false,"title":"JSON flag for habits report","status":"running","attention":"none","permissionCount":0,"createdAt":"@T3000","updatedAt":"@T5","parentId":null,"origin":"user","routine":null,"task":null,"description":null,"missing":false,"branch":"feat/report-json","pr":null,"prs":[],"cache":null,"model":"fable","pinnedAt":null,"archivedAt":null,"acpSessionId":null,"plan":null,"turnStartedAt":"@T40","activity":null,"phase":null,"lastTurn":null},
        {"id":"g-sub-csv","agentId":"codex","projectPath":"/Users/me/Dev/habit-tracker","scratch":false,"title":"Add a --csv flag","status":"running","attention":"none","permissionCount":0,"createdAt":"@T400","updatedAt":"@T3","parentId":"g-panel-main","origin":"user","routine":null,"task":null,"description":null,"missing":false,"branch":"feat/report-json","pr":null,"prs":[],"cache":null,"model":null,"pinnedAt":null,"archivedAt":null,"acpSessionId":null,"plan":null,"turnStartedAt":"@T180","activity":null,"phase":null,"lastTurn":null},
        {"id":"g-sub-review","agentId":"codex","projectPath":"/Users/me/Dev/habit-tracker","scratch":false,"title":"Review the --json flag","status":"closed","attention":"none","permissionCount":0,"createdAt":"@T1500","updatedAt":"@T1368","parentId":"g-panel-main","origin":"user","routine":null,"task":null,"description":null,"missing":false,"branch":"feat/report-json","pr":null,"prs":[],"cache":null,"model":null,"pinnedAt":null,"archivedAt":null,"acpSessionId":null,"plan":null,"turnStartedAt":null,"activity":null,"phase":null,"lastTurn":{"reason":"end_turn","endedAt":"@T1368"}},
        {"id":"g-sub-readme","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","scratch":false,"title":"Check the README examples","status":"awaiting_permission","attention":"permission","permissionCount":1,"createdAt":"@T120","updatedAt":"@T60","parentId":"g-panel-main","origin":"subagent","routine":null,"task":null,"description":"general-purpose","missing":false,"branch":null,"pr":null,"prs":[],"cache":null,"model":null,"pinnedAt":null,"archivedAt":null,"acpSessionId":null,"plan":null,"turnStartedAt":"@T120","activity":null,"phase":null,"lastTurn":null},
        {"id":"g-sub-callers","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","scratch":false,"title":"Find every caller of formatRow","status":"running","attention":"none","permissionCount":0,"createdAt":"@T100","updatedAt":"@T2","parentId":"g-panel-main","origin":"subagent","routine":null,"task":null,"description":"Explore","missing":false,"branch":null,"pr":null,"prs":[],"cache":null,"model":null,"pinnedAt":null,"archivedAt":null,"acpSessionId":null,"plan":null,"turnStartedAt":"@T100","activity":null,"phase":null,"lastTurn":null},
        {"id":"g-sub-shape","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","scratch":false,"title":"Review the JSON output shape","status":"closed","attention":"none","permissionCount":0,"createdAt":"@T900","updatedAt":"@T809","parentId":"g-panel-main","origin":"subagent","routine":null,"task":null,"description":"code-reviewer","missing":false,"branch":null,"pr":null,"prs":[],"cache":null,"model":null,"pinnedAt":null,"archivedAt":null,"acpSessionId":null,"plan":null,"turnStartedAt":null,"activity":null,"phase":null,"lastTurn":{"reason":"end_turn","endedAt":"@T809"}},
        {"id":"g-sub-tests","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","scratch":false,"title":"Map the report command's tests","status":"closed","attention":"none","permissionCount":0,"createdAt":"@T1300","updatedAt":"@T1252","parentId":"g-panel-main","origin":"subagent","routine":null,"task":null,"description":"Explore","missing":false,"branch":null,"pr":null,"prs":[],"cache":null,"model":null,"pinnedAt":null,"archivedAt":null,"acpSessionId":null,"plan":null,"turnStartedAt":null,"activity":null,"phase":null,"lastTurn":{"reason":"end_turn","endedAt":"@T1252"}}
      ],
      "sessions.watch": null,
      "sessions.unwatch": null,
      "sessions.open#g-panel-main": {"session":{"id":"g-panel-main","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","acpSessionId":null,"status":"running","title":"JSON flag for habits report","config":[{"id":"mode","name":"Mode","category":"mode","type":"select","value":"default","choices":[{"value":"default","name":"Ask","description":"Asks before edits and commands"},{"value":"acceptEdits","name":"Accept edits","description":"Edits files freely; still asks before commands"},{"value":"plan","name":"Plan only","description":"Reads and plans. Changes nothing"}]},{"id":"model","name":"Model","category":"model","type":"select","value":"fable","choices":[{"value":"default","name":"Default (recommended)","description":"Opus 5.5 \u00b7 Best for everyday, complex tasks"},{"value":"opus","name":"Opus 5.5","description":"For complex, long-running work"},{"value":"fable","name":"Fable 5.2","description":"Most capable, for the hardest problems"},{"value":"sonnet","name":"Sonnet 5.5","description":"Fast for everyday tasks"},{"value":"haiku","name":"Haiku 5.5","description":"Fastest for quick answers"},{"value":"opus[1m]","name":"Opus 5.5 (1M context)"},{"value":"sonnet[1m]","name":"Sonnet 5.5 (1M context)"},{"value":"claude-fable-5-1","name":"Fable 5.1"},{"value":"claude-opus-4-7","name":"Opus 4.7"},{"value":"claude-sonnet-4-6","name":"Sonnet 4.6"},{"value":"claude-haiku-4-5","name":"Haiku 4.5"}]},{"id":"effort","name":"Effort","category":"thought_level","type":"select","value":"high","choices":[{"value":"low","name":"Low"},{"value":"medium","name":"Medium"},{"value":"high","name":"High"},{"value":"xhigh","name":"xHigh"},{"value":"max","name":"Max"}]},{"id":"fast","name":"Fast mode","category":"other","type":"boolean","value":false,"description":"1.5x speed, increased usage"},{"id":"__ultracode","name":"Ultracode","category":"other","type":"boolean","value":false,"idleOnly":true,"description":"Dynamic workflows for substantial tasks"}],"commands":[],"usage":null,"error":null,"turnStartedAt":"@T40","turnStartUsed":null,"createdAt":"@T3000","updatedAt":"@T5","parentId":null,"origin":"user","routine":null,"subagent":null,"queue":[],"queuePaused":false,"sideChat":{"route":"fork","answerAgent":null,"entries":[]},
        "background":[
          {"id":"task-dev","kind":"shell","title":"Start the dev server","command":"pnpm dev","status":"running","startedAt":"@T720","endedAt":null,"summary":null},
          {"id":"task-lint","kind":"shell","title":"Lint","command":"pnpm lint --fix src","status":"completed","startedAt":"@T600","endedAt":"@T597","summary":"Command completed (exit code 0)"},
          {"id":"task-tsc","kind":"shell","title":"Type check","command":"pnpm tsc --noEmit","status":"failed","startedAt":"@T500","endedAt":"@T494","summary":"Command failed (exit code 2)"},
          {"id":"task-fetch","kind":"shell","title":"Fetch main","command":"git fetch origin main","status":"completed","startedAt":"@T400","endedAt":"@T399","summary":"Command completed (exit code 0)"}
        ]},
        "entries":[
          {"kind":"user","id":"u-1","content":[{"type":"text","text":"Add a --json flag to the report command, then check the README examples still run."}],"at":"@T3000"},
          {"kind":"agent","id":"m-1","markdown":"The flag is in. I started two sub-agents: one checks the README examples, the other finds every caller of `formatRow`.","attachments":[],"streaming":false,"at":"@T130"}
        ],"seq":0,"older":null,"plan":null},
      "sessions.requests#g-panel-main": {"entries":[],"askedAt":{},"suggestions":[]},
      "sessions.setConfigOption": null,
      "sessions.snapshot#g-sub-readme": {"session":{"id":"g-sub-readme","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","acpSessionId":null,"status":"awaiting_permission","title":"Check the README examples","config":[],"commands":[],"usage":null,"error":null,"turnStartedAt":"@T120","turnStartUsed":null,"createdAt":"@T120","updatedAt":"@T60","parentId":"g-panel-main","origin":"subagent","routine":null,"subagent":null,"queue":[],"queuePaused":false,"sideChat":{"route":"fork","answerAgent":null,"entries":[]}},
        "entries":[
          {"kind":"tool","id":"t-r1","title":"Read README.md","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-r2","title":"Search report --json","toolKind":"search","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-r3","title":"Read src/cli.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-r4","title":"Read package.json","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-r5","title":"Read tsconfig.build.json","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-r6","title":"Run pnpm build","toolKind":"execute","status":"pending","content":[],"locations":[],"permission":{"requestId":"p-readme","options":[{"id":"allow-once","name":"Allow once","kind":"allow_once"},{"id":"reject-once","name":"Deny","kind":"reject_once"}]},"permissionResult":null,"rawInput":"pnpm build","description":"Builds the CLI so the README examples run against the new flag."}
        ],"seq":0,"older":null,"plan":null},
      "sessions.requests#g-sub-readme": {"entries":[
          {"kind":"tool","id":"t-r6","title":"Run pnpm build","toolKind":"execute","status":"pending","content":[],"locations":[],"permission":{"requestId":"p-readme","options":[{"id":"allow-once","name":"Allow once","kind":"allow_once"},{"id":"reject-once","name":"Deny","kind":"reject_once"}]},"permissionResult":null,"rawInput":"pnpm build","description":"Builds the CLI so the README examples run against the new flag."}
        ],"askedAt":{"t-r6":"@T60"},"suggestions":[]},
      "sessions.snapshot#g-sub-callers": {"session":{"id":"g-sub-callers","agentId":"claude-code","projectPath":"/Users/me/Dev/habit-tracker","acpSessionId":null,"status":"running","title":"Find every caller of formatRow","config":[],"commands":[],"usage":null,"error":null,"turnStartedAt":"@T100","turnStartUsed":null,"createdAt":"@T100","updatedAt":"@T2","parentId":"g-panel-main","origin":"subagent","routine":null,"subagent":null,"queue":[],"queuePaused":false,"sideChat":{"route":"fork","answerAgent":null,"entries":[]}},
        "entries":[
          {"kind":"tool","id":"t-c1","title":"Search formatRow","toolKind":"search","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c2","title":"Read src/report.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c3","title":"Read src/format/row.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c4","title":"Read src/export.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c5","title":"Search toRow","toolKind":"search","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c6","title":"Read src/digest.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c7","title":"Read test/report.test.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c8","title":"Read test/export.test.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c9","title":"Search formatRows","toolKind":"search","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c10","title":"Read src/cli.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c11","title":"Read src/weekly.ts","toolKind":"read","status":"completed","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null},
          {"kind":"tool","id":"t-c12","title":"Read src/streaks.ts","toolKind":"read","status":"in_progress","content":[],"locations":[],"permission":null,"permissionResult":null,"rawInput":null}
        ],"seq":0,"older":null,"plan":null},
      "sessions.taskOutput": {"output":"> habit-tracker@0.4.2 dev\n> tsx watch src/cli.ts report --json\n\n9:34:18 [tsx] change in ./src/report.ts\n9:34:18 [tsx] rerunning\nReferenceError: toRow is not defined\n    at Command.<anonymous> (report.ts:20:31)\n9:35:02 [tsx] change in ./src/lib/format.ts\n9:35:02 [tsx] rerunning\n[{\"habit\":\"Read 20 pages\",\"done\":5,\"streak\":12},\n {\"habit\":\"Morning run\",\"done\":3,\"streak\":2},\n {\"habit\":\"No sugar\",\"done\":6,\"streak\":6}]\n9:36:40 [tsx] change in ./test/report.test.ts\n9:36:40 [tsx] rerunning\n","truncated":true},
      "artifacts.list": [
        {"id":"art_gallery_week45","title":"Week 45 report","project":"/Users/me/Dev/habit-tracker","sessionId":"g-panel-main","version":7,"pages":0,"canvas":false,"files":1,"size":817,"createdAt":"@T4000","updatedAt":"@T240","deletedAt":null,"type":null,"editing":[],"scratch":false}
      ],
      "sessions.modelRequestsOverview#g-panel-main": {"source":"claude","requests":42,"costUsd":3.84,"tokens":{"input":15120,"cacheRead":1790000,"cacheWrite":104880,"cacheWrite1h":null,"output":41600,"reasoning":null},
        "system":{"kind":"system","blocks":[{"preview":"You are Claude Code, an interactive CLI tool that helps users with software engineering tasks.","chars":11800},{"preview":"# Kettu\nYou run inside Kettu. Use its tools to show artifacts, start sessions and run terminals.","chars":4100}],"groups":[{"kind":"builtin","name":"Built-in","tools":["Bash","Edit","Glob","Grep","Read","Task","TodoWrite","WebFetch","Write"]},{"kind":"mcp","name":"kettu","tools":["create_artifact","list_agents","set_plan","start_session","terminal_run"]}],"toolCount":41,"changes":[]},
        "turns":{"turn-5":5,"turn-6":6}},
      "sessions.modelRequests#g-panel-main": {"source":"claude","before":"turn-5","turns":[
        {"id":"turn-5","index":5,"prompt":"Why does the report skip today?","startedAt":"@T2400","requests":[
          {"id":"r-501","turnId":"turn-5","sentAt":"@T2400","endedAt":"@T2395","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":1240,"cacheRead":22000,"cacheWrite":26560,"cacheWrite1h":null,"output":186,"reasoning":null},"actions":[{"kind":"read","label":"Read report.ts","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-501"},
          {"id":"r-502","turnId":"turn-5","sentAt":"@T2394","endedAt":"@T2392","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":320,"cacheRead":49470,"cacheWrite":1210,"cacheWrite1h":null,"output":120,"reasoning":null},"actions":[{"kind":"read","label":"Read format.ts","count":2}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-502"},
          {"id":"r-503","turnId":"turn-5","sentAt":"@T2388","endedAt":"@T2386","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":410,"cacheRead":50300,"cacheWrite":1690,"cacheWrite1h":null,"output":94,"reasoning":null},"actions":[{"kind":"search","label":"Search endOfDay","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-503"},
          {"id":"r-504","turnId":"turn-5","sentAt":"@T2382","endedAt":"@T2380","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":300,"cacheRead":51840,"cacheWrite":760,"cacheWrite1h":null,"output":132,"reasoning":null},"actions":[{"kind":"run","label":"Run pnpm test report","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-504"},
          {"id":"r-505","turnId":"turn-5","sentAt":"@T2360","endedAt":"@T2357","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":350,"cacheRead":51990,"cacheWrite":1260,"cacheWrite1h":null,"output":210,"reasoning":null},"actions":[{"kind":"read","label":"Read report.test.ts","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-505"},
          {"id":"r-506","turnId":"turn-5","sentAt":"@T2340","endedAt":"@T2329","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"end_turn","tokens":{"input":290,"cacheRead":52920,"cacheWrite":790,"cacheWrite1h":null,"output":1100,"reasoning":null},"actions":[{"kind":"thinking","label":"Thinking","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-506"},
          {"id":"r-507","turnId":"turn-5","sentAt":"@T2309","endedAt":"@T2304","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"end_turn","tokens":{"input":310,"cacheRead":53900,"cacheWrite":790,"cacheWrite1h":null,"output":380,"reasoning":null},"actions":[{"kind":"reply","label":"Reply","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-507"}
        ]},
        {"id":"turn-6","index":6,"prompt":"Add a --json flag to the report command, then check the README examples still run.","startedAt":"@T218","requests":[
          {"id":"r-601","turnId":"turn-6","sentAt":"@T218","endedAt":"@T215","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":420,"cacheRead":53640,"cacheWrite":1240,"cacheWrite1h":null,"output":212,"reasoning":null},"actions":[{"kind":"read","label":"Read report.ts","count":3}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-601"},
          {"id":"r-602","turnId":"turn-6","sentAt":"@T212","endedAt":"@T210","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":380,"cacheRead":55000,"cacheWrite":2520,"cacheWrite1h":null,"output":148,"reasoning":null},"actions":[{"kind":"search","label":"Search formatRow","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-602"},
          {"id":"r-603","turnId":"turn-6","sentAt":"@T206","endedAt":"@T185","model":"claude-fable-5-2","params":[{"name":"Effort","value":"High"},{"name":"Max tokens","value":"32,000"}],"requestId":"req_011","stop":"tool_use","tokens":{"input":190,"cacheRead":57742,"cacheWrite":668,"cacheWrite1h":null,"output":1912,"reasoning":604},"actions":[{"kind":"edit","label":"Edit report.ts","count":1}],
            "sent":[{"kind":"tool-call","label":"Assistant","preview":"Search formatRow","bytes":148},{"kind":"tool-result","label":"Tool result","preview":"3 matches in 2 files","bytes":520}],
            "received":[{"kind":"thinking","label":"Thinking","preview":"The flag goes next to --format, and…","bytes":604},{"kind":"tool-call","label":"Edit src/report.ts","preview":"+12 −2","bytes":1308}],
            "kept":57932,"added":668,"status":"done","error":null,"records":2,"raw":"r-603"},
          {"id":"r-604","turnId":"turn-6","sentAt":"@T182","endedAt":"@T168","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":360,"cacheRead":59170,"cacheWrite":1470,"cacheWrite1h":null,"output":1200,"reasoning":null},"actions":[{"kind":"edit","label":"Edit report.test.ts","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-604"},
          {"id":"r-605","turnId":"turn-6","sentAt":"@T165","endedAt":"@T163","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"tool_use","tokens":{"input":290,"cacheRead":61350,"cacheWrite":960,"cacheWrite1h":null,"output":96,"reasoning":null},"actions":[{"kind":"run","label":"Run pnpm test","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-605"},
          {"id":"r-606","turnId":"turn-6","sentAt":"@T156","endedAt":"@T150","model":"claude-fable-5-2","params":[],"requestId":null,"stop":"end_turn","tokens":{"input":320,"cacheRead":62820,"cacheWrite":960,"cacheWrite1h":null,"output":410,"reasoning":null},"actions":[{"kind":"reply","label":"Reply","count":1}],"sent":[],"received":[],"kept":null,"added":null,"status":"done","error":null,"records":2,"raw":"r-606"}
        ]}
      ]},
      "sessions.modelRequestRaw#g-panel-main": {"records":[{"usage":{"input_tokens":190,"cache_creation_input_tokens":668,"cache_read_input_tokens":57742,"output_tokens":1912}}],"folded":false},
      "git.status": {"projectPath":"/Users/me/Dev/habit-tracker","repo":{"root":"/Users/me/Dev/habit-tracker","gitDir":"/Users/me/Dev/habit-tracker/.git"},"head":{"branch":"feat/report-json","oid":"6c1d2e0a9b8f7e6d5c4b3a291807f6e5d4c3b2a1","detached":false},"upstream":{"name":"origin/feat/report-json","ahead":0,"behind":0},"base":{"name":"origin/main","ahead":4,"behind":0},"changes":{"staged":0,"unstaged":0,"untracked":0,"conflicted":0,"insertions":0,"deletions":0},"operation":null,
        "commits":[{"oid":"6c1d2e0a9b8f7e6d5c4b3a291807f6e5d4c3b2a1","subject":"fix(report): map JSON rows via toRow","authoredAt":"@T60","pushed":true},{"oid":"5b0c1d9e8f7a6b5c4d3e2f1a0b9c8d7e6f5a4b3c","subject":"test(report): cover the JSON rows","authoredAt":"@T1800","pushed":true},{"oid":"4a9b0c8d7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2b","subject":"feat(report): add --json flag","authoredAt":"@T2000","pushed":true},{"oid":"3f8a9b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a","subject":"refactor(format): extract toRow","authoredAt":"@T2600","pushed":true}],
        "remote":{"name":"origin","url":"git@github.com:sam/habit-tracker.git","github":{"owner":"sam","repo":"habit-tracker"}},"defaultBranch":"main","push":{"kind":"remote","remote":"origin","github":{"owner":"sam","repo":"habit-tracker"},"branch":"feat/report-json","setUpstream":false},"lastFetchedAt":"@T20","updatedAt":"@T5","stale":false},
      "git.changes": [],
      "git.tools": {"git":{"found":true,"version":"2.51.0"},"gh":{"state":"ready","version":"2.83.0","account":"sam"}},
      "git.currentPullRequest": {"url":"https://github.com/sam/habit-tracker/pull/208","owner":"sam","repo":"habit-tracker","number":208,"title":"Add --json to the report command","state":"open","head":"feat/report-json","base":"main",
        "checks":{"state":"failing","passed":6,"failed":1,"pending":0,"runs":[{"name":"lint","outcome":"failed","url":"https://github.com/sam/habit-tracker/actions/runs/1","startedAt":"@T120","completedAt":"@T82"},{"name":"test","outcome":"passed","url":null,"startedAt":"@T120","completedAt":"@T40"}]},
        "review":"review_required","mergeable":"blocked","updatedAt":"@T40","author":{"login":"sam","name":"Sam","bot":false},"createdAt":"@T1740","mergedAt":null,"closedAt":null,"additions":64,"deletions":9,"changedFiles":4},
      "terminals.attach#g-term-dev": {"replay":"\u001b[32m➜\u001b[0m  \u001b[36mhabit-tracker\u001b[0m pnpm dev\r\n\r\n> habit-tracker@0.4.2 dev\r\n> tsx watch src/cli.ts report --json\r\n\r\n"},
      "devices.environment": {"platform":"darwin","ios":true,"iosStream":true,"android":false,"problems":[]},
      "devices.allowed": {"deviceIds":["ios-sim:GALLERY-IPHONE-17"]},
      "devices.list": [{"id":"ios-sim:GALLERY-IPHONE-17","platform":"ios","kind":"simulator","name":"iPhone 17","osVersion":"26.1","model":"iPhone 17","state":"booted","connection":null,"sessionId":"g-panel-main","operator":"@OPERATOR","problems":[],"input":true,"bootedByHost":true}],
      "devices.watch": {"screen":{"width":1206,"height":2622,"orientation":"portrait","codec":"avc1.640033"}},
      "devices.frame": {"frame":null},
      "devices.unwatch": null,
      "devices.ack": null
      }
      """#
  }

  /// The fixtures by method, one keyed `method#id` first for the terminal, device, background
  /// command or session the call names; watching the device sends the seed picture as its first frame.
  final class PanelChannel: HostChannel {
    let answers: [String: JSONValue]
    let seed: Data?
    /// The whole thread the main session's pages are cut from, when it is sent in pages.
    let paged: [JSONValue]
    /// Answers made when asked, by method and the id the call names, ahead of the fixtures.
    let made: (@MainActor @Sendable (_ method: String, _ id: String) -> JSONValue?)?
    /// How long a call waits for its answer, by method and the id the call names, as a computer
    /// away from the phone takes; a batch of calls waits once, for its longest.
    let delay: (@Sendable (_ method: String, _ id: String) -> Duration?)?
    /// The calls answered so far, by method.
    var answered: [String: Int] { calls.withLock { $0 } }
    private let calls = Mutex<[String: Int]>([:])
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation
    private static let idKeys = ["taskId", "id", "deviceId", "sessionId"]

    init(
      answers: [String: JSONValue], seed: Data?, paged: [JSONValue] = [],
      made: (@MainActor @Sendable (_ method: String, _ id: String) -> JSONValue?)? = nil,
      delay: (@Sendable (_ method: String, _ id: String) -> Duration?)? = nil
    ) {
      self.answers = answers
      self.seed = seed
      self.paged = paged
      self.made = made
      self.delay = delay
      (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      events.yield(.state(.connected))
      events.yield(.terminal(allowed: true))
    }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      if let wait = wait(method, params) { try await Task.sleep(for: wait) }
      return try await answer(method, params)
    }

    func requests(_ calls: [(method: String, params: JSONValue)]) async -> [Result<JSONValue, any Error>] {
      // The whole batch in one round trip, as a host answers it.
      if let wait = calls.compactMap({ wait($0.method, $0.params) }).max() { try? await Task.sleep(for: wait) }
      var results: [Result<JSONValue, any Error>] = []
      for call in calls {
        do { results.append(.success(try await answer(call.method, call.params))) } catch {
          results.append(.failure(error))
        }
      }
      return results
    }

    private func wait(_ method: String, _ params: JSONValue) -> Duration? {
      Self.idKeys.lazy.compactMap { params[$0]?.stringValue }.first.flatMap { delay?(method, $0) }
    }

    private func answer(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      calls.withLock { $0[method, default: 0] += 1 }
      if method == "sessions.page", !paged.isEmpty, let before = params["before"]?.intValue {
        return BenchThread.page(of: paged, before: before, from: params["from"]?.intValue)
      }
      if method == "devices.watch", let seed, let deviceId = params["deviceId"]?.stringValue {
        events.yield(
          .event([
            "type": "device.frame", "deviceId": .string(deviceId), "seq": 1, "kind": "seed",
            "data": .string(seed.base64EncodedString()),
          ]))
      }
      for key in Self.idKeys {
        guard let id = params[key]?.stringValue else { continue }
        if let answer = await made?(method, id) ?? answers["\(method)#\(id)"] { return answer }
      }
      if let answer = answers[method] { return answer }
      throw HostRequestError(code: "unknown_method", message: method)
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    /// Sends an event as the host would, unasked.
    func emit(_ event: JSONValue) {
      events.yield(.event(event))
    }

    /// Says the connection is in `state`, as when it drops and is made again.
    func change(to state: ConnectionState) {
      events.yield(.state(state))
    }
  }
#endif
