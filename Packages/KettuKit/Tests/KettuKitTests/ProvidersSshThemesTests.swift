import Foundation
import Synchronization
import Testing

@testable import KettuKit

private final class StubChannel: HostChannel {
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

@Suite struct ModelProvidersProtocolTests {
  @Test func decodesProviderListAndPresetsAndFormatsCurrency() async throws {
    let providerJSON: JSONValue = [
      "id": "prov_deepseek",
      "name": "DeepSeek",
      "icon": "deepseek",
      "kind": "preset",
      "presetId": "deepseek",
      "followPresetUpdates": true,
      "isLocal": false,
      "endpoints": [
        "anthropic": "https://api.deepseek.com/anthropic",
        "chat": "https://api.deepseek.com/v1",
      ],
      "authKind": "bearer",
      "headers": [:],
      "key": ["set": true, "last4": "a9f2"],
      "currency": "CNY",
      "balance": [
        "total": 82.4,
        "currency": "CNY",
        "parts": [
          ["kind": "topped_up", "label": "Recharge", "amount": 70.0, "currency": "CNY"],
          ["kind": "granted", "label": "Bonus", "amount": 12.4, "currency": "CNY"],
        ],
        "fetchedAt": 1_762_000_000_000,
      ],
      "status": ["state": "connected", "checkedAt": 1_762_000_000_000, "latencyMs": 142.3],
      "models": [
        [
          "id": "deepseek-chat",
          "name": "DeepSeek V3.2",
          "contextWindow": 128_000,
          "reasoning": false,
          "price": ["currency": "CNY", "input": 2, "output": 3],
          "enabled": true,
          "recommended": true,
          "source": "preset",
        ],
        [
          "id": "deepseek-reasoner",
          "contextWindow": nil,
          "price": nil,
          "enabled": false,
          "source": "synced",
        ],
      ],
      "createdAt": 1_761_000_000_000,
      "updatedAt": 1_762_000_000_000,
    ]
    let channel = StubChannel([
      "providers.list": [providerJSON],
      "providers.presets": [
        "sequence": 12,
        "updatedAt": "2026-04-01",
        "pricesAsOf": "2026-04-01",
        "source": "bundled",
        "presets": [
          [
            "id": "deepseek",
            "name": "DeepSeek",
            "icon": "deepseek",
            "category": "official",
            "currency": "CNY",
            "endpoints": ["chat": "https://api.deepseek.com/v1"],
            "authKind": "bearer",
            "models": [["id": "deepseek-chat", "contextWindow": 128_000, "recommended": true]],
          ]
        ],
      ],
      "providers.test": [
        "outcome": "ok",
        "isLocal": false,
        "latencyMs": 118.4,
        "models": [["id": "deepseek-chat", "contextWindow": 128_000]],
      ],
      "providers.discover": [
        [
          "id": "disc_1",
          "agentId": "claude-code",
          "harnessId": "claude-code",
          "sourceFile": "/Users/a/.claude/settings.json",
          "sourceFileName": "settings.json",
          "protocol": "anthropic",
          "baseUrl": "https://openrouter.ai/api",
          "hostLabel": "openrouter.ai",
          "endpointField": "ANTHROPIC_BASE_URL",
          "authKind": "bearer",
          "keyFound": true,
          "keyLast4": "1234",
          "isLocal": false,
          "matchedPresetId": "openrouter",
          "matchedPresetName": "OpenRouter",
        ]
      ],
      "agentProviders.listAll": [
        "claude-code": ["bindings": [["providerId": "prov_deepseek", "mainModel": "deepseek-chat"]]]
      ],
    ])
    let client = HostClient(channel: channel)

    let providers = try await client.listProviders()
    #expect(providers.count == 1)
    let first = try #require(providers.first)
    #expect(first.id == "prov_deepseek")
    #expect(first.endpoints.availableProtocols == [.anthropic, .chat])
    #expect(first.endpoints.primaryHost == "api.deepseek.com")
    #expect(first.status.latencyMs == 142)
    #expect(first.models.count == 2)
    #expect(first.models[0].contextWindow == 128_000)
    #expect(first.models[1].contextWindow == nil)
    #expect(ProviderFormat.balance(first.balance) == "¥82.40")
    #expect(ProviderFormat.contextTokens(128_000) == "128K")
    #expect(ProviderFormat.contextTokens(1_000_000) == "1M")

    let presets = try await client.providerPresets()
    #expect(presets.presets.count == 1)
    #expect(presets.presets[0].category == .official)

    let test = try await client.testProvider(ProviderTestInput(providerId: "prov_deepseek"))
    #expect(test.outcome == .ok)
    #expect(test.latencyMs == 118)
    #expect(test.models.map(\.id) == ["deepseek-chat"])

    let discovered = try await client.discoverConfigProviders()
    #expect(discovered.count == 1)
    #expect(discovered[0].protocolKind == .anthropic)
    #expect(discovered[0].matchedPresetName == "OpenRouter")

    let bindings = try await client.listAllAgentProviders()
    #expect(bindings["claude-code"]?.bindings.first?.providerId == "prov_deepseek")
  }

