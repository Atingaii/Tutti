import KettuKit
import SwiftUI

/// The sheets the Marketplace's rows and pages open.
enum MarketSheet: Identifiable {
  case connect(CatalogServer?, MarketServer?)
  case install(CatalogServer)
  case installSkill(CatalogSkill)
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
  case communitySkill(CommunityPick)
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
    case .install(let s): "install:\(s.id)"
    case .installSkill(let s): "skill:\(s.id)"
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
    case .communitySkill(let p): "communitySkill:\(p.id)"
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
    case .addServer, .importMcp, .terminalOn, .terminalOff, .terminalDrift, .terminalRestore, .toolReview: true
    default: false
    }
  }

  /// A sheet that takes the whole height: a form, a folder browser or a page of its own.
  var tall: Bool {
    switch self {
    case .addServer, .skillFolder, .importAll, .bundle, .pluginInstall, .pluginUpdate, .publishFolder, .publishCheck,
      .publishFlow, .editListing, .files, .importMcp, .terminalOn, .terminalOff, .terminalDrift, .terminalRestore,
      .toolReview:
      true
    default: false
    }
  }
}

/// A computer's Marketplace, reached from its page: the line under the title is that computer,
/// since everything installs there.
struct MarketplaceView: View {
  @Environment(AppModel.self) private var app
  @State private var hostId: String
  private let tab: MarketTab

  init(hostId: String, tab: MarketTab = .all) {
    _hostId = State(initialValue: hostId)
    self.tab = tab
  }

  var body: some View {
    if let host = app.host(hostId) {
      MarketplacePage(host: host, hostId: $hostId, tab: tab).id(host.id)
    }
  }
}

/// Marketplace root container with native two-segment navigation (Discover / Installed)
/// and top-right avatar entry to Your page.
private struct MarketplacePage: View {
  let host: HostModel
  @Binding var hostId: String
  private let openYouOnLaunch: Bool
  @Environment(AppModel.self) private var app
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var model: MarketplaceModel
  @State private var sheet: MarketSheet?
  /// 关闭当前弹层后顺延打开的下一个弹层（如添加后立即登录）。
  @State private var nextSheet: MarketSheet?
  /// 控制内容区跨空间切换时的微模糊上浮过渡进度（1 为静止态）。
  @State private var spaceReveal: CGFloat = 1
  @State private var spaceRevealTask: Task<Void, Never>?
  /// 点击右上角头像或 `.published` 路由进入个人主页。
  @State private var showingYou = false
  @State private var didHandleLaunchYou = false
  /// A library server's page opened at launch in a Debug build.
  @State private var launchServer: String?
  /// A Discover catalog item opened at launch in a Debug build.
  @State private var launchItem: MarketItem?

  init(host: HostModel, hostId: Binding<String>, tab: MarketTab) {
    self.host = host
    _hostId = hostId
    self.openYouOnLaunch = tab == .published
    let model = MarketplaceModel(host: host)
    model.apply(tab)
    _model = State(initialValue: model)
  }

  private var library: WorkflowLibrary { WorkflowLibrary.of(host) }

