import Foundation
import Testing

@testable import KettuKit

private func makeSummary(_ id: String, title: String = "Title", updatedAt: Double = 2) throws -> SessionSummary {
  let json: JSONValue = [
    "id": .string(id), "agentId": "codex", "projectPath": "/tmp/project", "scratch": false, "title": .string(title),
    "status": "ready", "attention": "none", "permissionCount": 0, "createdAt": 1, "updatedAt": .double(updatedAt),
    "parentId": nil, "origin": "user", "description": nil, "missing": false, "branch": nil, "pr": nil, "model": nil,
    "pinnedAt": nil, "archivedAt": nil, "task": nil,
  ]
  return try json.decode()
}

@Suite struct FirstConnectSafetyTests {
  @Test func hostCacheLoadHandlesDuplicateSessionIds() throws {
    var cache = HostCache()
    cache.load(
      sessions: [
        try makeSummary("dup-1", title: "Older", updatedAt: 10),
        try makeSummary("dup-1", title: "Newer", updatedAt: 20),
        try makeSummary("ok-1", title: "Normal", updatedAt: 15),
      ],
      projects: [],
      agents: [],
      agentOptions: [])

    #expect(cache.summaries.count == 2)
    #expect(cache.summaries["dup-1"]?.title == "Newer")
    #expect(cache.summaries["ok-1"]?.title == "Normal")
  }

  @Test func hostCacheFullDeltaHandlesDuplicateSessionIds() throws {
    var cache = HostCache()
    let delta = SessionListDelta(
      revision: 1,
      full: true,
      changed: [
        try makeSummary("dup-2", title: "First", updatedAt: 10),
        try makeSummary("dup-2", title: "Second", updatedAt: 30),
      ],
      removed: [])
    cache.apply(delta: delta)

    #expect(cache.summaries.count == 1)
    #expect(cache.summaries["dup-2"]?.title == "Second")
  }

  @Test func relayUIModelHandlesDuplicateOwnRelayIds() throws {
    let json: JSONValue = [
      "general": ["sessionTitles": true],
      "agents": [:],
      "addedAgents": [],
      "disabledAgents": [],
      "proxy": ["mode": "direct"],
      "terminal": [:],
      "git": ["backgroundFetch": false],
      "mcp": ["kettu": ["off": []]],
      "startModes": [:],
      "updates": ["automatic": "download"],
      "usage": ["fromComputer": true],
      "remote": [
        "enabled": true,
        "direct": ["enabled": true, "addresses": []],
        "terminal": false,
        "relay": false,
        "ownRelays": [
          ["id": "dup-own", "url": "https://relay-a.example", "enabled": true],
          ["id": "dup-own", "url": "https://relay-b.example", "enabled": true],
        ],
      ],
    ]
    let settings: HostSettings = try json.decode()
    let entries = RelayUIModel.buildHostChainEntries(
      settings: settings, status: nil, hasOfficialEntitlement: false)
    #expect(!entries.isEmpty)
  }

  @Test func providerFormatCompactPriceHandlesExtremeAndNonFiniteAmounts() {
    #expect(!ProviderFormat.compactPriceAmount(.infinity, currency: "USD").isEmpty)
    #expect(!ProviderFormat.compactPriceAmount(-.infinity, currency: "USD").isEmpty)
    #expect(!ProviderFormat.compactPriceAmount(.nan, currency: "USD").isEmpty)
    #expect(!ProviderFormat.compactPriceAmount(1e30, currency: "USD").isEmpty)
    #expect(!ProviderFormat.compactPriceAmount(-1e30, currency: "USD").isEmpty)
    #expect(ProviderFormat.compactPriceAmount(5, currency: "USD") == "$5")
  }

