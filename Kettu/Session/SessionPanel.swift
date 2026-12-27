import KettuKit
import Observation
import SwiftUI

/// Core session panels kept backward-compatible with `AppRoute.sessionPanel` and existing callers.
enum SessionPanel: String, Identifiable, CaseIterable, Hashable {
  case files, changes, artifacts, surfaces, board, subSessions, requests

  var id: String { rawValue }

  var title: LocalizedStringKey {
    switch self {
    case .files: "Files"
    case .changes: "Changes"
    case .artifacts: "Artifacts"
    case .surfaces: "Terminals and devices"
    case .board: "Board"
    case .subSessions: "Sub-sessions"
    case .requests: "Requests"
    }
  }

  var icon: ImageResource {
    switch self {
    case .files: .folder
    case .changes: .gitCompare
    case .artifacts: .artifacts
    case .surfaces: .terminal
    case .board: .taskDaily
    case .subSessions: .subsession
    case .requests: .activity
    }
  }

  /// Equivalent `WorkbenchPanel` destination for unified Workbench routing.
  var workbenchPanel: WorkbenchPanel {
    switch self {
    case .files: .files
    case .changes: .changes
    case .artifacts: .artifacts
    case .surfaces: .surfaces
    case .board: .board
    case .subSessions: .subSessions
    case .requests: .requests
    }
  }
}

/// Complete set of Workbench destinations, including Live Surfaces (Terminal, Devices, Browser,
/// Computer), Swarm, and installed Plugin panels (`"<pluginId>/<viewId>"`).
nonisolated enum WorkbenchPanel: Identifiable, Hashable, Sendable {
  case files
  case changes
  case artifacts
  case surfaces
  case terminal
  case devices
  case browser
  case computer
  case board
  case subSessions
  case requests
  case swarm
  case pluginPanel(String)

  var id: String {
    switch self {
    case .files: "files"
    case .changes: "changes"
    case .artifacts: "artifacts"
    case .surfaces: "surfaces"
    case .terminal: "terminal"
    case .devices: "devices"
    case .browser: "browser"
    case .computer: "computer"
    case .board: "board"
    case .subSessions: "subSessions"
    case .requests: "requests"
    case .swarm: "swarm"
    case .pluginPanel(let raw): "plugin:\(raw)"
    }
  }
}

extension WorkbenchPanel {
  var title: LocalizedStringKey {
    switch self {
    case .files: "Files"
    case .changes: "Changes"
    case .artifacts: "Artifacts"
    case .surfaces: "Terminals and devices"
    case .terminal: "Terminal"
    case .devices: "Devices"
    case .browser: "Browser"
    case .computer: "Computer"
    case .board: "Board"
    case .subSessions: "Sub-sessions"
    case .requests: "Requests"
    case .swarm: "Swarm"
    case .pluginPanel: "Plugin"
    }
  }

  var icon: ImageResource {
    switch self {
    case .files: .folder
    case .changes: .gitCompare
    case .artifacts: .artifacts
    case .surfaces, .terminal: .terminal
    case .devices: .phone
    case .browser: .browser
    case .computer: .cursor
    case .board: .taskDaily
    case .subSessions: .subsession
    case .requests: .activity
    case .swarm: .share
    case .pluginPanel: .puzzle
    }
  }

  /// Legacy `SessionPanel` mapping when the caller routes via `AppRoute.sessionPanel`.
  var legacyPanel: SessionPanel? {
    switch self {
    case .files: .files
    case .changes: .changes
    case .artifacts: .artifacts
    case .surfaces, .terminal, .devices: .surfaces
    case .board: .board
    case .subSessions: .subSessions
    case .requests: .requests
    case .browser, .computer, .swarm, .pluginPanel: nil
    }
  }

  init(_ panel: SessionPanel) {
    self = panel.workbenchPanel
  }
}

/// What each panel page holds right now, for the Workbench tiles and menu rows: uncommitted changes,
/// pull request number, artifacts count, and model request count. What a part held when last opened
/// is kept so the panel button can indicate fresh updates.
@Observable
final class PanelSummary {
  private struct CacheEntry {
    weak var host: HostModel?
    let summary: PanelSummary
  }

