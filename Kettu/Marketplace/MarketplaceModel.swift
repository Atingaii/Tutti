import KettuKit
import SwiftUI

/// What a Marketplace row or page shows: a server of the catalog or one Kettu keeps, or a skill.
enum MarketItem: Hashable, Identifiable {
  case server(CatalogServer)
  case kept(MarketServer)
  case skill(CatalogSkill)
  case keptSkill(MarketSkill)

  var id: String {
    switch self {
    case .server(let s): "mcp:\(s.id)"
    case .kept(let s): "mcp:\(s.id)"
    case .skill(let s): "skill:\(s.id)"
    case .keptSkill(let s): "skill:\(s.id)"
    }
  }

  var title: String {
    switch self {
    case .server(let s): s.title
    case .kept(let s): s.title
    case .skill(let s): MarketText.title(s.name)
    case .keptSkill(let s): MarketText.title(s.name)
    }
  }

  var line: String {
    switch self {
    case .server(let s): s.description
    case .kept(let s): s.spec.runs
    case .skill(let s): s.description
    case .keptSkill(let s): s.description
    }
  }

  var official: Bool {
    switch self {
    case .server(let s): s.official
    case .skill(let s): s.official
    case .kept, .keptSkill: false
    }
  }
}

/// Top-level Marketplace segments: Discover and Installed.
enum MarketSpace: Hashable, CaseIterable {
  case discover, installed

  var name: String {
    switch self {
    case .discover: String(localized: "Discover")
    case .installed: String(localized: "Installed")
    }
  }
}

/// Type filter pills on Discover.
enum DiscoverFilter: Hashable, CaseIterable {
  case all, plugins, skills, mcp, workflows, themes

  var name: String {
    switch self {
    case .all: String(localized: "All")
    case .plugins: String(localized: "Plugins")
    case .skills: String(localized: "Skills")
    case .mcp: String(localized: "MCP servers")
    case .workflows: String(localized: "Workflows")
    case .themes: String(localized: "Themes")
    }
  }

  /// Cloud directory `kind` parameter, or nil for All.
  var communityKind: String? {
    switch self {
    case .plugins: "agent-plugin"
    case .skills: "skill"
    case .mcp: "mcp-server"
    case .workflows: "workflow"
    case .themes: "theme"
    case .all: nil
    }
  }
}

/// Type filter pills on Installed.
enum InstalledFilter: Hashable, CaseIterable {
  case overview, plugins, skills, mcp, workflows, themes

  var name: String {
    switch self {
    case .overview: String(localized: "All")
    case .plugins: String(localized: "Plugins")
    case .skills: String(localized: "Skills")
    case .mcp: String(localized: "MCP servers")
    case .workflows: String(localized: "Workflows")
    case .themes: String(localized: "Themes")
    }
  }
}

/// Attention summary item for Installed.
struct InstalledAttention: Identifiable, Hashable {
  let id: String
  let filter: InstalledFilter
  let label: String
  let count: Int
}

/// Deep-link entry target for Marketplace routes across the app.
enum MarketTab: Hashable, CaseIterable {
  case all, plugins, skills, mcp, workflows, themes, installed, installedThemes, published

  var name: String {
    switch self {
    case .all: String(localized: "All")
    case .plugins: String(localized: "Plugins")
    case .skills: String(localized: "Skills")
    case .mcp: String(localized: "MCP servers")
    case .workflows: String(localized: "Workflows")
    case .themes: String(localized: "Themes")
    case .installed: String(localized: "Installed")
    case .installedThemes: String(localized: "Themes")
    case .published: String(localized: "Your page")
    }
  }

  /// Top-level segment for a route; `.mcp` routes from session/agent settings land on Installed.
  var defaultSpace: MarketSpace {
    switch self {
    case .installed, .installedThemes, .mcp: .installed
    case .all, .plugins, .skills, .workflows, .themes, .published: .discover
    }
  }

  /// Initial Discover filter when landing on Discover.
  var defaultDiscoverFilter: DiscoverFilter {
    switch self {
    case .plugins: .plugins
    case .skills: .skills
    case .workflows: .workflows
    case .mcp: .mcp
    case .themes: .themes
    default: .all
    }
  }

  /// Initial Installed filter when landing on Installed.
  var defaultInstalledFilter: InstalledFilter {
    switch self {
    case .mcp: .mcp
    case .plugins: .plugins
    case .skills: .skills
    case .workflows: .workflows
    case .themes, .installedThemes: .themes
    default: .overview
    }
  }

  /// The kind of Kettu Marketplace listings the tab lists; nil for every kind.
  var communityKind: String? {
    switch self {
    case .plugins: "agent-plugin"
    case .skills: "skill"
    case .mcp: "mcp-server"
    case .workflows: "workflow"
    case .themes, .installedThemes: "theme"
    default: nil
    }
  }
}

/// 在宿主机重新打开浏览器 OAuth 授权页的尝试结果。
enum ReopenConnectOutcome: Equatable {
  /// 宿主机已成功再次唤起浏览器。
  case opened
  /// 宿主机不支持 `market.openConnect` 或无法打开浏览器（如无头 daemon），需降级为复制链接。
  case fallbackToCopy
  /// 登录会话已结束或失效（`not_found`），需要重新发起登录。
  case ended
}

