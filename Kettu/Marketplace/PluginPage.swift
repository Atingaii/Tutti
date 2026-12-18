import KettuKit
import SwiftUI

// The pages of an installed Kettu plugin: its head, what it holds, what its script may do, the
// update that waits for the user, and the bar with its switch and the rest in a menu. A plugin
// from the Kettu Marketplace keeps its own listing page, which draws the same sections.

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

/// "Runs and needs" of a package that was read: its script and each permission, or that it has none.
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
      Text("Runs and needs")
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
      Text("Runs and needs")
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

/// What an installed plugin's controls do, in the bar's ••• menu.
struct PluginMenu: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  @Binding var uninstalling: Bool

  var body: some View {
    Button {
      Task { await model.checkPluginUpdate(plugin) }
    } label: {
      Label("Check for updates", image: .refresh)
    }
    if let previous = plugin.previous {
      Button {
        Task { await model.rollBackPlugin(plugin) }
      } label: {
        Label(
          previous.version.map { String(localized: "Roll back to \($0)") } ?? String(localized: "Roll back"),
          image: .undo)
      }
    }
    Divider()
    Button(role: .destructive) {
      uninstalling = true
    } label: {
      Label("Uninstall…", image: .trash)
    }
    .destructiveMenuIcon()
  }
}

/// The bar at an installed plugin's foot: Review update while one waits, else Installed with its
/// switch and the menu.
struct PluginBar: View {
  let model: MarketplaceModel
  let plugin: InstalledKettuPlugin
  var newer: String?
  @Binding var sheet: MarketSheet?
  @Binding var uninstalling: Bool

  var body: some View {
    let busy = model.busy.contains(MarketplaceModel.pluginBusy(plugin.id))
    if plugin.held != nil {
      MarketBar {
        MarketBarAction(title: Text("Review update"), busy: busy) { sheet = .pluginUpdate(plugin.id) }
        MarketBarMore { PluginMenu(model: model, plugin: plugin, uninstalling: $uninstalling) }
      }
    } else if let newer {
      MarketBar {
        MarketBarAction(title: Text("Update to \(newer)"), busy: busy) {
          Task { await model.checkPluginUpdate(plugin) }
        }
        MarketBarMore { PluginMenu(model: model, plugin: plugin, uninstalling: $uninstalling) }
      }
    } else {
      MarketInstalledBar(
        note: plugin.stateText,
        on: Binding(get: { plugin.enabled }, set: { on in Task { await model.setPluginOn(plugin, on) } }),
        switchLabel: Text("\(model.pluginName(plugin)) on")
      ) {
        PluginMenu(model: model, plugin: plugin, uninstalling: $uninstalling)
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
    _model = State(initialValue: MarketplaceModel(host: host))
  }

  var body: some View {
    KettuPluginPage(model: model, pluginId: pluginId)
      .task(id: host.state.isConnected) {
        guard host.state.isConnected else { return }
        await model.open()
      }
  }
}

struct KettuPluginPage: View {
  let model: MarketplaceModel
  let pluginId: String
  @State private var sheet: MarketSheet?
  @State private var uninstalling = false
  @Environment(\.dismiss) private var dismiss

  private var plugin: InstalledKettuPlugin? { model.kettuPlugins.plugin(pluginId) }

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
    .contentMargins(.top, -16, for: .scrollContent)
    .navigationTitle(Text(verbatim: ""))
    .navigationBarTitleDisplayMode(.inline)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let plugin {
        PluginBar(model: model, plugin: plugin, sheet: $sheet, uninstalling: $uninstalling)
      }
    }
    .ignoresSafeArea(.keyboard, edges: .bottom)
    .sheet(item: $sheet) { MarketSheetView(model: model, sheet: $0) }
    .overlay(alignment: .bottom) {
      if let toast = model.toast, sheet == nil {
        MarketToastView(toast: toast) { model.toast = nil }
          .padding(.bottom, 80)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: model.toast)
    .confirmationDialog(
      plugin.map { Text("Uninstall \(model.pluginName($0))?") } ?? Text("Uninstall?"), isPresented: $uninstalling,
      titleVisibility: .visible
    ) {
      Button("Uninstall", role: .destructive) {
        guard let plugin else { return }
        Task {
          await model.uninstallPlugin(plugin)
          if model.kettuPlugins.plugin(pluginId) == nil { dismiss() }
        }
      }
    } message: {
      Text("It leaves with everything it brought: its skills, MCP servers, commands, roles and Workflows.")
    }
    .task { await model.kettuPlugins.follow() }
  }

  @ViewBuilder private func content(_ plugin: InstalledKettuPlugin) -> some View {
    let contents = plugin.contents
    let locale = WorkflowLocale.code
    Section {
      MarketHeadCard(
        art: .kettuPlugin(name: contents.name, title: model.pluginName(plugin), icon: contents.icon),
        title: model.pluginName(plugin),
        kind: MarketKind(text: String(localized: "Plugin"), icon: .puzzle),
        line: contents.shownDescription(locale: locale)
      ) {
        MarketByLine(
          parts: [Text(verbatim: plugin.publisher(model: model))]
            + (plugin.development ? [Text("Dev")] : []))
      } facts: {
        MarketFactGrid(facts: PluginFacts.of(plugin))
      }
    }
    PluginHomeSections(model: model, plugin: plugin, sheet: $sheet, uninstalling: $uninstalling)
    PluginSide(plugin: plugin, publisher: plugin.publisher(model: model))
  }
}

enum PluginFacts {
  @MainActor static func of(_ plugin: InstalledKettuPlugin) -> [MarketFactGrid.Fact] {
    var facts = [
      MarketFactGrid.Fact(
        name: Text("Works with"),
        value: AnyView(Text("Every agent")))
    ]
    if let version = plugin.contents.version {
      facts.append(.init(name: Text("Version"), value: AnyView(Text(verbatim: version).monospacedDigit())))
    }
    facts.append(
      .init(
        name: Text("Updated"),
        value: AnyView(Text(plugin.updatedDate.formatted(date: .abbreviated, time: .omitted)))))
    facts.append(
      .init(
        name: Text("Runs a script"),
        value: AnyView(plugin.contents.script != nil ? Text("Yes") : Text("No"))))
    return facts
  }
}

/// Who publishes it, where it is from, its license and the format it is in.
struct PluginSide: View {
  let plugin: InstalledKettuPlugin
  let publisher: String

  var body: some View {
    let contents = plugin.contents
    Section {
      LabeledContent {
        Text(verbatim: publisher)
      } label: {
        Label("Publisher", image: .user)
      }
      if let license = contents.license {
        LabeledContent {
          Text(verbatim: license)
        } label: {
          Label("License", image: .doc)
        }
      }
      LabeledContent {
        Text("Agent Plugins")
      } label: {
        Label("Format", image: .package)
      }
      if let site = contents.homepage.flatMap(URL.init(string:)) {
        OutLink(
          title: Text("Website"), icon: .globe, value: Text(verbatim: site.host() ?? site.absoluteString), url: site)
      }
      if let source = contents.repository.flatMap(URL.init(string:)), source.absoluteString != contents.homepage {
        OutLink(title: Text("Source"), icon: .sourceCode, value: Text(verbatim: source.lastPathComponent), url: source)
      }
    }
  }
}
