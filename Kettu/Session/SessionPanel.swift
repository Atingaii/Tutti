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
enum WorkbenchPanel: Identifiable, Hashable {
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
  /// where its artifacts belong.
  func follow(_ host: HostModel, folder: String? = nil, projectPath: String, sessionId: String) async {
    let targetFolder = folder ?? projectPath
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
    case .changes: seenChanges = changeKey
    case .artifacts: seenArtifacts = artifacts
    default: break
    }
  }

  private func followGit(_ host: HostModel, _ watch: GitWatch, folder: String) async {
    let updates = host.updates()
    if let status = try? await watch.status() {
      show(status)
      if status.repo != nil {
        pullRequestNumber = (try? await host.client.currentPullRequest(folder))?.number
      }
    }
    for await update in updates {
      if let status = try? await watch.status(after: update) {
        show(status)
        if status.repo != nil {
          pullRequestNumber = (try? await host.client.currentPullRequest(folder))?.number
        }
      }
    }
  }

  private func show(_ status: GitStatus) {
    changes = status.repo == nil ? nil : status.changes
    changedFiles = status.repo == nil ? nil : status.changeCount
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
    let mine = list.filter { $0.project == projectPath && !$0.scratch && $0.deletedAt == nil }
    artifacts = mine.count
    sessionArtifacts = mine.count { $0.sessionId == sessionId }
    if seenArtifacts == nil { seenArtifacts = artifacts }
  }

  private func readRequests(_ host: HostModel, sessionId: String) async {
    if let overview = try? await host.client.modelRequestsOverview(sessionId) {
      requestCount = overview.requests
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

// MARK: - Workbench Sheet & Embeddable View (D1, `g1-shell`, `g6-workbench`, `g6-live`)

/// Sheet presentation of the Session Workbench (`panel/m-workbench.html` & `g6-live/swarm-wb.html`).
/// When `onOpenPanel` is provided (e.g. by `SessionScreen` pushing onto the root `NavigationStack`),
/// tapping any tile invokes `onOpenPanel` and dismisses; when `onOpenPanel` is nil, tapping a tile
/// pushes `SessionPanelPage` cleanly inside the sheet's own `NavigationStack`.
struct SessionWorkbenchSheet: View {
  let session: SessionModel
  let summary: PanelSummary
  var onOpenPanel: ((WorkbenchPanel) -> Void)?
  var onSideChat: (() -> Void)?
  var onOutline: (() -> Void)?
  var onFind: (() -> Void)?
  var onInfo: (() -> Void)?
  var onOpenMarketplace: (() -> Void)?
  var onOpenMemberSession: ((String) -> Void)?

  @State private var pushedPanel: WorkbenchPanel?
  @Environment(\.dismiss) private var dismiss

  private var sessionTitle: String {
    session.session?.title ?? session.summary?.title ?? session.folder.map { session.host.projectName($0) }
      ?? String(localized: "Session")
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        HStack(alignment: .top, spacing: 10) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Workbench")
              .font(Typography.scaled(20, .semibold, relativeTo: .title3))
              .tracking(-0.3)
              .foregroundStyle(Palette.ink)
            Text(verbatim: sessionTitle)
              .font(Typography.scaled(13.5, relativeTo: .footnote))
              .foregroundStyle(Palette.ink3)
              .lineLimit(1)
          }
          Spacer(minLength: 8)
          Button {
            dismiss()
          } label: {
            Image(icon: .close)
              .font(Typography.icon(14))
              .foregroundStyle(Palette.ink2)
              .frame(width: 30, height: 30)
              .background(Palette.subtle, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Close")
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 12)

        SessionWorkbenchView(
          session: session,
          summary: summary,
          onSelectPanel: { panel in
            summary.opened(panel)
            if let legacy = panel.legacyPanel { legacy.remember(on: session.host.id) }
            if let onOpenPanel {
              dismiss()
              onOpenPanel(panel)
            } else {
              pushedPanel = panel
            }
          },
          onSideChat: {
            dismiss()
            if let onSideChat { onSideChat() } else { session.sideChatOpen = true }
          },
          onOutline: {
            dismiss()
            onOutline?()
          },
          onFind: {
            dismiss()
            if let onFind { onFind() } else { session.finding = true }
          },
          onInfo: {
            dismiss()
            if let onInfo { onInfo() } else { session.infoOpen = true }
          },
          onOpenMarketplace: onOpenMarketplace
        )
      }
      .background(Palette.desk)
      .navigationDestination(item: $pushedPanel) { panel in
        SessionPanelPage(
          workbench: panel,
          session: session,
          onOpenMemberSession: onOpenMemberSession
        )
      }
    }
    .presentationDetents([.large, .fraction(0.88)])
    .presentationDragIndicator(.visible)
  }
}

