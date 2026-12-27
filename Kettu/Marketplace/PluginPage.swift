import KettuKit
import SwiftUI

// The page of an installed Kettu plugin: its head, the computers that have it, what it brings, what
// its script may do and the update that waits for the user. A plugin from the Kettu Marketplace
// keeps its own listing page, which draws the same sections.

extension InstalledKettuPlugin {
  /// Where it comes from, as a line under its name.
  @MainActor func publisher(model: MarketplaceModel) -> String {
    switch source {
    case .kettu:
      if let handle = origin?.firstMatch(of: /^@([^\/]+)\//)?.1 { return "@\(handle)" }
      return String(localized: "Tutti Marketplace")
    case .github(let url): return githubShort(url)
    case .local: return contents.author ?? String(localized: "A folder on this computer")
    }
  }

  /// What its script or plugin state is doing, in words.
  @MainActor var stateText: Text {
    if !enabled { return Text("Off") }
    if !missingRequiredSettings.isEmpty { return Text("Needs setup") }
    if contents.script == nil { return Text("Ready · Every agent") }
    switch scriptState {
    case "active": return Text("Script running")
    case "disabled", "crashed", "error": return Text("Script stopped after crashing")
    default: return Text("Script idle")
    }
  }

  var updatedDate: Date { Date(timeIntervalSince1970: updatedAt / 1000) }
}

/// The page a plugin opens on: its listing's page when it came from the Kettu Marketplace, else
/// its own.
struct PluginDestination: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  var body: some View {
    if case .kettu(let id) = plugin.source {
      CommunityItemPage(model: model, listingId: id, name: model.pluginName(plugin))
    } else {
      KettuPluginPage(model: model, pluginId: plugin.id)
    }
  }
}

// MARK: Parts shared with a listing's page

/// What a package that was read can do: its script and each permission, or that it runs nothing.
struct PluginRunsSection: View {
  let contents: PluginContents

  var body: some View {
    Section {
      if contents.script != nil {
        PluginLine(
          icon: .code, title: Text("Runs a script on this computer"),
          note: Text("In an isolated sandbox of its own, reaching only what the permissions below allow."))
        let rows = PluginPermission.listed(contents.permissions)
        if rows.isEmpty {
          PluginLine(icon: .info, title: Text("Asks for nothing beyond its own settings and storage"))
        } else {
          ForEach(rows) { PluginPermissionLine(permission: $0) }
        }
      } else {
        PluginLine(
          icon: .info, title: Text("Runs no code"),
          note: Text("It only adds its items; nothing of it runs on its own."))
      }
      if contents.hooks {
        PluginLine(
          icon: .info, title: Text("Hooks"),
          note: Text("Its hooks are written for other tools. Tutti doesn't run them."))
      }
    } header: {
      Text("What it can do")
    }
  }
}

/// A listing not downloaded yet: whether it runs a script, and that its permissions come first.
struct PluginListedRuns: View {
  let script: Bool

  var body: some View {
    Section {
      if script {
        PluginLine(
          icon: .code, title: Text("Runs a script on this computer"),
          note: Text(
            "Its permissions are listed before you install it, and an update that asks for more waits for you."))
      } else {
        PluginLine(
          icon: .info, title: Text("Runs no code"),
          note: Text("It only adds its items; nothing of it runs on its own."))
      }
    } header: {
      Text("What it can do")
    }
  }
}

/// The note on an update that asks for more, with the button that opens its card.
struct PluginHeldBanner: View {
  let plugin: InstalledKettuPlugin
  @Binding var sheet: MarketSheet?

  var body: some View {
    if let held = plugin.held {
      Section {
        Banner(tone: .warn, icon: .alert) {
          VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
              (held.version.map { Text("\($0) asks for more") } ?? Text("An update asks for more")).fontWeight(.medium)
              Text("It needs permissions the installed version doesn't have. Nothing changes until you update.")
            }
            Button("View update") { sheet = .pluginUpdate(plugin.id) }.buttonStyle(.secondary(.small))
          }
        }
        .formBareRow()
      }
    } else if let error = plugin.updateError {
      Section {
        MarketNote(text: Text("Couldn't check for an update: \(error)"))
      }
    }
  }
}

/// "From <plugin>" on a skill or server the plugin brought, which leaves only with it.
struct PluginOriginSection: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin

  var body: some View {
    Section {
      NavigationLink {
        PluginDestination(model: model, plugin: plugin)
      } label: {
        TwoLineLabel(
          title: Text("From \(model.pluginName(plugin))"), note: Text("It leaves only with its plugin."), icon: .puzzle)
      }
    }
  }
}

// MARK: An installed plugin's own page

/// 从外部入口（如路由深链）直达某台电脑上单个插件的单一家园页面。
struct PluginRouteView: View {
  let host: HostModel
  let pluginId: String
  @State private var model: MarketplaceModel

  init(host: HostModel, pluginId: String) {
    self.host = host
    self.pluginId = pluginId
    _model = State(initialValue: MarketplaceModel.of(host))
  }