  @Test func sendsCreateUpdateKeyAndSyncPayloads() async throws {
    let updatedProvider: JSONValue = [
      "id": "p1",
      "name": "Custom",
      "key": ["set": true, "last4": "9999"],
    ]
    let clearedProvider: JSONValue = [
      "id": "p1",
      "name": "Custom",
      "key": ["set": false],
    ]
    let channel = StubChannel([
      "providers.setKey": updatedProvider,
      "providers.clearKey": clearedProvider,
      "providers.syncModels": [
        "providerId": "p1",
        "upstreamCount": 5,
        "added": [["id": "m2"]],
        "missing": ["m0"],
        "unchanged": ["m1"],
      ],
    ])
    let client = HostClient(channel: channel)
    let updated = try await client.setProviderApiKey("p1", apiKey: "sk-test-9999")
    #expect(updated.key.set == true)
    #expect(updated.key.last4 == "9999")
    let cleared = try await client.clearProviderApiKey("p1")
    #expect(cleared.key.set == false)
    let sync = try await client.syncProviderModels("p1")
    #expect(sync.added.map(\.id) == ["m2"])
    #expect(sync.missing == ["m0"])
    #expect(channel.requests.map(\.method) == ["providers.setKey", "providers.clearKey", "providers.syncModels"])
  }

  @Test func decodesSessionProviderBindingsAndSwitchRPCs() async throws {
    let channel = StubChannel([
      "agentProviders.listAll": [
        "codex": [
          "bindings": [["providerId": "prov_magpie", "convert": true]],
          "defaultSelection": ["kind": "provider", "providerId": "prov_magpie", "model": "gpt-6.3-astra"],
        ]
      ],
      "sessions.setProvider": [
        "applied": "next-turn",
        "provider": ["providerId": "prov_magpie", "model": "gpt-6.3-astra", "protocol": "responses"],
        "pending": false,
      ],
      "agentProviders.setDefault": [
        "bindings": [["providerId": "prov_magpie"]],
        "defaultSelection": ["kind": "official", "model": "gpt-5.3-codex"],
      ],
      "sessions.create": [
        "id": "s_new",
        "agentId": "codex",
        "projectPath": "/tmp/p",
        "scratch": false,
        "status": "ready",
        "attention": "none",
        "permissionCount": 0,
        "createdAt": 1,
        "updatedAt": 1,
        "origin": "user",
        "missing": false,
        "provider": ["providerId": "prov_magpie", "model": "gpt-6.3-astra", "protocol": "responses"],
      ],
    ])
    let client = HostClient(channel: channel)

    let allBindings = try await client.listAllAgentProviders()
    let codexCfg = try #require(allBindings["codex"])
    #expect(codexCfg.bindings.count == 1)
    #expect(codexCfg.bindings[0].providerId == "prov_magpie")
    #expect(codexCfg.bindings[0].mainModel == "")
    #expect(codexCfg.bindings[0].convert == true)
    #expect(codexCfg.defaultSelection?.kind == .provider)
    #expect(codexCfg.defaultSelection?.model == "gpt-6.3-astra")

    let switchResult = try await client.setSessionProvider(
      "s1",
      provider: SessionProviderView(providerId: "prov_magpie", model: "gpt-6.3-astra", protocol: .responses),
      sameProtocol: true
    )
    #expect(switchResult.applied == "next-turn")
    #expect(switchResult.provider?.providerId == "prov_magpie")
    #expect(switchResult.provider?.model == "gpt-6.3-astra")

    let updatedDefault = try await client.setAgentDefaultProvider("codex", choice: .official(model: "gpt-5.3-codex"))
    #expect(updatedDefault?.defaultSelection?.kind == .official)

    let created = try await client.createSession(
      agentId: "codex",
      projectPath: "/tmp/p",
      prompt: [.text("hi")],
      provider: .official
    )
    #expect(created.provider?.providerId == "prov_magpie")
    let createReq = try #require(channel.requests.first { $0.method == "sessions.create" })
    #expect(createReq.params["provider"] == .null)

    try await client.switchAgent("s1", agentId: "codex", content: [.text("go")], provider: .official)
    let switchAgentReq = try #require(channel.requests.first { $0.method == "sessions.switchAgent" })
    #expect(switchAgentReq.params["provider"] == .null)

    let evt1 = try HostEvent(json: ["type": "providers.changed"])
    if case .providersChanged = evt1 {} else { Issue.record("Expected providersChanged") }
    let evt2 = try HostEvent(json: ["type": "agentProviders.changed", "agentId": "codex"])
    if case .agentProvidersChanged(let aid) = evt2 {
      #expect(aid == "codex")
    } else {
      Issue.record("Expected agentProvidersChanged")
    }
  }

  @Test func leavesOutALengthCodexDoesNotGoBy() throws {
    func length(_ marks: [String: JSONValue], for agentId: String) throws -> Int? {
      var json: [String: JSONValue] = ["id": "gpt", "enabled": true, "source": "synced", "contextWindow": 1_050_000]
      json.merge(marks) { $1 }
      let model = try JSONDecoder().decode(ProviderModel.self, from: JSONEncoder().encode(JSONValue.object(json)))
      return model.contextWindow(for: agentId)
    }
    #expect(try length(["codexKeepsWindow": true], for: "codex~work") == nil)
    #expect(try length(["codexKeepsWindow": true], for: "claude-code") == 1_050_000)
    #expect(try length([:], for: "codex") == 1_050_000)
  }