/// Embeddable Session Workbench view — shared by `SessionWorkbenchSheet` on iPhone and the third
/// column inspector on iPad! Renders the 3-column fixed-position tile grid with live subtitles,
/// conditional Swarm tile, installed Plugin panel tiles, `Add a panel`, and the session list below.
struct SessionWorkbenchView: View {
  let session: SessionModel
  let summary: PanelSummary
  let onSelectPanel: (WorkbenchPanel) -> Void
  var onSideChat: (() -> Void)?
  var onOutline: (() -> Void)?
  var onFind: (() -> Void)?
  var onInfo: (() -> Void)?
  var onOpenMarketplace: (() -> Void)?

  @State private var terminals: TerminalsModel?
  @State private var devices: MobileDevicesModel
  @State private var plugins: HostPlugins
  @State private var swarm: SwarmSessionModel
  @State private var addingPanel = false

  init(
    session: SessionModel,
    summary: PanelSummary,
    onSelectPanel: @escaping (WorkbenchPanel) -> Void,
    onSideChat: (() -> Void)? = nil,
    onOutline: (() -> Void)? = nil,
    onFind: (() -> Void)? = nil,
    onInfo: (() -> Void)? = nil,
    onOpenMarketplace: (() -> Void)? = nil
  ) {
    self.session = session
    self.summary = summary
    self.onSelectPanel = onSelectPanel
    self.onSideChat = onSideChat
    self.onOutline = onOutline
    self.onFind = onFind
    self.onInfo = onInfo
    self.onOpenMarketplace = onOpenMarketplace
    _terminals = State(initialValue: TerminalsModel.of(session.host))
    _devices = State(initialValue: MobileDevicesModel.of(session.host))
    _plugins = State(initialValue: HostPlugins.of(session.host))
    _swarm = State(initialValue: SwarmSessionModel.of(session))
  }

