import KettuKit
import SwiftUI

/// One installed thing, with every computer that has it.
@MainActor
struct ShelfItem: Identifiable {
  enum Kind { case plugin, server, skill }

  let kind: Kind
  /// Its id on each computer.
  let key: String
  let title: String
  let art: MarketTileArt
  /// The computers that have it, the first of which speaks for it.
  let places: [MarketplaceModel]
  /// Whether every computer shown has it.
  let everywhere: Bool

  nonisolated var id: String { "\(kind)/\(key)" }

  var plugin: InstalledKettuPlugin? { places[0].kettuPlugins.plugin(key) }
  var server: MarketServer? { places[0].keptServer(key) }
  var skill: MarketSkill? { places[0].keptSkill(key) }

  var on: Bool {
    places.contains { model in
      switch kind {
      case .plugin: model.kettuPlugins.plugin(key)?.enabled == true
      case .server: model.keptServer(key)?.on == true
      case .skill: model.keptSkill(key)?.on == true
      }
    }
  }

  /// Turns it on or off on every computer that has it.
  func set(_ on: Bool) {
    for model in places where model.host.state.isConnected {
      Task {
        switch kind {
        case .plugin: if let plugin = model.kettuPlugins.plugin(key) { await model.setPluginOn(plugin, on) }
        case .server: await model.changeServer(key) { $0.on = on }
        case .skill: await model.changeSkill(key) { $0.on = on }
        }
      }
    }
  }

  /// Where it is and who gets it, short.
  var note: Text {
    guard on else { return Text("Off") }
    let names = places.map(\.host.displayName).formatted(.list(type: .and))
    switch kind {
    case .plugin:
      guard let plugin else { return Text(verbatim: "") }
      if plugin.held != nil { return Text("Its update asks for more").foregroundStyle(Palette.att) }
      switch plugin.state {
      case .needsSetup: return Text("Needs setup").foregroundStyle(Palette.att)
      case .error: return Text("Stopped").foregroundStyle(Palette.danger)
      default: break
      }
      if let status = plugin.status, !status.isEmpty { return Text(verbatim: status) }
      return everywhere ? Text("Ready") : Text("On \(names)")
    case .server:
      guard let server else { return Text(verbatim: "") }
      let library = McpLibrary.of(places[0].host)
      let check = library.state(of: server, connection: places[0].connections[server.id])
      var parts: [String] = []
      switch check {
      case .needsSignIn?: return Text("Needs sign-in").foregroundStyle(Palette.att)
      case .error?: return Text("Couldn't connect").foregroundStyle(Palette.danger)
      case .connected(let tools, _, _, _)? where tools > 0 && everywhere:
        parts.append(String(localized: "\(tools) tools"))
      default: break
      }
      if let changes = library.toolChanges[server.id] {
        return Text("\(changes.count) tools changed").foregroundStyle(Palette.att)
      }
      if !everywhere { parts.append(String(localized: "Only on \(names)")) }
      parts.append(Self.audience(server.agents, on: places[0], first: parts.isEmpty))
      return Text(verbatim: parts.joined(separator: " · "))
    case .skill:
      guard let skill else { return Text(verbatim: "") }
      if let plugin = places[0].kettuPlugins.plugin(ofItem: skill.id) {
        return Text("From \(places[0].pluginName(plugin))")
      }
      var parts: [String] = []
      if skill.source == "local" { parts.append(String(localized: "Yours")) }
      if !everywhere { parts.append(String(localized: "Only on \(names)")) }
      parts.append(Self.audience(skill.agents, on: places[0], first: parts.isEmpty))
      return Text(verbatim: parts.joined(separator: " · "))
    }
  }

  private static func audience(_ agents: MarketAgents, on model: MarketplaceModel, first: Bool) -> String {
    switch agents {
    case .all: return first ? String(localized: "All agents") : String(localized: "all agents")
    case .some(let ids):
      if ids.isEmpty { return String(localized: "No agents") }
      return String(localized: "\(ids.map(model.host.agentName).formatted(.list(type: .and))) only")
    }
  }