  @ObservationIgnored private static var cache: [String: CacheEntry] = [:]
  @ObservationIgnored private static var cacheOrder: [String] = []
  private static let maxCachedSessions = 24

  /// Returns a shared `PanelSummary` for `(session.host, session.id)` so `SessionScreen` and
  /// `TabletSessionWorkbenchGrid` reuse one live subscription and Column 3 starts warm on Frame 0.
  static func of(_ session: SessionModel) -> PanelSummary {
    let key = "\(session.host.id)\n\(session.id)"
    if let entry = cache[key], entry.host === session.host {
      touchCacheOrder(key)
      return entry.summary
    }
    pruneStaleCache()
    let summary = PanelSummary()
    cache[key] = CacheEntry(host: session.host, summary: summary)
    touchCacheOrder(key)
    evictOverflowCache()
    return summary
  }

  private static func touchCacheOrder(_ key: String) {
    cacheOrder.removeAll { $0 == key }
    cacheOrder.append(key)
  }

  private static func pruneStaleCache() {
    let dead = cache.compactMap { $0.value.host == nil ? $0.key : nil }
    for key in dead {
      cache.removeValue(forKey: key)
    }
    if !dead.isEmpty {
      let deadSet = Set(dead)
      cacheOrder.removeAll { deadSet.contains($0) }
    }
  }

  private static func evictOverflowCache() {
    while cache.count > maxCachedSessions,
      let victim = cacheOrder.first(where: { (cache[$0]?.summary.followers ?? 0) == 0 })
    {
      cache.removeValue(forKey: victim)
      cacheOrder.removeAll { $0 == victim }
    }
  }

  /// The working tree's changes; nil until the repository is read, and for a folder that is not one.
  private(set) var changes: GitStatus.Changes?
  private(set) var changedFiles: Int?
  private(set) var pullRequestNumber: Int?
  private(set) var artifacts: Int?
  private(set) var sessionArtifacts: Int?
  private(set) var requestCount: Int?
  /// The changes and artifacts as they were when their part was last opened, or first read.
  private var seenChanges: [Int]?
  private var seenArtifacts: Int?
  @ObservationIgnored private var followers = 0
  @ObservationIgnored private var activeFollowKey: String?
  @ObservationIgnored private var followTask: Task<Void, Never>?

  var insertions: Int { changes?.insertions ?? 0 }
  var deletions: Int { changes?.deletions ?? 0 }

  /// Something changed or an artifact came since its part was last opened.
  var hasNew: Bool {
    hasNewChanges || hasNewArtifacts
  }

  /// Working tree changes updated since the Changes panel was last opened.
  var hasNewChanges: Bool {
    seenChanges != nil && seenChanges != changeKey
  }

  /// Project artifacts updated since the Artifacts panel was last opened.
  var hasNewArtifacts: Bool {
    seenArtifacts != nil && seenArtifacts != artifacts
  }

  private var changeKey: [Int]? { changedFiles.map { [$0, insertions, deletions] } }

  /// `folder` is where its files change, a session's worktree when it has one, and `projectPath`
  /// where its artifacts belong. Reference-counted so opening Workbench beside an already-live
  /// `SessionScreen` reuses the existing subscription without starting duplicate `GitWatch` RPCs.
  func follow(_ host: HostModel, folder: String? = nil, projectPath: String, sessionId: String) async {
    let targetFolder = folder ?? projectPath
    let key = "\(host.id)\n\(targetFolder)\n\(projectPath)\n\(sessionId)"
    followers += 1
    if followTask == nil || activeFollowKey != key {
      followTask?.cancel()
      activeFollowKey = key
      followTask = Task { [weak self] in
        await self?.runFollow(host, targetFolder: targetFolder, projectPath: projectPath, sessionId: sessionId)
      }
    }
    defer {
      followers = max(0, followers - 1)
      if followers == 0 {
        followTask?.cancel()
        followTask = nil
        activeFollowKey = nil
      }
    }
    while !Task.isCancelled {
      try? await Task.sleep(for: .seconds(3600))
    }
  }

