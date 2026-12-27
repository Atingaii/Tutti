import KettuKit
import SwiftUI

/// Unified Import sheet combining discovered external MCP servers and external agent skills
/// so users can bring everything their agents set up into Kettu in one place.
struct MarketUnifiedImportSheet: View {
  let model: MarketplaceModel
  @Environment(\.dismiss) private var dismiss

  @State private var mcpPicks: [McpImportPick] = []
  @State private var selectedSkillPaths: Set<String> = []
  @State private var conflictSkill: (skill: AgentOwnSkill, existing: ExternalSkillExisting)?
  @State private var busy = false
  @State private var failed = false
  @State private var started = false

  private var host: HostModel { model.host }
  private var library: McpLibrary { McpLibrary.of(host) }
  private var externalSkills: [AgentOwnSkill] { model.ownSkillsNotKept }

  var body: some View {
    NavigationStack {
      Form {
        if library.discovery == nil && !started {
          Section {
            FormLoadingRow().padding(.vertical, 24).formBareRow()
          }
        } else {
          introSection
          mcpSection
          skillsSection
        }
      }
      .deskForm()
      .kettuNavigationTitle(Text("Import from your agents"), ground: Palette.desk)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          SheetCloseButton()
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        footerBar
      }
    }
    .alert(
      "A skill with that name already exists",
      isPresented: Binding(get: { conflictSkill != nil }, set: { if !$0 { conflictSkill = nil } })
    ) {
      if let conflict = conflictSkill {
        Button("Replace existing", role: .destructive) {
          Task { await resolveSkillConflict(conflict.skill, strategy: .replace) }
        }
        Button("Keep both (rename)") {
          Task { await resolveSkillConflict(conflict.skill, strategy: .rename) }
        }
      }
      Button("Skip", role: .cancel) { conflictSkill = nil }
    } message: {
      if let conflict = conflictSkill {
        Text("Tutti already keeps a skill named \(conflict.existing.name). Replace it or import under a new name?")
      }
    }
    .task {
      await load()
    }
  }

  private var introSection: some View {
    Section {
      Text(
        "Tutti copies these into its own library on \(host.displayName) so all your agents can share them. Original agent files stay untouched."
      )
      .font(Typography.scaled(13.5, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .fixedSize(horizontal: false, vertical: true)
      .formBareRow()
    }
  }

  @ViewBuilder private var mcpSection: some View {
    let fresh = library.fresh
    if !fresh.isEmpty {
      Section {
        ForEach(fresh) { row in
          if let idx = mcpPicks.firstIndex(where: { $0.rowId == row.id }) {
            let pick = mcpPicks[idx]
            Button {
              mcpPicks[idx].checked.toggle()
            } label: {
              HStack(alignment: .center, spacing: 12) {
                MarketCheckbox(on: pick.checked)
                McpTiles.found(name: row.name, spec: row.spec, size: .row)
                VStack(alignment: .leading, spacing: 2) {
                  Text(verbatim: MarketText.title(row.name))
                    .font(Typography.scaled(15, .medium, relativeTo: .callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                  Text(verbatim: sourceSummary(row.sources))
                    .font(Typography.scaled(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                  if !row.differentKeys.isEmpty || row.nameConflict {
                    Text(
                      !row.differentKeys.isEmpty
                        ? "Keys differ in \(row.sources.count) places"
                        : "Name already exists in Tutti"
                    )
                    .font(Typography.scaled(12, relativeTo: .caption))
                    .foregroundStyle(Palette.warning)
                  }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
              .padding(.vertical, 3)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        if fresh.contains(where: { !$0.differentKeys.isEmpty || $0.nameConflict }) {
          NavigationLink {
            McpImportSheet(model: model, given: nil)
          } label: {
            Label("Customize server names & keys…", image: .sliders)
              .font(Typography.scaled(14, .medium, relativeTo: .subheadline))
              .foregroundStyle(Palette.control)
          }
        }
      } header: {
        MarketCountHeader(title: Text("MCP servers"), count: fresh.count)
      }
    }
  }

  @ViewBuilder private var skillsSection: some View {
    if !externalSkills.isEmpty {
      Section {
        ForEach(externalSkills, id: \.path) { skill in
          let checked = selectedSkillPaths.contains(skill.path)
          Button {
            if checked {
              selectedSkillPaths.remove(skill.path)
            } else {
              selectedSkillPaths.insert(skill.path)
            }
          } label: {
            HStack(alignment: .center, spacing: 12) {
              MarketCheckbox(on: checked)
              MarketTile(art: .skillArt(skill.name), size: .row)
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: MarketText.title(skill.name))
                  .font(Typography.scaled(15, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                  .lineLimit(1)
                if !skill.description.isEmpty {
                  Text(verbatim: skill.description)
                    .font(Typography.scaled(12.5, relativeTo: .caption))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
                }
                HStack(spacing: 5) {
                  AgentMark(skill.agentId, size: 12)
                  Text(verbatim: host.agentName(skill.agentId))
                  Text(verbatim: "·").foregroundStyle(Palette.faint)
                  Text(verbatim: InstalledList.homeShort(skill.path))
                    .font(Typography.mono(11.5, relativeTo: .caption2))
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      } header: {
        MarketCountHeader(title: Text("Skills"), count: externalSkills.count)
      }
    }
  }

  private var footerBar: some View {
    let selectedMcp = mcpPicks.filter(\.checked).count
    let selectedSkills = selectedSkillPaths.count
    let total = selectedMcp + selectedSkills
    return VStack(spacing: 8) {
      if failed {
        Text("Some items could not be imported. Try again or customize names.")
          .font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(Palette.danger)
      }
      MarketBlueCapsuleButton(
        title: total > 0
          ? Text("Import \(total) selected")
          : Text("Select items to import"),
        busy: busy,
        disabled: total == 0
      ) {
        Task { await importSelected() }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(.bar)
  }

  private func load() async {
    await library.loadDiscovery()
    started = true
    mcpPicks = McpImportPlan.picks(rows: library.fresh, add: false, given: nil)
    selectedSkillPaths = Set(externalSkills.map(\.path))
  }

  private func sourceSummary(_ sources: [McpDiscoverySource]) -> String {
    let owners = McpWords.owners(sources, host: host)
    return owners.isEmpty ? String(localized: "Found on \(host.displayName)") : owners.formatted(.list(type: .and))
  }

  private func importSelected() async {
    guard !busy else { return }
    busy = true
    failed = false
    defer { busy = false }

    var importedCount = 0

    // 1. Import selected MCP servers via host `market.mcpImport`.
    let checkedMcp = mcpPicks.filter(\.checked)
    if !checkedMcp.isEmpty {
      let keptNames = model.kept?.mcp.map(\.name) ?? []
      if let choices = McpImportPlan.choices(checkedMcp, add: false, keptNames: keptNames), !choices.isEmpty {
        do {
          _ = try await host.client.importMcp(choices)
          importedCount += choices.count
          await model.loadKept()
          await library.loadDiscovery()
        } catch {
          failed = true
        }
      } else {
        failed = true
      }
    }

    // 2. Import selected external skills via host `market.importExternalSkill`.
    for skill in externalSkills where selectedSkillPaths.contains(skill.path) {
      if let result = await model.importExternalSkill(skill, agents: .all, conflict: .check) {
        switch result {
        case .imported:
          importedCount += 1
          selectedSkillPaths.remove(skill.path)
        case .conflict(let existing, _):
          conflictSkill = (skill, existing)
          return
        }
      } else {
        failed = true
      }
    }

    if importedCount > 0 && !failed {
      model.show(String(counted: "Imported ^[\(importedCount) item](inflect: true) into Tutti."))
      dismiss()
    } else if importedCount > 0 {
      model.show(String(counted: "Imported ^[\(importedCount) item](inflect: true)."))
    }
  }

  private func resolveSkillConflict(_ skill: AgentOwnSkill, strategy: ExternalSkillConflictStrategy) async {
    conflictSkill = nil
    if case .imported? = await model.importExternalSkill(skill, agents: .all, conflict: strategy) {
      selectedSkillPaths.remove(skill.path)
      model.show(String(localized: "Imported \(MarketText.title(skill.name))."))
    }
  }
}
