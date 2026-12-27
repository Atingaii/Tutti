import Foundation
import Synchronization
import Testing

@testable import KettuKit

// Kettu's plugins as the agent host shapes them (`src/shared/plugins.ts`, `plugin-refs.ts`,
// `thread.ts`) and the requests it validates, with a host before plugins answering as it does.

private final class PluginChannel: HostChannel {
  private let results: [String: JSONValue]
  private let unknown: Set<String>
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:], unknown: Set<String> = []) {
    self.results = results
    self.unknown = unknown
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    if unknown.contains(method) {
      throw HostRequestError(code: "unknown_method", message: "Unknown method \"\(method)\"")
    }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func j(_ value: JSONValue) -> JSONValue { value }

private let contents: JSONValue = [
  "name": "release-kit", "title": "Release kit", "description": "Notes, a checklist and a status bar",
  "version": "1.2.0", "author": "kettu-labs", "homepage": nil, "repository": "https://github.com/KettuAI/plugins",
  "license": "MIT", "titles": ["zh-CN": "发布工具包"], "descriptions": [:], "kettu": ">=0.3.0", "icon": nil,
  "skills": [["name": "changelog", "description": "Write the changelog", "path": "skills/changelog"]],
  "servers": [["name": "linear", "type": "streamable-http", "runs": "https://mcp.linear.app/mcp"]],
  "commands": [["name": "ship", "description": "Run the release checklist", "path": "sh.kettu/commands/ship.md"]],
  "roles": [
    ["name": "reviewer", "title": "Reviewer", "description": "Reads diffs", "path": "sh.kettu/roles/reviewer.md"]
  ],
  "workflows": [], "themes": [], "templates": [],
  "script": ["entry": "dist/plugin.js", "api": 1],
  "permissions": ["tools", "network:api.linear.app", "sessions.content", "prompt.attach"],
  "events": ["session.beforeSend"],
  "settings": [
    ["key": "team", "type": "string", "title": "Team key", "default": "ENG"],
    ["key": "token", "type": "secret", "title": "API token"],
    ["key": "notify", "type": "boolean", "title": "Notify", "default": true],
  ],
  "tools": [["name": "find_issue", "description": "Find a Linear issue", "inputSchema": ["type": "object"]]],
  "views": [["id": "board", "kind": "list", "title": ["en": "Board"], "pane": true]],
  "mentions": [["id": "issues", "title": ["en": "Issues"], "icon": "bug"]],
  "links": [["id": "issue", "patterns": ["https://linear.app/{team}/issue/{key}/**"], "icon": "link"]],
  "hooks": false, "warnings": [],
]

private func installed(extra: JSONObject = [:]) -> JSONValue {
  var object: JSONObject = [
    "id": "p0123456789ab", "source": ["kind": "kettu", "id": "abcdefghij"], "development": false, "enabled": true,
    "installedAt": 1_762_000_000_000, "updatedAt": 1_762_000_100_000, "revision": "1.2.0",
    "origin": "@kettu-labs/release-kit", "contents": contents,
    "kept": ["skills": ["plugin:p0123456789ab:changelog"], "servers": [], "workflows": []],
    "previous": ["version": "1.1.0", "revision": "1.1.0"], "held": nil, "updateError": nil,
  ]
  object.merge(extra) { _, new in new }
  return .object(object)
}

@Suite struct PluginDecoding {
  @Test func readsAnInstalledPluginWithItsSettingsAndState() throws {
    let plugin: InstalledKettuPlugin = try installed(extra: [
      "values": ["team": "ENG", "notify": false], "secretsSet": ["token"], "scriptState": "idle",
    ]).decode()
    #expect(plugin.id == "p0123456789ab" && plugin.enabled && !plugin.development)
    #expect(plugin.source == .kettu(id: "abcdefghij"))
    #expect(plugin.contents.script == .init(entry: "dist/plugin.js", api: 1))
    #expect(plugin.contents.settings.map(\.type) == ["string", "secret", "boolean"])
    #expect(plugin.contents.settings[0].default == "ENG")
    #expect(plugin.setting("notify") == .bool(false) && plugin.setting("team") == .text("ENG"))
    #expect(plugin.setting("token") == nil)
    #expect(plugin.secretIsSet("token") && !plugin.secretIsSet("other"))
    #expect(plugin.scriptState == "idle")
    #expect(plugin.contents.shownTitle(locale: "zh-CN") == "发布工具包")
    #expect(plugin.contents.shownTitle(locale: "fr") == "Release kit")
    #expect(plugin.previous?.version == "1.1.0")
  }

  @Test func readsAPluginFromAHostThatSendsNoSettingsState() throws {
    // The fields a host adds later are missing from an earlier one's answer.
    var bare = contents.objectValue ?? [:]
    for key in ["views", "mentions", "links", "settings", "tools", "events", "warnings", "titles", "descriptions"] {
      bare[key] = nil
    }
    let plugin: InstalledKettuPlugin = try installed(extra: ["contents": .object(bare)]).decode()
    #expect(plugin.values == nil && plugin.secretsSet == nil && plugin.scriptState == nil)
    #expect(plugin.contents.settings.isEmpty && plugin.contents.links.isEmpty && plugin.contents.views.isEmpty)
    #expect(!plugin.secretIsSet("token") && plugin.setting("team") == nil)
  }

  @Test func listsWhatAPackageHoldsAsTags() throws {
    let tags = try contents.decode(as: PluginContents.self).tags
    #expect(tags.map(\.kind) == [.skill, .server, .command, .role, .script])
    #expect(tags[1].name == "linear" && tags[0].name == nil)
    let adds: [MarketPublishEntry.Adds] = try j([
      ["label": "skills", "items": ["a", "b"]], ["label": "servers", "items": ["gh", "x"]],
      ["label": "script", "items": ["tools"]],
    ]).decode()
    let listed = PluginTag.of(adds: adds)
    #expect(listed.map(\.kind) == [.skill, .server, .script])
    #expect(listed[0].count == 2 && listed[1].name == nil)
    #expect(PluginTag.of(adds: nil).isEmpty)
  }

  @Test func ordersPermissionsByRiskAndReadsTheirParts() {
    let listed = PluginPermission.listed([
      "sessions.content", "network:*.linear.app", "tools", "prompt.attach", "future.thing",
    ])
    #expect(
      listed.map(\.raw) == ["network:*.linear.app", "tools", "future.thing", "prompt.attach", "sessions.content"])
    #expect(listed.map(\.risk) == [.normal, .normal, .normal, .caution, .high])
    #expect(listed[0].kind == .network && listed[0].domain == "linear.app" && listed[0].subdomains)
    #expect(listed[2].kind == .other)
    #expect(PluginPermission("requests.answer").risk == .high && PluginPermission("sessions.start").risk == .high)
    #expect(PluginPermission("network:api.linear.app").subdomains == false)
  }

  @Test func readsAPlanAndAHeldUpdate() throws {
    let plan: PluginPlan = try j([
      "token": "11111111-2222-3333-4444-555555555555", "source": ["kind": "github", "url": "https://github.com/a/b"],
      "contents": contents, "replaces": "p0123456789ab", "blocked": "A skill named changelog is kept already.",
    ]).decode()
    #expect(plan.source == .github(url: "https://github.com/a/b") && plan.blocked != nil)
    let held: PluginHeldUpdate = try j([
      "version": "2.0.0", "revision": "2.0.0", "script": true, "permissions": ["sessions.content"],
      "declared": ["tools", "sessions.content"], "foundAt": 1_762_000_200_000,
    ]).decode()
    #expect(held.unchanged == ["tools"])
    let older: PluginHeldUpdate = try j([
      "version": nil, "revision": "abc", "script": false, "permissions": ["tools"], "foundAt": 1,
    ]).decode()
    #expect(older.declared == nil && older.unchanged.isEmpty)
  }

  @Test func encodesSourcesAsTheHostValidatesThem() throws {
    #expect(
      try JSONValue(encoding: PluginSource.github(url: "https://github.com/a/b")) == [
        "kind": "github", "url": "https://github.com/a/b",
      ])
    #expect(try JSONValue(encoding: PluginSource.kettu(id: "abcdefghij")) == ["kind": "kettu", "id": "abcdefghij"])
  }

  @Test func readsMentionAndLinkAnswers() throws {
    let found: PluginMentionResult = try j([
      "ok": true, "items": [["id": "ENG-41", "title": "Fix the login loop", "end": "Open"]], "truncated": true,
    ]).decode()
    guard case .found(let items, let truncated) = found else { Issue.record("not found"); return }
    #expect(items.map(\.id) == ["ENG-41"] && truncated)
    let failed: PluginMentionResult = try j(["ok": false, "error": ["code": "timeout"]]).decode()
    #expect(failed == .failed(PluginViewError(code: "timeout", detail: nil)))
    let card: PluginLinkResult = try j([
      "ok": true,
      "card": [
        "label": "ENG-41", "title": "Fix the login loop", "badges": [["text": "Open", "tone": "success"]],
        "fields": [["label": "Owner", "value": "Mira"]],
      ],
    ]).decode()
    guard case .card(let linked) = card else { Issue.record("no card"); return }
    #expect(
      linked.label == "ENG-41" && linked.badges?.first?.tone == "success" && linked.fields?.first?.value == "Mira")
  }

  @Test func namesWhatAMentionIsWrittenAs() {
    func word(_ id: String, _ title: String, _ word: String? = nil) -> String {
      PluginMention.word(for: PluginMentionItem(id: id, title: title, word: word))
    }
    #expect(word("ENG-41", "Fix the login loop") == "ENG-41")
    #expect(word("x y", "Fix the login loop", "login") == "login")
    #expect(word("two words", "Fix the login loop") == "Fix-the-login-loop")
    #expect(word("???", "!!!") == "item")
    #expect(word(String(repeating: "a", count: 41), "Short title") == "Short-title")
  }

  @Test func namesAPluginsToolAsWords() {
    let name = PluginToolName("release_tools__find_issue")
    #expect(name?.plugin == "Release tools" && name?.tool == "Find issue")
    #expect(PluginToolName("create_artifact") == nil)
    #expect(PluginToolName("Release__find") == nil)
    #expect(PluginToolName("release__1find") == nil)
    #expect(PluginToolName(String(repeating: "a", count: 25) + "__find") == nil)
  }

  @Test func picksTheChoiceARoleSuggests() throws {
    let model: ConfigOption = try j([
      "id": "model", "name": "Model", "category": "model", "type": "select", "value": "opus-4-8",
      "choices": [["value": "opus-4-8", "name": "Opus 4.8"], ["value": "sonnet-5-5", "name": "Sonnet 5.5"]],
    ]).decode()
    #expect(RoleSuggests.choice("sonnet-5-5", in: model) == "sonnet-5-5")
    #expect(RoleSuggests.choice("opus 4.8", in: model) == "opus-4-8")
    #expect(RoleSuggests.choice("Sonnet", in: model) == "sonnet-5-5")
    #expect(RoleSuggests.choice("gpt-5.5", in: model) == nil)
    #expect(RoleSuggests.choice("  ", in: model) == nil && RoleSuggests.choice(nil, in: model) == nil)
    #expect(RoleSuggests.choice("opus", in: nil) == nil)
  }

  @Test func readsASettingsDefault() throws {
    let plugin: InstalledKettuPlugin = try installed().decode()
    let defaults = plugin.contents.settings.map(\.defaultValue)
    #expect(defaults == [.text("ENG"), nil, .bool(true)])
  }

  @Test func matchesLinksAgainstPatterns() throws {
    let pattern = try #require(PluginLinkPattern("https://linear.app/{team}/issue/{key}/**"))
    let hit = pattern.match(URL(string: "https://linear.app/eng/issue/ENG-41/fix-the-login-loop")!)
    #expect(hit == ["team": "eng", "key": "ENG-41"])
    #expect(pattern.match(URL(string: "https://linear.app/eng/issue/ENG-41")!) == ["team": "eng", "key": "ENG-41"])
    #expect(pattern.match(URL(string: "https://linear.app/eng/project/ENG-41")!) == nil)
    #expect(pattern.match(URL(string: "http://linear.app/eng/issue/ENG-41")!) == nil)
    #expect(pattern.match(URL(string: "https://evil.example/eng/issue/ENG-41")!) == nil)
    let wildcard = try #require(PluginLinkPattern("https://*.example.com/docs/*"))
    #expect(wildcard.match(URL(string: "https://a.example.com/docs/x")!) == [:])
    #expect(wildcard.match(URL(string: "https://example.com/docs/x")!) == nil)
    #expect(PluginLinkPattern("http://a.com/x") == nil && PluginLinkPattern("https://a.com/x?q=1") == nil)
    #expect(PluginLinkPattern("https://a.com/**/x") == nil && PluginLinkPattern("https://a.com/{a}/{a}") == nil)
    let decl = PluginLinkDecl(
      id: "issue", patterns: ["not a pattern", "https://linear.app/{team}/issue/{key}"], icon: nil)
    #expect(decl.matches(URL(string: "https://linear.app/eng/issue/ENG-1")!))
  }

  @Test func readsBotChannelsNoticeChannelsToolAgentsAndPluginStates() throws {
    var v2Contents = contents.objectValue ?? [:]
    v2Contents["category"] = "connectors"
    v2Contents["tags"] = ["im", "bots"]
    v2Contents["runtimeTier"] = "tier2"
    v2Contents["actions"] = [
      ["id": "search-issues", "title": ["en": "Search issues", "zh-CN": "搜索任务"], "icon": "search"]
    ]
    v2Contents["channels"] = [
      ["id": "feishu-dm", "title": ["en": "Feishu DM", "zh-CN": "飞书私信"], "icon": "message"]
    ]
    v2Contents["botChannels"] = [
      [
        "id": "feishu",
        "title": ["en": "Feishu", "zh-CN": "飞书"],
        "shortLabel": "FS",
        "description": ["en": "Connect Feishu bots", "zh-CN": "接入飞书机器人"],
        "capabilities": ["direct": true, "group": true, "pairing": true],
      ]
    ]
    v2Contents["settings"] = [
      ["key": "appId", "type": "string", "title": "App ID", "required": true],
      ["key": "appSecret", "type": "secret", "title": "App Secret", "required": true],
    ]
    let needsSetup: InstalledKettuPlugin = try installed(extra: [
      "contents": .object(v2Contents),
      "values": ["appId": "cli_123"],
      "secretsSet": [],
      "channelKinds": ["feishu-dm": ["turnEnded", "permission"]],
      "toolAgents": ["claude-code"],
      "skipped": [["name": "changelog", "from": "kettu"]],
      "status": "Connecting",
    ]).decode()
    #expect(needsSetup.resolvedCategory == "connectors" && needsSetup.resolvedRuntimeTier == "tier2")
    #expect(needsSetup.declaredBotChannels.count == 1)
    #expect(needsSetup.declaredBotChannels.first?.shownTitle(locale: "zh-CN") == "飞书")
    #expect(needsSetup.declaredBotChannels.first?.shortLabel == "FS")
    #expect(needsSetup.declaredBotChannels.first?.capabilities?.direct == true)
    #expect(needsSetup.contents.channels.first?.shownTitle(locale: "zh-CN") == "飞书私信")
    #expect(needsSetup.contents.actions.first?.shownTitle(locale: "zh-CN") == "搜索任务")
    #expect(needsSetup.channelKinds?["feishu-dm"] == ["turnEnded", "permission"])
    #expect(needsSetup.toolAgents == .some(["claude-code"]))
    #expect(needsSetup.skipped?.first?.name == "changelog")
    #expect(needsSetup.missingRequiredSettings.map(\.key) == ["appSecret"])
    #expect(needsSetup.state == .needsSetup)

    let ready: InstalledKettuPlugin = try installed(extra: [
      "contents": .object(v2Contents),
      "values": ["appId": "cli_123"],
      "secretsSet": ["appSecret"],
    ]).decode()
    #expect(ready.state == .ready)

    let failed: InstalledKettuPlugin = try installed(extra: [
      "contents": .object(v2Contents),
      "values": ["appId": "cli_123"],
      "secretsSet": ["appSecret"],
      "scriptState": "crashed",
    ]).decode()
    #expect(failed.state == .error)

    let off: InstalledKettuPlugin = try installed(extra: ["enabled": false]).decode()
    #expect(off.state == .off)

    #expect(PluginPermission("bots.bridge").kind == .botsBridge && PluginPermission("bots.bridge").risk == .high)
    #expect(
      PluginPermission("network.custom").kind == .networkCustom && PluginPermission("network.custom").risk == .high)
    #expect(
      PluginPermission("kettu.connector").kind == .kettuConnector && PluginPermission("kettu.connector").risk == .high)
  }

  @Test func readsMemoryBackendDeclarationAndActiveMemoryLayers() throws {
    var withMemory = contents.objectValue ?? [:]
    withMemory["memoryBackend"] = [
      "id": "mem0",
      "title": ["en": "Mem0 Cloud", "zh-CN": "Mem0 云记忆"],
      "description": ["en": "Hosted semantic memory", "zh-CN": "托管语义记忆"],
      "layers": ["global", "bot"],
      "capabilities": [
        "semanticSearch": true, "write": true, "update": true, "delete": true, "sessionContext": true,
      ],
    ]
    let plugin: InstalledKettuPlugin = try installed(extra: [
      "contents": .object(withMemory),
      "activeMemoryLayers": ["global", "bot"],
    ]).decode()
    let backend = try #require(plugin.contents.memoryBackend)
    #expect(backend.id == "mem0")
    #expect(backend.shownTitle(locale: "zh-CN") == "Mem0 云记忆")
    #expect(backend.shownTitle(locale: "en") == "Mem0 Cloud")
    #expect(backend.shownDescription(locale: "zh-CN") == "托管语义记忆")
    #expect(backend.layers == [.global, .bot])
    #expect(backend.capabilities.semanticSearch && backend.capabilities.write)
    #expect(plugin.activeMemoryLayers == [.global, .bot])

    let legacy: InstalledKettuPlugin = try installed().decode()
    #expect(legacy.contents.memoryBackend == nil)
    #expect(legacy.activeMemoryLayers == nil)
  }
}