  @Test func resolvesRoutingSwitchPolicyAndEffortLevels() throws {
    let magpie = HostModelProvider(
      id: "prov_magpie",
      name: "Magpie",
      endpoints: ProviderEndpoints(responses: "http://127.0.0.1:8317/v1"),
      models: [
        ProviderModel(id: "gpt-6.3-astra", contextWindow: 200_000, enabled: true, source: .synced),
        ProviderModel(id: "fast-no-think", reasoning: false, enabled: true, source: .custom),
        ProviderModel(id: "custom-tiers", reasoning: true, reasoningLevels: ["low", "high"], enabled: true),
      ]
    )
    let chatOnly = HostModelProvider(
      id: "prov_chat",
      name: "ChatOnly",
      endpoints: ProviderEndpoints(chat: "https://api.example.com/v1")
    )

    #expect(AgentProviderRouting.resolveRoute(agentId: "codex", provider: magpie) == .direct(protocol: .responses))
    #expect(
      AgentProviderRouting.resolveRoute(agentId: "codex", provider: chatOnly)
        == .convert(agentProtocol: .responses, upstreamProtocol: .chat)
    )
    #expect(
      AgentProviderRouting.resolveRoute(
        agentId: "codex", provider: chatOnly, binding: AgentProviderBinding(providerId: "prov_chat", convert: false))
        == .unavailable(reason: .conversionDisabled)
    )

