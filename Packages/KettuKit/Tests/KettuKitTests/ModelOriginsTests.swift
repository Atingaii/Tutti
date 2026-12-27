import Testing

@testable import KettuKit

@Suite struct ModelOriginsTests {
  private func row(
    _ source: String, _ modelId: String, _ name: String, id: String? = nil, address: String = ""
  ) -> ModelOrigins.Item {
    let sourceId = id ?? source
    return .init(
      id: "\(sourceId):\(modelId)", name: name, modelId: modelId, sourceId: sourceId, sourceName: source,
      sourceAddress: address)
  }

  private func read(_ items: [ModelOrigins.Item]) -> [String] {
    let origins = ModelOrigins.resolve(items)
    return items.map { origins[$0.id]?.words ?? "missing" }
  }

  @Test func namesTheSourceAndUpstreamOfEveryModelOfAGatewayWithSeveral() {
    let items = [
      row("Magpie", "opencode/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
      row("Magpie", "workbuddy/deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
      row("Magpie", "workbuddy/minimax-m4", "MiniMax-M4"),
      row("Magpie", "auto", "Auto"),
      row("DeepSeek", "deepseek-v4.1-flash", "DeepSeek V4.1 Flash"),
    ]
    #expect(
      read(items) == ["Magpie · opencode", "Magpie · workbuddy", "Magpie · workbuddy", "Magpie", "DeepSeek"])
    // A model reads the same whichever others are listed.
    #expect(read(Array(items.dropFirst(2))) == ["Magpie · workbuddy", "Magpie", "DeepSeek"])
  }

  @Test func leavesOutTheUpstreamOfASourceWithOne() {
    #expect(
      read([
        row("Fireworks", "accounts/fireworks/models/glm-5", "GLM-5"),
        row("Fireworks", "accounts/fireworks/models/kimi-k3", "Kimi K3"),
        row("Claude Ultra", "claude-opus-5-6", "Opus 5.6", id: ""),
        row("OpenRouter", "openrouter/anthropic/claude-opus-5.6", "Opus 5.6"),
        row("OpenRouter", "openrouter/z-ai/glm-5", "GLM-5"),
      ]) == ["Fireworks", "Fireworks", "Claude Ultra", "OpenRouter · anthropic", "OpenRouter · z-ai"])
  }

  @Test func tellsApartModelsOfOneNameAndOneUpstreamOrSource() {
    #expect(
      read([
        row("Magpie", "qoder/m4-fast", "MiniMax-M4"),
        row("Magpie", "qoder/m4-pro", "MiniMax-M4"),
        row("Magpie", "wb/m4", "MiniMax-M4"),
        row("Proxy", "glm-5", "GLM-5", id: "p1", address: "a.example.com"),
        row("proxy", "glm-5", "GLM-5", id: "p2", address: "b.example.com"),
        row("Relay", "glm-5", "GLM-5", id: "r1", address: "c.example.com"),
        row("Relay", "glm-5", "GLM-5", id: "r2", address: "c.example.com"),
      ]) == [
        "Magpie · qoder/m4-fast", "Magpie · qoder/m4-pro", "Magpie · wb", "Proxy · a.example.com",
        "proxy · b.example.com", "Relay · r1", "Relay · r2",
      ])
  }

  @Test func readsAGatewayInTheAgentsSettingsLikeAProvider() {
    let choices: [ConfigOption.Choice] = [
      .init(value: "opencode/glm-5.4[1m]", name: "GLM-5.4 · opencode (1M context)", description: "Coding · via magpie"),
      .init(value: "qoder/glm-5.4", name: "GLM-5.4 · qoder", description: "via magpie"),
    ]
    let own = OwnModels(
      choices, account: AgentAccount(kind: "gateway", label: "Custom model gateway"), official: "Official")
    #expect(own.viaGateway && !own.several)
    #expect(own.models.map(\.name) == ["GLM-5.4", "GLM-5.4"])
    #expect(own.models.map(\.qualifier) == ["1M context", ""])
    #expect(read(own.items) == ["Magpie · opencode", "Magpie · qoder"])
    // The models tell of it before the account is known.
    #expect(OwnModels(choices, account: nil, official: "Official").viaGateway)
  }

  @Test func namesTheProvidersAnAgentSignedInToAndThePlanOfItsAccount() {
    let signedIn = OwnModels(
      [
        .init(value: "openrouter/anthropic/opus", name: "OpenRouter/Opus 5.6"),
        .init(value: "openrouter/z-ai/glm", name: "GLM-5.4", group: "OpenRouter"),
        .init(value: "deepseek/chat", name: "DeepSeek V4.1", group: "DeepSeek", modelId: "chat"),
      ], account: nil, official: "Official")
    #expect(signedIn.several)
    #expect(signedIn.models.map(\.name) == ["Opus 5.6", "GLM-5.4", "DeepSeek V4.1"])
    #expect(read(signedIn.items) == ["OpenRouter · anthropic", "OpenRouter · z-ai", "DeepSeek"])

    let plan = OwnModels(
      [
        .init(value: "default", name: "Default (recommended)"),
        .init(value: "opus", name: "Opus 5.6"),
        .init(value: "opus[1m]", name: "Opus 5.6 (1M context)"),
        .init(value: "claude-opus-5-5", name: "Opus 5.5", group: "Older models"),
      ], account: AgentAccount(kind: "account", label: "Claude Max", tier: "20x"), official: "Official")
    #expect(!plan.several)
    #expect(plan.models.map(\.name) == ["Default", "Opus 5.6", "Opus 5.6", "Opus 5.5"])
    #expect(plan.models.map(\.qualifier) == ["recommended", "", "1M context", ""])
    // Two sizes of one model are told apart by their names.
    #expect(read(plan.items) == ["Claude Ultra", "Claude Ultra", "Claude Ultra", "Claude Ultra"])
  }

  @Test func readsAProvidersAddress() {
    #expect(ProviderEndpoints(anthropic: "http://127.0.0.1:8317/v1").address == "127.0.0.1:8317")
    #expect(ProviderEndpoints(chat: " api.example.com/v1 ").address == "api.example.com")
    #expect(ProviderEndpoints().address == "")
  }
}
