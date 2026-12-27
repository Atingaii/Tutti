import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// Keeps what each agent uses, as a host does, and can turn requests away.
private final class ProvidersChannel: HostChannel {
  private let agents: Mutex<[String: [JSONValue]]>
  private let asked = Mutex<[(method: String, params: JSONValue)]>([])
  private let refuses: Set<String>

  init(_ agents: [String: [JSONValue]], refuses: Set<String> = []) {
    self.agents = Mutex(agents)
    self.refuses = refuses
  }

  var writes: [(method: String, params: JSONValue)] {
    asked.withLock { $0.filter { $0.method != "agentProviders.listAll" } }
  }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    let agent = params["agentId"]?.stringValue ?? ""
    if refuses.contains(method) || refuses.contains(agent) {
      throw HostRequestError(code: "refused", message: "No")
    }
    guard method != "agentProviders.listAll" else {
      return .object(agents.withLock { $0.mapValues { ["bindings": .array($0)] } })
    }
    return agents.withLock { agents in
      if method == "agentProviders.setSelected", case .array(let next)? = params["selections"] {
        agents[agent] = next
      } else {
        agents[agent]?.removeAll { $0["providerId"] == params["providerId"] }
      }
      return ["bindings": .array(agents[agent] ?? [])]
    }
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

@Suite struct ProviderAgentsTests {
  @Test func keepsTheAgentsOtherProviders() async throws {
    let other: JSONValue = ["providerId": "own", "mainModel": "m1", "fastModel": "m2", "contextWindow": 64000]
    let channel = ProvidersChannel(["codex": [other]])
    let client = HostClient(channel: channel)

    let on = try await client.setProvider("relay", on: true, for: ["codex", "pi"])
    #expect(on.failures.isEmpty)
    #expect(on.configs["codex"]?.bindings.map(\.providerId) == ["own", "relay"])
    #expect(on.configs["codex"]?.bindings.first?.fastModel == "m2")
    #expect(on.configs["codex"]?.bindings.first?.contextWindow == 64000)
    #expect(on.configs["pi"]?.bindings.map(\.providerId) == ["relay"])

    let off = try await client.setProvider("relay", on: false, for: ["codex", "pi"])
    #expect(off.configs["codex"]?.bindings.map(\.providerId) == ["own"])
    #expect(off.configs["pi"]?.bindings.isEmpty == true)
  }

  @Test func writesNothingWhenTheListsCannotBeRead() async throws {
    let channel = ProvidersChannel(["codex": [["providerId": "own"]]], refuses: ["agentProviders.listAll"])
    await #expect(throws: HostRequestError.self) {
      _ = try await HostClient(channel: channel).setProvider("relay", on: true, for: ["codex"])
    }
    #expect(channel.writes.isEmpty)
  }

  @Test func namesTheAgentsItDidNotWorkFor() async throws {
    let channel = ProvidersChannel([:], refuses: ["codex"])
    let change = try await HostClient(channel: channel).setProvider("relay", on: true, for: ["codex", "pi"])
    #expect(change.configs.keys.sorted() == ["pi"])
    #expect(change.failures.keys.sorted() == ["codex"])
  }

  @Test func turnsConversionOnAgainInPlace() async throws {
    let channel = ProvidersChannel(["codex": [["providerId": "relay", "convert": false], ["providerId": "own"]]])
    let change = try await HostClient(channel: channel).setProvider("relay", on: true, for: ["codex"])
    #expect(change.configs["codex"]?.bindings.map(\.providerId) == ["relay", "own"])
    #expect(change.configs["codex"]?.bindings.first?.convert == true)
  }

  @Test func routesEveryAgentTheHostDoes() {
    func route(_ agent: String, _ endpoints: ProviderEndpoints, model: String? = nil) -> ProviderRoute {
      AgentProviderRouting.resolveRoute(
        agentId: agent, provider: HostModelProvider(id: "p", name: "P", endpoints: endpoints),
        model: model.map { ProviderModel(id: $0, enabled: true, source: .custom) })
    }
    let chat = ProviderEndpoints(chat: "https://relay.example.com/v1")
    let anthropic = ProviderEndpoints(anthropic: "https://relay.example.com/anthropic")
    let gemini = ProviderEndpoints(gemini: "https://relay.example.com/v1beta")
    #expect(route("kimi~work", chat) == .direct(protocol: .chat))
    #expect(route("claude-code", chat) == .convert(agentProtocol: .anthropic, upstreamProtocol: .chat))
    #expect(route("hermes", anthropic) == .convert(agentProtocol: .chat, upstreamProtocol: .anthropic))
    #expect(route("glm", chat) == .convert(agentProtocol: .chat, upstreamProtocol: .chat))
    #expect(route("pi", gemini) == .unavailable(reason: .noCompatibleProtocol))
    #expect(route("cursor", chat) == .unavailable(reason: .unsupportedAgent))
    #expect(
      route("stakpak", chat, model: "claude-opus") == .convert(agentProtocol: .anthropic, upstreamProtocol: .chat))
    #expect(!AgentProviderRouting.takesModel("deepseek-chat", agentId: "stakpak"))
  }
}
