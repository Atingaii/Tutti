import KettuKit
import SwiftUI

// Installing a Kettu plugin: the one consent that lists what the package adds, where it connects
// and what its script may do; the card of an update that asks for more; and the sheet that adds a
// plugin from a GitHub address. Nothing is installed or run before the user agrees.

/// The names of a few items, then how many more.
private func names(_ list: [String], prefix: String = "") -> String {
  let shown = list.prefix(4).map { prefix + $0 }
  let more = list.count - shown.count
  return more > 0 ? shown.joined(separator: ", ") + " +\(more)" : shown.joined(separator: ", ")
}

/// A GitHub address without its scheme.
func githubShort(_ url: String) -> String {
  url.replacing(/^https?:\/\//, with: "").replacing(/\/$/, with: "")
}

/// Whether text is an address on github.com the host can read a plugin from.
func isGithubAddress(_ text: String) -> Bool {
  guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)) else { return false }
  return url.scheme == "https" && url.host() == "github.com" && url.path.count > 1
}

// MARK: What a package adds and may do

/// The sections both the consent and a plugin's page list: what it adds, where it connects and what
/// its script may do.
struct PluginHolds: View {
  let contents: PluginContents

  var body: some View {
    let adds = addLines
    if !adds.isEmpty {
      Section("What it adds") {
        ForEach(adds, id: \.id) { line in
          PluginLine(icon: line.icon, title: line.title, note: line.note)
        }
      }
    }
    if !contents.servers.isEmpty {
      Section("Where it connects") {
        ForEach(contents.servers, id: \.name) { server in
          PluginLine(
            icon: .mcp, title: Text("MCP server \(server.name)"),
            note: server.isRemote ? Text("Connects to \(server.place)") : Text("Runs \(server.runs)"))
        }
      }
    }
    if contents.script != nil { script }
  }

  private struct AddLine {
    let id: String
    let icon: ImageResource
    let title: Text
    let note: Text?
  }

  @MainActor private var addLines: [AddLine] {
    var lines: [AddLine] = []
    func add(_ id: String, _ icon: ImageResource, _ title: Text, _ note: String) {
      lines.append(AddLine(id: id, icon: icon, title: title, note: Text(verbatim: note)))
    }
    if !contents.skills.isEmpty {
      add(
        "skills", .sparkles, Text("^[\(contents.skills.count) Skill](inflect: true)"),
        names(contents.skills.map(\.name)))
    }
    if !contents.commands.isEmpty {
      add(
        "commands", .slash, Text("^[\(contents.commands.count) command](inflect: true)"),
        names(contents.commands.map(\.name), prefix: "/"))
    }
    if !contents.roles.isEmpty {
      add(
        "roles", .user, Text("^[\(contents.roles.count) role](inflect: true)"), names(contents.roles.map(\.name)))
    }
    if !contents.workflows.isEmpty {
      lines.append(
        AddLine(
          id: "workflows", icon: .flow, title: Text("^[\(contents.workflows.count) Workflow](inflect: true)"),
          note: Text(
            "\(names(contents.workflows.map(\.name))) · Each waits for your approval before it starts a task")))
    }
    if !contents.themes.isEmpty {
      add(
        "themes", .paint, Text("^[\(contents.themes.count) theme](inflect: true)"),
        names(contents.themes.map(\.name)))
    }
    if !contents.templates.isEmpty {
      add(
        "templates", .layers, Text("^[\(contents.templates.count) template](inflect: true)"),
        names(contents.templates.map(\.name)))
    }
    if let backend = contents.memoryBackend {
      let title = backend.shownTitle(locale: WorkflowLocale.code)
      let layers = MemoryText.formattedLayers(backend.layers)
      lines.append(
        AddLine(
          id: "memoryBackend",
          icon: .brain,
          title: Text("Memory provider: \(title)"),
          note: Text("Supports \(layers) memory; choose it in Settings › Memory")
        ))
    }
    if !contents.settings.isEmpty {
      add(
        "settings", .settings, Text("Settings of its own"),
        names(contents.settings.map { $0.shownTitle(locale: WorkflowLocale.code) }))
    }
    return lines
  }