  private func runFollow(_ host: HostModel, targetFolder: String, projectPath: String, sessionId: String) async {
    let watch = GitWatch(client: host.client, projectPath: targetFolder, watcher: "panel")
    async let git: Void = followGit(host, watch, folder: targetFolder)
    async let artifacts: Void = followArtifacts(host, projectPath, sessionId)
    async let requests: Void = readRequests(host, sessionId: sessionId)
    _ = await (git, artifacts, requests)
    Task { try? await watch.stop() }
  }

  func opened(_ panel: SessionPanel) {
    opened(panel.workbenchPanel)
  }

  func opened(_ panel: WorkbenchPanel) {
    switch panel {
    case .changes:
      if seenChanges != changeKey { seenChanges = changeKey }
    case .artifacts:
      if seenArtifacts != artifacts { seenArtifacts = artifacts }
    default: break
    }
  }

  private func followGit(_ host: HostModel, _ watch: GitWatch, folder: String) async {
    let updates = host.updates()
    if let status = try? await watch.status() {
      show(status)
      if status.repo != nil {
        let nextPR = (try? await host.client.currentPullRequest(folder))?.number
        if pullRequestNumber != nextPR { pullRequestNumber = nextPR }
      }
    }
    for await update in updates {
      if let status = try? await watch.status(after: update) {
        show(status)
        if status.repo != nil {
          let nextPR = (try? await host.client.currentPullRequest(folder))?.number
          if pullRequestNumber != nextPR { pullRequestNumber = nextPR }
        }
      }
    }
  }

  private func show(_ status: GitStatus) {
    let nextChanges = status.repo == nil ? nil : status.changes
    let nextChangedFiles = status.repo == nil ? nil : status.changeCount
    if changes != nextChanges { changes = nextChanges }
    if changedFiles != nextChangedFiles { changedFiles = nextChangedFiles }
    if seenChanges == nil { seenChanges = changeKey }
  }

  private func followArtifacts(_ host: HostModel, _ projectPath: String, _ sessionId: String) async {
    let events = host.events()
    await readArtifacts(host, projectPath, sessionId)
    for await event in events where ArtifactEvent(json: event) == .changed {
      await readArtifacts(host, projectPath, sessionId)
    }
  }

  private func readArtifacts(_ host: HostModel, _ projectPath: String, _ sessionId: String) async {
    guard let list = try? await host.client.artifacts() else { return }
    ArtifactsModel.seedLiveCache(hostId: host.id, artifacts: list)
    var projectCount = 0
    var sessionCount = 0
    for item in list where item.project == projectPath && !item.scratch && item.deletedAt == nil {
      projectCount += 1
      if item.sessionId == sessionId { sessionCount += 1 }
    }
    if artifacts != projectCount { artifacts = projectCount }
    if sessionArtifacts != sessionCount { sessionArtifacts = sessionCount }
    if seenArtifacts == nil { seenArtifacts = artifacts }
  }

  private func readRequests(_ host: HostModel, sessionId: String) async {
    if let overview = try? await host.client.modelRequestsOverview(sessionId) {
      if requestCount != overview.requests { requestCount = overview.requests }
    }
  }
}

extension SessionPanel {
  /// The part last opened from a host's sessions, which a long press on the panel button opens.
  static func lastUsed(on hostId: String) -> SessionPanel? {
    switch UserDefaults.standard.string(forKey: "panel.last.\(hostId)") {
    // Kept from before terminals and devices shared a page, and the board took in background commands.
    case "terminal", "devices": .surfaces
    case "background": .board
    case let raw?: SessionPanel(rawValue: raw)
    case nil: nil
    }
  }

  func remember(on hostId: String) {
    UserDefaults.standard.set(rawValue, forKey: "panel.last.\(hostId)")
  }
}

/// The page any panel or Workbench tile pushes. Supports both `SessionPanel` (legacy/route callers)
/// and `WorkbenchPanel` (Browser, Computer, Swarm, Plugin panels, focused Terminal/Devices).
struct SessionPanelPage: View {
  let target: WorkbenchPanel
  let session: SessionModel
  var onOpenMemberSession: ((String) -> Void)?

  init(panel: SessionPanel, session: SessionModel) {
    self.target = panel.workbenchPanel
    self.session = session
    self.onOpenMemberSession = nil
  }

  init(
    workbench: WorkbenchPanel,
    session: SessionModel,
    onOpenMemberSession: ((String) -> Void)? = nil
  ) {
    self.target = workbench
    self.session = session
    self.onOpenMemberSession = onOpenMemberSession
  }