  var body: some View {
    ScrollViewReader { reader in
      Form {
        Section {
          MarketTop(model: model, library: library)
        }
        .id("market-top")
        MarketFinishingBanners(model: model)
        if !host.state.isConnected {
          if model.space == .installed && model.installedFilter == .themes {
            InstalledThemesSection(
              model: model,
              needle: model.query.trimmingCharacters(in: .whitespaces).lowercased())
          } else {
            Section {
              MarketNote(text: Text("\(host.displayName) is offline. The Marketplace shows once it is back."))
                .padding(.top, 14)
            }
          }
        } else {
          switch model.space {
          case .discover:
            MarketDiscoverBody(model: model, library: library, sheet: $sheet)
          case .installed:
            InstalledList(model: model, sheet: $sheet)
          }
        }
      }
      .opacity(spaceReveal)
      .blur(radius: spaceReveal < 0.999 ? (1 - spaceReveal) * 2 : 0)
      .offset(y: (1 - spaceReveal) * 4)
      .onChange(of: model.space) { _, _ in
        // 跨空间切换时立即归顶，避免长短页切换导致滚动条截断与跳动。
        var noAnim = Transaction()
        noAnim.disablesAnimations = true
        withTransaction(noAnim) {
          reader.scrollTo("market-top", anchor: .top)
        }
        triggerSpaceReveal()
      }
      .onDisappear {
        spaceRevealTask?.cancel()
        spaceRevealTask = nil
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
    .safeAreaInset(edge: .top, spacing: 0) {
      MarketSpaceBar(model: model)
    }
    .scrollDismissesKeyboard(.immediately)
    .navigationTitle(Text("Marketplace"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .principal) {
        MarketHostPicker(host: host, hosts: app.hosts, hostId: $hostId)
      }
      if model.space == .installed {
        ToolbarItem(placement: .topBarTrailing) {
          MarketAddToolbarMenu(model: model, sheet: $sheet)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        MarketYouToolbarButton(
          account: model.account,
          accountLoaded: model.accountLoaded,
          localProfile: app.account.account?.profile,
          attention: model.youNeedsAttentionCount > 0
        ) {
          showingYou = true
        }
      }
    }
    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.space)
    .navigationDestination(isPresented: $showingYou) {
      MarketYouPage(model: model)
    }
    .sheet(item: $sheet) {
      if let next = nextSheet {
        nextSheet = nil
        sheet = next
      }
    } content: {
      MarketSheetView(model: model, sheet: $0) { nextSheet = $0 }
    }
    .overlay(alignment: .bottom) {
      if let toast = model.toast, sheet == nil {
        MarketToastView(toast: toast) { model.toast = nil }
          .padding(.bottom, 8)
          .transition(.move(edge: .bottom).combined(with: .opacity))
          .id(toast.id)
      }
    }
    .animation(.snappy, value: model.toast)
    .animation(.snappy, value: model.finishingOnComputer)
    .refreshable { await model.refresh() }
    .onAppear {
      if openYouOnLaunch, !didHandleLaunchYou {
        didHandleLaunchYou = true
        showingYou = true
      }
    }
    .task(id: host.state.isConnected) {
      guard host.state.isConnected else { return }
      host.admin.start()
      await model.open()
    }
    .task(id: "\(model.query)/\(model.space)/\(model.discoverFilter)") { await model.find() }
    .task(id: "\(model.communityScope())/\(model.space)/\(host.state.isConnected)") {
      guard host.state.isConnected, model.space == .discover else { return }
      let scope = model.communityScope()
      if scope.query != nil { try? await Task.sleep(for: .milliseconds(350)) }
      guard !Task.isCancelled else { return }
      await model.loadCommunity(scope)
      if scope.kind != nil {
        let allScope = CommunityScope(kind: nil, query: scope.query, category: nil, publisher: nil, sort: .popular)
        await model.loadCommunity(allScope)
      }
    }
    .task { await library.follow() }
    .task(id: host.id) { await McpLibrary.of(host).follow() }
    .task { await model.kettuPlugins.follow() }
    #if DEBUG
      .navigationDestination(item: $launchServer) { McpServerPage(model: model, serverId: $0) }
      .navigationDestination(item: $launchItem) { MarketItemPage(model: model, item: $0) }
      .task(id: host.state.isConnected) {
        await handleDebugLaunch()
      }
    #endif
  }

  /// 跨空间切换时播放 200ms 微模糊上浮过渡；开启减弱动态效果时直接保持静止。
  private func triggerSpaceReveal() {
    spaceRevealTask?.cancel()
    guard !reduceMotion else {
      spaceReveal = 1
      return
    }
    var reset = Transaction()
    reset.disablesAnimations = true
    withTransaction(reset) {
      spaceReveal = 0
    }
    spaceRevealTask = Task { @MainActor in
      await Task.yield()
      guard !Task.isCancelled else { return }
      withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.2)) {
        spaceReveal = 1
      }
    }
  }

