#if DEBUG
  import Foundation
  import KettuKit

  /// One computer whose sessions have sub-agents in every state: running, just started, waiting,
  /// finished, failed and stopped; on two accounts of one agent, on others, with and without an
  /// effort or a model, one started by a sub-agent, and one near the end of its context. A Debug
  /// build launched with `-KettuGallery subagents` opens Home on it; `-KettuSubagents` opens `thread`,
  /// `states`, `board`, `subs`, `list` (the computer's sessions), a sub-agent's page by its id, such as
  /// `plan`, or its Session info, `plan-info`. None of it is in a Release build.
  enum SubagentGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "subagents" }
    private static var page: String { UserDefaults.standard.string(forKey: "KettuSubagents") ?? "home" }

    private static let mac = "gallery-macbook"
    private static let project = "/Users/me/Dev/habit-tracker"

    /// A sub-agent of the gallery, or a sub-session with `origin` "user".
    private struct Agent {
      var id: String
      var title: String
      var agent = "claude-code"
      var parent = "search"
      var origin = "subagent"
      var kind: String?
      var status = "running"
      var model: String?
      var effort: String?
      var tools = 0
      /// Seconds its turn has run, or took.
      var time: Double
      var stopped = false
      var used: Int?
      var size = 1_000_000
      var result: String?
      var config: JSONValue = []
    }

    private static let agents: [Agent] = [
      Agent(
        id: "readme", title: "Check the README examples", kind: "doc-writer", status: "awaiting_permission",
        model: "claude-haiku-5-5", effort: "medium", tools: 6, time: 81, used: 18_200, size: 200_000),
      Agent(
        id: "plan", title: "Plan the search page", kind: "general-purpose", model: "claude-opus-5-6[1m]",
        effort: "xhigh", tools: 14, time: 130, used: 29_500),
      Agent(
        id: "tools", title: "Review the helper functions", agent: "claude-code~work", kind: "code-reviewer",
        model: "claude-sonnet-5-6", effort: "low", tools: 9, time: 108, used: 61_000),
      // Started by a sub-agent, so only the counts have it.
      Agent(
        id: "routes", title: "List the routes", parent: "tools", kind: "Explore", model: "claude-haiku-5-5-20261001",
        tools: 3, time: 20, used: 9_000, size: 200_000),
      Agent(
        id: "csv", title: "Add CSV to the export", agent: "codex", origin: "user", tools: 4, time: 185,
        config: codexConfig),
      Agent(
        id: "compare", title: "Compare with the old API", kind: "Explore", status: "closed",
        model: "claude-haiku-5-5", effort: "medium", tools: 11, time: 48, used: 24_600, size: 200_000,
        result:
          "The old API already returns the tag fields, so the search page needs no new one. Dates are local, without a time zone."
      ),
      Agent(
        id: "dates", title: "List what uses dates", kind: "Explore", status: "closed", model: "claude-haiku-5-5",
        tools: 7, time: 39, used: 12_000, size: 200_000, result: "Seven files read dates; two of them parse them."),
      // The states of the second session, one of each.
      Agent(
        id: "started", title: "Plan the search page", parent: "states", model: "claude-opus-5-6", effort: "xhigh",
        time: 3),
      Agent(
        id: "failed", title: "Review the helper functions", parent: "states", status: "failed",
        model: "claude-sonnet-5-6", effort: "low", tools: 5, time: 64, used: 30_000),
      Agent(
        id: "stopped", title: "Plan the search page", parent: "states", status: "closed", model: "claude-opus-5-6",
        effort: "xhigh", tools: 8, time: 130, stopped: true, used: 30_000),
      Agent(
        id: "no-effort", title: "Compare with the old API", parent: "states", model: "claude-haiku-5-5", tools: 11,
        time: 48, used: 20_000, size: 200_000),
      Agent(
        id: "no-model", title: "Compare with the old API", agent: "opencode", parent: "states", tools: 4, time: 40,
        used: 12_100, size: 200_000),
      Agent(
        id: "full", title: "Check the export format", agent: "codex", parent: "states", model: "gpt-5.5",
        effort: "high",
        tools: 143, time: 1568, used: 247_000, size: 272_000),
      Agent(
        id: "long", title: "Rewrite every example of the documentation against the new search API", parent: "states",
        model: "openrouter/some-provider/a-model-with-a-long-name-2026", effort: "high", tools: 128, time: 6130,
        used: 90_000),
    ]

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      var answers = ComputersGallery.answers()
      for method in ["sessions.watch", "sessions.unwatch", "sessions.show", "sessions.markRead"] {
        answers[method] = .null
      }
      if case .array(let all)? = answers["agents.list"] {
        var list: [JSONValue] = []
        for case .object(var agent) in all {
          if agent["id"] == "claude-code" { agent["color"] = "green" }
          if agent["id"] == "claude-code~work" { agent["color"] = "violet" }
          list.append(.object(agent))
        }
        answers["agents.list"] = .array(list)
      }
      answers["projects.list"] = [
        [
          "path": .string(project), "name": "habit-tracker", "missing": false, "lastOpenedAt": .double(now),
          "pinnedAt": nil, "archivedAt": nil, "order": 0,
        ]
      ]
      answers["sessions.requests"] = ["entries": [], "askedAt": [:], "suggestions": []]
      answers["sessions.requests#readme"] = [
        "entries": [asked], "askedAt": ["ask": .double(now - 21_000)], "suggestions": [],
      ]
      answers["sessions.modelRequestsOverview"] = ["source": "log", "requests": 14]
      answers["sessions.list"] = .array(
        [
          main("search", "Build the search page", pinned: true, now), main("states", "Check every state", now),
          main("done", "Fix the midnight streak", now),
          summary(Agent(id: "old", title: "Find the bug", parent: "done", status: "closed", time: 30), now),
        ] + agents.map { summary($0, now) })
      let channel = PanelChannel(
        answers: answers, seed: nil,
        made: { method, id in
          guard ["sessions.open", "sessions.snapshot"].contains(method) else { return nil }
          if let agent = agents.first(where: { $0.id == id }) { return snapshot(agent, now) }
          return thread(id, now)
        })
      return [
        HostModel(
          info: HostInfo(id: mac, name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
          channel: channel)
      ]
    }

    static func stage(_ app: AppModel) {
      Task {
        for _ in 0..<100 where !app.hosts.allSatisfy(\.loaded) { try? await Task.sleep(for: .milliseconds(50)) }
        let mac = mac
        func ref(_ id: String) -> SessionRef { SessionRef(hostId: mac, sessionId: id) }
        switch page {
        case "home": break
        case "thread": app.open(.session(ref("search")))
        case "states": app.open(.session(ref("states")))
        case "board", "subs":
          app.open(.session(ref("search")))
          try? await Task.sleep(for: .seconds(1))
          app.open(.sessionPanel(ref("search"), page == "board" ? .board : .subSessions))
        case "list": app.open(.hostSessions(mac, filter: .all))
        default:
          let id = page.replacing("-info", with: "")
          app.open(.session(ref(id)))
          guard page.hasSuffix("-info") else { return }
          try? await Task.sleep(for: .seconds(1.5))
          app.host(mac)?.session(id).infoOpen = true
        }
      }
    }

    // MARK: Records

    private static let asked: JSONValue = [
      "kind": "tool", "id": "ask", "title": "Run pnpm build", "toolKind": "execute", "status": "pending",
      "content": [], "locations": [], "permissionResult": nil, "rawInput": "pnpm build",
      "permission": [
        "requestId": "p-1",
        "options": [
          ["id": "allow", "name": "Allow once", "kind": "allow_once"],
          ["id": "deny", "name": "Deny", "kind": "reject_once"],
        ],
      ],
    ]

    private static let claudeConfig: JSONValue = [
      [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "claude-opus-5-6",
        "choices": [
          ["value": "claude-opus-5-6", "name": "Opus 5.6"], ["value": "claude-sonnet-5-6", "name": "Sonnet 5.6"],
          ["value": "claude-haiku-5-5", "name": "Haiku 5.5"], ["value": "gpt-5.5", "name": "GPT-5.5"],
        ],
      ],
      [
        "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
        "choices": [
          ["value": "low", "name": "Low"], ["value": "medium", "name": "Medium"], ["value": "high", "name": "High"],
          ["value": "xhigh", "name": "Xhigh"],
        ],
      ],
    ]

    private static let codexConfig: JSONValue = [
      [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "gpt-5.5",
        "choices": [["value": "gpt-5.5", "name": "GPT-5.5"]],
      ],
      [
        "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
        "choices": [["value": "medium", "name": "Medium"], ["value": "high", "name": "High"]],
      ],
    ]

    private static func main(_ id: String, _ title: String, pinned: Bool = false, _ now: Double) -> JSONValue {
      let done = id == "done"
      return [
        "id": .string(id), "agentId": "claude-code", "projectPath": .string(project), "scratch": false,
        "title": .string(title), "status": done ? "closed" : "running", "attention": "none", "permissionCount": 0,
        "createdAt": .double(now - 3_000_000), "updatedAt": .double(now - (done ? 900_000 : 5_000)), "parentId": nil,
        "origin": "user", "description": nil, "missing": false, "branch": "feat/search",
        "pinnedAt": pinned ? .double(now) : nil, "archivedAt": nil,
        "turnStartedAt": done ? nil : .double(now - 200_000),
      ]
    }

    private static func summary(_ agent: Agent, _ now: Double) -> JSONValue {
      let live = agent.status == "running" || agent.status == "awaiting_permission"
      let waits = agent.status == "awaiting_permission"
      let ended = live ? now : now - 60_000
      return [
        "id": .string(agent.id), "agentId": .string(agent.agent), "projectPath": .string(project), "scratch": false,
        "title": .string(agent.title), "status": .string(agent.status), "attention": waits ? "permission" : "none",
        "permissionCount": waits ? 1 : 0, "createdAt": .double(ended - agent.time * 1000),
        "updatedAt": .double(ended), "parentId": .string(agent.parent), "origin": .string(agent.origin),
        "description": agent.kind.map(JSONValue.string) ?? .null, "missing": false, "archivedAt": nil,
        "turnStartedAt": live ? .double(now - agent.time * 1000) : nil,
      ]
    }

    private static func view(_ id: String, _ agentId: String, _ status: String, _ now: Double) -> JSONObject {
      [
        "id": .string(id), "agentId": .string(agentId), "projectPath": .string(project), "acpSessionId": nil,
        "status": .string(status), "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil,
        "turnStartUsed": nil, "createdAt": .double(now - 3_000_000), "updatedAt": .double(now), "parentId": nil,
        "origin": "user", "subagent": nil, "routine": nil, "queue": [], "queuePaused": false,
      ]
    }

    private static func snapshot(_ agent: Agent, _ now: Double) -> JSONValue {
      let live = agent.status == "running" || agent.status == "awaiting_permission"
      var session = view(agent.id, agent.agent, agent.status, now)
      session["title"] = .string(agent.title)
      session["parentId"] = .string(agent.parent)
      session["origin"] = .string(agent.origin)
      session["config"] = agent.config
      if agent.origin == "subagent" {
        var info: JSONObject = [
          "description": agent.kind.map(JSONValue.string) ?? .null, "canCancel": true, "stateKnown": true,
        ]
        if let model = agent.model { info["model"] = .string(model) }
        if let effort = agent.effort { info["effort"] = .string(effort) }
        session["subagent"] = .object(info)
      }
      if live { session["turnStartedAt"] = .double(now - agent.time * 1000) }
      if let used = agent.used {
        session["usage"] = [
          "used": .int(used), "size": .int(agent.size), "cost": nil, "tokens": nil,
          "cache": ["lastRequestAt": .double(now - 48_000), "ttl": 300_000],
        ]
        let totals: JSONValue = ["tokens": 14_000, "ms": 180_000, "requests": 12, "approx": 0]
        session["speed"] = [
          "last": ["tokens": 1204, "ms": 15_400, "approx": false], "turn": totals, "session": totals,
          "recent": .array([48, 60, 44, 66, 54, 76, 40, 70, 60, 84, 66, 78].map { ["rate": $0, "approx": false] }),
        ]
      }
      var entries: [JSONValue] = [
        [
          "kind": "session_message", "id": "sm", "senderId": .string(agent.parent),
          "content": [["type": "text", "text": "Read `src/pages` and `src/api`, and report in a few lines."]],
        ]
      ]
      if agent.origin == "user" {
        entries = [["kind": "user", "id": "u", "content": [["type": "text", "text": "Add CSV to the export."]]]]
      }
      let waits = agent.status == "awaiting_permission"
      for index in 0..<(agent.tools - (waits ? 1 : 0)) where agent.tools > 0 {
        entries.append([
          "kind": "tool", "id": .string("t-\(index)"), "title": .string("Read src/pages/page-\(index).tsx"),
          "toolKind": "read", "status": "completed", "content": [], "locations": [], "permission": nil,
          "permissionResult": nil, "rawInput": nil,
        ])
      }
      if waits { entries.append(asked) }
      if let result = agent.result { entries.append(reply("r", result, now)) }
      if !live {
        entries.append([
          "kind": "turn_end", "id": "end", "stopReason": agent.stopped ? "cancelled" : "end_turn",
          "durationMs": .double(agent.time * 1000),
        ])
      }
      return ["session": .object(session), "entries": .array(entries), "seq": 0, "older": nil, "plan": nil]
    }

    private static func reply(_ id: String, _ text: String, _ now: Double) -> JSONValue {
      [
        "kind": "agent", "id": .string(id), "markdown": .string(text), "attachments": [], "streaming": false,
        "at": .double(now),
      ]
    }

    private static func thread(_ id: String, _ now: Double) -> JSONValue {
      var session = view(id, "claude-code", id == "done" ? "closed" : "running", now)
      session["config"] = claudeConfig
      if id == "search" {
        func task(_ id: String, _ command: String, _ status: String, _ seconds: Double) -> JSONValue {
          let live = status == "running"
          return [
            "id": .string(id), "kind": "command", "title": .string(command), "command": .string(command),
            "status": .string(status), "startedAt": .double(now - seconds * 1000 - (live ? 0 : 60_000)),
            "endedAt": live ? nil : .double(now - 60_000),
            "summary": live ? nil : "Completed (exit code 0)",
          ]
        }
        session["background"] = [
          task("dev", "pnpm dev", "running", 720), task("lint", "pnpm lint --fix src", "completed", 3),
        ]
      }
      var entries: [JSONValue] = [
        ["kind": "user", "id": "u", "content": [["type": "text", "text": "Build the search page."]]],
        reply("a", "I split the work between a few sub-agents.", now),
      ]
      entries += agents.filter { $0.parent == id && $0.origin == "subagent" }.map {
        ["kind": "subagent", "id": .string("s-\($0.id)"), "sessionId": .string($0.id)]
      }
      return ["session": .object(session), "entries": .array(entries), "seq": 0, "older": nil, "plan": nil]
    }
  }
#endif