  private var host: HostModel { session.host }
  private var sessionId: String { session.id }

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3)

  var body: some View {
    ScrollView {
      VStack(spacing: 12) {
        tileGrid
          .padding(.horizontal, 16)
        sessionRowsCard
          .padding(.horizontal, 16)
      }
      .padding(.top, 2)
      .padding(.bottom, 20)
    }
    .background(Palette.desk)
    .sheet(isPresented: $addingPanel) {
      AddPanelSheet(
        host: host,
        showBack: true,
        onBack: { addingPanel = false },
        onSelectPanel: { entry in
          addingPanel = false
          onSelectPanel(.pluginPanel(entry.id))
        },
        onOpenMarketplace: onOpenMarketplace
      )
    }
    .task {
      async let loadTerminals: Void = loadTerminalsIfNeeded()
      async let loadDevices: Void = devices.load()
      async let loadTabs: [SessionBrowserTab] = host.refreshBrowserTabs(for: sessionId)
      async let followPlugins: Void = plugins.follow()
      async let followSwarm: Void = swarm.follow()
      _ = await (loadTerminals, loadDevices, loadTabs, followPlugins, followSwarm)
    }
    .task(id: swarm.waitingRequestsKey) {
      await swarm.refreshPendingApprovals()
    }
  }

  private func loadTerminalsIfNeeded() async {
    if let terminals, !terminals.loaded {
      await terminals.reload()
    }
  }

  // MARK: 3-column fixed-position tile grid

  private var tileGrid: some View {
    let pluginEntries = OpenedPluginPanels.openedEntries(on: host)
    return LazyVGrid(columns: columns, spacing: 10) {
      filesTile
      changesTile
      terminalTile
      browserTile
      devicesTile
      computerTile
      boardTile
      if session.session?.origin != .subagent {
        subSessionsTile
      }
      requestsTile
      artifactsTile
      if swarm.hasSwarm {
        swarmTile(swarm.activityCounts)
      }
      ForEach(pluginEntries) { entry in
        pluginTile(entry)
      }
      addPanelTile
    }
  }

  private func swarmTile(_ counts: SwarmActivityCounts) -> some View {
    WorkbenchTileButton(
      title: Text("Swarm"),
      highlightBorder: counts.needsYouCount > 0 || counts.workingCount > 0,
      iconView: {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(Palette.primaryBg)
          .frame(width: 34, height: 34)
          .overlay {
            Image(icon: .share).font(Typography.icon(19)).foregroundStyle(Palette.control)
          }
      },
      subtitle: {
        Group {
          if counts.workingCount > 0 && counts.needsYouCount > 0 {
            HStack(spacing: 3) {
              Text("\(counts.workingCount) working")
                .foregroundStyle(Palette.ink2)
              Text(verbatim: "·")
                .foregroundStyle(Palette.disabled)
              Text(verbatim: SwarmHeaderChip.needsYouLabel(counts.needsYouCount))
                .foregroundStyle(Palette.att)
            }
          } else if counts.workingCount > 0 {
            Text("\(counts.workingCount) working")
              .foregroundStyle(Palette.primaryInk)
          } else if counts.needsYouCount > 0 {
            Text(verbatim: SwarmHeaderChip.needsYouLabel(counts.needsYouCount))
              .foregroundStyle(Palette.att)
          } else {
            Text("Done")
              .foregroundStyle(Palette.ink3)
          }
        }
        .monospacedDigit()
      },
      action: { onSelectPanel(.swarm) }
    )
  }

  private var filesTile: some View {
    let changed = summary.changedFiles ?? 0
    return WorkbenchTileButton(
      title: Text("Files"),
      iconView: { tileIcon(.folder) },
      subtitle: {
        if changed > 0 {
          Text("\(changed) changed").foregroundStyle(Palette.ink3)
        } else {
          Text("All files").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.files) }
    )
  }

  private var changesTile: some View {
    let ins = summary.insertions
    let del = summary.deletions
    let prNumber = summary.pullRequestNumber ?? session.pr?.number
    let empty = (summary.changedFiles ?? 0) == 0 && prNumber == nil
    return WorkbenchTileButton(
      title: Text("Changes"),
      dimmed: empty && summary.changedFiles != nil,
      iconView: { tileIcon(.gitCompare) },
      subtitle: {
        if ins + del > 0 {
          HStack(spacing: 3) {
            if ins > 0 { Text(verbatim: "+\(ins)").foregroundStyle(Palette.ok) }
            if del > 0 { Text(verbatim: "\u{2212}\(del)").foregroundStyle(Palette.dangerStrong) }
            if let prNumber {
              Text(verbatim: "· #\(prNumber)").foregroundStyle(Palette.ink3)
            }
          }
          .monospacedDigit()
        } else if let prNumber {
          Text(verbatim: "#\(prNumber)").foregroundStyle(Palette.ink3)
        } else if let count = summary.changedFiles, count > 0 {
          Text("\(count) changed").foregroundStyle(Palette.ink3)
        } else {
          Text("No changes").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.changes) }
    )
  }

  private var terminalTile: some View {
    let list = terminals?.terminals(of: sessionId) ?? []
    let running = list.first(where: \.busy) ?? list.first
    let agentUsing = list.contains { $0.control?.heldByAgent == true }
    let label = running.map { terminals?.name($0) ?? $0.name }
    return WorkbenchTileButton(
      title: Text("Terminal"),
      dimmed: list.isEmpty,
      iconView: { tileIcon(.terminal, badgeDot: agentUsing ? Palette.attDot : nil) },
      subtitle: {
        if let label {
          Text(verbatim: label)
            .font(Typography.mono(12, relativeTo: .caption))
            .foregroundStyle(agentUsing ? Palette.att : Palette.ink3)
        } else {
          Text("None open").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.terminal) }
    )
  }

  private var browserTile: some View {
    let tabs = host.browserTabs.tabs(for: sessionId)
    let agentUsing = tabs.contains {
      $0.control == .agent
        || ($0.active && ($0.by == .agent || $0.allowed) && session.session?.isActivelyRunning == true)
    }
    let activeTab = tabs.first(where: \.active) ?? tabs.first
    return WorkbenchTileButton(
      title: Text("Browser"),
      dimmed: tabs.isEmpty,
      iconView: { tileIcon(.browser, badgeDot: agentUsing ? Palette.attDot : nil) },
      subtitle: {
        if agentUsing {
          Text("Agent is using").foregroundStyle(Palette.att)
        } else if let activeTab {
          Text(verbatim: activeTab.displayName).foregroundStyle(Palette.ink3)
        } else {
          Text("No page").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.browser) }
    )
  }

  private var devicesTile: some View {
    let list = devices.devices(of: sessionId)
    let agentUsing = list.contains { $0.operatedBy?.user == false }
    let first = list.first
    return WorkbenchTileButton(
      title: Text("Devices"),
      dimmed: list.isEmpty,
      iconView: { tileIcon(.phone, badgeDot: agentUsing ? Palette.attDot : nil) },
      subtitle: {
        if let first {
          Text(verbatim: first.name).foregroundStyle(agentUsing ? Palette.att : Palette.ink3)
        } else {
          Text("None open").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.devices) }
    )
  }

  private var computerTile: some View {
    let computer = session.session?.computer
    let agentUsing = computer != nil && computer?.heldByYou != true
    let heldByYou = computer?.heldByYou == true
    return WorkbenchTileButton(
      title: Text("Computer"),
      dimmed: computer == nil,
      iconView: { tileIcon(.cursor, badgeDot: agentUsing ? Palette.attDot : nil) },
      subtitle: {
        if let app = computer?.app, !app.isEmpty {
          Text(verbatim: app).foregroundStyle(agentUsing ? Palette.att : heldByYou ? Palette.paneYouInk : Palette.ink3)
        } else if agentUsing {
          Text("Agent is using").foregroundStyle(Palette.att)
        } else {
          Text("Not in use").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.computer) }
    )
  }

  private var boardTile: some View {
    let agents = host.subagents(of: sessionId)
    let waiting = agents.count(where: \.needsAnswer)
    let running = BoardPage.running(host, session: session)
    let subtitleText: String = {
      if waiting > 0 { return String(localized: "\(waiting) needs you") }
      if running > 0 { return String(localized: "\(running) running") }
      return String(localized: "Idle")
    }()
    return WorkbenchTileButton(
      title: Text("Board"),
      dimmed: running == 0 && waiting == 0 && agents.isEmpty && (session.session?.background ?? []).isEmpty,
      iconView: { tileIcon(.taskDaily, badgeDot: waiting > 0 ? Palette.attDot : nil) },
      subtitle: {
        Text(verbatim: subtitleText).foregroundStyle(waiting > 0 ? Palette.att : Palette.ink3)
      },
      action: { onSelectPanel(.board) }
    )
  }

  private var subSessionsTile: some View {
    let subs = host.subSessionList(of: sessionId)
    let waiting = subs.count(where: \.needsAnswer)
    let running = subs.count { !$0.needsAnswer && ($0.status.isRunning || $0.status == .starting) }
    return WorkbenchTileButton(
      title: Text("Sub-sessions"),
      dimmed: subs.isEmpty && !swarm.hasSwarm,
      iconView: { tileIcon(.subsession, badgeDot: waiting > 0 ? Palette.attDot : nil) },
      subtitle: {
        if waiting > 0 {
          Text("\(waiting) needs you").foregroundStyle(Palette.att)
        } else if running > 0 {
          Text("\(running) running").foregroundStyle(Palette.ink3)
        } else if let members = swarm.snapshot?.liveMembers.count, members > 1 {
          Text("\(members - 1) members").foregroundStyle(Palette.ink3)
        } else if !subs.isEmpty {
          Text("\(subs.count)").foregroundStyle(Palette.ink3).monospacedDigit()
        } else {
          Text("None").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.subSessions) }
    )
  }

  private var requestsTile: some View {
    let count = summary.requestCount
    return WorkbenchTileButton(
      title: Text("Requests"),
      dimmed: count == 0,
      iconView: { tileIcon(.activity) },
      subtitle: {
        if let count {
          Text(verbatim: count.formatted()).foregroundStyle(Palette.ink3).monospacedDigit()
        } else {
          Text(verbatim: "—").foregroundStyle(Palette.faint)
        }
      },
      action: { onSelectPanel(.requests) }
    )
  }

  private var artifactsTile: some View {
    let sessionCount = summary.sessionArtifacts ?? 0
    let projectCount = summary.artifacts ?? 0
    let shown = sessionCount > 0 ? sessionCount : projectCount
    return WorkbenchTileButton(
      title: Text("Artifacts"),
      dimmed: shown == 0,
      iconView: { tileIcon(.artifacts) },
      subtitle: {
        if shown > 0 {
          Text(verbatim: shown.formatted()).foregroundStyle(Palette.ink3).monospacedDigit()
        } else {
          Text("None").foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.artifacts) }
    )
  }

  private func pluginTile(_ entry: PluginPanelEntry) -> some View {
    WorkbenchTileButton(
      title: Text(verbatim: entry.pluginTitle),
      iconView: {
        PluginPanelMark(plugin: entry.plugin, size: 34, cornerRadius: 10)
      },
      subtitle: {
        if entry.needsSetup {
          Text("Needs setup").foregroundStyle(Palette.warning)
        } else {
          Text(verbatim: entry.viewTitle).foregroundStyle(Palette.ink3)
        }
      },
      action: { onSelectPanel(.pluginPanel(entry.id)) }
    )
  }

  private var addPanelTile: some View {
    WorkbenchTileButton(
      title: Text("Add a panel"),
      dashed: true,
      iconView: {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(Palette.subtle)
          .frame(width: 34, height: 34)
          .overlay {
            Image(icon: .plus).font(Typography.icon(19)).foregroundStyle(Palette.ink2)
          }
      },
      subtitle: {
        Text("From plugins").foregroundStyle(Palette.ink3)
      },
      action: { addingPanel = true }
    )
  }

  private func tileIcon(_ icon: ImageResource, badgeDot: Color? = nil) -> some View {
    RoundedRectangle(cornerRadius: 10, style: .continuous)
      .fill(Palette.subtle)
      .frame(width: 34, height: 34)
      .overlay {
        Image(icon: icon).font(Typography.icon(19)).foregroundStyle(Palette.iconInk)
      }
      .overlay(alignment: .topTrailing) {
        if let badgeDot {
          Circle()
            .fill(badgeDot)
            .frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(Palette.card, lineWidth: 1.5))
            .offset(x: 3, y: -3)
        }
      }
  }

  // MARK: Session actions list below grid (`group wbl`)

  private var sessionRowsCard: some View {
    let turnsCount = session.userMessages
    let usageShare: Double? = {
      guard let usage = session.session?.usage, usage.size > 0 else { return nil }
      return Double(usage.used) / Double(usage.size)
    }()

    return VStack(spacing: 0) {
      if session.session?.sideChat != nil || onSideChat != nil {
        workbenchListRow(icon: .sideChat, title: Text("Side chat")) {
          EmptyView()
        } action: {
          if let onSideChat { onSideChat() } else { session.sideChatOpen = true }
        }
        rowDivider
      }
      if onOutline != nil || turnsCount > 0 {
        workbenchListRow(icon: .outline, title: Text("Outline")) {
          if turnsCount > 0 {
            Text("^[\(turnsCount) turn](inflect: true)")
              .font(Typography.scaled(13.5, relativeTo: .subheadline))
              .foregroundStyle(Palette.ink3)
          }
        } action: {
          onOutline?()
        }
        rowDivider
      }
      workbenchListRow(icon: .search, title: Text("Find in session")) {
        EmptyView()
      } action: {
        if let onFind { onFind() } else { session.finding = true }
      }
      rowDivider
      workbenchListRow(icon: .info, title: Text("Session info")) {
        if let share = usageShare {
          HStack(spacing: 6) {
            ContextPie(share: share, size: 14)
            Text(verbatim: "\(Int((share * 100).rounded()))%")
              .font(Typography.scaled(13.5, relativeTo: .subheadline).monospacedDigit())
              .foregroundStyle(Palette.ink3)
          }
        }
      } action: {
        if let onInfo { onInfo() } else { session.infoOpen = true }
      }
    }
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.5))
  }

  private var rowDivider: some View {
    Rectangle().fill(Palette.lineSubtle).frame(height: 0.5).padding(.leading, 48)
  }

  private func workbenchListRow<Trail: View>(
    icon: ImageResource, title: Text, @ViewBuilder trail: () -> Trail, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(icon: icon)
          .font(Typography.icon(19))
          .foregroundStyle(Palette.iconInk)
          .frame(width: 22)
        title
          .font(Typography.body)
          .foregroundStyle(Palette.ink)
        Spacer(minLength: 8)
        trail()
        Image(icon: .chevronRight)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.faint)
      }
      .padding(.horizontal, 16)
      .frame(minHeight: 46)
      .contentShape(Rectangle())
    }
    .buttonStyle(PanelRowStyle())
  }
}