/// A Connect under way, completed or failed, as its sheet shows it.
struct ConnectFlow: Equatable {
  enum Phase: Equatable {
    case starting
    case waiting(ConnectStart)
    case ready(account: String?)
    case failed(String)
  }

  var serverId: String
  var title: String
  /// Added to the settings by this Connect, so taken out again if it does not finish.
  var fresh: Bool
  /// Keeps the sheet open in the ready state after sign-in completes.
  var showReady = true
  var phase: Phase
}

/// One host's Marketplace: its catalogs, what Kettu and the agents keep, and the changes made from
/// this iPhone, which go to the host as the desktop makes them.
@Observable
@MainActor
final class MarketplaceModel {
  let host: HostModel

  private(set) var catalog: MarketCatalog?
  private(set) var catalogError: String?
  private(set) var skills: MarketSkills?
  private(set) var skillsError: String?
  private(set) var kept: MarketSettings?
  var keys: [String: [String]] = [:]
  private(set) var connections: [String: MarketConnection] = [:]
  private(set) var status: McpStatus?
  private(set) var search: MarketSearch?
  private(set) var searching = false
  /// What is being installed or changed, by item id.
  var busy: Set<String> = []
  var connecting: ConnectFlow?
  /// The latest change, for the page's toast.
  var toast: MarketToast?
  var query = ""
  /// Top-level Marketplace segment: Discover or Installed.
  var space: MarketSpace = .discover
  /// Discover type filter pill.
  var discoverFilter: DiscoverFilter = .all
  /// Installed type filter pill.
  var installedFilter: InstalledFilter = .overview
  /// Cached `SKILL.md` and file lists read from the host, keyed by skill id or path.
  var skillFilesCache: [String: SkillFilesResult] = [:]
  /// Upstream skill update statuses checked on this host, keyed by installed skill id.
  private(set) var skillUpdates: [String: SkillUpdateInfo] = [:]

  /// Compatibility adapter for legacy callers reading or writing `tab`.
  var tab: MarketTab {
    get {
      switch space {
      case .installed:
        switch installedFilter {
        case .mcp: .mcp
        case .themes: .installedThemes
        default: .installed
        }
      case .discover:
        switch discoverFilter {
        case .all: .all
        case .plugins: .plugins
        case .skills: .skills
        case .mcp: .mcp
        case .workflows: .workflows
        case .themes: .themes
        }
      }
    }
    set { apply(newValue) }
  }

  /// Applies an external route tab to the two-segment layout and sub-filter.
  func apply(_ routeTab: MarketTab) {
    space = routeTab.defaultSpace
    if space == .discover {
      discoverFilter = routeTab.defaultDiscoverFilter
    } else if space == .installed {
      installedFilter = routeTab.defaultInstalledFilter
    }
  }

  // The Kettu Marketplace and Published, read with the computer's own Kettu account.

  /// The directory's pages read, by kind and query.
  var communityPages: [CommunityScope: CommunityPages] = [:]
  /// Where each item installed from it stands.
  var communityInstalled: CommunityInstalled?
  /// Listings' pages as last read, by listing id.
  var listings: [String: ListingRead] = [:]
  /// Workflow listings' flows as their current versions' files read, by listing id.
  var listingFlows: [String: ListingFlow] = [:]
  /// The computer's Kettu account; nil while it is signed out or its services are off.
  var account: MarketAccount?
  /// 是否已完成一次账号状态检查，避免未登录时在 Published 持续转圈。
  var accountLoaded = false
  var published: MarketPublished?
  var publishedError: String?
  /// A server added by hand and what its sign-in check found, for the sheet that follows Add.
  var added: AddedServer?
  /// Servers added here whose browser sign-in finishes on the computer, by id.
  var addedForComputer: [String] = []

  init(host: HostModel) {
    self.host = host
  }

  /// Reads everything at once, then follows the host's changes while the page shows.
  func open() async {
    async let a: Void = loadCatalog()
    async let b: Void = kettuPlugins.load()
    async let j: Void = kettuPlugins.loadOwn()
    async let c: Void = loadSkills()
    async let d: Void = loadKept()
    async let e: Void = loadKeys()
    async let f: Void = loadConnections()
    async let g: Void = loadStatus()
    async let h: Void = loadCommunityInstalled()
    async let i: Void = loadAccount()
    async let k: Void = ThemeStore.shared.refresh(from: host)
    _ = await (a, b, c, d, e, f, g, h, i, j, k)
    Task { await checkSkillUpdates() }
    for await event in host.events() {
      if let change = MarketConnectionChange(event: event) {
        connections[change.serverId] = change.connection
        finishConnect(change)
        continue
      }
      switch event["type"]?.stringValue {
      case "market.keysChanged": await loadKeys()
      case "market.publishedChanged": await loadAccount()
      case "settings.changed":
        if let settings = try? (event["settings"]?["marketplace"] ?? .null).decode(as: MarketSettings.self) {
          kept = settings
        }
      default: break
      }
    }
  }

