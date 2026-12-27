#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// Debug-only fixture host for visually inspecting every Swarm UI state on simulator:
  /// - `-KettuGallery swarm`: active Swarm (`1 working · 1 needs you`)
  /// - `-KettuGallery swarm-done`: completed Swarm (`Done`)
  /// Optional `-KettuSwarmStage`: `list` | `closed` | `panel` | `ask` | `focus`
  enum SwarmGallery {
    private static let modes: Set<String> = ["swarm", "swarm-done"]

    static var mode: String? {
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return name.flatMap { modes.contains($0) ? $0 : nil }
    }

    static var isOn: Bool { mode != nil }
    private static var isDone: Bool { mode == "swarm-done" }
    private static var stageName: String { UserDefaults.standard.string(forKey: "KettuSwarmStage") ?? "closed" }

    nonisolated static let hostId = "gallery-macbook"
    nonisolated static let projectPath = "/Users/me/Dev/kettu"
    nonisolated static let coordId = "g-swarm-coord"
    nonisolated static let verifierId = "g-swarm-verifier"
    nonisolated static let swarmId = "sw-acp-parser"

    /// The Coordinator runs on a provider of several upstreams, two of which have a model of one name.
    nonisolated static let servedModels = [
      ("opencode/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"), ("workbuddy/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
      ("opencode/glm-5.4", "GLM-5.4"),
    ]

    /// Each member's model as its Swarm says it: with the effort at the end, and one nothing is known about.
    nonisolated static let memberModels = [
      "coordinator": "opencode/deepseek-v4.1-flash", "parser": "opencode/deepseek-v4.1-flash-high",
      "api": "workbuddy/deepseek-v4.1-flash-high", "verifier": "claude-haiku-5-5-low", "monitor": "qwen/qwen-4-coder",
    ]

    nonisolated static let coordinatorConfig: JSONValue = [
      [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "claude-opus-5-6",
        "choices": [
          ["value": "claude-opus-5-6", "name": "Opus 5.6"], ["value": "claude-haiku-5-5", "name": "Haiku 5.5"],
        ],
      ],
      [
        "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
        "choices": [["value": "low", "name": "Low"], ["value": "high", "name": "High"]],
      ],
    ]

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      var base = ComputersGallery.answers()
      base["providers.list"] = [
        [
          "id": "magpie", "name": "Magpie", "kind": "custom", "authKind": "bearer",
          "endpoints": ["anthropic": "http://127.0.0.1:8317"], "key": ["set": true, "last4": "8f2a"],
          "status": ["state": "connected", "checkedAt": .double(now)],
          "models": .array(
            servedModels.map {
              [
                "id": .string($0.0), "name": .string($0.1), "contextWindow": 1_000_000, "enabled": true,
                "source": "synced", "reasoning": true, "reasoningLevels": ["low", "high"],
              ]
            }),
        ]
      ]
      base["agentProviders.listAll"] = [
        "claude-code": [
          "bindings": [["providerId": "magpie"]],
          "defaultSelection": ["kind": "provider", "providerId": "magpie", "model": "opencode/deepseek-v4.1-flash"],
        ]
      ]
      let mac = HostModel(
        info: HostInfo(id: hostId, name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.8"),
        channel: SwarmGalleryChannel(base: base, now: now, done: isDone)
      )
      return [mac]
    }

    @MainActor
    static func stage(_ app: AppModel) {
      let ref = SessionRef(hostId: hostId, sessionId: coordId)
      let swarmKey = "\(hostId)\n\(swarmId)"
      app.folds.set(key: homeProjectFoldKey(hostId: hostId, projectPath: projectPath), open: true)

      switch stageName {
      case "list":
        return
      case "closed":
        SwarmUiState.shared.setFocus(nil, for: swarmKey)
        app.open(.session(ref))
      case "panel":
        SwarmUiState.shared.setFocus(nil, for: swarmKey)
        openPanel(app: app, ref: ref)
      case "ask":
        SwarmUiState.shared.setFocus(nil, for: swarmKey)
        if !isDone {
          SwarmUiState.shared.requestApprovalOpen(
            swarmKey: swarmKey,
            sessionId: verifierId,
            entryId: "perm-verifier-1"
          )
        }
        openPanel(app: app, ref: ref)
      case "focus":
        SwarmUiState.shared.setFocus("verifier", for: swarmKey)
        openPanel(app: app, ref: ref)
      default:
        app.open(.session(ref))
      }
    }

    @MainActor
    private static func openPanel(app: AppModel, ref: SessionRef) {
      Task { @MainActor in
        // Allow initial host connect + session list sync before pushing the Swarm panel route.
        try? await Task.sleep(for: .milliseconds(250))
        app.open(.session(ref))
        try? await Task.sleep(for: .milliseconds(120))
        app.open(.workbenchPanel(ref, .swarm))
      }
    }
  }

  private final class SwarmGalleryChannel: HostChannel {
    private struct State: Sendable {
      var sessions: [JSONValue]
      var snapshot: JSONValue
      var permissionRequests: [String: JSONValue]
      var coordEntries: [JSONValue]
    }

    private let base: [String: JSONValue]
    private let now: Double
    private let state: Mutex<State>
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation

    init(base: [String: JSONValue], now: Double, done: Bool) {
      self.base = base
      self.now = now
      self.state = Mutex(Self.makeState(now: now, done: done))
      let (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      self.stream = stream
      self.events = events
      events.yield(.state(.connected))
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      let sessionId = params["sessionId"]?.stringValue ?? ""
      switch method {
      case "sessions.list":
        return .array(state.withLock { $0.sessions })

      case "projects.list":
        return [
          [
            "path": .string(SwarmGallery.projectPath),
            "name": "kettu",
            "missing": false,
            "lastOpenedAt": .double(now - 30_000),
          ]
        ]

      case "sessions.watch", "sessions.unwatch", "sessions.setConfigOption":
        return .null

      case "sessions.open", "sessions.snapshot":
        return state.withLock { s in
          if sessionId == SwarmGallery.coordId {
            return [
              "session": Self.sessionViewJSON(
                id: SwarmGallery.coordId,
                title: "Refactor ACP stream parser",
                status: s.snapshot["status"]?.stringValue == "done" ? "idle" : "idle",
                parentId: nil,
                origin: "user",
                now: now,
                swarm: s.snapshot,
                subagent: nil
              ),
              "entries": .array(s.coordEntries),
              "seq": 0,
              "older": .null,
              "plan": .null,
            ]
          }
          let memberName = sessionId.replacingOccurrences(of: "g-swarm-", with: "")
          return [
            "session": Self.sessionViewJSON(
              id: sessionId,
              title: memberName,
              status: sessionId == SwarmGallery.verifierId && s.permissionRequests[sessionId] != nil
                ? "awaiting_permission" : "idle",
              parentId: SwarmGallery.coordId,
              origin: "subagent",
              now: now,
              swarm: nil,
              subagent: [
                "canCancel": false,
                "stateKnown": true,
                "swarmMember": [
                  "coordinatorSessionId": .string(SwarmGallery.coordId),
                  "name": .string(memberName),
                  "role": .string(memberName == "verifier" ? "verifier" : "worker"),
                  "model": SwarmGallery.memberModels[memberName].map(JSONValue.string) ?? .null,
                  "workspaceMode": "share",
                  "killed": false,
                  "directPromptable": true,
                ],
              ]
            ),
            "entries": s.permissionRequests[sessionId]?["entries"] ?? [],
            "seq": 0,
            "older": .null,
            "plan": .null,
          ]
        }

      case "sessions.requests":
        return state.withLock { $0.permissionRequests[sessionId] } ?? [
          "entries": [], "askedAt": [:], "suggestions": [],
        ]

      case "permissions.respond":
        let updatedSummary: JSONValue? = state.withLock { s in
          s.permissionRequests.removeValue(forKey: sessionId)
          guard let idx = s.sessions.firstIndex(where: { $0["id"]?.stringValue == sessionId }),
            case .object(var obj) = s.sessions[idx]
          else { return nil }
          obj["status"] = "running"
          obj["attention"] = "none"
          obj["permissionCount"] = 0
          obj["updatedAt"] = .double(Date.now.timeIntervalSince1970 * 1000)
          let updated = JSONValue.object(obj)
          s.sessions[idx] = updated
          return updated
        }
        if let updatedSummary {
          events.yield(.event(["type": "sessions.updated", "session": updatedSummary]))
        }
        return ["ok": true]

      case "bots.list":
        return ["bots": [], "requests": [], "channels": []]

      case "routines.list":
        return ["routines": [], "problem": .null]

      case "tasks.list", "artifacts.list", "market.installed", "git.changes":
        return []

      case "agents.list":
        return base["agents.list"] ?? [
          ["id": "claude-code", "name": "Claude Code", "state": "available", "version": "2.1.331", "limits": []],
          ["id": "codex", "name": "Codex", "state": "available", "version": "0.169.0", "limits": []],
        ]

      case "agents.options":
        return base["agents.options"] ?? []

      default:
        if let answer = base[method] { return answer }
        throw HostRequestError(code: "unknown_method", message: method)
      }
    }

    private static func iso(_ ms: Double) -> String {
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      return formatter.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    private static func makeState(now: Double, done: Bool) -> State {
      let m: (Double) -> Double = { now - $0 * 60_000 }

      let badge: JSONValue = [
        "title": "Refactor ACP stream parser",
        "activeCount": .int(done ? 0 : 1),
        "totalCount": 5,
        "postCount": .int(done ? 7 : 6),
        "waitingApprovalCount": .int(done ? 0 : 1),
      ]

      let sessions: [JSONValue] = [
        summaryJSON(
          id: SwarmGallery.coordId,
          title: "Refactor ACP stream parser",
          agentId: "claude-code",
          status: "idle",
          attention: "none",
          permissionCount: 0,
          createdAt: m(11),
          updatedAt: m(0.5),
          parentId: nil,
          origin: "user",
          turnStartedAt: nil,
          swarm: badge
        ),
        summaryJSON(
          id: "g-swarm-parser",
          title: "parser",
          agentId: "claude-code",
          status: done ? "idle" : "running",
          attention: "none",
          permissionCount: 0,
          createdAt: m(10.6),
          updatedAt: m(0.2),
          parentId: SwarmGallery.coordId,
          origin: "subagent",
          turnStartedAt: done ? nil : m(3.2),
          swarm: nil
        ),
        summaryJSON(
          id: "g-swarm-api",
          title: "api",
          agentId: "codex",
          status: "idle",
          attention: "none",
          permissionCount: 0,
          createdAt: m(10.2),
          updatedAt: m(3.8),
          parentId: SwarmGallery.coordId,
          origin: "subagent",
          turnStartedAt: nil,
          swarm: nil
        ),
        summaryJSON(
          id: SwarmGallery.verifierId,
          title: "verifier",
          agentId: "claude-code",
          status: done ? "idle" : "awaiting_permission",
          attention: done ? "none" : "permission",
          permissionCount: done ? 0 : 1,
          createdAt: m(9.9),
          updatedAt: m(1.2),
          parentId: SwarmGallery.coordId,
          origin: "subagent",
          turnStartedAt: done ? nil : m(1.6),
          swarm: nil
        ),
        summaryJSON(
          id: "g-swarm-monitor",
          title: "monitor",
          agentId: "claude-code",
          status: "idle",
          attention: "none",
          permissionCount: 0,
          createdAt: m(9.5),
          updatedAt: m(5.0),
          parentId: SwarmGallery.coordId,
          origin: "subagent",
          turnStartedAt: nil,
          swarm: nil
        ),
      ]

      var posts: [JSONValue] = [
        [
          "seq": 1, "agent": "coordinator",
          "text":
            "@parser Split the incremental JSON-RPC framer out of acp-stream.ts and keep chunk boundaries lossless.",
          "time": .string(iso(m(10.5))), "kind": "brief", "channel": "general",
          "mentions": ["parser"], "refs": [],
        ],
        [
          "seq": 2, "agent": "coordinator",
          "text": "@api Wire the new framer into the host relay adapter without breaking backpressure.",
          "time": .string(iso(m(10.1))), "kind": "brief", "channel": "general",
          "mentions": ["api"], "refs": [],
        ],
        [
          "seq": 3, "agent": "parser",
          "text":
            "Split incremental JSON-RPC framer\n- Extracted zero-copy line ring buffer into acp-framer.ts\n- Preserved split UTF-8 byte sequences across chunk boundaries\n- Handed off to @api with all 42 unit tests passing",
          "time": .string(iso(m(6.6))), "kind": "done", "channel": "general",
          "mentions": ["api"], "refs": [1],
        ],
        [
          "seq": 4, "agent": "api",
          "text":
            "Wire framer into host relay\n- Connected acp-framer to the host relay stream\n- Verified backpressure high-water mark under burst load\n- Ready for @verifier integration checks",
          "time": .string(iso(m(3.8))), "kind": "done", "channel": "general",
          "mentions": ["verifier"], "refs": [3],
        ],
        [
          "seq": 5, "agent": "parser",
          "text": "Auditing escaped-newline edge cases across split TCP packets for @coordinator.",
          "time": .string(iso(m(2.5))), "kind": "normal", "channel": "general",
          "mentions": ["coordinator"], "refs": [],
        ],
        [
          "seq": 6, "agent": "verifier",
          "text":
            "Check local port 4319 with @you before running reconnect replay tests.",
          "time": .string(iso(m(1.3))), "kind": "normal", "channel": "general",
          "mentions": ["you"], "refs": [4],
        ],
      ]

      if done {
        posts.append([
          "seq": 7, "agent": "verifier",
          "text":
            "Run integration suite\n- All 18 integration tests passed including reconnect replay\n- Zero dropped frames under backpressure\n- Reported green to @coordinator",
          "time": .string(iso(m(0.4))), "kind": "done", "channel": "general",
          "mentions": ["coordinator"], "refs": [6],
        ])
      }

      let model = { SwarmGallery.memberModels[$0].map(JSONValue.string) ?? .null }
      let snapshot: JSONValue = [
        "swarmId": .string(SwarmGallery.swarmId),
        "title": "Refactor ACP stream parser",
        "status": .string(done ? "done" : "active"),
        "createdAt": .string(iso(m(11))),
        "source": "disk",
        "members": [
          [
            "name": "coordinator", "conversationId": "conv-coord", "sessionId": .string(SwarmGallery.coordId),
            "role": "coordinator", "state": "waiting", "model": model("coordinator"), "workspaceMode": "inherit",
            "channels": ["general"], "lastReadSeq": 6, "lastPostSeq": 2,
          ],
          [
            "name": "parser", "conversationId": "conv-parser", "sessionId": "g-swarm-parser",
            "role": "worker", "state": .string(done ? "waiting" : "working"), "model": model("parser"),
            "workspaceMode": "share", "channels": ["general"], "lastReadSeq": 6, "lastPostSeq": 5,
            "summary": "Audit escaped-newline edge cases",
          ],
          [
            "name": "api", "conversationId": "conv-api", "sessionId": "g-swarm-api",
            "role": "worker", "state": "waiting", "model": model("api"), "workspaceMode": "share",
            "channels": ["general"], "lastReadSeq": 6, "lastPostSeq": 4,
          ],
          [
            "name": "verifier", "conversationId": "conv-verifier", "sessionId": .string(SwarmGallery.verifierId),
            "role": "verifier", "state": "waiting", "model": model("verifier"), "workspaceMode": "inherit",
            "channels": ["general"], "lastReadSeq": 6, "lastPostSeq": .int(done ? 7 : 6),
          ],
          [
            "name": "monitor", "conversationId": "conv-monitor", "sessionId": "g-swarm-monitor",
            "role": "monitor", "state": "waiting", "model": model("monitor"), "workspaceMode": "inherit",
            "channels": ["general"], "lastReadSeq": 6, "lastPostSeq": 0,
          ],
        ],
        "posts": .array(posts),
        "channels": ["general"],
        "overview": [
          "goal": "Refactor the ACP stream parser into an incremental zero-copy framer.",
          "doneCount": .int(done ? 3 : 2),
          "totalCount": 3,
          "streams": [],
        ],
      ]

      var requests: [String: JSONValue] = [:]
      if !done {
        requests[SwarmGallery.verifierId] = [
          "entries": [
            [
              "kind": "tool",
              "id": "perm-verifier-1",
              "title": "Run the integration suite",
              "toolKind": "execute",
              "status": "pending",
              "content": [],
              "locations": [],
              "permission": [
                "requestId": "req-verifier-1",
                "reason": "pnpm vitest --project acp-integration opens a local port on 4319.",
                "options": [
                  ["id": "allow-once", "name": "Approve", "kind": "allow_once"],
                  ["id": "reject-once", "name": "Reject", "kind": "reject_once"],
                ],
              ],
              "permissionResult": .null,
              "rawInput":
                UserDefaults.standard.string(forKey: "KettuSwarmCommand") == "short"
                ? "pnpm vitest --project acp-integration"
                : "# Run the suite\npnpm vitest --project acp-integration\nnode scripts/upload-report.mjs --to staging",
            ]
          ],
          "askedAt": ["perm-verifier-1": .double(m(1.3))],
          "suggestions": [],
        ]
      }

      let coordEntries: [JSONValue] = [
        [
          "kind": "user", "id": "u-sw-1",
          "content": [
            [
              "type": "text",
              "text":
                "/swarm Refactor the ACP stream parser into an incremental framer, wire it into the host relay, and run the integration suite.",
            ]
          ],
          "at": .double(m(11)),
        ],
        [
          "kind": "agent", "id": "a-sw-1",
          "markdown":
            done
            ? "All three workstreams finished and the 18 integration tests passed. The refactored framer is ready for review."
            : "Started the Swarm with **parser**, **api**, **verifier**, and **monitor**. `parser` and `api` finished the core framer and relay wiring; `parser` is checking escaped-newline edge cases and `verifier` is ready to run the integration suite.",
          "attachments": [],
          "streaming": false,
          "at": .double(m(0.8)),
        ],
      ]

      return State(
        sessions: sessions,
        snapshot: snapshot,
        permissionRequests: requests,
        coordEntries: coordEntries
      )
    }

    private static func summaryJSON(
      id: String,
      title: String,
      agentId: String,
      status: String,
      attention: String,
      permissionCount: Int,
      createdAt: Double,
      updatedAt: Double,
      parentId: String?,
      origin: String,
      turnStartedAt: Double?,
      swarm: JSONValue?
    ) -> JSONValue {
      [
        "id": .string(id),
        "agentId": .string(agentId),
        "projectPath": .string(SwarmGallery.projectPath),
        "scratch": false,
        "title": .string(title),
        "status": .string(status),
        "attention": .string(attention),
        "permissionCount": .int(permissionCount),
        "createdAt": .double(createdAt),
        "updatedAt": .double(updatedAt),
        "parentId": parentId.map(JSONValue.string) ?? .null,
        "origin": .string(origin),
        "routine": .null,
        "task": .null,
        "description": .null,
        "missing": false,
        "branch": "feat/acp-framer",
        "pr": .null,
        "prs": [],
        "cache": .null,
        "model": .null,
        "pinnedAt": .null,
        "archivedAt": .null,
        "acpSessionId": .null,
        "plan": .null,
        "turnStartedAt": turnStartedAt.map(JSONValue.double) ?? .null,
        "activity": .null,
        "phase": .null,
        "lastTurn": .null,
        "swarm": swarm ?? .null,
      ]
    }

    private static func sessionViewJSON(
      id: String,
      title: String,
      status: String,
      parentId: String?,
      origin: String,
      now: Double,
      swarm: JSONValue?,
      subagent: JSONValue?
    ) -> JSONValue {
      [
        "id": .string(id),
        "agentId": "claude-code",
        "projectPath": .string(SwarmGallery.projectPath),
        "acpSessionId": .null,
        "status": .string(status),
        "title": .string(title),
        "config": parentId == nil ? SwarmGallery.coordinatorConfig : [],
        "provider": parentId == nil ? ["providerId": "magpie", "model": "opencode/deepseek-v4.1-flash"] : .null,
        "commands": [],
        "usage": .null,
        "error": .null,
        "turnStartedAt": .null,
        "turnStartUsed": .null,
        "createdAt": .double(now - 660_000),
        "updatedAt": .double(now - 30_000),
        "parentId": parentId.map(JSONValue.string) ?? .null,
        "origin": .string(origin),
        "routine": .null,
        "subagent": subagent ?? .null,
        "queue": [],
        "queuePaused": false,
        "sideChat": .null,
        "swarm": swarm ?? .null,
      ]
    }
  }
#endif