  @Test func decodingHostNumbersHandlesOutOfRangeDoubles() throws {
    let grantJson: JSONValue = [
      "kind": "mcp_tool",
      "server": "s1",
      "tool": "t1",
      "grantedAt": .double(1e30),
    ]
    let grant: BotGrant = try grantJson.decode()
    if case .mcpTool(_, _, let grantedAt) = grant {
      #expect(grantedAt == nil)
    } else {
      Issue.record("Expected mcpTool grant")
    }

    let genUiJson: JSONValue = [
      "id": "g1",
      "title": "Card",
      "height": .double(1e30),
    ]
    let entry: GenUiEntry = try genUiJson.decode()
    #expect(entry.height == nil)

    let diagnostics = HostSettings.Diagnostics(verboseUntil: 1e30)
    #expect(diagnostics.verboseHoursLeft(at: 0) == nil)
    let normalDiagnostics = HostSettings.Diagnostics(verboseUntil: 3_600_000 * 3)
    #expect(normalDiagnostics.verboseHoursLeft(at: 0) == 3)

    let ownRelayReport = OwnRelayReport(
      json: [
        "url": "https://relay.example",
        "rtt": .double(1e30),
      ])
    #expect(ownRelayReport != nil)
    #expect(ownRelayReport?.rtt == nil)
  }

  @Test func geometrySafetyFiniteIntBoundsAndNonFiniteValues() {
    #expect(GeometrySafety.finiteInt(0) == 0)
    #expect(GeometrySafety.finiteInt(1_760_000_000_000) == 1_760_000_000_000)
    #expect(GeometrySafety.finiteInt(-42.7) == -42)
    #expect(GeometrySafety.finiteInt(-42.7, rounding: .toNearestOrAwayFromZero) == -43)
    #expect(GeometrySafety.finiteInt(Double(Int.min)) == Int.min)
    #expect(GeometrySafety.finiteInt(Double(Int.max).nextDown) != nil)
    #expect(GeometrySafety.finiteInt(Double(Int.max)) == nil)
    #expect(GeometrySafety.finiteInt(Double(Int.min).nextDown) == nil)
    #expect(GeometrySafety.finiteInt(1e30) == nil)
    #expect(GeometrySafety.finiteInt(-1e30) == nil)
    #expect(GeometrySafety.finiteInt(.nan) == nil)
    #expect(GeometrySafety.finiteInt(.infinity) == nil)
    #expect(GeometrySafety.finiteInt(-.infinity) == nil)

    #expect(GeometrySafety.finiteInt64(Double(Int64.min)) == Int64.min)
    #expect(GeometrySafety.finiteInt64(Double(Int64.max).nextDown) != nil)
    #expect(GeometrySafety.finiteInt64(Double(Int64.max)) == nil)
    #expect(GeometrySafety.finiteInt64(1e30) == nil)
    #expect(GeometrySafety.finiteInt64(.nan) == nil)

    #expect(GeometrySafety.quantizedBucket(Double(1_760_000_000_000), step: 15000.0) != nil)
    #expect(GeometrySafety.quantizedBucket(Double(1e30), step: 15000.0) == nil)
    #expect(GeometrySafety.quantizedBucket(Double(-1e30), step: 15000.0) == nil)
    #expect(GeometrySafety.quantizedBucket(Double.nan, step: 15000.0) == nil)
    #expect(GeometrySafety.quantizedBucket(Double.infinity, step: 15000.0) == nil)
  }

  @Test func hostCacheLoadBotsHandlesDuplicateBotIds() throws {
    var cache = HostCache()
    let botAJson: JSONValue = [
      "id": "dup-bot",
      "name": "First Bot",
    ]
    let botBJson: JSONValue = [
      "id": "dup-bot",
      "name": "Second Bot",
    ]
    let botA: BotView = try botAJson.decode()
    let botB: BotView = try botBJson.decode()
    cache.load(bots: BotList(bots: [botA, botB], requests: [], channels: []))
    #expect(cache.bots.count == 1)
    #expect(cache.bots["dup-bot"]?.name == "Second Bot")
  }
}