  func refresh() async {
    async let a: Void = loadCatalog(refresh: true)
    async let b: Void = kettuPlugins.load()
    async let c: Void = loadSkills(refresh: true)
    async let d: Void = loadKept()
    async let e: Void = loadConnections()
    async let f: Void = refreshCommunity()
    async let g: Void = loadAccount()
    async let h: Void = ThemeStore.shared.refresh(from: host)
    _ = await (a, b, c, d, e, f, g, h)
  }

  func loadCatalog(refresh: Bool = false) async {
    do {
      catalog = try await host.client.marketCatalog(refresh: refresh)
      catalogError = nil
    } catch {
      catalogError = error.localizedDescription
    }
  }

  func loadSkills(refresh: Bool = false) async {
    do {
      skills = try await host.client.marketSkills(refresh: refresh)
      skillsError = nil
    } catch {
      skillsError = error.localizedDescription
    }
  }

  func loadKept() async {
    if let read = try? await host.client.marketplace() { kept = read }
  }

  func loadKeys() async {
    if let read = try? await host.client.marketKeys() { keys = read }
  }

  private func loadConnections() async {
    if let read = try? await host.client.marketConnections() { connections = read }
  }

  private func loadStatus() async {
    status = try? await host.client.mcpStatus()
  }

  /// Asks the registry once typing rests, for a query of 3 to 100 characters.
  func find() async {
    let text = String(query.trimmingCharacters(in: .whitespaces).prefix(100))
    guard text.count >= 3, space == .discover, discoverFilter == .all || discoverFilter == .mcp else {
      search = nil
      return
    }
    try? await Task.sleep(for: .milliseconds(300))
    guard !Task.isCancelled else { return }
    searching = true
    defer { searching = false }
    search = try? await host.client.marketSearch(text)
  }

  // MARK: What is kept

  /// A server Kettu keeps; one a Connect under way added counts once it connects.
  /// A server's title for the name a workflow gives it, "GitHub" for `github`; the name itself
  /// when neither the computer nor the catalog knows it.
  func serverTitle(_ name: String) -> String {
    if let server = kept?.mcp.first(where: { $0.name == name }) { return server.title }
    let listed = (catalog?.sections ?? []).flatMap(\.items)
    return listed.first { MarketServer.name(for: $0.id, kept: []) == name }?.title ?? name
  }

  func keptServer(_ id: String) -> MarketServer? {
    if let flow = connecting, flow.fresh, flow.serverId == id { return nil }
    return kept?.mcp.first { $0.id == id }
  }

  /// 通过 ID 精确匹配或同源端点指纹匹配已安装的 MCP 服务器，确保 Discover 准确识别已装状态。
  func keptServer(matching server: CatalogServer) -> MarketServer? {
    if let exact = keptServer(server.id) { return exact }
    return keptServer(matchingSpec: server.spec)
  }

  /// 按可选 listingId 与同源端点指纹匹配已安装 MCP 服务器。
  func keptServer(matchingSpec spec: McpSpec, listingId: String? = nil) -> MarketServer? {
    if let listingId, let exact = keptServer(CommunityIds.kept(listingId)) { return exact }
    guard let fp = spec.fingerprint else { return nil }
    return kept?.mcp.first { candidate in
      if let flow = connecting, flow.fresh, flow.serverId == candidate.id { return false }
      return candidate.spec.fingerprint == fp
    }
  }

  func keptSkill(_ id: String) -> MarketSkill? { kept?.skills.first { $0.id == id } }

  func isInstalled(_ item: MarketItem) -> Bool {
    switch item {
    case .server(let s): keptServer(matching: s) != nil
    case .kept: true
    case .skill(let s): keptSkill(s.id) != nil
    case .keptSkill: true
    }
  }

  /// The agents the host lists that a server or skill can be given, as the agent menu lists them.
  var agents: [AgentStatus] { host.setUpAgents.filter { $0.hidden != true && !$0.isOff } }

  /// Pi starts with fixed arguments, so Kettu has nowhere to hand it a skills folder.
  static func takesSkills(_ agentId: String) -> Bool { AgentMark.harness(agentId) != "pi" }

  /// Top-level segments shown in the segmented control.
  var spaces: [MarketSpace] { MarketSpace.allCases }

  /// Number of items on Your page that need attention (drafts or refused/held versions).
  var youNeedsAttentionCount: Int {
    guard let published, published.account != nil else { return 0 }
    let drafts = published.drafts.count
    let listingIssues = (published.mine?.listings ?? []).count { listing in
      listing.versions.contains { $0.status == .refused || $0.status == .held }
    }
    return drafts + listingIssues
  }

  /// Checks installed skills for upstream updates on this host.
  func checkSkillUpdates() async {
    let ids = (kept?.skills ?? []).map(\.id)
    guard !ids.isEmpty else {
      skillUpdates = [:]
      return
    }
    if let result = try? await host.client.checkSkillUpdates(ids: ids) {
      skillUpdates = result.updates
    }
  }

  /// Reads a skill's `SKILL.md` and file list from the host, caching successful reads.
  func loadSkillFiles(id: String, kind: String? = nil, path: String? = nil) async -> SkillFilesResult? {
    let cacheKey = "\(kind ?? ""):\(id):\(path ?? "")"
    if let cached = skillFilesCache[cacheKey] { return cached }
    guard let read = try? await host.client.skillFiles(id: id, kind: kind, path: path) else { return nil }
    skillFilesCache[cacheKey] = read
    return read
  }

