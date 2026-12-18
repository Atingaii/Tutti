#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// Bots 全流程调试夹具：支持 `-KettuGallery bots`（有待审批、运行中、多渠道、工作域文件）与
  /// `-KettuGallery bots-empty`（0 Bot 首次引导空态），仅编入 Debug 构建。
  enum BotsGallery {
    static var page: String? {
      let name = UserDefaults.standard.string(forKey: "KettuGallery")
      return ["bots", "bots-empty"].contains(name) ? name : nil
    }

    static var isOn: Bool { page != nil }

    static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      let base = ComputersGallery.answers()
      let empty = page == "bots-empty"
      let mac = HostModel(
        info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.1.36"),
        channel: BotsGalleryChannel(base: base, now: now, empty: empty))
      return [mac]
    }
  }

  private final class BotsGalleryChannel: HostChannel {
    private let base: [String: JSONValue]
    private let state: Mutex<State>
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation

    struct State: Sendable {
      var bots: [JSONValue]
      var requests: [JSONValue]
      var channels: [JSONValue]
      var targets: [JSONValue]
      var sessions: [JSONValue]
      var routines: [JSONValue]
      var permissionRequests: [String: JSONValue]
    }

    init(base: [String: JSONValue], now: Double, empty: Bool) {
      self.base = base
      self.state = Mutex(Self.makeState(now: now, empty: empty))
      let (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      self.stream = stream
      self.events = events
      events.yield(.state(.connected))
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      let botId = params["botId"]?.stringValue ?? ""
      let channelKey = params["channelKey"]?.stringValue ?? ""
      let sessionId = params["sessionId"]?.stringValue ?? ""

      switch method {
      case "bots.list":
        return state.withLock { s in
          ["bots": .array(s.bots), "requests": .array(s.requests), "channels": .array(s.channels)]
        }

      case "bots.channelsList":
        return .array(state.withLock { $0.channels })

      case "bots.listTargets":
        return ["targets": .array(state.withLock { $0.targets })]

      case "bots.readAvatar":
        return .null

      case "bots.setPaused":
        let paused = params["paused"]?.boolValue ?? false
        return state.withLock { s in
          guard let i = s.bots.firstIndex(where: { $0["id"]?.stringValue == botId }),
            case .object(var obj) = s.bots[i]
          else { return .null }
          obj["paused"] = .bool(paused)
          obj["status"] = .string(paused ? "paused" : "idle")
          s.bots[i] = .object(obj)
          return .object(obj)
        }

      case "bots.update":
        guard case .object(let changes)? = params["changes"] else { return .null }
        return state.withLock { s in
          guard let i = s.bots.firstIndex(where: { $0["id"]?.stringValue == botId }),
            case .object(var obj) = s.bots[i]
          else { return .null }
          obj.merge(changes) { _, new in new }
          s.bots[i] = .object(obj)
          return .object(obj)
        }

      case "bots.create":
        let now = Date.now.timeIntervalSince1970 * 1000
        let name = params["name"]?.stringValue ?? "New Bot"
        let handle = params["handle"]?.stringValue ?? "newbot"
        let created: JSONValue = [
          "id": .string("bot-custom\(Int(now) % 10000)"),
          "name": .string(name),
          "handle": .string(handle),
          "description": params["description"] ?? .string(""),
          "avatar": params["avatar"] ?? ["kind": "preset", "preset": "architect", "palette": "fox"],
          "agentId": params["agentId"] ?? .string("claude-code"),
          "model": params["model"] ?? .string("claude-opus-4-7"),
          "effort": .null,
          "targets": params["targets"] ?? [],
          "scope": params["scope"] ?? ["level": "edit", "web": true],
          "limits": params["limits"]
            ?? ["maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null, "maxUnattendedRounds": .null],
          "paused": false,
          "mainSessionId": .null,
          "createdAt": .double(now),
          "updatedAt": .double(now),
          "roleMarkdown": params["roleMarkdown"] ?? .string(""),
          "status": "idle",
          "activeCount": 0,
          "needsYouCount": 0,
          "pendingHostCount": 0,
          "todayCount": 0,
          "memoryCount": 0,
          "lastActivityAt": .double(now),
        ]
        state.withLock { $0.bots.append(created) }
        return created

      case "bots.workspaceList":
        let subPath = params["path"]?.stringValue ?? ""
        let now = Date.now.timeIntervalSince1970 * 1000
        if subPath == "inbox" {
          return [
            "botId": .string(botId),
            "displayPath": "bots/dev/workspace",
            "currentPath": "inbox",
            "totalBytes": 25190,
            "entries": [
              [
                "name": "tg-note-1128.txt", "path": "inbox/tg-note-1128.txt", "kind": "file", "size": 512,
                "updatedAt": .double(now - 600_000),
              ],
              [
                "name": "feishu-bug-log.txt", "path": "inbox/feishu-bug-log.txt", "kind": "file", "size": 3120,
                "updatedAt": .double(now - 2_400_000),
              ],
            ],
          ]
        }
        return [
          "botId": .string(botId),
          "displayPath": "bots/dev/workspace",
          "currentPath": "",
          "totalBytes": 25190,
          "entries": [
            [
              "name": "inbox", "path": "inbox", "kind": "folder", "size": 0, "itemCount": 4,
              "updatedAt": .double(now - 600_000),
            ],
            [
              "name": "reports", "path": "reports", "kind": "folder", "size": 0, "itemCount": 6,
              "updatedAt": .double(now - 1_800_000),
            ],
            [
              "name": "v0.1.36-release-checklist.md", "path": "v0.1.36-release-checklist.md", "kind": "file",
              "size": 4301, "updatedAt": .double(now - 720_000),
            ],
            [
              "name": "flaky-tests-scratch.json", "path": "flaky-tests-scratch.json", "kind": "file", "size": 1843,
              "updatedAt": .double(now - 3_600_000),
            ],
          ],
        ]

      case "bots.workspaceRead":
        let filePath = params["path"]?.stringValue ?? "v0.1.36-release-checklist.md"
        return [
          "path": .string(filePath),
          "content":
            "# v0.1.36 Release Checklist\n\n- [x] Bot workspace read/write sandbox\n- [x] Desktop 5-tab Bot Workbench\n- [x] iOS 15-screen Hi-Fi Bots redesign\n",
          "truncated": false,
          "size": 146,
          "binary": false,
        ]

      case "bots.workspaceReveal":
        return ["ok": true]

      case "bots.workspaceClean":
        return ["removed": 2]

      case "bots.channelConfigure":
        guard case .object(let patch)? = params["config"] else { return .null }
        return state.withLock { s in
          guard let i = s.channels.firstIndex(where: { $0["channelKey"]?.stringValue == channelKey }),
            case .object(var ch) = s.channels[i],
            case .object(var cfg)? = ch["config"]
          else { return .null }
          cfg.merge(patch) { _, new in new }
          ch["config"] = .object(cfg)
          if let on = cfg["enabled"]?.boolValue {
            ch["state"] = .string(on ? "connected" : "off")
          }
          s.channels[i] = .object(ch)
          return .object(ch)
        }

      case "bots.channelTest":
        return ["ok": true, "label": "Connected · @kettu_dev_bot"]

      case "bots.channelPairStart":
        let exp = (Date.now.timeIntervalSince1970 + 300) * 1000
        return ["code": "482917", "expiresAt": .double(exp)]

      case "bots.archiveDone":
        return ["archived": 2]

      case "bots.dispatch":
        let now = Date.now.timeIntervalSince1970 * 1000
        let targetHostId = params["targetHostId"]?.stringValue
        let projectPath = params["projectPath"]?.stringValue ?? "/Users/me/Dev/habit-tracker"
        let title = params["title"]?.stringValue ?? "Dispatched task"
        let prompt = params["prompt"]?.stringValue ?? ""
        let isRemoteOffline = state.withLock { s in
          guard let targetHostId else { return false }
          return s.targets.first(where: { $0["hostId"]?.stringValue == targetHostId })?["online"]?.boolValue == false
        }
        let targetName = state.withLock { s in
          if let targetHostId {
            return s.targets.first(where: { $0["hostId"]?.stringValue == targetHostId })?["name"]?.stringValue
              ?? targetHostId
          }
          return "MacBook Pro"
        }
        let projectName = (projectPath as NSString).lastPathComponent
        let reqId = "req-\(Int(now) % 100000)"
        let req: JSONValue = [
          "id": .string(reqId),
          "botId": .string(botId),
          "title": .string(title),
          "prompt": .string(prompt),
          "source": ["kind": "main"],
          "targetHostId": targetHostId.map(JSONValue.string) ?? .null,
          "targetHostName": .string(targetName),
          "targetPlatform": .string(targetHostId == nil ? "darwin" : "linux"),
          "projectPath": .string(projectPath),
          "projectName": .string(projectName),
          "agentId": params["agentId"] ?? .string("claude-code"),
          "model": params["model"] ?? .null,
          "scope": ["level": "commands", "web": true],
          "worktree": params["worktree"] ?? .bool(false),
          "branch": .null,
          "sessionId": isRemoteOffline ? .null : .string("sess-\(reqId)"),
          "status": .string(isRemoteOffline ? "waiting_host" : "running"),
          "summary": isRemoteOffline
            ? .string("\(targetName) is offline. Saved locally on Home Host until it comes back online.")
            : .null,
          "error": .null,
          "dedupKey": .null,
          "createdAt": .double(now),
          "updatedAt": .double(now),
          "startedAt": isRemoteOffline ? .null : .double(now),
          "endedAt": .null,
          "archivedAt": .null,
        ]
        state.withLock { $0.requests.insert(req, at: 0) }
        return req

      case "bots.detachSession":
        let now = Date.now.timeIntervalSince1970 * 1000
        state.withLock { s in
          for idx in s.requests.indices where s.requests[idx]["sessionId"]?.stringValue == sessionId {
            if case .object(var obj) = s.requests[idx] {
              obj["archivedAt"] = .double(now)
              s.requests[idx] = .object(obj)
            }
          }
        }
        return ["ok": true]

      case "sessions.list":
        return .array(state.withLock { $0.sessions })

      case "sessions.requests":
        return state.withLock { $0.permissionRequests[sessionId] } ?? [
          "entries": [], "askedAt": [:], "suggestions": [],
        ]

      case "projects.list":
        let now = Date.now.timeIntervalSince1970 * 1000
        return [
          [
            "path": "/Users/me/Dev/habit-tracker", "name": "habit-tracker", "missing": false,
            "lastOpenedAt": .double(now - 60_000),
          ],
          [
            "path": "/Users/me/Dev/habits-ios", "name": "habits-ios", "missing": false,
            "lastOpenedAt": .double(now - 120_000),
          ],
          [
            "path": "/Users/me/Dev/habits-plugins", "name": "habits-plugins", "missing": false,
            "lastOpenedAt": .double(now - 300_000),
          ],
          [
            "path": "/Users/me/Dev/habits-web", "name": "habits-web", "missing": false,
            "lastOpenedAt": .double(now - 600_000),
          ],
        ]

      case "routines.list":
        return ["routines": .array(state.withLock { $0.routines }), "problem": nil]

      case "agents.list":
        return base["agents.list"] ?? [
          ["id": "claude-code", "name": "Claude Code", "state": "available", "version": "2.1.331", "limits": []],
          ["id": "codex", "name": "Codex", "state": "available", "version": "0.169.0", "limits": []],
        ]

      case "agents.options":
        return [
          [
            "agentId": "claude-code",
            "config": [
              [
                "id": "model", "name": "Model", "category": "model", "type": "select", "value": "claude-opus-4-7",
                "choices": [
                  ["value": "claude-opus-4-7", "name": "Opus 4.7"],
                  ["value": "claude-sonnet-4-6", "name": "Sonnet 4.6"],
                ],
              ]
            ],
            "levels": [:], "remembered": [:], "defaults": [:], "observedAt": 0,
          ],
          [
            "agentId": "codex",
            "config": [
              [
                "id": "model", "name": "Model", "category": "model", "type": "select", "value": "gpt-5.4",
                "choices": [["value": "gpt-5.4", "name": "Codex 5.4"]],
              ]
            ],
            "levels": [:], "remembered": [:], "defaults": [:], "observedAt": 0,
          ],
        ]

      case "tasks.list", "artifacts.list", "market.installed":
        return []

      default:
        if let answer = base[method] { return answer }
        throw HostRequestError(code: "unknown_method", message: method)
      }
    }

    private static func makeState(now: Double, empty: Bool) -> State {
      let channels: [JSONValue] = [
        [
          "channelKey": "plugin:telegram-bot:telegram",
          "pluginId": "telegram-bot", "pluginName": "telegram-bot", "pluginTitle": "Telegram",
          "pluginIcon": .null, "channelId": "telegram",
          "title": ["en": "Telegram"], "description": ["en": "DM & group @mentions via Tutti Cloud"],
          "shortLabel": "TG",
          "capabilities": [
            "direct": true, "group": true, "pairing": true, "replyModes": ["summary", "full", "kettu_only"],
            "scopes": false,
          ],
          "howToAsk": "@{{handle}} <task>",
          "missingRequiredSettings": [],
          "config": [
            "enabled": true, "defaultBotId": "bot-devmgr01", "ownerIds": ["owner-1"], "allowGroupMention": false,
            "allowedChatIds": [],
          ],
          "state": "connected", "detail": "Paired owner DM", "connectedAt": .double(now - 3_600_000),
          "pairingCode": ["code": "482917", "expiresAt": .double(now + 292_000)],
        ],
        [
          "channelKey": "plugin:feishu-bot:feishu",
          "pluginId": "feishu-bot", "pluginName": "feishu-bot", "pluginTitle": "Feishu / Lark",
          "pluginIcon": .null, "channelId": "feishu",
          "title": ["en": "Feishu / Lark"], "description": ["en": "WebSocket long connection"],
          "shortLabel": "FS",
          "capabilities": [
            "direct": true, "group": true, "pairing": true, "replyModes": ["summary", "full"], "scopes": false,
          ],
          "howToAsk": "@{{handle}} <task>",
          "missingRequiredSettings": [],
          "config": [
            "enabled": true, "defaultBotId": "bot-devmgr01", "ownerIds": ["owner-1"], "allowGroupMention": false,
            "allowedChatIds": [],
          ],
          "state": "connected", "detail": "WebSocket long conn", "connectedAt": .double(now - 7_200_000),
          "pairingCode": .null,
        ],
        [
          "channelKey": "plugin:github-bot:github",
          "pluginId": "github-bot", "pluginName": "github-bot", "pluginTitle": "GitHub",
          "pluginIcon": .null, "channelId": "github",
          "title": ["en": "GitHub"], "description": ["en": "Issues & PR review triggers"],
          "shortLabel": "GH",
          "capabilities": [
            "direct": false, "group": true, "pairing": false, "replyModes": ["review_first", "auto"], "scopes": true,
          ],
          "howToAsk": "@{{handle}} review",
          "missingRequiredSettings": ["github_token"],
          "config": [
            "enabled": false, "defaultBotId": "bot-review02", "ownerIds": [], "allowGroupMention": true,
            "allowedChatIds": [],
          ],
          "state": "off", "detail": "Sign in on MacBook Pro", "connectedAt": .null,
          "pairingCode": .null,
        ],
        [
          "channelKey": "plugin:custom-bridge:webhook",
          "pluginId": "custom-bridge", "pluginName": "custom-bridge", "pluginTitle": "Custom Bridge",
          "pluginIcon": .null, "channelId": "webhook",
          "title": ["en": "Custom Bridge"], "description": ["en": "Self-hosted HTTP/WS"],
          "shortLabel": "WS",
          "capabilities": [
            "direct": true, "group": false, "pairing": false, "replyModes": ["summary", "full"], "scopes": false,
          ],
          "howToAsk": "@{{handle}} <task>",
          "missingRequiredSettings": [],
          "config": [
            "enabled": false, "defaultBotId": .null, "ownerIds": [], "allowGroupMention": false, "allowedChatIds": [],
          ],
          "state": "off", "detail": "Self-hosted HTTP/WS", "connectedAt": .null,
          "pairingCode": .null,
        ],
      ]

      let targets: [JSONValue] = [
        [
          "hostId": .null, "name": "MacBook Pro", "platform": "darwin", "online": true, "self": true,
          "projects": [
            ["path": "/Users/me/Dev/habit-tracker", "name": "habit-tracker"],
            ["path": "/Users/me/Dev/habits-ios", "name": "habits-ios"],
            ["path": "/Users/me/Dev/habits-plugins", "name": "habits-plugins"],
            ["path": "/Users/me/Dev/habits-web", "name": "habits-web"],
          ],
        ],
        [
          "hostId": "host-build-linux", "name": "build-linux", "platform": "linux", "online": true, "self": false,
          "projects": [
            ["path": "/srv/dev/notes-api", "name": "notes-api"],
            ["path": "/srv/dev/relay-node", "name": "relay-node"],
          ],
        ],
      ]

      if empty {
        return State(
          bots: [], requests: [], channels: channels, targets: targets,
          sessions: [], routines: [], permissionRequests: [:])
      }

      let bots: [JSONValue] = [
        [
          "id": "bot-devmgr01", "name": "Dev Manager", "handle": "dev",
          "description": "Plans & dispatches coding sessions across habit-tracker, habits-ios, and habits-plugins",
          "avatar": ["kind": "preset", "preset": "architect", "palette": "fox"],
          "agentId": "claude-code", "model": "claude-opus-4-7", "effort": .null,
          "targets": [
            ["hostId": .null, "projectPath": "/Users/me/Dev/habit-tracker", "projectName": "habit-tracker"],
            ["hostId": .null, "projectPath": "/Users/me/Dev/habits-ios", "projectName": "habits-ios"],
            ["hostId": .null, "projectPath": "/Users/me/Dev/habits-plugins", "projectName": "habits-plugins"],
          ],
          "scope": ["level": "run", "web": true],
          "limits": [
            "maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null, "maxUnattendedRounds": .null,
          ],
          "channels": [
            "plugin:telegram-bot:telegram": ["enabled": true, "replyMode": "summary"],
            "plugin:feishu-bot:feishu": ["enabled": true, "replyMode": "full"],
          ],
          "paused": false, "mainSessionId": .null,
          "createdAt": .double(now - 86_400_000), "updatedAt": .double(now - 60_000),
          "roleMarkdown":
            "# Dev Manager\n\nCoordinate coding, test sweeps, and releases across habit-tracker, habits-ios, and habits-plugins.\n\n- Keep drafts and checklists in workspace/.\n- Dispatch scoped work sessions for code changes.",
          "status": "needs_you", "activeCount": 2, "needsYouCount": 1, "pendingHostCount": 1,
          "todayCount": 6, "memoryCount": 4, "lastActivityAt": .double(now - 30_000),
        ],
        [
          "id": "bot-review02", "name": "PR Reviewer", "handle": "reviewer",
          "description": "Read-only code, security & edge-case PR reviews",
          "avatar": ["kind": "preset", "preset": "owl", "palette": "indigo"],
          "agentId": "codex", "model": "gpt-5.4", "effort": .null,
          "targets": [
            ["hostId": .null, "projectPath": "/Users/me/Dev/habit-tracker", "projectName": "habit-tracker"],
            ["hostId": .null, "projectPath": "/Users/me/Dev/habits-ios", "projectName": "habits-ios"],
          ],
          "scope": ["level": "read", "web": false],
          "limits": [
            "maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null, "maxUnattendedRounds": .null,
          ],
          "channels": [
            "plugin:github-bot:github": [
              "enabled": true, "replyMode": "review_first", "scope": ["acme/habit-tracker", "acme/habits-ios"],
            ]
          ],
          "paused": false, "mainSessionId": .null,
          "createdAt": .double(now - 72_000_000), "updatedAt": .double(now - 120_000),
          "roleMarkdown": "# PR Reviewer\n\nReview pull requests for correctness, races, and security issues.",
          "status": "running", "activeCount": 1, "needsYouCount": 0, "pendingHostCount": 0,
          "todayCount": 3, "memoryCount": 2, "lastActivityAt": .double(now - 90_000),
        ],
        [
          "id": "bot-oncall03", "name": "CI On-Call", "handle": "oncall",
          "description": "Nightly lint & iOS test sweep passed (924/924)",
          "avatar": ["kind": "preset", "preset": "sentinel", "palette": "cyan"],
          "agentId": "claude-code", "model": "claude-sonnet-4-6", "effort": .null,
          "targets": [
            ["hostId": "host-build-linux", "projectPath": "/srv/dev/notes-api", "projectName": "notes-api"],
            ["hostId": "host-build-linux", "projectPath": "/srv/dev/relay-node", "projectName": "relay-node"],
          ],
          "scope": ["level": "edit", "web": true],
          "limits": [
            "maxConcurrent": .null, "maxDaily": .null, "timeLimitMinutes": .null, "maxUnattendedRounds": .null,
          ],
          "paused": false, "mainSessionId": .null,
          "createdAt": .double(now - 50_000_000), "updatedAt": .double(now - 10_800_000),
          "roleMarkdown": "# CI On-Call\n\nTriage nightly test flakes and propose minimal fixes.",
          "status": "idle", "activeCount": 0, "needsYouCount": 0, "pendingHostCount": 0,
          "todayCount": 1, "memoryCount": 1, "lastActivityAt": .double(now - 10_800_000),
        ],
      ]

      let requests: [JSONValue] = [
        [
          "id": "req-001", "botId": "bot-devmgr01",
          "title": "Fix relay reconnect race",
          "prompt": "Fix relay reconnect race condition after Mac wake",
          "source": [
            "kind": "channel", "channelKey": "plugin:telegram-bot:telegram", "channelTitle": "Telegram",
            "channelShortLabel": "TG",
          ],
          "targetHostId": .null, "targetHostName": "MacBook Pro", "targetPlatform": "darwin",
          "projectPath": "/Users/me/Dev/habit-tracker", "projectName": "habit-tracker",
          "agentId": "claude-code", "model": "claude-opus-4-7",
          "scope": ["level": "edit", "web": true], "worktree": false, "branch": "fix/reconnect-race",
          "sessionId": "sess-work-001", "status": "waiting_user",
          "summary": "Edit src/remote-host/direct.ts", "error": .null, "dedupKey": .null,
          "createdAt": .double(now - 300_000), "updatedAt": .double(now - 20_000),
          "startedAt": .double(now - 280_000), "endedAt": .null, "archivedAt": .null,
        ],
        [
          "id": "req-002", "botId": "bot-devmgr01",
          "title": "Review PR #3109 Bots sidebar",
          "prompt": "Review sidebar Bots entry",
          "source": ["kind": "routine", "routineId": "rt-01"],
          "targetHostId": .null, "targetHostName": "MacBook Pro", "targetPlatform": "darwin",
          "projectPath": "/Users/me/Dev/habit-tracker", "projectName": "habit-tracker",
          "agentId": "codex", "model": "gpt-5.4",
          "scope": ["level": "read", "web": false], "worktree": false, "branch": .null,
          "sessionId": "sess-work-002", "status": "running",
          "summary": .null, "error": .null, "dedupKey": .null,
          "createdAt": .double(now - 180_000), "updatedAt": .double(now - 10_000),
          "startedAt": .double(now - 170_000), "endedAt": .null, "archivedAt": .null,
        ],
        [
          "id": "req-003", "botId": "bot-devmgr01",
          "title": "Run relay benchmark suite",
          "prompt": "Run Go relay benchmark on build-linux",
          "source": ["kind": "main"],
          "targetHostId": "host-build-linux", "targetHostName": "build-linux", "targetPlatform": "linux",
          "projectPath": "/srv/dev/relay-node", "projectName": "relay-node",
          "agentId": "claude-code", "model": .null,
          "scope": ["level": "all", "web": false], "worktree": false, "branch": .null,
          "sessionId": .null, "status": "waiting_host",
          "summary": .null, "error": .null, "dedupKey": .null,
          "createdAt": .double(now - 1_080_000), "updatedAt": .double(now - 1_080_000),
          "startedAt": .null, "endedAt": .null, "archivedAt": .null,
        ],
        [
          "id": "req-004", "botId": "bot-devmgr01",
          "title": "Draft v0.1.36 release checklist",
          "prompt": "Draft release checklist in workspace",
          "source": [
            "kind": "channel", "channelKey": "plugin:feishu-bot:feishu", "channelTitle": "Feishu",
            "channelShortLabel": "FS",
          ],
          "targetHostId": .null, "targetHostName": "MacBook Pro", "targetPlatform": "darwin",
          "projectPath": "/Users/me/Dev/habit-tracker", "projectName": "habit-tracker",
          "agentId": "claude-code", "model": "claude-opus-4-7",
          "scope": ["level": "edit", "web": true], "worktree": false, "branch": .null,
          "sessionId": .null, "status": "delivered",
          "summary": "Saved v0.1.36-release-checklist.md", "error": .null, "dedupKey": .null,
          "createdAt": .double(now - 900_000), "updatedAt": .double(now - 720_000),
          "startedAt": .double(now - 880_000), "endedAt": .double(now - 720_000), "archivedAt": .null,
        ],
      ]

      let sessions: [JSONValue] = [
        [
          "id": "sess-work-001", "agentId": "claude-code",
          "projectPath": "/Users/me/Dev/habit-tracker", "scratch": false,
          "title": "Fix relay reconnect race", "status": "running", "attention": "permission",
          "permissionCount": 1, "createdAt": .double(now - 300_000), "updatedAt": .double(now - 20_000),
          "parentId": .null, "origin": "bot_work",
          "bot": [
            "botId": "bot-devmgr01", "role": "work", "botName": "Dev Manager", "botHandle": "dev",
            "requestId": "req-001", "sourceKind": "channel", "sourceLabel": "TG",
          ],
          "description": "Edit src/remote-host/direct.ts", "missing": false, "branch": "fix/reconnect-race",
          "pr": .null, "pinnedAt": .null, "archivedAt": .null,
        ],
        [
          "id": "sess-user-001", "agentId": "claude-code",
          "projectPath": "/Users/me/Dev/habit-tracker", "scratch": false,
          "title": "Bot Workbench & iOS hi-fi pass", "status": "ready", "attention": "none",
          "permissionCount": 0, "createdAt": .double(now - 3_600_000), "updatedAt": .double(now - 240_000),
          "parentId": .null, "origin": "user",
          "description": "Updated SoftSwitch & flat Bots list", "missing": false, "branch": "main",
          "pr": .null, "pinnedAt": .null, "archivedAt": .null,
        ],
      ]

      let routines: [JSONValue] = [
        [
          "id": "rt-01", "name": "Nightly CI triage", "prompt": "Check CI failures",
          "agentId": "claude-code", "projectPath": "/Users/me/Dev/habit-tracker",
          "botId": "bot-devmgr01",
          "schedule": ["kind": "weekly", "days": [0, 1, 2, 3, 4, 5, 6], "time": "02:00"],
          "scope": ["level": "edit", "web": true], "worktree": false, "enabled": true, "state": "on",
          "createdAt": .double(now - 86_400_000), "updatedAt": .double(now - 3_600_000),
        ],
        [
          "id": "rt-02", "name": "Weekly PR stale digest", "prompt": "Summarize stale PRs",
          "agentId": "claude-code", "projectPath": "/Users/me/Dev/habit-tracker",
          "botId": "bot-devmgr01",
          "schedule": ["kind": "weekly", "days": [1], "time": "09:30"],
          "scope": ["level": "read", "web": false], "worktree": false, "enabled": true, "state": "on",
          "createdAt": .double(now - 86_400_000), "updatedAt": .double(now - 7_200_000),
        ],
      ]

      let permissionRequests: [String: JSONValue] = [
        "sess-work-001": [
          "entries": [
            [
              "kind": "tool", "id": "tool-edit-01", "name": "Edit", "toolKind": "edit",
              "title": "Edit src/remote-host/direct.ts", "status": "running",
              "locations": [["path": "/Users/me/Dev/habit-tracker/src/remote-host/direct.ts", "line": 142]],
              "rawInput": [
                "file_path": "src/remote-host/direct.ts", "old_string": "scheduleReconnect()",
                "new_string": "clearPendingTimer(); scheduleReconnect()",
              ],
              "permission": [
                "requestId": "perm-001", "risky": false,
                "reason": "Cancel pending reconnect timer on wake before re-dialing",
                "options": [
                  ["id": "allow", "name": "Approve edit", "kind": "allow_once"],
                  ["id": "deny", "name": "Decline", "kind": "reject_once"],
                ],
              ],
            ]
          ],
          "askedAt": ["perm-001": .double(now - 20_000)],
          "suggestions": [],
        ]
      ]

      return State(
        bots: bots, requests: requests, channels: channels, targets: targets,
        sessions: sessions, routines: routines, permissionRequests: permissionRequests)
    }
  }
#endif