  @ViewBuilder private var script: some View {
    let rows = PluginPermission.listed(contents.permissions)
    Section {
      if rows.isEmpty {
        PluginLine(icon: .info, title: Text("Asks for nothing beyond its own settings and storage"))
      } else {
        ForEach(rows) { PluginPermissionLine(permission: $0) }
      }
    } header: {
      Text("What its script may do")
    } footer: {
      FormFootnoteMark {
        Text("It runs in an isolated sandbox of its own, reaching only what these permissions allow.")
      }
    }
  }
}

// MARK: The consent

/// The one card an install asks for. It reads the package first, and a card closed without
/// installing gives the held package back.
struct PluginConsentSheet: View {
  let model: MarketplaceModel
  let source: PluginSource
  let title: String

  private enum Phase {
    case loading
    case ready(PluginPlan)
    case failed(String)
  }

  @State private var phase = Phase.loading
  @State private var busy = false
  @State private var done = false
  @State private var failure: String?
  /// The other computers that get it too.
  @State private var also: Set<String> = []
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss

  private var host: HostModel { model.host }

  /// The other computers it can go to at once: online, without it. A folder is on this one alone.
  private var others: [HostModel] {
    if case .local = source { return [] }
    return app.hosts.filter { other in
      other.id != host.id && other.state.isConnected
        && !MarketplaceModel.of(other).kettuPlugins.installed.contains { $0.source == source }
    }
  }

  private var name: String {
    if case .ready(let plan) = phase { return plan.contents.shownTitle(locale: WorkflowLocale.code) }
    return title
  }

  private var replaces: Bool {
    if case .ready(let plan) = phase { return plan.replaces != nil }
    return false
  }

