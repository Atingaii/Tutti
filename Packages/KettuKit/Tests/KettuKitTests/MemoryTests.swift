import Foundation
import Synchronization
import Testing

@testable import KettuKit

// Settings › Memory's calls as the agent host reads them (`src/shared/agent-host.ts`) and their
// results as `src/shared/memory.ts` shapes them.

/// Answers each request with the result given for its method, and keeps what was asked.
private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let agentEntry: JSONValue = [
  "id": "report-tests-need-a-fresh-database", "title": "Report tests need a fresh database",
  "description": "Reset habits_test before pnpm test:report; the shared one drifts",
  "body": "Run `pnpm db:reset --test` first.\n\n- Then `pnpm test:report`.", "createdAt": 1_763_100_000_000,
  "updatedAt": 1_763_200_000_000, "source": ["agentId": "claude-code", "sessionId": "s_01"],
]

private let userEntry: JSONValue = [
  "id": "reply-in-simplified-chinese", "title": "Reply in Simplified Chinese",
  "description": "Chat replies are Chinese; code stays English", "body": "", "createdAt": 1_763_000_000_000,
  "updatedAt": 1_763_000_000_500, "source": ["agentId": nil, "sessionId": nil],
]

private let overview: JSONValue = [
  "enabled": true, "global": [userEntry],
  "projects": [
    ["path": "/Users/a/code/habit-tracker", "name": "habit-tracker", "count": 24],
    ["path": "/Users/a/code/dotfiles", "name": "dotfiles", "count": 0],
  ],
  "importable": 75,
]

private let scan: JSONValue = [
  "sources": [
    [
      "agentId": "claude-code", "agentName": "Claude Code", "project": "/Users/a/code/habit-tracker",
      "projectName": "habit-tracker",
      "entries": [
        ["key": "k1", "title": "Prefers small pull requests", "description": "One concern per PR", "aboutUser": true],
        ["key": "k2", "title": "Seed data lives in fixtures", "description": "", "aboutUser": false],
      ],
    ],
    [
      "agentId": "claude-code~work", "agentName": "Work", "project": "/Users/a/code/dotfiles",
      "projectName": "dotfiles",
      "entries": [["key": "k3", "title": "Uses Neovim", "description": "Opens files with nvim", "aboutUser": true]],
    ],
  ]
]

@Suite struct MemoryDecoding {
  @Test func readsTheOverviewWithItsEntriesAndProjects() throws {
    let read: MemoryOverview = try overview.decode()
    #expect(read.enabled)
    #expect(read.importable == 75)
    #expect(read.projects.map(\.name) == ["habit-tracker", "dotfiles"])
    #expect(read.projects.first?.count == 24)
    let entry = try #require(read.global.first)
    #expect(entry.id == "reply-in-simplified-chinese")
    #expect(entry.body.isEmpty)
    #expect(entry.source.agentId == nil && entry.source.sessionId == nil)
    #expect(!entry.changedSinceWritten)
  }

  @Test func readsWhoWroteAnEntryAndWhetherItChangedSince() throws {
    let entry: MemoryEntry = try agentEntry.decode()
    #expect(entry.source == MemorySource(agentId: "claude-code", sessionId: "s_01"))
    #expect(entry.createdAt == 1_763_100_000_000)
    #expect(entry.changedSinceWritten)
  }

  @Test func toleratesMissingOptionalFields() throws {
    let entry: MemoryEntry = try (["id": "a", "title": "A", "updatedAt": 5] as JSONValue).decode()
    #expect(entry.description.isEmpty && entry.body.isEmpty)
    #expect(entry.createdAt == 5)
    #expect(entry.source == MemorySource())
    let bare: MemoryOverview = try (["enabled": false] as JSONValue).decode()
    #expect(!bare.enabled && bare.global.isEmpty && bare.projects.isEmpty && bare.importable == 0)
  }

  @Test func readsTheImportScanAndItsResult() throws {
    let read: MemoryImportScan = try scan.decode()
    #expect(read.count == 3)
    #expect(read.sources.map(\.agentName) == ["Claude Code", "Work"])
    #expect(read.sources.flatMap(\.entries).filter(\.aboutUser).map(\.key) == ["k1", "k3"])
    let result: MemoryImportResult = try (["imported": 72, "skipped": 3, "global": 1] as JSONValue).decode()
    #expect(result.imported == 72 && result.skipped == 3 && result.global == 1)
  }

