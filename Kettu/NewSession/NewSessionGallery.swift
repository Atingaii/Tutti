#if DEBUG
  import Foundation
  import KettuKit

  /// New session on made-up computers, in a Debug build launched with `-KettuGallery new`: two
  /// online, one busy, and one away, with agents of every kind the picker draws, models with their
  /// efforts, roles, commands and workflows. `new-one` has a single computer, `new-off` one that is
  /// away, `new-none` one without an agent and `new-many` five, three of them Macs, with many projects.
  /// On `new-provider` a provider serves Claude Code's models, and what the computer last saw of the
  /// model's effort is out of date; on `new-waiting` the agent has not started yet, and its own
  /// levels lack the highest the provider's model offers. `new-models` has models of one name from
  /// several sources: a gateway with several upstreams, two providers of one name, a gateway in the
  /// agent's own settings and an agent signed in to several providers; `new-models-down` has the
  /// gateway not running.
  enum NewSessionGallery {
    private static var page: String? { UserDefaults.standard.string(forKey: "KettuGallery") }
    static var isOn: Bool {
      [
        "new", "new-one", "new-off", "new-none", "new-many", "new-provider", "new-waiting", "new-models",
        "new-models-down",
      ].contains(page ?? "")
    }

    fileprivate static var waits: Bool { page == "new-waiting" }
    private static var showsSources: Bool { page?.hasPrefix("new-models") == true }

    @MainActor static func stage(_ app: AppModel) {
      app.account.showGallery(YouGallery.account(), clients: YouGallery.clients(.now))
      app.startNewSession(NewSessionTarget(hostId: page == "new-none" ? "gallery-box" : nil))
    }

    @MainActor static func hosts() -> [HostModel] {
      let now = Date.now.timeIntervalSince1970 * 1000
      var answers = ComputersGallery.answers()
      answers["agents.list"] = .array(agents(answers["agents.list"], now: now))
      answers["agents.options"] = .array(options)
      answers["sessions.list"] = .array(sessions(now))
      answers["projects.list"] = projects(["habit-tracker", "kettu-ios", "habits-web"], now)
      answers["roles.list"] = ["roles": roles]
      answers["roles.listEditable"] = ["occupiedSlugs": [], "roles": []]
      answers["commands.list"] = ["commands": []]
      if page == "new-provider" || page == "new-waiting" { answers.merge(provider) { $1 } }
      if showsSources { answers.merge(sources) { $1 } }
      let flows = MarketplaceGallery.hosts().first?.client.channel
      let mac = HostModel(
        info: HostInfo(id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS", version: "0.2.4"),
        channel: NewSessionChannel(
          answers: answers, cpu: 34, memory: (24.5, "plenty"), away: page == "new-off", workflows: flows))
      if showsSources || ["new-one", "new-off", "new-provider", "new-waiting"].contains(page) { return [mac] }
      if page == "new-many" { return many(answers, now) }
      var box = answers
      box["sessions.list"] = []
      box["projects.list"] = projects(["kettu-cloud", "relay-node", "website"], now)
      if page == "new-none" {
        box["agents.list"] = .array(missing(answers["agents.list"]))
        box["agents.options"] = []
      }
      let server = HostModel(
        info: HostInfo(id: "gallery-box", name: "build-box", kind: .server, system: "Linux", version: "0.2.4"),
        channel: NewSessionChannel(answers: box, cpu: 91, memory: (29.5, "tight")))
      let studio = HostModel(
        info: HostInfo(id: "gallery-studio", name: "Studio PC", kind: .desktop, system: "Windows", version: "0.2.3"),
        channel: NewSessionChannel(answers: box, cpu: 0, memory: (0, "plenty"), away: true))
      return [mac, server, studio]
    }

    /// Several Macs, whose marks are the same, one computer short of memory and one away.
    @MainActor private static func many(_ base: [String: JSONValue], _ now: Double) -> [HostModel] {
      func host(
        _ id: String, _ name: String, _ kind: HostInfo.Kind, _ system: String, _ names: [String], cpu: Double,
        memory: (Double, String), away: Bool = false
      ) -> HostModel {
        var answers = base
        answers["projects.list"] = projects(names, now)
        if id != "gallery-macbook" { answers["sessions.list"] = [] }
        return HostModel(
          info: HostInfo(id: id, name: name, kind: kind, system: system, version: "0.2.4"),
          channel: NewSessionChannel(answers: answers, cpu: cpu, memory: memory, away: away))
      }
      return [
        host(
          "gallery-macbook", "MacBook Pro", .laptop, "macOS",
          [
            "habit-tracker", "kettu-ios", "habits-web", "notes-sync", "resume", "recipes", "photo-sorter",
            "weather-widget", "budget", "reading-list", "garden-plan", "music-tools",
          ], cpu: 24, memory: (13.7, "plenty")),
        host(
          "gallery-mini", "Mac mini", .desktop, "macOS", ["kettu-ios", "habit-tracker", "website"], cpu: 21,
          memory: (18, "plenty")),
        host(
          "gallery-studio-mac", "Samuel’s Mac Studio in the upstairs office", .desktop, "macOS", [], cpu: 6,
          memory: (6, "plenty")),
        host(
          "gallery-box", "build-box", .server, "Linux", ["kettu-cloud", "relay-node", "website"], cpu: 91,
          memory: (33.5, "tight")),
        host(
          "gallery-studio", "Studio PC", .desktop, "Windows", ["website"], cpu: 0, memory: (0, "plenty"), away: true),
      ]
    }

    private static func projects(_ names: [String], _ now: Double) -> JSONValue {
      .array(
        names.enumerated().map { index, name in
          let path = "/Users/me/Dev/\(name)"
          return [
            "path": .string(path), "name": .string(name), "missing": false,
            "lastOpenedAt": .double(now - Double(index) * 3_600_000), "pinnedAt": nil, "order": nil,
            "repositories": [["path": .string(path), "name": .string(name), "source": "root", "git": true]],
          ]
        })
    }

    private static func sessions(_ now: Double) -> [JSONValue] {
      func session(
        _ id: String, _ title: String, _ agent: String, _ project: String, minutes: Double, _ more: JSONObject
      )
        -> JSONValue
      {
        let at = now - minutes * 60_000
        var summary: JSONObject = [
          "id": .string(id), "agentId": .string(agent), "projectPath": .string("/Users/me/Dev/\(project)"),
          "scratch": false, "title": .string(title), "status": "closed", "attention": "none", "permissionCount": 0,
          "createdAt": .double(at), "updatedAt": .double(at), "parentId": nil, "origin": "user", "bot": nil,
          "routine": nil, "task": nil, "description": nil, "missing": false, "branch": nil, "pr": nil, "prs": [],
          "cache": nil, "model": nil, "pinnedAt": nil, "archivedAt": nil, "acpSessionId": nil, "plan": nil,
          "turnStartedAt": nil, "activity": nil, "phase": nil, "lastTurn": nil,
        ]
        summary.merge(more) { $1 }
        return .object(summary)
      }
      return [
        session(
          "n-streak", "Fix midnight streak reset", "claude-code", "habit-tracker", minutes: 2,
          ["status": "awaiting_permission", "attention": "permission", "permissionCount": 1]),
        session(
          "n-json", "JSON flag for habits report", "claude-code", "habit-tracker", minutes: 4, ["status": "running"]),
        session(
          "n-grid", "Weekly habit grid view", "codex", "habits-web", minutes: 9,
          [
            "attention": "unread",
            "pr": ["number": 208, "state": "open", "url": "https://github.com/acme/app/pull/208"],
          ]),
      ]
    }

    // MARK: Agents

    private static func agents(_ base: JSONValue?, now: Double) -> [JSONValue] {
      guard case .array(let all)? = base else { return [] }
      func find(_ id: String) -> JSONObject? {
        for case .object(let agent) in all where agent["id"]?.stringValue == id { return agent }
        return nil
      }
      let week: JSONValue = [
        "window": "seven_day", "label": "Weekly", "usedPercent": 72, "resetsAt": .double(now + 2.4 * 86_400_000),
        "state": "ok", "observedAt": .double(now),
      ]
      var claude = find("claude-code") ?? [:]
      claude["account"] = ["kind": "account", "label": "Claude Max", "tier": "5x", "email": "sam@example.com"]
      claude["limits"] = [week]
      claude["color"] = "violet"
      var codex = find("codex") ?? [:]
      codex["color"] = "blue"
      codex["account"] = ["kind": "account", "label": "ChatGPT Pro", "tier": nil, "email": "sam@example.com"]
      var gemini = find("gemini") ?? [:]
      gemini["signIn"] = "required"
      gemini["authMethods"] = [["id": "google", "name": "Sign in with Google", "type": "agent"]]
      var opencode = find("opencode") ?? [:]
      opencode["hidden"] = false
      if showsSources { opencode["disabled"] = false }
      var gateway = claude
      gateway["id"] = "claude-code~gateway"
      gateway["name"] = "Claude Code 2"
      gateway["account"] = ["kind": "gateway", "label": "Custom model gateway"]
      gateway["limits"] = []
      gateway["color"] = "green"
      let agents = showsSources ? [claude, gateway, codex, opencode] : [claude, codex, gemini, opencode]
      return agents.filter { !$0.isEmpty }.map(JSONValue.object)
    }

    /// The main agents on a computer that has none yet: Claude Code's program is there.
    private static func missing(_ base: JSONValue?) -> [JSONValue] {
      guard case .array(let all)? = base else { return [] }
      let pi = ComputersGallery.answers()["agents.list"].flatMap { list -> JSONValue? in
        guard case .array(let known) = list else { return nil }
        return known.first { $0["id"]?.stringValue == "pi" }
      }
      return (all + [pi].compactMap(\.self)).compactMap { value in
        guard case .object(var agent) = value, let id = agent["id"]?.stringValue, id != "gemini" else { return nil }
        agent["registered"] = false
        agent["account"] = nil
        agent["limits"] = []
        if id != "claude-code" {
          agent["state"] = "not-installed"
          agent["cli"] = nil
        }
        return .object(agent)
      }
    }

    private static let efforts: JSONValue = [
      ["value": "low", "name": "Low"], ["value": "medium", "name": "Medium"], ["value": "high", "name": "High"],
      ["value": "xhigh", "name": "Extra high"], ["value": "max", "name": "Max"],
    ]

    private static var claudeConfig: JSONValue {
      let models: [(String, String, String, String?)] = [
        ("claude-fable-5-2", "Fable 5.2", "For your toughest challenges", nil),
        ("claude-opus-5-6", "Opus 5.6", "For complex work and everyday tasks", nil),
        ("claude-sonnet-5-6", "Sonnet 5.6", "Most efficient for simpler tasks", nil),
        ("claude-haiku-5-5", "Haiku 5.5", "Fastest for quick answers", nil),
        ("claude-fable-5-1", "Fable 5.1", "For your toughest challenges", nil),
        ("claude-opus-5-5", "Opus 5.5", "The previous Opus", "Older models"),
        ("claude-opus-5-1", "Opus 5.1", "Two versions back", "Older models"),
        ("claude-sonnet-5-5", "Sonnet 5.5", "The previous Sonnet", "Older models"),
        ("claude-haiku-5-1", "Haiku 5.1", "The previous Haiku", "Older models"),
      ]
      return [
        [
          "id": "mode", "name": "Mode", "category": "mode", "type": "select", "value": "default",
          "choices": [
            ["value": "default", "name": "Ask before edits"], ["value": "acceptEdits", "name": "Accept edits"],
            ["value": "plan", "name": "Plan only"], ["value": "auto", "name": "Auto"],
            ["value": "bypassPermissions", "name": "Full access"],
          ],
        ],
        [
          "id": "model", "name": "Model", "category": "model", "type": "select", "value": "claude-fable-5-2",
          "choices": .array(
            models.map {
              [
                "value": .string($0.0), "name": .string($0.1), "description": .string($0.2),
                "group": $0.3.map(JSONValue.string) ?? .null,
              ]
            }),
        ],
        [
          "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "high",
          "choices": waits ? [["value": "low", "name": "Low"], ["value": "high", "name": "High"]] : efforts,
        ],
        ["id": "__ultracode", "name": "Ultracode", "category": "model_config", "type": "boolean", "value": false],
      ]
    }

    private static var codexConfig: JSONValue {
      [
        [
          "id": "mode", "name": "Mode", "category": "mode", "type": "select", "value": "read-only",
          "choices": [
            ["value": "read-only", "name": "Read only"], ["value": "auto", "name": "Auto"],
            ["value": "full-access", "name": "Full access"],
          ],
        ],
        [
          "id": "model", "name": "Model", "category": "model", "type": "select", "value": "gpt-5.6-sol",
          "choices": [
            ["value": "gpt-5.6-sol", "name": "GPT-5.6 Sol", "description": "The most capable"],
            ["value": "gpt-5.6-terra", "name": "GPT-5.6 Terra", "description": "Balanced for everyday work"],
            ["value": "gpt-5.6-luna", "name": "GPT-5.6 Luna", "description": "Fast and light"],
            ["value": "gpt-5.5", "name": "GPT-5.5", "description": "The previous version"],
          ],
        ],
        [
          "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "medium",
          "choices": efforts,
        ],
        [
          "id": "service-tier", "name": "Speed", "category": "model_config", "type": "select", "value": "standard",
          "choices": [["value": "standard", "name": "Standard"], ["value": "fast", "name": "Fast"]],
        ],
      ]
    }

    /// Claude Code with its models replaced by those of a gateway in its own settings.
    private static var gatewayConfig: JSONValue {
      withModels(
        [
          ("opencode/deepseek-v4.1-flash[1m]", "DeepSeek V4.1 Flash · opencode"),
          ("workbuddy/deepseek-v4.1-flash[1m]", "DeepSeek V4.1 Flash · workbuddy"),
          ("workbuddy/minimax-m4", "MiniMax-M4 · workbuddy"), ("opencode/glm-5.4", "GLM-5.4 · opencode"),
          ("qoder/qwen-4-max", "Qwen 4 Max · qoder"), ("qoder/kimi-k3", "Kimi K3 · qoder"),
          ("opencode/kimi-k3", "Kimi K3 · opencode"),
        ].map { ["value": .string($0.0), "name": .string($0.1), "description": "via magpie"] })
    }

    /// An agent signed in to several providers of its own.
    private static var opencodeConfig: JSONValue {
      withModels(
        [
          ("openrouter/anthropic/claude-opus-5.6", "Claude Opus 5.6", "OpenRouter"),
          ("openrouter/deepseek/deepseek-v4.1-flash", "DeepSeek V4.1 Flash", "OpenRouter"),
          ("openrouter/z-ai/glm-5.4", "GLM-5.4", "OpenRouter"),
          ("deepseek/deepseek-v4.1-flash", "DeepSeek V4.1 Flash", "DeepSeek"),
          ("deepseek/deepseek-v4.1-pro", "DeepSeek V4.1 Pro", "DeepSeek"),
          ("opencode/grok-5", "Grok 5", "OpenCode Zen"),
          ("opencode/gpt-6.2-sol", "GPT-6.2 Sol", "OpenCode Zen"),
        ].map { ["value": .string($0.0), "name": .string($0.1), "group": .string($0.2)] })
    }

    private static func withModels(_ models: [JSONValue]) -> JSONValue {
      guard case .array(let config) = claudeConfig else { return claudeConfig }
      return .array(
        config.map { option in
          guard case .object(var fields) = option, fields["id"]?.stringValue == "model" else { return option }
          fields["value"] = models.first?["value"]
          fields["choices"] = .array(models)
          return .object(fields)
        })
    }

    private static func config(of agent: String) -> JSONValue {
      switch agent {
      case "codex": codexConfig
      case "claude-code~gateway": gatewayConfig
      case "opencode" where showsSources: opencodeConfig
      default: page == "new-provider" ? servedConfig : claudeConfig
      }
    }

    private static var options: [JSONValue] {
      let own = [("claude-code", claudeConfig), ("codex", codexConfig)]
      let more = [("claude-code~gateway", gatewayConfig), ("opencode", opencodeConfig)]
      return (showsSources ? own + more : own).map { id, config in
        [
          "agentId": .string(id), "config": config, "levels": page == "new-provider" ? ["opus": servedEffort] : [:],
          "remembered": [:], "defaults": [:], "observedAt": 1_795_351_008_484,
        ]
      }
    }

    /// The levels of the provider's model, at the one it was last seen at.
    private static let servedEffort: JSONValue = [
      "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "max",
      "choices": [
        ["value": "low", "name": "Low"], ["value": "high", "name": "High"], ["value": "max", "name": "Max"],
      ],
    ]

    /// What Claude Code answers while a provider serves its models: a model it does not list.
    private static var servedConfig: JSONValue {
      guard case .array(let config) = claudeConfig else { return claudeConfig }
      return .array(
        config.map { option in
          guard case .object(var fields) = option else { return option }
          switch fields["id"]?.stringValue {
          case "effort": return servedEffort
          case "model": fields["value"] = "opus"
          default: break
          }
          return .object(fields)
        })
    }

    private static let provider: [String: JSONValue] = [
      "providers.list": [
        [
          "id": "gateway", "name": "Gateway", "kind": "custom", "authKind": "bearer",
          "endpoints": ["anthropic": "https://gateway.example.com/anthropic"],
          "key": ["set": true, "last4": "8f2a"], "status": ["state": "connected", "checkedAt": 1_795_351_008_484],
          "models": [
            [
              "id": "auto/deepseek-v4.1-flash", "name": "DeepSeek V4.1 Flash", "contextWindow": 1_000_000,
              "enabled": true, "source": "synced", "reasoning": true,
              "reasoningLevels": ["none", "low", "high", "max"],
            ],
            [
              "id": "auto/gpt-6.2-sol", "name": "GPT-6.2 Sol", "contextWindow": 922_000, "enabled": true,
              "source": "synced", "reasoning": true, "reasoningLevels": ["low", "medium", "high", "xhigh", "max"],
            ],
          ],
        ]
      ],
      "agentProviders.listAll": [
        "claude-code": [
          "bindings": [["providerId": "gateway", "protocol": "anthropic"]], "officialDisabled": true,
          "defaultSelection": ["kind": "provider", "providerId": "gateway", "model": "auto/deepseek-v4.1-flash"],
        ]
      ],
    ]

    private static var sources: [String: JSONValue] {
      func provider(_ id: String, _ name: String, _ endpoints: JSONValue, _ models: [(String, String, Int)])
        -> JSONValue
      {
        let down = id == "magpie" && page == "new-models-down"
        return [
          "id": .string(id), "name": .string(name), "kind": "custom", "authKind": "bearer", "endpoints": endpoints,
          "key": ["set": true, "last4": "8f2a"],
          "status": ["state": down ? "unreachable" : "connected", "checkedAt": 1_795_351_008_484],
          "models": .array(
            models.map {
              [
                "id": .string($0.0), "name": .string($0.1), "contextWindow": .double(Double($0.2)), "enabled": true,
                "source": "synced", "reasoning": true, "reasoningLevels": ["low", "medium", "high", "max"],
              ]
            }),
        ]
      }
      return [
        "providers.list": [
          provider(
            "magpie", "Magpie", ["anthropic": "http://127.0.0.1:8317"],
            [
              ("opencode/deepseek-v4.1-flash", "DeepSeek V4.1 Flash", 1_000_000),
              ("workbuddy/deepseek-v4.1-flash", "DeepSeek V4.1 Flash", 1_000_000),
              ("workbuddy/minimax-m4", "MiniMax-M4", 512_000), ("opencode/glm-5.4", "GLM-5.4", 256_000),
              ("qoder/qwen-4-max", "Qwen 4 Max", 256_000), ("qoder/kimi-k3", "Kimi K3", 256_000),
              ("opencode/kimi-k3", "Kimi K3", 256_000),
            ]),
          provider(
            "deepseek", "DeepSeek", ["anthropic": "https://api.deepseek.com/anthropic"],
            [
              ("deepseek-v4.1-flash", "DeepSeek V4.1 Flash", 1_000_000),
              ("deepseek-v4.1-pro", "DeepSeek V4.1 Pro", 1_000_000),
            ]),
          provider(
            "proxy-1", "Proxy", ["responses": "https://a.example.com/v1"],
            [("gpt-6.2-sol", "GPT-6.2 Sol", 922_000), ("gpt-6.2-luna", "GPT-6.2 Luna", 922_000)]),
          provider(
            "proxy-2", "Proxy", ["responses": "https://b.example.com/v1"], [("gpt-6.2-sol", "GPT-6.2 Sol", 922_000)]),
        ],
        "agentProviders.listAll": [
          "claude-code": [
            "bindings": [["providerId": "magpie"], ["providerId": "deepseek"]],
            "defaultSelection": ["kind": "provider", "providerId": "magpie", "model": "opencode/deepseek-v4.1-flash"],
          ],
          "codex": [
            "bindings": [["providerId": "proxy-1"], ["providerId": "proxy-2"]],
            "defaultSelection": ["kind": "provider", "providerId": "proxy-2", "model": "gpt-6.2-sol"],
          ],
        ],
      ]
    }

    private static let roles: JSONValue = [
      [
        "ref": "reviewer", "title": "Reviewer", "description": "Reads diffs and finds what breaks",
        "suggests": ["agent": "claude-code", "model": "Opus 5.6", "effort": "high"], "origin": ["kind": "user"],
      ],
      [
        "ref": "release-manager", "title": "Release manager", "description": "Runs the release checklist",
        "suggests": ["agent": "codex"], "origin": ["kind": "user"],
      ],
      [
        "ref": "scribe", "title": "Scribe", "description": "Keeps the notes", "suggests": [:],
        "origin": ["kind": "user"],
      ],
    ]

    fileprivate static func prepared(_ agent: String, project: JSONValue) -> JSONValue {
      let now = Date.now.timeIntervalSince1970 * 1000
      return [
        "id": .string("prepared-\(agent)"), "agentId": .string(agent), "projectPath": project, "scratch": false,
        "title": nil, "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": .double(now),
        "updatedAt": .double(now), "origin": "user", "missing": false,
        "prepared": [
          "config": config(of: agent),
          "openedAt": .double(now),
          "commands": [
            ["name": "review", "description": "Review the current changes"],
            ["name": "research", "description": "Look something up in depth", "source": ["kind": "kettu"]],
            ["name": "release-notes", "description": "Draft the release notes", "source": ["kind": "user"]],
            ["name": "compact", "description": "Summarize the conversation"],
            ["name": "init", "description": "Write the project's guide"],
          ],
        ],
      ]
    }
  }

  /// One made-up computer: fixed answers, its load, a clean Git repository on `main` for every
  /// project, and another gallery's workflows.
  private final class NewSessionChannel: HostChannel {
    private let answers: [String: JSONValue]
    private let cpu: Double
    private let memory: (Double, String)
    private let workflows: (any HostChannel)?
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation
    @MainActor private var prepared: JSONValue?

    init(
      answers: [String: JSONValue], cpu: Double, memory: (Double, String), away: Bool = false,
      workflows: (any HostChannel)? = nil
    ) {
      self.answers = answers
      self.cpu = cpu
      self.memory = memory
      self.workflows = workflows
      (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      events.yield(.features([HostLoadProtocol.feature]))
      events.yield(.state(.connected))
      if away {
        // It keeps the lists it sent before it dropped.
        Task { [events] in
          try? await Task.sleep(for: .seconds(1.5))
          events.yield(.state(.hostOffline(since: Date(timeIntervalSinceNow: -8.5 * 3600))))
        }
      }
    }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      switch method {
      case "host.load.watch":
        let gigabyte = 1_073_741_824.0
        return [
          "load": [
            "at": .double(Date.now.timeIntervalSince1970 * 1000), "cpu": ["percent": .double(cpu), "cores": 12],
            "memory": [
              "used": .double(memory.0 * gigabyte), "total": .double(36 * gigabyte), "state": .string(memory.1),
            ],
          ]
        ]
      case "sessions.prepare":
        if await NewSessionGallery.waits { try await Task.sleep(for: .seconds(600)) }
        return await prepare(params)
      case "sessions.setConfigOption":
        // The event with the value comes after the answer, as it can on the relay.
        Task {
          try? await Task.sleep(for: .seconds(0.4))
          guard let id = params["optionId"]?.stringValue, let value = params["value"] else { return }
          await set([id: value])
          if let summary = await prepared { events.yield(.event(["type": "session.summary", "summary": summary])) }
        }
        return .null
      case "git.status":
        guard let path = params["projectPath"], path != .null else { break }
        return [
          "projectPath": path, "repo": ["root": path, "gitDir": path],
          "head": ["branch": "main", "oid": "3f2a9c1a9b8f7e6d5c4b3a291807f6e5d4c3b2a1", "detached": false],
          "upstream": nil, "base": nil,
          "changes": ["staged": 0, "unstaged": 2, "untracked": 0, "conflicted": 0, "insertions": 9, "deletions": 1],
          "operation": nil, "commits": [], "remote": nil, "defaultBranch": "main", "push": nil, "lastFetchedAt": nil,
          "updatedAt": .double(Date.now.timeIntervalSince1970 * 1000), "stale": false,
        ]
      case "git.branches":
        let now = Date.now.timeIntervalSince1970 * 1000
        func branch(_ name: String, hours: Double) -> JSONValue {
          [
            "name": .string(name), "oid": "3f2a9c1a9b8f7e6d5c4b3a291807f6e5d4c3b2a1",
            "committedAt": .double(now - hours * 3_600_000),
          ]
        }
        return [
          "current": "main",
          "branches": [
            branch("main", hours: 2), branch("fix/streak-reset", hours: 5), branch("feat/report-json", hours: 30),
          ],
          "remoteBranches": [branch("origin/main", hours: 2), branch("origin/release/1.4", hours: 200)],
        ]
      case "projects.worktreeSettings":
        return ["branchTemplate": "kettu/{slug}", "copy": [], "setup": nil, "waitForSetup": true]
      default: break
      }
      if let answer = answers[method] { return answer }
      if method.hasPrefix("workflows."), let workflows { return try await workflows.request(method, params) }
      if method == "sessions.discard" { return .null }
      throw HostRequestError(code: "unknown_method", message: method)
    }

    @MainActor private func prepare(_ params: JSONValue) -> JSONValue {
      prepared = NewSessionGallery.prepared(
        params["agentId"]?.stringValue ?? "claude-code", project: params["projectPath"] ?? .null)
      if case .object(let options)? = params["options"] { set(options) }
      return prepared ?? .null
    }

    @MainActor private func set(_ values: JSONObject) {
      guard case .object(var summary)? = prepared, case .object(var info)? = summary["prepared"],
        case .array(let config)? = info["config"]
      else { return }
      info["config"] = .array(
        config.map { option in
          guard case .object(var fields) = option, let id = fields["id"]?.stringValue, let value = values[id]
          else { return option }
          fields["value"] = value
          return .object(fields)
        })
      summary["prepared"] = .object(info)
      prepared = .object(summary)
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }
  }
#endif