  var body: some View {
    NavigationStack {
      Form {
        switch phase {
        case .loading:
          Section { FormLoadingRow().padding(.vertical, 40).formBareRow() }
        case .failed(let message):
          Section {
            Banner(tone: .bad, icon: .alert) { Text("Couldn't read the plugin: \(message)") }.formBareRow()
          }
          Section {
            Button {
              Task { await read() }
            } label: {
              Label("Try again", image: .refresh)
            }
          }
        case .ready(let plan):
          ready(plan)
        }
      }
      .formPage(replaces ? Text("Replace \(name)") : Text("Install \(name)"), computer: host)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          if busy {
            DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
          } else if case .ready(let plan) = phase {
            Button {
              Task { await install(plan) }
            } label: {
              Text("Install").foregroundStyle(plan.blocked == nil ? Palette.primaryInk : Palette.faint)
            }
            .disabled(plan.blocked != nil)
          }
        }
      }
    }
    .interactiveDismissDisabled(busy)
    .task { await read() }
    .onDisappear {
      guard !done, case .ready(let plan) = phase else { return }
      let client = host.client
      Task { try? await client.discardPlugin(token: plan.token) }
    }
  }

  @ViewBuilder private func ready(_ plan: PluginPlan) -> some View {
    let contents = plan.contents
    Section {
      MarketRow(
        tile: MarketTile(
          art: .kettuPlugin(
            name: contents.name, icon: contents.icon),
          size: .list),
        title: contents.shownTitle(locale: WorkflowLocale.code), tight: true
      ) {
        MarketFacts(
          kind: MarketKind(text: String(localized: "Plugin"), icon: .puzzle),
          parts: byline(plan).map { Text(verbatim: $0) })
      } trailing: {
        EmptyView()
      }
      .marketRowInsets(tight: true)
      .listRowSeparator(.hidden, edges: .bottom)
      Label {
        Text("Read and checked. Nothing of it has run.")
      } icon: {
        Image(icon: .shieldCheck).foregroundStyle(Palette.success)
      }
    }
    if let blocked = plan.blocked {
      Section {
        Banner(tone: .bad, icon: .alert) { Text(verbatim: blocked) }.formBareRow()
      }
    }
    PluginHolds(contents: contents)
    if !replaces, !others.isEmpty {
      Section {
        ForEach(others) { other in
          Toggle(
            isOn: Binding(
              get: { also.contains(other.id) },
              set: { if $0 { also.insert(other.id) } else { also.remove(other.id) } })
          ) {
            HStack(spacing: 10) {
              HostIcon(other.info, size: 19)
              Text(verbatim: other.displayName)
            }
          }
          .disabled(busy)
        }
      } header: {
        Text("Install on these too")
      } footer: {
        Text("Each computer gets it only if it reads the same version with the same permissions.")
      }
    }
    Section {
      if contents.hooks {
        Label {
          Text("Its hooks are written for other tools. Tutti doesn't run them.")
        } icon: {
          Image(icon: .info)
        }
      }
      if !contents.warnings.isEmpty {
        Label {
          Text("Left out: \(contents.warnings.prefix(3).joined(separator: "; "))")
        } icon: {
          Image(icon: .info)
        }
      }
      Label {
        contents.script != nil
          ? Text(
            "A script can't read your files, run commands or reach other sites than those listed. An update that asks for more waits for your answer."
          ) : Text("It adds the items above and runs no code.")
      } icon: {
        Image(icon: contents.script != nil ? .lock : .info)
      }
    } footer: {
      if let failure {
        FormFootnoteMark { Text("Couldn't install it: \(failure)").foregroundStyle(Palette.dangerStrong) }
      }
    }
  }

  /// "@lena · 1.2.0": where it comes from and its version.
  private func byline(_ plan: PluginPlan) -> [String] {
    let from: String =
      switch plan.source {
      case .kettu(let id):
        if case .read(.listed(let listing, _, _))? = model.listings[id] {
          "@\(listing.handle)"
        } else {
          String(localized: "Tutti Marketplace")
        }
      case .github(let url): githubShort(url)
      case .local: String(localized: "A folder on this computer")
      }
    return [from] + [plan.contents.version].compactMap(\.self)
  }

  private func read() async {
    phase = .loading
    do {
      phase = .ready(try await host.client.inspectPlugin(source))
    } catch {
      phase = .failed(error.localizedDescription)
    }
  }

  private func install(_ plan: PluginPlan) async {
    busy = true
    failure = nil
    defer { busy = false }
    do {
      let others = others.filter { also.contains($0.id) }
      try await model.installPlan(plan)
      done = true
      for other in others { await Self.install(plan, on: .of(other)) }
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }

  /// Installs on another computer what was agreed to here, and nothing else: that computer reads
  /// the package itself, and one that differs is put back.
  private static func install(_ plan: PluginPlan, on model: MarketplaceModel) async {
    let host = model.host
    do {
      let own = try await host.client.inspectPlugin(plan.source)
      guard own.blocked == nil, own.replaces == nil, own.contents == plan.contents else {
        try? await host.client.discardPlugin(token: own.token)
        model.show(
          own.blocked ?? String(localized: "\(host.displayName) reads another version. Install it from there."),
          ok: false)
        return
      }
      try await model.installPlan(own)
    } catch {
      model.show("\(host.displayName): \(error.localizedDescription)", ok: false)
    }
  }
}

// MARK: A held update

/// The card of an update that asks for more: only what is new, the rest folded away.
struct PluginUpdateSheet: View {
  let model: MarketplaceModel
  let pluginId: String
  @State private var busy = false
  @State private var failure: String?
  @State private var showsUnchanged = false
  @Environment(\.dismiss) private var dismiss

  private var host: HostModel { model.host }
  private var plugin: InstalledKettuPlugin? { model.kettuPlugins.plugin(pluginId) }