  var body: some View {
    Group {
      switch target {
      case .files:
        if let folder = session.folder { FilesPage(session: session, projectPath: folder) } else { ProgressView() }
      case .changes:
        if let folder = session.folder { ChangesPage(session: session, projectPath: folder) } else { ProgressView() }
      case .artifacts:
        SessionArtifactsPane(session: session)
      case .surfaces:
        SurfacesPage(session: session)
      case .terminal:
        SurfacesPage(session: session, initialFocus: .terminal)
      case .devices:
        SurfacesPage(session: session, initialFocus: .device)
      case .browser:
        BrowserLiveView(session: session)
      case .computer:
        ComputerLiveView(session: session)
      case .board:
        BoardPage(session: session)
      case .subSessions:
        SubSessionsPage(session: session)
      case .requests:
        RequestsPage(session: session)
      case .swarm:
        SwarmPanelView(
          session: session,
          onOpenMemberSession: onOpenMemberSession
        )
      case .pluginPanel(let raw):
        if let parsed = PluginPanelID(rawValue: raw) {
          PluginPanelView(host: session.host, pluginId: parsed.pluginId, viewId: parsed.viewId)
        } else {
          PanelEmpty(
            icon: .puzzle,
            title: Text("Panel unavailable"),
            detail: Text("This plugin panel couldn’t be found.")
          )
        }
      }
    }
    .toolbarVisibility(.hidden, for: .tabBar)
  }
}

// MARK: The tools around a session

/// The tools around a session as a drawer: what works beside it, each with what it has to say now,
/// then the session's own views.
struct SessionToolsDrawer: View {
  let session: SessionModel
  let summary: PanelSummary
  let openPanel: (WorkbenchPanel) -> Void
  /// Shows another of the session's drawers in this one's place.
  let open: (SessionDrawer) -> Void
  let openMarketplace: () -> Void
  @Environment(\.putAway) private var putAway

  var body: some View {
    VStack(spacing: 0) {
      DrawerHead(
        title: Text("Around this session"),
        note: Text(
          verbatim: sessionTitle(summary: session.summary, session: session.session)
            ?? String(localized: "New session")))
      SessionToolsGrid(
        session: session, summary: summary,
        onSelectPanel: { panel in
          switch panel {
          case .board: open(.board)
          case .subSessions: open(.subSessions)
          default:
            putAway()
            openPanel(panel)
          }
        },
        onSideChat: { open(.sideChat) },
        onOutline: { open(.outline) },
        onInfo: { open(.info) },
        onOpenMarketplace: {
          putAway()
          openMarketplace()
        }
      )
      .padding(.bottom, 12)
    }
    .drawerHeight(.fit)
  }
}

/// The tools as the third column of a split layout draws them.
struct SessionWorkbenchView: View {
  let session: SessionModel
  let summary: PanelSummary
  let onSelectPanel: (WorkbenchPanel) -> Void
  let onSideChat: () -> Void
  let onOutline: () -> Void
  let onInfo: () -> Void
  let onOpenMarketplace: () -> Void

  var body: some View {
    ScrollView {
      SessionToolsGrid(
        session: session, summary: summary, onSelectPanel: onSelectPanel, onSideChat: onSideChat,
        onOutline: onOutline, onInfo: onInfo, onOpenMarketplace: onOpenMarketplace
      )
      .padding(.top, 12)
      .padding(.bottom, 20)
    }
    .background(Palette.desk)
  }
}

/// The grid of tools and the session's own views under it.
private struct SessionToolsGrid: View {
  let session: SessionModel
  let summary: PanelSummary
  let onSelectPanel: (WorkbenchPanel) -> Void
  let onSideChat: () -> Void
  let onOutline: () -> Void
  let onInfo: () -> Void
  let onOpenMarketplace: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  @State private var terminals: TerminalsModel?
  @State private var devices: MobileDevicesModel
  @State private var plugins: HostPlugins
  @State private var swarm: SwarmSessionModel
  @State private var addingPanel = false

