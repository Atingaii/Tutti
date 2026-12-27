#if DEBUG
  import Foundation
  import KettuKit

  /// Threads for sessions the galleries only list: a short finished conversation, the same with a
  /// turn that runs, was stopped or failed, one whose message names another session, one that waits
  /// for permissions under a thread long enough to scroll them away, and one of steps that open under
  /// a plan (`steps`), to open and close them at its end and further up. The panel
  /// gallery opens one with `-KettuPanelThread <kind>`, and the demo answers a session's opening
  /// with the kind its status calls for. None of it is in a Release build.
  enum SessionGallery {
    enum Kind: String { case done, running, queue, stopped, failed, mentions, asks, steps }

    static func entries(_ kind: Kind, now: Double) -> JSONValue {
      func at(_ seconds: Double) -> JSONValue { .double(now - seconds * 1000) }
      func user(_ id: String, _ text: String, _ seconds: Double) -> JSONValue {
        [
          "kind": "user", "id": .string(id), "content": [["type": "text", "text": .string(text)]], "at": at(seconds),
        ]
      }
      func agent(_ id: String, _ markdown: String, _ seconds: Double) -> JSONValue {
        [
          "kind": "agent", "id": .string(id), "markdown": .string(markdown), "attachments": [], "streaming": false,
          "at": at(seconds),
        ]
      }
      func tool(_ id: String, _ kind: String, _ title: String, _ status: String = "completed") -> JSONValue {
        [
          "kind": "tool", "id": .string(id), "title": .string(title), "toolKind": .string(kind),
          "status": .string(status), "content": [], "locations": [], "permission": nil, "permissionResult": nil,
          "rawInput": kind == "execute" ? .string(String(title.dropFirst(4))) : nil,
        ]
      }
      func end(_ id: String, _ reason: String, _ seconds: Double) -> JSONValue {
        ["kind": "turn_end", "id": .string(id), "stopReason": .string(reason), "durationMs": .double(seconds * 1000)]
      }
      let first: [JSONValue] = [
        user("u-1", "Why does the streak reset at midnight UTC instead of local time?", 1500),
        agent(
          "m-1",
          "So the streak now resets at local midnight, read from the habit's own time zone, and the two tests that pinned UTC pass with the new rule.",
          1370),
        end("e-1", "end_turn", 131),
      ]
      let work: [JSONValue] = [
        tool("t-1", "read", "Read src/report.ts"), tool("t-2", "read", "Read src/cli.ts"),
        tool("t-3", "read", "Read test/report.test.ts"), tool("t-4", "edit", "Edit src/report.ts"),
        tool("t-5", "edit", "Edit test/report.test.ts"), tool("t-6", "execute", "Run pnpm test"),
      ]
      let ask = user("u-2", "Add a `--json` flag to the report command. Same columns as the table.", 300)
      let answer = agent(
        "m-2",
        """
        The report command now takes `--json`. It prints the same rows the table shows, so scripts get one object per habit.

        - Dates are ISO 8601 in the user's time zone.
        - An empty report prints `[]` and exits with 0.
        - Changed `src/report.ts` and `test/report.test.ts`; 14 tests pass.
        """, 236)
      switch kind {
      case .done: return .array(first + [ask] + work + [answer, end("e-2", "end_turn", 64)])
      case .running, .queue:
        return .array(first + [ask] + work.prefix(5) + [tool("t-6", "execute", "Run pnpm test", "in_progress")])
      case .stopped: return .array(first + [ask] + work.prefix(3) + [end("e-2", "cancelled", 41)])
      case .failed:
        return .array(
          first + [ask] + work.prefix(4) + [
            [
              "kind": "notice", "id": "n-2", "severity": "error", "title": "The model provider is overloaded",
              "description": "It answered 529 four times in a row. Nothing you sent is lost.",
              "cause": "overloaded",
            ]
          ])
      case .mentions:
        let text = SessionMentionDraft.write("Follow what @session:g-sub-review found, then fix the flag.") { id in
          (
            SessionMention(
              sessionId: id, projectPath: "/Users/me/Dev/habit-tracker", projectName: "habit-tracker",
              title: "Review the --json flag"), "closed"
          )
        }
        return .array(first + [user("u-2", text, 300), answer, end("e-2", "end_turn", 64)])
      case .steps: return .array(steps(now))
      case .asks:
        func waits(_ id: String, _ command: String) -> JSONValue {
          [
            "kind": "tool", "id": .string(id), "title": "Run a command", "toolKind": "execute", "status": "pending",
            "content": [], "locations": [], "permissionResult": nil, "rawInput": .string(command),
            "permission": [
              "requestId": .string("r-\(id)"),
              "options": [
                ["id": "once", "name": "Allow once", "kind": "allow_once"],
                ["id": "always", "name": "Always allow", "kind": "allow_always"],
                ["id": "deny", "name": "Deny", "kind": "reject_once"],
              ],
            ],
          ]
        }
        let turns = (0..<8).flatMap { turn in
          [
            user("u-a\(turn)", "What did step \(turn + 1) change?", 1500),
            agent(
              "m-a\(turn)",
              "It moved the streak rule into its own file.\n\n- One test is new.\n- The report is the same.",
              1400), end("e-a\(turn)", "end_turn", 20),
          ]
        }
        return .array(
          turns + [
            ask, waits("w-push", "git push --force origin main && npm publish"), waits("w-test", "npm test"),
            waits("w-clean", "git clean -fdx src test"),
          ])
      }
    }

    /// Six turns of steps that hold something to open: a run of several, a lone one, one with a long
    /// output and one that failed, near the end of a turn that was stopped, with a plan not done.
    private static func steps(_ now: Double) -> [JSONValue] {
      func words(_ id: String, _ markdown: String) -> JSONValue {
        [
          "kind": "agent", "id": .string(id), "markdown": .string(markdown), "attachments": [], "streaming": false,
          "at": .double(now - 600_000),
        ]
      }
      func step(
        _ id: String, _ kind: String, _ title: String, _ output: String, _ status: String = "completed"
      ) -> JSONValue {
        [
          "kind": "tool", "id": .string(id), "title": .string(title), "toolKind": .string(kind),
          "status": .string(status), "content": [["type": "markdown", "markdown": .string("```\n\(output)\n```")]],
          "locations": [], "permission": nil, "permissionResult": nil,
          "rawInput": kind == "execute" ? .string(title) : nil,
        ]
      }
      let tests = (1...16).map { "\u{2713} report \($0) (\($0 * 3) ms)" }.joined(separator: "\n")
      let turns: [JSONValue] = (0..<6).flatMap { turn -> [JSONValue] in
        let last = turn == 5
        let ask = last ? "Submit it now." : "Check column \(turn + 1) of the report."
        return [
          [
            "kind": "user", "id": .string("u-s\(turn)"), "at": .double(now - Double(900 - turn * 60) * 1000),
            "content": [["type": "text", "text": .string(ask)]],
          ],
          words(
            "m-s\(turn)a", "I will read the report first, then run its tests, so the change is checked against both."),
          step(
            "t-s\(turn)a", "read", "Read src/report.ts",
            "export function report(rows: Row[]) {\n  return rows.map(formatRow)\n}"),
          step("t-s\(turn)b", "search", "Search formatRow", "src/cli.ts:12\nsrc/weekly.ts:40"),
          step("t-s\(turn)c", "execute", "pnpm test", tests),
          words(
            "m-s\(turn)b", "The report prints the same rows as the table. The form needs an address and a few words."),
          step("t-s\(turn)d", "execute", "pnpm report --json", tests),
          words("m-s\(turn)c", "All of it is filled in."),
          step(
            "t-s\(turn)e", "fetch", "Fetch example.com/report", "The page is still waiting for its check.",
            last ? "failed" : "completed"),
          words("m-s\(turn)d", "This turn ends here."),
          [
            "kind": "turn_end", "id": .string("e-s\(turn)"), "stopReason": .string(last ? "cancelled" : "end_turn"),
            "durationMs": 110_000,
          ],
        ]
      }
      let plan: JSONValue = [
        "kind": "plan", "id": "p-s",
        "items": .array(
          [
            ("Read the report", "completed"), ("Fill in the form", "completed"),
            ("Submit the form and wait for its answer by mail", "in_progress"),
          ]
          .map { ["content": .string($0.0), "priority": "medium", "status": .string($0.1)] }),
      ]
      return Array(turns.dropLast()) + [plan] + turns.suffix(1)
    }

    /// Messages that wait for the turn to end.
    static func queue(_ now: Double) -> JSONValue {
      let texts = ["Then update the README examples", "Open a pull request once the tests pass"]
      return .array(
        texts.enumerated().map { index, text in
          [
            "id": .string("q-\(index)"), "content": [["type": "text", "text": .string(text)]],
            "at": .double(now - Double(60 - index * 20) * 1000),
          ]
        })
    }

    /// The panel gallery's snapshot with a thread of this kind.
    static func open(_ snapshot: JSONValue, kind: Kind, now: Double) -> JSONValue {
      guard case .object(var open) = snapshot, case .object(var session)? = open["session"] else { return snapshot }
      let runs = kind == .running || kind == .queue
      session["status"] = .string(
        runs ? "running" : kind == .failed ? "failed" : kind == .asks ? "awaiting_permission" : "ready")
      session["turnStartedAt"] = runs ? .double(now - 48_000) : .null
      session["usage"] = ["used": 64_000, "size": 200_000]
      if kind == .queue { session["queue"] = queue(now) }
      open["session"] = .object(session)
      open["entries"] = entries(kind, now: now)
      return .object(open)
    }

    /// A listed session opened in the demo, from its row: the panel's snapshot under its name.
    static func open(_ row: JSONValue, like snapshot: JSONValue, waiting: [JSONValue], now: Double) -> JSONValue {
      let status = row["status"]?.stringValue ?? "ready"
      let kind: Kind =
        switch status {
        case "running", "starting", "awaiting_permission", "awaiting_input": .running
        case "failed": .failed
        default: .done
        }
      guard case .object(var opened) = open(snapshot, kind: kind, now: now),
        case .object(var session)? = opened["session"]
      else { return snapshot }
      for key in ["id", "agentId", "projectPath", "status", "title", "createdAt", "updatedAt", "parentId", "origin"] {
        if let value = row[key] { session[key] = value }
      }
      session["background"] = []
      opened["session"] = .object(session)
      if !waiting.isEmpty, case .array(let entries)? = opened["entries"] {
        opened["entries"] = .array(entries.dropLast() + waiting)
      }
      return .object(opened)
    }

    /// What a search of the demo's conversations finds.
    static func search(_ query: String, in rows: [JSONValue]) -> JSONValue {
      let line = "So the streak now resets at local midnight, and the flaky streak test passes"
      guard line.localizedStandardContains(query) else { return ["hits": []] }
      let ids = rows.filter { ["user", "bot_main"].contains($0["origin"]?.stringValue) }.prefix(3)
      return [
        "hits": .array(
          ids.compactMap { $0["id"]?.stringValue }.map { id in
            [
              "sessionId": .string(id), "pos": 1, "entryId": "m-1", "role": "agent",
              "snippet": .string("\u{2026}now resets at local midnight, and the flaky streak test passes"),
              "matches": 1,
            ]
          })
      ]
    }

    /// The working tree of the session at work.
    static let changes: JSONValue = [
      ["path": "src/report.ts", "oldPath": nil, "status": "modified", "insertions": 28, "deletions": 7],
      ["path": "src/cli.ts", "oldPath": nil, "status": "modified", "insertions": 5, "deletions": 2],
      ["path": "test/report.test.ts", "oldPath": nil, "status": "added", "insertions": 8, "deletions": 0],
    ]

    static let diff: JSONValue = [
      "path": "src/report.ts",
      "oldText":
        "export function report(rows: Row[]) {\n  const lines = rows.map(formatRow)\n  return lines.join('\\n')\n}\n",
      "newText":
        "export function report(rows: Row[], json = false) {\n  if (json) return JSON.stringify(rows.map(toRow))\n  const lines = rows.map(formatRow)\n  return lines.join('\\n')\n}\n",
      "binary": false, "tooLarge": false,
    ]
  }
#endif