    let provTarget = SessionProviderTarget.provider(
      providerId: "prov_magpie", protocol: .responses, model: "gpt-6.3-astra")
    let otherProv = SessionProviderTarget.provider(providerId: "prov_chat", protocol: .chat, model: "deepseek-chat")
    #expect(
      AgentProviderRouting.classifySwitch(agentId: "codex", hasTurns: false, current: provTarget, next: .official)
        == .inPlace
    )
    #expect(
      AgentProviderRouting.classifySwitch(agentId: "codex", hasTurns: true, current: provTarget, next: .official)
        == .handoff(reason: .officialBoundary)
    )
    #expect(
      AgentProviderRouting.classifySwitch(agentId: "opencode", hasTurns: true, current: provTarget, next: .official)
        == .sameProtocol
    )
    #expect(
      AgentProviderRouting.classifySwitch(agentId: "codex", hasTurns: true, current: .official, next: provTarget)
        == .sameProtocol
    )
    #expect(
      AgentProviderRouting.classifySwitch(agentId: "codex", hasTurns: true, current: provTarget, next: otherProv)
        == .sameProtocol
    )

    #expect(
      AgentProviderRouting.decideSelection(
        turnBusy: true,
        sessionProvider: SessionProviderView(providerId: "prov_magpie", model: "gpt-6.3-astra", protocol: .responses),
        nextProvider: nil,
        mode: .handoff(reason: .officialBoundary)
      ) == .blockHandoff(reason: .officialBoundary)
    )

    let codexEffort = AgentProviderRouting.resolveEffortOption(
      agentId: "codex",
      providerView: SessionProviderView(providerId: "prov_magpie", model: "gpt-6.3-astra", protocol: .responses),
      providerRecord: magpie
    )
    #expect(codexEffort?.id == "reasoning_effort")
    #expect(codexEffort?.choices?.map(\.value) == ["low", "medium", "high", "xhigh"])

    let customEffort = AgentProviderRouting.resolveEffortOption(
      agentId: "codex",
      providerView: SessionProviderView(providerId: "prov_magpie", model: "custom-tiers", protocol: .responses),
      providerRecord: magpie,
      pickedValue: "xhigh"
    )
    #expect(customEffort?.choices?.map(\.value) == ["low", "high"])
    #expect(customEffort?.stringValue == "high")

    let noThinkEffort = AgentProviderRouting.resolveEffortOption(
      agentId: "codex",
      providerView: SessionProviderView(providerId: "prov_magpie", model: "fast-no-think", protocol: .responses),
      providerRecord: magpie
    )
    #expect(noThinkEffort == nil)

    let encoded = AgentProviderRouting.encodeProviderModelChoice(providerId: "prov/a", modelId: "gpt-6.3-astra")
    let decoded = AgentProviderRouting.decodeProviderModelChoice(encoded)
    #expect(decoded?.providerId == "prov/a")
    #expect(decoded?.modelId == "gpt-6.3-astra")
  }

  @Test func decodesAndTogglesOfficialDisabledAndResolvesUsableDefaults() async throws {
    // Missing field stays backward-compatible and encodes without officialDisabled.
    let legacyJSON: JSONValue = [
      "bindings": [["providerId": "prov_a", "mainModel": "model-main"]]
    ]
    let legacy = try legacyJSON.decode(as: AgentProvidersConfig.self)
    #expect(legacy.officialDisabled == nil)
    #expect(legacy.isOfficialDisabled == false)
    let legacyEncoded = try JSONValue(encoding: legacy)
    #expect(legacyEncoded["officialDisabled"] == nil)

    // Explicit true survives round-trip encoding/decoding.
    let disabledJSON: JSONValue = [
      "bindings": [["providerId": "prov_a"]],
      "defaultSelection": ["kind": "provider", "providerId": "prov_a", "model": "model-enabled"],
      "officialDisabled": true,
    ]
    let disabledCfg = try disabledJSON.decode(as: AgentProvidersConfig.self)
    #expect(disabledCfg.officialDisabled == true)
    #expect(disabledCfg.isOfficialDisabled == true)
    let disabledEncoded = try JSONValue(encoding: disabledCfg)
    #expect(disabledEncoded["officialDisabled"] == .bool(true))

    let falseJSON: JSONValue = [
      "bindings": [],
      "officialDisabled": false,
    ]
    let falseCfg = try falseJSON.decode(as: AgentProvidersConfig.self)
    #expect(falseCfg.officialDisabled == false)
    #expect(falseCfg.isOfficialDisabled == false)

    // RPC: agentProviders.setOfficialDisabled
    let channel = StubChannel([
      "agentProviders.setOfficialDisabled": disabledJSON
    ])
    let client = HostClient(channel: channel)
    let updated = try await client.setAgentOfficialDisabled(agentId: "claude-code", disabled: true)
    #expect(updated?.isOfficialDisabled == true)
    #expect(updated?.defaultSelection?.providerId == "prov_a")
    let rpc = try #require(channel.requests.first { $0.method == "agentProviders.setOfficialDisabled" })
    #expect(rpc.params["agentId"] == .string("claude-code"))
    #expect(rpc.params["disabled"] == .bool(true))

    // hasUsableBoundProvider & resolveDefaultProvider fallback priority.
    let anthropicProvider = HostModelProvider(
      id: "prov_anth",
      name: "Anthropic Relay",
      endpoints: ProviderEndpoints(anthropic: "https://relay.example.com/anthropic"),
      models: [
        ProviderModel(id: "m-disabled", enabled: false, source: .synced),
        ProviderModel(id: "m-enabled", enabled: true, source: .synced),
      ]
    )
    let chatOnlyProvider = HostModelProvider(
      id: "prov_chat",
      name: "Chat Only",
      endpoints: ProviderEndpoints(chat: "https://chat.example.com/v1"),
      models: [ProviderModel(id: "chat-only-model", enabled: false, source: .custom)]
    )

    #expect(
      AgentProviderRouting.hasUsableBoundProvider(
        agentId: "claude-code",
        config: AgentProvidersConfig(bindings: [AgentProviderBinding(providerId: "prov_anth")]),
        providers: [anthropicProvider]
      ) == true
    )
    #expect(
      AgentProviderRouting.hasUsableBoundProvider(
        agentId: "claude-code",
        config: AgentProvidersConfig(bindings: [AgentProviderBinding(providerId: "prov_chat", convert: false)]),
        providers: [chatOnlyProvider]
      ) == false
    )
    #expect(
      AgentProviderRouting.hasUsableBoundProvider(
        agentId: "claude-code",
        config: AgentProvidersConfig(bindings: [AgentProviderBinding(providerId: "missing")]),
        providers: [anthropicProvider]
      ) == false
    )
    #expect(
      AgentProviderRouting.hasUsableBoundProvider(
        agentId: "cursor",
        config: AgentProvidersConfig(bindings: [AgentProviderBinding(providerId: "prov_anth")]),
        providers: [anthropicProvider]
      ) == false
    )

    // When official is enabled, empty or .official defaultSelection stays nil (official).
    let normalCfg = AgentProvidersConfig(
      bindings: [AgentProviderBinding(providerId: "prov_anth")],
      defaultSelection: .official(model: "claude-sonnet"),
      officialDisabled: nil
    )
    #expect(
      AgentProviderRouting.resolveDefaultProvider(
        agentId: "claude-code", config: normalCfg, providers: [anthropicProvider]
      ) == nil
    )

    // When officialDisabled is true and defaultSelection is nil or .official, pick first usable bound provider.
    let disabledNoMain = AgentProvidersConfig(
      bindings: [AgentProviderBinding(providerId: "prov_anth")],
      defaultSelection: .official(model: "claude-sonnet"),
      officialDisabled: true
    )
    let resolvedEnabled = try #require(
      AgentProviderRouting.resolveDefaultProvider(
        agentId: "claude-code", config: disabledNoMain, providers: [anthropicProvider]
      )
    )
    #expect(resolvedEnabled.providerId == "prov_anth")
    #expect(resolvedEnabled.model == "m-enabled")
    #expect(resolvedEnabled.protocol == .anthropic)

    // Prefer binding.mainModel over enabled model.
    let disabledWithMain = AgentProvidersConfig(
      bindings: [AgentProviderBinding(providerId: "prov_anth", mainModel: "preferred-main")],
      defaultSelection: nil,
      officialDisabled: true
    )
    let resolvedMain = try #require(
      AgentProviderRouting.resolveDefaultProvider(
        agentId: "claude-code", config: disabledWithMain, providers: [anthropicProvider]
      )
    )
    #expect(resolvedMain.model == "preferred-main")

    // Fall back to first model when none are enabled.
    let disabledDisabledModel = AgentProvidersConfig(
      bindings: [AgentProviderBinding(providerId: "prov_chat")],
      defaultSelection: .provider("stale_removed", model: "gone"),
      officialDisabled: true
    )
    let resolvedFirst = try #require(
      AgentProviderRouting.resolveDefaultProvider(
        agentId: "claude-code", config: disabledDisabledModel, providers: [chatOnlyProvider]
      )
    )
    #expect(resolvedFirst.providerId == "prov_chat")
    #expect(resolvedFirst.model == "chat-only-model")
    #expect(resolvedFirst.protocol == .chat)

    // When officialDisabled is true and no bound providers exist, returns nil.
    #expect(
      AgentProviderRouting.resolveDefaultProvider(
        agentId: "claude-code",
        config: AgentProvidersConfig(bindings: [], officialDisabled: true),
        providers: [anthropicProvider]
      ) == nil
    )
  }

  @Test func resolvesPiCustomProviderEffortLevels() throws {
    let defaultPiLevels = ["off", "minimal", "low", "medium", "high"]

    let unspecifiedModel = ProviderModel(id: "relay-unspecified", reasoning: nil, enabled: true, source: .synced)
    let reasoningTrueModel = ProviderModel(id: "relay-thinking", reasoning: true, enabled: true, source: .synced)
    let reasoningFalseModel = ProviderModel(id: "relay-fast", reasoning: false, enabled: true, source: .synced)
    let maxOnlyModel = ProviderModel(
      id: "relay-max", reasoningLevels: ["low", "high", "max"], enabled: true, source: .custom)
    let fullMaxModel = ProviderModel(
      id: "relay-full-max", reasoningLevels: ["none", "low", "xhigh", "max"], enabled: true, source: .custom)

    // effortLevels for Pi across reasoning states and explicit reasoningLevels.
    #expect(AgentProviderRouting.effortLevels(for: "pi", model: nil) == defaultPiLevels)
    #expect(AgentProviderRouting.effortLevels(for: "pi", model: unspecifiedModel) == defaultPiLevels)
    #expect(AgentProviderRouting.effortLevels(for: "pi~work", model: reasoningTrueModel) == defaultPiLevels)
    #expect(AgentProviderRouting.effortLevels(for: "pi", model: reasoningFalseModel) == [])
    #expect(AgentProviderRouting.effortLevels(for: "pi", model: maxOnlyModel) == ["low", "high", "max"])
    #expect(AgentProviderRouting.effortLevels(for: "pi", model: fullMaxModel) == ["off", "low", "xhigh", "max"])

    let provider = HostModelProvider(
      id: "prov_relay",
      name: "Relay",
      endpoints: ProviderEndpoints(anthropic: "https://relay.example.com/anthropic"),
      models: [unspecifiedModel, reasoningTrueModel, reasoningFalseModel, maxOnlyModel, fullMaxModel]
    )

    let unspecifiedOption = try #require(
      AgentProviderRouting.resolveEffortOption(
        agentId: "pi",
        providerView: SessionProviderView(providerId: "prov_relay", model: "relay-unspecified", protocol: .anthropic),
        providerRecord: provider
      )
    )
    #expect(unspecifiedOption.id == "thought_level")
    #expect(unspecifiedOption.name == "Thinking")
    #expect(unspecifiedOption.choices?.map(\.value) == defaultPiLevels)
    #expect(unspecifiedOption.stringValue == "medium")

    let reasoningTrueOption = try #require(
      AgentProviderRouting.resolveEffortOption(
        agentId: "pi",
        providerView: SessionProviderView(providerId: "prov_relay", model: "relay-thinking", protocol: .anthropic),
        providerRecord: provider
      )
    )
    #expect(reasoningTrueOption.choices?.map(\.value) == defaultPiLevels)
    #expect(reasoningTrueOption.stringValue == "medium")

    let reasoningFalseOption = AgentProviderRouting.resolveEffortOption(
      agentId: "pi",
      providerView: SessionProviderView(providerId: "prov_relay", model: "relay-fast", protocol: .anthropic),
      providerRecord: provider
    )
    #expect(reasoningFalseOption == nil)

    let maxOption = try #require(
      AgentProviderRouting.resolveEffortOption(
        agentId: "pi",
        providerView: SessionProviderView(providerId: "prov_relay", model: "relay-full-max", protocol: .anthropic),
        providerRecord: provider,
        pickedValue: "max"
      )
    )
    #expect(maxOption.choices?.map(\.value) == ["off", "low", "xhigh", "max"])
    #expect(maxOption.stringValue == "max")
  }

  @Test func keepsCodexModesAboveTheLevelsAProviderLists() throws {
    func levels(_ marks: [String: JSONValue], listed: [String], own: [String]) throws -> [String]? {
      var json: [String: JSONValue] = [
        "id": "gpt", "enabled": true, "source": "synced", "reasoning": true,
        "reasoningLevels": .array(listed.map { .string($0) }),
      ]
      json.merge(marks) { $1 }
      let model = try JSONDecoder().decode(ProviderModel.self, from: JSONEncoder().encode(JSONValue.object(json)))
      let known = ConfigOption(
        id: "reasoning_effort", name: "Reasoning effort", description: nil, category: .thoughtLevel, type: "select",
        value: .string("medium"), choices: own.map { ConfigOption.Choice(value: $0, name: $0) }, idleOnly: nil)
      return AgentProviderRouting.resolveEffortOption(
        agentId: "codex",
        providerView: SessionProviderView(providerId: "relay", model: "gpt", protocol: .responses),
        providerRecord: HostModelProvider(
          id: "relay", name: "Relay", endpoints: ProviderEndpoints(responses: "https://relay.example.com/v1"),
          models: [model]),
        knownLevels: own.isEmpty ? [:] : ["gpt": known]
      )?.choices?.map(\.value)
    }
    let listed = ["low", "medium", "high", "xhigh", "max"]
    let own = listed + ["ultra", "persistent"]

    #expect(try levels([:], listed: listed, own: own) == own)
    #expect(try levels(["userModified": true, "onlyTicked": true], listed: listed, own: own) == own)
    #expect(try levels(["userModified": true, "edits": ["name": true]], listed: listed, own: own) == own)
    // Levels the user set, a list that ends below them, and a model Codex does not know.
    #expect(try levels(["userModified": true, "edits": ["reasoning": true]], listed: listed, own: own) == listed)
    #expect(try levels(["userModified": true, "edits": ["reasoning": "maybe"]], listed: listed, own: own) == listed)
    #expect(try levels(["userModified": true], listed: listed, own: own) == listed)
    #expect(try levels([:], listed: ["low", "high"], own: own) == ["low", "high"])
    #expect(try levels([:], listed: listed, own: []) == listed)
  }

  @Test func resolveEffortOptionGuardsDegenerateKnownLevelsAndFallback() throws {
    let defaultPiLevels = ["off", "minimal", "low", "medium", "high"]

    func selectOption(_ values: [String], current: String, type: String = "select") -> ConfigOption {
      ConfigOption(
        id: "thought_level",
        name: "Thinking",
        description: nil,
        category: .thoughtLevel,
        type: type,
        value: .string(current),
        choices: values.map { ConfigOption.Choice(value: $0, name: "Thinking: \($0)") },
        idleOnly: nil
      )
    }

    let degenerateOff = selectOption(["off"], current: "off")
    let degenerateNone = selectOption(["none"], current: "none")
    let degenerateMixed = selectOption(["", "  OFF  ", "None", "default"], current: "default")
    let nonSelect = selectOption(["low", "high"], current: "low", type: "boolean")
    let usableKnown = selectOption(["off", "low", "high"], current: "low")

    #expect(AgentProviderRouting.hasUsableEffortChoices(nil) == false)
    #expect(AgentProviderRouting.hasUsableEffortChoices(selectOption([], current: "")) == false)
    #expect(AgentProviderRouting.hasUsableEffortChoices(degenerateOff) == false)
    #expect(AgentProviderRouting.hasUsableEffortChoices(degenerateNone) == false)
    #expect(AgentProviderRouting.hasUsableEffortChoices(degenerateMixed) == false)
    #expect(AgentProviderRouting.hasUsableEffortChoices(nonSelect) == false)
    #expect(AgentProviderRouting.hasUsableEffortChoices(usableKnown) == true)

    let provider = HostModelProvider(
      id: "prov_relay",
      name: "Relay",
      endpoints: ProviderEndpoints(anthropic: "https://relay.example.com/anthropic"),
      models: [
        ProviderModel(id: "relay-model", reasoning: nil, enabled: true, source: .synced)
      ]
    )
    let view = SessionProviderView(providerId: "prov_relay", model: "relay-model", protocol: .anthropic)

    // Degenerate cached knownLevels (["off"], ["none"], placeholder-only) fall through to synthesized Pi levels.
    for degenerate in [degenerateOff, degenerateNone, degenerateMixed] {
      let resolved = try #require(
        AgentProviderRouting.resolveEffortOption(
          agentId: "pi",
          providerView: view,
          providerRecord: provider,
          knownLevels: ["relay-model": degenerate]
        )
      )
      #expect(resolved.choices?.map(\.value) == defaultPiLevels)
      #expect(resolved.stringValue == "medium")
    }

    // Usable cached knownLevels are preserved and carry pickedValue.
    let fromKnown = try #require(
      AgentProviderRouting.resolveEffortOption(
        agentId: "pi",
        providerView: view,
        providerRecord: provider,
        knownLevels: ["relay-model": usableKnown],
        pickedValue: "high"
      )
    )
    #expect(fromKnown.choices?.map(\.value) == ["off", "low", "high"])
    #expect(fromKnown.stringValue == "high")

    // Degenerate fallbackOption does not override default synthesized value when pickedValue is nil.
    let withDegenerateFallback = try #require(
      AgentProviderRouting.resolveEffortOption(
        agentId: "pi",
        providerView: view,
        providerRecord: provider,
        fallbackOption: degenerateOff
      )
    )
    #expect(withDegenerateFallback.choices?.map(\.value) == defaultPiLevels)
    #expect(withDegenerateFallback.stringValue == "medium")

    // Usable fallbackOption value carries over when pickedValue is nil.
    let usableFallback = selectOption(["off", "low", "medium", "high"], current: "high")
    let withUsableFallback = try #require(
      AgentProviderRouting.resolveEffortOption(
        agentId: "pi",
        providerView: view,
        providerRecord: provider,
        fallbackOption: usableFallback
      )
    )
    #expect(withUsableFallback.choices?.map(\.value) == defaultPiLevels)
    #expect(withUsableFallback.stringValue == "high")

    // Explicit pickedValue takes precedence even when fallbackOption is degenerate.
    let withPickedAndDegenerateFallback = try #require(
      AgentProviderRouting.resolveEffortOption(
        agentId: "pi",
        providerView: view,
        providerRecord: provider,
        fallbackOption: degenerateOff,
        pickedValue: "high"
      )
    )
    #expect(withPickedAndDegenerateFallback.stringValue == "high")
  }
}

