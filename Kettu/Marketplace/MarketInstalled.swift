import KettuKit
import SwiftUI

/// Installed space: unified `Needs attention` block (no left accent stripe), `N updates` /
/// `Update all` card, `N more in <agents>` / `Review` import summary, per-kind rows with
/// Kettu-blue SoftSwitch (including workflows), and a single `Built into Kettu` row at the bottom.
struct InstalledList: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var host: HostModel { model.host }
  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }
  private var mcpLibrary: McpLibrary { McpLibrary.of(host) }
  private var needle: String { model.query.trimmingCharacters(in: .whitespaces).lowercased() }

  private var isCompletelyEmpty: Bool {
    model.installedFilter != .themes
      && model.kept != nil
      && model.kettuPlugins.installed.isEmpty
      && (model.kept?.skills.isEmpty ?? true)
      && (model.kept?.mcp.isEmpty ?? true)
      && library.entries.isEmpty
      && ThemeStore.shared.installed.isEmpty
      && ThemeStore.shared.brokenActiveTheme == nil
  }

  var body: some View {
    if isCompletelyEmpty && needle.isEmpty {
      InstalledEmptyState(model: model, sheet: $sheet)
      BuiltIntoKettuEntrySection(model: model)
    } else {
      if needle.isEmpty && model.installedFilter != .themes {
        InstalledNeedsAttentionSection(model: model, sheet: $sheet)
        InstalledSummaryCardSection(model: model, sheet: $sheet)
      }

      switch model.installedFilter {
      case .overview:
        overviewGroups
        BuiltIntoKettuEntrySection(model: model)
        managedByAgentsSection
      case .plugins:
        pluginsSection(showEmptyNote: true)
        managedByAgentsSection
      case .skills:
        skillsSection(showEmptyNote: true)
      case .mcp:
        mcpSection(showEmptyNote: true)
      case .workflows:
        workflowsSection(showEmptyNote: true)
      case .themes:
        InstalledThemesSection(model: model, needle: needle)
      }
    }
  }

  @ViewBuilder private var overviewGroups: some View {
    let hasPlugins = !filteredPlugins.isEmpty
    let hasSkills = !filteredSkills.isEmpty
    let hasServers = !filteredServers.isEmpty
    let hasWorkflows = !filteredWorkflows.isEmpty
    let hasThemes = !ThemeStore.shared.installed.isEmpty

    if hasPlugins { pluginsSection(showEmptyNote: false) }
    if hasSkills { skillsSection(showEmptyNote: false) }
    if hasServers { mcpSection(showEmptyNote: false) }
    if hasWorkflows { workflowsSection(showEmptyNote: false) }
    if hasThemes { InstalledThemesSection(model: model, needle: needle, compactOverview: true) }

    if !hasPlugins && !hasSkills && !hasServers && !hasWorkflows && !hasThemes && !needle.isEmpty {
      Section {
        MarketNote(text: Text("Nothing installed matches “\(model.query)”."))
      }
    }
  }

  @ViewBuilder private func pluginsSection(showEmptyNote: Bool) -> some View {
    let items = filteredPlugins
    if !items.isEmpty {
      Section {
        ForEach(items) { InstalledPluginRowView(model: model, plugin: $0) }
      } header: {
        MarketGroupHeader(title: Text("Plugins"), count: items.count) { EmptyView() }
      }
    } else if showEmptyNote && model.kettuPlugins.loaded {
      Section {
        MarketNote(
          text: needle.isEmpty
            ? Text("No plugins installed yet. Find plugins in Discover or add one with +.")
            : Text("No installed plugin matches “\(model.query)”."))
      }
    }
  }

  @ViewBuilder private func skillsSection(showEmptyNote: Bool) -> some View {
    let items = filteredSkills
    if !items.isEmpty {
      Section {
        ForEach(items) { InstalledSkillRowView(model: model, skill: $0) }
      } header: {
        MarketGroupHeader(title: Text("Skills"), count: items.count) { EmptyView() }
      }
    } else if showEmptyNote && model.kept != nil {
      Section {
        MarketNote(
          text: needle.isEmpty
            ? Text("No skills installed yet. Browse Discover or add a folder with +.")
            : Text("No installed skill matches “\(model.query)”."))
      }
    }
  }

  @ViewBuilder private func mcpSection(showEmptyNote: Bool) -> some View {
    let items = filteredServers
    if !items.isEmpty {
      Section {
        ForEach(items) { InstalledMcpRowView(model: model, server: $0, sheet: $sheet) }
      } header: {
        MarketGroupHeader(title: Text("MCP servers"), count: items.count) { EmptyView() }
      }
    } else if showEmptyNote && model.kept != nil {
      Section {
        MarketNote(
          text: needle.isEmpty
            ? Text("No MCP servers installed yet. Browse Discover or add one with +.")
            : Text("No installed MCP server matches “\(model.query)”."))
      }
    }
  }

  @ViewBuilder private func workflowsSection(showEmptyNote: Bool) -> some View {
    let items = filteredWorkflows
    if !items.isEmpty {
      Section {
        ForEach(items) { InstalledWorkflowRowView(model: model, entry: $0) }
      } header: {
        MarketGroupHeader(title: Text("Workflows"), count: items.count) { EmptyView() }
      }
    } else if showEmptyNote && library.loaded {
      Section {
        MarketNote(
          text: needle.isEmpty
            ? Text("No workflows installed yet. Browse Discover or add one with +.")
            : Text("No installed workflow matches “\(model.query)”."))
      }
    }
  }

  @ViewBuilder private var managedByAgentsSection: some View {
    let ownPlugins = (model.kettuPlugins.own?.plugins ?? []).filter {
      needle.isEmpty || $0.name.lowercased().contains(needle)
    }
    if !ownPlugins.isEmpty {
      Section {
        ForEach(ownPlugins, id: \.self) { plugin in
          HStack(spacing: 12) {
            MarketTile(art: .glyph(.puzzle), size: .discover)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: MarketText.title(plugin.name))
                .font(Typography.scaled(15.5, .medium, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
              Text("\(host.agentName(plugin.agentId)) · Managed by agent")
                .font(Typography.scaled(12.5, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
          }
          .opacity(plugin.enabled ? 1 : 0.55)
          .marketRowInsets(tight: true)
        }
      } header: {
        MarketGroupHeader(title: Text("Managed by agents"), count: ownPlugins.count) { EmptyView() }
      } footer: {
        Text("Tutti lists these read-only. Manage them inside the agent that owns them.")
      }
    }
  }

  private var filteredPlugins: [InstalledKettuPlugin] {
    model.kettuPlugins.installed.filter {
      needle.isEmpty
        || [model.pluginName($0), $0.contents.name, $0.contents.description]
          .joined(separator: " ").lowercased().contains(needle)
    }
  }

  private var filteredSkills: [MarketSkill] {
    (model.kept?.skills ?? []).filter {
      needle.isEmpty
        || [$0.name, MarketText.title($0.name), $0.description, $0.origin]
          .joined(separator: " ").lowercased().contains(needle)
    }
  }

  private var filteredServers: [MarketServer] {
    (model.kept?.mcp ?? []).filter {
      needle.isEmpty
        || [$0.title, $0.name, $0.spec.runs]
          .joined(separator: " ").lowercased().contains(needle)
    }
  }

  private var filteredWorkflows: [WorkflowEntry] {
    library.entries.filter {
      needle.isEmpty
        || [$0.shownName, $0.name, $0.shownDescription ?? ""]
          .joined(separator: " ").lowercased().contains(needle)
    }
  }

  /// A path with the home folder as `~`, for display only.
  static func homeShort(_ path: String) -> String {
    path.replacing(/^(\/Users\/[^\/]+|\/home\/[^\/]+|\/root|[A-Za-z]:\\Users\\[^\\]+)(?=[\\\/]|$)/, with: "~")
  }
}

// MARK: Empty state

private struct InstalledEmptyState: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var externalTotal: Int {
    McpLibrary.of(model.host).fresh.count + model.ownSkillsNotKept.count
  }

  private var starters: [DiscoverEntry] {
    Array(
      DiscoverCatalog.groups(model: model, library: WorkflowLibrary.of(model.host), filter: .all)
        .first?.entries.prefix(3) ?? [])
  }

  var body: some View {
    Section {
      VStack(spacing: 12) {
        MarketTile(art: .glyph(.package), size: .large)
        VStack(spacing: 4) {
          Text("Nothing installed yet")
            .font(Typography.scaled(19, .semibold, relativeTo: .title3))
            .foregroundStyle(Palette.ink)
          Text(
            "Install MCP servers, skills, plugins, and workflows from Discover, or bring in what your agents already set up."
          )
          .font(Typography.scaled(14, relativeTo: .subheadline))
          .foregroundStyle(Palette.ink2)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        }
        VStack(spacing: 8) {
          if externalTotal > 0 {
            MarketBlueCapsuleButton(title: Text("Import \(externalTotal) from your agents")) {
              sheet = .importAll
            }
            MarketGrayCapsuleButton(title: Text("Browse Discover")) {
              model.space = .discover
            }
          } else {
            MarketBlueCapsuleButton(title: Text("Browse Discover")) {
              model.space = .discover
            }
          }
        }
        .padding(.top, 4)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 16)
      .padding(.horizontal, 6)
    }

    if !starters.isEmpty {
      Section {
        ForEach(starters) { entry in
          DiscoverEntryLink(model: model, entry: entry, hideKind: false, sheet: $sheet)
        }
      } header: {
        MarketGroupHeader(title: Text("People usually start with")) { EmptyView() }
      }
    }
  }
}

// MARK: Needs attention (no left accent stripe)

private struct AttentionItem: Identifiable {
  enum Kind {
    case mcpSignIn(MarketServer)
    case mcpError(MarketServer, String)
    case mcpToolsChanged(MarketServer)
    case pluginSetup(InstalledKettuPlugin)
    case pluginHeld(InstalledKettuPlugin, String?)
    case pluginError(InstalledKettuPlugin)
    case workflowApproval(WorkflowEntry, Bool)
    case workflowProblem(WorkflowEntry)
  }

  let id: String
  let art: MarketTileArt
  let title: String
  let warning: String
  let detail: String
  let isError: Bool
  let actionTitle: LocalizedStringKey
  let kind: Kind
}

private struct InstalledNeedsAttentionSection: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var host: HostModel { model.host }

  var body: some View {
    let items = collectItems()
    if !items.isEmpty {
      Section {
        ForEach(items) { item in
          attentionRow(item)
        }
      } header: {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Image(icon: .alert)
            .font(Typography.icon(14, .semibold))
            .foregroundStyle(Palette.att)
          Text("Needs attention")
            .font(Typography.scaled(17, .semibold, relativeTo: .headline))
            .foregroundStyle(Palette.ink)
            .textCase(nil)
          Text(verbatim: "\(items.count)")
            .font(Typography.scaled(14, .regular, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
          Spacer(minLength: 8)
        }
        .padding(.bottom, 2)
      }
    }
  }

  private func attentionRow(_ item: AttentionItem) -> some View {
    HStack(alignment: .center, spacing: 12) {
      NavigationLink {
        destination(for: item)
      } label: {
        HStack(alignment: .center, spacing: 12) {
          MarketTile(art: item.art, size: .discover)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: item.title)
              .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            HStack(spacing: 4) {
              Image(icon: item.isError ? .alertCircle : .alert)
                .font(Typography.icon(12.5, .semibold))
              Text(verbatim: item.warning)
                .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
            }
            .foregroundStyle(item.isError ? Palette.danger : Palette.att)
            Text(verbatim: item.detail)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .navigationLinkIndicatorVisibility(.hidden)
      actionButton(for: item)
    }
    .padding(.vertical, 2)
    .marketRowInsets(tight: true)
  }

  @ViewBuilder private func destination(for item: AttentionItem) -> some View {
    switch item.kind {
    case .mcpSignIn(let server), .mcpError(let server, _), .mcpToolsChanged(let server):
      McpServerPage(model: model, serverId: server.id)
    case .pluginSetup(let plugin), .pluginHeld(let plugin, _), .pluginError(let plugin):
      PluginDestination(model: model, plugin: plugin)
    case .workflowApproval(let entry, _), .workflowProblem(let entry):
      WorkflowPage(host: host, workflowId: entry.id)
    }
  }

  @ViewBuilder private func actionButton(for item: AttentionItem) -> some View {
    switch item.kind {
    case .mcpSignIn(let server):
      MarketPillButton(title: item.actionTitle) {
        sheet = .connect(nil, server)
      }
    case .mcpError(let server, _):
      MarketPillButton(title: item.actionTitle) {
        Task { try? await McpLibrary.of(host).check(server.id) }
      }
    case .mcpToolsChanged(let server):
      MarketPillButton(title: item.actionTitle) {
        sheet = .toolReview(serverId: server.id, title: server.title)
      }
    case .pluginHeld(let plugin, _):
      MarketPillButton(title: item.actionTitle) {
        sheet = .pluginUpdate(plugin.id)
      }
    case .pluginSetup(let plugin), .pluginError(let plugin):
      NavigationLink {
        PluginDestination(model: model, plugin: plugin)
      } label: {
        Text(item.actionTitle)
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.control)
          .padding(.horizontal, 14)
          .frame(minHeight: 30)
          .background(Palette.subtle, in: Capsule())
      }
      .navigationLinkIndicatorVisibility(.hidden)
      .buttonStyle(.plain)
    case .workflowApproval(let entry, _), .workflowProblem(let entry):
      NavigationLink(value: AppRoute.workflow(hostId: host.id, workflowId: entry.id)) {
        Text(item.actionTitle)
          .font(Typography.scaled(13.5, .semibold, relativeTo: .footnote))
          .foregroundStyle(Palette.control)
          .padding(.horizontal, 14)
          .frame(minHeight: 30)
          .background(Palette.subtle, in: Capsule())
      }
      .navigationLinkIndicatorVisibility(.hidden)
      .buttonStyle(.plain)
    }
  }

  private func collectItems() -> [AttentionItem] {
    var items: [AttentionItem] = []
    let mcpLib = McpLibrary.of(host)

    for server in model.kept?.mcp ?? [] {
      let check = mcpLib.state(of: server, connection: model.connections[server.id])
      if case .needsSignIn? = check {
        items.append(
          AttentionItem(
            id: "mcp-signin:\(server.id)",
            art: model.art(.kept(server)),
            title: server.title,
            warning: String(localized: "Sign-in expired"),
            detail: String(localized: "Agents can't use \(server.title) until you sign in again"),
            isError: false,
            actionTitle: "Sign in",
            kind: .mcpSignIn(server)))
      } else if case .error(let reason, _, _, _, _)? = check {
        items.append(
          AttentionItem(
            id: "mcp-err:\(server.id)",
            art: model.art(.kept(server)),
            title: server.title,
            warning: String(localized: "Couldn't connect"),
            detail: McpWords.fix(reason),
            isError: true,
            actionTitle: "Check",
            kind: .mcpError(server, reason)))
      } else if let changes = mcpLib.toolChanges[server.id] {
        items.append(
          AttentionItem(
            id: "mcp-tools:\(server.id)",
            art: model.art(.kept(server)),
            title: server.title,
            warning: String(localized: "^[\(changes.count) tool](inflect: true) changed"),
            detail: String(localized: "Review updated tools before agents run them"),
            isError: false,
            actionTitle: "Review",
            kind: .mcpToolsChanged(server)))
      }
    }

    for plugin in model.kettuPlugins.installed {
      let name = model.pluginName(plugin)
      let art = MarketTileArt.kettuPlugin(name: plugin.contents.name, title: name, icon: plugin.contents.icon)
      if let held = plugin.held {
        items.append(
          AttentionItem(
            id: "plugin-held:\(plugin.id)",
            art: art,
            title: name,
            warning: String(localized: "Update needs approval"),
            detail: String(localized: "Version \(held.version ?? "new") asks for additional permissions"),
            isError: false,
            actionTitle: "Review",
            kind: .pluginHeld(plugin, held.version)))
      } else if plugin.state == .needsSetup {
        items.append(
          AttentionItem(
            id: "plugin-setup:\(plugin.id)",
            art: art,
            title: name,
            warning: String(localized: "Needs setup"),
            detail: String(localized: "Finish required settings before it can run"),
            isError: false,
            actionTitle: "Set up",
            kind: .pluginSetup(plugin)))
      } else if plugin.state == .error {
        items.append(
          AttentionItem(
            id: "plugin-error:\(plugin.id)",
            art: art,
            title: name,
            warning: String(localized: "Stopped"),
            detail: plugin.status ?? String(localized: "Stopped with an error on \(host.displayName)"),
            isError: true,
            actionTitle: "Open",
            kind: .pluginError(plugin)))
      }
    }

    for entry in WorkflowLibrary.of(host).entries {
      let art = MarketTileArt.tinted(MarketTileArt.workflowIcon(entry.name), MarketHue.of(entry.id))
      if let block = entry.block {
        if block.waits {
          items.append(
            AttentionItem(
              id: "wf-wait:\(entry.id)",
              art: art,
              title: entry.shownName,
              warning: block == .changed ? String(localized: "Changed") : String(localized: "Needs approval"),
              detail: String(localized: "Review steps before starting tasks with it"),
              isError: false,
              actionTitle: "Review",
              kind: .workflowApproval(entry, block == .changed)))
        } else {
          items.append(
            AttentionItem(
              id: "wf-err:\(entry.id)",
              art: art,
              title: entry.shownName,
              warning: String(localized: "Has problems"),
              detail: String(localized: "Fix the workflow file to use it"),
              isError: true,
              actionTitle: "Open",
              kind: .workflowProblem(entry)))
        }
      }
    }
    return items
  }
}

// MARK: Unified summary card (Updates & Import from agents)

private struct InstalledSummaryCardSection: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var host: HostModel { model.host }

  var body: some View {
    let updateNames = model.installedFilter == .overview ? model.pendingUpdateNames : []
    let freshMcp = McpLibrary.of(host).fresh
    let ownSkills = model.ownSkillsNotKept
    let importTotal = freshMcp.count + ownSkills.count

    if !updateNames.isEmpty || importTotal > 0 {
      Section {
        if !updateNames.isEmpty {
          HStack(alignment: .center, spacing: 12) {
            summaryBadge(icon: .download)
            VStack(alignment: .leading, spacing: 2) {
              Text("^[\(updateNames.count) update](inflect: true)")
                .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text(verbatim: updateNames.formatted(.list(type: .and)))
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MarketPillButton(title: "Update all", busy: model.busy.contains("update-all")) {
              Task { await model.updateAll() }
            }
          }
          .padding(.vertical, 4)
        }
        if importTotal > 0 {
          let agents = agentNames(freshMcp: freshMcp, ownSkills: ownSkills)
          let heading =
            agents.isEmpty
            ? String(localized: "^[\(importTotal) more](inflect: true) found on \(host.displayName)")
            : String(localized: "\(importTotal) more in \(agents.formatted(.list(type: .and)))")
          HStack(alignment: .center, spacing: 12) {
            summaryBadge(icon: .search)
            VStack(alignment: .leading, spacing: 2) {
              Text(verbatim: heading)
                .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
              Text("They set these up themselves, so your other agents can't use them yet.")
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MarketPillButton(title: "Review") {
              sheet = .importAll
            }
          }
          .padding(.vertical, 4)
        }
      }
    }
  }

  private func summaryBadge(icon: ImageResource) -> some View {
    Image(icon: icon)
      .font(Typography.icon(14, .semibold))
      .foregroundStyle(Palette.control)
      .frame(width: 30, height: 30)
      .background(Palette.primaryBg, in: Circle())
      .accessibilityHidden(true)
  }

  private func agentNames(freshMcp: [McpDiscoveryRow], ownSkills: [AgentOwnSkill]) -> [String] {
    var names: [String] = []
    for row in freshMcp {
      for owner in McpWords.owners(row.sources, host: host) where !names.contains(owner) {
        names.append(owner)
      }
    }
    for skill in ownSkills {
      let name = host.agentName(skill.agentId)
      if !names.contains(name) { names.append(name) }
    }
    return Array(names.prefix(3))
  }
}

// MARK: Installed item rows (44pt tile + status + Kettu-blue SoftSwitch)

private struct InstalledPluginRowView: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  var body: some View {
    let title = model.pluginName(plugin)
    let art = MarketTileArt.kettuPlugin(name: plugin.contents.name, title: title, icon: plugin.contents.icon)
    HStack(spacing: 12) {
      NavigationLink {
        PluginDestination(model: model, plugin: plugin)
      } label: {
        HStack(spacing: 12) {
          MarketTile(art: art, size: .discover)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
              .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            subtitle
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .navigationLinkIndicatorVisibility(.hidden)
      Toggle(
        "\(title) on",
        isOn: Binding(get: { plugin.enabled }, set: { on in Task { await model.setPluginOn(plugin, on) } })
      )
      .labelsHidden()
    }
    .padding(.vertical, 2)
    .marketRowInsets(tight: true)
  }

  @ViewBuilder private var subtitle: some View {
    if plugin.held != nil {
      inlineWarning("Update needs approval", isError: false)
    } else if plugin.state == .needsSetup {
      inlineWarning("Needs setup", isError: false)
    } else if plugin.state == .error {
      inlineWarning("Stopped", isError: true)
    } else if !plugin.enabled {
      Text("Off")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
    } else if let status = plugin.status, !status.isEmpty {
      Text(verbatim: status)
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
    } else {
      Text(verbatim: plugin.publisher(model: model))
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
    }
  }
}

private struct InstalledSkillRowView: View {
  let model: MarketplaceModel
  let skill: MarketSkill

  var body: some View {
    let title = MarketText.title(skill.name)
    HStack(spacing: 12) {
      NavigationLink {
        if let listing = CommunityIds.listing(of: skill.id) {
          CommunityItemPage(model: model, listingId: listing, name: title)
        } else {
          MarketItemPage(model: model, item: .keptSkill(skill))
        }
      } label: {
        HStack(spacing: 12) {
          MarketTile(art: .of(.keptSkill(skill)), size: .discover)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
              .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            Text(verbatim: statusLine)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .navigationLinkIndicatorVisibility(.hidden)
      Toggle(
        "\(title) on",
        isOn: Binding(get: { skill.on }, set: { on in Task { await model.changeSkill(skill.id) { $0.on = on } } })
      )
      .labelsHidden()
    }
    .padding(.vertical, 2)
    .marketRowInsets(tight: true)
  }

  private var statusLine: String {
    if !skill.on { return String(localized: "Off") }
    if let plugin = model.kettuPlugins.plugin(ofItem: skill.id) {
      return String(localized: "From \(model.pluginName(plugin))")
    }
    switch skill.agents {
    case .all:
      return String(localized: "All your agents")
    case .some(let ids):
      return ids.isEmpty
        ? String(localized: "No agents")
        : String(localized: "Only \(ids.map(model.host.agentName).formatted(.list(type: .and)))")
    }
  }
}

private struct InstalledMcpRowView: View {
  let model: MarketplaceModel
  let server: MarketServer
  @Binding var sheet: MarketSheet?

  var body: some View {
    let mcpLib = McpLibrary.of(model.host)
    let check = mcpLib.state(of: server, connection: model.connections[server.id])
    let toolChangesCount = mcpLib.toolChanges[server.id]?.count ?? 0

    HStack(spacing: 12) {
      NavigationLink {
        McpServerPage(model: model, serverId: server.id)
      } label: {
        HStack(spacing: 12) {
          MarketTile(art: model.art(.kept(server)), size: .discover)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: server.title)
              .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            statusView(check: check, toolChangesCount: toolChangesCount)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .navigationLinkIndicatorVisibility(.hidden)
      Toggle(
        "\(server.title) on",
        isOn: Binding(get: { server.on }, set: { on in Task { await model.changeServer(server.id) { $0.on = on } } })
      )
      .labelsHidden()
    }
    .padding(.vertical, 2)
    .marketRowInsets(tight: true)
  }

  @ViewBuilder private func statusView(check: McpCheck?, toolChangesCount: Int) -> some View {
    if !server.on {
      Text("Off")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
    } else if case .needsSignIn? = check {
      inlineWarning("Sign-in expired", isError: false)
    } else if case .error? = check {
      inlineWarning("Couldn't connect", isError: true)
    } else if toolChangesCount > 0 {
      inlineWarning("^[\(toolChangesCount) tool](inflect: true) changed", isError: false)
    } else {
      Text(verbatim: healthySubtitle(check: check))
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
        .lineLimit(1)
    }
  }

  private func healthySubtitle(check: McpCheck?) -> String {
    var parts: [String] = []
    if case .connected(let tools, _, _, _)? = check, tools > 0 {
      parts.append(String(localized: "\(tools) tools"))
    }
    switch server.agents {
    case .all:
      if parts.isEmpty { parts.append(String(localized: "All your agents")) }
    case .some(let ids):
      let names =
        ids.isEmpty
        ? String(localized: "No agents")
        : String(localized: "Only \(ids.map(model.host.agentName).formatted(.list(type: .and)))")
      parts.append(names)
    }
    return parts.joined(separator: " · ")
  }
}

private struct InstalledWorkflowRowView: View {
  let model: MarketplaceModel
  let entry: WorkflowEntry

  private var host: HostModel { model.host }

  var body: some View {
    let art = MarketTileArt.tinted(MarketTileArt.workflowIcon(entry.name), MarketHue.of(entry.id))
    HStack(spacing: 12) {
      NavigationLink(value: AppRoute.workflow(hostId: host.id, workflowId: entry.id)) {
        HStack(spacing: 12) {
          MarketTile(art: art, size: .discover)
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry.shownName)
              .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
              .lineLimit(1)
            subtitle
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .navigationLinkIndicatorVisibility(.hidden)
      Toggle(
        "\(entry.shownName) on",
        isOn: Binding(
          get: { entry.isEnabled },
          set: { on in
            Task {
              do {
                _ = try await WorkflowLibrary.of(host).setEnabled(entry.id, enabled: on)
              } catch {
                model.show(
                  String(localized: "Couldn't change \(entry.shownName): \(error.localizedDescription)"), ok: false)
              }
            }
          })
      )
      .labelsHidden()
    }
    .padding(.vertical, 2)
    .marketRowInsets(tight: true)
  }

  @ViewBuilder private var subtitle: some View {
    if let block = entry.block {
      inlineWarning(
        block == .changed
          ? "Changed"
          : block == .pending ? "Needs approval" : "Has problems",
        isError: !block.waits)
    } else if !entry.isEnabled {
      Text("Off")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
    } else {
      Text("In the Workflow menu")
        .font(Typography.scaled(12.5, relativeTo: .caption))
        .foregroundStyle(Palette.ink3)
    }
  }
}

private func inlineWarning(_ text: LocalizedStringKey, isError: Bool) -> some View {
  HStack(spacing: 4) {
    Image(icon: isError ? .alertCircle : .alert)
      .font(Typography.icon(12, .semibold))
    Text(text)
      .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
  }
  .foregroundStyle(isError ? Palette.danger : Palette.att)
  .lineLimit(1)
}

// MARK: Built into Kettu entry row

private struct BuiltIntoKettuEntrySection: View {
  let model: MarketplaceModel

  var body: some View {
    let kettu = model.status?.servers.first(where: \.builtIn)
    let builtInSkills = model.skills?.builtIn ?? []
    let enabledSkills = builtInSkills.count { model.isBuiltInSkillOn($0) }
    var summaryParts: [String] = []
    if let kettu {
      summaryParts.append(String(localized: "Kettu MCP (\(kettu.tools.count) tools)"))
    }
    if !builtInSkills.isEmpty {
      summaryParts.append(String(localized: "\(enabledSkills) of \(builtInSkills.count) skills on"))
    }
    let subtitle =
      summaryParts.isEmpty
      ? String(localized: "Tutti MCP server & built-in skills")
      : summaryParts.joined(separator: " · ")

    return Section {
      NavigationLink {
        MarketBuiltInPage(model: model)
      } label: {
        HStack(spacing: 12) {
          MarketTile(art: .kettu, size: .discover)
          VStack(alignment: .leading, spacing: 2) {
            Text("Built into Tutti")
              .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
              .foregroundStyle(Palette.ink)
            Text(verbatim: subtitle)
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
      }
      .marketRowInsets(tight: true)
    }
  }
}

/// Legacy compatibility symbol referenced by `McpTab`.
struct KettuBuiltInMcpRow: View {
  let model: MarketplaceModel
  let kettu: McpStatus.Server

  var body: some View {
    NavigationLink {
      MarketBuiltInPage(model: model)
    } label: {
      HStack(spacing: 12) {
        MarketTile(art: .kettu, size: .discover)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: kettu.title)
            .font(Typography.scaled(15.5, .semibold, relativeTo: .callout))
            .foregroundStyle(Palette.ink)
          Text(kettu.running ? "Running · \(kettu.tools.count) tools" : (kettu.error ?? "Not running"))
            .font(Typography.scaled(12.5, relativeTo: .caption))
            .foregroundStyle(kettu.running ? Palette.ink3 : Palette.danger)
        }
        Spacer(minLength: 0)
      }
    }
    .marketRowInsets(tight: true)
  }
}
