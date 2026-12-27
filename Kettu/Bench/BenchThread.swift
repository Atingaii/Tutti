#if DEBUG
  import Foundation
  import KettuKit
  import UIKit

  /// A long thread made up for the session benches, with no real data: 99 finished turns and the
  /// start of a running one, about 22 entries a turn, most of them tool calls, each turn ending on a
  /// reply long with code, a table and maths of its own. Each turn also has the cards of the
  /// gallery's other sessions it started, and some open on a report or a message from one of them
  /// or end their steps on a workflow step's report, which read those sessions' summaries. `stream`
  /// writes the rest of the running turn at an agent's pace. The panel gallery's main session shows
  /// it with `-KettuPanelThread bench`.
  enum BenchThread {
    static let sessionId = "g-panel-main"
    private static let turns = 100
    /// The running turn's entries the snapshot holds: the message, the thought and 8 steps.
    private static let started = 10
    /// The gallery's sub-agents and sessions the turns' cards show, one of each a turn in turn.
    private static let subagents = ["g-sub-callers", "g-sub-shape", "g-sub-tests", "g-sub-readme"]
    private static let startedSessions = ["g-sub-csv", "g-sub-review"]
    /// The other sessions whose summaries the benches send again while they run, as the host does
    /// while those sessions work: a sub-agent and a session the thread's cards show.
    static let busy = ["g-sub-callers", "g-sub-csv"]

    /// About 2,250 entries, oldest first; or `count` turns numbered from `first`.
    static func entries(_ now: Double, count: Int = turns, first: Int = 0) -> JSONValue {
      var entries: [JSONValue] = []
      for index in 0..<count {
        let at = now - Double(count - index) * 300_000
        let all = turn(first + index, at: at)
        entries += index == count - 1 ? Array(all.prefix(started)) : all
      }
      return .array(entries)
    }

    /// The page of `all` that ends below `before`, as a computer cuts it: at least 60 entries, or
    /// back to `from`, to the start of their turn and 500 at most.
    nonisolated static func page(of all: [JSONValue], before: Int, from: Int? = nil) -> JSONValue {
      var start = max(0, min(before, from ?? before - 60))
      while start > 0, all[start]["kind"]?.stringValue != "user" { start -= 1 }
      start = max(start, before - 500)
      return ["entries": .array(Array(all[start..<before])), "older": start > 0 ? .int(start) : nil]
    }

    /// The memory bench's sessions: 25 turns each, about the host's own page, numbered apart so no
    /// two share an entry.
    static let memorySessions = 20
    static func memoryId(_ index: Int) -> String { "bench-memory-\(index)" }
    /// The memory bench's session with two runs of three screenshots each.
    static let shotsId = "bench-shots"
    /// The memory bench's session whose replies name six of the project's screenshots, which
    /// `picture` reads out at an iPhone's full size.
    static let picturesId = "bench-pictures"
    /// The idle bench's session: a short exchange, its turn over, with Ultracode on.
    static let idleId = "bench-idle"
    /// The code bench's session: the user's message, its turn at work.
    static let codeId = "bench-code"
    /// The open bench's sessions, each saved on the device before it is opened: 30 turns, more
    /// than the device keeps of a session, numbered apart so no two share an entry.
    static let openSessions = 6
    static func openId(_ index: Int) -> String { "bench-open-\(index)" }
    /// One more, saved like them, whose computer takes 3 s to answer.
    static let slowOpenId = openId(openSessions + 1)
    /// The turns the host's answer to opening one holds, its latest page.
    private static let openPage = 10

    /// What `sessions.open` gives for one of the memory, idle, code or open benches' sessions, made
    /// when it is asked for, so that the computer's side keeps none of what the app reads; with
    /// `saved`, an open bench session whole, as the device saved it before.
    static func snapshot(_ id: String, now: Double, saved: Bool = false) -> JSONValue? {
      let entries: JSONValue
      var config: JSONValue = []
      var running = false
      if id == codeId {
        entries = [
          [
            "kind": "user", "id": "code-u", "content": [["type": "text", "text": "Print the whole report module."]],
            "at": .double(now - 20_000),
          ]
        ]
        running = true
      } else if id == shotsId {
        entries = shots(now)
      } else if id == picturesId {
        entries = pictures(now)
      } else if id == idleId {
        entries = [
          [
            "kind": "user", "id": "idle-u", "content": [["type": "text", "text": "Is the report ready?"]],
            "at": .double(now - 600_000),
          ],
          [
            "kind": "agent", "id": "idle-m",
            "markdown": "Yes: `pnpm report` prints the table, and `--json` the same rows as JSON.",
            "attachments": [], "streaming": false, "at": .double(now - 590_000),
          ],
        ]
        config = [
          [
            "id": "model", "name": "Model", "category": "model", "type": "select", "value": "opus",
            "choices": [["value": "opus", "name": "Opus 5.5"], ["value": "sonnet", "name": "Sonnet 5.5"]],
          ],
          [
            "id": "__ultracode", "name": "Ultracode", "category": "other", "type": "boolean", "value": true,
            "idleOnly": true,
          ],
        ]
      } else if let index = Int(id.trimmingPrefix("bench-memory-")), memoryId(index) == id {
        entries = Self.entries(now, count: 25, first: index * 1000)
      } else if let index = Int(id.trimmingPrefix("bench-open-")), openId(index) == id {
        guard case .array(let all) = Self.entries(now, count: 30, first: 50_000 + index * 100) else { return nil }
        // The host's answer holds its latest page; the device saved more of it before.
        entries = .array(saved ? all : Array(all.suffix(all.count * openPage / 30)))
      } else {
        return nil
      }
      let session: JSONValue = [
        "id": .string(id), "agentId": "claude-code", "projectPath": "/Users/me/Dev/habit-tracker",
        "acpSessionId": nil, "status": running ? "running" : "ready", "title": .string(id), "config": config,
        "commands": [], "usage": nil, "error": nil, "turnStartedAt": running ? .double(now - 20_000) : nil,
        "turnStartUsed": nil, "createdAt": .double(now - 7_200_000),
        "updatedAt": .double(now - 60_000), "parentId": nil, "origin": "user", "routine": nil, "subagent": nil,
        "queue": [], "queuePaused": false,
      ]
      return ["session": session, "entries": entries, "seq": 0, "older": nil, "plan": nil]
    }

    /// The pieces the code bench's reply comes in: a line, then a long module of about 20 KB in one
    /// code block, as an agent prints a file, then another line.
    static func codeReply() -> [String] {
      let module = (0..<30).map { code($0) }.joined(separator: "\n\n")
      var rest = Substring("Here is the whole module as it is now:\n\n```ts\n\(module)\n```\n\nNothing else changed.")
      var pieces: [String] = []
      while !rest.isEmpty {
        pieces.append(String(rest.prefix(600)))
        rest = rest.dropFirst(600)
      }
      return pieces
    }

    /// The home bench's sessions, made up: 240 conversations across six projects, a few pinned, 20
    /// of them at work with a sub-agent each and 4 waiting for a permission, 30 sub-sessions under
    /// them and 60 archived ones.
    static let homeRunning = (0..<20).map { homeId($0 * 12 + 1) }
    static let homeWaiting = (0..<4).map { homeId($0 * 60 + 7) }
    static func homeId(_ index: Int) -> String { "bench-home-\(index)" }

    static let homeProjectNames = ["habit-tracker", "notes-api", "sync-worker", "web-app", "cli", "infra"]

    /// The six projects the home bench's sessions are in, in the computer's order.
    static func homeProjects() -> JSONValue {
      .array(
        homeProjectNames.enumerated().map { index, name in
          [
            "path": .string("/Users/me/Dev/\(name)"), "name": .string(name), "missing": false,
            "lastOpenedAt": .double(1_795_351_000_000 - Double(index) * 60_000), "pinnedAt": nil, "archivedAt": nil,
            "order": .int(index),
          ]
        })
    }

    static func homeSessions(_ now: Double) -> JSONValue {
      let projects = homeProjectNames
      let titles = [
        "Add a --json flag to the report", "Paginate GET /notes", "Retry sync on a 503", "Speed up the batch writer",
        "Fix the streak at midnight", "Shell completions for zsh", "Weekly habit grid", "Move CI to the new runners",
      ]
      func summary(
        _ index: Int, parent: String? = nil, origin: String = "user", running: Bool = false, waits: Bool = false,
        archived: Bool = false
      ) -> JSONValue {
        let ago = Double(index) * 2_700_000
        let at = running ? now - 5_000 : now - ago
        return [
          "id": .string(homeId(index)), "agentId": index % 3 == 0 ? "codex" : "claude-code",
          "projectPath": .string("/Users/me/Dev/\(projects[index % projects.count])"), "scratch": false,
          "title": .string("\(titles[index % titles.count]) \(index)"),
          "status": .string(running ? "running" : waits ? "awaiting_permission" : "ready"),
          "attention": .string(waits ? "permission" : "none"), "permissionCount": .int(waits ? 1 : 0),
          "createdAt": .double(now - ago - 600_000), "updatedAt": .double(at),
          "parentId": parent.map(JSONValue.string) ?? nil, "origin": .string(origin), "routine": nil, "task": nil,
          "description": origin == "subagent" ? "Explore" : nil,
          "missing": false, "branch": .string("feat/change-\(index)"), "pr": nil, "prs": [], "cache": nil,
          "model": nil, "pinnedAt": index % 40 == 3 ? .double(now - Double(index) * 1000) : nil,
          "archivedAt": archived ? .double(now - ago) : nil, "acpSessionId": nil, "plan": nil,
          "turnStartedAt": running ? .double(now - 60_000) : nil, "activity": nil, "phase": nil, "lastTurn": nil,
        ]
      }
      var all: [JSONValue] = []
      let running = Set(homeRunning)
      for index in 0..<240 {
        let id = homeId(index)
        all.append(summary(index, running: running.contains(id), waits: index % 60 == 7))
        if running.contains(id) { all.append(summary(1000 + index, parent: id, origin: "subagent", running: true)) }
      }
      for index in 240..<270 { all.append(summary(index, parent: homeId((index - 240) * 7))) }
      for index in 270..<330 { all.append(summary(index, archived: true)) }
      return .array(all)
    }

    /// The message, then two runs of three screenshots at an iPhone's full size, each run
    /// followed by a short reply.
    private static func shots(_ now: Double) -> JSONValue {
      var entries: [JSONValue] = [
        [
          "kind": "user", "id": "shots-u", "content": [["type": "text", "text": "Screenshot the report screens"]],
          "at": .double(now - 600_000),
        ]
      ]
      for run in 0..<2 {
        for shot in 0..<3 {
          let number = run * 3 + shot
          let picture: JSONValue = ["kind": "image", "mimeType": "image/png", "data": .string(screenshot(number))]
          entries.append([
            "kind": "tool", "id": .string("shots-t-\(number)"), "title": "Take a screenshot", "toolKind": "other",
            "status": "completed", "content": [["type": "ref", "ref": picture]], "locations": [], "permission": nil,
            "permissionResult": nil, "rawInput": nil,
          ])
        }
        entries.append([
          "kind": "agent", "id": .string("shots-m-\(run)"), "markdown": .string("Run \(run + 1): three screens."),
          "attachments": [], "streaming": false, "at": .double(now - 500_000 + Double(run) * 100_000),
        ])
      }
      return .array(entries)
    }

    /// The message, then replies that name the screenshots: one on its own, four in a row, and one
    /// more on its own.
    private static func pictures(_ now: Double) -> JSONValue {
      let replies = [
        "The report fits on one page now: `shots/report-1.png`",
        "Each week, before and after: `shots/report-2.png`, `shots/report-3.png`, `shots/report-4.png` and `shots/report-5.png`",
        "And an empty week: `shots/report-6.png`",
      ]
      var entries: [JSONValue] = [
        [
          "kind": "user", "id": "pictures-u",
          "content": [["type": "text", "text": "Screenshot the report screens and show me"]],
          "at": .double(now - 600_000),
        ]
      ]
      for (index, reply) in replies.enumerated() {
        entries.append([
          "kind": "agent", "id": .string("pictures-m-\(index)"), "markdown": .string(reply), "attachments": [],
          "streaming": false, "at": .double(now - 500_000 + Double(index) * 60_000),
        ])
      }
      return .array(entries)
    }

    /// What `media.read` gives for a picture the pictures' session names: a screenshot at an
    /// iPhone's full size, made once.
    static func picture() -> JSONValue {
      let data = shot
      return [
        "kind": "granted",
        "media": [
          "name": "report.png", "kind": "image", "mimeType": "image/png", "size": .int(data.count), "width": 1206,
          "height": 2622,
        ],
        "offset": 0, "length": .int(data.count), "bytes": .bytes(data),
      ]
    }

    private static let shot = Data(base64Encoded: screenshot(7)) ?? Data()

    /// A made-up screen as large as an iPhone 17 Pro's, 1206 by 2622 pixels: rows of colored bars,
    /// laid out differently in each shot.
    private static func screenshot(_ number: Int) -> String {
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let size = CGSize(width: 1206, height: 2622)
      let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
        UIColor(white: 0.97, alpha: 1).setFill()
        context.fill(CGRect(origin: .zero, size: size))
        for row in 0..<40 {
          let hue = CGFloat((row * 7 + number * 13) % 100) / 100
          UIColor(hue: hue, saturation: 0.5, brightness: 0.9, alpha: 1).setFill()
          let width = 300 + CGFloat((row * 97 + number * 31) % 800)
          UIBezierPath(
            roundedRect: CGRect(x: 48, y: 200 + CGFloat(row) * 58, width: width, height: 36), cornerRadius: 10
          )
          .fill()
        }
      }
      return png.base64EncodedString()
    }

    /// What the host sends for the rest of the running turn, each batch after its pause: the cards
    /// of the sessions it starts, and steps that start and end, each followed by the session's
    /// summary as the host sends it then, 20 in all; replies written 16 characters every 50 ms, about
    /// what a model writes; then the turn's end.
    static func stream(_ now: Double) -> [(pause: Duration, patches: [JSONValue], summary: Bool)] {
      var batches: [(pause: Duration, patches: [JSONValue], summary: Bool)] = []
      for case .object(var entry) in turn(turns - 1, at: now).dropFirst(started) {
        guard let id = entry["id"]?.stringValue else { continue }
        switch entry["kind"]?.stringValue {
        case "tool":
          let done = entry
          entry["status"] = "in_progress"
          entry["content"] = []
          batches.append((.milliseconds(150), [["op": "entry.add", "entry": .object(entry)]], true))
          batches.append(
            (.milliseconds(600), [["op": "entry.update", "id": .string(id), "changes": .object(done)]], true))
        case "agent":
          let markdown = entry["markdown"]?.stringValue ?? ""
          entry["markdown"] = ""
          entry["streaming"] = true
          batches.append((.milliseconds(150), [["op": "entry.add", "entry": .object(entry)]], false))
          var rest = Substring(markdown)
          while !rest.isEmpty {
            let piece = rest.prefix(16)
            rest = rest.dropFirst(piece.count)
            batches.append(
              (
                .milliseconds(50), [["op": "entry.appendText", "id": .string(id), "text": .string(String(piece))]],
                false
              ))
          }
          batches.append(
            (.milliseconds(50), [["op": "entry.update", "id": .string(id), "changes": ["streaming": false]]], false))
        case "subagent", "session_started":
          batches.append((.milliseconds(150), [["op": "entry.add", "entry": .object(entry)]], true))
        default:
          continue
        }
      }
      batches.append(
        (
          .milliseconds(200),
          [
            [
              "op": "entry.add",
              "entry": ["kind": "turn_end", "id": "end-bench", "stopReason": "end_turn", "durationMs": 95_000],
            ],
            ["op": "session.update", "changes": ["status": "ready", "turnStartedAt": nil]],
          ],
          false
        ))
      return batches
    }

    /// A turn's entries: what opens it, a thought, 8 steps, a short reply, the cards of a sub-agent
    /// and a session the agent started, 8 more steps, every other turn a workflow step's report,
    /// and the long reply. A turn opens on the user's message, or every fourth on Kettu's report
    /// that a started session's turn ended, two turns on from that on a message from another one.
    private static func turn(_ number: Int, at: Double) -> [JSONValue] {
      var entries: [JSONValue] = [
        opening(number, at: at),
        [
          "kind": "thought", "id": .string("th-\(number)"), "markdown": .string(thought), "streaming": false,
          "durationMs": 4_200,
        ],
      ]
      for step in 0..<8 { entries.append(tool(number, step, at: at + Double(step) * 4_000)) }
      entries.append([
        "kind": "agent", "id": .string("m-\(number)-a"), "markdown": .string(midReply), "attachments": [],
        "streaming": false, "at": .double(at + 40_000),
      ])
      entries.append([
        "kind": "subagent", "id": .string("sa-\(number)"), "sessionId": .string(subagents[number % subagents.count]),
      ])
      entries.append([
        "kind": "session_started", "id": .string("ss-\(number)"),
        "sessionId": .string(startedSessions[number % startedSessions.count]),
      ])
      for step in 8..<16 { entries.append(tool(number, step, at: at + Double(step) * 4_000)) }
      if number % 2 == 1 { entries.append(report(number)) }
      entries.append([
        "kind": "agent", "id": .string("m-\(number)-b"), "markdown": .string(reply(number)), "attachments": [],
        "streaming": false, "at": .double(at + 90_000),
      ])
      return entries
    }

    /// The turn's first entry: the user's message, Kettu's report of a started session, or a
    /// message that session sent.
    private static func opening(_ number: Int, at: Double) -> JSONValue {
      switch number % 4 {
      case 0:
        return [
          "kind": "user", "id": .string("r-\(number)"),
          "content": [["type": "text", "text": "Review the --json flag ended."]],
          "from": [
            "sessionId": "g-sub-review", "title": "Review the --json flag",
            "ended": ["agent": "Codex", "stopReason": "end_turn"],
          ],
          "at": .double(at),
        ]
      case 2:
        return [
          "kind": "session_message", "id": .string("q-\(number)"),
          "content": [
            [
              "type": "text",
              "text": .string(
                "The CSV writer needs the same columns. Can `formatRow` give me the window as well, \(30 + number % 5) days?"
              ),
            ]
          ],
          "from": ["sessionId": "g-sub-csv", "title": "Add a --csv flag"],
        ]
      default:
        return [
          "kind": "user", "id": .string("u-\(number)"),
          "content": [["type": "text", "text": .string(asks[number % asks.count])]], "at": .double(at),
        ]
      }
    }

    /// A workflow step's `report_step` call as Kettu answered it, with what it checked.
    private static func report(_ number: Int) -> JSONValue {
      let checks: JSONValue = [
        ["check": "step_open", "ok": true], ["check": "outcome", "ok": true], ["check": "note", "ok": true],
        ["check": "committed", "ok": true],
      ]
      return [
        "kind": "tool", "id": .string("rs-\(number)"), "title": "mcp__kettu__report_step", "toolKind": "other",
        "status": "completed",
        "content": [["type": "markdown", "markdown": "Accepted. The next step starts."]],
        "locations": [], "permission": nil, "permissionResult": nil,
        "rawInput": .string(#"{"outcome":"done","note":"The report writes rows once, as a table or JSON."}"#),
        "structured": ["accepted": true, "checks": checks, "next": ["kind": "start", "steps": ["review"]]],
      ]
    }

    private static func tool(_ number: Int, _ step: Int, at: Double) -> JSONValue {
      let file = files[(number + step) % files.count]
      let path = "/Users/me/Dev/habit-tracker/\(file)"
      let id = JSONValue.string("t-\(number)-\(step)")
      switch step % 4 {
      case 0:
        return [
          "kind": "tool", "id": id, "title": .string("Read \(file)"), "toolKind": "read", "status": "completed",
          "content": [], "locations": [["path": .string(path), "line": 1]], "permission": nil,
          "permissionResult": nil, "rawInput": nil,
        ]
      case 1:
        let found = (0..<9).map { "- \(files[($0 + step) % files.count]):\(12 + $0 * 7)" }.joined(separator: "\n")
        return [
          "kind": "tool", "id": id, "title": "Search for formatRow", "toolKind": "search", "status": "completed",
          "content": [["type": "markdown", "markdown": .string("Found 9 matches\n\n\(found)")]], "locations": [],
          "permission": nil, "permissionResult": nil, "rawInput": #"{"pattern":"formatRow","path":"src"}"#,
        ]
      case 2:
        return [
          "kind": "tool", "id": id, "title": .string("Edit \(file)"), "toolKind": "edit", "status": "completed",
          "content": [
            ["type": "diff", "path": .string(path), "oldText": .string(oldCode), "newText": .string(code(number))]
          ],
          "locations": [["path": .string(path), "line": 12]], "permission": nil, "permissionResult": nil,
          "rawInput": nil,
        ]
      default:
        return [
          "kind": "tool", "id": id, "title": "Run pnpm test --filter report", "toolKind": "execute",
          "status": "completed",
          "content": [["type": "markdown", "markdown": .string("```\n\(testOutput(number))\n```")]],
          "locations": [], "permission": nil, "permissionResult": nil, "rawInput": "pnpm test --filter report",
          "description": "Runs the report tests after the change.",
        ]
      }
    }

    private static let asks = [
      "Why does the streak reset at midnight?", "Plan the report command",
      "Add a --json flag to the report command. Same columns as the table.", "Does --json honor the date range too?",
      "Run the whole suite before you commit", "Now add the same flag to the export command",
      "Open a PR when it passes", "Add shell completions", "Why does zsh completion print twice?",
      "Speed up the sync job", "Retry sync on a 503", "Add a weekly habit grid view",
    ]

    private static let files = [
      "src/report/rows.ts", "src/report/json.ts", "src/report/table.ts", "src/cli/report.ts",
      "test/report.test.ts", "src/sync/retry.ts", "src/streak.ts", "README.md",
    ]

    private static let thought = """
      The rows are built twice, once for the table and once for the JSON. If `formatRow` moves into \
      `rows.ts`, both writers share it and the columns can't drift apart. I should check its callers \
      first, then the tests that pin the table's spacing, since those would break if a column moved.
      """

    private static let midReply = """
      I found where the rows are built. `formatRow` runs in both writers, so I move it into \
      `rows.ts` and point the table and the JSON at it.
      """

    private static let oldCode = """
      export function formatRow(habit: Habit, day: Date): string {
        const done = habit.days.has(isoDay(day))
        return [isoDay(day), habit.name, String(habit.streak), done ? "yes" : "no"].join("  ")
      }

      export function printTable(rows: string[]): void {
        for (const row of rows) console.log(row)
      }
      """

    private static func code(_ number: Int) -> String {
      """
      export interface Row {
        date: string
        habit: string
        streak: number
        done: boolean
        rate: number
      }

      export function formatRow(habit: Habit, day: Date, window = \(30 + number % 5)): Row {
        const key = isoDay(day)
        const days = lastDays(day, window)
        const done = days.filter((d) => habit.days.has(d)).length
        return {
          date: key,
          habit: habit.name,
          streak: habit.streak,
          done: habit.days.has(key),
          rate: days.length === 0 ? 0 : done / days.length,
        }
      }

      export function toTable(rows: Row[]): string[] {
        return rows.map((row) =>
          [row.date, row.habit, String(row.streak), row.done ? "yes" : "no", percent(row.rate)].join("  "),
        )
      }
      """
    }

    private static func testOutput(_ number: Int) -> String {
      let passing = (0..<24).map {
        " \u{2713} report > row \($0 + 1) keeps its columns (\(2 + ($0 * 3 + number) % 9) ms)"
      }
      return
        (["> habit-tracker@0.4.2 test", "> vitest run --filter report", ""] + passing + [
          "", " Test Files  3 passed (3)", "      Tests  \(24 + number % 4) passed (\(24 + number % 4))",
          "   Duration  \(1 + number % 3).\(number % 10)s",
        ]).joined(separator: "\n")
    }

    private static func reply(_ number: Int) -> String {
      """
      ## What changed in turn \(number + 1)

      The report now builds its rows once and writes them as a table or as JSON, so the two can't \
      drift apart again. `formatRow` returns a `Row`, the table formats it with the same spacing as \
      before, and the JSON writer prints the objects as they are. Nothing changes for anyone who \
      runs the command without a flag.

      - `--json` prints one object per row, with ISO 8601 dates in the user's time zone.
      - `--from` and `--to` filter the rows before either writer runs, so a range works the same way.
      - An empty range prints `[]` and exits with 0, which scripts can rely on.
      - The window for the completion rate is \(30 + number % 5) days, the same as the weekly grid.

      ```ts
      \(code(number))
      ```

      | Column | Table | JSON | Notes |
      | --- | --- | --- | --- |
      | date | 2026-11-\(10 + number % 18) | "2026-11-\(10 + number % 18)" | local midnight, never UTC |
      | habit | Read | "Read" | as the user named it |
      | streak | \(number % 40) | \(number % 40) | days in a row, today included |
      | done | yes | true | whether today is done |
      | rate | \(80 + number % 20)% | 0.\(80 + number % 20) | share of the window done |

      The completion rate is the share of days done in the window:

      \(maths(number))

      I ran the report tests and the whole suite: **all \(24 + number % 4) tests pass**, and the \
      snapshot of the table is unchanged. See the [report docs](https://example.com/docs/report) for \
      the flags; I updated the examples there, and `pnpm lint` is clean.
      """
    }

    /// The reply's maths: one formula on lines of its own and six within the text, all naming the
    /// turn, so no reply draws one that another reply drew.
    private static func maths(_ number: Int) -> String {
      let turnNumber = number + 1
      let days = 30 + number % 5
      let done = days - 1 - number % 6
      let rate = String(format: "%.2f", Double(done) / Double(days))
      let percent = Int((Double(done) * 100 / Double(days)).rounded())
      return """
        $$
        r_{\(turnNumber)} = \\frac{1}{\(days)} \\sum_{i=1}^{\(days)} d_{\(turnNumber),i}
        $$

        so a \(days)-day window with \(done) days done gives $$r_{\(turnNumber)} = \(done)/\(days) \\approx \(rate)$$, \
        which the table rounds to \(percent)%. The streak $$s_{\(turnNumber)} = \(number % 40)$$ counts back \
        from today and stops at the first day missed, so one missed day costs \
        $$\\Delta r_{\(turnNumber)} = 1/\(days)$$ of the rate and starts the streak again. The weekly grid \
        has $$w_{\(turnNumber)} = \\lceil \(days)/7 \\rceil = \((days + 6) / 7)$$ rows, each day is \
        $$d_{\(turnNumber),i} \\in \\{0, 1\\}$$, and the trend line averages two windows, \
        $$\\bar{r}_{\(turnNumber)} = (r_{\(turnNumber)} + r_{\(number)})/2$$.
        """
    }
  }
#endif