  /// How many things Kettu and the agents keep, as the Installed tab counts them.
  var installedCount: Int {
    (kept?.mcp.count ?? 0) + (kept?.skills.count ?? 0) + kettuPlugins.installed.count
      + WorkflowLibrary.of(host).entries.count
  }

  /// 汇总 Installed 空间需要关注的待办项（插件待配置/权限更新/异常、MCP 需登录/工具变更/新发现、Workflow 待审批）。
  var installedAttention: [InstalledAttention] {
    var items: [InstalledAttention] = []
    let needsSetup = kettuPlugins.installed.count { $0.state == .needsSetup }
    if needsSetup > 0 {
      items.append(
        InstalledAttention(
          id: "plugin-setup", filter: .plugins,
          label: String(localized: "^[\(needsSetup) plugin](inflect: true) need setup"),
          count: needsSetup))
    }
    let heldPlugins = kettuPlugins.installed.count { $0.held != nil }
    if heldPlugins > 0 {
      items.append(
        InstalledAttention(
          id: "plugin-held", filter: .plugins,
          label: String(localized: "^[\(heldPlugins) plugin update](inflect: true) waiting"),
          count: heldPlugins))
    }
    let errorPlugins = kettuPlugins.installed.count { $0.state == .error }
    if errorPlugins > 0 {
      items.append(
        InstalledAttention(
          id: "plugin-error", filter: .plugins,
          label: String(localized: "^[\(errorPlugins) plugin](inflect: true) stopped"),
          count: errorPlugins))
    }
    let mcpLib = McpLibrary.of(host)
    let mcpIssues =
      (kept?.mcp ?? []).count { server in
        if mcpLib.toolChanges[server.id] != nil { return true }
        switch mcpLib.state(of: server, connection: connections[server.id]) {
        case .needsSignIn?, .error?: return true
        default: return false
        }
      } + (mcpLib.discovery?.notice != nil ? mcpLib.fresh.count : 0)
    if mcpIssues > 0 {
      items.append(
        InstalledAttention(
          id: "mcp-issues", filter: .mcp,
          label: String(localized: "^[\(mcpIssues) MCP server](inflect: true) need attention"),
          count: mcpIssues))
    }
    let pendingWorkflows = WorkflowLibrary.of(host).entries.count { $0.block?.waits == true }
    if pendingWorkflows > 0 {
      items.append(
        InstalledAttention(
          id: "workflow-approval", filter: .workflows,
          label: String(localized: "^[\(pendingWorkflows) Workflow](inflect: true) need approval"),
          count: pendingWorkflows))
    }
    if ThemeStore.shared.brokenActiveTheme != nil {
      items.append(
        InstalledAttention(
          id: "theme-broken", filter: .themes,
          label: String(localized: "Active theme couldn't load"),
          count: 1))
    }
    return items
  }

  /// Installed 顶层分段红点/数字角标总数。
  var installedAttentionCount: Int {
    installedAttention.reduce(0) { $0 + $1.count }
  }

  /// 判断 Kettu 内置 Skill 当前是否处于启用状态。
  func isBuiltInSkillOn(_ skill: BuiltInSkill) -> Bool {
    if let off = kept?.disabledBuiltinSkills { return !off.contains(skill.name) }
    return skill.isEnabled
  }

  /// Toggles a built-in Kettu skill by name and updates the host settings and local snapshot.
  func setBuiltInSkill(name: String, on: Bool) async {
    var off: Set<String>
    if let keptOff = kept?.disabledBuiltinSkills {
      off = Set(keptOff)
    } else {
      off = Set((skills?.builtIn ?? []).filter { !$0.isEnabled }.map(\.name))
    }
    if on { off.remove(name) } else { off.insert(name) }
    do {
      let updated = try await host.client.setDisabledBuiltinSkills(off.sorted())
      kept = updated
      let resolvedOff = Set(updated.disabledBuiltinSkills ?? [])
      if var currentSkills = skills, var builtIn = currentSkills.builtIn {
        for idx in builtIn.indices {
          builtIn[idx].enabled = !resolvedOff.contains(builtIn[idx].name)
        }
        currentSkills.builtIn = builtIn
        skills = currentSkills
      }
    } catch {
      show(String(localized: "Couldn't change \(name): \(error.localizedDescription)"), ok: false)
    }
  }

  /// Toggles a single built-in Kettu skill.
  func setBuiltInSkill(_ skill: BuiltInSkill, on: Bool) async {
    await setBuiltInSkill(name: skill.name, on: on)
  }

  /// External agent skills discovered on disk that are not yet in Kettu's managed skill library.
  var ownSkillsNotKept: [AgentOwnSkill] {
    let keptNames = Set((kept?.skills ?? []).map { $0.name.lowercased() })
    var seenPaths: Set<String> = []
    return (skills?.own ?? []).filter { skill in
      guard skill.plugin == nil else { return false }
      guard !keptNames.contains(skill.name.lowercased()) else { return false }
      return seenPaths.insert(skill.path).inserted
    }
  }

