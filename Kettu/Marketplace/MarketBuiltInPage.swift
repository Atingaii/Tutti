import KettuKit
import SwiftUI

/// Dedicated management page for Kettu's built-in MCP server, built-in `kettu-*` skills,
/// and per-agent terminal MCP integration.
struct MarketBuiltInPage: View {
  let model: MarketplaceModel
  @State private var detailedBuiltIns: [BuiltinSkillInfo]?
  @State private var sheet: MarketSheet?
  @State private var kettuError: String?

  private var host: HostModel { model.host }
  private var admin: HostAdminModel { host.admin }
  private var kettuServer: McpStatus.Server? { model.status?.servers.first(where: \.builtIn) }

  var body: some View {
    Form {
      kettuMcpSection
      builtInSkillsSection
      terminalSection
    }
    .deskForm()
    .navigationTitle(Text("Built into Tutti"))
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    .alert(
      "Couldn't update Tutti's server",
      isPresented: Binding(get: { kettuError != nil }, set: { if !$0 { kettuError = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: kettuError ?? "")
    }
    .task {
      host.admin.start()
      if let result = try? await host.client.builtinSkills() {
        detailedBuiltIns = result.skills
      }
    }
  }

  private var kettuMcpSection: some View {
    let off = admin.settings?.mcp.kettu.off ?? []
    let agents = model.agents
    return Section {
      if let server = kettuServer {
        HStack(spacing: 12) {
          MarketTile(art: .kettu, size: .discover)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: server.title)
              .font(Typography.scaled(16, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            HStack(spacing: 5) {
              Circle()
                .fill(server.running ? Palette.online : Palette.danger)
                .frame(width: 7, height: 7)
              Text(
                server.running
                  ? String(localized: "Running · \(server.tools.count) tools")
                  : (server.error ?? String(localized: "Not running"))
              )
              .font(Typography.scaled(13, relativeTo: .footnote))
              .foregroundStyle(server.running ? Palette.ink3 : Palette.danger)
            }
          }
        }
        .padding(.vertical, 4)
      }

      ForEach(agents, id: \.id) { agent in
        Toggle(
          isOn: Binding(
            get: { !off.contains(agent.id) },
            set: { on in setKettuAgent(agent.id, on: on, currentOff: off) })
        ) {
          Label {
            Text(verbatim: agent.name)
          } icon: {
            AgentMark(agent.id, size: 19)
          }
        }
        .disabled(admin.settings == nil || !host.state.isConnected)
      }
    } header: {
      Text("Tutti MCP server")
    } footer: {
      Text("Gives your agents access to Tutti artifacts, sessions, workflows, browser and devices.")
    }
  }

  private struct BuiltInRowModel: Identifiable {
    var id: String { name }
    let name: String
    let description: String
    let enabled: Bool
    let disabledByGroup: Bool
    let detail: BuiltinSkillInfo?
  }

  @ViewBuilder private var builtInSkillsSection: some View {
    let items: [BuiltInRowModel] = {
      if let detailed = detailedBuiltIns, !detailed.isEmpty {
        return detailed.map {
          BuiltInRowModel(
            name: $0.name,
            description: $0.description,
            enabled: $0.enabled,
            disabledByGroup: $0.disabledByGroup == true,
            detail: $0)
        }
      }
      return (model.skills?.builtIn ?? []).map {
        BuiltInRowModel(
          name: $0.name,
          description: $0.description,
          enabled: model.isBuiltInSkillOn($0),
          disabledByGroup: $0.disabledByGroup == true,
          detail: nil)
      }
    }()

    if !items.isEmpty {
      Section {
        ForEach(items) { skill in
          let isOn = !skill.disabledByGroup && skill.enabled

          HStack(spacing: 12) {
            if let detail = skill.detail {
              NavigationLink {
                SkillFilesViewerPage(name: detail.name, skillMd: detail.skillMd, files: detail.files)
              } label: {
                builtInSkillLabel(skill: skill)
              }
            } else {
              builtInSkillLabel(skill: skill)
            }
            Toggle(
              "\(skill.name) on",
              isOn: Binding(
                get: { isOn },
                set: { next in
                  Task {
                    await model.setBuiltInSkill(name: skill.name, on: next)
                    if let refreshed = try? await host.client.builtinSkills() {
                      detailedBuiltIns = refreshed.skills
                    }
                  }
                })
            )
            .labelsHidden()
            .disabled(skill.disabledByGroup)
          }
          .padding(.vertical, 2)
        }
      } header: {
        MarketCountHeader(title: Text("Built-in skills"), count: items.count)
      } footer: {
        Text("Tap a skill to inspect its instructions. Skills tied to a disabled built-in capability stay off.")
      }
    }
  }

  private func builtInSkillLabel(skill: BuiltInRowModel) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: skill.name)
        .font(Typography.mono(14, relativeTo: .callout, weight: .medium))
        .foregroundStyle(skill.disabledByGroup ? Palette.ink3 : Palette.ink)
      Text(
        skill.disabledByGroup
          ? String(localized: "Off while its built-in capability group is disabled")
          : (skill.description.isEmpty ? String(localized: "Built-in Tutti skill") : skill.description)
      )
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
      .lineLimit(2)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var terminalSection: some View {
    let rows = McpLibrary.of(host).terminal ?? []
    let activeCount = rows.count { $0.on }
    return Section {
      NavigationLink {
        McpTerminalPage(model: model)
      } label: {
        LabeledContent {
          Text(
            rows.isEmpty
              ? String(localized: "Manage")
              : String(localized: "\(activeCount) of \(rows.count) on")
          )
          .foregroundStyle(Palette.ink3)
        } label: {
          Label("Terminal and apps", image: .terminal)
        }
      }
    } footer: {
      Text("Share Kettu's MCP servers with CLI agents and desktop apps on \(host.displayName).")
    }
  }

  private func setKettuAgent(_ agentId: String, on: Bool, currentOff: [String]) {
    let next = on ? currentOff.filter { $0 != agentId } : currentOff + [agentId]
    Task {
      do {
        try await admin.update(HostSettingsPatch().kettuServerOff(next))
      } catch {
        kettuError = error.localizedDescription
      }
    }
  }
}

/// Standalone page hosting `McpTerminalGroup` for per-agent terminal and app MCP configuration.
struct McpTerminalPage: View {
  let model: MarketplaceModel
  @State private var sheet: MarketSheet?

  var body: some View {
    Form {
      McpTerminalGroup(model: model, sheet: $sheet)
    }
    .deskForm()
    .navigationTitle(Text("Terminal and apps"))
    .navigationBarTitleDisplayMode(.inline)
    .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    .task {
      await McpLibrary.of(model.host).loadTerminal()
    }
  }
}