  /// Everything installed on the computers given, each thing once.
  static func all(_ models: [MarketplaceModel], _ kind: Kind) -> [ShelfItem] {
    var order: [String] = []
    var places: [String: [MarketplaceModel]] = [:]
    for model in models {
      let ids: [String] =
        switch kind {
        case .plugin: model.kettuPlugins.installed.map(\.id)
        case .server: (model.kept?.mcp ?? []).map(\.id)
        case .skill: (model.kept?.skills ?? []).map(\.id)
        }
      for id in ids {
        if places[id] == nil { order.append(id) }
        places[id, default: []].append(model)
      }
    }
    return order.compactMap { id in
      guard let here = places[id], let model = here.first else { return nil }
      let title: String
      let art: MarketTileArt
      switch kind {
      case .plugin:
        guard let plugin = model.kettuPlugins.plugin(id) else { return nil }
        title = model.pluginName(plugin)
        art = .kettuPlugin(name: plugin.contents.name, icon: plugin.contents.icon)
      case .server:
        guard let server = model.keptServer(id) else { return nil }
        title = server.title
        art = model.art(.kept(server))
      case .skill:
        guard let skill = model.keptSkill(id) else { return nil }
        title = MarketText.title(skill.name)
        art = .of(.keptSkill(skill))
      }
      return ShelfItem(
        kind: kind, key: id, title: title, art: art, places: here, everywhere: here.count == models.count)
    }
  }
}

/// The Installed side of the Marketplace: what needs the user, the updates and what the agents set
/// up themselves, then everything installed with its switch, over the computers shown.
struct InstalledShelf: View {
  /// The computers that are online.
  let models: [MarketplaceModel]
  let query: String
  @Binding var open: MarketOpen?
  @Environment(AppModel.self) private var app

  private var needle: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

  var body: some View {
    let fleet = MarketFleet(over: models)
    let plugins = found(.plugin)
    let servers = found(.server)
    let skills = found(.skill)
    if needle.isEmpty {
      needs(fleet.needs)
      summary(fleet)
    }
    if !fleet.read {
      Section { FormLoadingRow().padding(.vertical, 40).formBareRow() }
    } else {
      group(Text("Plugins"), plugins)
      if !servers.isEmpty || matchesKettu {
        Section {
          ForEach(servers) { ShelfRow(item: $0) }
          if matchesKettu { KettuToolsRow(models: models) }
        } header: {
          CountedHeader(title: Text("MCP servers"), count: servers.count + (matchesKettu ? 1 : 0)).id("shelf-server")
        }
      }
      group(Text("Skills"), skills)
      if needle.isEmpty {
        more
      } else if plugins.isEmpty && servers.isEmpty && skills.isEmpty && !matchesKettu {
        ContentUnavailableView(
          "Nothing found", image: .search, description: Text("Nothing installed matches “\(query)”.")
        )
        .formBareRow()
      }
    }
  }

  private func found(_ kind: ShelfItem.Kind) -> [ShelfItem] {
    let all = ShelfItem.all(models, kind)
    return needle.isEmpty ? all : all.filter { $0.title.lowercased().contains(needle) }
  }

  @ViewBuilder private func group(_ title: Text, _ items: [ShelfItem]) -> some View {
    if !items.isEmpty {
      Section {
        ForEach(items) { ShelfRow(item: $0) }
      } header: {
        CountedHeader(title: title, count: items.count)
      }
    }
  }

  // MARK: What needs the user