  /// Names of installed items that have an upstream update available on this host.
  var pendingUpdateNames: [String] {
    var names: [String] = []
    for plugin in kettuPlugins.installed {
      guard plugin.held == nil, case .kettu(let listingId) = plugin.source,
        communityInstalled?.standings[listingId]?.update(from: plugin.contents.version) != nil
      else { continue }
      names.append(pluginName(plugin))
    }
    for skill in kept?.skills ?? [] {
      if update(forKept: skill.id, version: skill.version) != nil || skillUpdates[skill.id]?.hasUpdate == true {
        names.append(MarketText.title(skill.name))
      }
    }
    for server in kept?.mcp ?? [] {
      if update(forKept: server.id, version: server.version) != nil {
        names.append(server.title)
      }
    }
    for entry in WorkflowLibrary.of(host).entries {
      if case .community(let listingId, let version, _, _)? = entry.origin,
        communityInstalled?.standings[listingId]?.update(from: version) != nil
      {
        names.append(entry.shownName)
      }
    }
    for theme in ThemeStore.shared.installed {
      if let market = theme.marketplace,
        communityInstalled?.standings[market.listingId]?.update(from: market.version) != nil
      {
        names.append(theme.theme.name)
      }
    }
    return names
  }

  /// Updates every installed plugin, skill, MCP server and workflow that has an available update.
  func updateAll() async {
    guard !busy.contains("update-all") else { return }
    busy.insert("update-all")
    defer { busy.remove("update-all") }

    var updatedCount = 0
    for plugin in kettuPlugins.installed {
      guard plugin.held == nil, case .kettu(let listingId) = plugin.source,
        communityInstalled?.standings[listingId]?.update(from: plugin.contents.version) != nil
      else { continue }
      await checkPluginUpdate(plugin)
      updatedCount += 1
    }
    for skill in kept?.skills ?? [] {
      if update(forKept: skill.id, version: skill.version) != nil {
        await updateCommunitySkill(skill)
        updatedCount += 1
      } else if skillUpdates[skill.id]?.hasUpdate == true {
        if let reloaded = try? await host.client.reloadSkill(skill.id) {
          try? await saveSkills((kept?.skills ?? []).map { $0.id == reloaded.id ? reloaded : $0 })
          updatedCount += 1
        }
      }
    }
    for entry in WorkflowLibrary.of(host).entries {
      if case .community(let listingId, let version, _, _)? = entry.origin,
        communityInstalled?.standings[listingId]?.update(from: version) != nil
      {
        if await addCommunityWorkflow(listingId, name: entry.shownName, update: true, approve: true) != nil {
          updatedCount += 1
        }
      }
    }
    for theme in ThemeStore.shared.installed {
      if let market = theme.marketplace,
        communityInstalled?.standings[market.listingId]?.update(from: market.version) != nil
      {
        let wasActive = ThemeStore.shared.selectedId == theme.id
        if let response = try? await ThemeStore.shared.installMarketplace(
          listingId: market.listingId, on: host, update: true, use: wasActive),
          response.status == "installed"
        {
          updatedCount += 1
        }
      }
    }
    await checkSkillUpdates()
    await loadCommunityInstalled(refresh: true)
    if updatedCount > 0 {
      show(String(localized: "Updated ^[\(updatedCount) item](inflect: true)."))
    }
  }

