#if DEBUG
  import Foundation
  import KettuKit

  /// One computer on fixtures, for the New session and Workflow states a test host cannot make: a
  /// workflow card from the Marketplace with a tool that signs in, while it waits, starts or once
  /// its task started. A Debug build launched with `-KettuGallery flow` opens the app on it, and
  /// `-KettuFlowCard starting` or `started` picks the card's state; `-KettuFlowTask` lists a task in
  /// one of the states `FlowTaskGallery` names. None of it is in a Release build.
  enum FlowGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "flow" }
    private static var cardState: String { UserDefaults.standard.string(forKey: "KettuFlowCard") ?? "waiting" }

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      var answers = ComputersGallery.answers()
      let started = cardState == "started" || delivered
      answers["sessions.list"] = [origin(now)]
      answers["sessions.watch"] = .null
      answers["sessions.unwatch"] = .null
      answers["sessions.open#\(originId)"] = snapshot(now, started: started)
      answers["workflows.suggestions#\(originId)"] = [card(now)]
      answers["tasks.list"] = started ? [task(now)] : []
      if case .object(var settings) = answers["settings.get"] ?? [:] {
        settings["marketplace"] = ["mcp": [github], "skills": []]
        answers["settings.get"] = .object(settings)
      }
      answers["market.connections"] = [githubId: ["state": "connected", "account": "sam"]]
      FlowTaskGallery.answers(&answers, now: now)
      return [
        HostModel(
          info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: FixtureChannel(answers: answers, offline: false))
      ]
    }

    /// The task the card started has ended and come back into the conversation.
    private static var delivered: Bool { FlowTaskGallery.state == "done" }

    private static let originId = "g-origin"
    private static let cardId = "wfs-gallerycard2"
    private static let taskId = "t-gallery-export"
    private static let tracker = "/Users/me/Dev/habit-tracker"
    private static let githubId = "io.github.github/github-mcp-server"
    private static let githubSpec: JSONValue = ["type": "http", "url": "https://api.githubcopilot.com/mcp/"]

    private static let github: JSONValue = [
      "id": .string(githubId), "name": "github", "title": "GitHub", "source": "registry", "version": "1.0.0",
      "spec": githubSpec, "agents": "all", "on": true,
    ]

    private static func origin(_ now: Double) -> JSONValue {
      [
        "id": .string(originId), "agentId": "claude-code", "projectPath": .string(tracker), "scratch": false,
        "title": "Export shortcut", "status": "closed", "attention": "none", "permissionCount": 0,
        "createdAt": .double(now - 120_000), "updatedAt": .double(now - 60_000), "parentId": nil, "origin": "user",
        "routine": nil, "task": nil, "description": nil, "missing": false, "branch": "main", "pr": nil, "prs": [],
        "cache": nil, "model": "fable", "pinnedAt": nil, "archivedAt": nil, "acpSessionId": nil, "plan": nil,
        "turnStartedAt": nil, "activity": nil, "phase": nil,
        "lastTurn": ["reason": "end_turn", "endedAt": .double(now - 60_000)],
      ]
    }

    private static func snapshot(_ now: Double, started: Bool) -> JSONValue {
      let config: JSONValue = [
        [
          "id": "mode", "name": "Mode", "category": "mode", "type": "select", "value": "default",
          "choices": [
            ["value": "default", "name": "Ask", "description": "Asks before edits"],
            ["value": "acceptEdits", "name": "Accept edits", "description": "Edits files freely"],
          ],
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
      let read = { (n: Int, file: String) -> JSONValue in
        [
          "kind": "tool", "id": .string("t-read-\(n)"), "title": .string("Read \(file)"), "toolKind": "read",
          "status": "completed", "content": [], "locations": [["path": .string("\(tracker)/Sources/\(file)")]],
          "permission": nil, "permissionResult": nil, "rawInput": nil,
        ]
      }
      var entries: [JSONValue] = [
        [
          "kind": "user", "id": "u-1",
          "content": [
            ["type": "text", "text": "Add a keyboard shortcut for Export. It should work from text fields too."]
          ],
          "at": .double(now - 120_000),
        ],
        [
          "kind": "tool", "id": "t-search", "title": "Search registerShortcut", "toolKind": "search",
          "status": "completed", "content": [], "locations": [], "permission": nil, "permissionResult": nil,
          "rawInput": "{\"pattern\":\"registerShortcut\"}",
        ],
        read(1, "ShortcutRegistry.swift"), read(2, "ExportCommand.swift"), read(3, "TextFieldBridge.swift"),
        read(4, "KeyCommands.swift"),
        [
          "kind": "agent", "id": "m-1",
          "markdown":
            "This touches the shortcut registry and every text field, so I’d do it in steps and show you the design first.",
          "attachments": [], "streaming": false, "at": .double(now - 100_000),
        ],
        [
          "kind": "tool", "id": "t-suggest", "title": "mcp__kettu__suggest_workflow", "toolKind": "other",
          "status": "completed",
          "content": [
            [
              "type": "markdown",
              "markdown": .string("The user sees your suggestion in card \(cardId) and decides. Wait for them."),
            ]
          ],
          "locations": [], "permission": nil, "permissionResult": nil, "rawInput": "{}",
          "structured": ["suggestion": ["id": .string(cardId)]],
        ],
      ]
      if started {
        entries.append([
          "kind": "agent", "id": "m-2",
          "markdown":
            "The task is running. Research goes first, in a session of its own, and the result comes back here when the task ends.",
          "attachments": [], "streaming": false, "at": .double(now - 60_000),
        ])
      }
      entries.append(["kind": "turn_end", "id": "e-end", "stopReason": "end_turn", "durationMs": 41_000, "after": nil])
      if delivered { entries += delivery(now) }
      return [
        "session": [
          "id": .string(originId), "agentId": "claude-code", "projectPath": .string(tracker), "acpSessionId": nil,
          "status": "closed", "title": "Export shortcut", "config": config,
          "usage": [
            "used": 58_000, "size": 200_000, "cost": nil, "tokens": nil,
            "cache": ["lastRequestAt": .double(now - 60_000), "ttl": 300_000],
          ],
          "error": nil, "turnStartedAt": nil, "turnStartUsed": nil, "createdAt": .double(now - 120_000),
          "updatedAt": .double(now - 60_000), "parentId": nil, "origin": "user", "routine": nil, "subagent": nil,
          "queue": [], "queuePaused": false, "commands": [],
        ],
        "entries": .array(entries), "seq": 1, "older": nil, "plan": nil,
      ]
    }

    private static let steps: [(id: String, name: String, review: Bool, reviews: [String], mcp: [String])] = [
      ("research", "Research", false, [], []), ("design", "Design", true, [], []), ("plan", "Plan", true, [], []),
      ("build", "Build", false, [], []), ("code-review", "Code review", false, ["build"], []),
      ("ship", "Ship", false, [], ["github"]),
    ]

    private static var workflow: JSONValue {
      [
        "format": 1, "name": "Feature development",
        "description": "Research it, design and plan it with your review, build it, review the code, then ship it.",
        "locales": [:], "sendBackLimit": 3,
        "steps": .array(
          steps.enumerated().map { index, step in
            let next = index + 1 < steps.count ? [JSONValue.string(steps[index + 1].id)] : []
            return [
              "id": .string(step.id), "name": .string(step.name), "prompt": "Do the step.", "by": "agent",
              "handIn": step.review ? "document" : "note",
              "outcomes": [["name": "Done", "to": .array(next), "end": next.isEmpty ? "done" : nil, "limit": nil]],
              "youReview": .bool(step.review), "hint": nil, "reviewOf": .array(step.reviews.map(JSONValue.string)),
              "tools": ["mcp": .array(step.mcp.map(JSONValue.string)), "skills": []],
            ]
          }),
      ]
    }

    /// A question while the task ran, then the task back once done, with a workflow the agent wrote.
    private static func delivery(_ now: Double) -> [JSONValue] {
      [
        [
          "kind": "user", "id": "u-2",
          "content": [["type": "text", "text": "While it runs: what does Export write today?"]],
          "at": .double(now - 30 * 60_000),
        ],
        [
          "kind": "agent", "id": "m-3",
          "markdown": "A CSV of the current view, one row per habit, into the Downloads folder.",
          "attachments": [], "streaming": false, "at": .double(now - 30 * 60_000 + 9_000),
        ],
        ["kind": "turn_end", "id": "e-end-2", "stopReason": "end_turn", "durationMs": 9_000, "after": nil],
        [
          "kind": "task_delivery", "id": "d-1", "taskId": .string(FlowTaskGallery.taskId), "title": "Export shortcut",
          "status": "done", "steps": 6, "durationMs": 2_880_000,
          "deliverables": [
            ["kind": "pull_request", "url": "https://github.com/kettu/habit-tracker/pull/214"],
            [
              "kind": "document", "artifactId": "art_export_shortcut_design", "version": 2,
              "title": "Export shortcut design",
            ],
          ],
          "written": ["agentId": "claude-code"], "publishAsked": nil,
        ],
      ]
    }

    private static func card(_ now: Double) -> JSONValue {
      let done = { (item: JSONValue) -> JSONValue in ["item": item, "state": "done", "error": nil] }
      let connected: JSONValue = ["kind": "connected", "ref": "github", "title": "GitHub"]
      let add: JSONValue = ["kind": "add", "name": "Feature development", "version": "1.3.0"]
      let first: JSONValue = ["kind": "start", "step": "Research"]
      let answer: JSONValue =
        switch cardState {
        case "starting":
          [
            "kind": "starting",
            "items": [done(connected), done(add), ["item": first, "state": "running", "error": nil]],
          ]
        case _ where delivered:
          [
            "kind": "started", "taskId": .string(FlowTaskGallery.taskId),
            "items": [done(connected), done(add), done(first)],
          ]
        case "started":
          ["kind": "started", "taskId": .string(taskId), "items": [done(connected), done(add), done(first)]]
        default:
          ["kind": "waiting"]
        }
      return [
        "id": .string(cardId), "sessionId": .string(originId), "purpose": "start",
        "source": [
          "kind": "marketplace", "listingId": "lst-feature-development", "version": "1.3.0", "handle": "kettu-labs",
          "slug": "feature-development", "official": true, "installs": 1200,
        ],
        "workflow": workflow, "hash": "gallery", "approves": true,
        "task": "Add a keyboard shortcut for Export that also works from text fields.", "title": "Export shortcut",
        "pace": "balanced",
        "paceReason": "It changes how every shortcut is registered, but nothing you’ve saved, so no need to go slow.",
        "agentId": "claude-code",
        "tools": [
          [
            "kind": "mcp", "ref": "github", "title": "GitHub", "description": "Issues and pull requests",
            "setup": "sign-in",
            "server": [
              "id": .string(githubId), "title": "GitHub", "publisher": "GitHub", "official": true,
              "description": "Issues and pull requests", "version": "1.0.0", "updated": nil, "repository": nil,
              "website": nil, "brand": "github", "spec": githubSpec,
            ],
          ]
        ],
        "facts": ["pastMs": 2_400_000, "runs": 3, "worktree": true], "answer": answer, "device": nil,
        "createdAt": .double(now - 90_000),
      ]
    }

    /// The task the card started, at its first step.
    private static func task(_ now: Double) -> JSONValue {
      let start = now - 50_000
      return [
        "id": .string(taskId), "projectPath": .string(tracker), "title": "Export shortcut",
        "workflowId": "feature-development", "workflowName": "Feature development", "status": "running", "end": nil,
        "steps": .array(
          steps.enumerated().map { index, step in
            [
              "id": .string(step.id), "name": .string(step.name), "state": index == 0 ? "running" : "not_reached",
              "rounds": .int(index == 0 ? 1 : 0), "agentId": index == 0 ? "claude-code" : nil,
              "sessionId": index == 0 ? "g-step-research" : nil, "startedAt": index == 0 ? .double(start) : nil,
              "endedAt": nil,
            ]
          }),
        "at": 1, "needsYou": false, "error": false, "running": true, "branch": "kettu/export-shortcut",
        "worktreePath": nil, "agents": ["claude-code"], "pinnedAt": nil, "archivedAt": nil, "unread": false,
        "createdAt": .double(start), "updatedAt": .double(start),
      ]
    }
  }
#endif