  init(
    session: SessionModel, summary: PanelSummary, onSelectPanel: @escaping (WorkbenchPanel) -> Void,
    onSideChat: @escaping () -> Void, onOutline: @escaping () -> Void, onInfo: @escaping () -> Void,
    onOpenMarketplace: @escaping () -> Void
  ) {
    self.session = session
    self.summary = summary
    self.onSelectPanel = onSelectPanel
    self.onSideChat = onSideChat
    self.onOutline = onOutline
    self.onInfo = onInfo
    self.onOpenMarketplace = onOpenMarketplace
    _terminals = State(initialValue: TerminalsModel.of(session.host))
    _devices = State(initialValue: MobileDevicesModel.of(session.host))
    _plugins = State(initialValue: HostPlugins.of(session.host))
    _swarm = State(initialValue: SwarmSessionModel.of(session))
  }

  private var host: HostModel { session.host }
  private var sessionId: String { session.id }

  private var shouldFollowSwarm: Bool {
    session.hasSwarm
      || session.summary?.swarm != nil
      || session.session?.origin == .subagent
      || session.summary?.origin == .subagent
      || swarm.hasSwarm
  }

  /// Three to a row, two in a narrow column or once the text is too large for three.
  private var columns: [GridItem] {
    typeSize.isAccessibilitySize
      ? Array(repeating: GridItem(.flexible(), spacing: 9, alignment: .top), count: 2)
      : [GridItem(.adaptive(minimum: 96), spacing: 9, alignment: .top)]
  }

  var body: some View {
    VStack(spacing: 16) {
      tileGrid.padding(.horizontal, 16)
      DrawerCard { rows }
    }
    .drawer(isPresented: $addingPanel) {
      AddPanelSheet(
        host: host,
        onSelectPanel: { onSelectPanel(.pluginPanel($0.id)) },
        onOpenMarketplace: onOpenMarketplace
      )
    }
    .task {
      // Yield once so Frame 0 mounts and paints the cached tile grid before kicking off RPC refreshes.
      await Task.yield()
      async let loadTerminals: Void = loadTerminalsIfNeeded()
      async let loadDevices: Void = loadDevicesIfNeeded()
      async let loadTabs: Void = host.ensureBrowserTabs(for: sessionId)
      async let followPlugins: Void = plugins.follow()
      async let followSwarm: Void = followSwarmIfNeeded()
      _ = await (loadTerminals, loadDevices, loadTabs, followPlugins, followSwarm)
    }
    .task(id: shouldFollowSwarm ? swarm.waitingRequestsKey : nil) {
      guard shouldFollowSwarm else { return }
      await swarm.refreshPendingApprovals()
    }
  }

  private func loadTerminalsIfNeeded() async {
    if let terminals, !terminals.loaded {
      await terminals.reload()
    }
  }

  private func loadDevicesIfNeeded() async {
    if devices.offered == nil {
      await devices.load()
    }
  }

  private func followSwarmIfNeeded() async {
    guard shouldFollowSwarm else { return }
    await swarm.follow()
  }

  private var tileGrid: some View {
    LazyVGrid(columns: columns, spacing: 9) {
      SessionToolTile(.folder, Text("Files")) {
        onSelectPanel(.files)
      } note: {
        if let changed = summary.changedFiles, changed > 0 { Text("\(changed) changed") } else { Text("All files") }
      }
      gitTile
      terminalTile
      pageTile
      deviceTile
      computerTile
      if swarm.hasSwarm { SwarmTile(swarm: swarm) { onSelectPanel(.swarm) } }
      BoardTile(host: host, session: session) { onSelectPanel(.board) }
      artifactsTile
      PluginTiles(host: host, plugins: plugins, onSelectPanel: onSelectPanel)
      SessionToolTile(.plus, Text("Add a panel")) {
        addingPanel = true
      } note: {
        Text("From plugins")
      }
    }
  }

