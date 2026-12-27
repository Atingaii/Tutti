import KettuKit
import SwiftUI

/// The sheets the Marketplace's rows and pages open.
enum MarketSheet: Identifiable {
  case connect(CatalogServer?, MarketServer?)
  case install(MarketThing)
  /// A Kettu plugin's package, inspected from `source`, with the consent to install it.
  case pluginInstall(PluginSource, title: String)
  /// An update of an installed plugin that asks for more, which waits for the user.
  case pluginUpdate(String)
  case serverAgents(MarketServer)
  case skillAgents(MarketSkill)
  case keys(MarketServer)
  case addSkill
  case addFromGitHub
  case addPlugin
  case addWorkflow
  case addServer
  case added(AddedServer)
  case skillFolder
  case importAll
  case report(listingId: String, name: String)
  case bundle(BundlePlan, kept: MarketServer?)
  case publishFolder
  case publishCheck(path: String, draftId: String?)
  case publishFlow(path: String?, draftId: String?)
  case profile(String)
  case editListing(MineListing)
  case files(MineListing, String)
  /// Importing what discovery found: every row, or the one given.
  case importMcp(String?)
  case terminalOn(String)
  case terminalOff(McpTerminalRow)
  case terminalDrift(McpTerminalRow)
  case terminalRestore(McpTerminalRow)
  /// A library server's tools that changed since the user accepted them.
  case toolReview(serverId: String, title: String)

  var id: String {
    switch self {
    case .connect(let s, let k): "connect:\(s?.id ?? k?.id ?? "")"
    case .install(let thing): "install:\(thing.id)"
    case .pluginInstall(let source, _): "pluginInstall:\(source)"
    case .pluginUpdate(let id): "pluginUpdate:\(id)"
    case .serverAgents(let s): "agents:\(s.id)"
    case .skillAgents(let s): "skillAgents:\(s.id)"
    case .keys(let s): "keys:\(s.id)"
    case .addSkill: "addSkill"
    case .addFromGitHub: "addFromGitHub"
    case .addPlugin: "addPlugin"
    case .addWorkflow: "addWorkflow"
    case .addServer: "addServer"
    case .added(let a): "added:\(a.id)"
    case .skillFolder: "skillFolder"
    case .importAll: "importAll"
    case .report(let id, _): "report:\(id)"
    case .bundle(let plan, _): "bundle:\(plan.token ?? plan.name)"
    case .publishFolder: "publishFolder"
    case .publishCheck(let path, let draft): "publishCheck:\(path):\(draft ?? "")"
    case .publishFlow(let path, let draft): "publishFlow:\(path ?? ""):\(draft ?? "")"
    case .profile: "profile"
    case .editListing(let l): "editListing:\(l.id)"
    case .files(let l, let v): "files:\(l.id)@\(v)"
    case .importMcp(let row): "importMcp:\(row ?? "")"
    case .terminalOn(let target): "terminalOn:\(target)"
    case .terminalOff(let row): "terminalOff:\(row.target)"
    case .terminalDrift(let row): "terminalDrift:\(row.target)"
    case .terminalRestore(let row): "terminalRestore:\(row.target)"
    case .toolReview(let id, _): "toolReview:\(id)"
    }
  }

  /// One of the MCP library's own sheets.
  var mcp: Bool {
    switch self {
    case .addServer, .importMcp, .terminalOn, .terminalOff, .toolReview: true
    default: false
    }
  }

  /// A sheet that takes the whole height: a form, a folder browser or a page of its own.
  var tall: Bool {
    switch self {
    case .addServer, .skillFolder, .importAll, .bundle, .pluginInstall, .pluginUpdate, .publishFolder, .publishCheck,
      .publishFlow, .editListing, .files, .importMcp, .terminalOn, .terminalOff,
      .toolReview:
      true
    default: false
    }
  }
}

/// The Marketplace over every computer, or over the one it was opened from: what there is to
/// install, and what is installed.
struct MarketplaceView: View {
  let hostId: String?
  let tab: MarketTab
  @Environment(AppModel.self) private var app
  /// The computer whose catalog is shown, kept while it is online.
  @State private var leadId: String?

  init(hostId: String? = nil, tab: MarketTab = .all) {
    self.hostId = hostId
    self.tab = tab
  }