  var body: some View {
    NavigationStack {
      Form {
        if let plugin, let held = plugin.held {
          content(plugin, held)
        } else {
          Section {
            Banner(tone: .neutral, icon: .info) { Text("This update is no longer waiting.") }.formBareRow()
          }
        }
      }
      .formPage(heading, computer: host)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Stay on current version") { Task { await stay() } }
            .disabled(busy || plugin?.held == nil)
        }
        ToolbarItem(placement: .confirmationAction) {
          if busy {
            DotMatrix(phase: .chase, size: 16, tint: Palette.ink3)
          } else {
            Button {
              Task { await apply() }
            } label: {
              Text("Update").foregroundStyle(plugin?.held == nil ? Palette.faint : Palette.primaryInk)
            }
            .disabled(plugin?.held == nil)
          }
        }
      }
    }
    .interactiveDismissDisabled(busy)
  }

  @MainActor private var heading: Text {
    guard let plugin else { return Text("Update") }
    let name = model.pluginName(plugin)
    if let version = plugin.held?.version { return Text("Update \(name) to \(version)") }
    return Text("Update \(name)")
  }

  @ViewBuilder private func content(_ plugin: InstalledKettuPlugin, _ held: PluginHeldUpdate) -> some View {
    Section {
      MarketRow(
        tile: MarketTile(art: .kettuPlugin(name: plugin.contents.name, icon: plugin.contents.icon), size: .list),
        title: model.pluginName(plugin), tight: true
      ) {
        MarketFacts(
          kind: MarketKind(text: String(localized: "Plugin"), icon: .puzzle),
          parts: [
            plugin.contents.version.map { current in
              held.version.map { next in Text(verbatim: "\(current) → \(next)") } ?? Text(verbatim: current)
            } ?? Text("A newer version")
          ])
      } trailing: {
        EmptyView()
      }
      .marketRowInsets(tight: true)
      .listRowSeparator(.hidden, edges: .bottom)
      Label {
        Text("It asks for more than the version you have. Nothing changes until you update.")
      } icon: {
        Image(icon: .alert).foregroundStyle(Palette.warning)
      }
    }
    Section {
      if held.script && plugin.contents.script == nil {
        PluginLine(icon: .code, title: Text("Now runs a script"), high: false)
      }
      ForEach(PluginPermission.listed(held.permissions)) { PluginPermissionLine(permission: $0) }
    } header: {
      if let version = held.version { Text("New in \(version)") } else { Text("New in this update") }
    } footer: {
      if let failure {
        FormFootnoteMark { Text("Couldn't update: \(failure)").foregroundStyle(Palette.dangerStrong) }
      }
    }
    let kept = PluginPermission.listed(held.unchanged)
    if !kept.isEmpty {
      Section {
        DisclosureGroup(isExpanded: $showsUnchanged) {
          ForEach(kept) { PluginPermissionLine(permission: $0) }
        } label: {
          Text("Unchanged permissions · ^[\(kept.count) permission](inflect: true)")
        }
      }
    }
  }

  private func apply() async {
    guard let plugin else { return }
    busy = true
    failure = nil
    defer { busy = false }
    do {
      try await model.applyHeldUpdate(plugin)
      dismiss()
    } catch {
      failure = error.localizedDescription
    }
  }

  private func stay() async {
    guard let plugin else { return }
    busy = true
    await model.declineHeldUpdate(plugin)
    busy = false
    dismiss()
  }
}

// MARK: From GitHub

/// A plugin from a GitHub address: the computer reads it and the consent follows.
struct AddPluginSheet: View {
  let model: MarketplaceModel
  /// Asks for a sheet to follow this one once it closes.
  let follow: (MarketSheet) -> Void
  @State private var url = ""
  @Environment(\.putAway) private var putAway

  private var link: String { url.trimmingCharacters(in: .whitespaces) }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      MarketSheetHead(
        title: String(localized: "Add a plugin from GitHub"),
        note: String(
          localized:
            "\(model.host.displayName) reads the plugin and shows what it adds and may do before anything is installed."
        ))
      MarketSheetCard {
        SheetField(prompt: "https://github.com/owner/repo", text: $url).keyboardType(.URL)
      }
      Group {
        if !link.isEmpty && !isGithubAddress(link) {
          Text("Enter an address on github.com.")
        } else {
          Text("A repository, or a folder in one, on github.com.")
        }
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
      .padding(.top, 8)
      SheetButton(title: Text("Continue"), busy: false) {
        let source = PluginSource.github(url: link)
        let title = link.split(separator: "/").last.map(String.init) ?? link
        putAway()
        follow(.pluginInstall(source, title: title))
      }
      .disabled(!isGithubAddress(link))
    }
  }
}