  /// Imports an external agent skill into Kettu's managed library via `market.importExternalSkill`,
  /// falling back to `market.addSkill` on older hosts.
  func importExternalSkill(
    _ skill: AgentOwnSkill, agents: MarketAgents = .all, conflict: ExternalSkillConflictStrategy = .check,
    newName: String? = nil
  ) async -> ExternalSkillImportResult? {
    let key = "own-skill:\(skill.path)"
    guard !busy.contains(key) else { return nil }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      let result = try await host.client.importExternalSkill(
        path: skill.path, agents: agents, conflict: conflict, newName: newName)
      if case .imported = result {
        await loadKept()
        await loadSkills()
      }
      return result
    } catch {
      let ok = await installSkill(.local(path: skill.path), agents: agents, key: "fallback-\(key)")
      if ok, let keptSkill = kept?.skills.first(where: { $0.name.caseInsensitiveCompare(skill.name) == .orderedSame }) {
        return .imported(skill: keptSkill, replacedId: nil)
      }
      return nil
    }
  }

  /// 一键将外部 Agent 目录中发现的 Skill 导入到 Kettu 统一库。
  @discardableResult
  func importOwnSkill(_ skill: AgentOwnSkill) async -> Bool {
    if case .imported? = await importExternalSkill(skill, agents: .all, conflict: .rename) {
      return true
    }
    return false
  }

  // MARK: Servers

  func saveServers(_ servers: [MarketServer]) async throws {
    kept = try await host.client.setMarketServers(servers)
  }

  func saveSkills(_ skills: [MarketSkill]) async throws {
    kept = try await host.client.setMarketSkills(skills)
  }

  func show(
    _ text: String, ok: Bool = true, waiting: Bool = false, actionTitle: String? = nil,
    action: (@MainActor () -> Void)? = nil
  ) {
    toast = MarketToast(text: text, ok: ok, waiting: waiting, actionTitle: actionTitle, action: action)
  }

  /// Glass confirmation toast after one-tap install with an optional Change button.
  func showInstalled(_ name: String, agents: MarketAgents, onChange: (@MainActor () -> Void)? = nil) {
    let audience: String =
      switch agents {
      case .all: String(localized: "all your agents can use it")
      case .some(let ids):
        ids.isEmpty
          ? String(localized: "no agents selected")
          : String(localized: "\(ids.map(host.agentName).formatted(.list(type: .and))) can use it")
      }
    toast = MarketToast(
      title: String(localized: "\(name) is installed"),
      subtitle: audience,
      text: String(localized: "\(name) is installed · \(audience)"),
      ok: true,
      actionTitle: onChange == nil ? nil : String(localized: "Change"),
      action: onChange)
  }

  /// "Notion is ready for every agent", or for the ones chosen.
  func ready(_ name: String, _ agents: MarketAgents, onChange: (@MainActor () -> Void)? = nil) {
    showInstalled(name, agents: agents, onChange: onChange)
  }

  /// Kettu keeps the catalog server for `agents`, then its values go to the host's key store.
  @discardableResult
  func installServer(
    _ server: CatalogServer, agents: MarketAgents, values: [String: String], announce: Bool = true,
    onChange: (@MainActor () -> Void)? = nil
  ) async -> Bool {
    guard !busy.contains(server.id) else { return false }
    busy.insert(server.id)
    defer { busy.remove(server.id) }
    let others = (kept?.mcp ?? []).filter { $0.id != server.id }
    let entry = MarketServer(
      id: server.id, name: MarketServer.name(for: server.id, kept: others), title: server.title,
      source: Self.source(of: server.id), version: server.version, spec: server.spec, agents: agents, on: true)
    do {
      try await saveServers(others + [entry])
    } catch {
      show(String(localized: "Couldn't install \(server.title): \(error.localizedDescription)"), ok: false)
      return false
    }
    let filled = values.filter { !$0.value.isEmpty }
    if !filled.isEmpty {
      do {
        keys = try await host.client.setMarketKeys(serverId: server.id, values: filled)
      } catch {
        show(
          String(localized: "\(server.title) is installed, but its keys weren't saved: \(error.localizedDescription)"),
          ok: false)
        return true
      }
    }
    if announce { ready(server.title, agents, onChange: onChange) }
    return true
  }

  /// Sends the values typed for a kept server's inputs to the host's key store; the rest stay.
  func changeKeys(_ server: MarketServer, values: [String: String]) async -> Bool {
    guard !values.isEmpty, !busy.contains(server.id) else { return false }
    busy.insert(server.id)
    defer { busy.remove(server.id) }
    do {
      keys = try await host.client.setMarketKeys(serverId: server.id, values: values)
      show(String(localized: "Saved \(server.title)'s keys on \(host.displayName)."))
      return true
    } catch {
      show(String(localized: "Couldn't save \(server.title)'s keys: \(error.localizedDescription)"), ok: false)
      return false
    }
  }

  /// Keeps a server whose sign-in opens a browser, which only the computer can finish, so the page
  /// says it waits there until it connects.
  func keepForComputer(_ server: CatalogServer, agents: MarketAgents) async {
    if keptServer(server.id) == nil {
      guard await installServer(server, agents: agents, values: [:], announce: false) else { return }
    }
    if !addedForComputer.contains(server.id) { addedForComputer.append(server.id) }
  }

  /// Opens the install sheet for an OAuth server so the user confirms agents and computer first.
  func connect(_ server: CatalogServer) -> MarketSheet? {
    .install(server)
  }

  /// The servers added here that still wait for their sign-in on the computer.
  var finishingOnComputer: [String] {
    addedForComputer.filter { id in
      guard keptServer(id) != nil else { return false }
      if case .connected? = connections[id] { return false }
      return true
    }
  }

  func changeServer(_ id: String, _ change: (inout MarketServer) -> Void) async {
    guard var servers = kept?.mcp, let index = servers.firstIndex(where: { $0.id == id }) else { return }
    change(&servers[index])
    do {
      // By id, so a change made at the same time on the computer or another device is kept.
      kept = try await host.client.editMarketServers(put: [servers[index]], kept: servers)
    } catch {
      show(String(localized: "Couldn't change \(servers[index].title): \(error.localizedDescription)"), ok: false)
    }
  }

  /// 仅更新单个 MCP 服务器的 `terminal` 开关字段并无损保留其余字段；若旧版宿主（< v0.1.57）拒绝该字段，提示升级且不破坏配置。
  @discardableResult
  func setServerTerminal(_ id: String, on: Bool) async -> Bool {
    guard var servers = kept?.mcp, let index = servers.firstIndex(where: { $0.id == id }) else { return false }
    servers[index].terminal = on
    do {
      kept = try await host.client.editMarketServers(put: [servers[index]], kept: servers)
      return true
    } catch let error as HostRequestError where error.rejectsMarketServerTerminal {
      show(
        String(localized: "Update Kettu on \(host.displayName) to control terminal sync per server."),
        ok: false)
      return false
    } catch {
      show(String(localized: "Couldn't change \(servers[index].title): \(error.localizedDescription)"), ok: false)
      return false
    }
  }

  func uninstallServer(_ server: MarketServer) async {
    do {
      kept = try await host.client.editMarketServers(
        remove: [server.id], kept: (kept?.mcp ?? []).filter { $0.id != server.id })
      show(String(localized: "\(server.title) uninstalled."))
    } catch {
      show(String(localized: "Couldn't change \(server.title): \(error.localizedDescription)"), ok: false)
    }
  }

  /// Where a server Kettu keeps came from, by its id: the Kettu Marketplace's or the registry's.
  static func source(of id: String) -> String { CommunityIds.listing(of: id) != nil ? "kettu" : "registry" }

  // MARK: Connecting

  /// Connects a server that signs in with OAuth; a catalog server is installed for `agents` first,
  /// since connecting is installing. GitHub's device code needs no callback, so it finishes here;
  /// a browser sign-in waits for the computer's loopback callback and updates once signed in.
  func connect(
    _ server: CatalogServer?, kept keptOne: MarketServer?, agents: MarketAgents, showReady: Bool = true
  ) async {
    guard let id = server?.id ?? keptOne?.id, let title = server?.title ?? keptOne?.title else { return }
    if let flow = connecting, flow.serverId == id, flow.phase == .starting { return }
    connecting = ConnectFlow(serverId: id, title: title, fresh: false, showReady: showReady, phase: .starting)
    if let server, keptServer(id) == nil {
      connecting?.fresh = true
      let others = (kept?.mcp ?? []).filter { $0.id != id }
      do {
        try await saveServers(
          others + [
            MarketServer(
              id: id, name: MarketServer.name(for: id, kept: others), title: title, source: Self.source(of: id),
              version: server.version, spec: server.spec, agents: agents, on: true)
          ])
      } catch {
        connecting = ConnectFlow(
          serverId: id, title: title, fresh: false, showReady: showReady, phase: .failed(error.localizedDescription))
        return
      }
      // Cancelled while it was saved.
      guard connecting?.serverId == id else { return await dropFresh(id) }
    }
    let openOnHost = (server?.spec.oauthFlow ?? keptOne?.spec.oauthFlow) != "device"
    let start: ConnectStart
    do {
      start = try await host.client.marketConnect(serverId: id, openOnHost: openOnHost)
    } catch {
      return await fail(id, error.localizedDescription)
    }
    guard let flow = connecting, flow.serverId == id, flow.phase == .starting else {
      try? await host.client.cancelConnect(start.loginId)
      return
    }
    connecting?.phase = .waiting(start)
    // The sign-in ends in `market.connectionChanged`; past five minutes it is given up.
    try? await Task.sleep(for: .seconds(300))
    if case .waiting(let waiting)? = connecting?.phase, waiting.loginId == start.loginId {
      try? await host.client.cancelConnect(start.loginId)
      await fail(id, String(localized: "It timed out before the sign-in finished."))
    }
  }

  private func finishConnect(_ change: MarketConnectionChange) {
    guard let flow = connecting, case .waiting(let start) = flow.phase, start.loginId == change.loginId else { return }
    if case .connected(let account) = change.connection {
      if flow.showReady {
        connecting = ConnectFlow(
          serverId: flow.serverId, title: flow.title, fresh: false, showReady: true, phase: .ready(account: account))
      } else {
        connecting = nil
        let server = keptServer(flow.serverId)
        ready(flow.title, server?.agents ?? .all)
      }
    } else {
      let why: String =
        switch change.connection {
        case .error(let message): message
        case .needsReconnect(let reason): reason
        default: change.error ?? String(localized: "The sign-in did not finish.")
        }
      Task { await fail(flow.serverId, change.error ?? why) }
    }
  }

  private func fail(_ id: String, _ why: String) async {
    guard let flow = connecting, flow.serverId == id else { return }
    if flow.fresh { await dropFresh(id) }
    connecting = ConnectFlow(
      serverId: id, title: flow.title, fresh: false, showReady: flow.showReady, phase: .failed(why))
  }

  private func dropFresh(_ id: String) async {
    try? await saveServers((kept?.mcp ?? []).filter { $0.id != id })
  }

  /// 通知宿主机重新在本地浏览器中打开进行中的 OAuth 授权页；无头宿主或旧版宿主优雅降级为复制链接。
  func openConnectOnHost(loginId: String) async -> ReopenConnectOutcome {
    do {
      let result = try await host.client.marketOpenConnect(loginId: loginId)
      return result.opened ? .opened : .fallbackToCopy
    } catch let error as HostRequestError {
      if error.code == "not_found" { return .ended }
      return .fallbackToCopy
    } catch {
      return .fallbackToCopy
    }
  }

  /// 将等待中的登录流标记为已失效，便于提示用户重新发起授权。
  func expireConnect(serverId: String) async {
    await fail(serverId, String(localized: "This sign-in expired. Try again."))
  }

  /// Stops a Connect under way; a server it added goes again.
  func cancelConnect() async {
    guard let flow = connecting else { return }
    connecting = nil
    if case .waiting(let start) = flow.phase { try? await host.client.cancelConnect(start.loginId) }
    if flow.fresh { await dropFresh(flow.serverId) }
  }

  func disconnect(_ server: MarketServer) async {
    do {
      try await host.client.disconnectServer(server.id)
      connections[server.id] = .disconnected
      show(String(localized: "Disconnected from \(server.title)."))
    } catch {
      show(String(localized: "Couldn't disconnect \(server.title): \(error.localizedDescription)"), ok: false)
    }
  }

  // MARK: Skills

  @discardableResult
  func installSkill(
    _ source: SkillSource, agents: MarketAgents, key: String, onChange: (@MainActor () -> Void)? = nil
  ) async -> Bool {
    guard !busy.contains(key) else { return false }
    busy.insert(key)
    defer { busy.remove(key) }
    do {
      var skill = try await host.client.addSkill(source)
      skill.agents = agents
      skill.on = true
      try await saveSkills((kept?.skills ?? []).filter { $0.id != skill.id } + [skill])
      ready(MarketText.title(skill.name), agents, onChange: onChange)
      return true
    } catch {
      show(String(localized: "Couldn't add the skill: \(error.localizedDescription)"), ok: false)
      return false
    }
  }

  func changeSkill(_ id: String, _ change: (inout MarketSkill) -> Void) async {
    guard var skills = kept?.skills, let index = skills.firstIndex(where: { $0.id == id }) else { return }
    change(&skills[index])
    do {
      try await saveSkills(skills)
    } catch {
      show(
        String(localized: "Couldn't change \(MarketText.title(skills[index].name)): \(error.localizedDescription)"),
        ok: false)
    }
  }

  func removeSkill(_ skill: MarketSkill) async {
    do {
      try await saveSkills((kept?.skills ?? []).filter { $0.id != skill.id })
      show(String(localized: "\(MarketText.title(skill.name)) removed."))
    } catch {
      show(
        String(localized: "Couldn't change \(MarketText.title(skill.name)): \(error.localizedDescription)"), ok: false)
    }
  }
}

