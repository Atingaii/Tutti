#if DEBUG
  import Foundation
  import KettuKit

  /// Tasks on fixtures for the task page's states a test host cannot make. `-KettuGallery flow`
  /// with `-KettuFlowTask` set to `review` (Design waits for its review), `reviews` (two parallel
  /// steps wait for theirs, each with only a note), `timeline` (the next step is being picked),
  /// `yours` (a person's step), `stuck`, `blocked` or `done` lists that task on Home; `step` and
  /// `refused` have Build's second round at work, its session reporting or picking;
  /// `pin` has Build's first round at work, with Codex's 5-hour window nearly full.
  /// None of it is in a Release build.
  enum FlowTaskGallery {
    static var state: String? { UserDefaults.standard.string(forKey: "KettuFlowTask") }

    static let taskId = "t-gallery-task"
    private static let tracker = "/Users/me/Dev/habit-tracker"
    private static let branch = "kettu/export-shortcut"
    private static let prURL = "https://github.com/kettu/habit-tracker/pull/214"

    /// The answers the task's state adds to the computer's.
    static func answers(_ answers: inout [String: JSONValue], now: Double) {
      guard let state else { return }
      let view = view(state, now: now)
      guard case .object(let fields) = view else { return }
      var summary = fields
      for key in [
        "text", "pace", "paceReason", "workflow", "workflowHash", "pins", "notes", "rounds", "waiting",
        "arrows", "needs", "deliverables",
      ] {
        summary.removeValue(forKey: key)
      }
      answers["tasks.list"] = [.object(summary)]
      answers["tasks.get#\(taskId)"] = view
      answers["tasks.get"] = view
      answers["tasks.watch"] = .null
      answers["tasks.unwatch"] = .null
      answers["git.pullRequest"] = [
        "url": .string(prURL), "owner": "kettu", "repo": "habit-tracker", "number": 214,
        "title": "Add an Export shortcut", "state": "merged", "head": .string(branch), "base": "main",
        "checks": ["state": "passing", "passed": 4, "failed": 0, "pending": 0, "runs": []], "mergeable": "unknown",
        "updatedAt": .double(now - 60_000), "createdAt": .double(now - 9 * 60_000), "mergedAt": .double(now - 60_000),
        "author": ["login": "sam", "bot": false],
      ]
      if let options = answers["agents.options"] { answers["agents.options"] = efforts(named(options)) }
      answers["workflows.settings"] = [
        "suggest": true,
        "agents": [
          ["agentId": "claude-code", "allowed": true, "byDefault": true],
          ["agentId": "codex", "allowed": true, "byDefault": true],
        ],
      ]
      document(&answers, now: now)
      if state == "step" || state == "refused" { stepSession(&answers, now: now, refused: state == "refused") }
      if state == "blocked", let agents = answers["agents.list"] { answers["agents.list"] = usedUp(agents, now: now) }
      if state == "pin" {
        if let agents = answers["agents.list"] { answers["agents.list"] = nearlyFull(agents, now: now) }
        // The library holds the task's workflow, so the pick sheet links to its page.
        answers["workflows.list"] = [
          [
            "id": "feature-development", "source": "community", "workflow": workflow("Feature development", feature),
            "name": "Feature development", "problems": [], "approval": "approved", "hash": "gallery", "origin": nil,
            "file": "/Users/me/.kettu/workflows/feature-development.yaml", "addedAt": .double(now - 86_400_000),
            "pins": [:],
          ]
        ]
      }
    }

    private static let stepSessionId = "g-step-build-2"

    /// Build's second round's session: its report accepted, or refused and then its pick for Code
    /// review.
    private static func stepSession(_ answers: inout [String: JSONValue], now: Double, refused: Bool) {
      let summary: JSONValue = [
        "id": .string(stepSessionId), "agentId": "claude-code", "projectPath": .string(tracker), "scratch": false,
        "title": "Build", "status": "closed", "attention": "none", "permissionCount": 0,
        "createdAt": .double(now - 6 * 60_000), "updatedAt": .double(now - 60_000), "parentId": nil, "origin": "task",
        "routine": nil, "task": ["taskId": .string(taskId), "stepId": "build", "roundId": "r-build-2"],
        "description": nil, "missing": false, "branch": .string(branch), "pr": nil, "prs": [], "cache": nil,
        "model": "fable", "pinnedAt": nil, "archivedAt": nil, "acpSessionId": nil, "plan": nil, "turnStartedAt": nil,
        "activity": nil, "phase": nil, "lastTurn": nil,
      ]
      answers["tasks.sessions#\(taskId)"] = [summary]
      answers["tasks.sessions"] = [summary]
      let tool = { (id: String, title: String, kind: String, input: String?) -> JSONValue in
        [
          "kind": "tool", "id": .string(id), "title": .string(title), "toolKind": .string(kind), "status": "completed",
          "content": [], "locations": [], "permission": nil, "permissionResult": nil,
          "rawInput": input.map(JSONValue.string) ?? nil,
        ]
      }
      let line = { (check: String, ok: Bool) -> JSONValue in ["check": .string(check), "ok": .bool(ok), "detail": nil] }
      let report = { (accepted: Bool) -> JSONValue in
        [
          "kind": "tool", "id": .string(accepted ? "s-report-2" : "s-report-1"), "title": "mcp__kettu__report_step",
          "toolKind": "other", "status": accepted ? "completed" : "failed",
          "content": [
            [
              "type": "markdown",
              "markdown": accepted
                ? "Accepted. Code review starts next."
                : "Refused:\n- Its changes are committed: there are uncommitted changes in the worktree.",
            ]
          ],
          "locations": [], "permission": nil, "permissionResult": nil,
          "rawInput": "{\"outcome\":\"Done\",\"note\":\"Both problems are fixed.\"}",
          "structured": [
            "accepted": .bool(accepted),
            "checks": [line("step_open", true), line("outcome", true), line("committed", accepted)],
            "next": accepted ? ["kind": "start", "steps": ["code-review"]] : ["kind": "retry"],
          ],
        ]
      }
      let reason = "Another agent should read what I built, and GPT-5.5 at High is enough for a change of three files."
      let pick: JSONValue = [
        "kind": "tool", "id": "s-pick", "title": "mcp__kettu__pick_step_agents", "toolKind": "other",
        "status": "completed",
        "content": [["type": "markdown", "markdown": "Accepted. Code review starts next with Codex."]],
        "locations": [], "permission": nil, "permissionResult": nil,
        "rawInput": .string(
          "{\"picks\":[{\"step\":\"code-review\",\"agent\":\"codex\",\"model\":\"gpt-5.5\",\"effort\":\"high\",\"reason\":\"\(reason)\"}]}"
        ),
        "structured": [
          "accepted": true,
          "checks": [
            [
              "step": "code-review",
              "lines": [line("step", true), line("allowed", true), line("limit", true), line("review", true)],
            ]
          ],
          "next": ["kind": "start", "steps": ["code-review"]],
        ],
      ]
      let entries: [JSONValue] =
        refused
        ? [report(false), tool("s-commit", "git commit -am \"Fix the search box shortcut\"", "execute", nil), pick]
        : [
          tool("s-edit-1", "Edit src/search-box.tsx", "edit", nil),
          tool("s-edit-2", "Edit src/shortcuts.ts", "edit", nil),
          tool("s-edit-3", "Edit src/shortcuts.test.ts", "edit", nil),
          tool("s-test", "pnpm test", "execute", nil),
          [
            "kind": "agent", "id": "s-m-1",
            "markdown":
              "Both are fixed. The search box no longer handles the key itself, and the clash hint has a test; 31 tests pass.",
            "attachments": [], "streaming": false, "at": .double(now - 2 * 60_000),
          ],
          report(true),
          ["kind": "turn_end", "id": "s-end", "stopReason": "end_turn", "durationMs": 200_000, "after": nil],
        ]
      let config: JSONValue = [
        [
          "id": "mode", "name": "Mode", "category": "mode", "type": "select", "value": "default",
          "choices": [["value": "default", "name": "Ask", "description": "Asks before edits"]],
        ],
        [
          "id": "model", "name": "Model", "category": "model", "type": "select", "value": "fable",
          "choices": [["value": "fable", "name": "Fable 5.2"], ["value": "opus", "name": "Opus 5.5"]],
        ],
        [
          "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
          "choices": [["value": "medium", "name": "Medium"], ["value": "high", "name": "High"]],
        ],
      ]
      answers["sessions.open#\(stepSessionId)"] = [
        "session": [
          "id": .string(stepSessionId), "agentId": "claude-code", "projectPath": .string(tracker), "acpSessionId": nil,
          "status": "closed", "title": "Build", "config": config,
          "usage": [
            "used": 82_000, "size": 200_000, "cost": nil, "tokens": nil,
            "cache": ["lastRequestAt": .double(now - 60_000), "ttl": 300_000],
          ],
          "error": nil, "turnStartedAt": nil, "turnStartUsed": nil, "createdAt": .double(now - 6 * 60_000),
          "updatedAt": .double(now - 60_000), "parentId": nil, "origin": "task", "routine": nil, "subagent": nil,
          "queue": [], "queuePaused": false, "commands": [],
        ],
        "entries": .array(entries), "seq": 1, "older": nil, "plan": nil,
      ]
    }

    /// Design's second version, with the one comment the person left on it.
    private static func document(_ answers: inout [String: JSONValue], now: Double) {
      let marked = "The search box and other text fields pass ⌘⇧E to the window when focused"
      let markdown = """
        ## Goal

        Pressing ⌘⇧E exports the current view wherever focus is, just like tapping Export. The button’s tooltip shows the shortcut.

        ## Approach

        - Register the shortcut at the window level in `useShortcut`, not on the Export button.
        - \(marked); other combinations work as before.
        - If it clashes with a system shortcut, the first press shows a hint on where to change it.

        ## Scope

        `src/shortcuts.ts`, `src/search-box.tsx` and `src/export/button.tsx`, plus tests for clashes.

        ## Out of scope

        Custom shortcuts. The key stays fixed in this version.
        """
      let bytes = Data(markdown.utf8)
      answers["artifacts.read"] = [
        "title": "Design", "version": 2, "html": "",
        "files": [["path": "document.md", "size": .int(bytes.count), "type": "text/markdown"]],
        "type": ["name": "document", "format": 1],
      ]
      answers["artifacts.file"] = ["bytes": .string(bytes.base64EncodedString())]
      answers["artifacts.comments"] = [
        [
          "id": "c-1",
          "anchor": [
            "version": 2, "path": "document.md", "page": nil, "offset": nil, "tag": nil, "text": .string(marked),
            "missing": false,
          ],
          "comments": [
            [
              "author": ["person": "You", "session": nil], "createdAt": .double(now - 2 * 60_000),
              "body": "Try it in the search box too, it has shortcuts of its own.",
            ]
          ],
          "resolvedAt": nil, "sentAt": nil, "sentTo": nil,
        ]
      ]
      answers["artifacts.watch"] = .null
      answers["artifacts.unwatch"] = .null
    }

    /// The fixture's own model names, as the host's option cache would give them.
    private static func named(_ value: JSONValue) -> JSONValue {
      switch value {
      case .array(let items):
        if items.contains(where: { $0["value"] == "claude-opus-4-1" && $0["name"] == "Opus" }) {
          return [
            ["value": "opus", "name": "Opus 5.5"], ["value": "fable", "name": "Fable 5.2"],
            ["value": "sonnet", "name": "Sonnet 5.5"],
          ]
        }
        return .array(items.map(named))
      case .object(let fields):
        return .object(fields.mapValues(named))
      case "claude-opus-4-1":
        return "opus"
      default:
        return value
      }
    }

    /// The efforts Claude Code and Codex offer, which a pick names.
    private static func efforts(_ value: JSONValue) -> JSONValue {
      guard case .array(let items) = value else { return value }
      return .array(
        items.map { item in
          guard item["agentId"] == "codex" || item["agentId"] == "claude-code", case .object(var fields) = item,
            case .array(var config)? = fields["config"]
          else { return item }
          config.append([
            "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
            "choices": [
              ["value": "low", "name": "Low"], ["value": "medium", "name": "Medium"],
              ["value": "high", "name": "High"],
              ["value": "xhigh", "name": "Xhigh"],
            ],
          ])
          fields["config"] = .array(config)
          return .object(fields)
        })
    }

    /// Codex's 5-hour window at 93%, read last, so it is the account's newest reading.
    private static func nearlyFull(_ value: JSONValue, now: Double) -> JSONValue {
      guard case .array(let items) = value else { return value }
      return .array(
        items.map { item in
          guard item["id"] == "codex", case .object(var fields) = item, case .array(let limits)? = fields["limits"]
          else { return item }
          fields["limits"] = .array(
            limits.map { limit in
              guard limit["window"] == "five_hour", case .object(var window) = limit else { return limit }
              window["usedPercent"] = 93
              window["observedAt"] = .double(now - 60_000)
              window["resetsAt"] = .double(now + 2 * 3_600_000)
              return .object(window)
            })
          return .object(fields)
        })
    }

    /// Claude Code's 5-hour window used up until 11:20.
    private static func usedUp(_ value: JSONValue, now: Double) -> JSONValue {
      switch value {
      case .array(let items): return .array(items.map { usedUp($0, now: now) })
      case .object(var fields):
        if fields["window"] == "five_hour" {
          fields["usedPercent"] = 100
          fields["resetsAt"] = .double(resetAt(now))
          fields["observedAt"] = .double(now - 60_000)
          fields["state"] = "reached"
          return .object(fields)
        }
        return .object(fields.mapValues { usedUp($0, now: now) })
      default: return value
      }
    }

    /// The next 11:20, as the frame says.
    private static func resetAt(_ now: Double) -> Double {
      let date = Date(timeIntervalSince1970: now / 1000)
      let next =
        Calendar.current.nextDate(
          after: date, matching: DateComponents(hour: 11, minute: 20), matchingPolicy: .nextTime) ?? date
      return next.timeIntervalSince1970 * 1000
    }

    // MARK: Workflows

    private struct Step {
      var id: String
      var name: String
      var by = "agent"
      var review = false
      var reviews: [String] = []
      var outcomes: [JSONValue]
    }

    private static func to(_ name: String, _ step: String) -> JSONValue {
      ["name": .string(name), "to": [.string(step)], "end": nil, "limit": nil]
    }

    private static func end(_ name: String, _ end: String = "done") -> JSONValue {
      ["name": .string(name), "to": [], "end": .string(end), "limit": nil]
    }

    private static let feature: [Step] = [
      Step(id: "research", name: "Research", outcomes: [to("Worth doing", "design")]),
      Step(id: "design", name: "Design", review: true, outcomes: [to("Done", "plan")]),
      Step(id: "plan", name: "Plan", review: true, outcomes: [to("Done", "build")]),
      Step(id: "build", name: "Build", outcomes: [to("Done", "code-review")]),
      Step(
        id: "code-review", name: "Code review", reviews: ["build"],
        outcomes: [to("Done", "ship"), to("Changes needed", "build")]),
      Step(id: "ship", name: "Ship", outcomes: [end("Done")]),
    ]

    private static let parallel: [Step] = [
      Step(
        id: "research", name: "Research",
        outcomes: [["name": "Worth doing", "to": ["build", "guide"], "end": nil, "limit": nil]]),
      Step(id: "build", name: "Build", outcomes: [to("Done", "ship")]),
      Step(id: "guide", name: "Guide", outcomes: [to("Done", "ship")]),
      Step(id: "ship", name: "Ship", outcomes: [end("Done")]),
    ]

    private static let audit: [Step] = [
      Step(id: "scope", name: "Scope", outcomes: [to("Done", "hunt")]),
      Step(id: "hunt", name: "Hunt", outcomes: [to("Done", "verify")]),
      Step(id: "verify", name: "Verify", outcomes: [to("Done", "report")]),
      Step(id: "report", name: "Audit report", outcomes: [to("Done", "decide")]),
      Step(
        id: "decide", name: "Decide", by: "you", outcomes: [to("Fix them now", "fix"), end("Keep the report")]),
      Step(id: "fix", name: "Fix", outcomes: [to("Done", "review-fixes")]),
      Step(id: "review-fixes", name: "Review the fixes", reviews: ["fix"], outcomes: [end("Done")]),
    ]

    private static func workflow(_ name: String, _ steps: [Step]) -> JSONValue {
      [
        "format": 1, "name": .string(name), "description": "", "locales": [:], "sendBackLimit": 3,
        "steps": .array(
          steps.map { step in
            [
              "id": .string(step.id), "name": .string(step.name), "prompt": .string(step.name), "by": .string(step.by),
              "handIn": step.review ? "document" : "note", "outcomes": .array(step.outcomes),
              "youReview": .bool(step.review), "hint": nil, "reviewOf": .array(step.reviews.map(JSONValue.string)),
              "tools": ["mcp": [], "skills": []],
            ]
          }),
      ]
    }

    // MARK: Rounds

    private static func by(_ agent: String, _ model: String) -> JSONValue {
      ["agentId": .string(agent), "model": .string(model), "effort": nil]
    }

    private static func picked(_ step: String) -> JSONValue {
      ["kind": "agent", "stepId": .string(step), "roundId": .string("r-\(step)-1"), "agentId": "claude-code"]
    }

    private static func round(
      _ step: String, _ n: Int = 1, state: String = "done", by: JSONValue?, pickedBy: JSONValue, start: Double,
      minutes: Double?, outcome: String? = "Done", note: String? = nil, reason: String? = nil,
      document: (String, Int)? = nil, sentBack: JSONValue? = nil, stuck: JSONValue? = nil
    ) -> JSONValue {
      [
        "id": .string("r-\(step)-\(n)"), "stepId": .string(step), "n": .int(n), "state": .string(state),
        "by": by ?? nil, "pickedBy": pickedBy, "reason": reason.map(JSONValue.string) ?? nil,
        "sessionId": .string("g-step-\(step)-\(n)"), "branch": .string(branch), "queuedAt": .double(start),
        "startedAt": .double(start), "endedAt": minutes.map { .double(start + $0 * 60_000) } ?? nil,
        "outcome": outcome.map(JSONValue.string) ?? nil, "note": note.map(JSONValue.string) ?? nil,
        "document": document.map {
          [
            "artifactId": .string("art_\($0.0.lowercased().replacingOccurrences(of: " ", with: "_"))"),
            "version": .int($0.1), "title": .string($0.0),
          ]
        } ?? nil,
        "sentBack": sentBack ?? nil, "stuck": stuck ?? nil, "asking": false, "merge": nil,
      ]
    }

    private static func summarySteps(_ steps: [Step], states: [String: String], rounds: [JSONValue]) -> JSONValue {
      .array(
        steps.map { step in
          let mine = rounds.filter { $0["stepId"] == .string(step.id) }
          let last = mine.last
          return [
            "id": .string(step.id), "name": .string(step.name), "state": .string(states[step.id] ?? "not_reached"),
            "rounds": .int(mine.count), "agentId": last?["by"]?["agentId"] ?? nil,
            "sessionId": last?["sessionId"] ?? nil, "startedAt": last?["startedAt"] ?? nil,
            "endedAt": last?["endedAt"] ?? nil,
          ]
        })
    }

    // MARK: States

    // swift-format-ignore: FunctionBodyLength
    private static func view(_ state: String, now: Double) -> JSONValue {
      let start = now - 48 * 60_000
      var steps = feature
      var title = "Export shortcut"
      var workflowName = "Feature development"
      var rounds: [JSONValue] = []
      var states: [String: String] = [:]
      var needs: [JSONValue] = []
      var waiting: [JSONValue] = []
      var at = 2
      var status = "running"
      var deliverables: [JSONValue] = []
      let research = round(
        "research", by: by("claude-code", "opus"), pickedBy: ["kind": "first"], start: start, minutes: 6,
        outcome: "Worth doing", document: ("Research report", 1))
      let design1 = round(
        "design", by: by("claude-code", "fable"), pickedBy: picked("research"), start: start + 7 * 60_000,
        minutes: 11, reason: "It wrote the research, so it knows the code paths.", document: ("Design", 1))
      let backByYou: JSONValue = [
        "stepId": "design", "roundId": "r-design-1", "outcome": nil, "note": "Show a hint when the shortcut clashes.",
        "comments": [], "by": "person", "count": 1, "limit": 3,
      ]
      switch state {
      case "reviews":
        steps = parallel
        at = 3
        rounds = [
          research,
          round(
            "build", state: "reviewing", by: by("claude-code", "fable"), pickedBy: picked("research"),
            start: start + 7 * 60_000, minutes: 14, note: "Export now works from text fields."),
          round(
            "guide", state: "reviewing", by: by("codex", "gpt-5.5"), pickedBy: picked("research"),
            start: start + 7 * 60_000, minutes: 9, note: "The guide lists the new shortcut."),
        ]
        states = ["research": "done", "build": "needs_you", "guide": "needs_you"]
        needs = [
          ["kind": "review", "stepId": "build", "roundId": "r-build-1"],
          ["kind": "review", "stepId": "guide", "roundId": "r-guide-1"],
        ]
      case "yours":
        steps = audit
        title = "Audit the notes API"
        workflowName = "Security audit"
        at = 5
        let s = start
        rounds = [
          round("scope", by: by("claude-code", "opus"), pickedBy: ["kind": "first"], start: s, minutes: 3),
          round("hunt", by: by("claude-code", "opus"), pickedBy: picked("scope"), start: s + 4 * 60_000, minutes: 9),
          round("verify", by: by("codex", "gpt-5.5"), pickedBy: picked("hunt"), start: s + 14 * 60_000, minutes: 8),
          round(
            "report", by: by("claude-code", "opus"), pickedBy: picked("verify"), start: s + 23 * 60_000, minutes: 12,
            note: "Two findings: the notes API trusts the client's user id, and exports skip the rate limit."),
          round(
            "decide", state: "person", by: nil, pickedBy: ["kind": "person"], start: s + 36 * 60_000, minutes: nil,
            outcome: nil),
        ]
        for id in ["scope", "hunt", "verify", "report"] { states[id] = "done" }
        states["decide"] = "needs_you"
        needs = [["kind": "person", "stepId": "decide", "roundId": "r-decide-1"]]
      case "stuck":
        at = 4
        let design2 = round(
          "design", 2, by: by("claude-code", "fable"), pickedBy: ["kind": "previous", "roundId": "r-design-1"],
          start: start + 19 * 60_000, minutes: 9, document: ("Design", 2), sentBack: backByYou)
        rounds = [
          research, design1, design2,
          round(
            "plan", by: by("claude-code", "fable"), pickedBy: picked("design"), start: start + 29 * 60_000, minutes: 5),
        ]
        var t = start + 35 * 60_000
        for n in 1...4 {
          let back: JSONValue? =
            n == 1
            ? nil
            : [
              "stepId": "code-review", "roundId": .string("r-code-review-\(n - 1)"), "outcome": "Changes needed",
              "note": "The search box still swallows the shortcut.", "comments": [], "by": "agent",
              "count": .int(n - 1),
              "limit": 3,
            ]
          rounds.append(
            round(
              "build", n, state: n == 4 ? "stuck" : "done", by: by("claude-code", "fable"),
              pickedBy: n == 1 ? picked("plan") : ["kind": "previous", "roundId": .string("r-build-\(n - 1)")],
              start: t,
              minutes: n == 4 ? nil : 3, outcome: n == 4 ? nil : "Done", sentBack: back,
              stuck: n == 4 ? ["reason": "send_back_limit", "detail": nil] : nil))
          t += 4 * 60_000
          if n < 4 {
            rounds.append(
              round(
                "code-review", n, by: by("codex", "gpt-5.5"), pickedBy: picked("build"), start: t, minutes: 4,
                outcome: "Changes needed"))
            t += 5 * 60_000
          }
        }
        for id in ["research", "design", "plan", "code-review"] { states[id] = "done" }
        states["build"] = "error"
        needs = [
          [
            "kind": "stuck", "stepId": "build", "roundId": "r-build-4", "reason": "send_back_limit", "detail": nil,
          ]
        ]
      case "blocked":
        at = 3
        rounds = [
          research,
          round(
            "design", by: by("claude-code", "fable"), pickedBy: picked("research"), start: start + 7 * 60_000,
            minutes: 20, document: ("Design", 1)),
        ]
        states = ["research": "done", "design": "done", "plan": "needs_you"]
        waiting = [
          [
            "stepId": "plan", "since": .double(now - 4 * 60_000),
            "blocked": ["kind": "limit", "agentId": "claude-code", "resetsAt": .double(resetAt(now))],
            "pick": ["by": by("claude-code", "fable"), "pickedBy": picked("design"), "reason": nil],
          ]
        ]
        needs = [
          [
            "kind": "blocked", "stepId": "plan",
            "reason": ["kind": "limit", "agentId": "claude-code", "resetsAt": .double(resetAt(now))],
          ]
        ]
      case "done":
        status = "done"
        at = 6
        let design2 = round(
          "design", 2, by: by("claude-code", "fable"), pickedBy: ["kind": "previous", "roundId": "r-design-1"],
          start: start + 19 * 60_000, minutes: 9, document: ("Export shortcut design", 2), sentBack: backByYou)
        let backByReview: JSONValue = [
          "stepId": "code-review", "roundId": "r-code-review-1", "outcome": "Changes needed",
          "note": "The search box still swallows the shortcut.", "comments": [], "by": "agent", "count": 1, "limit": 3,
        ]
        rounds = [
          research, design1, design2,
          round(
            "plan", by: by("claude-code", "fable"), pickedBy: picked("design"), start: start + 29 * 60_000, minutes: 5),
          round(
            "build", by: by("claude-code", "fable"), pickedBy: picked("plan"), start: start + 34 * 60_000, minutes: 5),
          round(
            "code-review", by: by("codex", "gpt-5.5"), pickedBy: picked("build"), start: start + 39 * 60_000,
            minutes: 3, outcome: "Changes needed"),
          round(
            "build", 2, by: by("claude-code", "fable"), pickedBy: ["kind": "previous", "roundId": "r-build-1"],
            start: start + 39 * 60_000, minutes: 4, sentBack: backByReview),
          round(
            "code-review", 2, by: by("codex", "gpt-5.5"), pickedBy: ["kind": "previous", "roundId": "r-code-review-1"],
            start: start + 43 * 60_000, minutes: 3),
          round(
            "ship", by: by("claude-code", "fable"), pickedBy: picked("code-review"), start: start + 46 * 60_000,
            minutes: 2),
        ]
        for step in feature { states[step.id] = "done" }
        deliverables = [
          ["kind": "pull_request", "url": .string(prURL)],
          [
            "kind": "document", "artifactId": "art_export_shortcut_design", "version": 2,
            "title": "Export shortcut design",
          ],
        ]
      case "step", "refused":
        at = 4
        let review: JSONValue = [
          "stepId": "code-review", "roundId": "r-code-review-1", "outcome": "Changes needed", "note": nil,
          "comments": ["The shortcut fires twice in the search box.", "The clash hint has no test."], "by": "agent",
          "count": 1, "limit": 3,
        ]
        rounds = [
          research, design1,
          round(
            "design", 2, by: by("claude-code", "fable"), pickedBy: ["kind": "previous", "roundId": "r-design-1"],
            start: start + 19 * 60_000, minutes: 9, document: ("Design", 2), sentBack: backByYou),
          round(
            "plan", by: by("claude-code", "fable"), pickedBy: picked("design"), start: start + 29 * 60_000, minutes: 5),
          round(
            "build", by: by("claude-code", "fable"), pickedBy: picked("plan"), start: start + 34 * 60_000, minutes: 5),
          round(
            "code-review", by: by("codex", "gpt-5.5"), pickedBy: picked("build"), start: start + 39 * 60_000,
            minutes: 3, outcome: "Changes needed"),
          round(
            "build", 2, state: "working", by: by("claude-code", "fable"),
            pickedBy: ["kind": "previous", "roundId": "r-build-1"], start: start + 42 * 60_000, minutes: nil,
            outcome: nil, sentBack: review),
        ]
        states = ["research": "done", "design": "done", "plan": "done", "build": "running"]
      case "pin":
        at = 4
        rounds = [
          research, design1,
          round(
            "design", 2, by: by("claude-code", "fable"), pickedBy: ["kind": "previous", "roundId": "r-design-1"],
            start: start + 19 * 60_000, minutes: 9, document: ("Design", 2), sentBack: backByYou),
          round(
            "plan", by: by("claude-code", "fable"), pickedBy: picked("design"), start: start + 29 * 60_000, minutes: 5),
          round(
            "build", state: "working", by: by("claude-code", "fable"), pickedBy: picked("plan"),
            start: start + 34 * 60_000, minutes: nil, outcome: nil),
        ]
        states = ["research": "done", "design": "done", "plan": "done", "build": "running"]
      default:
        // Design's second round waits for its review, or once approved, picks who does Plan.
        let picking = state == "timeline"
        rounds = [
          research, design1,
          round(
            "design", 2, state: picking ? "picking" : "reviewing", by: by("claude-code", "fable"),
            pickedBy: ["kind": "previous", "roundId": "r-design-1"], start: start + 19 * 60_000, minutes: 9,
            note: "A hint shows when the shortcut clashes.", document: ("Design", 2), sentBack: backByYou),
        ]
        states = ["research": "done", "design": picking ? "running" : "needs_you"]
        if !picking { needs = [["kind": "review", "stepId": "design", "roundId": "r-design-2"]] }
      }
      let ended = status != "running"
      // Every arrow with how often the rounds so far took it.
      let arrows: [JSONValue] = steps.enumerated().flatMap { index, step in
        step.outcomes.map { outcome -> JSONValue in
          let name = outcome["name"] ?? ""
          let target = outcome["to"].flatMap { if case .array(let to) = $0 { to.first } else { nil } }
          let back = steps.firstIndex { JSONValue.string($0.id) == target }.map { $0 <= index } ?? false
          let taken = rounds.filter { round in
            // A round the person sent back did not go on.
            let sentBack = rounds.contains {
              $0["sentBack"]?["roundId"] == round["id"] && $0["sentBack"]?["by"] == "person"
            }
            return round["stepId"] == .string(step.id) && round["outcome"] == name && !sentBack
              && (round["state"] == "done" || round["state"] == "picking")
          }.count
          return [
            "from": .string(step.id), "outcome": name, "to": outcome["to"] ?? [], "back": .bool(back),
            "taken": .int(taken), "limit": back ? 3 : nil,
          ]
        }
      }
      return [
        "id": .string(taskId), "projectPath": .string(tracker), "title": .string(title),
        "workflowId": "feature-development", "workflowName": .string(workflowName), "status": .string(status),
        "end": ended ? "done" : nil, "steps": summarySteps(steps, states: states, rounds: rounds), "at": .int(at),
        "needsYou": .bool(!needs.isEmpty), "error": .bool(state == "stuck"), "running": .bool(!ended && needs.isEmpty),
        "branch": .string(branch), "worktreePath": nil, "agents": ["claude-code", "codex"], "pinnedAt": nil,
        "archivedAt": nil, "unread": false, "createdAt": .double(start), "updatedAt": .double(now - 60_000),
        "endedAt": ended ? .double(now - 60_000) : nil, "from": ["sessionId": "g-origin"],
        "text": "Add a keyboard shortcut for Export that also works from text fields.", "pace": "balanced",
        "paceReason": nil, "workflow": workflow(workflowName, steps), "workflowHash": "gallery", "pins": [:],
        "notes": [], "rounds": .array(rounds), "waiting": .array(waiting), "arrows": .array(arrows),
        "needs": .array(needs), "deliverables": .array(deliverables),
      ]
    }
  }
#endif