  var body: some View {
    let hosts = hostId.map { id in app.hosts.filter { $0.id == id } } ?? app.hosts
    let online = hosts.filter(\.state.isConnected)
    let lead = online.first { $0.id == leadId } ?? online.first ?? hosts.first
    if let lead {
      MarketplacePage(hosts: hosts, model: .of(lead), tab: tab)
        .onAppear { leadId = lead.id }
        .onChange(of: lead.id) { _, now in leadId = now }
    } else {
      ContentUnavailableView(
        "No computer yet", image: .computer, description: Text("Add a computer to install things on it.")
      )
      .deskGround()
      .kettuNavigationTitle(Text("Marketplace"), ground: Palette.desk)
      .navigationBarTitleDisplayMode(.inline)
    }
  }
}

private struct MarketplacePage: View {
  let hosts: [HostModel]
  /// The computer whose catalog and search are shown.
  @Bindable var model: MarketplaceModel
  let tab: MarketTab
  @Environment(AppModel.self) private var app
  @State private var open: MarketOpen?
  @State private var opened = false
  @State private var showingYou = false
  @State private var showingThemes = false
  /// A library server's page opened at launch in a Debug build.
  @State private var launchServer: String?
  /// A Discover catalog item opened at launch in a Debug build.
  @State private var launchItem: MarketItem?

  private var host: HostModel { model.host }
  private var fleet: MarketFleet { MarketFleet(hosts) }
  private var online: [MarketplaceModel] { fleet.models.filter { $0.host.state.isConnected } }