  private var gitTile: some View {
    let pr = summary.pullRequestNumber ?? session.pr?.number
    return SessionToolTile(.branch, Text("Git")) {
      onSelectPanel(.changes)
    } note: {
      HStack(spacing: 4) {
        if summary.insertions + summary.deletions > 0 {
          Text(verbatim: "+\(summary.insertions)").foregroundStyle(Palette.ok)
          Text(verbatim: "\u{2212}\(summary.deletions)").foregroundStyle(Palette.dangerStrong)
        } else if let count = summary.changedFiles, count > 0 {
          Text("\(count) changed")
        } else if pr == nil {
          if summary.changedFiles == 0 {
            Text("No changes")
          } else {
            // Not read yet, or no repository: say nothing, and keep the line's height.
            Text(verbatim: " ").accessibilityHidden(true)
          }
        }
        if let pr {
          Text(
            verbatim: (summary.insertions + summary.deletions > 0 || (summary.changedFiles ?? 0) > 0 ? "· " : "")
              + "#\(pr)")
        }
      }
      .monospacedDigit()
    }
  }

  private var terminalTile: some View {
    let list = terminals?.terminals(of: sessionId) ?? []
    let running = list.first(where: \.busy) ?? list.first
    let agent = list.contains { $0.control?.heldByAgent == true }
    return SessionToolTile(.terminal, Text("Terminal"), waiting: agent) {
      onSelectPanel(.terminal)
    } note: {
      if let running {
        Text(verbatim: terminals?.name(running) ?? running.name)
          .font(Typography.mono(12, relativeTo: .caption))
      } else {
        Text("None open")
      }
    }
  }

  private var pageTile: some View {
    let tabs = host.browserTabs.tabs(for: sessionId)
    let agent = tabs.contains {
      $0.control == .agent
        || ($0.active && ($0.by == .agent || $0.allowed) && session.session?.isActivelyRunning == true)
    }
    return SessionToolTile(.browser, Text("Page"), waiting: agent) {
      onSelectPanel(.browser)
    } note: {
      if agent {
        Text("Agent is using it")
      } else if let tab = tabs.first(where: \.active) ?? tabs.first {
        Text(verbatim: tab.displayName)
      } else {
        Text("None open")
      }
    }
  }

  private var deviceTile: some View {
    let list = devices.devices(of: sessionId)
    return SessionToolTile(.phone, Text("Device"), waiting: list.contains { $0.operatedBy?.user == false }) {
      onSelectPanel(.devices)
    } note: {
      if let first = list.first { Text(verbatim: first.name) } else { Text("None open") }
    }
  }

  private var computerTile: some View {
    let computer = session.session?.computer
    return SessionToolTile(.cursor, Text("Computer"), waiting: computer != nil && computer?.heldByYou != true) {
      onSelectPanel(.computer)
    } note: {
      if let app = computer?.app, !app.isEmpty {
        Text(verbatim: app)
      } else if computer != nil {
        Text("Agent is using it")
      } else {
        Text("Not in use")
      }
    }
  }

  private var artifactsTile: some View {
    let own = summary.sessionArtifacts ?? 0
    let shown = own > 0 ? own : summary.artifacts ?? 0
    return SessionToolTile(.artifacts, Text("Artifacts")) {
      onSelectPanel(.artifacts)
    } note: {
      if shown > 0 {
        Text(shown, format: .number)
      } else {
        // "None" is also the choice of none, which other languages word differently.
        Text(LocalizedStringResource("artifacts.tile.none", defaultValue: "None"))
      }
    }
  }

  // MARK: The session's own views

  @ViewBuilder private var rows: some View {
    if session.session?.sideChat != nil {
      DrawerRow(icon: .sideChat, title: Text("Side chat"), action: onSideChat) { EmptyView() }
      DrawerLine()
    }
    DrawerRow(icon: .outline, title: Text("Outline"), action: onOutline) {
      if session.userMessages > 0 { Text("^[\(session.userMessages) turn](inflect: true)") }
    }
    DrawerLine()
    if session.session?.origin != .subagent {
      SubSessionsRow(host: host, sessionId: sessionId) { onSelectPanel(.subSessions) }
    }
    DrawerRow(icon: .info, title: Text("Session info"), action: onInfo) {
      if let usage = session.session?.usage, usage.size > 0 {
        Text("Context \((Double(usage.used) / Double(usage.size)).formatted(.percent.precision(.fractionLength(0))))")
      }
    }
    DrawerLine()
    DrawerRow(icon: .history, title: Text("Requests")) {
      onSelectPanel(.requests)
    } trail: {
      if let count = summary.requestCount { Text(count, format: .number) }
    }
  }
}