extension MarketplaceModel {
  /// The host's Kettu plugins, which the composer and New session read as well.
  var kettuPlugins: HostPlugins { HostPlugins.of(host) }

  /// An item's tile, with a remote server's site icon once read.
  func art(_ item: MarketItem) -> MarketTileArt {
    .of(item, site: siteURL(item).flatMap { SiteIcons.shared.icon(for: $0) })
  }

  /// The address a remote server connects to, whose site's icon stands in for a mark.
  func siteURL(_ item: MarketItem) -> URL? {
    let spec: McpSpec? =
      switch item {
      case .server(let server): BrandMark.named(server.brand) == nil ? server.spec : nil
      case .kept(let kept): BrandMark.named(kept.name) == nil ? kept.spec : nil
      default: nil
      }
    return spec?.url.flatMap(URL.init(string:))
  }

  /// A row's facts after its kind: who publishes it and how many installed it.
  func facts(_ item: MarketItem) -> [Text] {
    switch item {
    case .server(let server):
      return server.publisher.isEmpty ? [] : [Text(verbatim: server.publisher)]
    case .kept(let kept):
      return [Text(verbatim: kept.spec.runs)]
    case .skill(let skill):
      return [Text(verbatim: skill.publisher)]
    case .keptSkill(let skill):
      return [Text(verbatim: skill.origin)]
    }
  }
}