  var body: some View {
    let library = WorkflowLibrary.of(host)
    ScrollViewReader { reader in
      Form {
        Section { MarketTop(model: model, library: library) }.id("market-top")
        if online.isEmpty {
          Section {
            MarketNote(
              text: hosts.count == 1
                ? Text("\(host.displayName) is offline. The Marketplace shows once it is back.")
                : Text("Your computers are offline. The Marketplace shows once one is back.")
            )
            .padding(.top, 14)
          }
        } else {
          ForEach(online, id: \.host.id) { MarketFinishingBanners(model: $0) }
          switch model.space {
          case .discover: MarketDiscoverBody(model: model, library: library, open: $open)
          case .installed: InstalledShelf(models: online, query: model.query, open: $open)
          }
        }
      }
      .onChange(of: model.space) { _, _ in
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { reader.scrollTo("market-top", anchor: .top) }
      }
      .task(id: fleet.read) {
        guard tab == .mcp, fleet.read, model.space == .installed else { return }
        try? await Task.sleep(for: .milliseconds(250))
        reader.scrollTo("shelf-server", anchor: .top)
      }
      #if DEBUG
        .task(id: host.state.isConnected) {
          guard host.state.isConnected, let anchor = McpLaunch.scroll else { return }
          try? await Task.sleep(for: .seconds(2))
          reader.scrollTo(anchor, anchor: .top)
        }
      #endif
    }
    .deskForm()
    .contentMargins(.top, -4, for: .scrollContent)
    .kettuSafeAreaBar(edge: .top) {
      MarketSpaceBar(space: $model.space, waiting: fleet.needs.count)
    }
    .scrollDismissesKeyboard(.immediately)
    .kettuNavigationTitle(
      Text("Marketplace"),
      subtitle: hosts.count > 1 ? Text("All computers") : app.hosts.count > 1 ? Text(verbatim: host.displayName) : nil,
      ground: Palette.desk
    )
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        PopButton(items: addItems) { Image(icon: .plus) }
          .disabled(online.isEmpty)
          .accessibilityLabel("Add")
      }
    }
    .navigationDestination(isPresented: $showingYou) { MarketYouPage(model: model) }
    .navigationDestination(isPresented: $showingThemes) { MarketThemesPage(model: model) }
    .modifier(MarketSheetPresenter(open: $open))
    .marketToasts(quiet: open != nil)
    .animation(.snappy, value: online.flatMap(\.finishingOnComputer))
    .refreshable {
      for model in online { await model.refresh() }
    }
    .onAppear {
      guard !opened else { return }
      opened = true
      model.query = ""
      model.apply(tab)
      if tab == .published { showingYou = true }
      if tab == .installedThemes { showingThemes = true }
    }
    .task(id: "\(host.id)/\(host.state.isConnected)") {
      guard host.state.isConnected else { return }
      host.admin.start()
      await model.open()
    }
    .task(id: hosts.map(\.id)) { await fleet.follow() }
    .task(id: online.map(\.host.id)) {
      await withTaskGroup(of: Void.self) { group in
        for model in online { group.addTask { await McpLibrary.of(model.host).follow() } }
      }
    }
    .task(id: "\(model.query)/\(model.space)/\(model.discoverFilter)") { await model.find() }
    .task(id: "\(model.communityScope())/\(model.space)/\(host.state.isConnected)") {
      guard host.state.isConnected, model.space == .discover else { return }
      let scope = model.communityScope()
      if scope.query != nil { try? await Task.sleep(for: .milliseconds(350)) }
      guard !Task.isCancelled else { return }
      await model.loadCommunity(scope)
      if scope.kind != nil {
        let all = CommunityScope(kind: nil, query: scope.query, category: nil, publisher: nil, sort: .popular)
        await model.loadCommunity(all)
      }
    }
    #if DEBUG
      .navigationDestination(item: $launchServer) { McpServerPage(model: model, serverId: $0) }
      .navigationDestination(item: $launchItem) { MarketItemPage(model: model, item: $0) }
      .task(id: host.state.isConnected) { await handleDebugLaunch() }
    #endif
  }

  /// What can be added by hand. With several computers online, each asks which one it goes to.
  private func addItems() -> [PopItem] {
    func item(_ name: String, _ icon: ImageResource, _ sheet: MarketSheet) -> PopItem {
      let models = online
      guard models.count > 1 else {
        return .row(name, icon: icon) { if let only = models.first { open = MarketOpen(model: only, sheet: sheet) } }
      }
      return .more(
        name, icon: icon,
        models.map { model in
          .row(model.host.displayName, art: HostIcon(model.host.info, size: 18, relativeTo: .body)) {
            open = MarketOpen(model: model, sheet: sheet)
          }
        })
    }
    return [
      item(String(localized: "MCP server"), MarketTileArt.server, .addServer),
      item(String(localized: "From GitHub"), .github, .addFromGitHub),
      item(String(localized: "From a folder"), .folder, .skillFolder),
      .line,
      item(String(localized: "What your agents set up"), .download, .importAll),
    ]
  }

  #if DEBUG
    private func handleDebugLaunch() async {
      guard host.state.isConnected else { return }
      let defaults = UserDefaults.standard
      let wantsMcp = defaults.string(forKey: "KettuMcpServer") != nil || defaults.string(forKey: "KettuMcpSheet") != nil
      let wantsItem = defaults.string(forKey: "KettuMarketItem")
      let wantsSheet = defaults.string(forKey: "KettuMarketSheet")
      if let query = defaults.string(forKey: "KettuMarketQuery"), !query.isEmpty { model.query = query }
      guard wantsMcp || wantsItem != nil || wantsSheet != nil else { return }
      for _ in 0..<40 where model.catalog == nil || model.kept == nil {
        try? await Task.sleep(for: .milliseconds(150))
      }
      if wantsMcp {
        for _ in 0..<40 where McpLibrary.of(host).terminal == nil {
          try? await Task.sleep(for: .milliseconds(150))
        }
        try? await Task.sleep(for: .seconds(1))
        if let name = McpLaunch.server {
          launchServer = model.kept?.mcp.first { $0.name == name || $0.title == name }?.id
        } else if let next = McpLaunch.sheet(in: model) {
          open = MarketOpen(model: model, sheet: next)
        }
        return
      }
      try? await Task.sleep(for: .milliseconds(400))
      let servers = model.catalog?.sections.flatMap(\.items) ?? []
      if let wantsItem {
        if let server = servers.first(where: {
          $0.title.localizedCaseInsensitiveContains(wantsItem) || $0.id.localizedCaseInsensitiveContains(wantsItem)
        }) {
          launchItem = .server(server)
        } else if let skill = model.skills?.catalog.first(where: {
          $0.name.localizedCaseInsensitiveContains(wantsItem) || $0.id.localizedCaseInsensitiveContains(wantsItem)
        }) {
          launchItem = .skill(skill)
        }
      }
      if let wantsSheet, let server = servers.first(where: { $0.spec.oauthFlow == "browser" }) ?? servers.first {
        switch wantsSheet {
        case "wait":
          model.connecting = ConnectFlow(
            serverId: server.id, title: server.title, fresh: false, showReady: true,
            phase: .waiting(.browser(loginId: "g-wait", url: "https://linear.app/oauth/authorize")))
        case "ready":
          model.connecting = ConnectFlow(
            serverId: server.id, title: server.title, fresh: false, showReady: true,
            phase: .ready(account: "sam@example.com"))
        default: break
        }
        open = MarketOpen(model: model, sheet: .install(.server(server)))
      }
    }
  #endif
}

/// Servers added here whose sign-in finishes in a browser on their computer.
private struct MarketFinishingBanners: View {
  let model: MarketplaceModel