  @ViewBuilder private func needs(_ needs: [MarketNeed]) -> some View {
    if !needs.isEmpty {
      Section {
        ForEach(needs) { need in
          HStack(spacing: 12) {
            Button {
              need.open(app)
            } label: {
              HStack(spacing: 12) {
                MarketRowMark(art: need.art)
                VStack(alignment: .leading, spacing: 1) {
                  Text(verbatim: need.title).foregroundStyle(Palette.ink).lineLimit(1)
                  Text(verbatim: models.count > 1 ? "\(need.detail) \(on(need))" : need.detail)
                    .font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(need.button) {
              need.answer(app) { open = MarketOpen(model: need.model, sheet: $0) }
            }
            .buttonStyle(.primary(.small)).fixedSize()
          }
        }
      } header: {
        HStack(spacing: 6) {
          Text("Needs you").foregroundStyle(Palette.att)
          Text(needs.count, format: .number).monospacedDigit().fontWeight(.regular).foregroundStyle(Palette.att)
        }
        .accessibilityElement(children: .combine)
      }
    }
  }

  private func on(_ need: MarketNeed) -> String { String(localized: "On \(need.host.displayName).") }

  // MARK: Updates, and what the agents set up

  @ViewBuilder private func summary(_ fleet: MarketFleet) -> some View {
    let updates = fleet.updates
    let finds = models.filter { $0.ownCount > 0 }
    if !updates.isEmpty || !finds.isEmpty {
      Section {
        if !updates.isEmpty {
          line(
            icon: .download, title: updates.count == 1 ? Text("1 update") : Text("\(updates.count) updates"),
            note: Text(verbatim: updates.formatted(.list(type: .and, width: .narrow)))
          ) {
            Button(updates.count == 1 ? "Update" : "Update all") { fleet.updateAll() }
              .buttonStyle(.primary(.small)).fixedSize().disabled(fleet.updating)
          }
        }
        ForEach(finds, id: \.host.id) { model in
          let agents = model.ownAgents.formatted(.list(type: .and))
          line(
            icon: .search, title: Text("\(model.ownCount) your agents set up themselves"),
            note: models.count > 1
              ? Text("In \(agents) on \(model.host.displayName). Bring them in and every agent can use them.")
              : Text("In \(agents). Bring them in and every agent can use them.")
          ) {
            Button("Review") { open = MarketOpen(model: model, sheet: .importAll) }
              .buttonStyle(.secondary(.small)).fixedSize()
          }
        }
      }
    }
  }

  private func line<End: View>(icon: ImageResource, title: Text, note: Text, @ViewBuilder end: () -> End) -> some View {
    HStack(spacing: 12) {
      Image(icon: icon).font(Typography.icon(20)).foregroundStyle(Palette.iconInk).frame(width: 32)
      VStack(alignment: .leading, spacing: 1) {
        title.foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        note.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      end()
    }
  }

  // MARK: Kettu's own

  private var matchesKettu: Bool { needle.isEmpty || String(localized: "Tutti tools").lowercased().contains(needle) }

  // MARK: The rest

  private var more: some View {
    Section {
      if let model = models.first {
        let workflows = models.reduce(into: Set<String>()) {
          $0.formUnion(WorkflowLibrary.of($1.host).entries.map(\.id))
        }
        NavigationLink {
          WorkflowsPage(hosts: models.map(\.host))
        } label: {
          LabeledContent {
            Text(workflows.count, format: .number)
          } label: {
            Label("Workflows", image: .workflowSquare)
          }
        }
        NavigationLink {
          MarketThemesPage(model: model)
        } label: {
          LabeledContent {
            if ThemeStore.shared.brokenActiveTheme == nil {
              Text(1 + ThemeStore.shared.installed.count, format: .number)
            } else {
              Text("Couldn't load").foregroundStyle(Palette.danger)
            }
          } label: {
            Label("Themes", image: .paint)
          }
        }
        NavigationLink {
          MarketYouPage(model: model)
        } label: {
          LabeledContent {
            let waiting = model.youNeedsAttentionCount
            if waiting > 0 { Text(waiting, format: .number).foregroundStyle(Palette.att) }
          } label: {
            Label("What you publish", image: .upload)
          }
        }
      }
    } header: {
      Text("More")
    }
  }
}

extension MarketFleet {
  init(over models: [MarketplaceModel]) { self.models = models }
}

/// An installed thing's row: its page behind it, its switch at the end.
struct ShelfRow: View {
  let item: ShelfItem
  @Environment(AppModel.self) private var app

  var body: some View {
    HStack(spacing: 12) {
      RowLink {
        page
      } label: {
        HStack(spacing: 12) {
          MarketRowMark(art: item.art)
          VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: item.title).foregroundStyle(Palette.ink).lineLimit(1)
            item.note.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      Toggle(isOn: Binding(get: { item.on }, set: { item.set($0) })) { Text(verbatim: item.title) }
        .labelsHidden()
        .toggleStyle(.soft)
    }
    .task {
      if let server = item.server, let url = item.places[0].siteURL(.kept(server)) {
        await SiteIcons.shared.load([url])
      }
    }
  }

  @ViewBuilder private var page: some View {
    let model = item.places[0]
    switch item.kind {
    case .plugin:
      if let plugin = item.plugin { PluginDestination(model: model, plugin: plugin) }
    case .server:
      if app.hosts.count == 1 {
        McpServerPage(model: model, serverId: item.key)
      } else if let listing = CommunityIds.listing(of: item.key) {
        CommunityItemPage(model: model, listingId: listing, name: item.title)
      } else if let server = item.server {
        MarketItemPage(model: model, item: .kept(server))
      }
    case .skill:
      if let listing = CommunityIds.listing(of: item.key) {
        CommunityItemPage(model: model, listingId: listing, name: item.title)
      } else if let skill = item.skill {
        MarketItemPage(model: model, item: .keptSkill(skill))
      }
    }
  }
}

/// Kettu's own tools, which every agent gets unless the user turned them off for it: the switch
/// turns them on or off for all of them, on every computer shown.
private struct KettuToolsRow: View {
  let models: [MarketplaceModel]

  /// Which agents of a computer go without.
  private func off(_ model: MarketplaceModel) -> [String]? { model.host.admin.settings?.mcp.kettu.off }

  private func on(_ model: MarketplaceModel) -> Bool {
    let off = off(model) ?? []
    return !model.agents.allSatisfy { off.contains($0.id) }
  }

  var body: some View {
    if let model = models.first {
      HStack(spacing: 12) {
        RowLink {
          MarketBuiltInPage(model: model)
        } label: {
          HStack(spacing: 12) {
            MarketTile(art: .kettu, size: .row)
            VStack(alignment: .leading, spacing: 1) {
              Text("Tutti tools").foregroundStyle(Palette.ink)
              note.font(Typography.scaled(13.5, relativeTo: .footnote)).foregroundStyle(Palette.ink3).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          .contentShape(Rectangle())
        }
        if models.contains(where: { off($0) != nil }) {
          Toggle(isOn: Binding(get: { models.contains(where: on) }, set: { set($0) })) { Text("Tutti tools") }
            .labelsHidden()
            .toggleStyle(.soft)
        }
      }
      .task {
        for model in models { model.host.admin.start() }
      }
    }
  }

  private var note: Text {
    let some = models.contains { model in
      let off = off(model) ?? []
      return model.agents.contains { off.contains($0.id) }
    }
    guard some else { return Text("Built in · all agents") }
    return models.contains(where: on) ? Text("Built in · some agents") : Text("Built in · no agents")
  }

  private func set(_ on: Bool) {
    for model in models where off(model) != nil {
      let ids = on ? [] : model.agents.map(\.id)
      Task {
        do {
          try await model.host.admin.update(HostSettingsPatch().kettuServerOff(ids))
        } catch {
          model.show(error.localizedDescription, ok: false)
        }
      }
    }
  }
}

/// The themes installed, from the Marketplace, plugins and files.
struct MarketThemesPage: View {
  let model: MarketplaceModel

  var body: some View {
    Form { InstalledThemesSection(model: model, needle: "") }
      .formPage(Text("Themes"), computer: model.host)
      .marketToasts(quiet: false)
  }
}

extension MarketplaceModel {
  /// How many MCP servers and skills the agents keep in files of their own.
  var ownCount: Int { McpLibrary.of(host).fresh.count + ownSkillsNotKept.count }

  /// The agents they are in.
  var ownAgents: [String] {
    var names: [String] = []
    for row in McpLibrary.of(host).fresh {
      for owner in McpWords.owners(row.sources, host: host) where !names.contains(owner) { names.append(owner) }
    }
    for skill in ownSkillsNotKept where !names.contains(host.agentName(skill.agentId)) {
      names.append(host.agentName(skill.agentId))
    }
    return Array(names.prefix(3))
  }
}

/// Paths as the Marketplace writes them.
enum InstalledList {
  /// A path with its home folder as `~`.
  static func homeShort(_ path: String) -> String {
    path.replacing(/^(\/Users\/[^\/]+|\/home\/[^\/]+|\/root|[A-Za-z]:\\Users\\[^\\]+)(?=[\\\/]|$)/, with: "~")
  }
}