@Suite struct PluginThreadShapes {
  @Test func readsAMessageThatStartedWithACommand() throws {
    let entry = ThreadEntry(json: [
      "kind": "user", "id": "u1",
      "content": [
        [
          "type": "text", "text": "/ship the 1.2 train",
          "command": [
            "name": "ship",
            "origin": ["kind": "plugin", "id": "p0123456789ab", "name": "release-kit", "title": "Release kit"],
            "sent": "Run the release checklist for the 1.2 train.",
          ],
        ],
        [
          "type": "ref",
          "ref": [
            "kind": "plugin", "pluginId": "p0123456789ab", "source": "issues", "item": "ENG-41", "word": "ENG-41",
            "name": "Fix the login loop",
          ],
        ],
      ],
      "attached": [
        [
          "pluginId": "p0123456789ab", "plugin": "Release kit",
          "items": [["title": "ENG-41", "text": "Body of the issue"], ["text": "", "failed": "timeout"]],
        ]
      ],
    ])
    guard case .user(let user) = entry else { Issue.record("not a user entry"); return }
    #expect(user.content.plainText == "/ship the 1.2 train")
    let run = try #require(user.content.commandRun)
    #expect(run.name == "ship" && run.sent.hasPrefix("Run the release") && run.origin.qualifier == "release-kit")
    #expect(
      user.content.contains { if case .ref(.plugin(let mention)) = $0 { mention.word == "ENG-41" } else { false } })
    let attached = try #require(user.attached?.first)
    #expect(attached.added.map(\.title) == ["ENG-41"] && attached.missed.first?.failed == "timeout")
  }

  @Test func readsAMessageFromAHostBeforePlugins() throws {
    let entry = ThreadEntry(json: ["kind": "user", "id": "u2", "content": [["type": "text", "text": "hello"]]])
    guard case .user(let user) = entry else { Issue.record("not a user entry"); return }
    #expect(user.content == [.text("hello")] && user.attached == nil && user.content.commandRun == nil)
    // A command part a host sends without a readable run is still the words the user typed.
    let odd = ThreadEntry(json: [
      "kind": "user", "id": "u3", "content": [["type": "text", "text": "/x", "command": ["name": 4]]],
    ])
    guard case .user(let plain) = odd else { Issue.record("not a user entry"); return }
    #expect(plain.content == [.text("/x")])
  }

  @Test func readsAPluginsDenial() {
    let entry = ThreadEntry(json: [
      "kind": "plugin_denial", "id": "d1", "pluginId": "p0123456789ab", "plugin": "Release kit",
      "request": "git push --force", "reason": "Force pushes need you", "after": "a1",
    ])
    guard case .pluginDenial(let denial) = entry else { Issue.record("not a denial"); return }
    #expect(denial.plugin == "Release kit" && denial.request == "git push --force" && denial.after == "a1")
    // One without what it needs is a card that says it is only shown on the host.
    #expect(ThreadEntry(json: ["kind": "plugin_denial", "id": "d2"]) == .unsupported(id: "d2", kind: "plugin_denial"))
  }

  @Test func roundTripsAPluginMention() throws {
    let ref = ContentRef.plugin(
      PluginMentionRef(pluginId: "p0123456789ab", source: "issues", item: "ENG-41", word: "ENG-41", name: "Fix"))
    let json = try JSONValue(encoding: UserContent.ref(ref))
    #expect(json["ref"]?["kind"] == "plugin" && json["ref"]?["pluginId"] == "p0123456789ab")
    #expect(try json.decode(as: UserContent.self) == .ref(ref))
  }

  @Test func listsKettusCommandsBesideTheAgentsAndNamesAClash() throws {
    let commands: [KettuCommand] = try j([
      [
        "name": "ship", "description": "Run the checklist", "inputHint": "<version>",
        "origin": ["kind": "plugin", "id": "p0123456789ab", "name": "release-kit", "title": "Release kit"],
      ],
      ["name": "review", "description": "Mine", "origin": ["kind": "user"]],
      [
        "name": "ship", "description": "Another",
        "origin": ["kind": "plugin", "id": "p1123456789ab", "name": "other", "title": "Other"],
      ],
    ]).decode()
    let agent = [
      SlashCommand(name: "review", description: "The agent's"), SlashCommand(name: "init", description: "Set up"),
    ]
    let merged = agent.merged(withKettu: commands)
    #expect(merged.map(\.name) == ["release-kit:ship", "user:review", "other:ship", "review", "init"])
    #expect(
      merged[1].source == .user
        && merged[0].source == .plugin(id: "p0123456789ab", name: "release-kit", title: "Release kit"))
    #expect(merged[3].source == nil && merged[0].inputHint == "<version>")
    #expect([SlashCommand]().merged(withKettu: [commands[0]]).map(\.name) == ["ship"])
    let sourced: SlashCommand = try j(["name": "btw", "description": "Ask beside", "source": ["kind": "kettu"]])
      .decode()
    #expect(sourced.source == .kettu)
  }

  @Test func readsRolesAndTheirSuggestions() throws {
    let roles: [KettuRole] = try j([
      [
        "ref": "release-kit:reviewer", "title": "Reviewer", "description": "Reads diffs",
        "suggests": ["agent": "codex", "model": "gpt-5.5", "effort": "high"],
        "origin": ["kind": "plugin", "id": "p0123456789ab", "name": "release-kit", "title": "Release kit"],
      ],
      ["ref": "scribe", "title": "Scribe", "description": "", "suggests": [:], "origin": ["kind": "user"]],
    ]).decode()
    #expect(roles[0].suggests == RoleSuggests(agent: "codex", model: "gpt-5.5", effort: "high"))
    #expect(roles[1].suggests.agent == nil && roles[1].origin == .user && roles[0].id == "release-kit:reviewer")
  }
}