/// Its sub-sessions, once it has some: a row of its own so the host's list redraws only this.
private struct SubSessionsRow: View {
  let host: HostModel
  let sessionId: String
  let action: () -> Void

  var body: some View {
    let subs = host.subSessionList(of: sessionId)
    if !subs.isEmpty {
      let waiting = subs.count(where: \.needsAnswer)
      let running = subs.count { !$0.needsAnswer && ($0.status.isRunning || $0.status == .starting) }
      DrawerRow(icon: .subsession, title: Text("Sub-sessions"), action: action) {
        if waiting > 0 {
          Text("\(waiting) need you").foregroundStyle(Palette.att)
        } else if running > 0 {
          Text("\(running) running")
        } else {
          Text(subs.count, format: .number)
        }
      }
      DrawerLine()
    }
  }
}

/// What the board holds, apart from the grid since it follows the host's whole list.
private struct BoardTile: View {
  let host: HostModel
  let session: SessionModel
  let action: () -> Void

  var body: some View {
    let waiting = host.subagents(of: session.id).count(where: \.needsAnswer)
    let running = BoardPage.running(host, session: session)
    SessionToolTile(.overview, Text("Board"), waiting: waiting > 0, action: action) {
      if waiting > 0 {
        Text("\(waiting) need you")
      } else if running > 0 {
        Text("\(running) running")
      } else {
        Text("Idle")
      }
    }
  }
}

private struct SwarmTile: View {
  let swarm: SwarmSessionModel
  let action: () -> Void

  var body: some View {
    let counts = swarm.activityCounts
    SessionToolTile(.users, Text("Swarm"), waiting: counts.needsYouCount > 0, action: action) {
      if counts.needsYouCount > 0 {
        Text(verbatim: SwarmHeaderChip.needsYouLabel(counts.needsYouCount))
      } else if counts.workingCount > 0 {
        Text("\(counts.workingCount) working")
      } else {
        Text("\(swarm.snapshot?.liveMembers.count ?? 0) members")
      }
    }
  }
}

private struct PluginTiles: View {
  let host: HostModel
  let plugins: HostPlugins
  let onSelectPanel: (WorkbenchPanel) -> Void

  var body: some View {
    // Read here, so a plugin that loads redraws its tile.
    let _ = plugins.installed
    ForEach(OpenedPluginPanels.openedEntries(on: host)) { entry in
      SessionToolTile(
        art: AnyView(PluginPanelMark(plugin: entry.plugin, size: 21, cornerRadius: 6)),
        Text(verbatim: entry.pluginTitle)
      ) {
        onSelectPanel(.pluginPanel(entry.id))
      } note: {
        if entry.needsSetup {
          Text("Needs setup").foregroundStyle(Palette.warning)
        } else {
          Text(verbatim: entry.viewTitle)
        }
      }
    }
  }
}

/// One tool: its icon, name and what it holds, orange with a dot while it waits for the user or an
/// agent is at it.
private struct SessionToolTile<Note: View>: View {
  let art: AnyView
  let title: Text
  var waiting = false
  let action: () -> Void
  @ViewBuilder var note: Note

  init(
    art: AnyView, _ title: Text, waiting: Bool = false, action: @escaping () -> Void, @ViewBuilder note: () -> Note
  ) {
    self.art = art
    self.title = title
    self.waiting = waiting
    self.action = action
    self.note = note()
  }

  init(
    _ icon: ImageResource, _ title: Text, waiting: Bool = false, action: @escaping () -> Void,
    @ViewBuilder note: () -> Note
  ) {
    self.init(
      art: AnyView(Image(icon: icon).font(Typography.icon(21)).foregroundStyle(Palette.ink)), title, waiting: waiting,
      action: action, note: note)
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
    Button(action: action) {
      VStack(alignment: .leading, spacing: 0) {
        art.frame(height: 24, alignment: .leading)
        Spacer(minLength: 10)
        title.font(Typography.scaled(14.5, .medium, relativeTo: .subheadline)).foregroundStyle(Palette.ink)
        note.font(Typography.scaled(12.5, relativeTo: .caption))
          .foregroundStyle(waiting ? Palette.att : Palette.ink3)
          .padding(.top, 1)
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
      .padding(12)
      .overlay(alignment: .topTrailing) {
        if waiting { WaitDot().padding(.top, 12).padding(.trailing, 13) }
      }
      .raised(.card, in: shape)
      .contentShape(shape)
    }
    .buttonStyle(PressScale(scale: 0.97))
    .accessibilityElement(children: .combine)
  }
}

// MARK: - Session Artifacts Pane with `This session` / `In this project` filter pills (`g6-workbench/artifacts.html`)

/// Session-scoped Artifacts page pushed from Workbench / Session panel: adds `This session` and
/// `In this project` filter pills with counts, defaulting to `In this project`, and marks cards
/// written by this session with the `This session` tag.
struct SessionArtifactsPane: View {
  typealias Filter = SessionArtifactsFilter