  #if DEBUG
    private func handleDebugLaunch() async {
      guard host.state.isConnected else { return }
      let wantsMcp =
        UserDefaults.standard.string(forKey: "KettuMcpServer") != nil
        || UserDefaults.standard.string(forKey: "KettuMcpSheet") != nil
      let wantsItem = UserDefaults.standard.string(forKey: "KettuMarketItem")
      let wantsSheet = UserDefaults.standard.string(forKey: "KettuMarketSheet")
      let wantsQuery = UserDefaults.standard.string(forKey: "KettuMarketQuery")
      if let wantsQuery, !wantsQuery.isEmpty {
        model.query = wantsQuery
      }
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
          sheet = next
        }
        return
      }
      try? await Task.sleep(for: .milliseconds(400))
      if let wantsItem {
        if let server = model.catalog?.sections.flatMap(\.items).first(where: {
          $0.title.localizedCaseInsensitiveContains(wantsItem) || $0.id.localizedCaseInsensitiveContains(wantsItem)
        }) {
          launchItem = .server(server)
        } else if let skill = model.skills?.catalog.first(where: {
          $0.name.localizedCaseInsensitiveContains(wantsItem) || $0.id.localizedCaseInsensitiveContains(wantsItem)
        }) {
          launchItem = .skill(skill)
        }
      }
      if let wantsSheet {
        let server =
          model.catalog?.sections.flatMap(\.items).first(where: { $0.spec.oauthFlow == "browser" })
          ?? model.catalog?.sections.flatMap(\.items).first
        if let server {
          if wantsSheet == "install" {
            sheet = .install(server)
          } else if wantsSheet == "wait" {
            model.connecting = ConnectFlow(
              serverId: server.id, title: server.title, fresh: false, showReady: true,
              phase: .waiting(.browser(loginId: "g-wait", url: "https://linear.app/oauth/authorize")))
            sheet = .install(server)
          } else if wantsSheet == "ready" {
            model.connecting = ConnectFlow(
              serverId: server.id, title: server.title, fresh: false, showReady: true,
              phase: .ready(account: "sam@example.com"))
            sheet = .install(server)
          }
        }
      }
    }
  #endif
}

// MARK: Top bar controls

/// Navigation bar principal host picker showing `Marketplace` over the active computer name.
private struct MarketHostPicker: View {
  let host: HostModel
  let hosts: [HostModel]
  @Binding var hostId: String

  var body: some View {
    if hosts.count > 1 {
      Menu {
        ForEach(hosts) { item in
          Button {
            hostId = item.id
          } label: {
            Text(item.displayName)
            Text(item.state.isConnected ? String(localized: "Online") : String(localized: "Offline"))
            Image(host: item.info)
          }
        }
      } label: {
        titleLabel(showChevron: true)
      }
      .accessibilityLabel(Text("Marketplace on \(host.displayName)"))
    } else {
      titleLabel(showChevron: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Marketplace on \(host.displayName)"))
    }
  }

  private func titleLabel(showChevron: Bool) -> some View {
    VStack(spacing: 1) {
      Text("Marketplace").font(Typography.navTitle).foregroundStyle(Palette.ink)
      HStack(spacing: 4) {
        HostIcon(host.info, size: 11, relativeTo: .caption)
        Text(verbatim: host.displayName).lineLimit(1)
        if showChevron {
          Image(icon: .chevronDown).font(Typography.icon(11))
        }
      }
      .font(Typography.scaled(12.5, relativeTo: .caption))
      .foregroundStyle(Palette.ink3)
    }
    .frame(maxWidth: 220)
  }
}

/// 右上角账号入口：优先取已就绪的账号显示名称与头像 URL，首帧即稳、有待办时带橙点。
private struct MarketYouToolbarButton: View {
  let account: MarketAccount?
  let accountLoaded: Bool
  let localProfile: AccountProfile?
  let attention: Bool
  let action: () -> Void

  private var resolvedName: String? {
    if let account {
      let hostName = account.name?.trimmingCharacters(in: .whitespacesAndNewlines)
      if let hostName, !hostName.isEmpty { return hostName }
      if let localProfile, localProfile.email.caseInsensitiveCompare(account.email) == .orderedSame {
        return localProfile.displayName
      }
      return account.email
    }
    // 主机账号状态尚未返回时先用本机已登录账号占位，避免首帧闪灰人像。
    guard !accountLoaded, let localProfile else { return nil }
    return localProfile.displayName
  }

  private var resolvedAvatarURL: URL? {
    guard let localProfile else { return nil }
    if let account {
      return localProfile.email.caseInsensitiveCompare(account.email) == .orderedSame
        ? localProfile.avatarURL : nil
    }
    return accountLoaded ? nil : localProfile.avatarURL
  }