@Suite struct PluginRequests {
  @Test func sendsTheParamsTheHostValidates() async throws {
    let channel = PluginChannel([
      "plugins.list": ["plugins": [installed()]],
      "plugins.inspect": [
        "token": "11111111-2222-3333-4444-555555555555", "source": ["kind": "kettu", "id": "abcdefghij"],
        "contents": contents, "replaces": nil, "blocked": nil,
      ],
      "plugins.install": installed(),
      "plugins.setEnabled": installed(extra: ["enabled": false]),
      "plugins.setSetting": installed(),
      "plugins.setSecret": installed(extra: ["secretsSet": ["token"]]),
      "plugins.checkUpdates": ["plugins": [installed()]],
      "plugins.refs": ["plugins": []],
      "plugins.mentionSearch": ["ok": true, "items": []],
      "commands.list": ["commands": []],
      "roles.list": ["roles": []],
    ])
    let client = HostClient(channel: channel)
    #expect(try await client.plugins().map(\.id) == ["p0123456789ab"])
    let plan = try await client.inspectPlugin(.kettu(id: "abcdefghij"))
    _ = try await client.installPlugin(token: plan.token)
    try await client.discardPlugin(token: plan.token)
    try await client.uninstallPlugin(id: "p0123456789ab")
    #expect(try await client.setPluginEnabled(id: "p0123456789ab", enabled: false).enabled == false)
    _ = try await client.setPluginSetting(id: "p0123456789ab", key: "notify", value: .bool(true))
    _ = try await client.setPluginSecret(id: "p0123456789ab", key: "token", value: "lin_api_x")
    _ = try await client.setPluginSecret(id: "p0123456789ab", key: "token", value: nil)
    _ = try await client.checkPluginUpdates()
    _ = try await client.checkPluginUpdates(id: "p0123456789ab")
    _ = try await client.pluginRefs()
    _ = try await client.searchMentions(pluginId: "p0123456789ab", source: "issues", query: "login")
    _ = try await client.kettuCommands()
    _ = try await client.kettuRoles()
    let asked = channel.requests
    #expect(
      asked.map(\.method) == [
        "plugins.list", "plugins.inspect", "plugins.install", "plugins.discard", "plugins.uninstall",
        "plugins.setEnabled", "plugins.setSetting", "plugins.setSecret", "plugins.setSecret", "plugins.checkUpdates",
        "plugins.checkUpdates", "plugins.refs", "plugins.mentionSearch", "commands.list", "roles.list",
      ])
    #expect(asked[1].params == ["source": ["kind": "kettu", "id": "abcdefghij"]])
    #expect(asked[2].params == ["token": "11111111-2222-3333-4444-555555555555"])
    #expect(asked[5].params == ["pluginId": "p0123456789ab", "enabled": false])
    #expect(asked[6].params == ["pluginId": "p0123456789ab", "key": "notify", "value": true])
    #expect(asked[7].params == ["pluginId": "p0123456789ab", "key": "token", "value": "lin_api_x"])
    #expect(asked[8].params == ["pluginId": "p0123456789ab", "key": "token", "value": nil])
    #expect(asked[9].params == [:] && asked[10].params == ["pluginId": "p0123456789ab"])
    #expect(asked[12].params == ["pluginId": "p0123456789ab", "source": "issues", "query": "login"])
  }

  @Test func sendsChannelKindsToolAgentsAndReloadRequests() async throws {
    let channel = PluginChannel([
      "plugins.setChannelKinds": installed(extra: ["channelKinds": ["feishu-dm": ["turnEnded"]]]),
      "plugins.setToolAgents": installed(extra: ["toolAgents": ["claude-code"]]),
      "plugins.reload": installed(),
    ])
    let client = HostClient(channel: channel)
    let updatedChannel = try await client.setPluginChannelKinds(
      id: "p0123456789ab", channel: "feishu-dm", kinds: [PluginNoticeKind.turnEnded.rawValue])
    #expect(updatedChannel.channelKinds?["feishu-dm"] == ["turnEnded"])
    let updatedAgents = try await client.setPluginToolAgents(id: "p0123456789ab", agents: .some(["claude-code"]))
    #expect(updatedAgents.toolAgents == .some(["claude-code"]))
    _ = try await client.reloadPlugin(id: "p0123456789ab")
    let asked = channel.requests
    #expect(asked.map(\.method) == ["plugins.setChannelKinds", "plugins.setToolAgents", "plugins.reload"])
    #expect(asked[0].params == ["pluginId": "p0123456789ab", "channel": "feishu-dm", "kinds": ["turnEnded"]])
    #expect(asked[1].params == ["pluginId": "p0123456789ab", "agents": ["claude-code"]])
    #expect(asked[2].params == ["pluginId": "p0123456789ab"])
  }

  @Test func saysSoWhenTheHostIsBeforePlugins() async throws {
    let channel = PluginChannel(unknown: ["plugins.list", "plugins.inspect", "commands.list", "plugins.discard"])
    let client = HostClient(channel: channel)
    for call in [
      { _ = try await client.plugins() },
      { _ = try await client.inspectPlugin(.github(url: "https://github.com/a/b")) },
      { _ = try await client.kettuCommands() }, { try await client.discardPlugin(token: "t") },
    ] as [() async throws -> Void] {
      do {
        try await call()
        Issue.record("an unknown method went through")
      } catch let error as HostRequestError {
        #expect(error.unknownMethod && error.message == PluginsUnavailable.message && !error.message.isEmpty)
      }
    }
  }

  @Test func startsASessionAsARole() async throws {
    let channel = PluginChannel([
      "sessions.create": ["id": "s1", "agentId": "claude-code", "title": nil, "status": "idle"]
    ])
    _ = try? await HostClient(channel: channel).createSession(
      agentId: "claude-code", projectPath: "/p", prompt: nil, role: "release-kit:reviewer")
    let params = try #require(channel.requests.first?.params)
    #expect(params["role"] == "release-kit:reviewer" && params["agentId"] == "claude-code")
    _ = try? await HostClient(channel: channel).createSession(agentId: "claude-code", projectPath: "/p", prompt: nil)
    #expect(channel.requests.last?.params["role"] == nil)
  }

  @Test func readsAgentsOwnPlugins() throws {
    let own: AgentOwnPlugins = try j([
      "plugins": [
        [
          "id": "code-review@claude-plugins-official", "harness": "claude-code", "agentId": "claude-code",
          "version": nil, "scope": "user", "enabled": true, "projectPath": nil,
        ]
      ],
      "errors": [["agentId": "codex", "message": "not signed in"]],
    ]).decode()
    #expect(own.plugins.first?.name == "code-review" && own.errors.first?.agentId == "codex")
  }

  @Test func decodesLocalizedPluginSettingsInSplitAndInlineObjectForms() throws {
    // 1. Split format emitted by agent-host (`title` + `titles`, `description` + `descriptions`).
    let splitSetting: PluginSetting = try j([
      "key": "mode",
      "type": "select",
      "title": "Sync mode",
      "titles": ["en": "Sync mode", "zh-CN": "同步模式"],
      "description": "How often to sync",
      "descriptions": ["en": "How often to sync", "zh-CN": "同步频率"],
      "options": [
        ["value": "auto", "title": "Automatic", "titles": ["en": "Automatic", "zh-CN": "自动"]],
        ["value": "manual", "title": "Manual", "titles": ["en": "Manual", "zh-CN": "手动"]],
      ],
    ]).decode()
    #expect(splitSetting.shownTitle(locale: "zh-Hans-CN") == "同步模式")
    #expect(splitSetting.shownTitle(locale: "en-US") == "Sync mode")
    #expect(splitSetting.shownDescription(locale: "zh-CN") == "同步频率")
    #expect(splitSetting.options?.first?.shownTitle(locale: "zh-Hans") == "自动")

    // 2. Inline localized map format (`title: Record<string, string>`, `description: Record<string, string>`).
    let inlineSetting: PluginSetting = try j([
      "key": "channel",
      "type": "select",
      "title": ["en": "Delivery channel", "zh-CN": "投递渠道"],
      "description": ["en": "Select where alerts go", "zh-CN": "选择提醒去向"],
      "options": [
        ["value": "dm", "title": ["en": "Direct message", "zh-CN": "私聊"]],
        ["value": "group", "title": ["en": "Group chat", "zh-CN": "群聊"]],
      ],
    ]).decode()
    #expect(inlineSetting.title == "Delivery channel")
    #expect(inlineSetting.shownTitle(locale: "zh-CN") == "投递渠道")
    #expect(inlineSetting.shownTitle(locale: "en") == "Delivery channel")
    #expect(inlineSetting.shownDescription(locale: "zh-Hans-CN") == "选择提醒去向")
    #expect(inlineSetting.shownDescription(locale: "en-US") == "Select where alerts go")
    #expect(inlineSetting.options?[0].shownTitle(locale: "zh-CN") == "私聊")
    #expect(inlineSetting.options?[1].shownTitle(locale: "en-US") == "Group chat")
  }
}