@Suite struct SshVaultProtocolTests {
  @Test func decodesFullVaultProbeAuditAndForwards() async throws {
    let channel = StubChannel([
      "sshVault.get": [
        "enabled": true,
        "plainTextSecrets": false,
        "servers": [
          [
            "id": "srv_prod",
            "alias": "prod-api-01",
            "host": "10.0.1.24",
            "port": 2222,
            "username": "deploy",
            "groups": ["prod", "api"],
            "tier": "production",
            "note": "Primary API",
            "jumpServerId": "srv_bastion",
            "credentialId": "cred_1",
            "hostKey": [
              "algorithm": "ssh-ed25519",
              "fingerprint": "SHA256:abcdef123456",
              "verifiedAt": 1_762_000_000_000,
            ],
            "updatedAt": 1_762_000_000_000,
          ]
        ],
        "credentials": [
          [
            "id": "cred_1",
            "name": "deploy-ed25519",
            "authType": "managed_key",
            "keyAlgorithm": "ssh-ed25519",
            "keyFingerprint": "SHA256:key9876",
            "hasPassphrase": true,
            "updatedAt": 1_762_000_000_000,
          ]
        ],
      ],
      "ssh.probeServers": [
        [
          "serverId": "srv_prod",
          "alias": "prod-api-01",
          "host": "10.0.1.24",
          "port": 2222,
          "username": "deploy",
          "status": "mismatch",
          "algorithm": "ssh-ed25519",
          "fingerprint": "SHA256:NEWKEY",
          "expectedAlgorithm": "ssh-ed25519",
          "expectedFingerprint": "SHA256:abcdef123456",
          "latencyMs": 32.8,
        ]
      ],
      "sshVault.queryAudit": [
        [
          "id": "aud_1",
          "timestamp": 1_762_000_100_000,
          "hostName": "Mac Studio",
          "sessionId": "sess_1",
          "agentName": "Claude Code",
          "action": "exec",
          "servers": ["prod-api-01"],
          "tier": "production",
          "command": "systemctl status api",
          "summary": "Ran command",
          "exitCodes": ["prod-api-01": 0],
          "ok": true,
        ]
      ],
      "sshVault.exportAudit": "{\"id\":\"aud_1\"}\n",
      "ssh.listForwards": [
        [
          "id": "fwd_1",
          "sessionId": "sess_1",
          "serverId": "srv_prod",
          "serverAlias": "prod-api-01",
          "remoteHost": "127.0.0.1",
          "remotePort": 5432,
          "localHost": "127.0.0.1",
          "localPort": 15432,
          "previewUrl": "http://127.0.0.1:15432",
          "createdAt": 1_762_000_200_000,
        ]
      ],
    ])
    let client = HostClient(channel: channel)

    let snapshot = try await client.sshVaultDetails()
    #expect(snapshot.enabled == true)
    #expect(snapshot.activeServers.count == 1)
    #expect(snapshot.activeServers[0].endpoint == "deploy@10.0.1.24:2222")
    #expect(snapshot.activeServers[0].tier == .production)
    #expect(snapshot.activeCredentials.count == 1)
    #expect(snapshot.activeCredentials[0].authType == .managedKey)

    let probes = try await client.probeSshServers(["srv_prod"])
    #expect(probes.count == 1)
    #expect(probes[0].status == .mismatch)
    #expect(probes[0].latencyMs == 33)
    #expect(probes[0].expectedFingerprint == "SHA256:abcdef123456")

    let audit = try await client.querySshAudit(SshAuditQuery(action: .exec, limit: 50))
    #expect(audit.count == 1)
    #expect(audit[0].action == .exec)
    #expect(audit[0].command == "systemctl status api")

    let jsonl = try await client.exportSshAudit()
    #expect(jsonl.contains("aud_1"))

    let forwards = try await client.listSshForwards()
    #expect(forwards.count == 1)
    #expect(forwards[0].localPort == 15432)
  }