/// What the page's toast says, whether it went well, and an optional quick action such as Change.
struct MarketToast: Equatable, Identifiable {
  let id = UUID()
  var title: String?
  var subtitle: String?
  let text: String
  let ok: Bool
  /// Done on its side, but waiting for something such as a review.
  var waiting = false
  var actionTitle: String?
  var action: (@MainActor () -> Void)?

  static func == (lhs: MarketToast, rhs: MarketToast) -> Bool {
    lhs.id == rhs.id && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle && lhs.text == rhs.text
      && lhs.ok == rhs.ok && lhs.waiting == rhs.waiting && lhs.actionTitle == rhs.actionTitle
  }
}

/// Names as the desktop shows them.
enum MarketText {
  private static let cased: [String: String] = [
    "ai": "AI", "api": "API", "aws": "AWS", "claude": "Claude", "codex": "Codex", "css": "CSS", "docx": "DOCX",
    "github": "GitHub", "gitlab": "GitLab", "html": "HTML", "ios": "iOS", "json": "JSON", "lsp": "LSP", "mcp": "MCP",
    "md": "MD", "pdf": "PDF", "pptx": "PPTX", "pr": "PR", "sdk": "SDK", "sql": "SQL", "ui": "UI", "url": "URL",
    "xlsx": "XLSX",
  ]

  /// A name to show for a slug such as `code-review` (Code review); other names stay as they are.
  static func title(_ name: String) -> String {
    guard name.wholeMatch(of: /[a-z0-9][a-z0-9._-]*/) != nil else { return name }
    let words = name.split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
    return words.enumerated().map { index, word in
      cased[word] ?? (index == 0 ? word.prefix(1).uppercased() + word.dropFirst() : word)
    }
    .joined(separator: " ")
  }

  /// "48K installs", or "1 install".
  static func installs(_ count: Int) -> Text {
    count < 1000
      ? Text("\(count) installs")
      : Text("\(count.formatted(.number.notation(.compactName))) installs")
  }
}