  var body: some View {
    KettuPluginPage(model: model, pluginId: pluginId)
      .task(id: host.state.isConnected) {
        guard host.state.isConnected else { return }
        await model.open()
      }
  }
}

/// An installed plugin on one computer, with the others that have it too.
struct KettuPluginPage: View {
  let model: MarketplaceModel
  let pluginId: String
  @Environment(AppModel.self) private var app
  @State private var open: MarketOpen?
  @State private var removing: HostModel?
  @Environment(\.dismiss) private var dismiss

  private var plugin: InstalledKettuPlugin? { model.kettuPlugins.plugin(pluginId) }

  private var models: [MarketplaceModel] { app.hosts.map(MarketplaceModel.of) }

  var body: some View {
    Form {
      if let plugin {
        content(plugin)
      } else if !model.kettuPlugins.loaded {
        FormLoadingRow().padding(.vertical, 40).formBareRow()
      } else {
        MarketNote(text: Text("This plugin isn't installed on \(model.host.displayName)."))
      }
    }
    .deskForm()
    .contentMargins(.top, -6, for: .scrollContent)
    .kettuNavigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let link = (plugin?.contents.repository ?? plugin?.contents.homepage).flatMap(URL.init(string:)) {
        ToolbarItem(placement: .topBarTrailing) {
          ShareLink(item: link) { Image(icon: .share) }.accessibilityLabel("Share")
        }
      }
    }
    .modifier(MarketSheetPresenter(open: $open))
    .marketToasts(quiet: open != nil)
    .marketPlacesFollowed()
    .confirmationDialog(
      Text("Remove \(plugin.map(model.pluginName) ?? pluginId) from \(removing?.displayName ?? "")?"),
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
      presenting: removing
    ) { host in
      Button("Remove", role: .destructive) {
        let from = MarketplaceModel.of(host)
        guard let plugin = from.kettuPlugins.plugin(pluginId) else { return }
        Task {
          await from.uninstallPlugin(plugin)
          if model.kettuPlugins.plugin(pluginId) == nil { dismiss() }
        }
      }
    } message: { host in
      MarketplaceModel.uninstallMessage(for: MarketplaceModel.of(host).kettuPlugins.plugin(pluginId))
    }
  }

  @ViewBuilder private func content(_ plugin: InstalledKettuPlugin) -> some View {
    let contents = plugin.contents
    let publisher = plugin.publisher(model: model)
    Section {
      MarketHero(
        art: .kettuPlugin(name: contents.name, icon: contents.icon),
        title: model.pluginName(plugin),
        kind: plugin.development ? String(localized: "Plugin in development") : String(localized: "Plugin"),
        publisher: publisher, about: contents.shownDescription(locale: WorkflowLocale.code)
      ) {
        if plugin.held != nil {
          MarketHeroButton(title: Text("Review update")) {
            open = MarketOpen(model: model, sheet: .pluginUpdate(plugin.id))
          }
        }
      }
    }
    MarketPlacesSection { other in
      guard let there = other.kettuPlugins.plugin(pluginId) else { return MarketPlace() }
      return other.place(
        there, open: other === model ? nil : { app.open(.plugin(hostId: other.host.id, pluginId: $0.id)) })
    }
    PluginHomeSections(
      model: model, plugin: plugin,
      sheet: Binding(
        get: { open?.sheet }, set: { open = $0.map { MarketOpen(model: model, sheet: $0) } }))
    PluginAbout(model: model, plugin: plugin, publisher: publisher)
    Section {
      ForEach(models.filter { $0.host.state.isConnected && $0.kettuPlugins.plugin(pluginId) != nil }, id: \.host.id) {
        other in
        MarketRemoveRow(title: Text("Remove from \(other.host.displayName)…")) { removing = other.host }
      }
    }
  }
}

/// A plugin's version, who publishes it, where it is from and its license, with the ways to change
/// its version.
struct PluginAbout: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  let publisher: String

  var body: some View {
    let contents = plugin.contents
    let busy = model.busy.contains(MarketplaceModel.pluginBusy(plugin.id))
    let day = plugin.updatedDate.formatted(.dateTime.month(.abbreviated).day())
    Section {
      LabeledContent("Version") {
        Text(verbatim: [contents.version, day].compactMap(\.self).joined(separator: " · ")).monospacedDigit()
      }
      LabeledContent("Publisher") { Text(verbatim: publisher) }
      if let license = contents.license { LabeledContent("License") { Text(verbatim: license) } }
      if let site = contents.homepage.flatMap(URL.init(string:)) {
        MarketOutRow(title: Text("Website"), url: site)
      }
      if let source = contents.repository.flatMap(URL.init(string:)), source.absoluteString != contents.homepage {
        MarketOutRow(title: Text("Source"), url: source)
      }
      MarketActionRow(title: Text("Check for updates"), busy: busy) { Task { await model.checkPluginUpdate(plugin) } }
      if let previous = plugin.previous {
        MarketActionRow(
          title: previous.version.map { Text("Roll back to \($0)") } ?? Text("Roll back"), busy: busy
        ) { Task { await model.rollBackPlugin(plugin) } }
      }
    } header: {
      Text("About")
    }
  }
}