  @Test func encodesUpsertInputsWithNullOptionals() {
    let server = SshServerUpsertInput(
      alias: "staging", host: "192.168.1.5", port: 22, username: "ubuntu", tier: .standard)
    let json = server.json
    #expect(json["alias"] == .string("staging"))
    #expect(json["jumpServerId"] == .null)
    #expect(json["credentialId"] == .null)

    let cred = SshCredentialUpsertInput(
      name: "1Pass", authType: .sshAgent, agentProvider: .onePassword, agentSocketPath: "/tmp/agent.sock")
    let credJson = cred.json
    #expect(credJson["authType"] == .string("ssh_agent"))
    #expect(credJson["agentProvider"] == .string("1password"))
  }
}

@Suite struct ThemesProtocolAndColorTests {
  @Test func decodesThemesAndCatalogAndResolvesFallbacks() async throws {
    let channel = StubChannel([
      "themes.get": [
        "installed": [
          [
            "id": "nord",
            "catalog": "nord",
            "theme": [
              "name": "Nord",
              "author": "Arctic Ice Studio",
              "version": "1.0.0",
              "light": [
                "colors": [
                  "bg-app": "#eceff4",
                  "bg-surface": "#e5e9f0",
                  "border-default": "#d8dee9",
                  "attention": "#5e81ac",
                  "text-primary": "#2e3440",
                ]
              ],
              "dark": [
                "colors": [
                  "bg-app": "#2e3440",
                  "bg-surface": "#3b4252",
                  "attention": "#88c0d0",
                  "text-primary": "#eceff4",
                ]
              ],
            ],
            "ignored": [],
          ]
        ],
        "failed": [],
      ]
    ])
    let client = HostClient(channel: channel)

    let themes = try await client.hostThemes()
    #expect(themes.installed.count == 1)
    let nord = try #require(themes.installed.first)
    let resolvedLight = try #require(nord.theme.light).resolvedColors()
    #expect(resolvedLight["bg-raised"] == "#e5e9f0")
    #expect(resolvedLight["track"] == "#d8dee9")
    #expect(resolvedLight["control-on"] == "#5e81ac")
    #expect(resolvedLight["switch-on"] == "#5e81ac")
    #expect(resolvedLight["code-inline"] == "#2e3440")
  }