  var body: some View {
    ForEach(model.finishingOnComputer, id: \.self) { id in
      Section {
        Banner(tone: .warn, icon: .alert) {
          Text(
            "\(Text(verbatim: model.keptServer(id)?.title ?? id).fontWeight(.medium)) finishes in a browser on \(model.host.displayName). Not connected yet."
          )
        }
        .formBareRow()
      }
    }
  }
}

/// Discover and Installed, floating under the navigation bar.
private struct MarketSpaceBar: View {
  @Binding var space: MarketSpace
  /// How many installed things wait for the user.
  let waiting: Int

  var body: some View {
    Segmented(
      selection: $space, options: MarketSpace.allCases, glass: true, badge: { $0 == .installed ? waiting : 0 }
    ) {
      Text(verbatim: $0.name)
    }
    .accessibilityLabel(String(localized: "Marketplace"))
    .padding(.horizontal, 16)
    .padding(.top, 6)
    .padding(.bottom, 10)
  }
}

/// The search field, and the kinds to narrow Discover to.
private struct MarketTop: View {
  @Bindable var model: MarketplaceModel
  let library: WorkflowLibrary

  var body: some View {
    VStack(spacing: 10) {
      SearchField(
        prompt: model.space == .discover ? Text("Search the Marketplace") : Text("Search what’s installed"),
        text: $model.query, raised: true
      )
      .submitLabel(.search)
      .autocorrectionDisabled()
      .textInputAutocapitalization(.never)
      .padding(.horizontal, 16)
      if model.space == .discover { MarketKindBar(model: model, library: library) }
    }
    .marketEdgeRow()
  }
}

/// The kinds, with how many of each match while searching.
private struct MarketKindBar: View {
  @Bindable var model: MarketplaceModel
  let library: WorkflowLibrary

  var body: some View {
    let searching = !model.query.trimmingCharacters(in: .whitespaces).isEmpty
    let counts = searching ? DiscoverCatalog.searchCounts(model: model, library: library) : [:]
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(DiscoverFilter.allCases, id: \.self) { filter in
          let count = counts[filter] ?? 0
          let empty = searching && filter != .all && count == 0
          FilterChip(
            title: Text(verbatim: searching ? "\(filter.name) \(count)" : filter.name),
            on: model.discoverFilter == filter
          ) {
            model.discoverFilter = filter
          }
          .disabled(empty)
          .opacity(empty ? 0.42 : 1)
        }
      }
      .padding(.horizontal, 16)
    }
    .sensoryFeedback(.selection, trigger: model.discoverFilter)
  }
}

extension View {
  /// A row across the page's whole width, such as a row of chips or cards that scrolls sideways.
  func marketEdgeRow() -> some View {
    frame(maxWidth: .infinity)
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets())
      .listRowSeparator(.hidden)
      .containerValue(\.formBare, true)
  }
}

/// A catalog's server or skill as a row, with Install at its end.
struct MarketItemRow: View {
  let model: MarketplaceModel
  let item: MarketItem
  @Binding var open: MarketOpen?

  var body: some View {
    RowLink {
      MarketItemPage(model: model, item: item)
    } label: {
      MarketDiscoverRow(
        art: model.art(item), title: item.title, description: item.line, publisher: publisher, kindLabel: kind
      ) {
        switch item {
        case .server(let server): MarketThingAction(lead: model, thing: .server(server), open: $open)
        case .skill(let skill): MarketThingAction(lead: model, thing: .skill(skill), open: $open)
        case .kept, .keptSkill: MarketInstalledLabel()
        }
      }
    }
    .marketRowInsets()
    .task {
      if let url = model.siteURL(item) { await SiteIcons.shared.load([url]) }
    }
  }

  private var publisher: String {
    switch item {
    case .server(let server): server.publisher.isEmpty ? String(localized: "MCP Registry") : server.publisher
    case .kept: String(localized: "Added by you")
    case .skill(let skill): skill.publisher
    case .keptSkill(let skill): skill.origin
    }
  }

  private var kind: String {
    switch item {
    case .server, .kept: String(localized: "MCP server")
    case .skill, .keptSkill: String(localized: "Skill")
    }
  }
}

/// What ends a Discover row: Install, or that some computer has it.
struct MarketThingAction: View {
  let lead: MarketplaceModel
  let thing: MarketThing
  @Binding var open: MarketOpen?
  @Environment(AppModel.self) private var app

  var body: some View {
    let models = app.hosts.map(MarketplaceModel.of)
    if models.contains(where: thing.installed) {
      MarketInstalledLabel()
    } else {
      MarketPillButton(title: "Install", busy: models.contains(where: thing.busy)) {
        thing.start(lead: lead, on: models) { open = MarketOpen(model: lead, sheet: $0) }
      }
    }
  }
}