  var body: some View {
    Button(action: action) {
      ZStack(alignment: .topTrailing) {
        if let resolvedName {
          AccountAvatar(name: resolvedName, url: resolvedAvatarURL, size: 30)
        } else {
          Circle()
            .fill(Palette.subtle)
            .frame(width: 30, height: 30)
            .overlay {
              Image(icon: .user)
                .font(Typography.icon(14, .medium))
                .foregroundStyle(Palette.ink2)
            }
            .overlay(Circle().strokeBorder(Palette.line, lineWidth: 0.5))
        }
        if attention {
          Circle()
            .fill(Palette.attDot)
            .frame(width: 9, height: 9)
            .overlay(Circle().stroke(Palette.card, lineWidth: 1.5))
            .offset(x: 1, y: -1)
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(
      resolvedName.map { Text("Your page, \($0)") } ?? Text("Your page")
    )
  }
}

/// Top-right `+` native system menu on Installed: exactly four grouped entries matching design.
private struct MarketAddToolbarMenu: View {
  let model: MarketplaceModel
  @Binding var sheet: MarketSheet?

  private var host: HostModel { model.host }

  private var importSubtitle: String {
    let mcpCount = McpLibrary.of(host).fresh.count
    let skillCount = model.ownSkillsNotKept.count
    let total = mcpCount + skillCount
    if total == 0 {
      return String(localized: "Scan your agents' configs on \(host.displayName)")
    }
    var agentNames: [String] = []
    for row in McpLibrary.of(host).fresh {
      for owner in McpWords.owners(row.sources, host: host) where !agentNames.contains(owner) {
        agentNames.append(owner)
      }
    }
    for skill in model.ownSkillsNotKept {
      let name = host.agentName(skill.agentId)
      if !agentNames.contains(name) { agentNames.append(name) }
    }
    if agentNames.isEmpty {
      return String(localized: "^[\(total) item](inflect: true) found")
    }
    return String(localized: "\(total) in \(agentNames.prefix(2).formatted(.list(type: .and)))")
  }

  var body: some View {
    Menu {
      Button {
        sheet = .addServer
      } label: {
        Label {
          Text("An MCP server")
          Text("Address or command on \(host.displayName)")
        } icon: {
          Image(icon: MarketTileArt.server)
        }
      }
      Button {
        sheet = .addFromGitHub
      } label: {
        Label {
          Text("From a GitHub repository")
          Text("Skill, plugin or workflow URL")
        } icon: {
          Image(icon: .github)
        }
      }
      Button {
        sheet = .skillFolder
      } label: {
        Label {
          Text("From a folder on \(host.displayName)")
          Text("SKILL.md, plugin.json, workflow or .mcpb")
        } icon: {
          Image(icon: .folder)
        }
      }
      Divider()
      Button {
        sheet = .importAll
      } label: {
        Label {
          Text("Import what your agents set up")
          Text(verbatim: importSubtitle)
        } icon: {
          Image(icon: .download)
        }
      }
    } label: {
      Image(icon: .plus)
    }
    .menuOrder(.fixed)
    .disabled(!host.state.isConnected)
    .accessibilityLabel("Add")
  }
}

/// Pending browser sign-in banners on the main page.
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
        .padding(.top, -8)
        .formBareRow()
      }
    }
  }
}

// MARK: 固定分段栏、搜索与筛选芯片

/// 固定在导航栏下方的「发现 / 已安装」分段滑块条，切空间时零偏移。
private struct MarketSpaceBar: View {
  @Bindable var model: MarketplaceModel

  var body: some View {
    VStack(spacing: 0) {
      Segmented(selection: $model.space, options: MarketSpace.allCases) { space in
        switch space {
        case .discover: Text("Discover")
        case .installed: Text(verbatim: installedSegmentTitle)
        }
      }
      .accessibilityLabel(String(localized: "Marketplace"))
      .padding(.horizontal, 16)
      .padding(.top, 6)
      .padding(.bottom, 10)

      Rectangle()
        .fill(Palette.lineSubtle)
        .frame(height: 0.5)
    }
    .background(Palette.desk)
  }

  private var installedSegmentTitle: String {
    let count = model.installedAttentionCount
    return count > 0
      ? String(localized: "Installed (\(count))")
      : String(localized: "Installed")
  }
}

/// 滚动列表顶部的搜索框与当前空间横向筛选芯片。
private struct MarketTop: View {
  @Bindable var model: MarketplaceModel
  let library: WorkflowLibrary

  var body: some View {
    VStack(spacing: 10) {
      SearchField(prompt: Text(prompt), text: $model.query, desk: true)
        .submitLabel(.search)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .padding(.horizontal, 16)

      if model.space == .discover {
        MarketDiscoverFilterBar(model: model, library: library)
      } else {
        MarketInstalledFilterBar(model: model)
      }
    }
    .marketEdgeRow()
  }

  private var prompt: String {
    switch model.space {
    case .discover:
      switch model.discoverFilter {
      case .workflows: String(localized: "Search workflows")
      case .themes: String(localized: "Search themes")
      default: String(localized: "Search the Marketplace")
      }
    case .installed: String(localized: "Search what’s installed")
    }
  }
}