  @Test func parsesCssColorsAcrossFormats() throws {
    let hex6 = try #require(ThemeColorRGBA.parse("#E85D04"))
    #expect(abs(hex6.r - 0xE8 / 255.0) < 0.001)
    #expect(abs(hex6.g - 0x5D / 255.0) < 0.001)
    #expect(abs(hex6.b - 0x04 / 255.0) < 0.001)
    #expect(hex6.a == 1)

    let hex3 = try #require(ThemeColorRGBA.parse("#0f8"))
    #expect(hex3.r == 0)
    #expect(hex3.g == 1)
    #expect(abs(hex3.b - 0x88 / 255.0) < 0.001)

    let hex8 = try #require(ThemeColorRGBA.parse("#ff000080"))
    #expect(hex8.r == 1)
    #expect(abs(hex8.a - 0x80 / 255.0) < 0.001)

    let rgba = try #require(ThemeColorRGBA.parse("rgba(255, 128, 0, 0.5)"))
    #expect(rgba.r == 1)
    #expect(abs(rgba.g - 128.0 / 255.0) < 0.001)
    #expect(rgba.a == 0.5)

    let rgbSlash = try #require(ThemeColorRGBA.parse("rgb(100% 0% 50% / 25%)"))
    #expect(rgbSlash.r == 1)
    #expect(rgbSlash.g == 0)
    #expect(abs(rgbSlash.b - 0.5) < 0.001)
    #expect(abs(rgbSlash.a - 0.25) < 0.001)

    let hsl = try #require(ThemeColorRGBA.parse("hsl(120deg 100% 50%)"))
    #expect(hsl.r < 0.01)
    #expect(hsl.g > 0.99)
    #expect(hsl.b < 0.01)

    let oklch = try #require(ThemeColorRGBA.parse("oklch(0.65 0.15 50)"))
    #expect(oklch.r > oklch.b)
    #expect(oklch.a == 1)

    let transparent = try #require(ThemeColorRGBA.parse("transparent"))
    #expect(transparent.a == 0)

    #expect(ThemeColorRGBA.parse("not-a-color") == nil)
    #expect(ThemeColorRGBA.parse("#12345") == nil)
  }
}