  @Test func namesTheHostsRefusals() {
    let secret = HostRequestError(code: "invalid_params", message: "This seems to hold a key.", reason: "memory_secret")
    #expect(MemoryRefusal(secret) == .secret)
    #expect(MemoryRefusal(HostRequestError(code: "conflict", message: "", reason: "memory_full")) == .full)
    #expect(MemoryRefusal(HostRequestError(code: "forbidden", message: "", reason: "memory_read_only")) == .readOnly)
    #expect(
      MemoryRefusal(HostRequestError(code: "unavailable", message: "", reason: "memory_unavailable")) == .unavailable)
    #expect(MemoryRefusal(HostRequestError(code: "not_found", message: "")) == nil)
    #expect(MemoryRefusal(CancellationError()) == nil)
  }

  @Test func decodesMemoryBackendProvidersLayersAndExternalEntryMetadata() throws {
    let fullOverview: JSONValue = [
      "enabled": true,
      "global": [
        [
          "id": "ext-1", "title": "Prefers tabs", "description": "Indentation preference", "body": "Tabs.",
          "createdAt": 1_763_000_000_000, "updatedAt": 1_763_000_000_000,
          "source": ["agentId": nil, "sessionId": nil],
          "readOnly": true, "externalUrl": "https://app.mem0.ai/memories/ext-1",
        ]
      ],
      "projects": [
        ["path": "/Users/a/code/app", "name": "app", "count": 0, "countUnknown": true]
      ],
      "importable": 0,
      "providers": [
        "defaultBackend": "builtin",
        "layerOverrides": ["global": "plugin:p0123456789ab:mem0", "bot": nil],
      ],
      "availableBackends": [
        [
          "id": "plugin:p0123456789ab:mem0",
          "pluginId": "p0123456789ab",
          "backendId": "mem0",
          "name": "Mem0 Cloud",
          "description": "Semantic memory backend",
          "layers": ["global", "bot"],
          "capabilities": [
            "semanticSearch": true, "write": true, "update": false, "delete": true, "sessionContext": true,
          ],
          "state": "ready",
          "statusText": "Connected",
        ],
        [
          "id": "plugin:p999999999999:zep",
          "pluginId": "p999999999999",
          "backendId": "zep",
          "name": "Zep",
          "layers": ["global", "project", "bot"],
          "capabilities": [
            "semanticSearch": true, "write": false, "update": false, "delete": false, "sessionContext": true,
          ],
          "state": "needs_setup",
        ],
      ],
      "layers": [
        "global": [
          "backendId": "plugin:p0123456789ab:mem0",
          "overridden": true,
          "state": "ready",
          "capabilities": [
            "semanticSearch": true, "write": true, "update": false, "delete": true, "sessionContext": true,
          ],
          "statusText": "Connected",
        ],
        "project": [
          "backendId": "builtin",
          "overridden": false,
          "state": "ready",
          "capabilities": [
            "semanticSearch": false, "write": true, "update": true, "delete": true, "sessionContext": true,
          ],
        ],
        "bot": [
          "backendId": "plugin:p999999999999:zep",
          "overridden": true,
          "state": "needs_setup",
          "capabilities": nil,
          "error": "API key required",
        ],
      ],
    ]
    let decoded: MemoryOverview = try fullOverview.decode()
    #expect(decoded.providers?.defaultBackend == "builtin")
    #expect(decoded.providers?.layerOverrides?.global == "plugin:p0123456789ab:mem0")
    #expect(decoded.providers?.layerOverrides?.bot == nil)
    #expect(decoded.providers?.activeOverrideCount == 1)
    #expect(decoded.backends.count == 2)
    #expect(decoded.backends[0].layers == [.global, .bot])
    #expect(decoded.backends[0].capabilities.semanticSearch)
    #expect(!decoded.backends[0].capabilities.update)
    #expect(decoded.backends[1].state == "needs_setup")
    #expect(decoded.projects.first?.countUnknown == true)

    let globalStatus = decoded.layerStatus(.global)
    #expect(globalStatus.isExternal && globalStatus.isReady && globalStatus.overridden)
    #expect(globalStatus.resolvedCapabilities.semanticSearch)
    let botStatus = decoded.layerStatus(.bot)
    #expect(botStatus.isDegraded && botStatus.state == "needs_setup" && botStatus.error == "API key required")

    let extEntry = try #require(decoded.global.first)
    #expect(extEntry.isReadOnly)
    #expect(extEntry.validExternalURL?.absoluteString == "https://app.mem0.ai/memories/ext-1")

    let httpEntry = MemoryEntry(id: "x", title: "X", externalUrl: "http://example.com/x")
    let jsEntry = MemoryEntry(id: "y", title: "Y", externalUrl: "javascript:alert(1)")
    #expect(httpEntry.validExternalURL == nil)
    #expect(jsEntry.validExternalURL == nil)
  }

  @Test func fallsBackCleanlyForOlderHostOverviews() throws {
    let legacy: MemoryOverview = try overview.decode()
    #expect(legacy.providers == nil && legacy.availableBackends == nil && legacy.layers == nil)
    #expect(legacy.resolvedProviders == MemoryProvidersConfig(defaultBackend: "builtin"))
    #expect(legacy.backends.isEmpty)
    #expect(legacy.layerStatus(.global) == .builtinReady)
    #expect(legacy.layerStatus(.project).isBuiltin && legacy.layerStatus(.bot).isReady)
    #expect(legacy.projects.first?.countUnknown == nil)
    #expect(legacy.global.first?.readOnly == nil && legacy.global.first?.externalUrl == nil)
  }

  @Test func computesProviderRoutingAndParsesBackendIds() {
    let parsed = MemoryProvidersConfig.parsePluginBackendId("plugin:p0123456789ab:mem0")
    #expect(parsed?.pluginId == "p0123456789ab" && parsed?.backendId == "mem0")
    #expect(MemoryProvidersConfig.parsePluginBackendId("builtin") == nil)
    #expect(MemoryProvidersConfig.parsePluginBackendId("plugin:onlyone") == nil)

    let partial = PluginMemoryBackendInfo(
      id: "plugin:p1:global-only", pluginId: "p1", backendId: "global-only", name: "Global Sync",
      layers: [.global], capabilities: .builtin, state: "ready")
    let full = PluginMemoryBackendInfo(
      id: "plugin:p2:all", pluginId: "p2", backendId: "all", name: "All Layers",
      layers: [.global, .project, .bot], capabilities: .builtin, state: "ready")

    let base = MemoryProvidersConfig(defaultBackend: "builtin")
    let partialUpdate = base.selectingDefault(partial.id, backends: [partial, full])
    #expect(partialUpdate.next.defaultBackend == "builtin")
    #expect(partialUpdate.next.layerOverrides?.global == partial.id)
    #expect(partialUpdate.routedPartial?.layers == [.global])

    let fullUpdate = base.selectingDefault(full.id, backends: [partial, full])
    #expect(fullUpdate.next.defaultBackend == full.id)
    #expect(fullUpdate.routedPartial == nil)

    let overridden = fullUpdate.next.settingOverride(layer: .bot, backendId: "builtin")
    #expect(overridden.layerOverrides?.bot == "builtin")
    let inherited = overridden.settingOverride(layer: .bot, backendId: nil)
    #expect(inherited.layerOverrides == nil)

    let resetSingle = partialUpdate.next.resettingLayerToBuiltin(.global, backends: [partial, full])
    #expect(resetSingle == MemoryProvidersConfig(defaultBackend: "builtin"))

    let resetFromFull = fullUpdate.next.resettingLayerToBuiltin(.project, backends: [partial, full])
    #expect(resetFromFull.defaultBackend == full.id && resetFromFull.layerOverrides?.project == "builtin")
  }
}