/// Horizontal type filter pills for Discover, showing live match counts when searching.
private struct MarketDiscoverFilterBar: View {
  @Bindable var model: MarketplaceModel
  let library: WorkflowLibrary

  private var isSearching: Bool {
    !model.query.trimmingCharacters(in: .whitespaces).isEmpty
  }

  var body: some View {
    let counts = isSearching ? DiscoverCatalog.searchCounts(model: model, library: library) : [:]
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(DiscoverFilter.allCases, id: \.self) { filter in
          let count = counts[filter]
          let empty = isSearching && filter != .all && (count ?? 0) == 0
          let label = isSearching ? "\(filter.name) \(count ?? 0)" : filter.name
          FilterChip(title: Text(verbatim: label), on: model.discoverFilter == filter, desk: true) {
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

/// Horizontal type filter pills for Installed with real item counts.
private struct MarketInstalledFilterBar: View {
  @Bindable var model: MarketplaceModel

  var body: some View {
    let counts = filterCounts
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(InstalledFilter.allCases, id: \.self) { filter in
          let count = counts[filter] ?? 0
          let label = count > 0 || filter == .overview ? "\(filter.name) \(count)" : filter.name
          FilterChip(title: Text(verbatim: label), on: model.installedFilter == filter, desk: true) {
            model.installedFilter = filter
          }
        }
      }
      .padding(.horizontal, 16)
    }
    .sensoryFeedback(.selection, trigger: model.installedFilter)
  }

  private var filterCounts: [InstalledFilter: Int] {
    let plugins = model.kettuPlugins.installed.count
    let skills = model.kept?.skills.count ?? 0
    let mcp = model.kept?.mcp.count ?? 0
    let workflows = WorkflowLibrary.of(model.host).entries.count
    let themes = 1 + ThemeStore.shared.installed.count
    return [
      .overview: plugins + skills + mcp + workflows + ThemeStore.shared.installed.count,
      .plugins: plugins,
      .skills: skills,
      .mcp: mcp,
      .workflows: workflows,
      .themes: themes,
    ]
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

/// Shared catalog item row kept for related items and publisher pages.
struct MarketItemRow: View {
  let model: MarketplaceModel
  let item: MarketItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    NavigationLink {
      MarketItemPage(model: model, item: item)
    } label: {
      MarketDiscoverRow(
        art: model.art(item),
        title: item.title,
        verified: item.official,
        description: item.line,
        publisher: publisherName,
        kindLabel: kindName
      ) {
        MarketRowAction(model: model, item: item, sheet: $sheet)
      }
    }
    .navigationLinkIndicatorVisibility(.hidden)
    .marketRowInsets()
    .task {
      if let url = model.siteURL(item) { await SiteIcons.shared.load([url]) }
    }
  }

  private var publisherName: String {
    switch item {
    case .server(let server): server.publisher.isEmpty ? String(localized: "MCP Registry") : server.publisher
    case .kept: String(localized: "Added by you")
    case .skill(let skill): skill.publisher
    case .keptSkill(let skill): skill.origin
    }
  }

  private var kindName: String {
    switch item {
    case .server, .kept: String(localized: "MCP server")
    case .skill, .keptSkill: String(localized: "Skill")
    }
  }
}

/// Trailing button for `MarketItemRow`, using one-tap install when no sign-in or input is needed.
struct MarketRowAction: View {
  let model: MarketplaceModel
  let item: MarketItem
  @Binding var sheet: MarketSheet?

  var body: some View {
    switch item {
    case .server(let server):
      if model.keptServer(matching: server) != nil {
        MarketInstalledLabel()
      } else {
        MarketPillButton(title: "Install", busy: model.busy.contains(server.id)) {
          if server.spec.oauthFlow != nil || !server.spec.inputs.isEmpty {
            sheet = .install(server)
          } else {
            Task {
              await model.installServer(server, agents: .all, values: [:]) {
                if let kept = model.keptServer(matching: server) { sheet = .serverAgents(kept) }
              }
            }
          }
        }
      }
    case .kept:
      MarketInstalledLabel()
    case .skill(let skill):
      if model.keptSkill(skill.id) != nil {
        MarketInstalledLabel()
      } else {
        let key = "skill:\(skill.id)"
        MarketPillButton(title: "Install", busy: model.busy.contains(key)) {
          Task {
            await model.installSkill(.catalog(id: skill.id), agents: .all, key: key) {
              if let kept = model.keptSkill(skill.id) { sheet = .skillAgents(kept) }
            }
          }
        }
      }
    case .keptSkill:
      MarketInstalledLabel()
    }
  }
}
