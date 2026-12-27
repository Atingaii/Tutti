import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class RecordingAtLimitChannel: HostChannel {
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

private let baseSettingsObject: [String: JSONValue] = [
  "general": ["sessionTitles": true],
  "agents": [:],
  "addedAgents": [],
  "disabledAgents": [],
  "proxy": ["mode": "environment"],
  "terminal": [:],
  "git": ["backgroundFetch": false],
  "mcp": ["kettu": ["off": []]],
  "startModes": [:],
  "updates": ["automatic": "notify"],
  "usage": ["fromComputer": false],
  "remote": [
    "enabled": true,
    "name": nil,
    "direct": ["enabled": true, "port": 51760, "addresses": []],
    "terminal": false,
    "relay": true,
  ],
]

@Suite struct AtLimitProtocolTests {
  @Test func decodesMissingEmptyAndPopulatedAtLimitInHostSettings() throws {
    let older = try JSONValue.object(baseSettingsObject).decode(as: HostSettings.self)
    #expect(older.atLimit == nil)
    #expect(!older.supportsAtLimit)

    var emptyObj = baseSettingsObject
    emptyObj["atLimit"] = [:]
    let empty = try JSONValue.object(emptyObj).decode(as: HostSettings.self)
    #expect(empty.atLimit == [:])
    #expect(empty.supportsAtLimit)

    var fullObj = baseSettingsObject
    fullObj["atLimit"] = [
      "codex": [
        "mode": "swap",
        "to": [
          ["agent": "claude-code~work", "model": "claude-opus-4-6"],
          ["agent": "antigravity", "model": "gemini-4-neon", "effort": "high"],
        ],
      ],
      "opencode": [
        "mode": "stop",
        "to": [],
      ],
    ]
    let full = try JSONValue.object(fullObj).decode(as: HostSettings.self)
    #expect(full.supportsAtLimit)
    #expect(full.atLimit?["codex"]?.mode == .swap)
    #expect(full.atLimit?["codex"]?.to.count == 2)
    #expect(full.atLimit?["codex"]?.to[0] == AtLimitStep(agent: "claude-code~work", model: "claude-opus-4-6"))
    #expect(
      full.atLimit?["codex"]?.to[1]
        == AtLimitStep(agent: "antigravity", model: "gemini-4-neon", effort: "high"))
    #expect(full.atLimit?["opencode"] == AtLimitRule(mode: .stop, to: []))
  }

  @Test func preservesUnknownModeAndUnknownFieldsOnRoundTrip() throws {
    let futureRuleJSON: JSONValue = [
      "mode": "queue_for_later",
      "to": [
        ["agent": "codex", "model": "gpt-5", "maxWaitMs": 60_000]
      ],
      "notifyAfterMs": 120_000,
    ]
    let decoded = try futureRuleJSON.decode(as: AtLimitRule.self)
    #expect(decoded.mode == .other("queue_for_later"))
    #expect(!decoded.mode.isKnown)
    #expect(decoded.extras["notifyAfterMs"] == .int(120_000))
    #expect(decoded.to.first?.extras["maxWaitMs"] == .int(60_000))

    let encoded = try JSONValue(encoding: decoded)
    #expect(encoded == futureRuleJSON)
  }

  @Test func patchesSingleAgentOrClearsWithNull() async throws {
    var settingsWithAtLimit = baseSettingsObject
    settingsWithAtLimit["atLimit"] = [:]
    let channel = RecordingAtLimitChannel(["settings.update": .object(settingsWithAtLimit)])
    let client = HostClient(channel: channel)

    let rule = AtLimitRule(
      mode: .swap,
      to: [
        AtLimitStep(agent: "claude-code~work", model: "opus-5.6"),
        AtLimitStep(agent: "antigravity", model: "gemini-4-neon", effort: "high"),
      ])
    _ = try await client.updateHostSettings(HostSettingsPatch().atLimit("codex", rule))
    _ = try await client.updateHostSettings(HostSettingsPatch().atLimit("codex", nil))

    #expect(channel.requests.map(\.method) == ["settings.update", "settings.update"])
    #expect(
      channel.requests[0].params == [
        "patch": [
          "atLimit": [
            "codex": [
              "mode": "swap",
              "to": [
                ["agent": "claude-code~work", "model": "opus-5.6"],
                ["agent": "antigravity", "model": "gemini-4-neon", "effort": "high"],
              ],
            ]
          ]
        ]
      ])
    #expect(
      channel.requests[1].params == [
        "patch": [
          "atLimit": [
            "codex": nil
          ]
        ]
      ])
  }

  @Test func decodesLastTurnContinueScheduleContinuesByAndSessionHome() throws {
    let baseSummary: [String: JSONValue] = [
      "id": "s1",
      "agentId": "claude-code~work",
      "projectPath": "/workspace/app",
      "scratch": false,
      "status": "ready",
      "attention": "none",
      "permissionCount": 0,
      "createdAt": 1_700_000_000_000,
      "updatedAt": 1_700_000_100_000,
      "origin": "user",
      "missing": false,
    ]

    // Waiting with continuesBy and session home.
    var waitingObj = baseSummary
    waitingObj["home"] = [
      "agentId": "codex",
      "model": "gpt-6.3",
      "effort": "high",
      "mode": "acceptEdits",
    ]
    waitingObj["lastTurn"] = [
      "reason": "limit",
      "endedAt": 1_700_000_100_000,
      "continuesAt": 1_700_010_000_000,
      "continuesBy": "codex",
      "limit": [
        "window": "five_hour",
        "label": "5-hour",
        "account": "Team",
        "resetsAt": 1_700_010_000_000,
      ],
    ]
    let waiting = try JSONValue.object(waitingObj).decode(as: SessionSummary.self)
    #expect(waiting.home == SessionHome(agentId: "codex", model: "gpt-6.3", effort: "high", mode: "acceptEdits"))
    #expect(waiting.lastTurn?.continueSchedule == .at(1_700_010_000_000))
    #expect(waiting.lastTurn?.continuesAt == 1_700_010_000_000)
    #expect(waiting.lastTurn?.continuesBy == "codex")
    #expect(waiting.lastTurn?.isQuotaLimit == true)

    // Stopped explicitly (continuesAt: null).
    var stoppedObj = baseSummary
    stoppedObj["lastTurn"] = [
      "reason": "failed",
      "failureReason": "usage_limit",
      "endedAt": 1_700_000_100_000,
      "continuesAt": nil,
      "retryAt": 1_700_005_000_000,
    ]
    let stopped = try JSONValue.object(stoppedObj).decode(as: SessionSummary.self)
    #expect(stopped.home == nil)
    #expect(stopped.lastTurn?.continueSchedule == .stopped)
    #expect(stopped.lastTurn?.continuesAt == nil)
    #expect(stopped.lastTurn?.retryAt == 1_700_005_000_000)
    #expect(stopped.lastTurn?.isQuotaLimit == true)

    // Older host omits continuesAt completely.
    var olderObj = baseSummary
    olderObj["lastTurn"] = [
      "reason": "limit",
      "endedAt": 1_700_000_100_000,
    ]
    let older = try JSONValue.object(olderObj).decode(as: SessionSummary.self)
    #expect(older.lastTurn?.continueSchedule == nil)
    #expect(older.lastTurn?.continuesAt == nil)
  }

  @Test func sendsSessionsPlanContinueRPC() async throws {
    let channel = RecordingAtLimitChannel()
    let client = HostClient(channel: channel)
    try await client.planContinue("sess-123")
    #expect(channel.requests.map(\.method) == ["sessions.planContinue"])
    #expect(channel.requests.first?.params == ["sessionId": "sess-123"])
  }

  @Test func decodesTakeoverEntryWithAndWithoutAtLimitDetails() throws {
    let withDetails: JSONObject = [
      "id": "e1",
      "kind": "takeover",
      "agentId": "claude-code~work",
      "turns": 12,
      "omitted": 4,
      "carried": "[Turn 1, the user]\nUpgrade tools",
      "atLimit": [
        "reason": "limit",
        "preSend": false,
        "at": 1_700_000_500_000,
        "fromAgentId": "codex",
        "fromAgentName": "Codex",
        "fromModel": "gpt-6.3",
        "fromModelName": "GPT-6.3 Astra",
        "fromEffort": "high",
        "toModel": "opus-5.6",
        "toModelName": "Opus 5.6",
        "toEffort": "high",
        "fromMode": "acceptEdits",
        "toMode": "acceptEdits",
        "skipped": [
          [
            "agentId": "antigravity",
            "agentName": "Google Antigravity",
            "reason": "signed_out",
          ],
          [
            "agentId": "claude-code~home",
            "agentName": "Claude Code (Home)",
            "reason": "exhausted",
            "resetsAt": 1_700_020_000_000,
          ],
        ],
        "droppedSubagents": 2,
        "crossHarness": true,
      ],
    ]
    guard case .takeover(let entry) = ThreadEntry(json: withDetails) else {
      Issue.record("Expected takeover entry")
      return
    }
    #expect(entry.agentId == "claude-code~work")
    #expect(entry.turns == 12)
    #expect(entry.omitted == 4)
    #expect(entry.atLimit?.reason == "limit")
    #expect(entry.atLimit?.fromAgentId == "codex")
    #expect(entry.atLimit?.fromModelName == "GPT-6.3 Astra")
    #expect(entry.atLimit?.toModelName == "Opus 5.6")
    #expect(entry.atLimit?.droppedSubagents == 2)
    #expect(entry.atLimit?.crossHarness == true)
    #expect(entry.atLimit?.skipped.count == 2)
    #expect(entry.atLimit?.skipped[0].reason == "signed_out")
    #expect(entry.atLimit?.skipped[1].resetsAt == 1_700_020_000_000)

    let manual: JSONObject = [
      "id": "e2",
      "kind": "takeover",
      "agentId": "codex",
      "turns": 3,
    ]
    guard case .takeover(let plain) = ThreadEntry(json: manual) else {
      Issue.record("Expected plain takeover entry")
      return
    }
    #expect(plain.atLimit == nil)
  }

  @Test func resolvesOwnRuleAndLegacyFallbacks() {
    let order = ["claude-code", "claude-code~work", "codex", "antigravity"]

    // Own rule wins and strips self / duplicate steps.
    let ownRule = AtLimit.resolve(
      agentId: "codex",
      atLimit: [
        "codex": AtLimitRule(
          mode: .swap,
          to: [
            AtLimitStep(agent: "codex"),
            AtLimitStep(agent: "claude-code~work", model: " opus "),
            AtLimitStep(agent: "claude-code~work", model: "sonnet"),
            AtLimitStep(agent: "antigravity", model: "neon", effort: " high "),
          ])
      ],
      continueAfterLimit: false,
      autoSwitchAccountOnLimit: false,
      agentOrder: order)
    #expect(!ownRule.legacy)
    #expect(ownRule.mode == .swap)
    #expect(ownRule.waitWhenAllExhausted)
    #expect(
      ownRule.to == [
        AtLimitStep(agent: "claude-code~work", model: "opus"),
        AtLimitStep(agent: "antigravity", model: "neon", effort: "high"),
      ])

    // Legacy fallback: autoSwitchAccountOnLimit with same-harness peer.
    let legacySwap = AtLimit.resolve(
      agentId: "claude-code",
      atLimit: [:],
      continueAfterLimit: false,
      autoSwitchAccountOnLimit: true,
      agentOrder: order)
    #expect(legacySwap.legacy)
    #expect(legacySwap.mode == .swap)
    #expect(legacySwap.to == [AtLimitStep(agent: "claude-code~work")])
    #expect(!legacySwap.waitWhenAllExhausted)

    // Legacy fallback: autoSwitchAccountOnLimit with no same-harness peer falls through to continueAfterLimit.
    let legacyNoPeerStop = AtLimit.resolve(
      agentId: "codex",
      atLimit: nil,
      continueAfterLimit: false,
      autoSwitchAccountOnLimit: true,
      agentOrder: order)
    #expect(legacyNoPeerStop.legacy)
    #expect(legacyNoPeerStop.mode == .stop)
    #expect(legacyNoPeerStop.to.isEmpty)
    #expect(!legacyNoPeerStop.waitWhenAllExhausted)

    // Legacy fallback: default wait when nothing disables continueAfterLimit.
    let legacyWait = AtLimit.resolve(
      agentId: "codex",
      atLimit: [:],
      continueAfterLimit: nil,
      autoSwitchAccountOnLimit: false,
      agentOrder: order)
    #expect(legacyWait.legacy)
    #expect(legacyWait.mode == .wait)
    #expect(legacyWait.waitWhenAllExhausted)

    // Unknown mode falls back safely without crashing.
    let unknownMode = AtLimit.resolve(
      agentId: "codex",
      atLimit: ["codex": AtLimitRule(mode: .other("future"), to: [])],
      continueAfterLimit: false,
      autoSwitchAccountOnLimit: false,
      agentOrder: order)
    #expect(unknownMode.legacy)
    #expect(unknownMode.mode == .stop)

    // Default steps: same harness first, else first other agent with its default model.
    let sameHarnessSteps = AtLimit.defaultSteps(
      agentId: "claude-code",
      candidates: [
        (id: "claude-code", defaultModel: "opus"),
        (id: "codex", defaultModel: "gpt-6.3"),
        (id: "claude-code~work", defaultModel: "sonnet"),
      ])
    #expect(sameHarnessSteps == [AtLimitStep(agent: "claude-code~work")])

    let crossHarnessSteps = AtLimit.defaultSteps(
      agentId: "codex",
      candidates: [
        (id: "codex", defaultModel: "gpt-6.3"),
        (id: "claude-code~work", defaultModel: "opus-5.6"),
        (id: "antigravity", defaultModel: "gemini-4-neon"),
      ])
    #expect(crossHarnessSteps == [AtLimitStep(agent: "claude-code~work", model: "opus-5.6")])
  }

  @Test func excludesOnlyUnresetSkippedAndWaitingAndPicksMarksByHarness() {
    let now = 1_700_010_000_000.0
    let skipped = [
      // Still exhausted (resetsAt in the future) -> excluded.
      AtLimitSkippedStep(agentId: "antigravity", reason: "exhausted", resetsAt: now + 60_000),
      // Already reset (resetsAt in the past, e.g. yesterday) -> not excluded.
      AtLimitSkippedStep(agentId: "codex", reason: "exhausted", resetsAt: now - 86_400_000),
      // Exhausted with no resetsAt -> not excluded from history; live readings decide.
      AtLimitSkippedStep(agentId: "cursor", reason: "exhausted", resetsAt: nil),
      // Signed out -> not excluded by this helper; live readings decide.
      AtLimitSkippedStep(agentId: "opencode", reason: "signed_out", resetsAt: now + 60_000),
    ]

    let waitingExcluded = AtLimit.excludedSwitchAgents(skipped: skipped, waitingFor: "codex~work", now: now)
    #expect(waitingExcluded == ["antigravity", "codex~work"])

    let stoppedExcluded = AtLimit.excludedSwitchAgents(skipped: skipped, waitingFor: nil, now: now)
    #expect(stoppedExcluded == ["antigravity"])

    // One mark per harness, own harness last, max 3, respecting exclusions.
    let marks = AtLimit.pickSwitchMarks(
      readyAgentIds: [
        "claude-code~work",
        "claude-code",
        "codex",
        "codex~work",
        "antigravity",
        "opencode",
        "cursor",
      ],
      currentAgentId: "claude-code~work",
      excludedAgentIds: waitingExcluded)
    #expect(marks == ["codex", "opencode", "cursor"])

    // Own harness appears last when fewer than 3 other harnesses are ready.
    let withOwnHarness = AtLimit.pickSwitchMarks(
      readyAgentIds: [
        "claude-code~work",
        "claude-code",
        "claude-code~home",
        "codex",
        "antigravity",
      ],
      currentAgentId: "claude-code~work",
      excludedAgentIds: ["antigravity"])
    #expect(withOwnHarness == ["codex", "claude-code"])
  }
}