@Suite struct ExtendedAdminAndSyncTests {
  @Test func decodesSyncStateWithAndWithoutPendingApprovals() throws {
    let minimal: JSONValue = [
      "enabled": true,
      "status": "idle",
      "plan": "pro",
      "cloudOff": false,
      "keyInitialized": true,
      "vaultGeneration": 2,
      "objectCount": 40,
      "syncedDomainCount": 12,
      "usedBytes": 1024,
      "coreDomains": ["settings": true],
      "optionalDomains": ["routines": false],
      "backendId": "official",
      "availableBackends": [],
      "relayPushEnabled": true,
      "onlinePeers": [],
    ]
    let decodedMinimal = try minimal.decode(as: HostConfigSyncState.self)
    #expect(decodedMinimal.pendingApprovals.isEmpty)
    #expect(decodedMinimal.conflicts.isEmpty)
    #expect(decodedMinimal.handoff == nil)
    #expect(decodedMinimal.pendingAttentionCount == 0)

    let withPending: JSONValue = [
      "enabled": true,
      "status": "idle",
      "plan": "pro",
      "cloudOff": false,
      "keyInitialized": true,
      "vaultGeneration": 2,
      "objectCount": 40,
      "syncedDomainCount": 12,
      "usedBytes": 1024,
      "coreDomains": ["settings": true],
      "optionalDomains": ["routines": false],
      "backendId": "official",
      "availableBackends": [],
      "relayPushEnabled": true,
      "onlinePeers": [],
      "pendingApprovals": [
        [
          "id": "gate_1",
          "kind": "mcp_server",
          "domain": "mcp",
          "itemId": "mcp-postgres",
          "summary": "postgres",
          "command": "npx",
          "args": ["-y", "@modelcontextprotocol/server-postgres"],
          "checksum": "abc",
          "status": "pending",
          "createdAt": 1000,
          "updatedAt": 1000,
        ]
      ],
      "conflicts": [
        [
          "id": "conf_1",
          "domain": "memory",
          "itemId": "m1",
          "title": "deploy-rules.md",
          "detectedAt": 1000,
          "localUpdatedAt": 1000,
          "remoteUpdatedAt": 1001,
          "localDeviceName": "Mac Studio",
          "remoteDeviceName": "MacBook Air",
          "localPreview": "a",
          "remotePreview": "b",
        ]
      ],
      "handoff": [
        "requestId": "req_1",
        "direction": "incoming",
        "peerDeviceId": "dev_2",
        "peerDeviceName": "MacBook Air",
        "viaLabel": "Official relay · Tokyo",
        "sasCode": "482 917",
        "createdAt": 1000,
        "expiresAt": 9999,
        "status": "pending",
      ],
    ]
    let decodedPending = try withPending.decode(as: HostConfigSyncState.self)
    #expect(decodedPending.activePendingApprovals.count == 1)
    #expect(decodedPending.activePendingApprovals[0].fullCommandLine == "npx -y @modelcontextprotocol/server-postgres")
    #expect(decodedPending.conflicts.count == 1)
    #expect(decodedPending.activeHandoff?.sasCode == "482 917")
    #expect(decodedPending.pendingAttentionCount == 3)
  }

  @Test func encodesExtendedHostSettingsPatchFields() {
    let patch = HostSettingsPatch()
      .defaultAgent("claude-code")
      .directWeb(true)
      .preventSleep("ac")
      .relayRegions(["tokyo", "singapore"])
    #expect(patch.json["general"]?["defaultAgent"] == .string("claude-code"))
    #expect(patch.json["remote"]?["direct"]?["web"] == .bool(true))
    #expect(patch.json["remote"]?["preventSleep"] == .string("ac"))
    #expect(patch.json["remote"]?["relayRegions"] == .array([.string("tokyo"), .string("singapore")]))
  }
}