/// One tile in the 3-column Workbench grid (`wbt`).
private struct WorkbenchTileButton<IconView: View, Subtitle: View>: View {
  let title: Text
  var dimmed = false
  var highlightBorder = false
  var dashed = false
  @ViewBuilder var iconView: IconView
  @ViewBuilder var subtitle: Subtitle
  let action: () -> Void

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    Button(action: action) {
      VStack(alignment: .leading, spacing: 0) {
        iconView
        Spacer(minLength: 6)
        title
          .font(Typography.scaled(14.5, .semibold, relativeTo: .subheadline))
          .foregroundStyle(dimmed ? Palette.ink3 : Palette.ink)
          .lineLimit(1)
        subtitle
          .font(Typography.scaled(12, relativeTo: .caption))
          .lineLimit(1)
          .padding(.top, 2)
      }
      .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
      .padding(10.5)
      .background(dashed ? Palette.card.opacity(0.65) : Palette.card, in: shape)
      .overlay {
        if highlightBorder {
          shape.strokeBorder(Palette.control, lineWidth: 1.5)
        } else if dashed {
          shape.strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        } else {
          shape.strokeBorder(Palette.lineSubtle, lineWidth: 0.5)
        }
      }
      .shadow(
        color: highlightBorder ? Palette.control.opacity(0.12) : .black.opacity(0.03),
        radius: 6, y: 2
      )
      .opacity(dimmed ? 0.68 : 1)
      .contentShape(shape)
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Session Artifacts Pane with `This session` / `In this project` filter pills (`g6-workbench/artifacts.html`)

/// Session-scoped Artifacts page pushed from Workbench / Session panel: adds `This session` and
/// `In this project` filter pills with counts, defaulting to `In this project`, and marks cards
/// written by this session with the `This session` tag.
struct SessionArtifactsPane: View {
  enum Filter: Hashable {
    case session
    case project
  }

  let session: SessionModel
  @State private var model = ArtifactsModel()
  @State private var filter: Filter = .project
  @State private var opened: ArtifactRef?
  @Environment(\.horizontalSizeClass) private var sizeClass

  private var host: HostModel { session.host }
  private var projectPath: String? {
    host.summary(session.id)?.projectPath ?? session.session?.projectPath ?? session.folder
  }

  private var projectArtifacts: [ArtifactSummary] {
    let list = host.state.isConnected ? (model.live[host.id] ?? []) : (model.copies[host.id]?.artifacts ?? [])
    return
      list
      .filter { item in
        guard !item.scratch, item.deletedAt == nil else { return false }
        if let projectPath { return item.project == projectPath }
        return item.sessionId == session.id
      }
      .sorted { $0.updatedAt > $1.updatedAt }
  }

  private var sessionArtifacts: [ArtifactSummary] {
    projectArtifacts.filter { $0.sessionId == session.id }
  }

  private var shownArtifacts: [ArtifactSummary] {
    filter == .session ? sessionArtifacts : projectArtifacts
  }

  private var gridColumns: [GridItem] {
    let count = sizeClass == .regular ? 3 : 2
    return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        // Filter pills row (`achips`)
        HStack(spacing: 8) {
          filterPill(
            title: Text("This session"),
            count: sessionArtifacts.count,
            selected: filter == .session
          ) {
            filter = .session
          }
          filterPill(
            title: Text("In this project"),
            count: projectArtifacts.count,
            selected: filter == .project
          ) {
            filter = .project
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)

        if !model.loaded.contains(host.id) && host.state.isConnected && projectArtifacts.isEmpty {
          ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        } else if shownArtifacts.isEmpty {
          PanelEmpty(
            icon: .artifacts,
            title: Text(filter == .session ? "No artifacts in this session" : "No artifacts in this project"),
            detail: Text("Pages, documents, and slides agents write for this work show here.")
          )
        } else {
          LazyVGrid(columns: gridColumns, spacing: 12) {
            ForEach(shownArtifacts) { artifact in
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
    .refreshable { await model.load(host) }
    .panelPage(Text("Artifacts"), subtitle: projectPath.map { host.projectName($0) }, gradient: false)
    .navigationDestination(item: $opened) { ref in
      ArtifactViewer(host: host, id: ref.id)
    }
    .task {
      if host.state.isConnected {
        await model.follow([host])
      } else {
        model.readCopies([host])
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
