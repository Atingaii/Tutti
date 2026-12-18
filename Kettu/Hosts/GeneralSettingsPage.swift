import KettuKit
import SwiftUI

/// A computer's General settings: whether new sessions get a title, and the model Kettu's own
/// requests ask: a small model of the task's agent, the session's own, or one picked for all.
struct GeneralSettingsPage: View {
  let host: HostModel
  @State private var lightAgents: [LightAgent]?
  @State private var failure: String?

  private var admin: HostAdminModel { host.admin }

  var body: some View {
    Form {
      if let settings = admin.settings {
        Section {
          if !host.setUpAgents.isEmpty {
            Picker(
              selection: Binding(
                get: { settings.general.defaultAgent ?? "" },
                set: { next in setDefaultAgent(next.isEmpty ? nil : next) })
            ) {
              Text("Ask each time").tag("")
              ForEach(host.setUpAgents) { agent in
                Text(verbatim: agent.name).tag(agent.id)
              }
            } label: {
              VStack(alignment: .leading, spacing: 1) {
                Text("Default agent")
                Text("Pre-selected when starting a new session on \(host.displayName).")
                  .font(Typography.facts)
                  .foregroundStyle(Palette.ink3)
              }
            }
          }
          HostSettingSwitch(
            host: host, title: String(localized: "Write titles for new sessions"),
            detail: String(localized: "A short title from the first message."), value: settings.general.sessionTitles
          ) { HostSettingsPatch().sessionTitles($0) }
          if let promptSuggestions = settings.general.promptSuggestions {
            HostSettingSwitch(
              host: host, title: String(localized: "Suggest the next message"),
              detail: String(
                localized:
                  "After a turn, the empty box shows what you might say next. Tap the end button or swipe right to use it; press Tab on a hardware keyboard."
              ),
              value: promptSuggestions
            ) { HostSettingsPatch().promptSuggestions($0) }
          }
        } header: {
          Text("Sessions")
        }
        if let model = settings.general.lightModel { lightModel(model) }
      } else {
        Section { LoadingRow(host: host) }
      }
    }
    .formPage(Text("General"), computer: host)
    .failureAlert($failure)
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      // A host before 0.1.13 cannot pin a model: the choice is left out.
      lightAgents = try? await host.client.lightAgents()
    }
  }

  @ViewBuilder private func lightModel(_ model: HostSettings.LightModel) -> some View {
    Section {
      RadioRow(
        title: Text(
          "Pick a small model \(Text(verbatim: " "))\(Text("Default").font(Typography.tag).foregroundStyle(Palette.ink3))"
        ),
        note: Text("A small model of the task’s agent, such as Haiku for Claude Code."), on: model == .small
      ) { set(.small) }
      RadioRow(
        title: Text("Same as the session"), note: Text("The session’s own agent and the model it uses."),
        on: model == .session
      ) { set(.session) }
      if let lightAgents, !lightAgents.isEmpty {
        let pinned: (agentId: String, model: String)? =
          if case .pinned(let agentId, let model) = model { (agentId, model) } else { nil }
        RadioRow(
          title: Text("A specific model"), note: Text("Every lightweight task goes to this one."), on: pinned != nil
        ) {
          guard pinned == nil, let first = lightAgents.first, let firstModel = models(first.agentId).first else {
            return
          }
          set(.pinned(agentId: first.agentId, model: firstModel.value))
        } extra: {
          if let pinned { pick(pinned, agents: lightAgents) }
        }
      }
    } header: {
      Text("Model for lightweight tasks")
    } footer: {
      FormFootnoteMark {
        Text(
          "Used for session titles, branch names of new worktrees, outline titles, commit messages and problem report drafts. Its plan pays for them. If this model can no longer answer, the request fails rather than using another."
        )
        Text("Language, appearance and how you send are set on each device, so they are not here.")
          .padding(.top, 12)
        Text("Idle sessions and workflows are under Agents.")
          .padding(.top, 4)
      }
    }
  }

  /// The pinned agent and model, each a menu.
  private func pick(_ pinned: (agentId: String, model: String), agents: [LightAgent]) -> some View {
    VStack(spacing: 0) {
      HStack {
        Text("Agent").foregroundStyle(Palette.ink)
        Spacer()
        Menu {
          ForEach(agents) { agent in
            Button(agent.name) {
              guard let first = models(agent.agentId).first else { return }
              set(.pinned(agentId: agent.agentId, model: first.value))
            }
          }
        } label: {
          HStack(spacing: 5) {
            AgentMark(pinned.agentId, size: 16)
            MenuValue(text: Text(verbatim: agents.first { $0.agentId == pinned.agentId }?.name ?? pinned.agentId))
          }
        }
      }
      .frame(minHeight: 42)
      Divider()
      HStack {
        Text("Model").foregroundStyle(Palette.ink)
        Spacer()
        Menu {
          ForEach(models(pinned.agentId), id: \.value) { choice in
            Button(choice.name) { set(.pinned(agentId: pinned.agentId, model: choice.value)) }
          }
        } label: {
          MenuValue(
            text: Text(verbatim: models(pinned.agentId).first { $0.value == pinned.model }?.name ?? pinned.model))
        }
      }
      .frame(minHeight: 42)
    }
    .font(Typography.scaled(15, relativeTo: .subheadline))
    .padding(.horizontal, 12)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .padding(.top, 9)
  }

  /// The models the agent lists, from its cached options.
  private func models(_ agentId: String) -> [ConfigOption.Choice] {
    host.agentOptions.first { $0.agentId == agentId }?.config.first { $0.category == .model }?.choices ?? []
  }

  private func set(_ model: HostSettings.LightModel) {
    Task {
      do { try await admin.update(HostSettingsPatch().lightModel(model)) } catch {
        failure = error.localizedDescription
      }
    }
  }

  private func setDefaultAgent(_ agentId: String?) {
    Task {
      do { try await admin.update(HostSettingsPatch().defaultAgent(agentId)) } catch {
        failure = error.localizedDescription
      }
    }
  }
}