@Suite struct MemoryRequests {
  @Test func readsTheOverviewAndALayerByScope() async throws {
    let channel = RecordingChannel(["memory.overview": overview, "memory.list": [agentEntry]])
    let client = HostClient(channel: channel)
    _ = try await client.memoryOverview()
    let entries = try await client.memoryEntries(.project("/Users/a/code/habit-tracker"))
    _ = try await client.memoryEntries(.global)
    #expect(entries.map(\.id) == ["report-tests-need-a-fresh-database"])
    #expect(channel.requests.map(\.method) == ["memory.overview", "memory.list", "memory.list"])
    #expect(channel.requests[1].params == ["scope": ["layer": "project", "project": "/Users/a/code/habit-tracker"]])
    #expect(channel.requests[2].params == ["scope": ["layer": "global"]])
  }

  @Test func savesANewEntryWithANullIdAndAnExistingOneByItsId() async throws {
    let channel = RecordingChannel(["memory.save": agentEntry])
    let client = HostClient(channel: channel)
    let draft = MemoryDraft(title: "Prefers pnpm", description: "Never npm or yarn", body: "Use `pnpm`.")
    let saved = try await client.saveMemory(.global, id: nil, draft: draft)
    #expect(saved.id == "report-tests-need-a-fresh-database")
    _ = try await client.saveMemory(.project("/p"), id: "prefers-pnpm", draft: draft)
    let body: JSONValue = ["title": "Prefers pnpm", "description": "Never npm or yarn", "body": "Use `pnpm`."]
    #expect(channel.requests.map(\.method) == ["memory.save", "memory.save"])
    #expect(channel.requests[0].params == ["scope": ["layer": "global"], "id": nil, "draft": body])
    #expect(
      channel.requests[1].params == [
        "scope": ["layer": "project", "project": "/p"], "id": "prefers-pnpm", "draft": body,
      ])
  }

  @Test func removesMovesAndSwitches() async throws {
    let channel = RecordingChannel(["memory.moveToGlobal": agentEntry])
    let client = HostClient(channel: channel)
    try await client.removeMemory(.project("/p"), id: "a")
    let moved = try await client.moveMemoryToGlobal(project: "/p", id: "b")
    try await client.setMemoryEnabled(false)
    #expect(moved.title == "Report tests need a fresh database")
    #expect(channel.requests.map(\.method) == ["memory.remove", "memory.moveToGlobal", "memory.setEnabled"])
    #expect(channel.requests[0].params == ["scope": ["layer": "project", "project": "/p"], "id": "a"])
    #expect(channel.requests[1].params == ["project": "/p", "id": "b"])
    #expect(channel.requests[2].params == ["enabled": false])
  }

  @Test func importsTheSourcesGivenWithTheKeysTickedForGlobal() async throws {
    let channel = RecordingChannel([
      "memory.importScan": scan, "memory.import": ["imported": 2, "skipped": 0, "global": 1],
    ])
    let client = HostClient(channel: channel)
    let read = try await client.memoryImportScan()
    let result = try await client.importMemory([read.sources[0]], global: ["k1"])
    #expect(result.imported == 2 && result.global == 1)
    #expect(channel.requests.map(\.method) == ["memory.importScan", "memory.import"])
    #expect(channel.requests[0].params == .null)
    #expect(
      channel.requests[1].params == [
        "sources": [["agentId": "claude-code", "project": "/Users/a/code/habit-tracker"]], "global": ["k1"],
      ])
  }

  @Test func queriesGetsUpdatesProvidersAndChecksBackendStatus() async throws {
    let channel = RecordingChannel([
      "memory.query": [
        "items": [agentEntry],
        "hasMore": true,
        "total": 42,
        "mode": "semantic",
      ],
      "memory.get": agentEntry,
      "memory.setProviders": [
        "defaultBackend": "builtin",
        "layerOverrides": ["global": "plugin:p0123456789ab:mem0"],
      ],
      "memory.backendStatus": [
        "backendId": "plugin:p0123456789ab:mem0",
        "state": "ready",
        "healthy": true,
        "summary": "18 entries indexed",
        "counts": ["global": 12, "project": 6],
        "quota": ["used": 18, "limit": 1000],
      ],
    ])
    let client = HostClient(channel: channel)

    let page = try await client.queryMemory(.global, query: "database", offset: 30, limit: 30)
    #expect(page.items.map(\.id) == ["report-tests-need-a-fresh-database"])
    #expect(page.hasMore && page.total == 42 && page.isSemantic)

    let fetched = try await client.memoryEntry(.bot("bot_1"), id: "report-tests-need-a-fresh-database")
    #expect(fetched?.id == "report-tests-need-a-fresh-database")

    let updated = try await client.setMemoryProviders(
      MemoryProvidersConfig(
        defaultBackend: "builtin",
        layerOverrides: MemoryLayerOverrides(global: "plugin:p0123456789ab:mem0")
      )
    )
    #expect(updated.defaultBackend == "builtin" && updated.layerOverrides?.global == "plugin:p0123456789ab:mem0")

    let status = try await client.memoryBackendStatus("plugin:p0123456789ab:mem0")
    #expect(status.healthy && status.state == "ready" && status.summary == "18 entries indexed")
    #expect(status.counts?.global == 12 && status.quota?.limit == 1000)

    #expect(
      channel.requests.map(\.method) == [
        "memory.query", "memory.get", "memory.setProviders", "memory.backendStatus",
      ])
    #expect(
      channel.requests[0].params == [
        "scope": ["layer": "global"], "query": "database", "offset": 30, "limit": 30,
      ])
    #expect(
      channel.requests[1].params == [
        "scope": ["layer": "bot", "botId": "bot_1"], "id": "report-tests-need-a-fresh-database",
      ])
    #expect(
      channel.requests[2].params == [
        "defaultBackend": "builtin", "layerOverrides": ["global": "plugin:p0123456789ab:mem0"],
      ])
    #expect(channel.requests[3].params == ["backendId": "plugin:p0123456789ab:mem0"])

    let missingChannel = RecordingChannel(["memory.get": .null])
    let missing = try await HostClient(channel: missingChannel).memoryEntry(.global, id: "gone")
    #expect(missing == nil)
  }
}
