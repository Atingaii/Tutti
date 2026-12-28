#if DEBUG
  import Foundation
  import KettuKit
  import Synchronization

  /// A computer's agents, model providers, SSH servers, roles, memory and permissions on fixtures that
  /// answer to what is changed on them, for states a test host cannot make. A Debug build launched with
  /// `-KettuGallery agents` opens the agents; `-KettuGalleryPage` opens another page by its name, such as
  /// ssh, provider or roles. None of it is in a Release build.
  enum AgentsGallery {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "KettuGallery") == "agents" }
    private static var page: String { UserDefaults.standard.string(forKey: "KettuGalleryPage") ?? "agents" }

    @MainActor static func hosts() -> [HostModel] {
      let bots = BotsGallery.hosts().first?.client.channel
      let more = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(fixture.utf8))) ?? [:]
      return [
        HostModel(
          info: HostInfo(
            id: "gallery-macbook", name: "MacBook Pro", kind: .laptop, system: "macOS 26.1", version: "0.2.4"),
          channel: AgentsGalleryChannel(bots: bots, base: ComputersGallery.answers(), more: more))
      ]
    }

    @MainActor static func stage(_ app: AppModel) {
      let id = "gallery-macbook"
      let pages: [HostPage] =
        switch page {
        case "agent": [.agents, .agent("claude-code")]
        case "agent-work": [.agents, .agent("claude-code~work")]
        case "agent-signin": [.agents, .agent("gemini")]
        case "agent-key": [.agents, .agent("deepseek")]
        case "add-agent": [.agents, .addAgent]
        case "providers", "provider": [.providers]
        case "harnesses": [.harnesses]
        case "harness": [.harnesses, .harness("claude-code")]
        case "roles": [.roles]
        case "memory": [.memory]
        case "ssh": [.sshServers]
        case "permissions": [.permissions]
        case "devtools": [.developerTools]
        default: [.agents]
        }
      app.open(.host(id))
      for page in pages { app.open(.manage(id, page)) }
    }
  }

  private final class AgentsGalleryChannel: HostChannel {
    private let bots: (any HostChannel)?
    private let answers: Mutex<[String: JSONValue]>
    private let stream: AsyncStream<ChannelMessage>
    private let events: AsyncStream<ChannelMessage>.Continuation

    init(bots: (any HostChannel)?, base: [String: JSONValue], more: [String: JSONValue]) {
      self.bots = bots
      var answers = base
      for (method, answer) in more {
        // A `+` adds to the base answer's object in place of taking its place.
        if method.hasPrefix("+") {
          let name = String(method.dropFirst())
          answers[name] = Self.merged(answers[name] ?? [:], answer)
        } else {
          answers[method] = answer
        }
      }
      let since = (Date.now.timeIntervalSince1970 * 1000 - written).rounded()
      self.answers = Mutex(answers.mapValues { Self.moved($0, by: since) })
      (stream, events) = AsyncStream.makeStream(of: ChannelMessage.self)
      events.yield(.state(.connected))
    }

    func messages() -> AsyncStream<ChannelMessage> { stream }

    func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
      if method.hasPrefix("bots."), let bots { return try await bots.request(method, params) }
      if ["ssh.probeServers", "providers.test", "providers.syncModels", "providers.refreshBalance"].contains(method) {
        try await Task.sleep(for: .milliseconds(700))
      }
      // `-KettuGalleryRefuses codex` has one agent turn every change to its providers away, and a method's
      // name every request of it.
      let refuses = UserDefaults.standard.string(forKey: "KettuGalleryRefuses")
      if method == refuses { throw HostRequestError(code: "refused", message: "The computer is busy") }
      let id = params["providerId"]?.stringValue ?? params["id"]?.stringValue
      switch method {
      case "settings.update":
        return change("settings.get") { Self.merged($0, params["patch"] ?? [:]) }
      case "providers.update":
        return edit("providers.list", id) { Self.merged($0, params["patch"] ?? [:]) }
      case "providers.setKey":
        let end = String((params["apiKey"]?.stringValue ?? "").suffix(4))
        return edit("providers.list", id) { Self.merged($0, ["key": ["set": true, "last4": .string(end)]]) }
      case "providers.clearKey":
        return edit("providers.list", id) { Self.merged($0, ["key": ["set": false, "last4": .null]]) }
      case "providers.remove":
        drop("providers.list", [id].compactMap { $0 })
        return .null
      case "providers.get":
        return item("providers.list", id) ?? .null
      case "providers.create":
        let made = Self.merged(
          params, ["id": "added", "key": ["set": true, "last4": "9c1e"], "status": ["state": "unknown"]])
        _ = change("providers.list") { .array(Self.list($0) + [made]) }
        return made
      case "agentProviders.setSelected", "agentProviders.disconnect":
        try await Task.sleep(for: .milliseconds(400))
        let agent = params["agentId"]?.stringValue ?? ""
        if agent == refuses { throw HostRequestError(code: "refused", message: "The agent is busy") }
        return change("agentProviders.listAll") { all in
          let before = Self.list(all[agent]?["bindings"])
          let after =
            method == "agentProviders.setSelected"
            ? Self.list(params["selections"]) : before.filter { $0["providerId"]?.stringValue != id }
          return Self.merged(all, .object([agent: ["bindings": .array(after)]]))
        }[agent] ?? .null
      case "ssh.probeServers":
        let asked = Self.list(params["serverIds"]).compactMap(\.stringValue)
        return .array(
          Self.list(answers.withLock { $0["sshVault.get"]?["servers"] }).compactMap { server in
            guard let id = server["id"]?.stringValue, asked.contains(id) else { return nil }
            let check = server["lastCheck"]
            let status = check?["status"]?.stringValue
            var answer: JSONValue = [
              "serverId": .string(id), "alias": server["alias"] ?? "", "host": server["host"] ?? "",
              "port": server["port"] ?? 22, "username": server["username"] ?? "",
              "status": status == "ready" ? "verified" : status == "host_key_changed" ? "mismatch" : "unreachable",
            ]
            if let latency = check?["latencyMs"] { answer = Self.merged(answer, ["latencyMs": latency]) }
            if let new = check?["offeredKey"], let old = check?["expectedKey"] {
              answer = Self.merged(
                answer,
                [
                  "algorithm": new["algorithm"] ?? "", "fingerprint": new["fingerprint"] ?? "",
                  "expectedAlgorithm": old["algorithm"] ?? "", "expectedFingerprint": old["fingerprint"] ?? "",
                ])
            }
            return answer
          })
      case "sshVault.setEnabled":
        return change("sshVault.get") { Self.merged($0, ["enabled": params["enabled"] ?? true]) }
      case "sshVault.trustHostKeys":
        let ids = Self.list(params["entries"]).compactMap { $0["serverId"]?.stringValue }
        return change("sshVault.get") { vault in
          let servers = Self.list(vault["servers"]).map { server in
            guard let id = server["id"]?.stringValue, ids.contains(id) else { return server }
            return Self.merged(
              server, ["lastCheck": ["status": "ready", "checkedAt": 1_795_362_000_000, "latencyMs": 21]])
          }
          return Self.merged(vault, ["servers": .array(servers)])
        }
      case "sshVault.deleteServers":
        let ids = Self.list(params["ids"]).compactMap(\.stringValue)
        return change("sshVault.get") { vault in
          let servers = Self.list(vault["servers"]).filter { !ids.contains($0["id"]?.stringValue ?? "") }
          return Self.merged(vault, ["servers": .array(servers)])
        }
      case "roles.list":
        return answers.withLock { $0["roles.listEditable"] ?? ["roles": []] }
      case "roles.save":
        return .null
      case "memory.setEnabled", "memory.setBotEnabled":
        let key = method == "memory.setEnabled" ? "enabled" : "botEnabled"
        _ = change("memory.overview") { Self.merged($0, .object([key: params["enabled"] ?? true])) }
        return .null
      case "agents.check", "agents.refreshAccount", "agents.refreshLimits", "agents.checkUpdates", "ssh.revokeLease":
        return .null
      default:
        break
      }
      if let answer = answers.withLock({ $0[method] }) { return answer }
      throw HostRequestError(code: "unknown_method", message: method)
    }

    // MARK: Changing an answer

    /// The fixtures' times, which were written at one moment, as if that were now.
    private static func moved(_ value: JSONValue, by since: Double) -> JSONValue {
      switch value {
      case .array(let items): .array(items.map { moved($0, by: since) })
      case .object(let object): .object(object.mapValues { moved($0, by: since) })
      case .double(let number) where number > 1.7e12 && number < 1.9e12: .double(number + since)
      case .int(let number) where number > 1_700_000_000_000 && number < 1_900_000_000_000: .int(number + Int(since))
      default: value
      }
    }

    private static func list(_ value: JSONValue?) -> [JSONValue] {
      if case .array(let items)? = value { return items }
      return []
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

    private func change(_ method: String, _ edit: (JSONValue) -> JSONValue) -> JSONValue {
      answers.withLock { answers in
        let next = edit(answers[method] ?? [:])
        answers[method] = next
        return next
      }
    }

    private func item(_ method: String, _ id: String?) -> JSONValue? {
      answers.withLock { Self.list($0[method]).first { $0["id"]?.stringValue == id } }
    }

    private func edit(_ method: String, _ id: String?, _ edit: (JSONValue) -> JSONValue) -> JSONValue {
      _ = change(method) { value in
        .array(Self.list(value).map { $0["id"]?.stringValue == id ? edit($0) : $0 })
      }
      return item(method, id) ?? .null
    }

    private func drop(_ method: String, _ ids: [String]) {
      _ = change(method) { value in
        .array(Self.list(value).filter { !ids.contains($0["id"]?.stringValue ?? "") })
      }
    }
  }

  /// The moment the fixtures' times are written from.
  nonisolated private let written = 1_795_362_000_000.0

  // Fixed values, example names and addresses.
  private let fixture = #"""
    {
      "+settings.get": {
        "general": {"sessionTitles": true, "defaultAgent": "claude-code", "continueAfterLimit": true, "autoSwitchAccountOnLimit": false,
          "strictPermissions": false, "agentPasswords": false},
        "agentOrder": ["claude-code", "codex", "deepseek", "gemini"],
        "agentProxies": {}, "startedSessions": {"working": 4, "reports": 20, "unarchived": 20},
        "computerUse": {"enabled": true, "pauseOnUse": true,
          "allowedApps": [{"id": "com.apple.finder", "name": "Finder"}, {"id": "com.apple.Notes", "name": "Notes"},
            {"id": "com.example.sketch", "name": "Sketch"}]},
        "git": {"backgroundFetch": true, "newSessionWorkspace": "local", "autoFixMaxFailures": 3},
        "workflow": {"maxWorkingSteps": 4, "customModels": {"claude-code": ["claude-opus-4-1-20250805"]}}
      },
      "+host.info": {"computerUse": true},
      "computer.status": {"driver": true, "accessibility": "granted", "screenRecording": "granted",
        "fullDiskAccess": "denied"},
      "git.tools": {"git": {"found": true, "version": "2.50.1"},
        "gh": {"state": "ready", "version": "2.86.0", "account": "sam"}},
      "agentProviders.listAll": {
        "claude-code": {"bindings": [{"providerId": "deepseek", "protocol": "anthropic"}], "defaultSelection": null}},
      "providers.presets": {"sequence": 1, "updatedAt": "2026-11-20", "pricesAsOf": "2026-11-20", "source": "bundled", "presets": [
        {"id": "deepseek", "name": "DeepSeek", "icon": "deepseek", "category": "official", "authKind": "bearer",
          "keyUrl": "https://platform.deepseek.com/api_keys",
          "endpoints": {"anthropic": "https://api.deepseek.com/anthropic", "chat": "https://api.deepseek.com/v1"},
          "models": [{"id": "deepseek-chat", "name": "DeepSeek V3.2"}, {"id": "deepseek-reasoner", "name": "DeepSeek R1"}]},
        {"id": "openrouter", "name": "OpenRouter", "icon": "openrouter", "category": "aggregator", "authKind": "bearer",
          "endpoints": {"chat": "https://openrouter.ai/api/v1"}, "models": []},
        {"id": "moonshot", "name": "Moonshot", "icon": "moonshot", "category": "official", "authKind": "bearer",
          "endpoints": {"chat": "https://api.moonshot.cn/v1"}, "models": []},
        {"id": "ollama", "name": "Ollama", "icon": "ollama", "category": "local", "authKind": "none",
          "endpoints": {"chat": "http://127.0.0.1:11434/v1"}, "models": []}]},
      "providers.discover": [],
      "providers.list": [
        {"id": "deepseek", "name": "DeepSeek", "icon": "deepseek", "kind": "preset", "presetId": "deepseek",
          "followPresetUpdates": true, "authKind": "bearer", "currency": "CNY",
          "endpoints": {"anthropic": "https://api.deepseek.com/anthropic", "chat": "https://api.deepseek.com/v1"},
          "key": {"set": true, "last4": "8f2a"}, "balanceSpec": {"reader": "deepseek"},
          "balance": {"total": 82.4, "currency": "CNY", "fetchedAt": 1795361880000},
          "status": {"state": "connected", "checkedAt": 1795361880000, "latencyMs": 800},
          "models": [
            {"id": "deepseek-chat", "name": "DeepSeek V3.2", "contextWindow": 128000, "enabled": true, "source": "preset",
              "recommended": true, "price": {"currency": "CNY", "input": 2, "output": 3}},
            {"id": "deepseek-reasoner", "name": "DeepSeek R1", "contextWindow": 128000, "enabled": true,
              "source": "preset", "price": {"currency": "CNY", "input": 4, "output": 16}},
            {"id": "deepseek-coder", "name": "DeepSeek Coder", "contextWindow": 64000, "enabled": false,
              "source": "synced"}]},
        {"id": "deepseek-2", "name": "DeepSeek · Work", "icon": "deepseek", "kind": "preset", "presetId": "deepseek",
          "authKind": "bearer", "endpoints": {"chat": "https://api.deepseek.com/v1"},
          "key": {"set": true, "last4": "41c0"}, "balance": {"total": 310.12, "currency": "CNY", "fetchedAt": 0},
          "status": {"state": "connected", "checkedAt": 1795361880000, "latencyMs": 640},
          "models": [{"id": "deepseek-chat", "name": "DeepSeek V3.2", "enabled": true, "source": "preset"}]},
        {"id": "openrouter", "name": "OpenRouter", "icon": "openrouter", "kind": "preset", "presetId": "openrouter",
          "authKind": "bearer", "endpoints": {"chat": "https://openrouter.ai/api/v1"},
          "key": {"set": true, "last4": "77de"},
          "status": {"state": "auth_error", "checkedAt": 1795361880000, "error": "The key was refused"},
          "models": [{"id": "qwen/qwen3-coder", "enabled": true, "source": "synced"}]},
        {"id": "ollama", "name": "Ollama", "icon": "ollama", "kind": "local", "isLocal": true, "authKind": "none",
          "endpoints": {"chat": "http://127.0.0.1:11434/v1"}, "key": {"set": false},
          "status": {"state": "unreachable", "checkedAt": 1795361880000},
          "models": [{"id": "llama3.3", "enabled": true, "source": "synced"}]}],
      "providers.test": {"outcome": "ok", "latencyMs": 640, "probe": "models"},
      "providers.syncModels": {"added": [], "removed": [], "updated": []},
      "providers.refreshBalance": {"total": 82.4, "currency": "CNY", "fetchedAt": 1795361880000},
      "roles.listEditable": {"occupiedSlugs": ["reviewer", "translator"], "roles": [
        {"ref": "reviewer", "slug": "reviewer", "title": "Reviewer", "description": "Reads a change and says what breaks",
          "suggests": {"agent": "codex", "effort": "high"}, "needs": {"skills": ["code-review"], "mcp": []},
          "body": "Read the whole change first.\nSay what breaks, then what is unclear.\nNever edit a file.",
          "origin": {"kind": "user"}},
        {"ref": "translator", "slug": "translator", "title": "Translator", "description": "Keeps terms as the app says them",
          "suggests": {}, "needs": {"skills": [], "mcp": []}, "body": "Translate the text you are given.",
          "origin": {"kind": "user"}},
        {"ref": "docs:writer", "slug": "writer", "title": "Docs writer", "description": "Writes guides from the code",
          "suggests": {"agent": "claude-code"}, "needs": {"skills": [], "mcp": ["github"]}, "body": "Write the guide.",
          "origin": {"kind": "plugin", "id": "docs", "name": "docs", "title": "Docs kit"}}]},
      "commands.list": {"commands": [], "problems": []},
      "+memory.overview": {"botEnabled": true, "importable": 30},
      "memory.importScan": {"sources": [
        {"agentId": "claude-code", "agentName": "Claude Code", "project": "/Users/me/Dev/habit-tracker",
          "projectName": "habit-tracker", "entries": [
            {"key": "a1", "title": "Tests run with pnpm", "description": "pnpm test:unit, never npm", "aboutUser": false},
            {"key": "a2", "title": "Prefers short replies", "description": "One paragraph, then the diff", "aboutUser": true}]},
        {"agentId": "codex", "agentName": "Codex", "project": "/Users/me/Dev/notes-api", "projectName": "notes-api",
          "entries": [
            {"key": "b1", "title": "The API is versioned in the path", "description": "/v1 stays until March",
              "aboutUser": false}]}]},
      "ssh.listLeases": [
        {"id": "l1", "sessionId": "b49e9849-de05-4b5a-a636-cbaaba2c2417", "agentName": "Claude Code",
          "serverIds": ["s1"], "serverAliases": ["api-staging"], "tier": "standard", "level": "exec",
          "createdAt": 1795361000000, "expiresAt": 1998361000000, "approvedByDevice": "Sam's iPhone"}],
      "ssh.leases": [],
      "ssh.listForwards": [
        {"id": "f1", "sessionId": "b49e9849-de05-4b5a-a636-cbaaba2c2417", "serverId": "s1", "serverAlias": "api-staging",
          "remoteHost": "127.0.0.1", "remotePort": 5432, "localHost": "127.0.0.1", "localPort": 15432,
          "previewUrl": "", "createdAt": 1795361000000}],
      "ssh.probeServers": [
        {"serverId": "s1", "alias": "api-staging", "host": "10.0.8.20", "port": 22, "username": "deploy",
          "status": "verified", "latencyMs": 12}],
      "sshVault.discoverConfig": {"state": "ok", "candidates": [
        {"alias": "web-1", "host": "10.0.8.41", "port": 22, "username": "deploy"},
        {"alias": "web-2", "host": "10.0.8.42", "port": 22, "username": "deploy", "jumpAlias": "bastion"},
        {"alias": "bastion", "host": "bastion.example.com", "port": 2222, "username": "ops"},
        {"alias": "api-staging", "host": "10.0.8.20", "port": 22, "username": "deploy", "alreadyAdded": true},
        {"alias": "github.com", "host": "github.com", "port": 22, "username": "git", "gitOnly": true}]},
      "sshVault.importServers": {"imported": [{"id": "n1"}], "skipped": []},
      "sshVault.exportAudit": "timestamp,agent,action\n",
      "sshVault.queryAudit": [
        {"id": "r1", "timestamp": 1795361600000, "agentName": "Claude Code", "sessionId": "b49e9849-de05-4b5a-a636-cbaaba2c2417",
          "action": "exec", "servers": ["api-staging"], "command": "systemctl status habits-api",
          "summary": "systemctl status habits-api", "exitCodes": {"api-staging": 0}, "ok": true},
        {"id": "r2", "timestamp": 1795361300000, "agentName": "Claude Code", "action": "grant", "servers": ["api-staging"],
          "summary": "Run commands for 1 hour", "approvedByDevice": "Sam's iPhone", "ok": true},
        {"id": "r3", "timestamp": 1795275300000, "agentName": "Codex", "action": "exec", "servers": ["db-replica"],
          "command": "psql -c 'select count(*) from streaks'", "summary": "psql -c 'select count(*) from streaks'",
          "exitCodes": {"db-replica": 1}, "ok": false},
        {"id": "r4", "timestamp": 1795274300000, "agentName": "Codex", "action": "blocked", "servers": ["api-prod"],
          "command": "rm -rf /var/lib/habits", "summary": "rm -rf /var/lib/habits", "ok": false},
        {"id": "r5", "timestamp": 1795273300000, "agentName": "Codex", "action": "read_file", "servers": ["db-replica"],
          "path": "/etc/postgresql/postgresql.conf", "summary": "/etc/postgresql/postgresql.conf", "ok": true}],
      "sshVault.get": {"enabled": true, "plainTextSecrets": false,
        "credentials": [
          {"id": "c1", "name": "Deploy key", "authType": "managed_key", "keyAlgorithm": "ed25519",
            "keyFingerprint": "SHA256:uV2m8QdXw0sLr5nTk9YcBf", "updatedAt": 1795100000000},
          {"id": "c2", "name": "Ops password", "authType": "managed_password", "updatedAt": 1795100000000}],
        "servers": [
          {"id": "s1", "alias": "api-staging", "host": "10.0.8.20", "port": 22, "username": "deploy", "tier": "standard",
            "credentialId": "c1", "groups": ["staging"], "note": "Docker compose in /srv/habits",
            "hostKey": {"algorithm": "ssh-ed25519", "fingerprint": "SHA256:uV2m8QdXw0sLr5nTk9YcBfE1aH3jK6pR8tV0wX2yZ4", "verifiedAt": 1793660000000},
            "lastCheck": {"status": "ready", "checkedAt": 1795361880000, "latencyMs": 12}},
          {"id": "s2", "alias": "api-prod", "host": "api.example.com", "port": 22, "username": "deploy",
            "tier": "production", "credentialId": "c1", "groups": ["prod"],
            "hostKey": {"algorithm": "ssh-ed25519", "fingerprint": "SHA256:uV2m8QdXw0sLr5nTk9YcBfE1aH3jK6pR8tV0wX2yZ4", "verifiedAt": 1793660000000},
            "lastCheck": {"status": "host_key_changed", "checkedAt": 1795361880000,
              "offeredKey": {"algorithm": "ssh-ed25519", "fingerprint": "SHA256:9kQx0vTn4sYt2mPzL7bWc1D5fG8hJ0kM3nQ6rS9uV2x"},
              "expectedKey": {"algorithm": "ssh-ed25519", "fingerprint": "SHA256:uV2m8QdXw0sLr5nTk9YcBfE1aH3jK6pR8tV0wX2yZ4"}}},
          {"id": "s3", "alias": "db-replica", "host": "10.0.8.31", "port": 22, "username": "ops", "tier": "production",
            "credentialId": "c2", "jumpServerId": "s1", "groups": ["prod"],
            "lastCheck": {"status": "ready", "checkedAt": 1795361880000, "latencyMs": 31}},
          {"id": "s4", "alias": "relay-tokyo", "host": "tokyo.example.com", "port": 2222, "username": "root",
            "tier": "production", "credentialId": "c1", "groups": ["relay"],
            "lastCheck": {"status": "ready", "checkedAt": 1795361880000, "latencyMs": 48}},
          {"id": "s5", "alias": "old-nas", "host": "192.168.1.40", "port": 22, "username": "sam", "tier": "standard",
            "groups": [], "lastCheck": {"status": "unreachable", "checkedAt": 1795361880000, "error": "Timed out"}}]}
    }
    """#
#endif