  let session: SessionModel
  @State private var model: ArtifactsModel
  @State private var filter: Filter = .project
  @State private var opened: ArtifactRef?
  @Environment(\.horizontalSizeClass) private var sizeClass

  init(session: SessionModel) {
    self.session = session
    let artifacts = ArtifactsModel()
    artifacts.seedFromCache(for: [session.host])
    _model = State(initialValue: artifacts)
  }

  private var host: HostModel { session.host }
  private var projectPath: String? {
    host.summary(session.id)?.projectPath ?? session.session?.projectPath ?? session.folder
  }

  private var gridColumns: [GridItem] {
    let count = sizeClass == .regular ? 3 : 2
    return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
  }

  var body: some View {
    let rawArtifacts =
      host.state.isConnected ? (model.live[host.id] ?? []) : (model.copies[host.id]?.artifacts ?? [])
    let snapshot = SessionArtifactsSnapshot.build(
      from: rawArtifacts,
      projectPath: projectPath,
      sessionId: session.id,
      filter: filter
    )
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        // Filter pills row (`achips`)
        HStack(spacing: 8) {
          filterPill(
            title: Text("This session"),
            count: snapshot.sessionCount,
            selected: filter == .session
          ) {
            filter = .session
          }
          filterPill(
            title: Text("In this project"),
            count: snapshot.projectCount,
            selected: filter == .project
          ) {
            filter = .project
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)

        if !model.loaded.contains(host.id) && host.state.isConnected && snapshot.projectArtifacts.isEmpty {
          ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        } else if snapshot.shownArtifacts.isEmpty {
          PanelEmpty(
            icon: .artifacts,
            title: Text(filter == .session ? "No artifacts in this session" : "No artifacts in this project"),
            detail: Text("Pages, documents, and slides agents write for this work show here.")
          )
        } else {
          LazyVGrid(columns: gridColumns, spacing: 12) {
            ForEach(snapshot.shownArtifacts) { artifact in
              Button {
                opened = ArtifactRef(hostId: host.id, id: artifact.id)
              } label: {
                ArtifactCard(
                  host: host,
                  artifact: artifact,
                  access: model.access(host.id, artifact.id),
                  tag: artifact.sessionId == session.id ? LocalizedStringResource("This session") : nil
                )
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 16)
        }
      }
      .padding(.bottom, 28)
    }
    .refreshable { await model.load(host, includeDeleted: false) }
    .panelPage(Text("Artifacts"), subtitle: projectPath.map { host.projectName($0) }, gradient: false)
    .navigationDestination(item: $opened) { ref in
      ArtifactViewer(host: host, id: ref.id)
    }
    .task(id: "\(host.id):\(host.state.isConnected)") {
      await Task.yield()
      if host.state.isConnected {
        await model.follow([host], includeDeleted: false)
      } else {
        await model.readCopiesAsync([host])
      }
    }
  }

  private func filterPill(
    title: Text, count: Int, selected: Bool, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        title
        Text(verbatim: "\(count)")
          .foregroundStyle(selected ? Palette.onFill.opacity(0.7) : Palette.faint)
          .monospacedDigit()
      }
      .font(Typography.scaled(13.5, .medium, relativeTo: .footnote))
      .foregroundStyle(selected ? Palette.onFill : Palette.ink2)
      .padding(.horizontal, 13)
      .frame(height: 32)
      .background(selected ? Palette.inkFill : Palette.subtle, in: Capsule())
    }
    .buttonStyle(.plain)
  }
}
