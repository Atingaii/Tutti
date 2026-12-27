#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// Interactive fixture host for verifying every "When the quota runs out" screen on iOS,
  /// including an older host without `atLimit`. Launched with `-KettuGallery at-limit` and
  /// `-KettuAtLimitPage <page>`. None of it is included in Release builds.
  enum AtLimitGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "at-limit" }
    private static var page: String { UserDefaults.standard.string(forKey: "KettuAtLimitPage") ?? "agents" }

    private static let mac = "gallery-macbook"
    private static let project = "/Users/alex/Dev/habit-tracker"
    private static let project2 = "/Users/alex/Dev/relay-node"

    private static var isOlderHost: Bool {
      page == "agents-older" || page == "claude-older" || page == "older-card"
    }

    private static var isOutRule: Bool {
      page == "out-rule"
    }

    @MainActor static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      let channel = AtLimitGalleryChannel(
        now: now,
        olderHost: isOlderHost,
        outRule: isOutRule,
        page: page)
      return [
        HostModel(
          info: HostInfo(
            id: mac, name: "MacBook Pro", kind: .laptop, system: "macOS 26.1",
            version: isOlderHost ? "0.1.32" : "0.2.5"),
          channel: channel)
      ]
    }

    @MainActor static func stage(_ app: AppModel) {
      Task {
        for _ in 0..<100 where !app.hosts.allSatisfy(\.loaded) {
          try? await Task.sleep(for: .milliseconds(50))
        }
        // Wait briefly for HostAdminModel settings to load on management pages.
        if let host = app.host(mac) {
          host.admin.start()
          for _ in 0..<60 where host.admin.settings == nil {
            try? await Task.sleep(for: .milliseconds(40))
          }
        }
        let id = mac
        func ref(_ sid: String) -> SessionRef { SessionRef(hostId: id, sessionId: sid) }

        switch page {
        case "home":
          break
        case "agents", "agents-older":
          app.open(.host(id))
          app.open(.manage(id, .agents))
        case "claude", "claude-older":
          app.open(.host(id))
          app.open(.manage(id, .agents))
          app.open(.manage(id, .agent("claude-code~work")))
        case "codex":
          app.open(.host(id))
          app.open(.manage(id, .agents))
          app.open(.manage(id, .agent("codex")))
        case "nousage":
          app.open(.host(id))
          app.open(.manage(id, .agents))
          app.open(.manage(id, .agent("opencode")))
        case "wait-rule":
          app.open(.host(id))
          app.open(.manage(id, .agents))
          app.open(.manage(id, .agent("claude-code~work")))
          app.open(.manage(id, .atLimit("claude-code~work")))
        case "swap-rule", "out-rule", "drag-rule":
          app.open(.host(id))
          app.open(.manage(id, .agents))
          app.open(.manage(id, .agent("codex")))
          app.open(.manage(id, .atLimit("codex")))
        case "stop-rule":
          app.open(.host(id))
          app.open(.manage(id, .agents))
          app.open(.manage(id, .agent("opencode")))
          app.open(.manage(id, .atLimit("opencode")))
        case "wait":
          app.open(.session(ref("s-wait")))
        case "wait-all":
          app.open(.session(ref("s-wait-all")))
        case "retry":
          app.open(.session(ref("s-retry")))
        case "stopped":
          app.open(.session(ref("s-stopped")))
        case "reset":
          app.open(.session(ref("s-reset")))
        case "reset-all":
          app.open(.session(ref("s-reset-all")))
        case "older-card":
          app.open(.session(ref("s-older")))
        case "switch":
          app.open(.session(ref("s-switch")))
        case "info":
          app.open(.session(ref("s-info")))
          try? await Task.sleep(for: .milliseconds(900))
          app.host(id)?.session("s-info").infoOpen = true
        default:
          app.open(.host(id))
          app.open(.manage(id, .agents))
        }
      }
    }
  }

  private final class AtLimitGalleryChannel: HostChannel {
    private let state: Mutex<State>
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation

    private struct State {
      var answers: [String: JSONValue]
      var threads: [String: JSONValue]
    }

    init(now: Double, olderHost: Bool, outRule: Bool, page: String) {
      let project = "/Users/alex/Dev/habit-tracker"
      let project2 = "/Users/alex/Dev/relay-node"
      let hour = 3_600_000.0
      let day = 86_400_000.0
      let cal = Calendar.current
      let today1420 =
        cal.date(bySettingHour: 14, minute: 20, second: 0, of: Date(timeIntervalSince1970: now / 1000))?
        .timeIntervalSince1970 ?? (now / 1000 + 3600)
      let reset1420 = today1420 * 1000 > now ? today1420 * 1000 : now + 3.5 * hour
      let reset1304 = now + 2.5 * hour
      let reset1008 = now + 27 * 60_000.0
      let resetThu = now + 3 * day + 2 * hour

      let isZh = Locale.current.language.languageCode?.identifier == "zh"
      let claudeWorkName = isZh ? "Claude Code（公司）" : "Claude Code (Work)"
      let claudeHomeName = isZh ? "Claude Code（个人）" : "Claude Code (Home)"

      let claudeWorkLimits: JSONValue =
        if outRule || page == "wait" || page == "wait-all" || page == "stopped" || page == "older-card"
          || page == "reset-all"
        {
          [
            [
              "window": "seven_day", "label": "Weekly", "usedPercent": 32, "resetsAt": .double(resetThu),
              "state": "ok", "observedAt": .double(now - 60_000),
            ],
            [
              "window": "five_hour", "label": "5-hour", "usedPercent": 100, "resetsAt": .double(reset1420),
              "state": "reached", "observedAt": .double(now - 60_000),
            ],
          ]
        } else {
          [
            [
              "window": "seven_day", "label": "Weekly", "usedPercent": 32, "resetsAt": .double(resetThu),
              "state": "ok", "observedAt": .double(now - 60_000),
            ],
            [
              "window": "five_hour", "label": "5-hour", "usedPercent": 38, "resetsAt": .double(reset1420),
              "state": "ok", "observedAt": .double(now - 60_000),
            ],
          ]
        }

      let codexLimits: JSONValue =
        if page == "reset" || page == "wait-all" || page == "reset-all" {
          [
            [
              "window": "seven_day", "label": "Weekly", "usedPercent": 44, "resetsAt": .double(resetThu),
              "state": "ok", "observedAt": .double(now - 60_000),
            ],
            [
              "window": "five_hour", "label": "5-hour", "usedPercent": 100, "resetsAt": .double(reset1304),
              "state": "reached", "observedAt": .double(now - 60_000),
            ],
          ]
        } else {
          [
            [
              "window": "seven_day", "label": "Weekly", "usedPercent": 44, "resetsAt": .double(resetThu),
              "state": "ok", "observedAt": .double(now - 60_000),
            ],
            [
              "window": "five_hour", "label": "5-hour", "usedPercent": 25, "resetsAt": .double(reset1304),
              "state": "ok", "observedAt": .double(now - 60_000),
            ],
          ]
        }

      let antigravitySignIn: JSONValue = outRule ? "required" : "signed-in"
      let antigravityLimits: JSONValue =
        if outRule || page == "wait-all" {
          []
        } else {
          [
            [
              "window": "five_hour", "label": "5-hour", "usedPercent": 41, "resetsAt": .double(reset1420),
              "state": "ok", "observedAt": .double(now - 60_000),
            ]
          ]
        }

      let codexResets: JSONValue =
        if page == "reset" || page == "reset-all" {
          [
            "count": 2,
            "each": [
              ["id": "r-1", "until": .double(now + 12 * day)],
              ["id": "r-2", "until": nil],
            ],
            "observedAt": .double(now - 60_000),
          ]
        } else {
          .null
        }

      let claudeWorkResets: JSONValue =
        if page == "reset-all" {
          [
            "count": 2,
            "each": [
              ["id": "r-1", "until": .double(now + 12 * day)],
              ["id": "r-2", "until": nil],
            ],
            "observedAt": .double(now - 60_000),
          ]
        } else {
          .null
        }

      let agentsList: JSONValue = [
        [
          "id": "claude-code~work", "name": .string(claudeWorkName), "harnessId": "claude-code",
          "harnessName": "Claude Code", "isDefault": false, "registered": true, "uninstalled": false,
          "hidden": false, "disabled": false, "state": "available", "version": "2.1.353",
          "package": ["installed": true, "isSdk": true], "signIn": "signed-in", "canLogout": true,
          "account": ["kind": "account", "label": "Team", "plan": "Team", "email": "alex@work.example"],
          "limits": claudeWorkLimits, "resets": claudeWorkResets,
        ],
        [
          "id": "claude-code", "name": .string(claudeHomeName), "harnessId": "claude-code",
          "harnessName": "Claude Code", "isDefault": true, "registered": true, "uninstalled": false,
          "hidden": false, "disabled": false, "state": "available", "version": "2.1.353",
          "package": ["installed": true, "isSdk": true], "signIn": "signed-in", "canLogout": true,
          "account": ["kind": "account", "label": "Max", "tier": "5x", "email": "alex@example.com"],
          "limits": [
            [
              "window": "seven_day", "label": "Weekly", "usedPercent": 18, "resetsAt": .double(resetThu),
              "state": "ok", "observedAt": .double(now - 60_000),
            ]
          ],
        ],
        [
          "id": "codex", "name": "Codex", "harnessId": "codex", "harnessName": "Codex",
          "isDefault": true, "registered": true, "uninstalled": false, "hidden": false, "disabled": false,
          "state": "available", "version": "0.98.0", "package": ["installed": true, "isSdk": true],
          "signIn": "signed-in", "canLogout": true,
          "account": ["kind": "account", "label": "ChatGPT Pro", "email": "alex@example.com"],
          "limits": codexLimits, "resets": codexResets,
        ],
        [
          "id": "antigravity", "name": "Google Antigravity", "harnessId": "antigravity",
          "harnessName": "Google Antigravity", "isDefault": true, "registered": true, "uninstalled": false,
          "hidden": false, "disabled": false, "state": "available", "version": "1.14.2",
          "package": ["installed": true, "isSdk": true], "signIn": antigravitySignIn, "canLogout": true,
          "account": outRule
            ? .null : ["kind": "account", "label": "Google AI Pro", "email": "dev@example.com"],
          "limits": antigravityLimits,
        ],
        [
          "id": "opencode", "name": "OpenCode", "harnessId": "opencode", "harnessName": "OpenCode",
          "isDefault": true, "registered": true, "uninstalled": false, "hidden": false, "disabled": false,
          "state": "available", "version": "1.4.2", "package": ["installed": true, "isSdk": true],
          "signIn": "signed-in", "canLogout": false,
          "account": ["kind": "api-key", "label": "API key"],
          "apiKey": ["set": true, "providers": false],
          "limits": [],
          "configDir": ["runs": "/Users/alex/.config/opencode", "created": false],
        ],
        [
          "id": "cursor", "name": "Cursor", "harnessId": "cursor", "harnessName": "Cursor",
          "isDefault": true, "registered": true, "uninstalled": false, "hidden": false, "disabled": false,
          "state": "available", "version": "0.49.1", "package": ["installed": true, "isSdk": true],
          "signIn": "required", "canLogout": false, "limits": [],
        ],
      ]

      let effortOpt: JSONValue = [
        "id": "thought_level", "name": "Reasoning effort", "category": "thought_level", "type": "select",
        "value": "high",
        "choices": [
          ["value": "max", "name": "Max"],
          ["value": "high", "name": "High"],
          ["value": "medium", "name": "Medium"],
          ["value": "low", "name": "Low"],
        ],
      ]
      let modeOpt: JSONValue = [
        "id": "mode", "name": "Permission mode", "category": "mode", "type": "select",
        "value": "acceptEdits",
        "choices": [
          ["value": "plan", "name": isZh ? "仅规划" : "Plan"],
          ["value": "acceptEdits", "name": isZh ? "编辑前询问" : "Ask before edits"],
          ["value": "workspace", "name": isZh ? "工作区访问" : "Workspace"],
        ],
      ]
      let claudeModelOpt: JSONValue = [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "opus-5.6",
        "choices": [
          ["value": "opus-5.6", "name": "Opus 5.6"],
          ["value": "sonnet-5.6", "name": "Sonnet 5.6"],
          ["value": "haiku-5.5", "name": "Haiku 5.5"],
        ],
      ]
      let codexModelOpt: JSONValue = [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "gpt-6.3-astra",
        "choices": [
          ["value": "gpt-6.3-astra", "name": "GPT-6.3 Astra"],
          ["value": "gpt-6.2-sol", "name": "GPT-6.2 Sol"],
        ],
      ]
      let agyModelOpt: JSONValue = [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "gemini-4-neon",
        "choices": [
          ["value": "gemini-4-neon", "name": "Gemini 4 Neon"],
          ["value": "gemini-4-carbon", "name": "Gemini 4 Carbon"],
        ],
      ]
      let openCodeModelOpt: JSONValue = [
        "id": "model", "name": "Model", "category": "model", "type": "select", "value": "deepseek-v4",
        "choices": [["value": "deepseek-v4", "name": "DeepSeek V4"]],
      ]

      let agentOptions: JSONValue = [
        [
          "agentId": "claude-code~work", "config": [claudeModelOpt, effortOpt, modeOpt],
          "remembered": [:], "observedAt": .double(now),
        ],
        [
          "agentId": "claude-code", "config": [claudeModelOpt, effortOpt, modeOpt],
          "remembered": [:], "observedAt": .double(now),
        ],
        [
          "agentId": "codex", "config": [codexModelOpt, effortOpt, modeOpt],
          "remembered": [:], "observedAt": .double(now),
        ],
        [
          "agentId": "antigravity", "config": [agyModelOpt, effortOpt],
          "remembered": [:], "observedAt": .double(now),
        ],
        [
          "agentId": "opencode", "config": [openCodeModelOpt, modeOpt],
          "remembered": [:], "observedAt": .double(now),
        ],
      ]

      let codexSteps: JSONValue =
        if outRule || page == "drag-rule" {
          [
            ["agent": "claude-code~work", "model": "opus-5.6"],
            ["agent": "claude-code", "model": "sonnet-5.6"],
            ["agent": "antigravity", "model": "gemini-4-neon", "effort": "high"],
          ]
        } else {
          [
            ["agent": "claude-code~work", "model": "opus-5.6"],
            ["agent": "antigravity", "model": "gemini-4-neon", "effort": "high"],
          ]
        }

      var settingsObj: [String: JSONValue] = [
        "general": [
          "sessionTitles": true,
          "defaultAgent": "claude-code~work",
          "continueAfterLimit": true,
          "autoSwitchAccountOnLimit": true,
          "lightModel": ["mode": "pinned", "agentId": "claude-code~work", "model": "haiku-5.5"],
        ],
        "agents": [:],
        "addedAgents": [],
        "disabledAgents": [],
        "proxy": ["mode": "environment"],
        "terminal": [:],
        "git": ["backgroundFetch": true],
        "mcp": ["kettu": ["off": []]],
        "startModes": ["claude-code~work": "acceptEdits", "codex": "workspace"],
        "updates": ["automatic": "notify"],
        "usage": ["fromComputer": true],
        "idleSessions": ["release": "custom", "outOfView": 30, "inView": 30, "limit": nil],
        "startedSessions": ["working": 8, "reports": 20, "unarchived": 20],
        "workflow": ["maxWorkingSteps": 4, "customModels": [:]],
        "agentOrder": ["claude-code~work", "claude-code", "codex", "antigravity", "opencode", "cursor"],
        "agentProxies": [:],
        "remote": [
          "enabled": true, "name": "MacBook Pro", "direct": ["enabled": true, "port": 51760, "addresses": []],
          "terminal": true, "relay": true,
        ],
      ]
      if !olderHost {
        settingsObj["atLimit"] = [
          "claude-code~work": ["mode": "wait", "to": []],
          "codex": ["mode": "swap", "to": codexSteps],
          "opencode": ["mode": "stop", "to": []],
        ]
      }

      // Sessions for Home and session screens.
      let tUpgrade = isZh ? "升级构建工具" : "Upgrade the build tools"
      let tPay = isZh ? "重构支付模块" : "Split the payment module"
      let tGrid = isZh ? "每周习惯网格视图" : "Weekly habit grid view"
      let tNotes = isZh ? "整理发布说明" : "Prepare release notes"
      let tStreak = isZh ? "修好零点的连续天数重置" : "Fix midnight streak reset"

      func makeSummary(
        id: String, agentId: String, title: String, branch: String, status: String = "ready",
        home: JSONValue = .null, lastTurn: JSONValue = .null, updatedOffset: Double = 60_000,
        projectPath: String = project
      ) -> JSONValue {
        var obj: [String: JSONValue] = [
          "id": .string(id), "agentId": .string(agentId), "projectPath": .string(projectPath),
          "scratch": false, "title": .string(title), "status": .string(status),
          "attention": "none", "permissionCount": 0,
          "createdAt": .double(now - 3 * hour), "updatedAt": .double(now - updatedOffset),
          "origin": "user", "missing": false, "branch": .string(branch),
          "lastTurn": lastTurn,
        ]
        if home != .null { obj["home"] = home }
        return .object(obj)
      }

      let homeSummaryItems: [JSONValue] = [
        makeSummary(
          id: "s-switch", agentId: "claude-code~work", title: tUpgrade, branch: "chore/build-tools",
          status: "running",
          home: ["agentId": "codex", "model": "gpt-6.3-astra", "effort": "high", "mode": "acceptEdits"],
          updatedOffset: 10_000),
        makeSummary(
          id: "s-wait", agentId: "claude-code~work", title: tPay, branch: "refactor/payment",
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 120_000),
            "continuesAt": .double(reset1420),
            "limit": [
              "window": "five_hour", "label": "5-hour", "account": "Team", "resetsAt": .double(reset1420),
            ],
          ],
          updatedOffset: 120_000),
        makeSummary(
          id: "s-wait-thu", agentId: "claude-code~work", title: tGrid, branch: "feat/grid",
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 300_000),
            "continuesAt": .double(resetThu),
            "limit": [
              "window": "seven_day", "label": "Weekly", "account": "Team", "resetsAt": .double(resetThu),
            ],
          ],
          updatedOffset: 300_000),
        makeSummary(
          id: "s-stopped", agentId: "opencode", title: tNotes, branch: "docs/notes",
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 480_000),
            "continuesAt": nil,
            "limit": [
              "window": "seven_day", "label": "Weekly", "account": "Team", "resetsAt": .double(resetThu),
            ],
          ],
          updatedOffset: 480_000),
        makeSummary(
          id: "s-done", agentId: "codex", title: tStreak, branch: "fix/streak",
          lastTurn: ["reason": "end_turn", "endedAt": .double(now - 2 * hour)],
          updatedOffset: 2 * hour),
        makeSummary(
          id: "s-relay", agentId: "codex", title: "Health endpoint", branch: "main",
          lastTurn: ["reason": "end_turn", "endedAt": .double(now - day)],
          updatedOffset: day, projectPath: project2),
      ]

      let extraSessions: [JSONValue] = [
        makeSummary(
          id: "s-wait-all", agentId: "claude-code~work", title: tUpgrade, branch: "chore/build-tools",
          home: ["agentId": "codex", "model": "gpt-6.3-astra", "effort": "high", "mode": "acceptEdits"],
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 120_000),
            "continuesAt": .double(reset1304), "continuesBy": "codex",
            "limit": [
              "window": "five_hour", "label": "5-hour", "account": "Team", "resetsAt": .double(reset1420),
            ],
          ]),
        makeSummary(
          id: "s-retry", agentId: "opencode", title: tNotes, branch: "docs/notes",
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 120_000),
            "continuesAt": .double(reset1008),
          ]),
        makeSummary(
          id: "s-stopped-claude", agentId: "claude-code~work", title: tPay, branch: "refactor/payment",
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 120_000),
            "continuesAt": nil,
            "limit": [
              "window": "seven_day", "label": "Weekly", "account": "Team", "resetsAt": .double(resetThu),
            ],
          ]),
        makeSummary(
          id: "s-reset", agentId: "codex", title: tUpgrade, branch: "chore/build-tools",
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 120_000),
            "continuesAt": .double(reset1304),
            "limit": [
              "window": "five_hour", "label": "5-hour", "account": "ChatGPT Pro", "resetsAt": .double(reset1304),
            ],
          ]),
        makeSummary(
          id: "s-reset-all", agentId: "claude-code~work", title: tUpgrade, branch: "chore/build-tools",
          home: ["agentId": "codex", "model": "gpt-6.3-astra", "effort": "high", "mode": "acceptEdits"],
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 120_000),
            "continuesAt": .double(reset1304), "continuesBy": "codex",
            "limit": [
              "window": "five_hour", "label": "5-hour", "account": "Team", "resetsAt": .double(reset1420),
            ],
          ]),
        makeSummary(
          id: "s-older", agentId: "claude-code~work", title: tPay, branch: "refactor/payment",
          lastTurn: [
            "reason": "limit", "endedAt": .double(now - 120_000),
            "limit": [
              "window": "five_hour", "label": "5-hour", "account": "Team", "resetsAt": .double(reset1420),
            ],
          ]),
        makeSummary(
          id: "s-info", agentId: "claude-code~work", title: tUpgrade, branch: "chore/build-tools",
          home: ["agentId": "codex", "model": "gpt-6.3-astra", "effort": "high", "mode": "acceptEdits"]),
      ]

      let sessionsList: JSONValue =
        if page == "home" {
          .array(homeSummaryItems)
        } else if page == "stopped" {
          .array(
            [
              makeSummary(
                id: "s-stopped", agentId: "claude-code~work", title: tPay, branch: "refactor/payment",
                lastTurn: [
                  "reason": "limit", "endedAt": .double(now - 120_000),
                  "continuesAt": nil,
                  "limit": [
                    "window": "seven_day", "label": "Weekly", "account": "Team", "resetsAt": .double(resetThu),
                  ],
                ])
            ] + extraSessions)
        } else {
          .array(homeSummaryItems + extraSessions)
        }

      // Build thread snapshots
      let takeoverEntry: JSONValue = [
        "id": "tk-1", "kind": "takeover", "agentId": "claude-code~work", "turns": 12, "omitted": 6,
        "carried":
          "[Turn 1, the user]\nUpgrade the build tools and fix what breaks.\n[Turn 2, Codex]\nUpgraded. Found 14 type errors.",
        "atLimit": [
          "reason": "limit",
          "preSend": false,
          "at": .double(now - 15 * 60_000),
          "fromAgentId": "codex",
          "fromAgentName": "Codex",
          "fromModel": "gpt-6.3-astra",
          "fromModelName": "GPT-6.3 Astra",
          "fromEffort": "high",
          "toModel": "opus-5.6",
          "toModelName": "Opus 5.6",
          "toEffort": "high",
          "fromMode": "acceptEdits",
          "toMode": "acceptEdits",
          "skipped": [
            ["agentId": "antigravity", "agentName": "Google Antigravity", "reason": "signed_out"]
          ],
          "droppedSubagents": 2,
          "crossHarness": true,
        ],
      ]

      func makeThread(
        id: String, agentId: String, title: String, status: String = "ready",
        config: JSONValue, entries: [JSONValue]
      ) -> JSONValue {
        [
          "session": [
            "id": .string(id), "agentId": .string(agentId), "projectPath": .string(project),
            "status": .string(status), "title": .string(title), "config": config, "commands": [],
            "usage": [
              "used": 42_000, "size": 200_000,
              "tokens": ["total": 1_952_000, "input": 120_000, "output": 42_000, "cacheRead": 1_790_000],
            ],
            "createdAt": .double(now - 3 * hour), "updatedAt": .double(now - 60_000),
            "origin": "user", "queue": [], "queuePaused": false,
          ],
          "entries": .array(entries),
          "seq": 10,
          "older": nil,
          "plan": nil,
        ]
      }

      let payEntries: [JSONValue] = [
        [
          "id": "u1", "kind": "user",
          "content": [
            [
              "type": "text",
              "text": .string(
                isZh ? "把支付模块拆成三个包，跑通全部测试" : "Split the payment module into three packages and run all tests"),
            ]
          ],
        ],
        [
          "id": "a1", "kind": "agent", "streaming": false, "attachments": [],
          "markdown": .string(
            isZh
              ? "订单和退款互相引用，先把它们拆开了。\n- 订单包已经独立，单元测试通过。\n- 退款包还差两个接口测试。"
              : "Orders and refunds had a circular import; split them first.\n- Orders package is independent and tests pass.\n- Refunds has two integration tests left."
          ),
        ],
        ["id": "te1", "kind": "turn_end", "stopReason": "end_turn", "durationMs": 400_000],
      ]

      let switchEntries: [JSONValue] = [
        [
          "id": "u1", "kind": "user",
          "content": [
            [
              "type": "text",
              "text": .string(isZh ? "把构建工具升到最新版，报错都修好" : "Upgrade the build tools and fix what breaks"),
            ]
          ],
        ],
        [
          "id": "a1", "kind": "agent", "streaming": false, "attachments": [],
          "markdown": .string(
            isZh ? "已经升级，类型检查报了 14 个错，正在逐个修。" : "Upgraded. The type check found 14 errors; I am fixing them one by one."
          ),
        ],
        takeoverEntry,
        [
          "id": "a2", "kind": "agent", "streaming": false, "attachments": [],
          "markdown": .string(
            isZh ? "类型错误修完了，构建通过，正在跑全部测试。" : "The types are clean and the build passes."),
        ],
      ]

      let retryEntries: [JSONValue] = [
        [
          "id": "u1", "kind": "user",
          "content": [
            ["type": "text", "text": .string(isZh ? "把这一版的改动整理成发布说明" : "Prepare release notes for this version")]
          ],
        ],
        [
          "id": "a1", "kind": "agent", "streaming": false, "attachments": [],
          "markdown": .string(
            isZh ? "先按模块分了组，正在核对每条改动的编号。" : "Grouped changes by module and checking each entry."),
        ],
      ]

      let claudeConfig: JSONValue = [claudeModelOpt, effortOpt, modeOpt]
      let codexConfig: JSONValue = [codexModelOpt, effortOpt, modeOpt]
      let openCodeConfig: JSONValue = [openCodeModelOpt, modeOpt]

      let threads: [String: JSONValue] = [
        "s-wait": makeThread(
          id: "s-wait", agentId: "claude-code~work", title: tPay, config: claudeConfig, entries: payEntries),
        "s-stopped": makeThread(
          id: "s-stopped", agentId: "claude-code~work", title: tPay, config: claudeConfig, entries: payEntries),
        "s-older": makeThread(
          id: "s-older", agentId: "claude-code~work", title: tPay, config: claudeConfig, entries: payEntries),
        "s-wait-all": makeThread(
          id: "s-wait-all", agentId: "claude-code~work", title: tUpgrade, config: claudeConfig, entries: switchEntries),
        "s-reset-all": makeThread(
          id: "s-reset-all", agentId: "claude-code~work", title: tUpgrade, config: claudeConfig, entries: switchEntries),
        "s-reset": makeThread(
          id: "s-reset", agentId: "codex", title: tUpgrade, config: codexConfig, entries: Array(switchEntries.prefix(2))
        ),
        "s-retry": makeThread(
          id: "s-retry", agentId: "opencode", title: tNotes, config: openCodeConfig, entries: retryEntries),
        "s-switch": makeThread(
          id: "s-switch", agentId: "claude-code~work", title: tUpgrade, config: claudeConfig, entries: switchEntries),
        "s-info": makeThread(
          id: "s-info", agentId: "claude-code~work", title: tUpgrade, config: claudeConfig,
          entries: Array(switchEntries.prefix(2))),
      ]

      var answers: [String: JSONValue] = [
        "agents.list": agentsList,
        "agents.options": agentOptions,
        "projects.list": [
          [
            "path": .string(project), "name": "habit-tracker", "missing": false,
            "lastOpenedAt": .double(now), "pinnedAt": nil, "archivedAt": nil, "order": 0,
          ],
          [
            "path": .string(project2), "name": "relay-node", "missing": false,
            "lastOpenedAt": .double(now - day), "pinnedAt": nil, "archivedAt": nil, "order": 1,
          ],
        ],
        "sessions.list": sessionsList,
        "bots.list": ["bots": [], "requests": [], "channels": []],
        "bots.groups": ["groups": [], "members": [:]],
        "tasks.list": [],
        "settings.get": .object(settingsObj),
        "remote.status": [
          "state": "on", "hostName": "MacBook Pro", "systemName": "MacBook Pro",
          "devices": [], "online": [],
          "direct": ["state": "listening", "port": 51760, "addresses": []],
          "relay": ["state": "off"],
        ],
        "host.info": [
          "name": "MacBook Pro", "version": .string(olderHost ? "0.1.32" : "0.2.5"),
          "system": "macOS 26.1 (arm64)", "sharing": false, "updates": false,
          "remoteSwitch": true, "remoteReset": true,
        ],
        "commands.list": [
          "commands": [
            ["name": "review", "description": "Review diff", "origin": "user"],
            ["name": "test", "description": "Run tests", "origin": "user"],
            ["name": "changelog", "description": "Draft notes", "origin": "user"],
            ["name": "ship", "description": "Prepare release", "origin": "user"],
          ], "problems": [],
        ],
        "workflow.getSettings": ["suggest": true, "agents": []],
        "agents.lightAgents": [],
        "sessions.idleRelease": [
          "memory": "plenty", "rule": ["outOfView": 30, "inView": 30, "limit": nil, "now": false], "fallback": [],
        ],
        "sessions.watch": .null,
        "sessions.unwatch": .null,
        "sessions.show": .null,
        "sessions.markRead": .null,
        "sessions.cancelContinue": .null,
        "sessions.planContinue": .null,
        "sessions.retry": .null,
        "agents.refreshAccount": .null,
        "agents.refreshLimits": .null,
      ]
      if page == "claude" || page == "claude-older" || page == "codex" {
        answers["agents.autoCompact"] = ["unit": "window", "all": nil, "models": []]
        answers["agents.claudeSettings"] = ["defaultWindow": nil, "compact": [], "promptCacheTtl": nil]
      }

      self.state = Mutex(State(answers: answers, threads: threads))
      (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      events.yield(.state(.connected))
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      switch method {
      case "settings.update":
        let updated = state.withLock { s -> JSONValue in
          let next = Self.merged(s.answers["settings.get"] ?? [:], params["patch"] ?? [:])
          s.answers["settings.get"] = next
          return next
        }
        events.yield(.event(["type": "settings.changed", "settings": updated]))
        return updated
      case "sessions.open", "sessions.snapshot":
        let sid = params["sessionId"]?.stringValue ?? ""
        if let thread = state.withLock({ $0.threads[sid] }) { return thread }
      case "sessions.cancelContinue":
        let sid = params["sessionId"]?.stringValue ?? ""
        state.withLock { s in
          guard case .array(var list)? = s.answers["sessions.list"] else { return }
          for i in list.indices where list[i]["id"]?.stringValue == sid {
            if case .object(var obj) = list[i], case .object(var turn) = obj["lastTurn"] {
              turn["continuesAt"] = .null
              turn.removeValue(forKey: "continuesBy")
              obj["lastTurn"] = .object(turn)
              list[i] = .object(obj)
            }
          }
          s.answers["sessions.list"] = .array(list)
        }
        return .null
      case "sessions.planContinue":
        let sid = params["sessionId"]?.stringValue ?? ""
        let future = Date.now.timeIntervalSince1970 * 1000 + 3 * 3_600_000.0
        state.withLock { s in
          guard case .array(var list)? = s.answers["sessions.list"] else { return }
          for i in list.indices where list[i]["id"]?.stringValue == sid {
            if case .object(var obj) = list[i], case .object(var turn) = obj["lastTurn"] {
              turn["continuesAt"] = .double(future)
              obj["lastTurn"] = .object(turn)
              list[i] = .object(obj)
            }
          }
          s.answers["sessions.list"] = .array(list)
        }
        return .null
      default:
        break
      }
      if let answer = state.withLock({ $0.answers[method] }) { return answer }
      throw HostRequestError(code: "unknown_method", message: method)
    }

    private static func merged(_ base: JSONValue, _ patch: JSONValue) -> JSONValue {
      guard case .object(var object) = base, case .object(let changes) = patch else { return patch }
      for (key, value) in changes {
        if value == .null {
          object[key] = nil
        } else {
          object[key] = merged(object[key] ?? .null, value)
        }
      }
      return .object(object)
    }
  }
#endif
