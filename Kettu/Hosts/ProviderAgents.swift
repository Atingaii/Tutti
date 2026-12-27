import KettuKit
import SwiftUI

extension HostModel {
  /// The agents a model provider can be on for, in the user's order.
  var agentsTakingProviders: [AgentStatus] {
    orderedAgents.filter { AgentProviderRouting.supportsModelProviders($0.id) && !$0.isOff }
  }

  /// Turns a provider on or off for agents. Answers with what they use now and, when it did not
  /// work for some, a line that names them.
  func switchProvider(
    _ provider: HostModelProvider, on: Bool, for agentIds: [String]
  ) async throws -> (configs: [String: AgentProvidersConfig], failure: String?) {
    let change = try await client.setProvider(provider.id, on: on, for: agentIds)
    let converts = change.configs.contains { agentId, config in
      let binding = config.bindings.first { $0.providerId == provider.id }
      guard let binding,
        case .convert = AgentProviderRouting.resolveRoute(agentId: agentId, provider: provider, binding: binding)
      else { return false }
      return true
    }
    if converts { Task { [client] in await client.prepareProtocolConverter() } }
    await refreshAgentProviders()

    let failed = agentIds.filter { change.failures[$0] != nil }
    guard let first = failed.first, let reason = change.failures[first] else { return (change.configs, nil) }
    let names = failed.map(agentName).formatted(.list(type: .and))
    return (
      change.configs,
      on
        ? String(localized: "Couldn't turn it on for \(names): \(reason)")
        : String(localized: "Couldn't turn it off for \(names): \(reason)")
    )
  }
}

/// The agents a provider will be on for, picked while it is added: small enough to leave the
/// provider's models in sight however many agents there are.
struct ProviderAgentPicks: View {
  let host: HostModel
  let agents: [AgentStatus]
  @Binding var picked: Set<String>

  private var all: Bool { agents.allSatisfy { picked.contains($0.id) } }

  var body: some View {
    Section {
      BotChipFlow(spacing: 8) {
        ForEach(agents) { agent in
          let on = picked.contains(agent.id)
          Button {
            if on { picked.remove(agent.id) } else { picked.insert(agent.id) }
          } label: {
            HStack(spacing: 7) {
              AgentMark(agent.id, size: 17).agentDot(host.agentColor(agent), size: 7)
              Text(verbatim: agent.name).font(Typography.scaled(15, .medium, relativeTo: .subheadline)).lineLimit(1)
            }
            .foregroundStyle(on ? Palette.primaryInk : Palette.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background(on ? Palette.controlTint : Palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(on ? Palette.control.opacity(0.45) : Palette.line, lineWidth: 1) }
            .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      }
      .formBareRow()
    } header: {
      SetHead(title: Text("Agents that use it"), count: agents.count { picked.contains($0.id) }) {
        if agents.count > 1 {
          SetHeadButton(title: all ? Text("Select none") : Text("Select all")) {
            picked = all ? [] : Set(agents.map(\.id))
          }
        }
      }
    } footer: {
      FormFootnoteMark { Text("Optional. You can change it any time on the provider's page.") }
    }
  }
}
